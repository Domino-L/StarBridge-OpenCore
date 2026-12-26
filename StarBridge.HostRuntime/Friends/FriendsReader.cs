namespace StarBridge.HostRuntime.Friends;

using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.PartyRooms;

// A scoped projection: internal account IDs, presence and raw URLs never cross the bridge.
internal sealed record FriendView(string Callsign, string GameId, string Relationship,
    string? AvatarImageData, DateTimeOffset UpdatedAt)
{
    [JsonIgnore] public string AccountId { get; init; } = "";
    [JsonIgnore] public string? AvatarSourceUrl { get; init; }
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public bool IdentityUnavailable { get; init; }
    [JsonIgnore] public string? ObservedPresence { get; init; }
    // False when Relay cannot deliver a request to this search result.
    [JsonIgnore] public bool Addable { get; init; } = true;
    [JsonIgnore] public bool Blockable { get; init; } = true;
    // False for a friend confirmed by search only: chat needs the identity the friend list holds.
    [JsonIgnore] public bool ChatAvailable { get; init; } = true;
    public string? TargetRef { get; init; }
    public string? ConversationKey { get; init; }
    public string? ChatTargetRef { get; init; }
    public string[] Actions { get; init; } = [];
    public FriendSharedWire? Shared { get; init; }
    public FriendSharedLabels? SharedLabels => FriendSharedLabels.From(Shared);
}
internal sealed record FriendDisplayNames(string En, string? ZhHans, string? ZhHant = null);
internal sealed record FriendSharedLabels(FriendDisplayNames? Ship, FriendDisplayNames? Location)
{
    internal static FriendSharedLabels? From(FriendSharedWire? shared)
    {
        if (shared is null) return null;
        var ship = string.IsNullOrWhiteSpace(shared.Ship) ? null : Presence.GameLogSessionTracker.FindSharedShipName(shared.Ship);
        var location = string.IsNullOrWhiteSpace(shared.Location) ? null : Presence.GameLogSessionTracker.FindSharedLocationName(shared.Location);
        return ship is null && location is null ? null : new(
            ship is null ? null : new(ship.EnglishName, ship.ChineseName, ship.TraditionalChineseName),
            location is null ? null : new(location.EnglishName, location.ChineseName));
    }
}
internal sealed record FriendsView(string? Query, DateTimeOffset? RefreshedAt,
    FriendView[] Friends, FriendView[] Incoming, FriendView[] Outgoing, FriendView[] Blocked,
    FriendView[] Results)
{
    public int SchemaVersion => 1;
}

internal sealed partial class FriendsReader : IDisposable
{
    internal const int MaxBytes = 2 * 1024 * 1024;
    private readonly Uri _origin;
    private readonly HttpClient _http;
    /// <summary>Realtime protocol v1 connection, used for activity waits when the
    /// relay offers it; absent or unhealthy means the HTTP long polls as before.</summary>
    internal StarBridge.HostRuntime.Realtime.RelayRealtimeClient? RealtimeClient { get; }
    /// <summary>Local gateway lifecycle codes (see RealtimeGatewayJournal).</summary>
    internal Action<string, string>? RealtimeDiagnostic
    {
        init { _activityDiagnostic = value; if (RealtimeClient is { } client) client.Diagnostic = value; }
    }
    internal FriendsReader(Uri origin, HttpMessageHandler? handler = null, bool realtime = false,
        Func<Uri, CancellationToken, Task<byte[]?>>? rsiAvatarDownload = null)
    {
        if (!origin.IsAbsoluteUri || origin.UserInfo.Length != 0 || origin.Query.Length != 0 ||
            origin.Fragment.Length != 0 || (origin.Scheme != "https" && !(origin.Scheme == "http" && origin.IsLoopback)))
            throw new ArgumentException("A trusted Relay origin is required.", nameof(origin));
        _origin = origin;
        _rsiAvatarDownload = rsiAvatarDownload ?? RsiAvatarImage.DownloadAsync;
        _http = new(new RelayServicePolicy.Guard(handler ?? new HttpClientHandler {
            AllowAutoRedirect = false,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate | DecompressionMethods.Brotli
        })) { Timeout = TimeSpan.FromSeconds(12) };
        Support.RelayClientVersion.Apply(_http);
        if (realtime) RealtimeClient = new StarBridge.HostRuntime.Realtime.RelayRealtimeClient(origin, handler);
    }

