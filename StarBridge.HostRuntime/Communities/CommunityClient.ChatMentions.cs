using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace StarBridge.HostRuntime.Communities;

// Chat @mentions and replies (todo 60, contract CHAT-MENTIONS-REPLY-CONTRACT-074 v2.1).
// The text is never touched here: mentions are positions in the already
// normalized text, and every reference is resolved from an existing lease.
internal sealed partial class CommunityClient
{
    private sealed record ChatFeatureState(bool Mentions, bool Replies, DateTimeOffset Until);
    private readonly ConcurrentDictionary<string, ChatFeatureState> _chatFeatures = new();
    internal Func<DateTimeOffset> ChatFeatureUtcNow { private get; set; } = () => DateTimeOffset.UtcNow;
    private const int MaxChatMentions = 10, MaxMentionLength = 64;
    // References published by a validated workspace roster read (mention candidates).
    private readonly ConcurrentDictionary<string, DateTimeOffset> _rosterMemberRefs = new();

    /// <summary>The relay's chat feature switches for this account scope (Host request <c>communities.chatFeatures</c>).</summary>
    internal async Task<object> ReadChatFeaturesAsync(string bearer, JsonElement body, string scope, Action current, CancellationToken token)
    {
        Validate(body);
        current();
        var state = await ChatFeaturesFor(bearer, scope, token);
        current();
        return new { schemaVersion = 1, mentions = state.Mentions, replies = state.Replies };
    }

