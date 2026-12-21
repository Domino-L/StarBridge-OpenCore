using System.Globalization;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

/// <summary>
/// D434: the public rooms lobby on Hong Kong Java (ROOMS-ON-HK-JAVA-PLAN-074 §5.1).
/// Discover, direct join and the owner's listing (read, put, delete). Plain HTTP
/// status codes and JSON objects; errors carry {"code"} and reach the client as
/// roomLobby.&lt;code&gt;. Core spaces themselves stay on their own path.
/// </summary>
public sealed partial class OAuthPkceClient
{
    private const string RoomLobbyPath = "app-api/starbridge/v1/rooms";
    private const int MaximumLobbyResponseBytes = 256 * 1024;
    private static readonly Regex LobbyTagId = new(@"\A[a-z0-9_.-]{1,48}\z");
    private static readonly Regex LobbyMembershipVersion = new(@"\A[0-9a-fA-F]{32}\z");

    private static readonly HashSet<string> LobbyCodes = new(StringComparer.Ordinal)
    {
        "room_service_unavailable", "room_not_found", "approval_required", "friends_only", "room_full",
        "recruitment_closed", "already_in_room", "already_member", "listing_limit", "listing_not_found",
        "not_owner", "invalid_request", "rate_limited", "insufficient_scope"
    };

    internal sealed record RoomLobbyCall(string Name, HttpMethod Method, string RelativePath, bool Write,
        Dictionary<string, object?>? Body = null, string? Key = null)
    {
        internal string Scope => Write ? ScmOAuthOptions.CoreSpacesWriteScope : ScmOAuthOptions.CoreSpacesReadScope;
    }

    internal static AccountBridgeHostException LobbyError(string code, bool retryable = false) =>
        new("roomLobby." + code, retryable);

    /// <summary>Strict bridge payload parsing: missing, extra or mistyped fields are rejected.</summary>
    internal static RoomLobbyCall ParseRoomLobbyRequest(string name, JsonElement payload)
    {
        var input = new LobbyInput(payload);
        RoomLobbyCall call;
        switch (name)
        {
            case AccountBridgeRequestNames.DiscoverRoomLobby:
            {
                var limit = input.Number("limit", 1, 50);
                var cursor = input.OptionalText("cursor", 512);
                if (cursor is { Length: 0 }) throw LobbyError("invalid_request");
                call = new(name, HttpMethod.Get, RoomLobbyPath + ":discover?limit=" +
                    limit.ToString(CultureInfo.InvariantCulture) +
                    (cursor is null ? "" : "&cursor=" + Uri.EscapeDataString(cursor)), false);
                break;
            }
            case AccountBridgeRequestNames.JoinRoomLobby:
            {
                var key = input.Key();
                call = new(name, HttpMethod.Post, Room(key) + ":join", true, new(), key);
                break;
            }
            case AccountBridgeRequestNames.ReadRoomLobbyListing:
            {
                var key = input.Key();
                call = new(name, HttpMethod.Get, Room(key) + "/listing", false, Key: key);
                break;
            }
            case AccountBridgeRequestNames.WriteRoomLobbyListing:
            {
                var operation = input.Choice("operation", "put", "delete");
                var key = input.Key();
                if (operation == "delete")
                {
                    call = new(name, HttpMethod.Delete, Room(key) + "/listing", true, Key: key);
                    break;
                }
                var listing = input.Take("listing");
                call = new(name, HttpMethod.Put, Room(key) + "/listing", true,
                    ProjectListing(listing, request: true, LobbyError("invalid_request")), key);
                break;
            }
            default:
                throw LobbyError("unavailable");
        }
        input.Finish();
        return call;

        static string Room(string key) => RoomLobbyPath + "/" + Uri.EscapeDataString(key);
    }

