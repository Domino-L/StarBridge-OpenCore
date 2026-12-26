using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Records;

// Consumes the same local events as presence. Physical positions refer to
// bytes in the log; the source fingerprint survives Game.log archive rotation.
internal sealed class GameplayLogObservation(Action<GameplayRecordChange> emit, TimeZoneInfo zone)
{
    private static readonly Lazy<GameLogLocationNameIndex> Locations = new(GameLogLocationNameIndex.Load);
    internal static readonly Regex Destroyed = new(
        @"<Vehicle Destroyed>.*?\b(?<model>[A-Za-z][A-Za-z0-9_]*)_(?<id>[0-9]{1,20})\b.*?\(owner player\s+\[(?<owner>[^\]]+)\](?:,\s*driver\s*\[[0-9]+\])?\).*?\breason\s*\[(?<reason>[^\]]*)\]",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));
    private static readonly Regex LegacyDeath = new(
        @"<Actor Death>.*?\b(?:CActor::Kill:\s*'(?<victim>[^']+)'|victim\s*\[(?<victim>[^\]]+)\])",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    internal static readonly Regex LogShipClass = new(
        @"^(AEGS|ANVL|ARGO|BANU|CNOU|CRUS|DRAK|ESPR|GAMA|GRIN|KRIG|MISC|MRAI|ORIG|RSI|TMBL|XIAN|XNAA)_[A-Za-z0-9_]{2,60}$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private string? _source;
    private GameplayShip? _ship;
    private GameplayPlace? _place;
    private (DateTimeOffset At, string Position)? _boarding;
    private readonly List<(DateTimeOffset At, string Position, GameplayPlace Place)> _pendingPlaces = [];
    private (DateTimeOffset At, GameplayPlace Origin, GameplayShip Ship, int Jumps)? _journey;
    private readonly HashSet<DateOnly> _loggedDays = [];
    private readonly HashSet<(DateOnly Day, string Instance)> _routedShips = [];
    private readonly Dictionary<string, DateTimeOffset> _routes = new(StringComparer.Ordinal);
    private readonly Dictionary<string, bool> _knownOwners = new(StringComparer.Ordinal);
    private bool _driver;
    private bool _confirmedDriver;
    private readonly List<GameplayRecordChange> _pendingLegs = [];
    private bool _dead;
    private GameplayPlace? _lastVisit;

    internal void Reset()
    {
        _source = null;
        _loggedDays.Clear();
        DropOccupancy();
    }

    internal void DropOccupancy()
    {
        _loggedDays.Clear();
        _routedShips.Clear();
        _routes.Clear();
        _knownOwners.Clear();
        _ship = null;
        _boarding = null;
        _pendingPlaces.Clear();
        _journey = null;
        _driver = false;
        _confirmedDriver = false;
        _pendingLegs.Clear();
        _dead = false;
        _place = _lastVisit = null;
    }

    internal bool SelectedRoute(string instance, DateTimeOffset? at) =>
        at is { } arrival && _routes.TryGetValue(instance, out var selected) && arrival >= selected &&
        arrival - selected <= TimeSpan.FromHours(2);

    internal void SourceLine(ReadOnlySpan<byte> line)
    {
        if (_source is not null || line.Length < 22 || line[0] != (byte)'<') return;
        var end = line.IndexOf((byte)'>');
        if (end is >= 20 and <= 40 && DateTimeOffset.TryParse(Encoding.ASCII.GetString(line[1..end]),
            CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out _))
            _source = Convert.ToHexString(SHA256.HashData(line));
    }

    private string Position(long offset) => _source + ":" + offset.ToString(CultureInfo.InvariantCulture);

    internal void Observe(string line, long offset, DateTimeOffset at, bool capture, string? handle,
        FleetEvent? e = null, string? region = null, bool disconnected = false, string? playerId = null)
    {
        if (offset < 0 || handle is null || _source is null) return;
        var position = Position(offset);
        void Add(string kind, GameplayShip? ship = null, GameplayPlace? place = null, string? category = null,
            long seconds = 0, GameplayLegDraft? leg = null, DateTimeOffset? since = null) =>
            Publish(new(at, position, kind, ship, place, category, seconds, leg, since));
        void Publish(GameplayRecordChange change)
        {
            if (capture) emit(change);
        }
        void EndShip()
        {
            if (_boarding is { } start && _ship is { } ship && at > start.At)
                Add("time", ship, seconds: (long)(at - start.At).TotalSeconds, since: start.At);
            _ship = null;
            _boarding = null;
            _pendingPlaces.Clear();
            _driver = false;
            _confirmedDriver = false;
            _pendingLegs.Clear();
            _journey = null;
        }
        void Bind(GameplayShip ship)
        {
            if (_ship is { } previous && (previous.Model != ship.Model ||
                previous.Instance is not null && previous.Instance != ship.Instance)) EndShip();
            var needsBoardInstance = _ship?.Instance is null;
            _ship = ship;
            if (ship.Instance is { } instance && ship.Own is { } owner) _knownOwners[instance] = owner;
            if (_boarding is { } board && ship.Instance is not null)
            {
                if (needsBoardInstance && ship.Own == true) Publish(new(board.At, board.Position, "board-instance", ship));
                foreach (var visit in _pendingPlaces)
                    Publish(new(visit.At, visit.Position, "place-instance", ship, visit.Place));
                _pendingPlaces.Clear();
            }
        }
        void Death()
        {
            EndShip();
            if (!_dead) Add("deaths");
            _dead = true;
            _place = _lastVisit = null;
        }

        var localDay = LocalRecordsRuntime.Date(at, zone);
        if (capture && _loggedDays.Add(localDay)) Add("login");
        if (disconnected)
        {
            EndShip();
            _place = _lastVisit = null;
            _dead = false;
            return;
        }
        if (region is not null) Add("region", category: region);
        if (line.Contains("<Vehicle Destroyed>", StringComparison.OrdinalIgnoreCase) &&
            Destroyed.Match(line) is { Success: true } destroyed &&
            OwnedByLocal(destroyed.Groups["owner"].Value, handle, playerId) &&
            LocalShipRecords.Model(destroyed.Groups["model"].Value) is { } destroyedModel)
        {
            var id = destroyed.Groups["id"].Value;
            Add("destroy", new(destroyedModel, id, true), category: Reason(destroyed.Groups["reason"].Value));
            if (_ship?.Instance == id) EndShip();
        }
        // Legacy logs provide the local victim explicitly. Modern logs use the
        // existing parser's death/respawn evidence used by the personal stats.
        if (at.Year <= 2025 && line.Contains("<Actor Death>", StringComparison.OrdinalIgnoreCase) &&
            LegacyDeath.Match(line) is { Success: true } death && Same(death.Groups["victim"].Value, handle))
            Death();
        if (at.Year <= 2025 && _dead && e?.Type != FleetEventType.PlayerRespawned &&
            line.Contains("[CSessionManager::OnClientSpawned] Spawned!", StringComparison.OrdinalIgnoreCase))
        {
            Add("respawns");
            _dead = false;
        }
        if (e is null) return;

        var instance = e.ShipInstanceId is { Length: > 0 and <= 20 } idValue && idValue.All(char.IsAsciiDigit)
            ? idValue : null;
        // A ship newer than the catalog is still the ship that was flown: keep
        // the log's own class name rather than losing the drive and the jumps.
        var model = LocalShipRecords.Model(e.Ship) ??
            (instance is not null && e.Ship is { } raw && LogShipClass.IsMatch(raw) ? raw : null);
        var bound = model is not null && _ship?.Model == model ? _ship : null;
        bool? own = e.ShipOwner is { } owner ? Same(owner, handle) :
            instance is not null && _knownOwners.TryGetValue(instance, out var known) ? known : bound?.Instance is null || bound.Instance == instance ? bound?.Own : null;
        var identified = model is not null && instance is not null
            ? new GameplayShip(model, instance, own) : null;
        switch (e.Type)
        {
            case FleetEventType.PlayerEnteredShip when model is not null:
                if (_boarding is not null && bound is not null && bound.Own == own) break;
                EndShip();
                if (own is null) break;
                _ship = new(model, instance, own);
                _boarding = (at, position);
                Add("board", _ship);
                break;
            case FleetEventType.PlayerExitedShip:
                if (!GameLogSessionTracker.IsDifferentShipChannel(e.Ship, _ship?.Model)) EndShip();
                break;
            case FleetEventType.PlayerControllingShip:
            case FleetEventType.PlayerNavigationTargetChanged:
            case FleetEventType.PlayerShipControlSignal:
                if (model is not null && _ship is { } active && (active.Model != model ||
                    instance is not null && active.Instance is not null && active.Instance != instance))
                    EndShip();
                if (identified is not null) Bind(identified);
                // Choosing a quantum target is something the pilot does, so the
                // ship was flown even when the log never says who left the seat
                // (destroyed, or the game closed while seated).
                if (e.Type != FleetEventType.PlayerControllingShip && identified is not null && at.Year >= 2026 &&
                    line.Contains("<Player Selected Quantum Target - Local>", StringComparison.OrdinalIgnoreCase))
                {
                    _routes[identified.Instance!] = at;
                    if (_routedShips.Add((localDay, identified.Instance!))) Add("drive", identified, category: model);
                }
                if (e.Type == FleetEventType.PlayerControllingShip && identified is not null)
                {
                    _driver = true;
                    _confirmedDriver = true;
                    Add("drive", identified, category: model);
                }
                if (e.Type == FleetEventType.PlayerNavigationTargetChanged && line.Contains(
                    "<Player Selected Quantum Target - Local>", StringComparison.OrdinalIgnoreCase))
                {
                    // A modern local route selection starts a candidate. Only
                    // matching driver release can confirm an otherwise inferred pilot.
                    if (at.Year >= 2026 && identified is not null) _driver = true;
                    var originCode = e.NavigationOriginLocation ?? e.Location;
                    if (_driver && identified is not null && _journey is null &&
                        (originCode is null ? _place : Place(originCode)) is { } origin)
                        _journey = (at, origin, identified, 0);
                }
                break;
            case FleetEventType.PlayerStoppedDrivingShip:
                if (identified is not null && SameInstance(identified, _ship) && _driver)
                    foreach (var pending in _pendingLegs) Publish(pending);
                if (identified is not null) Bind(identified);
                if (model is not null) Add("drive", identified, category: model);
                EndShip();
                break;
            case FleetEventType.PlayerLocationChanged:
                var quantum = e.LocationEvidence == "Quantum arrival";
                // Inventory can revoke occupancy, so consume it before any visit.
                if (e.LocationEvidence == "Location inventory context") EndShip();
                if (quantum && identified is null) break;
                if (!quantum && e.LocationEvidenceScore < 90) break;
                var location = Place(quantum ? e.NavigationTarget : e.Location);
                if (quantum)
                {
                    if (SameInstance(identified, _ship) && _journey is { } running)
                        _journey = running with { Jumps = running.Jumps + 1 };
                    Add("quantum", identified, location);
                }
                if (location is null)
                {
                    if (quantum) _journey = null;
                    break;
                }
                _place = location;
                if (_lastVisit != location)
                {
                    _lastVisit = location;
                    var ownShip = quantum ? identified : null;
                    Add("place", ownShip, location);
                    if (capture && _ship is { Own: true, Instance: null } && _pendingPlaces.Count < 200)
                        _pendingPlaces.Add((at, position, location));
                }
                if (quantum && _journey is { } leg && leg.Origin != location &&
                    SameInstance(identified, leg.Ship) && SameInstance(_ship, leg.Ship) && _driver && at > leg.At)
                {
                    var completed = new GameplayRecordChange(at, position, "leg", identified, location,
                        Leg: new(leg.Origin, location, (long)(at - leg.At).TotalSeconds, leg.Jumps), Since: leg.At);
                    if (_confirmedDriver) Publish(completed);
                    else if (capture && _pendingLegs.Count < 256) _pendingLegs.Add(completed);
                    _journey = null;
                }
                break;
            case FleetEventType.PlayerDowned:
                Add("downs");
                EndShip();
                break;
            case FleetEventType.PlayerDied:
                Death();
                break;
            case FleetEventType.PlayerRespawned:
                EndShip();
                Add("respawns");
                _dead = false;
                break;
            case FleetEventType.PlayerOffline:
                EndShip();
                _place = _lastVisit = null;
                break;
        }
    }

    private static bool SameInstance(GameplayShip? a, GameplayShip? b) =>
        a?.Instance is not null && b is not null && a.Instance == b.Instance && a.Model == b.Model;

    // Current logs print the owner of a destroyed vehicle as the numeric
    // playerGEID; older logs print the nickname. Both identify the local player
    // only when they equal the identity bound to this log session.
    private static bool OwnedByLocal(string owner, string handle, string? playerId) =>
        Same(owner, handle) || playerId is { Length: > 0 } &&
        owner.Length > 0 && owner.All(char.IsAsciiDigit) && playerId.All(char.IsAsciiDigit) &&
        owner.TrimStart('0') is { Length: > 0 } number &&
        number.Equals(playerId.TrimStart('0'), StringComparison.Ordinal);

    private static bool Same(string a, string b) => a.Equals(b, StringComparison.OrdinalIgnoreCase);

    internal static bool HasLocationCatalog => Locations.Value.HasCanonicalLocations;

    internal static GameplayPlace? Place(string? raw)
    {
        if (raw is null || raw.Length > 128 || !raw.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-'))
            return null;
        if (Locations.Value.FindCanonicalCode(raw) is not { } canonical) return null;
        var location = canonical.ToLowerInvariant();
        var system = Locations.Value.FindSystem(canonical);
        return new(location, system ?? "unknown");
    }

    private static string Reason(string reason)
    {
        if (reason.Contains("collision", StringComparison.OrdinalIgnoreCase) ||
            reason.Contains("impact", StringComparison.OrdinalIgnoreCase)) return "collision";
        if (reason.Contains("self destruct", StringComparison.OrdinalIgnoreCase) ||
            reason.Contains("selfdestruct", StringComparison.OrdinalIgnoreCase)) return "selfDestruct";
        if (reason.Contains("damage", StringComparison.OrdinalIgnoreCase) ||
            reason.Contains("weapon", StringComparison.OrdinalIgnoreCase)) return "damage";
        return "unknown";
    }
}