    private async Task<ChatFeatureState> ChatFeaturesFor(string bearer, string scope, CancellationToken token)
    {
        var now = ChatFeatureUtcNow();
        if (_chatFeatures.TryGetValue(scope, out var cached) && cached.Until > now) return cached;
        var next = new ChatFeatureState(false, false, now.AddMinutes(1));
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(8));
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, "/api/chat/features"));
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            // An older relay (404) or any failure means the features stay off.
            if (response.StatusCode == HttpStatusCode.OK)
            {
                var bytes = await response.Content.ReadAsByteArrayAsync(deadline.Token);
                if (bytes.Length <= 4096)
                {
                    using var document = JsonDocument.Parse(bytes);
                    var root = document.RootElement;
                    ChatObject(root);
                    if (root.GetProperty("schemaVersion").GetInt32() == 1)
                        next = new(root.GetProperty("mentions").GetBoolean(), root.GetProperty("replies").GetBoolean(), now.AddMinutes(5));
                }
            }
        }
        catch (Exception e) when (!token.IsCancellationRequested && e is HttpRequestException or IOException or
            OperationCanceledException or JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        { }
        token.ThrowIfCancellationRequested();
        foreach (var old in _chatFeatures.Where(p => p.Value.Until <= now).ToArray()) _chatFeatures.TryRemove(old.Key, out _);
        if (_chatFeatures.Count < 256) _chatFeatures[scope] = next;
        return next;
    }

    // A send may carry the new keys only after this account has seen the feature on.
    // The last observed value is used even if stale: an off relay ignores them anyway.
    internal bool ChatRepliesObserved(string scope) => ChatFeatureObserved(scope, replies: true);

    private bool ChatFeatureObserved(string scope, bool replies) =>
        _chatFeatures.TryGetValue(ChatFeatureScope(scope), out var state) && (replies ? state.Replies : state.Mentions);

    private bool ChatFeaturesOn(string scope) => ChatFeatureObserved(scope, replies: false) || ChatFeatureObserved(scope, replies: true);

    // Main-fleet sends use "<account scope>|officialFleet:<id>"; the switches belong to the account.
    private static string ChatFeatureScope(string scope)
    {
        const string marker = "|officialFleet:";
        var split = scope.LastIndexOf(marker, StringComparison.Ordinal);
        if (split < 0) return scope;
        var id = scope[(split + marker.Length)..];
        return id.Length is > 0 and <= 19 && id[0] != '0' && id.All(char.IsAsciiDigit) ? scope[..split] : scope;
    }

    private sealed record ChatMentionRequest(string MemberRef, int Start, int Length);
    private sealed record ChatSendExtensionRequest(IReadOnlyList<ChatMentionRequest> Mentions, string? ReplyToMessageRef)
    {
        internal static readonly ChatSendExtensionRequest Empty = new([], null);
        internal bool IsEmpty => Mentions.Count == 0 && ReplyToMessageRef is null;
    }

    /// <summary>Whether the request names any of the new keys at all (even as null).</summary>
    private static (bool Mentions, bool Reply) ChatExtensionKeys(JsonElement body) =>
        (body.TryGetProperty("mentions", out _), body.TryGetProperty("replyToMessageRef", out _));

    // Lenient: a malformed item drops only itself, never the whole message.
    private static ChatSendExtensionRequest ParseChatExtensionRequest(JsonElement body)
    {
        var mentions = new List<ChatMentionRequest>();
        if (body.TryGetProperty("mentions", out var raw) && raw.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in raw.EnumerateArray().Take(MaxChatMentions))
            {
                if (item.ValueKind != JsonValueKind.Object || item.EnumerateObject().Any(p => p.Name is not ("memberRef" or "start" or "length")) ||
                    !item.TryGetProperty("memberRef", out var reference) || reference.ValueKind != JsonValueKind.String ||
                    reference.GetString() is not { } memberRef || !LowerHex(memberRef, 32) ||
                    !item.TryGetProperty("start", out var start) || start.ValueKind != JsonValueKind.Number || !start.TryGetInt32(out var from) ||
                    !item.TryGetProperty("length", out var length) || length.ValueKind != JsonValueKind.Number || !length.TryGetInt32(out var size)) continue;
                mentions.Add(new(memberRef, from, size));
            }
        }
        string? reply = null;
        if (body.TryGetProperty("replyToMessageRef", out var replyRaw) && replyRaw.ValueKind == JsonValueKind.String &&
            replyRaw.GetString() is { } candidate && LowerHex(candidate, 32))
            reply = candidate;
        return new(mentions, reply);
    }

    // The request intent, not the filtered result: a retry of the same request ID must
    // compare equal even if a member left or the original message was trimmed meanwhile.
    private static string ChatSendFingerprint(string text, object? attachment, ChatSendExtensionRequest extensions) =>
        Convert.ToHexString(SHA256.HashData(extensions.IsEmpty
            ? JsonSerializer.SerializeToUtf8Bytes(new { text, attachment }, ChatJson)
            : JsonSerializer.SerializeToUtf8Bytes(new
            {
                text, attachment,
                mentions = extensions.Mentions.OrderBy(m => m.Start).ThenBy(m => m.MemberRef, StringComparer.Ordinal)
                    .Select(m => new[] { m.MemberRef, m.Start.ToString(System.Globalization.CultureInfo.InvariantCulture), m.Length.ToString(System.Globalization.CultureInfo.InvariantCulture) }),
                reply = extensions.ReplyToMessageRef,
            }, ChatJson)));

    /// <summary>Resolves leased references into the relay's <c>extensions</c>; anything invalid is silently dropped.</summary>
    private JsonElement? ResolveChatExtensions(ChatSendExtensionRequest request, string text, string code, string scope, string channel, bool officialFleet)
    {
        if (request.IsEmpty) return null;
        var mentions = new JsonArray();
        // Step 1: the main fleet only supports replies (contract v2.1 closing B).
        if (!officialFleet)
        {
            var now = DateTimeOffset.UtcNow;
            var accounts = new HashSet<string>(StringComparer.Ordinal);
            var end = -1;
            foreach (var mention in request.Mentions.OrderBy(m => m.Start))
            {
                if (!ValidMentionRange(text, mention.Start, mention.Length) || mention.Start < end) continue;
                // Only a reference the workspace roster published may be mentioned, never one minted for a chat row.
                if (!_rosterMemberRefs.TryGetValue(mention.MemberRef, out var rosterUntil) || rosterUntil <= now ||
                    !_memberTargets.TryGetValue(mention.MemberRef, out var member) || member.Code != code || member.Scope != scope ||
                    member.Expires <= now || !member.MemberId.StartsWith("account:", StringComparison.Ordinal)) continue;
                var account = member.MemberId["account:".Length..];
                if (account.Length == 0 || !accounts.Add(account)) continue;
                mentions.Add(new JsonObject { ["accountId"] = account, ["start"] = mention.Start, ["length"] = mention.Length });
                end = mention.Start + mention.Length;
            }
        }
        string? replyTo = null;
        if (request.ReplyToMessageRef is { } reference && _chatTargets.TryGetValue(reference, out var message) &&
            message.Code == code && message.Scope == scope && message.OfficialFleet == officialFleet &&
            message.ChannelId.Equals(channel, StringComparison.OrdinalIgnoreCase) &&
            message.Expires > _targetClock.GetUtcNow())
            replyTo = message.MessageId;
        if (mentions.Count == 0 && replyTo is null) return null;
        var extensions = new JsonObject();
        if (mentions.Count > 0) extensions["mentions"] = mentions;
        if (replyTo is not null) extensions["replyToMessageId"] = replyTo;
        return JsonSerializer.SerializeToElement(extensions);
    }

    internal static bool ValidMentionRange(string text, int start, int length) =>
        start >= 0 && length is >= 2 and <= MaxMentionLength && start <= text.Length - length && text[start] == '@' &&
        !char.IsLowSurrogate(text[start]) && (start + length == text.Length || !char.IsLowSurrogate(text[start + length]));

    // ---- reads ----

    private sealed record ChatMentionView(string MemberRef, int Start, int Length, bool IsSelf);
    private sealed record ChatReplyView(string? MessageRef, string? SenderRef, bool IsSelf, string Excerpt, bool Available);

    /// <summary>Community rows only; the relay marks which mention is the reader.</summary>
    private ChatMentionView[]? ReadChatMentions(JsonElement message, string text, string code, string scope, bool officialFleet,
        List<KeyValuePair<string, MemberTarget>> publish, DateTimeOffset expires)
    {
        if (officialFleet || !message.TryGetProperty("mentions", out var raw) || raw.ValueKind != JsonValueKind.Array) return null;
        var views = new List<ChatMentionView>();
        foreach (var item in raw.EnumerateArray().Take(MaxChatMentions))
        {
            // A malformed optional field is ignored; it never fails the page.
            if (item.ValueKind != JsonValueKind.Object || !item.TryGetProperty("accountId", out var accountRaw) ||
                accountRaw.ValueKind != JsonValueKind.String || accountRaw.GetString() is not { Length: > 0 and <= 512 } account ||
                !item.TryGetProperty("start", out var startRaw) || startRaw.ValueKind != JsonValueKind.Number || !startRaw.TryGetInt32(out var start) ||
                !item.TryGetProperty("length", out var lengthRaw) || lengthRaw.ValueKind != JsonValueKind.Number || !lengthRaw.TryGetInt32(out var length) ||
                !ValidMentionRange(text, start, length)) continue;
            var isReader = item.TryGetProperty("isReader", out var readerRaw) && readerRaw.ValueKind == JsonValueKind.True;
            var memberRef = MemberReferenceFor("account:" + account, code, scope)!;
            publish.Add(new(memberRef, new("account:" + account, code, scope, expires)));
            views.Add(new(memberRef, start, length, isReader));
        }
        return views.Count == 0 ? null : views.ToArray();
    }

    /// <summary>
    /// Reply snapshot. The message reference is reused only from a lease a normal
    /// page read already issued (closing C); it is never created or renewed here.
    /// </summary>
    private ChatReplyView? ReadChatReply(JsonElement message, string code, string scope, string channel, bool officialFleet,
        List<KeyValuePair<string, MemberTarget>> publish, DateTimeOffset expires, Func<string, string?> samePage)
    {
        if (!message.TryGetProperty("replyTo", out var raw) || raw.ValueKind != JsonValueKind.Object ||
            !raw.TryGetProperty("messageId", out var idRaw) || idRaw.ValueKind != JsonValueKind.String || idRaw.GetString() is not { Length: > 0 and <= 128 } id ||
            !raw.TryGetProperty("excerpt", out var excerptRaw) || excerptRaw.ValueKind != JsonValueKind.String ||
            excerptRaw.GetString() is not { Length: <= 320 } excerpt || excerpt.Any(c => char.IsControl(c) && c is not ('\n' or '\r' or '\t')))
            return null;
        var available = raw.TryGetProperty("available", out var availableRaw) && availableRaw.ValueKind == JsonValueKind.True;
        var isSelf = raw.TryGetProperty("senderIsReader", out var selfRaw) && selfRaw.ValueKind == JsonValueKind.True;
        var now = _targetClock.GetUtcNow();
        var messageRef = !available ? null : samePage(id) ??
            _chatTargets.FirstOrDefault(pair => pair.Value.Code == code && pair.Value.Scope == scope && pair.Value.MessageId == id &&
                pair.Value.OfficialFleet == officialFleet && pair.Value.ChannelId.Equals(channel, StringComparison.OrdinalIgnoreCase) &&
                pair.Value.Expires > now).Key;
        string? senderRef = null;
        // The main fleet sends the author only while it is currently visible to this reader.
        if (raw.TryGetProperty("senderAccountId", out var senderRaw) && senderRaw.ValueKind == JsonValueKind.String &&
            senderRaw.GetString() is { Length: > 0 and <= 512 } sender)
        {
            // Read-only (closing C): reuse an existing, still valid member lease; never create or renew one.
            var existing = MemberReferenceFor("account:" + sender, code, scope, create: false);
            if (existing is not null && _memberTargets.TryGetValue(existing, out var lease) && lease.Code == code &&
                lease.Scope == scope && lease.Expires > DateTimeOffset.UtcNow && lease.MemberId == "account:" + sender)
                senderRef = existing;
        }
        return new(messageRef, senderRef, isSelf, excerpt, available);
    }
}
