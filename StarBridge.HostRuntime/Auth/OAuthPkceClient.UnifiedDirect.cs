using System.Globalization;
using System.Net.Http;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.Marketplace;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal bool UnifiedDirectEnabled => localOptions.UnifiedDirectEnabled;
    private const string UnifiedSocialPath = "app-api/starbridge/v1/social/";
    private const string UnifiedFriendsPath = UnifiedSocialPath + "friends";
    private const string UnifiedDirectPath = UnifiedFriendsPath + "/dm/";
    private readonly object _directGate = new();
    private readonly byte[] _directKey = RandomNumberGenerator.GetBytes(32);
    private readonly Dictionary<string, CoreChatPeer> _directPeers = new(StringComparer.Ordinal);
    private const int RetiredDirectReferenceLimit = 4096;
    private readonly HashSet<string> _retiredDirectReferences = new(StringComparer.Ordinal);
    private readonly Queue<string> _retiredDirectReferenceOrder = new();
    private string? _directOwner;
    // The owner dropped by sign-out or an account change: its old references
    // report target_changed, not not_migrated.
    private string? _forgottenDirectOwner;
    private long _directActor;
    private sealed record CoreChatPeer(long Id, string Name, string Key, long Latest = 0, long Incoming = 0);

    private static AccountBridgeHostException DirectError(string code) => new("directMessages." + code);
    private static long DirectNumber(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Number when value.TryGetInt64(out var number) => number,
        JsonValueKind.String when long.TryParse(value.GetString(), NumberStyles.None, CultureInfo.InvariantCulture, out var number) => number,
        _ => throw new JsonException()
    };
    private static long DirectNumber(JsonElement row, string key) => DirectNumber(row.GetProperty(key));
    private static string DirectText(JsonElement row, string key, int max, string fallback = "")
    {
        if (!row.TryGetProperty(key, out var property) || property.ValueKind == JsonValueKind.Null) return fallback;
        var value = property.GetString() ?? fallback;
        if (value.Length > max || value.Any(c => char.IsControl(c) && c is not ('\r' or '\n' or '\t')))
            throw new JsonException();
        return value;
    }

    private static string DirectState(JsonElement row) => DirectText(row, "conversationState", 32) switch
    {
        "friend" => "friend", "accepted" => "accepted", "request_incoming" => "request_incoming",
        "request_outgoing" => "request_outgoing", "none" => "none", "trade" => "trade", _ => throw new JsonException()
    };

    private static string DirectPeerPath(long peer, string operation) =>
        peer.ToString(CultureInfo.InvariantCulture) + "/" + operation;

    private async Task<JsonElement> UnifiedDirectRequest(ScmOAuthSession session, HttpMethod method, string endpoint,
        CancellationToken token, Action current, object? body = null, string? requiredScope = null, string? additionalScope = null)
    {
        if (!UnifiedDirectEnabled) throw DirectError("unavailable");
        var scope = requiredScope ?? (method == HttpMethod.Get ? "social.chat.read" : "social.chat.write");
        if (!session.Capabilities.Contains(scope, StringComparer.Ordinal) ||
            additionalScope is not null && !session.Capabilities.Contains(additionalScope, StringComparer.Ordinal))
            throw DirectError("identity_unavailable");
        current();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        try
        {
            using var request = new HttpRequestMessage(method, new Uri(options.ResourceServerBaseUri, endpoint));
            if (body is not null) request.Content = JsonContent.Create(body);
            using var response = await scmHttpClient.SendAsync(request, session.AccessToken, deadline.Token);
            if (!response.IsSuccessStatusCode)
                throw DirectResponseError((int)response.StatusCode);
            using var payload = await response.Content.ReadFromJsonAsync<JsonDocument>(deadline.Token);
            var root = payload?.RootElement ?? throw new JsonException();
            var code = DirectNumber(root, "code");
            if (code != 0) throw DirectResponseError(code);
            var result = root.GetProperty("data").Clone();
            current();
            return result;
        }
        catch (ScmApiAuthenticationException) { throw; }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { throw DirectError("unavailable"); }
        catch (Exception ex) when (ex is HttpRequestException or IOException) { throw DirectError("unavailable"); }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException)
        { throw DirectError("data_invalid"); }
    }

    private static Exception DirectResponseError(long code) => code switch
    {
        401 => new ScmApiAuthenticationException("account.reauthorization_required"),
        403 or 1_004_025_001 or 1_004_025_009 => DirectError("forbidden"),
        404 => DirectError("target_changed"),
        429 => DirectError("rate_limited"),
        1_004_025_005 or 1_004_025_008 => DirectError("request_pending"),
        400 or 409 or >= 1_000_000_000 => DirectError("rejected"),
        _ => DirectError("unavailable")
    };

    private CoreChatPeer Peer(CoreChatPeer value, string scope, string reference, Action current)
    {
        current();
        lock (_directGate)
        {
            current();
            if (_directOwner != scope) { RetireDirectPeers(); _directOwner = scope; _directActor = 0; }
            if (_directPeers.TryGetValue(reference, out var known))
            {
                if (known.Id != value.Id) throw DirectError("data_invalid");
                value = value with { Latest = known.Latest, Incoming = known.Incoming,
                    Name = value.Name.Length == 0 ? known.Name : value.Name };
            }
            _directPeers[reference] = value;
            return value;
        }
    }

    private (string Reference, CoreChatPeer Peer) RegisterDirectPeer(
        long id, string name, string scope, Action current)
    {
        if (id <= 0) throw DirectError("data_invalid");
        var key = Convert.ToHexString(HMACSHA256.HashData(_directKey, Encoding.UTF8.GetBytes(scope + "\n" +
            id.ToString(CultureInfo.InvariantCulture))));
        var reference = key[..32].ToLowerInvariant();
        var peer = Peer(new(id, name, key), scope, reference, current);
        return (reference, peer);
    }

    private CoreChatPeer RequireCorePeer(string scope, string reference)
    {
        lock (_directGate)
        {
            // Another owner, sign-out or an account change: the target changed.
            if ((_directOwner is not null && _directOwner != scope) ||
                (_directOwner is null && _forgottenDirectOwner == scope)) throw DirectError("target_changed");
            if (_directPeers.TryGetValue(reference, out var value)) return value;
            if (_retiredDirectReferences.Contains(reference)) throw DirectError("target_changed");
            // Core never issued this reference: the friend has not moved to Core.
            throw new AccountBridgeHostException(AccountBridgeStableErrors.DirectMessagesNotMigrated);
        }
    }

    // Called only under _directGate; retain the newest invalidated references.
    private void RetireDirectPeers()
    {
        foreach (var reference in _directPeers.Keys)
        {
            if (!_retiredDirectReferences.Add(reference)) continue;
            _retiredDirectReferenceOrder.Enqueue(reference);
            if (_retiredDirectReferenceOrder.Count > RetiredDirectReferenceLimit)
                _retiredDirectReferences.Remove(_retiredDirectReferenceOrder.Dequeue());
        }
        _directPeers.Clear();
    }

    internal async Task<ConversationsView> ReadCoreConversationsAsync(ScmOAuthSession session,
        string scope, Action current, CancellationToken token, bool includeContacts = false)
    {
        var before = 0L;
        var rows = new List<ConversationView>();
        var seen = new HashSet<long>();
        do
        {
            var data = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedDirectPath +
                $"conversations?before={before}&limit=100", token, current);
            foreach (var row in data.GetProperty("items").EnumerateArray())
            {
                var id = DirectNumber(row, "targetId");
                var latest = DirectNumber(row, "latestSequence");
                var unread = checked((int)DirectNumber(row, "unreadCount"));
                if (!seen.Add(id) || latest < 0 || unread < 0 || unread > latest) throw DirectError("data_invalid");
                var handle = DirectText(row, "targetHandle", 64);
                var (reference, peer) = RegisterDirectPeer(id, DirectText(row, "targetName", 200, handle), scope, current);
                rows.Add(new(reference, string.IsNullOrEmpty(peer.Name) ? "SCM" : peer.Name, handle, null,
                    DirectText(row, "preview", 1000), row.GetProperty("lastMessageAt").GetDateTimeOffset(), unread, DirectState(row))
                {
                    ConversationKey = peer.Key,
                    LatestSequence = latest,
                    LastMessageIncoming = row.TryGetProperty("lastMessageIncoming", out var incoming) &&
                        incoming.ValueKind is JsonValueKind.True or JsonValueKind.False ? incoming.GetBoolean() : null
                });
            }
            before = NextCorePage(data, before);
            if (rows.Count > 2000) throw DirectError("data_invalid");
        } while (before > 0);
        if (includeContacts)
        {
            // A contact without messages is an entry point only. If the inbox
            // already contains the same Core peer, keep that single row.
            before = 0;
            do
            {
                var data = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedFriendsPath +
                    $"?before={before}&limit=100", token, current);
                foreach (var row in data.GetProperty("items").EnumerateArray())
                {
                    var id = DirectNumber(row, "targetId");
                    if (!seen.Add(id)) continue;
                    var handle = DirectText(row, "targetHandle", 64);
                    var (reference, peer) = RegisterDirectPeer(id, DirectText(row, "targetName", 200, handle), scope, current);
                    rows.Add(new(reference, string.IsNullOrEmpty(peer.Name) ? "SCM" : peer.Name, handle, null, "",
                        row.GetProperty("updatedAt").GetDateTimeOffset(), 0, "friend")
                    {
                        ConversationKey = peer.Key,
                        LatestSequence = 0
                    });
                }
                before = NextCorePage(data, before);
                if (rows.Count > 2000) throw DirectError("data_invalid");
            } while (before > 0);
        }
        return new(rows.ToArray(), rows.Sum(r => r.UnreadCount), DateTimeOffset.UtcNow);
    }

    private (string Scope, DateTimeOffset At, Dictionary<string, (string Reference, string Key)> Map)? _coreFriendSubjects;

    /// Sign-out and account changes drop every Core peer reference and the
    /// friend match, so nothing from the previous owner can be reused.
    internal void ForgetUnifiedDirect()
    {
        lock (_directGate)
        {
            RetireDirectPeers();
            _forgottenDirectOwner = _directOwner ?? _forgottenDirectOwner;
            _directOwner = null;
            _directActor = 0;
            _coreFriendSubjects = null;
        }
    }

    /// Core friends keyed by StarBridge business subject (scm-v1:...), so a Relay
    /// friend row can open the same Core conversation. Rows the gateway could
    /// not map (businessSubjectId null) are skipped. Cached for five minutes per
    /// scope; re-read after 30 seconds when a wanted subject is missing.
    internal async Task<IReadOnlyDictionary<string, (string Reference, string Key)>> ReadCoreFriendSubjectsAsync(
        ScmOAuthSession session, string scope, IReadOnlyCollection<string> wanted, Action current, CancellationToken token)
    {
        lock (_directGate)
        {
            if (_coreFriendSubjects is { } cached && cached.Scope == scope && _directOwner == scope)
            {
                var age = DateTimeOffset.UtcNow - cached.At;
                if (age < TimeSpan.FromMinutes(5) &&
                    (age < TimeSpan.FromSeconds(30) || wanted.All(cached.Map.ContainsKey)))
                    return cached.Map;
            }
        }
        var map = new Dictionary<string, (string Reference, string Key)>(StringComparer.Ordinal);
        var before = 0L;
        var count = 0;
        do
        {
            var data = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedFriendsPath +
                $"?before={before}&limit=100", token, current);
            foreach (var row in data.GetProperty("items").EnumerateArray())
            {
                if (++count > 2000) throw DirectError("data_invalid");
                var id = DirectNumber(row, "targetId");
                var subject = DirectText(row, "businessSubjectId", 71);
                if (subject.Length != 71 || !subject.StartsWith("scm-v1:", StringComparison.Ordinal)) continue;
                var handle = DirectText(row, "targetHandle", 64);
                var (reference, peer) = RegisterDirectPeer(id, DirectText(row, "targetName", 200, handle), scope, current);
                map[subject] = (reference, peer.Key);
            }
            before = NextCorePage(data, before);
        } while (before > 0);
        lock (_directGate) _coreFriendSubjects = (scope, DateTimeOffset.UtcNow, map);
        return map;
    }

    private static long NextCorePage(JsonElement page, long before)
    {
        var next = page.TryGetProperty("nextBefore", out var cursor) && cursor.ValueKind != JsonValueKind.Null
            ? DirectNumber(cursor) : 0;
        if (next < 0 || (before > 0 && next >= before) || (next > 0 && page.GetProperty("items").GetArrayLength() == 0))
            throw DirectError("data_invalid");
        return next;
    }

    internal async Task<DirectHistoryView> ReadCoreHistoryAsync(ScmOAuthSession session, string scope,
        string reference, long before, long after, Action current, CancellationToken token)
    {
        var peer = RequireCorePeer(scope, reference);
        if (before > peer.Latest || after > peer.Latest) throw DirectError("target_changed");
        var payload = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedDirectPath + DirectPeerPath(peer.Id, "messages") +
            $"?before={before}&after={after}&limit=51", token, current);
        var history = payload.GetProperty("history");
        var actor = await DirectActorAsync(session, scope, payload, peer, current, token);
        var latest = DirectNumber(history, "latestSequence");
        var messages = history.GetProperty("messages").EnumerateArray().Select(row => ParseCoreMessage(row, actor, peer.Id)).ToArray();
        if (latest < after && latest >= 0) throw DirectError("target_changed");
        if (messages.Length > 51 || latest < 0) throw DirectError("data_invalid");
        var last = after;
        foreach (var message in messages)
        {
            if (message.Sequence <= last || message.Sequence > latest || (before > 0 && message.Sequence >= before))
                throw DirectError("data_invalid");
            last = message.Sequence;
        }
        var hasOlder = messages.Length > 50;
        if (hasOlder) messages = after > 0 ? messages[..50] : messages[1..];
        current();
        lock (_directGate)
        {
            var known = RequireCorePeer(scope, reference);
            _directPeers[reference] = known with
            {
                Latest = Math.Max(known.Latest, messages.LastOrDefault()?.Sequence ?? 0),
                Incoming = Math.Max(known.Incoming, messages.LastOrDefault(m => m.Incoming)?.Sequence ?? 0)
            };
        }
        var state = DirectState(payload);
        return new(reference, messages, latest, messages.FirstOrDefault()?.Sequence ?? 0,
            after == 0 ? hasOlder : messages.FirstOrDefault()?.Sequence > 1, state, payload.GetProperty("canSend").GetBoolean());
    }

    private async Task<long> DirectActorAsync(ScmOAuthSession session, string scope, JsonElement payload, CoreChatPeer peer, Action current, CancellationToken token)
    {
        long actor;
        lock (_directGate) actor = _directOwner == scope ? _directActor : 0;
        if (payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("actorId", out var serverActor))
        {
            var value = DirectNumber(serverActor);
            if (actor > 0 && value != actor) throw DirectError("data_invalid");
            actor = value;
        }
        if (actor <= 0)
        {
            var profile = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedSocialPath + "member/get", token, current,
                requiredScope: "profile.read", additionalScope: "trade.read");
            actor = DirectNumber(profile, "id");
        }
        if (actor <= 0 || actor == peer.Id) throw DirectError("data_invalid");
        current();
        lock (_directGate)
        {
            if (_directOwner != scope) throw DirectError("target_changed");
            _directActor = actor;
        }
        return actor;
    }

    // Optional on both Core chat lines. Bad clock metadata must not drop a message.
    private static int? ReadSenderUtcOffsetMinutes(JsonElement row) =>
        row.TryGetProperty("senderUtcOffsetMinutes", out var field) &&
        field.ValueKind == JsonValueKind.Number && field.TryGetInt32(out var minutes) &&
        minutes is >= -840 and <= 840 && minutes % 15 == 0 ? minutes : null;

    private static DirectMessageView ParseCoreMessage(JsonElement row, long actor, long peer)
    {
        var id = DirectNumber(row, "id");
        var sequence = DirectNumber(row, "sequence");
        var sender = DirectNumber(row, "senderId");
        if (id <= 0 || sequence <= 0 || (sender != actor && sender != peer)) throw DirectError("data_invalid");
        var kind = DirectText(row, "messageType", 32, "TEXT");
        DirectTradeContextView? trade = null;
        if (row.TryGetProperty("tradeContext", out var context) && context.ValueKind == JsonValueKind.Object)
        {
            var reference = DirectText(context, "ref", 64);
            var tradeKind = DirectText(context, "kind", 32);
            if (tradeKind == "ORDER" && MarketplaceChat.ValidOrderNumber(reference))
            {
                var label = context.TryGetProperty("snapshot", out var snapshot) && snapshot.ValueKind == JsonValueKind.Object
                    ? DirectText(snapshot, "itemName", 200) : "";
                trade = new(tradeKind, reference, label);
            }
        }
        var hiddenTrade = kind.StartsWith("TRADE_", StringComparison.Ordinal) && trade is null &&
            row.TryGetProperty("body", out var body) && body.ValueKind == JsonValueKind.Null;
        var attachment = kind == "TRADE_CARD" && trade is not null ? "trade_order" : hiddenTrade ? "trade_unavailable" : null;
        return new(sequence, id.ToString(CultureInfo.InvariantCulture), sender == peer, DirectText(row, "body", 1000),
            row.GetProperty("createdAt").GetDateTimeOffset(), attachment)
        {
            ClientMessageId = sender == actor ? DirectText(row, "clientMessageId", 80) : null,
            MessageType = kind,
            SenderUtcOffsetMinutes = ReadSenderUtcOffsetMinutes(row),
            TradeContext = trade,
            ReplyTo = row.TryGetProperty("replyToId", out var reply) && reply.ValueKind != JsonValueKind.Null &&
                DirectNumber(reply) is var parent && parent > 0 ? new(parent.ToString(CultureInfo.InvariantCulture), null, "", true) : null
        };
    }

    internal async Task<DirectReadReceiptView> MarkCoreReadAsync(ScmOAuthSession session, string scope, string reference,
        long through, Action current, CancellationToken token)
    {
        var peer = RequireCorePeer(scope, reference);
        if (through > peer.Incoming) throw DirectError("target_changed");
        var acknowledged = DirectNumber(await UnifiedDirectRequest(session, HttpMethod.Post, UnifiedDirectPath +
            DirectPeerPath(peer.Id, "read"), token, current, new { throughSequence = through }));
        if (acknowledged < 0) throw DirectError("data_invalid");
        var inbox = await ReadCoreConversationsAsync(session, scope, current, token);
        // Core returns the contiguous prefix. Visible incoming trade messages
        // beyond a hidden social gap may be read without advancing that prefix.
        // Flutter's cursor acknowledges that it needn't submit this viewport again.
        return new(reference, Math.Max(through, acknowledged),
            inbox.Conversations.SingleOrDefault(r => r.ConversationKey == peer.Key)?.UnreadCount ?? 0)
        {
            CoreReadThroughSequence = acknowledged
        };
    }

    internal async Task<object> OpenCoreTradeAsync(ScmOAuthSession session, JsonElement payload, string scope,
        Action current, CancellationToken token)
    {
        var op = DirectText(payload, "operation", 32);
        long id;
        string number = "";
        string name = "";
        if (!session.Capabilities.Contains("trade.read", StringComparer.Ordinal)) throw DirectError("identity_unavailable");
        if (op == "openOrder")
        {
            number = DirectText(payload, "orderNumber", 64);
            if (!MarketplaceChat.ValidOrderNumber(number)) throw DirectError("invalid_request");
            // Resolve the recipient from the current business record. The selected
            // listing provides a reference; the message never trusts its client snapshot.
            var listing = await UnifiedDirectRequest(session, HttpMethod.Get, UnifiedSocialPath + "orders/get?orderNumber=" +
                Uri.EscapeDataString(number), token, current, requiredScope: "trade.read");
            if (DirectText(listing, "orderNumber", 64) != number) throw DirectError("target_changed");
            id = listing.TryGetProperty("orderOwnerId", out var owner) && owner.ValueKind != JsonValueKind.Null
                ? DirectNumber(owner) : 0;
            if (id <= 0) id = DirectNumber(listing, "creatorId");
            name = DirectText(listing, "nickname", 200);
        }
        else if (op == "open")
        {
            var reference = DirectText(payload, "ref", 32);
            var owner = ChatOwner(session);
            lock (_chatGate)
                id = _chatPeers.TryGetValue(owner + "\n" + reference, out var target) ? target.Peer : 0;
        }
        else throw DirectError("unavailable");
        if (id <= 0) throw DirectError("target_changed");
        var (targetRef, peer) = RegisterDirectPeer(id, name, scope, current);
        var history = await ReadCoreHistoryAsync(session, scope, targetRef, 0, 0, current, token);
        return new { @ref = targetRef, name = string.IsNullOrEmpty(peer.Name) ? "SCM" : peer.Name,
            state = history.State, conversationKey = peer.Key, orderNumber = number };
    }

    internal async Task<DirectSendView> SendCoreDirectAsync(ScmOAuthSession session, string scope, string reference,
        string id, string body, long? replyToId, string? orderNumber, bool tradeReply, Action current, CancellationToken token)
    {
        var peer = RequireCorePeer(scope, reference);
        var trade = orderNumber is not null || tradeReply;
        if (trade && (!session.Capabilities.Contains("trade.write") || !session.Capabilities.Contains("trade.read")))
            return new(reference, "rejected", "identity_unavailable");
        object? tradeContext = orderNumber is not null ? new { kind = "ORDER", @ref = orderNumber } :
            tradeReply ? new { kind = "REPLY" } : null;
        var actor = await DirectActorAsync(session, scope, default, peer, current, token);
        var payload = new { clientMessageId = id, body, replyToId, tradeContext };
        try
        {
            var raw = await UnifiedDirectRequest(session, HttpMethod.Post, UnifiedDirectPath + DirectPeerPath(peer.Id, "messages"), token, current, payload);
            var message = ParseCoreMessage(raw, actor, peer.Id);
            if (message.Incoming || message.ClientMessageId != id || message.Text != body ||
                message.MessageType != (orderNumber is not null ? "TRADE_CARD" : tradeReply ? "TRADE_REPLY" : "TEXT") ||
                orderNumber is not null && message.TradeContext?.Reference != orderNumber)
                return new(reference, "unknown", "outcome_unknown");
            return new(reference, "sent", Message: message);
        }
        catch (AccountBridgeHostException e) when (e.Code is not ("directMessages.data_invalid" or "directMessages.unavailable"))
        { return new(reference, "rejected", e.Code["directMessages.".Length..]); }
        catch (AccountBridgeHostException e) when (e.Code is "directMessages.data_invalid" or "directMessages.unavailable")
        { return new(reference, "unknown", "outcome_unknown"); }
    }
}