    internal static string? ParseQuery(JsonElement payload)
    {
        try
        {
            var names = payload.EnumerateObject().Select(p => p.Name).ToArray();
            if (names.Distinct().Count() != names.Length || names.Any(n => n is not ("schemaVersion" or "query" or "cachedDisplayProgress" or "pagedResponse")) ||
                payload.GetProperty("schemaVersion").GetInt32() != 1) throw InvalidRequest();
            if (payload.TryGetProperty("cachedDisplayProgress", out var progress) &&
                progress.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw InvalidRequest();
            if (payload.TryGetProperty("pagedResponse", out var paged) && paged.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw InvalidRequest();
            if (!payload.TryGetProperty("query", out var value)) return null;
            var query = value.GetString()?.Trim();
            if (query is null || query.Length is < 2 or > 128 || query.Any(char.IsControl) || WantsCachedDisplay(payload)) throw InvalidRequest();
            return query;
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        { throw InvalidRequest(); }
    }

    internal static bool WantsCachedDisplay(JsonElement payload) =>
        payload.TryGetProperty("cachedDisplayProgress", out var progress) && progress.ValueKind == JsonValueKind.True;
    internal static bool WantsPagedResponse(JsonElement payload) =>
        payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("pagedResponse", out var paged) && paged.ValueKind == JsonValueKind.True;

    internal async Task<FriendsView> ReadAsync(string bearer, string? query, CancellationToken token, string scope = "", bool observePresence = false, bool sharing = false, bool issueTargets = true)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        // Only the enabled authenticated activity observer may request friend presence. Search never does.
        var path = query is null ? "/api/friends?includePresence=" + (observePresence ? "true" : "false") +
            (sharing ? "&includeSharing=true" : "") :
            "/api/friends/search?includePresence=false&q=" + Uri.EscapeDataString(query);
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, path));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        if (query is null) Support.LastOnlineDays.Apply(request);
        var probePhase = FriendsProbePhase.RelayHttp;
        var probeStatus = 0;
        try
        {
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            probeStatus = (int)response.StatusCode;
            // A missing ACTIVE Link is not proof that the SCM login expired.
            if (response.StatusCode == HttpStatusCode.Unauthorized) throw new AccountBridgeHostException("friends.identity_unavailable");
            if (response.StatusCode == HttpStatusCode.Forbidden) throw new AccountBridgeHostException("friends.forbidden");
            if (!response.IsSuccessStatusCode) throw FriendsReadFailures.FromStatus(response.StatusCode);
            probePhase = FriendsProbePhase.RelayProjection;
            if (response.Content.Headers.ContentLength > MaxBytes) throw Invalid();
            using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream();
            var chunk = new byte[8192];
            int count;
            while ((count = await stream.ReadAsync(chunk, deadline.Token)) != 0)
            {
                if (buffer.Length + count > MaxBytes) throw Invalid();
                buffer.Write(chunk, 0, count);
            }
            var view = Parse(buffer.ToArray(), query, observePresence, sharing);
            FriendsReadProbeDiagnostics.Record(probePhase, probeStatus);
            return issueTargets ? IssueTargets(view, bearer, scope) : view;
        }
        catch (OperationCanceledException error) when (!token.IsCancellationRequested)
        {
            FriendsReadProbeDiagnostics.Record(probePhase, probeStatus, error);
            throw FriendsReadFailures.FromTransport(error, token);
        }
        catch (Exception error) when (error is HttpRequestException or IOException)
        {
            FriendsReadProbeDiagnostics.Record(probePhase, probeStatus, error);
            throw FriendsReadFailures.FromTransport(error, token);
        }
        catch (Exception error)
        {
            FriendsReadProbeDiagnostics.Record(probePhase, probeStatus, error);
            throw;
        }
    }

