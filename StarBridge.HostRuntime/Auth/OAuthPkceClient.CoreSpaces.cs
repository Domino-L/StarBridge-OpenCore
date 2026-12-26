using System.Globalization;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal bool CoreSpacesEnabled => localOptions.CoreSpacesEnabled;
    internal bool CoreSpacesCutover => localOptions.CoreSpacesChat;
    private const string CoreSpacesPath = "app-api/member/social/spaces/";
    private const string CoreFriendsPath = "app-api/member/social/friends";
    private const int MaximumSpaceResponseBytes = 768 * 1024;
    private static readonly int[] PartyLifetimeHours = [1, 2, 4, 6, 12, 24];

    internal sealed record CoreSpace(string Kind, string SpaceKey, long OwnerId, long ActorId, string Name, string Description,
        string JoinMode, int Capacity, DateTimeOffset? ExpiresAt, DateTimeOffset CreatedAt);
    internal sealed record CoreSpaceMember(long UserId, bool Owner, DateTimeOffset JoinedAt, string MembershipVersion,
        bool? OnlineInRoom, string? Name, string? Avatar);
    internal sealed record CoreSpaceRoster(long ActorId, CoreSpaceMember[] Members);
    internal sealed record CoreSpaceMessage(long Id, long Sequence, long SenderId, string ClientMessageId, string Body,
        DateTimeOffset CreatedAt, long? ReplyToId, string? SenderName, int? SenderUtcOffsetMinutes, bool Retracted);
    internal sealed record CoreSpaceHistory(long ConversationId, long ActorId, CoreSpaceMessage[] Messages,
        long LatestSequence, long LastReadSequence, CoreSpaceMember[] Members);
    internal sealed record CoreSpaceRequest(long Id, string Kind, long ActorId, long TargetUserId, string State,
        DateTimeOffset CreatedAt, DateTimeOffset ExpiresAt);
    internal sealed record CoreSpaceInvitation(string Kind, string SpaceKey, string SpaceName, CoreSpaceRequest Request);
    internal sealed record CoreSpaceInviteCandidate(long UserId, string Name, string? Handle);
    internal sealed record CoreSpaceCandidates(CoreSpaceSlice<CoreSpaceInviteCandidate> Page,
        CoreSpaceMember[] Members, long After);
    internal sealed record CoreSpaceSlice<T>(T[] Items, long? NextAfter);

    private static AccountBridgeHostException SpaceError(string code, bool retryable = false) =>
        new("socialSpaces." + code, retryable);

    internal static bool IsCoreSpaceTargetWrite(JsonElement payload) =>
        payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("operation", out var operation) &&
        operation.ValueKind == JsonValueKind.String && operation.GetString() switch
        {
            "remove" or "transfer" => payload.TryGetProperty("manageRef", out var member) && member.ValueKind == JsonValueKind.String,
            "invite" => payload.TryGetProperty("candidateRef", out var candidate) && candidate.ValueKind == JsonValueKind.String,
            _ => false
        };

    internal static string ParseCorePartyDeactivation(JsonElement payload)
    {
        var input = new SpaceInput(payload);
        _ = input.Choice("operation", "deactivate");
        _ = input.Choice("kind", "PARTY");
        var key = input.Key("spaceKey");
        input.Finish();
        return key;
    }

    internal async Task<object> ReadCoreSpaceAsync(ScmOAuthSession session, JsonElement payload, Action current,
        CancellationToken token, Action<string>? openingPartyHistory = null)
    {
        var input = new SpaceInput(payload);
        var operation = input.Text("operation", 24);
        if (operation is "invitations" or "inviteCandidates")
        {
            var after = input.Number("after", 0, long.MaxValue, 0);
            var limit = (int)input.Number("limit", 1, 100, 20);
            if (operation == "invitations")
            {
                input.Finish();
                return ReadSlice(await CoreSpaceRequestAsync(session, HttpMethod.Get,
                    CoreSpacesPath + "invitations/received" + SpacePage(after, limit), current, token),
                    limit, row =>
                    {
                        var request = ReadSpaceRequest(row.GetProperty("request"), "INVITE");
                        return new CoreSpaceInvitation(SpaceKind(row), SpaceKey(row, "spaceKey"),
                            SpaceText(row, "spaceName", 64, true)!, request);
                    });
            }

            var candidateKind = input.Choice("kind", "GROUP", "PARTY");
            var candidateKey = input.Key("spaceKey");
            input.Finish();
            if (!UnifiedDirectEnabled) throw SpaceError("scope_required");
            var friends = await CoreSpaceRequestAsync(session, HttpMethod.Get, CoreFriendsPath +
                FormattableString.Invariant($"?before={after}&limit={limit}"), current, token, scope: "social.chat.read");
            var items = SpaceArray(friends.GetProperty("items"), limit)
                .Select(row => new CoreSpaceInviteCandidate(SpaceLong(row, "targetId"),
                    SpaceText(row, "targetName", 200) ?? "", SpaceText(row, "targetHandle", 128))).ToArray();
            var next = SpaceOptionalLong(friends, "nextBefore", 0);
            if (next is > 0 && (items.Length == 0 || after > 0 && next >= after)) throw new JsonException();
            var members = await ReadCoreSpaceMembersAsync(session, candidateKind, candidateKey, current, token);
            return new CoreSpaceCandidates(new(items, next == 0 ? null : next), members, after);
        }

        var kind = input.Choice("kind", "GROUP", "PARTY");
        var path = CoreSpacesPath + kind;
        if (operation == "list")
        {
            var after = input.Number("after", 0, long.MaxValue, 0);
            var limit = (int)input.Number("limit", 1, 100, 20);
            input.Finish();
            return ReadSlice(await CoreSpaceRequestAsync(session, HttpMethod.Get, path + SpacePage(after, limit), current, token),
                limit, row => ReadSpace(row, kind));
        }

        var key = input.Key("spaceKey");
        path += "/" + key;
        switch (operation)
        {
            case "get":
                input.Finish();
                return ReadSpace(await CoreSpaceRequestAsync(session, HttpMethod.Get, path, current, token), kind, key);
            case "members":
                input.Finish();
                var space = ReadSpace(await CoreSpaceRequestAsync(session, HttpMethod.Get, path, current, token), kind, key);
                return new CoreSpaceRoster(space.ActorId,
                    await ReadCoreSpaceMembersAsync(session, kind, key, current, token));
            case "history":
                var after = input.Number("after", 0, long.MaxValue, 0);
                var before = input.Number("before", 0, long.MaxValue, 0);
                var limit = (int)input.Number("limit", 1, 100, 20);
                // D413: a background check of the newest message is not opening the
                // room, so it never selects the party for presence or keepalive.
                var passive = input.Flag("passive");
                if (after > 0 && before > 0 || passive && (after > 0 || before > 0 || limit != 1)) throw SpaceError("invalid_request");
                input.Finish();
                if (kind == "PARTY" && !passive)
                {
                    current();
                    openingPartyHistory?.Invoke(key);
                }
                var raw = await CoreSpaceRequestAsync(session, HttpMethod.Get, path + "/chat/history" +
                    SpacePage(after, limit) + FormattableString.Invariant($"&before={before}"), current, token);
                var latest = SpaceLong(raw, "latestSequence", 0);
                var lastRead = SpaceLong(raw, "lastReadSequence", 0);
                var messages = SpaceArray(raw.GetProperty("messages"), limit).Select(ReadSpaceMessage).ToArray();
                if (lastRead > latest || messages.Any(m => m.Sequence > latest ||
                    (after > 0 && m.Sequence <= after) || (before > 0 && m.Sequence >= before)) ||
                    messages.Zip(messages.Skip(1)).Any(pair => pair.First.Sequence >= pair.Second.Sequence))
                    throw new JsonException();
                var actor = SpaceLong(raw, "actorId");
                CoreSpaceMember[] members = [];
                if (!passive || messages.Any(message => message.SenderId != actor && string.IsNullOrEmpty(message.SenderName)))
                {
                    // The roster supplies the membership versions for display
                    // references and names for older history rows.
                    try
                    {
                        var roster = await ReadCoreSpaceMembersAsync(session, kind, key, current, token);
                        if (!passive) members = roster;
                        var names = roster.ToDictionary(member => member.UserId, member => member.Name);
                        messages = messages.Select(message => string.IsNullOrEmpty(message.SenderName)
                            ? message with { SenderName = names.GetValueOrDefault(message.SenderId) }
                            : message).ToArray();
                    }
                    catch (ScmApiAuthenticationException) { }
                    catch (AccountBridgeHostException error) when (error.Code is "socialSpaces.unavailable" or
                        "socialSpaces.forbidden" or "socialSpaces.rate_limited" ||
                        passive && error.Code == "socialSpaces.target_unavailable") { }
                    catch (Exception error) when (error is JsonException or FormatException or KeyNotFoundException or InvalidOperationException) { }
                }
                return new CoreSpaceHistory(SpaceLong(raw, "conversationId"), actor,
                    messages, latest, lastRead, members);
            case "applications" when kind == "PARTY":
                var applicationAfter = input.Number("after", 0, long.MaxValue, 0);
                var applicationLimit = (int)input.Number("limit", 1, 100, 20);
                input.Finish();
                return ReadSlice(await CoreSpaceRequestAsync(session, HttpMethod.Get,
                    path + "/applications" + SpacePage(applicationAfter, applicationLimit), current, token),
                    applicationLimit, row => ReadSpaceRequest(row, "APPLICATION"));
            default:
                throw SpaceError("invalid_request");
        }
    }

    internal Func<ScmOAuthSession, Action, CancellationToken, Task<object>> PrepareCoreSpaceWrite(JsonElement payload,
        Func<string, string, string, string?, long> resolve)
    {
        var input = new SpaceInput(payload);
        var operation = input.Text("operation", 24);
        var kind = input.Choice("kind", "GROUP", "PARTY");
        var key = operation == "create" ? null : input.Key("spaceKey");
        var path = CoreSpacesPath + kind + (key is null ? "" : "/" + key);
        if (operation is "create" or "update")
        {
            var name = input.Text("name", 64).Trim();
            var description = input.Text("description", 512, "").Trim();
            if (name.Length == 0) throw SpaceError("invalid_request");
            var joinMode = input.Choice("joinMode", "INVITE_ONLY", "APPROVAL");
            var capacity = (int)input.Number("capacity", 2, kind == "PARTY" ? 16 : 100);
            var ttl = input.OptionalNumber("ttlHours", 1, 24);
            if ((kind == "GROUP" && (joinMode != "INVITE_ONLY" || ttl is not null)) ||
                (ttl is not null && !PartyLifetimeHours.Contains((int)ttl.Value)))
                throw SpaceError("invalid_request");
            input.Finish();
            return async (session, current, token) => ReadSpace(
                await CoreSpaceRequestAsync(session, operation == "create" ? HttpMethod.Post : HttpMethod.Put,
                    path, current, token, new { name, description, joinMode, capacity, ttlHours = ttl }), kind, key);
        }

        string suffix;
        string? requestKind = null;
        object? body = null;
        string? clientId = null;
        string? targetRef = null;
        string? membershipVersion = null;
        switch (operation)
        {
            case "leave":
            case "close":
                suffix = operation;
                break;
            case "remove":
            case "transfer":
                suffix = operation == "remove" ? "members/remove" : "transfer";
                targetRef = input.Text("manageRef", 32);
                membershipVersion = input.Key("membershipVersion");
                break;
            case "invite":
                suffix = "invitations";
                requestKind = "INVITE";
                targetRef = input.Text("candidateRef", 32);
                break;
            case "apply" when kind == "PARTY":
                suffix = "applications";
                requestKind = "APPLICATION";
                break;
            case "decideInvitation":
            case "decideApplication" when kind == "PARTY":
                var invitation = operation == "decideInvitation";
                requestKind = invitation ? "INVITE" : "APPLICATION";
                var id = input.Number("requestId", 1);
                suffix = (invitation ? "invitations/" : "applications/") + id.ToString(CultureInfo.InvariantCulture) + "/decision";
                body = new { decision = input.Choice("decision", "ACCEPT", "REJECT") };
                break;
            case "send":
                suffix = "chat/messages";
                clientId = input.Text("clientMessageId", 80).Trim();
                var message = input.OptionalText("body", 1000)?.Trim();
                var confirmOnly = input.Flag("confirmOnly");
                var replyId = input.OptionalNumber("replyToId", 1);
                if (clientId.Length < 8 || clientId.Any(char.IsControl) ||
                    (!confirmOnly && string.IsNullOrWhiteSpace(message)) ||
                    (confirmOnly && message is null && replyId is not null))
                    throw SpaceError("invalid_request");
                body = new { clientMessageId = clientId, body = message, confirmOnly, replyToId = replyId };
                break;
            case "markRead":
                suffix = "chat/read";
                body = new { through = input.Number("through", 0) };
                break;
            default:
                throw SpaceError("invalid_request");
        }
        input.Finish();
        var candidate = operation == "invite";
        if (targetRef is not null) _ = resolve(kind, key!, targetRef, membershipVersion);
        return async (session, current, token) =>
        {
            var requestBody = body;
            if (targetRef is not null)
            {
                var userId = resolve(kind, key!, targetRef, membershipVersion);
                requestBody = candidate ? new { userId } : new { userId, membershipVersion };
            }
            var raw = await CoreSpaceRequestAsync(session, HttpMethod.Post, path + "/" + suffix, current, token, requestBody);
            if (requestKind is not null) return ReadSpaceRequest(raw, requestKind);
            if (clientId is not null)
            {
                var sent = ReadSpaceMessage(raw);
                if (sent.ClientMessageId != clientId) throw new JsonException();
                return sent;
            }
            if (operation == "markRead") return SpaceLong(raw, min: 0);
            return raw.GetBoolean();
        };
    }

    internal async Task<CoreSpaceMember[]> ReadCoreSpaceMembersAsync(ScmOAuthSession session, string kind,
        string key, Action current, CancellationToken token)
    {
        var raw = await CoreSpaceRequestAsync(session, HttpMethod.Get, CoreSpacesPath + kind + "/" + key + "/members",
            current, token);
        var members = SpaceArray(raw, kind == "PARTY" ? 16 : 100).Select(ReadSpaceMember).ToArray();
        if (members.Select(member => member.UserId).Distinct().Count() != members.Length) throw new JsonException();
        return members;
    }

    // The Core direct history route checks the relationship in both directions,
    // including when the pair has never had a conversation.
    internal async Task RequireCoreSpacePeerVisibleAsync(ScmOAuthSession session, long peer, Action current,
        CancellationToken token)
    {
        _ = await CoreSpaceRequestAsync(session, HttpMethod.Get, CoreFriendsPath +
            FormattableString.Invariant($"/dm/{peer}/messages?limit=1"), current, token, scope: "social.chat.read",
            peerVisibilityCheck: true);
    }

    internal async Task<bool> KeepCorePartyAliveAsync(ScmOAuthSession session, string key, long actor,
        Action current, CancellationToken token)
    {
        var members = await ReadCoreSpaceMembersAsync(session, "PARTY", key, current, token);
        var self = members.SingleOrDefault(member => member.UserId == actor);
        if (self is null) return false;
        var result = await CoreSpaceRequestAsync(session, HttpMethod.Post, CoreSpacesPath + "PARTY/" + key + "/keepalive",
            current, token, new { membershipVersion = self.MembershipVersion });
        return result.GetBoolean();
    }

    private async Task<JsonElement> CoreSpaceRequestAsync(ScmOAuthSession session, HttpMethod method, string endpoint,
        Action current, CancellationToken token, object? body = null, string? scope = null,
        bool peerVisibilityCheck = false)
    {
        if (!CoreSpacesEnabled) throw SpaceError("unavailable");
        var read = method == HttpMethod.Get;
        var requiredScope = scope ?? (read ? ScmOAuthOptions.CoreSpacesReadScope : ScmOAuthOptions.CoreSpacesWriteScope);
        if (!session.Capabilities.Contains(requiredScope, StringComparer.Ordinal)) throw SpaceError("scope_required");
        current();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        AccountBridgeHostException Uncertain() => SpaceError(read ? "unavailable" : "outcome_unknown", retryable: read);
        try
        {
            using var request = new HttpRequestMessage(method, new Uri(options.AuthorizationServerBaseUri, endpoint));
            if (body is not null) request.Content = JsonContent.Create(body);
            using var response = await scmHttpClient.SendAsync(request, session.AccessToken, deadline.Token,
                completionOption: HttpCompletionOption.ResponseHeadersRead);
            var result = await ReadCoreSpaceResponseAsync(response, read, peerVisibilityCheck, deadline.Token);
            current();
            return result;
        }
        // A 401 is an HttpRequestException too: it must reach reauthorization (and the
        // "update authorization" button), not read as unavailable or unknown.
        catch (ScmApiAuthenticationException) { throw; }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { throw Uncertain(); }
        catch (Exception error) when (error is HttpRequestException or IOException) { throw Uncertain(); }
    }

    internal static async Task<JsonElement> ReadCoreSpaceResponseAsync(HttpResponseMessage response,
        bool read, bool peerVisibilityCheck, CancellationToken token)
    {
        if (!response.IsSuccessStatusCode)
        {
            if (response.StatusCode == System.Net.HttpStatusCode.Conflict)
            {
                try
                {
                    using var conflict = await ReadSpaceDocumentAsync(response.Content, token);
                    var root = conflict.RootElement;
                    if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty("code", out var reason) &&
                        reason.ValueKind == JsonValueKind.String)
                    {
                        if (reason.ValueEquals("already_in_room")) throw SpaceError("already_in_room");
                        if (reason.ValueEquals("already_member")) throw SpaceError("already_member");
                        if (reason.ValueEquals("invitation_not_pending")) throw SpaceError("invitation_not_pending");
                    }
                }
                catch (Exception error) when (error is JsonException or IOException or HttpRequestException
                    or OperationCanceledException or InvalidOperationException)
                {
                    // The status is definitive even if the optional reason cannot be read.
                }
            }
            throw SpaceResponseError((int)response.StatusCode, read);
        }
        using var payload = await ReadSpaceDocumentAsync(response.Content, token);
        var data = payload.RootElement;
        var code = SpaceLong(data, "code", 0);
        if (peerVisibilityCheck && code == 1_004_025_001) throw SpaceError("peer_hidden");
        if (code != 0) throw SpaceResponseError(code, read);
        return data.GetProperty("data").Clone();
    }

    private static async Task<JsonDocument> ReadSpaceDocumentAsync(HttpContent content, CancellationToken token)
    {
        if (content.Headers.ContentLength > MaximumSpaceResponseBytes) throw new JsonException();
        using var input = await content.ReadAsStreamAsync(token);
        using var buffer = new MemoryStream();
        var block = new byte[8192];
        int length;
        while ((length = await input.ReadAsync(block, token)) != 0)
        {
            if (buffer.Length + length > MaximumSpaceResponseBytes) throw new JsonException();
            buffer.Write(block, 0, length);
        }
        buffer.Position = 0;
        return await JsonDocument.ParseAsync(buffer, cancellationToken: token);
    }

    private static Exception SpaceResponseError(long code, bool read) => code switch
    {
        401 => new ScmApiAuthenticationException(AccountBridgeStableErrors.ReauthorizationRequired),
        403 => SpaceError("forbidden"),
        404 => SpaceError("target_unavailable"),
        409 => SpaceError("conflict"),
        429 => SpaceError("rate_limited", retryable: true),
        400 or 422 or >= 1_000_000_000 => SpaceError("rejected"),
        _ => SpaceError(read ? "unavailable" : "outcome_unknown", retryable: read)
    };

    private static string SpacePage(long after, int limit) => FormattableString.Invariant($"?after={after}&limit={limit}");
    private static bool ValidSpaceKey(string value) => value.Length == 32 && value.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
    private static string SpaceKey(JsonElement row, string name) => SpaceText(row, name, 32, true) is { } value && ValidSpaceKey(value)
        ? value : throw new JsonException();
    private static string SpaceKind(JsonElement row)
    {
        var kind = SpaceText(row, "kind", 5, true);
        return kind is "GROUP" or "PARTY" ? kind : throw new JsonException();
    }
    private static bool TrySpaceLong(JsonElement field, out long value)
    {
        value = 0;
        return field.ValueKind switch
        {
            JsonValueKind.Number => field.TryGetInt64(out value),
            JsonValueKind.String => long.TryParse(field.GetString(), NumberStyles.None, CultureInfo.InvariantCulture, out value),
            _ => false
        };
    }
    private static long SpaceLong(JsonElement field, long min = 1) =>
        TrySpaceLong(field, out var value) && value >= min ? value : throw new JsonException();
    private static long SpaceLong(JsonElement row, string name, long min = 1) => SpaceLong(row.GetProperty(name), min);
    private static long? SpaceOptionalLong(JsonElement row, string name, long min = 1) =>
        row.TryGetProperty(name, out var value) && value.ValueKind != JsonValueKind.Null ? SpaceLong(value, min) : null;
    private static string? SpaceText(JsonElement row, string name, int max, bool required = false)
    {
        var value = row.TryGetProperty(name, out var field) && field.ValueKind != JsonValueKind.Null ? field.GetString() : null;
        if ((required && string.IsNullOrEmpty(value)) || value is not null &&
            (value.Length > max || value.Any(c => char.IsControl(c) && c is not ('\r' or '\n' or '\t'))))
            throw new JsonException();
        return value;
    }
    private static DateTimeOffset SpaceTime(JsonElement row, string name) => row.GetProperty(name).GetDateTimeOffset();
    private static DateTimeOffset? SpaceOptionalTime(JsonElement row, string name) =>
        row.TryGetProperty(name, out var field) && field.ValueKind != JsonValueKind.Null ? field.GetDateTimeOffset() : null;
    private static JsonElement.ArrayEnumerator SpaceArray(JsonElement array, int limit) =>
        array.GetArrayLength() <= limit ? array.EnumerateArray() : throw new JsonException();
    private static CoreSpaceSlice<T> ReadSlice<T>(JsonElement row, int limit, Func<JsonElement, T> parse) =>
        new(SpaceArray(row.GetProperty("items"), limit).Select(parse).ToArray(), SpaceOptionalLong(row, "nextAfter"));
    private static CoreSpace ReadSpace(JsonElement row, string kind, string? key = null)
    {
        var actual = SpaceKey(row, "spaceKey");
        var mode = SpaceText(row, "joinMode", 12, true);
        var capacity = SpaceLong(row, "capacity", 2);
        var expires = SpaceOptionalTime(row, "expiresAt");
        if (kind != SpaceKind(row) || (key is not null && key != actual) ||
            capacity > (kind == "PARTY" ? 16 : 100) ||
            (kind == "PARTY" ? expires is null || mode is not ("INVITE_ONLY" or "APPROVAL") :
                expires is not null || mode != "INVITE_ONLY")) throw new JsonException();
        return new(kind, actual, SpaceLong(row, "ownerId"), SpaceLong(row, "actorId"), SpaceText(row, "name", 64, true)!,
            SpaceText(row, "description", 512) ?? "", mode!, (int)capacity, expires, SpaceTime(row, "createdAt"));
    }
    private static CoreSpaceMember ReadSpaceMember(JsonElement row)
    {
        bool? online = row.TryGetProperty("onlineInRoom", out var field) && field.ValueKind != JsonValueKind.Null
            ? field.GetBoolean() : null;
        return new(SpaceLong(row, "userId"), row.GetProperty("owner").GetBoolean(), SpaceTime(row, "joinedAt"),
            SpaceKey(row, "membershipVersion"), online, SpaceText(row, "targetName", 200), SpaceText(row, "targetAvatar", 2048));
    }
    // Core keeps a retracted message in the history without its text.
    private static bool ReadRetracted(JsonElement row) =>
        row.TryGetProperty("retracted", out var field) && field.ValueKind == JsonValueKind.True;
    private static CoreSpaceMessage ReadSpaceMessage(JsonElement row)
    {
        var retracted = ReadRetracted(row);
        return new(SpaceLong(row, "id"), SpaceLong(row, "sequence"), SpaceLong(row, "senderId"),
            SpaceText(row, "clientMessageId", 80, true)!, retracted ? "" : SpaceText(row, "body", 1000, true)!,
            SpaceTime(row, "createdAt"), SpaceOptionalLong(row, "replyToId"), SpaceText(row, "senderName", 200),
            ReadSenderUtcOffsetMinutes(row), retracted);
    }
    private static CoreSpaceRequest ReadSpaceRequest(JsonElement row, string expectedKind)
    {
        var state = SpaceText(row, "state", 8, true);
        if (state is not ("PENDING" or "ACCEPTED" or "REJECTED") || SpaceText(row, "kind", 11, true) != expectedKind)
            throw new JsonException();
        return new(SpaceLong(row, "id"), expectedKind, SpaceLong(row, "actorId"), SpaceLong(row, "targetUserId"),
            state, SpaceTime(row, "createdAt"), SpaceTime(row, "expiresAt"));
    }

    // Consume operation-specific fields; the bridge never supplies arbitrary paths, bodies or actor IDs.
    private sealed class SpaceInput
    {
        private readonly Dictionary<string, JsonElement> _values = new(StringComparer.Ordinal);
        internal SpaceInput(JsonElement data)
        {
            if (data.ValueKind != JsonValueKind.Object) throw SpaceError("invalid_request");
            foreach (var field in data.EnumerateObject())
                if (_values.Count >= 12 || !_values.TryAdd(field.Name, field.Value)) throw SpaceError("invalid_request");
            _ = Number("schemaVersion", 1, 1, 1);
        }
        internal string Text(string key, int max, string? fallback = null) =>
            OptionalText(key, max) ?? fallback ?? throw SpaceError("invalid_request");
        internal string? OptionalText(string key, int max)
        {
            if (!_values.Remove(key, out var field) || field.ValueKind == JsonValueKind.Null) return null;
            var value = field.ValueKind == JsonValueKind.String ? field.GetString() : null;
            if (value is null || value.Length > max || value.Any(c => char.IsControl(c) && c is not ('\r' or '\n' or '\t')))
                throw SpaceError("invalid_request");
            return value;
        }
        internal long Number(string key, long min, long max = long.MaxValue, long? fallback = null) =>
            OptionalNumber(key, min, max) ?? fallback ?? throw SpaceError("invalid_request");
        internal long? OptionalNumber(string key, long min, long max = long.MaxValue)
        {
            if (!_values.Remove(key, out var field) || field.ValueKind == JsonValueKind.Null) return null;
            if (!TrySpaceLong(field, out var value) || value < min || value > max) throw SpaceError("invalid_request");
            return value;
        }
        internal bool Flag(string key)
        {
            if (!_values.Remove(key, out var field)) return false;
            return field.ValueKind switch { JsonValueKind.True => true, JsonValueKind.False => false, _ => throw SpaceError("invalid_request") };
        }
        internal string Choice(string key, params string[] options) => Text(key, 32) is { } value && options.Contains(value, StringComparer.Ordinal)
            ? value : throw SpaceError("invalid_request");
        internal string Key(string key) => Text(key, 32) is { } value && ValidSpaceKey(value)
            ? value : throw SpaceError("invalid_request");
        internal void Finish() { if (_values.Count != 0) throw SpaceError("invalid_request"); }
    }
}
