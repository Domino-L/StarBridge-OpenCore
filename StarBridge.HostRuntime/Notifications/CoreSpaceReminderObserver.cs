namespace StarBridge.HostRuntime.Notifications;

using System.Text.Json;
using StarBridge.NativeBridge;

/// The room reminder sources a sound and reminder card can come from.
internal interface IRoomReminderSource
{
    int FreshInvitations { get; }
    int FreshApplications { get; }
    /// D389: SCM Core group invitations, apart from room invitations (never Relay).
    int FreshGroupInvitations => 0;
    IReadOnlyList<string> FreshIds { get; }
    TimeSpan FreshLifetime { get; }
    bool ContainsAll(IEnumerable<string> ids);
    bool Observe(BridgeEnvelope request, BridgeEnvelope response, long generation);
    void Reset();
}

// D381: SCM Core group and room reminders, the Core counterpart of RoomAudioObserver.
// Observes only completed first-page socialSpaces.read pages of received invitations
// and of a PARTY's join requests. Never fetches data, keeps names or message content,
// or changes a space. Core pages carry no server clock, so a request is fresh only
// when a continuous observation of the same page did not list it and it was created
// recently by this machine's clock. A request announced once stays announced for that
// window, so pages answered out of order never repeat or retract its reminder.
internal sealed class CoreSpaceReminderObserver(TimeProvider? time = null) : IRoomReminderSource
{
    internal static readonly TimeSpan ContinuousWindow = TimeSpan.FromSeconds(120);
    internal static readonly TimeSpan RecentWindow = TimeSpan.FromMinutes(10);
    private const int MaxPages = 16;
    private const int MaxItems = 100;
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly Dictionary<string, (long Seen, HashSet<string> Ids)> _pages = new(StringComparer.Ordinal);
    private readonly Dictionary<string, long> _announced = new(StringComparer.Ordinal);
    private string? _owner;
    private long _generation;
    public int FreshInvitations { get; private set; }
    public int FreshApplications { get; private set; }
    public int FreshGroupInvitations { get; private set; }
    public IReadOnlyList<string> FreshIds { get; private set; } = [];
    public TimeSpan FreshLifetime { get; private set; } = TimeSpan.Zero;
    public bool ContainsAll(IEnumerable<string> ids) =>
        ids.All(id => Announced(id) || _pages.Values.Any(page => page.Ids.Contains(id)));
    public void Reset() { _owner = null; _pages.Clear(); _announced.Clear(); FreshIds = []; }
    private bool Announced(string id) =>
        _announced.TryGetValue(id, out var at) && _time.GetElapsedTime(at) < RecentWindow;

    /// The first page of received invitations, or of one PARTY's join requests.
    internal static bool Handles(BridgeEnvelope request) => Page(request) is not null;

    private static string? Page(BridgeEnvelope request)
    {
        if (request.Name != Account.AccountBridgeRequestNames.ReadCoreSpaces ||
            request.Payload.ValueKind != JsonValueKind.Object ||
            !request.Payload.TryGetProperty("operation", out var operation) || operation.ValueKind != JsonValueKind.String)
            return null;
        if (request.Payload.TryGetProperty("after", out var after) &&
            (after.ValueKind != JsonValueKind.Number || !after.TryGetInt64(out var cursor) || cursor != 0))
            return null;
        if (operation.GetString() == "invitations") return "invitations";
        if (operation.GetString() != "applications" ||
            !request.Payload.TryGetProperty("kind", out var kind) || kind.ValueKind != JsonValueKind.String ||
            kind.GetString() != "PARTY" ||
            !request.Payload.TryGetProperty("spaceKey", out var key) || key.ValueKind != JsonValueKind.String ||
            key.GetString() is not { Length: > 0 and <= 128 } spaceKey)
            return null;
        return "applications:" + spaceKey;
    }

    public bool Observe(BridgeEnvelope request, BridgeEnvelope response, long generation)
    {
        FreshInvitations = FreshApplications = FreshGroupInvitations = 0;
        FreshIds = [];
        if (Page(request) is not { } page) return false;
        if (request.SessionGeneration != generation) return false; // A late old owner must not reset the new owner.
        if (request.AccountContext is null) { Reset(); return false; }
        var owner = JsonSerializer.Serialize(request.AccountContext);
        if (_owner != owner || _generation != generation) { _pages.Clear(); _announced.Clear(); _owner = owner; _generation = generation; }
        // A failed page (for example a join-request page of a room this account no
        // longer owns) forgets only that page, so invitations keep their baseline.
        if (response.Status != "ok" || response.AccountContext != request.AccountContext ||
            response.SessionGeneration != generation) { _pages.Remove(page); return false; }
        try {
            var application = page != "invitations";
            var items = response.Payload.GetProperty("data").GetProperty("items");
            if (items.ValueKind != JsonValueKind.Array || items.GetArrayLength() > MaxItems) throw new JsonException();
            var now = _time.GetUtcNow();
            var candidates = new List<(string Id, DateTimeOffset Created, DateTimeOffset Expires, bool Group)>();
            foreach (var item in items.EnumerateArray()) {
                var row = application ? item : item.GetProperty("request");
                var expires = row.GetProperty("expiresAt").GetDateTimeOffset();
                var id = row.GetProperty("id").GetInt64().ToString(System.Globalization.CultureInfo.InvariantCulture);
                if (row.GetProperty("state").GetString() == "PENDING" && expires > now)
                    candidates.Add(((application ? page + ":" : "invite:") + id, row.GetProperty("createdAt").GetDateTimeOffset(), expires,
                        !application && item.GetProperty("kind").GetString() == "GROUP"));
            }
            if (candidates.Select(c => c.Id).Distinct(StringComparer.Ordinal).Count() != candidates.Count) throw new JsonException();
            var continuous = _pages.TryGetValue(page, out var previous) &&
                _time.GetElapsedTime(previous.Seen) <= ContinuousWindow;
            var fresh = continuous
                ? candidates.Where(c => !previous.Ids.Contains(c.Id) && !Announced(c.Id) && c.Created >= now - RecentWindow).ToArray()
                : [];
            foreach (var stale in _announced.Where(a => _time.GetElapsedTime(a.Value) >= RecentWindow).Select(a => a.Key).ToArray())
                _announced.Remove(stale);
            foreach (var item in fresh) _announced[item.Id] = _time.GetTimestamp();
            FreshGroupInvitations = fresh.Count(c => c.Group);
            FreshInvitations = application ? 0 : fresh.Length - FreshGroupInvitations;
            FreshApplications = application ? fresh.Length : 0;
            FreshIds = fresh.Select(c => c.Id).ToArray();
            FreshLifetime = fresh.Select(c => c.Expires - now).Append(TimeSpan.FromSeconds(10)).Min();
            // Consume even while muted, focused, cooling down or without an output device.
            _pages[page] = (_time.GetTimestamp(), candidates.Select(c => c.Id).ToHashSet(StringComparer.Ordinal));
            if (_pages.Count > MaxPages)
                _pages.Remove(_pages.Where(p => p.Key != page).MinBy(p => p.Value.Seen).Key);
            return fresh.Length != 0;
        } catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException or FormatException) {
            _pages.Remove(page); return false;
        }
    }
}
