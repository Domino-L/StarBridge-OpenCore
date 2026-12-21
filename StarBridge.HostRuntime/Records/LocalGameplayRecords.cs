using StarBridge.HostRuntime.Hangar;

namespace StarBridge.HostRuntime.Records;

internal sealed record GameplayPlace(string Id, string System);
internal sealed record GameplayShip(string Model, string? Instance, bool? Own);
internal sealed record GameplayLegDraft(GameplayPlace From, GameplayPlace To, long Seconds, int QuantumJumps);

internal sealed record GameplayRecordChange(DateTimeOffset At, string Position, string Kind,
    GameplayShip? Ship = null, GameplayPlace? Place = null, string? Category = null, long Seconds = 0,
    GameplayLegDraft? Leg = null, DateTimeOffset? Since = null);

internal sealed record GameplayVisit(DateOnly First, long Visits);

internal sealed class GameplayShipDay
{
    public long SecondsEstimate { get; set; }
    public long OthersSecondsEstimate { get; set; }
    public long Boardings { get; set; }
    public long OwnDestroyed { get; set; }
}

internal sealed class GameplayShipBreakdown
{
    // Complete means all accepted events for this retained day have model detail.
    // It does not assert that the source log observed every real-world voyage.
    public bool Complete { get; set; }
    public Dictionary<string, GameplayShipDay> Models { get; init; } = new(StringComparer.Ordinal);

    internal GameplayShipDay Ship(string model)
    {
        if (!Models.TryGetValue(model, out var row)) Models.Add(model, row = new());
        return row;
    }
}

internal sealed class GameplayRecordDay(DateOnly date)
{
    public int SchemaVersion { get; init; } = 1;
    public DateOnly Date { get; init; } = date;
    public Dictionary<string, long> Counts { get; init; } = new(StringComparer.Ordinal);
    public Dictionary<string, GameplayVisit> Places { get; init; } = new(StringComparer.Ordinal);
    public HashSet<string> Ships { get; init; } = new(StringComparer.Ordinal);
    public int LoginStreak { get; set; }
    // Null is unavailable, never a zero-filled pre-upgrade day. Old writers drop
    // this entire extension, so re-upgrading cannot silently certify a gap.
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public GameplayShipBreakdown? ShipBreakdown { get; set; }

    internal void Count(string key, long amount = 1) => Counts[key] = Counts.GetValueOrDefault(key) + amount;
}

internal sealed record GameplayLeg(string Ship, string From, string To, string FromSystem, string ToSystem,
    DateOnly Date, long Seconds, int QuantumJumps, string Source, string Position, int SchemaVersion = 1);

internal sealed partial class LocalShipRecords
{
    public SortedDictionary<DateOnly, GameplayRecordDay> GameplayDays { get; init; } = [];
    public Dictionary<string, DateOnly> GameplayReceipts { get; init; } = new(StringComparer.Ordinal);
    public List<GameplayLeg> Legs { get; init; } = [];
    public Dictionary<string, DateOnly> FirstVisits { get; init; } = new(StringComparer.Ordinal);