    internal static FriendsView Parse(byte[] json, string? query = null, bool observePresence = false, bool sharing = false)
    {
        try
        {
            if (json.Length > MaxBytes) throw Invalid();
            using var document = JsonDocument.Parse(json);
            RejectDuplicates(document.RootElement);
            var root = document.RootElement;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            FriendView[] Read(string key, bool wrapped, string? expected = null)
            {
                var array = root.GetProperty(key);
                if (array.GetArrayLength() > (wrapped ? 2000 : 20)) throw Invalid();
                return array.EnumerateArray().Select(entry =>
                {
                    var user = wrapped ? entry.GetProperty("user") : entry;
                    var id = Text(user, "accountId", 256);
                    if (string.IsNullOrWhiteSpace(id) || !seen.Add(id)) throw Invalid();
                    var relation = Text(user, "relationshipState", 64);
                    if (relation is not ("none" or "friend" or "incoming" or "outgoing" or "blocked")) relation = "unknown";
                    if (expected is not null && relation != expected && relation != "unknown") throw Invalid();
                    return new FriendView(Text(user, "callsign", 512), Text(user, "gameId", 512), relation,
                        user.TryGetProperty("avatarImageData", out var avatar) && avatar.ValueKind == JsonValueKind.String
                            ? RoomAvatarProjection.Normalize(avatar.GetString(), 512 * 1024) : null,
                        wrapped ? entry.GetProperty("relationshipUpdatedAt").GetDateTimeOffset() : user.GetProperty("lastUpdated").GetDateTimeOffset()) {
                            AccountId = id,
                            Shared = sharing && query is null && expected == "friend" ? ParseShared(user) : null,
                            ObservedPresence = observePresence && query is null && expected == "friend"
                                ? ReadObservedPresence(user) : null
                        };
                }).ToArray();
            }
            if (query is not null) return new(query, null, [], [], [], [], Read("results", false));
            return new(null, root.GetProperty("refreshedAt").GetDateTimeOffset(),
                Read("friends", true, "friend"), Read("incomingRequests", true, "incoming"),
                Read("outgoingRequests", true, "outgoing"), Read("blockedUsers", true, "blocked"), []);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException)
        { throw Invalid(); }
    }

    private static string Text(JsonElement value, string name, int max)
    {
        var text = value.GetProperty(name).GetString() ?? "";
        if (text.Length > max || text.Any(char.IsControl)) throw Invalid();
        return text;
    }
    private static string? ReadObservedPresence(JsonElement user)
    {
        // The explicit six-field projection supersedes the old UI fallback.
        // Empty/redacted shared presence is unknown, not a real offline event.
        if (user.TryGetProperty("shared", out var shared) && shared.ValueKind != JsonValueKind.Null)
            return ParseShared(user)?.Presence;
        return user.TryGetProperty("presence", out var presence) && presence.ValueKind == JsonValueKind.String &&
            user.TryGetProperty("lastUpdated", out var updated) && updated.TryGetDateTimeOffset(out var at) && at != default
                ? Text(user, "presence", 64) : null;
    }

    private static FriendSharedWire? ParseShared(JsonElement user)
    {
        if (!user.TryGetProperty("shared", out var value) || value.ValueKind == JsonValueKind.Null) return null;
        var shared = value.Deserialize<FriendSharedWire>(Privacy.LocalPrivacyStore.Json) ?? throw Invalid();
        var hour = Support.LastOnlineDays.ParseHour(shared.LastOnlineHour);
        if (shared.LastOnlineDays is not null || shared.LastOnlineHour is not null && hour is null ||
            shared.Presence is not (null or "AppOnline" or "InGame" or "Away" or "Offline") ||
            new[] { shared.ServerId, shared.ServerRegion, shared.Ship, shared.Location }.Any(v => v is not null && (v.Length > 512 || v.Any(char.IsControl))) ||
            shared.LastOnlineAt is { } seen && (seen <= DateTimeOffset.UnixEpoch || seen > DateTimeOffset.UtcNow.AddMinutes(1))) throw Invalid();
        // Only the local calendar day count crosses the bridge; neither the relay hour nor the precise time does.
        // A relay that knows the hour contract (key present, even null) is authoritative: no legacy fallback.
        var legacy = value.TryGetProperty(Support.LastOnlineDays.HourField, out _) ? null : shared.LastOnlineAt;
        return shared with { LastOnlineHour = null, LastOnlineAt = null,
            LastOnlineDays = Support.LastOnlineDays.Resolve(hour, legacy, DateTimeOffset.UtcNow) };
    }
    private static void RejectDuplicates(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw Invalid();
                RejectDuplicates(property.Value);
            }
        }
        else if (value.ValueKind == JsonValueKind.Array)
            foreach (var item in value.EnumerateArray()) RejectDuplicates(item);
    }
    private static AccountBridgeHostException Invalid() => new("friends.data_invalid");
    private static AccountBridgeHostException InvalidRequest() => new("friends.invalid_request");
    public void Dispose()
    {
        RealtimeClient?.Dispose();
        _http.Dispose();
    }
}