    internal async Task<object> SendRoomLobbyAsync(ScmOAuthSession session, RoomLobbyCall call, Action current,
        CancellationToken token, Func<Task<Func<long, string?>?>> prepareOwnerRef)
    {
        if (!CoreSpacesEnabled) throw LobbyError("unavailable");
        if (!session.Capabilities.Contains(call.Scope, StringComparer.Ordinal)) throw LobbyError("insufficient_scope");
        current();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        // A write that may have reached Java is never replayed by Host.
        AccountBridgeHostException Uncertain() => call.Write
            ? LobbyError("outcome_unknown")
            : LobbyError("room_service_unavailable", retryable: true);
        try
        {
            using var request = new HttpRequestMessage(call.Method, new Uri(options.ResourceServerBaseUri, call.RelativePath));
            if (call.Body is not null)
                request.Content = new StringContent(JsonSerializer.Serialize(call.Body), Encoding.UTF8, "application/json");
            using var response = await scmHttpClient.SendAsync(request, session.AccessToken, deadline.Token,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw await LobbyFailureAsync(response, call.Write, deadline.Token).ConfigureAwait(false);
            object result;
            if (call.Method == HttpMethod.Delete)
            {
                if (response.StatusCode != HttpStatusCode.NoContent && response.StatusCode != HttpStatusCode.OK)
                    throw new JsonException("Unexpected listing delete status.");
                result = true;
            }
            else
            {
                if (response.Content.Headers.ContentLength > MaximumLobbyResponseBytes) throw new JsonException();
                using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
                    response.Content, deadline.Token, MaximumLobbyResponseBytes).ConfigureAwait(false);
                var root = document.RootElement;
                result = call.Name switch
                {
                    AccountBridgeRequestNames.DiscoverRoomLobby =>
                        await ProjectDiscoverAsync(root, prepareOwnerRef).ConfigureAwait(false),
                    AccountBridgeRequestNames.JoinRoomLobby => ProjectJoin(root),
                    _ => ProjectListing(root, request: false, new JsonException("Invalid listing."))
                };
                // A join or listing reply must be about the room that was asked for.
                if (call.Key is { } asked && result is Dictionary<string, object?> reply &&
                    !string.Equals(reply["spaceKey"] as string, asked, StringComparison.Ordinal))
                    throw new JsonException("Lobby reply names another room.");
            }
            current();
            return result;
        }
        // A 401 is an HttpRequestException too: keep it for the shared reauthorization path.
        catch (ScmApiAuthenticationException) { throw; }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { throw Uncertain(); }
        catch (Exception error) when (error is HttpRequestException or IOException) { throw Uncertain(); }
    }

    private static async Task<Exception> LobbyFailureAsync(HttpResponseMessage response, bool write,
        CancellationToken token)
    {
        var status = (int)response.StatusCode;
        if (status == 401) return new ScmApiAuthenticationException("Room lobby authorization rejected.");
        string? code = null;
        try
        {
            using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
                response.Content, token, 4096).ConfigureAwait(false);
            var root = document.RootElement;
            if (root.TryGetProperty("code", out var value) && value.ValueKind == JsonValueKind.String)
                code = value.GetString();
        }
        catch (Exception error) when (error is JsonException or AccountBridgeHostException or InvalidOperationException
            or DecoderFallbackException or HttpRequestException or IOException) { }

