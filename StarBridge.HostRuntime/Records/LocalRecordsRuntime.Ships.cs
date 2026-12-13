using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    internal object Ship(BridgeAccountContext owner, string operation, string shipId, string? reference,
        Func<LocalHangarSnapshot?> inventory, Func<bool> current)
    {
        lock (_gate)
        {
            if (!CanUse(owner, current)) return new { state = "unavailable" };
            var entry = Get(owner);
            if (entry.Data.ChoiceConfirmed && !entry.Data.Enabled) return new { state = "off" };
            if (!entry.Data.ChoiceConfirmed || entry.Data.DetailsUnavailable || entry.Data.ReadOnly ||
                !Begin(entry) || !CanUse(owner, current)) return new { state = "unavailable" };
            if (_withInventory is null) entry.LastInventory = inventory();
            Ignore(() => RefreshGameplay(entry));
            object reply = new { state = "unavailable" };
            WithInventory(entry, hangar =>
            {
                if (CanUse(owner, current))
                    reply = ShipWithInventory(entry, operation, shipId, reference, hangar);
            });
            return reply;
        }
    }

    private static object ShipWithInventory(Entry entry, string operation, string shipId, string? reference,
        LocalHangarSnapshot? hangar)
    {
        var ship = hangar?.Ships.FirstOrDefault(row => row.Id == shipId)
            ?? hangar?.FormerShips?.FirstOrDefault(row => row.Id == shipId);
        if (ship is null && operation != "localRecords.ship.unassign") return new { state = "unavailable" };
        var readOnly = ship is null || ship.RemovedAt is not null || hangar?.Ships.Any(row => row.Id == shipId) != true;
        var model = ship is null ? null : LocalShipRecords.Model(ship);
        var records = LoadGameplay(entry);
        if (entry.GameplayDirty) return new { state = "unavailable" };
        if (operation != "localRecords.ship.read")
        {
            if (operation == "localRecords.ship.assign" && readOnly) return new { refused = "readOnly" };
            var key = records.Instances.Keys.FirstOrDefault(key =>
                reference == "u-" + key || reference == "a-" + key);
            if (key is null) return new { state = "unavailable" };
            var hadAssignment = records.Assignments.TryGetValue(key, out var prior);
            if (operation == "localRecords.ship.assign")
            {
                if (hangar is null || !LocalShipRecords.IsComplete(hangar) ||
                    records.Assign(key, shipId, hangar) is not null) return new { state = "unavailable" };
            }
            else
            {
                if (!hadAssignment || prior != shipId || reference != "a-" + key)
                    return new { state = "unavailable" };
                records.Unassign(key);
            }
            try { entry.Store.WriteShips(records); }
            catch
            {
                if (hadAssignment) records.Assignments[key] = prior;
                else records.Assignments.Remove(key);
                throw;
            }
        }
        var assigned = records.Instances.Where(pair => records.Assignments.GetValueOrDefault(pair.Key) == shipId).ToArray();
        var rows = assigned.Select(pair => pair.Value).ToArray();
        var places = rows.SelectMany(row => row.Places.Keys).Distinct(StringComparer.Ordinal).Count();
        return new
        {
            state = rows.Length == 0 ? "empty" : "ok", readOnly,
            record = rows.Length == 0 ? null : new
            {
                flown = rows.Any(row => row.Driven),
                firstFlown = rows.Min(row => row.FirstDriven), lastFlown = rows.Max(row => row.LastDriven),
                boardings = rows.Sum(row => row.Boardings), secondsEstimate = rows.Sum(row => row.SecondsEstimate),
                destroyed = rows.Sum(row => row.Destroyed), places = places > 0 ? (int?)places : null
            },
            unassigned = records.Instances.Where(pair => !readOnly && pair.Value.Label > 0 && pair.Value.IsOwn && pair.Value.Model == model &&
                    records.Assignments.GetValueOrDefault(pair.Key) is null)
                .OrderBy(pair => pair.Value.Label).Select(pair => new
                {
                    @ref = "u-" + pair.Key, label = pair.Value.Label, firstFlown = pair.Value.FirstDriven,
                    lastFlown = pair.Value.LastDriven, boardings = pair.Value.Boardings
                }).ToArray(),
            assignedRefs = assigned.OrderBy(pair => pair.Value.Label).Select(pair => "a-" + pair.Key).ToArray()
        };
    }
}
