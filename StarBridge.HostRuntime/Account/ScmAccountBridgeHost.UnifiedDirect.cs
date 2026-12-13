using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal bool UnifiedDirectEnabled => _oauth.UnifiedDirectEnabled;
    internal static TimeSpan CoreChatBudget { get; set; } = TimeSpan.FromSeconds(4);

    private static FriendsView WithoutRelayChat(FriendsView view)
    {
        static FriendView[] Strip(FriendView[] rows) => rows.Select(row =>
            row with { ChatTargetRef = null, ConversationKey = null }).ToArray();
        return view with { Friends = Strip(view.Friends), Results = Strip(view.Results),
            Incoming = Strip(view.Incoming), Outgoing = Strip(view.Outgoing), Blocked = Strip(view.Blocked) };
    }

    private sealed record CoreFriendChatRead(BridgeAccountContext Owner, long Generation, string[] Wanted, DateTimeOffset Started,
        Task<IReadOnlyDictionary<string, (string Reference, string Key)>> Read);
    private readonly object _coreFriendChatGate = new();
    private CoreFriendChatRead? _coreFriendChat;

    private static string[] WantedCoreFriendChat(FriendsView view) => FriendsReader.AllRows(view)
        .Where(row => !row.IdentityUnavailable && row.Relationship == "friend" && FriendsReader.IsScmBusinessId(row.AccountId))
        .Select(row => row.AccountId).Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray();

    private FriendsView WithPreparedCoreChat(BridgeAccountContext context, FriendsReader reader, string bearer,
        long generation, FriendsView view)
    {
        var wanted = WantedCoreFriendChat(view);
        if (wanted.Length == 0) return WithoutRelayChat(view);
        CoreFriendChatRead work;
        lock (_coreFriendChatGate)
        {
            var now = DateTimeOffset.UtcNow;
            if (_coreFriendChat is not { } existing || existing.Owner != context || existing.Generation != generation ||
                !existing.Wanted.SequenceEqual(wanted, StringComparer.Ordinal) || now - existing.Started >= TimeSpan.FromSeconds(30))
            {
                _coreFriendChat = new(context, generation, wanted, now,
                    ReadCoreFriendChatAsync(context, wanted, CancellationToken.None));
            }
            work = _coreFriendChat!;
        }
        // Only current, relationship-checked rows can acquire a prepared Core target.
        return work.Read.IsCompletedSuccessfully ? ProjectCoreFriendChat(context, reader, bearer, generation, view, work.Read.Result)
            : WithoutRelayChat(view);
    }

    private async Task<FriendsView> WithCoreChatAsync(BridgeAccountContext context, FriendsReader reader,
        string bearer, long generation, FriendsView view, CancellationToken token)
    {
        var wanted = WantedCoreFriendChat(view);
        if (wanted.Length == 0) return WithoutRelayChat(view);
        var peers = await ReadCoreFriendChatAsync(context, wanted, token);
        return ProjectCoreFriendChat(context, reader, bearer, generation, view, peers);
    }

    private async Task<IReadOnlyDictionary<string, (string Reference, string Key)>> ReadCoreFriendChatAsync(
        BridgeAccountContext context, string[] wanted, CancellationToken token)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(CoreChatBudget);
        try
        {
            return await WithUnifiedDirect(context, (active, scope, current, ct) =>
                _oauth.ReadCoreFriendSubjectsAsync(active, scope, wanted, current, ct), budget.Token);
        }
        catch (Exception error) when (!token.IsCancellationRequested &&
            error is AccountBridgeHostException or ScmApiAuthenticationException or HttpRequestException or
                IOException or OperationCanceledException or BridgeProtocolException)
        { return new Dictionary<string, (string, string)>(); }
    }

    private FriendsView ProjectCoreFriendChat(BridgeAccountContext context, FriendsReader reader, string bearer,
        long generation, FriendsView view, IReadOnlyDictionary<string, (string Reference, string Key)> peers)
    {
        var friendScope = FriendScope(context, generation);
        FriendView[] Map(FriendView[] rows) => rows.Select(row =>
            !row.IdentityUnavailable && row.Relationship == "friend" && peers.TryGetValue(row.AccountId, out var peer)
                ? reader.WithCoreChat(row, peer.Reference, peer.Key, bearer, friendScope)
                : row with { ChatTargetRef = null, ConversationKey = null }).ToArray();
        return view with { Friends = Map(view.Friends), Results = Map(view.Results),
            Incoming = Map(view.Incoming), Outgoing = Map(view.Outgoing), Blocked = Map(view.Blocked) };
    }

    private async Task<T> WithUnifiedDirect<T>(BridgeAccountContext context,
        Func<ScmOAuthSession, string, Action, CancellationToken, Task<T>> run, CancellationToken token)
    {
        if (_disposed || _credentialTemporarilyUnavailable || _reauthorizationRequired) throw MissingSessionError();
        var session = RequireSession(context);
        var generation = Generation;
        var scope = FriendScope(context, generation);
        void Current()
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameSession(RequireSession(context), session);
        }
        try
        {
            var result = await _oauth.SendResourceRequestAsync(session,
                (active, ct) => run(active, scope, Current, ct), token);
            Current();
            CommitSharingSession(new RelayRequestSession(session), new RelayRequestSession(result.ActiveSession));
            return result.Result;
        }
        catch (ScmApiAuthenticationException)
        { throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or FormatException or OverflowException or InvalidOperationException)
        { throw new AccountBridgeHostException("directMessages.data_invalid"); }
    }

    private Task<object> ReadUnifiedDirectAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var (reference, before, after) = FriendsReader.ParseChatRead(payload);
        if (payload.TryGetProperty("localHistory", out _))
            throw new AccountBridgeHostException("directMessages.unavailable");
        return WithUnifiedDirect<object>(context, async (active, scope, current, ct) =>
        {
            if (reference is null) return await _oauth.ReadCoreConversationsAsync(active, scope, current, ct, includeContacts: true);
            return await _oauth.ReadCoreHistoryAsync(active, scope, reference, before, after, current, ct);
        }, token);
    }

    private Task<DirectReadReceiptView> MarkUnifiedDirectReadAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var (reference, through) = FriendsReader.ParseChatMarkRead(payload);
        return WithUnifiedDirect(context, (active, scope, current, ct) =>
            _oauth.MarkCoreReadAsync(active, scope, reference, through, current, ct), token);
    }

    private Task<DirectSendView> SendUnifiedDirectAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        if (payload.ValueKind != JsonValueKind.Object ||
            payload.EnumerateObject().Select(p => p.Name).Distinct().Count() != payload.EnumerateObject().Count())
            throw new AccountBridgeHostException("directMessages.invalid_request");
        var plain = JsonSerializer.SerializeToElement(payload.EnumerateObject()
            .Where(p => p.Name is not ("orderNumber" or "tradeReply"))
            .ToDictionary(p => p.Name, p => p.Value, StringComparer.Ordinal));
        var (reference, id, text, reply, replyKey) = FriendsReader.ParseChatSendWithReply(plain);
        long? parent = long.TryParse(reply, NumberStyles.None, CultureInfo.InvariantCulture, out var parsed) && parsed > 0 ? parsed : null;
        var order = payload.TryGetProperty("orderNumber", out var orderValue) && orderValue.ValueKind == JsonValueKind.String
            ? orderValue.GetString() : null;
        var trade = payload.TryGetProperty("tradeReply", out var flag) && flag.ValueKind == JsonValueKind.True;
        if ((replyKey && parent is null) ||
            payload.TryGetProperty("orderNumber", out _) && (!MarketplaceChat.ValidOrderNumber(order) || parent is not null || trade) ||
            payload.TryGetProperty("tradeReply", out _) && (!trade || parent is null))
            throw new AccountBridgeHostException("directMessages.invalid_request");
        return WithUnifiedDirect(context, (active, scope, current, ct) =>
            _oauth.SendCoreDirectAsync(active, scope, reference, id, text, parent, order, trade, current, ct), token);
    }

    private async Task<object> OpenUnifiedTradeAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        if (MarketplaceTradePolicy.Text(payload, "operation") is not ("open" or "openOrder"))
            throw new AccountBridgeHostException("marketplace.unavailable");
        // Core unified chat requires social.chat.* plus trade.*; missing scopes require reauthorization.
        var session = RequireSession(context);
        if (!session.Capabilities.Contains("trade.read", StringComparer.Ordinal) ||
            !session.Capabilities.Contains("social.chat.read", StringComparer.Ordinal))
            throw new AccountBridgeHostException("marketplace.reauthorize_required");
        try
        {
            var row = await WithUnifiedDirect(context, (active, scope, current, ct) =>
                _oauth.OpenCoreTradeAsync(active, payload, scope, current, ct), token);
            return new { schemaVersion = 1, data = row };
        }
        catch (AccountBridgeHostException e) when (e.Code.StartsWith("directMessages.", StringComparison.Ordinal))
        { throw new AccountBridgeHostException("marketplace.unavailable"); }
    }
}