    internal bool Apply(LocalRecordsStore store, GameplayRecordChange change, LocalHangarSnapshot? hangar,
        TimeZoneInfo zone, string source, bool deferAssignment = false, DateOnly? oldest = null)
    {
        var day = LocalRecordsRuntime.Date(change.At, zone);
        if (oldest is { } boundary && day < boundary) return false;
        var position = change.Kind == "login" ? day.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture) : change.Position;
        var receipt = store.Digest("gameplay-position", position + "\n" + change.Kind);
        if (!GameplayReceipts.TryAdd(receipt, day)) return false;
        var daily = Day(day);
        daily.ShipBreakdown ??= new(); // Existing legacy day: partial forever until explicit backfill.
        LocalShipRecord? record = null;
        string? reference = null;
        if (change.Ship is { } ship)
        {
            if (ship.Own != false && ship.Instance is { } id)
            {
                reference = store.Digest("ship", ship.Model + "\n" + id);
                record = ObserveOwn(reference, ship.Model, hangar, day, ship.Own == true, deferAssignment);
            }
            else if (ship.Own == false && change.Kind is "drive" or "board" or "time")
                record = ObserveOther(ship.Model);
        }
        switch (change.Kind)
        {
            case "login":
                daily.Counts["login"] = 1;
                break;
            case "region":
            case "destroy":
                if (change.Category is { } category) daily.Count(change.Kind + ":" + category);
                if (record is not null && change.Kind == "destroy")
                {
                    record.Destroyed++;
                    var reason = change.Category ?? "unknown";
                    record.DestructionReasons[reason] = record.DestructionReasons.GetValueOrDefault(reason) + 1;
                }
                break;
            case "drive":
                if (change.Category is { } model) daily.Ships.Add(model);
                record?.Drive(day);
                break;
            case "board":
                daily.Count(change.Ship?.Own == false ? "othersShipBoardings" : "ownShipBoardings");
                if (change.Ship is { Model.Length: > 0 } boarded)
                    daily.ShipBreakdown.Ship(boarded.Model).Boardings++;
                else daily.ShipBreakdown.Complete = false;
                if (record is not null) record.Boardings++;
                break;
            case "board-instance":
                if (record is not null) record.Boardings++;
                break;
            case "place-instance":
                if (change.Place is { } visited) record?.Visit(visited.Id, day);
                break;
            case "time":
                if (change.Since is { } since)
                    foreach (var part in LocalRecordsRuntime.Split(since, change.At, change.Seconds, zone))
                    {
                        var target = Day(part.Date);
                        target.Count("shipSecondsEstimate", part.Seconds);
                        target.ShipBreakdown ??= new();
                        if (change.Ship is { Model.Length: > 0 } timed)
                        {
                            var detail = target.ShipBreakdown.Ship(timed.Model);
                            detail.SecondsEstimate += part.Seconds;
                            if (timed.Own == false) detail.OthersSecondsEstimate += part.Seconds;
                        }
                        else target.ShipBreakdown.Complete = false;
                    }
                if (record is not null) record.SecondsEstimate += change.Seconds;
                break;
            case "quantum":
                daily.Count("quantumJumps");
                if (change.Place is { } destination)
                {
                    daily.Count("quantum:" + destination.Id);
                    record?.Visit(destination.Id, day);
                }
                break;
            case "place":
                if (change.Place is { } place)
                {
                    if (!FirstVisits.TryGetValue(place.Id, out var first) || day < first)
                        FirstVisits[place.Id] = first = day;
                    daily.Places[place.Id] = new(first, (daily.Places.GetValueOrDefault(place.Id)?.Visits ?? 0) + 1);
                    record?.Visit(place.Id, day);
                }
                break;
            case "leg":
                if (reference is not null && record is not null && change.Leg is { } leg)
                    Legs.Add(new(reference, leg.From.Id, leg.To.Id, leg.From.System, leg.To.System,
                        day, leg.Seconds, leg.QuantumJumps, source, receipt));
                break;
            default:
                daily.Count(change.Kind);
                break;
        }
        if (change.Kind == "destroy" && change.Ship?.Own == true)
        {
            if (change.Ship.Model.Length > 0) daily.ShipBreakdown.Ship(change.Ship.Model).OwnDestroyed++;
            else daily.ShipBreakdown.Complete = false;
        }
        return true;
    }

    // Early W2 snapshots could contain aliases or display-only markers.
    // Retain the first date and sum visits when several aliases share a code.
    internal bool NormalizeStoredPlaces()
    {
        if (!GameplayLogObservation.HasLocationCatalog) return false;
        var changed = false;
        MapDates(FirstVisits);
        foreach (var ship in Instances.Values.Concat(Others.Values)) MapDates(ship.Places);
        foreach (var day in GameplayDays.Values)
        {
            foreach (var (key, visit) in day.Places.ToArray())
            {
                var canonical = GameplayLogObservation.Place(key)?.Id;
                if (canonical == key) continue;
                day.Places.Remove(key);
                changed = true;
                if (canonical is null) continue;
                if (day.Places.GetValueOrDefault(canonical) is { } previous)
                    day.Places[canonical] = new(Min(previous.First, visit.First), previous.Visits + visit.Visits);
                else day.Places[canonical] = visit;
            }
            const string quantum = "quantum:";
            foreach (var (key, count) in day.Counts.Where(pair => pair.Key.StartsWith(quantum, StringComparison.Ordinal)).ToArray())
            {
                var raw = key[quantum.Length..];
                var canonical = GameplayLogObservation.Place(raw)?.Id;
                if (canonical == raw) continue;
                day.Counts.Remove(key);
                changed = true;
                if (canonical is not null) day.Count(quantum + canonical, count);
            }
        }
        for (var i = Legs.Count - 1; i >= 0; i--)
        {
            var leg = Legs[i];
            var from = GameplayLogObservation.Place(leg.From);
            var to = GameplayLogObservation.Place(leg.To);
            if (from is null || to is null || from.Id == to.Id)
            {
                Legs.RemoveAt(i);
                changed = true;
                continue;
            }
            if (leg.From == from.Id && leg.To == to.Id) continue;
            Legs[i] = leg with { From = from.Id, To = to.Id, FromSystem = from.System, ToSystem = to.System };
            changed = true;
        }
        return changed;

        void MapDates(Dictionary<string, DateOnly> dates)
        {
            foreach (var (key, date) in dates.ToArray())
            {
                var canonical = GameplayLogObservation.Place(key)?.Id;
                if (canonical == key) continue;
                dates.Remove(key);
                changed = true;
                if (canonical is not null)
                    dates[canonical] = dates.TryGetValue(canonical, out var first) ? Min(first, date) : date;
            }
        }
    }

    private static DateOnly Min(DateOnly first, DateOnly second) => first < second ? first : second;

    internal DateOnly ReceiptBoundary(DateOnly today) => GameplayDays.Count < 3660
        ? today.AddDays(-3659) : MaxBoundary(GameplayDays.First().Key, today.AddDays(-3659));

    private static DateOnly MaxBoundary(DateOnly first, DateOnly second) => first > second ? first : second;

    private GameplayRecordDay Day(DateOnly date)
    {
        if (!GameplayDays.TryGetValue(date, out var row))
            GameplayDays.Add(date, row = new(date) { ShipBreakdown = new() { Complete = true } });
        return row;
    }

    internal void TrimGameplay(DateOnly? today = null)
    {
        while (GameplayDays.Count > 3660) GameplayDays.Remove(GameplayDays.First().Key);
        if (today is { } now)
        {
            var oldest = ReceiptBoundary(now);
            foreach (var row in GameplayReceipts.Where(row => row.Value < oldest).ToArray())
                GameplayReceipts.Remove(row.Key);
        }
        foreach (var day in GameplayDays.Values)
            foreach (var (place, visit) in day.Places.ToArray())
                if (FirstVisits.TryGetValue(place, out var first) && first != visit.First)
                    day.Places[place] = visit with { First = first };
        DateOnly? previous = null;
        var streak = 0;
        foreach (var day in GameplayDays.Values.Where(day => day.Counts.ContainsKey("login")))
        {
            streak = previous?.DayNumber == day.Date.DayNumber - 1 ? streak + 1 : 1;
            day.LoginStreak = streak;
            previous = day.Date;
        }
        if (Legs.Count > 20_000)
        {
            var retained = Legs.Select((leg, index) => (leg.Date, index)).OrderByDescending(row => row.Date)
                .ThenByDescending(row => row.index).Take(20_000).Select(row => row.index).ToHashSet();
            var index = 0;
            Legs.RemoveAll(_ => !retained.Contains(index++));
        }
    }
}
