using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Records;

internal sealed class LocalShipRecord
{
    public required string Model { get; init; }
    public required int Label { get; set; }
    public bool IsOwn { get; set; } = true;
    public DateOnly? FirstObserved { get; set; }
    public bool Driven { get; set; }
    public long Boardings { get; set; }
    public long SecondsEstimate { get; set; }
    public long Destroyed { get; set; }
    public Dictionary<string, long> DestructionReasons { get; init; } = new(StringComparer.Ordinal);
    public DateOnly? FirstDriven { get; set; }
    public DateOnly? LastDriven { get; set; }
    public Dictionary<string, DateOnly> Places { get; init; } = new(StringComparer.Ordinal);

    internal void Drive(DateOnly date)
    {
        Driven = true;
        if (FirstDriven is null || date < FirstDriven) FirstDriven = date;
        if (LastDriven is null || date > LastDriven) LastDriven = date;
    }

    internal void Visit(string place, DateOnly date)
    {
        if (Places.TryGetValue(place, out var first))
        {
            if (date < first) Places[place] = date;
        }
        else if (Places.Count < 200) Places.Add(place, date);
    }
}

internal sealed partial class LocalShipRecords
{
    internal const int InstanceLimit = 500;

    public int SchemaVersion { get; init; } = 1;
    public int LastLabel { get; set; }
    public Dictionary<string, LocalShipRecord> Instances { get; init; } = new(StringComparer.Ordinal);
    public Dictionary<string, int> Labels { get; init; } = new(StringComparer.Ordinal);
    public Dictionary<string, LocalShipRecord> Others { get; init; } = new(StringComparer.Ordinal);

    // A null link remembers an explicit removal so that the next event for this
    // instance cannot silently undo the user's choice.
    public Dictionary<string, string?> Assignments { get; init; } = new(StringComparer.Ordinal);

    internal LocalShipRecord? ObserveOwn(string reference, string model, LocalHangarSnapshot? inventory, DateOnly? first = null,
        bool own = true, bool deferAssignment = false)
    {
        if (Instances.TryGetValue(reference, out var existing))
        {
            if (first is not null && (existing.FirstObserved is null || first < existing.FirstObserved))
                existing.FirstObserved = first;
            existing.IsOwn |= own;
            if (!deferAssignment) ReconcileAssignments(inventory);
            return existing;
        }
        if (Instances.Count >= InstanceLimit)
        {
            if (!IsComplete(inventory)) return null;
            var inHangar = inventory!.Ships.Where(ship => ship.RemovedAt is null).Select(Model).ToHashSet(StringComparer.Ordinal);
            var oldest = Instances.Where(pair => Assignments.GetValueOrDefault(pair.Key) is null &&
                    !inHangar.Contains(pair.Value.Model))
                .OrderBy(pair => pair.Value.LastDriven).ThenBy(pair => pair.Value.Label).FirstOrDefault();
            if (oldest.Key is null || !inHangar.Contains(model) && first < oldest.Value.LastDriven) return null;
            if (oldest.Value.Label > 0) Labels.TryAdd(oldest.Key, oldest.Value.Label);
            Instances.Remove(oldest.Key);
        }

        var record = new LocalShipRecord { Model = model, Label = Labels.GetValueOrDefault(reference),
            FirstObserved = first, IsOwn = own };
        Instances.Add(reference, record);
        if (!deferAssignment)
        {
            IssueLabels();
            ReconcileAssignments(inventory);
        }
        return record;
    }

    internal bool IssueLabels()
    {
        var changed = false;
        foreach (var (reference, row) in Instances.Where(pair => pair.Value.Label == 0)
            .OrderBy(pair => pair.Value.FirstObserved ?? DateOnly.MaxValue).ThenBy(pair => pair.Key, StringComparer.Ordinal))
        {
            Labels[reference] = row.Label = checked(++LastLabel);
            changed = true;
        }
        return changed;
    }

    internal List<string> ReconcileAssignments(LocalHangarSnapshot? inventory)
    {
        List<string> changed = [];
        if (!IsComplete(inventory)) return changed;
        var pending = Instances.Where(pair => pair.Value.IsOwn && !Assignments.ContainsKey(pair.Key)).ToArray();
        if (pending.Length == 0) return changed;
        var unique = inventory!.Ships.Where(ship => ship.RemovedAt is null)
            .Select(ship => (Ship: ship, Model: Model(ship))).Where(pair => pair.Model is not null)
            .GroupBy(pair => pair.Model!, StringComparer.Ordinal).Where(group => group.Count() == 1)
            .ToDictionary(group => group.Key, group => group.Single().Ship.Id, StringComparer.Ordinal);
        foreach (var (reference, row) in pending)
        {
            if (!unique.TryGetValue(row.Model, out var target)) continue;
            Assignments.Add(reference, target);
            changed.Add(reference);
        }
        return changed;
    }

    internal static bool IsComplete(LocalHangarSnapshot? inventory) => inventory is { Revision: > 0, Partial: false };

    internal LocalShipRecord ObserveOther(string model)
    {
        if (!Others.TryGetValue(model, out var record))
            Others.Add(model, record = new LocalShipRecord { Model = model, Label = 0 });
        return record;
    }

    internal string? Assign(string reference, string shipId, LocalHangarSnapshot inventory)
    {
        if (!Instances.TryGetValue(reference, out var record) || !record.IsOwn) return "notFound";
        var ship = inventory.Ships.FirstOrDefault(ship => ship.Id == shipId && ship.RemovedAt is null);
        if (ship is null)
            return (inventory.FormerShips ?? []).Any(ship => ship.Id == shipId) ||
                inventory.Ships.Any(ship => ship.Id == shipId && ship.RemovedAt is not null) ? "readOnly" : "notFound";
        if (Model(ship) != record.Model) return "modelMismatch";
        Assignments[reference] = ship.Id;
        return null;
    }

    internal bool Unassign(string reference)
    {
        if (!Instances.ContainsKey(reference)) return false;
        Assignments[reference] = null;
        return true;
    }

    internal static string? Model(LocalHangarShip ship) => Model(ship.Title);

    internal static string? Model(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) return null;
        var display = HangarShipNames.Lookup(name);
        return (GameShipNames.FindRuntimeIdentity(name) ?? GameShipNames.FindRuntimeIdentity(display.EnglishName))?.RuntimeId
            ?? display.CatalogId;
    }

}