        if (code is not null && LobbyCodes.Contains(code))
        {
            var failure = LobbyError(code, retryable: code is "room_service_unavailable" or "rate_limited");
            if (status == 429 && RetryAfterSeconds(response) is { } seconds)
                ActivityBridgeErrors.Details(failure).RetryAfterSeconds = seconds;
            return failure;
        }
        if (status == 429)
        {
            var limited = LobbyError("rate_limited", retryable: true);
            if (RetryAfterSeconds(response) is { } seconds)
                ActivityBridgeErrors.Details(limited).RetryAfterSeconds = seconds;
            return limited;
        }
        if (status >= 500)
            return write ? LobbyError("outcome_unknown") : LobbyError("room_service_unavailable", retryable: true);
        return LobbyError("rejected");
    }

    private static int? RetryAfterSeconds(HttpResponseMessage response)
    {
        var header = response.Headers.RetryAfter;
        var delay = header?.Delta ?? (header?.Date is { } date ? date - DateTimeOffset.UtcNow : null);
        if (delay is not { } value) return null;
        var seconds = Math.Ceiling(value.TotalSeconds);
        return seconds < 0 ? 0 : seconds > 86_400 ? 86_400 : (int)seconds;
    }

    private static async Task<object> ProjectDiscoverAsync(JsonElement root, Func<Task<Func<long, string?>?>> prepareOwnerRef)
    {
        if (root.ValueKind != JsonValueKind.Object) throw new JsonException();
        if (!root.TryGetProperty("items", out var items) || items.ValueKind != JsonValueKind.Array ||
            items.GetArrayLength() > 50)
            throw new JsonException("Invalid lobby items.");
        var rows = new List<Dictionary<string, object?>>();
        var owners = new List<(Dictionary<string, object?> Row, long Id)>();
        foreach (var item in items.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object) throw new JsonException();
            var capacity = LobbyInt(item, "capacity", 1, 1000);
            var row = new Dictionary<string, object?>
            {
                ["spaceKey"] = LobbyKey(item, "spaceKey"),
                ["name"] = LobbyString(item, "name", 128, nullable: false),
                ["ownerDisplayName"] = LobbyString(item, "ownerDisplayName", 128, nullable: false),
                ["ownerAvatar"] = RsiAvatarImage.Validate(LobbyString(item, "ownerAvatar", 2048, nullable: true))?.AbsoluteUri,
                ["memberCount"] = LobbyInt(item, "memberCount", 0, capacity),
                ["capacity"] = capacity,
                ["admission"] = LobbyChoice(item, "admission", "direct", "approval"),
                ["eligibility"] = LobbyChoice(item, "eligibility", "everyone", "friends"),
                ["gameplayTagIds"] = LobbyTags(item, "gameplayTagIds"),
                ["contextTagIds"] = LobbyTags(item, "contextTagIds"),
                ["tagCatalogVersion"] = LobbyInt(item, "tagCatalogVersion", 1, int.MaxValue),
                ["language"] = LobbyString(item, "language", 16, nullable: false),
                ["voice"] = LobbyString(item, "voice", 16, nullable: false),
                ["recruitmentClosesAt"] = LobbyTime(item, "recruitmentClosesAt", nullable: true),
                // 11-29: null means the room never expires; it is still listed and joinable.
                ["expiresAt"] = LobbyTime(item, "expiresAt", nullable: true),
                ["updatedAt"] = LobbyTime(item, "updatedAt", nullable: false)
            };
            if (item.TryGetProperty("ownerScmUserId", out var owner) && owner.ValueKind == JsonValueKind.Number &&
                owner.TryGetInt64(out var ownerId) && ownerId > 0)
                owners.Add((row, ownerId));
            rows.Add(row);
        }
        var nextCursor = LobbyString(root, "nextCursor", 512, nullable: true, optional: true);
        if (owners.Count > 0 && await prepareOwnerRef().ConfigureAwait(false) is { } register)
        {
            foreach (var (row, ownerId) in owners)
                if (register(ownerId) is { } reference) row["ownerRef"] = reference;
        }
        return new Dictionary<string, object?>
        {
            ["items"] = rows,
            ["nextCursor"] = nextCursor
        };
    }

    private static object ProjectJoin(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) throw new JsonException();
        // 11-29: the same 32-hex string as Core's roster and keepalive; passed through, never a number.
        if (!root.TryGetProperty("membershipVersion", out var version) || version.ValueKind != JsonValueKind.String ||
            version.GetString() is not { } value || !LobbyMembershipVersion.IsMatch(value))
            throw new JsonException("Invalid membership version.");
        return new Dictionary<string, object?>
        {
            ["spaceKey"] = LobbyKey(root, "spaceKey"),
            ["membershipVersion"] = value
        };
    }

    /// <summary>
    /// The §5.1 A listing. As a request it is rebuilt from validated values (all fields
    /// required, nothing else, recruitment in the future); as a response it also carries
    /// spaceKey and updatedAt, and a recruitment time that may already have passed.
    /// </summary>
    private static Dictionary<string, object?> ProjectListing(JsonElement source, bool request, Exception invalid)
    {
        try
        {
            if (source.ValueKind != JsonValueKind.Object) throw new JsonException();
            string[] fields = ["public", "admission", "eligibility", "gameplayTagIds", "contextTagIds",
                "tagCatalogVersion", "language", "voice", "recruitmentClosesAt"];
            var names = source.EnumerateObject().Select(field => field.Name).ToArray();
            if (names.Distinct(StringComparer.Ordinal).Count() != names.Length) throw new JsonException();
            if (request && (names.Length != fields.Length || names.Any(name => !fields.Contains(name, StringComparer.Ordinal))))
                throw new JsonException();
            if (!source.TryGetProperty("public", out var isPublic) ||
                isPublic.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                throw new JsonException();
            var gameplay = LobbyTags(source, "gameplayTagIds");
            var context = LobbyTags(source, "contextTagIds");
            if (gameplay.Length is < 1 or > 3 || context.Length > 3 || gameplay.Length + context.Length > 5)
                throw new JsonException();
            var closes = LobbyTime(source, "recruitmentClosesAt", nullable: true);
            if (request && closes is not null && DateTimeOffset.Parse(closes, CultureInfo.InvariantCulture) <= DateTimeOffset.UtcNow)
                throw new JsonException();
            var listing = new Dictionary<string, object?>
            {
                ["public"] = isPublic.GetBoolean(),
                ["admission"] = LobbyChoice(source, "admission", "direct", "approval"),
                ["eligibility"] = LobbyChoice(source, "eligibility", "everyone", "friends"),
                ["gameplayTagIds"] = gameplay,
                ["contextTagIds"] = context,
                ["tagCatalogVersion"] = LobbyInt(source, "tagCatalogVersion", 1, int.MaxValue),
                // 11-29 (D435): the old room dialog's own choices, one to one:
                // "zh-en" is 中文 / English, "suggested" the old 建议语音. "optional"
                // stays readable for listings saved before.
                ["language"] = LobbyChoice(source, "language", "zh-CN", "en", "zh-en", "any"),
                ["voice"] = LobbyChoice(source, "voice", "required", "suggested", "optional", "none"),
                ["recruitmentClosesAt"] = closes
            };
            if (!request)
            {
                listing["spaceKey"] = LobbyKey(source, "spaceKey");
                listing["updatedAt"] = LobbyTime(source, "updatedAt", nullable: false);
            }
            return listing;
        }
        catch (Exception error) when (error is JsonException or FormatException or InvalidOperationException)
        {
            throw invalid;
        }
    }

    private static string LobbyKey(JsonElement row, string name) =>
        LobbyString(row, name, 32, nullable: false) is { } value && ValidSpaceKey(value) ? value : throw new JsonException();

    private static string? LobbyString(JsonElement row, string name, int max, bool nullable, bool optional = false)
    {
        if (!row.TryGetProperty(name, out var value))
            return optional ? null : throw new JsonException("Missing " + name + ".");
        if (value.ValueKind == JsonValueKind.Null && nullable) return null;
        if (value.ValueKind != JsonValueKind.String || value.GetString() is not { } text || text.Length > max ||
            text.Any(c => char.IsControl(c)))
            throw new JsonException("Invalid " + name + ".");
        return text;
    }

    private static string LobbyChoice(JsonElement row, string name, params string[] options) =>
        LobbyString(row, name, 32, nullable: false) is { } value && options.Contains(value, StringComparer.Ordinal)
            ? value : throw new JsonException("Invalid " + name + ".");

    private static int LobbyInt(JsonElement row, string name, int min, int max) =>
        row.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.Number &&
        value.TryGetInt32(out var number) && number >= min && number <= max
            ? number : throw new JsonException("Invalid " + name + ".");

    private static string[] LobbyTags(JsonElement row, string name)
    {
        if (!row.TryGetProperty(name, out var value) || value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > 5)
            throw new JsonException("Invalid " + name + ".");
        var tags = value.EnumerateArray().Select(tag => tag.ValueKind == JsonValueKind.String &&
            tag.GetString() is { } id && LobbyTagId.IsMatch(id) ? id : throw new JsonException("Invalid tag.")).ToArray();
        return tags.Distinct(StringComparer.Ordinal).Count() == tags.Length ? tags : throw new JsonException("Duplicate tag.");
    }

    private static string? LobbyTime(JsonElement row, string name, bool nullable)
    {
        var text = LobbyString(row, name, 40, nullable);
        if (text is null) return null;
        if (!DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var parsed))
            throw new JsonException("Invalid " + name + ".");
        return parsed.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);
    }

    // Consume the bridge payload field by field, as SpaceInput does for Core spaces.
    private sealed class LobbyInput
    {
        private readonly Dictionary<string, JsonElement> _values = new(StringComparer.Ordinal);

        internal LobbyInput(JsonElement data)
        {
            if (data.ValueKind != JsonValueKind.Object) throw LobbyError("invalid_request");
            foreach (var field in data.EnumerateObject())
                if (_values.Count >= 6 || !_values.TryAdd(field.Name, field.Value)) throw LobbyError("invalid_request");
            if (Number("schemaVersion", 1, 1) != 1) throw LobbyError("invalid_request");
        }

        internal JsonElement Take(string key) =>
            _values.Remove(key, out var value) ? value : throw LobbyError("invalid_request");

        internal string? OptionalText(string key, int max)
        {
            if (!_values.Remove(key, out var field) || field.ValueKind == JsonValueKind.Null) return null;
            return field.ValueKind == JsonValueKind.String && field.GetString() is { } value && value.Length <= max &&
                !value.Any(char.IsControl) ? value : throw LobbyError("invalid_request");
        }

        internal int Number(string key, int min, int max) =>
            _values.Remove(key, out var field) && field.ValueKind == JsonValueKind.Number &&
            field.TryGetInt32(out var value) && value >= min && value <= max ? value : throw LobbyError("invalid_request");

        internal string Choice(string key, params string[] options) =>
            OptionalText(key, 32) is { } value && options.Contains(value, StringComparer.Ordinal)
                ? value : throw LobbyError("invalid_request");

        internal string Key() =>
            OptionalText("spaceKey", 32) is { } value && ValidSpaceKey(value) ? value : throw LobbyError("invalid_request");

        internal void Finish()
        {
            if (_values.Count != 0) throw LobbyError("invalid_request");
        }
    }
}
