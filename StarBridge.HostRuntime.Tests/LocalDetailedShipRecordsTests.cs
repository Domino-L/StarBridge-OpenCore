using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static class LocalDetailedShipRecordsTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 24, 0, 0, 0, TimeSpan.Zero);
    private static readonly DateOnly Day = DateOnly.FromDateTime(Now.UtcDateTime);
    private static readonly LocalHangarShip First = Ship("local-1", "Aurora MR");
    private static readonly LocalHangarShip Second = Ship("local-2", "Aurora MR");
    private static readonly LocalHangarShip Upgrade = Ship("local-3", "Avenger Titan");

    internal static Task Assignment()
    {
        var model = LocalShipRecords.Model(First) ?? throw new Exception("Fixture model missing from catalog.");
        var records = new LocalShipRecords();
        var sole = Inventory([First]);
        var multiple = Inventory([First, Second]);
        records.ObserveOwn("original", model, sole)!.Drive(Day);
        records.ObserveOwn("replacement", model, sole)!.Drive(Day);
        Require(records.Assignments["original"] == First.Id && records.Assignments["replacement"] == First.Id);
        var ambiguous = records.ObserveOwn("ambiguous", model, multiple)!;
        Require(!records.Assignments.ContainsKey("ambiguous"));
        Require(records.Assign("ambiguous", Second.Id, multiple) is null);
        Require(ReferenceEquals(ambiguous, records.ObserveOwn("ambiguous", model, multiple)));
        Require(records.Assignments["ambiguous"] == Second.Id);
        Require(records.Assign("ambiguous", First.Id, multiple) is null && records.Assignments["ambiguous"] == First.Id);
        var removed = Inventory([Upgrade], [First with { RemovedAt = Now }]);
        Require(records.Assign("replacement", First.Id, removed) == "readOnly");
        Require(records.Assign("replacement", Upgrade.Id, removed) == "modelMismatch");
        Require(records.Assignments["original"] == First.Id && records.Instances["original"].Driven);
        Require(records.Unassign("ambiguous") && records.Assignments["ambiguous"] is null);
        Require(ReferenceEquals(ambiguous, records.ObserveOwn("ambiguous", model, sole)));
        Require(records.Assignments["ambiguous"] is null && records.Assignments["original"] == First.Id);
        return Task.CompletedTask;
    }

    internal static Task ShipStorage()
    {
        const string instance = "999999000123456789";
        var root = Path.Combine(Path.GetTempPath(), "StarBridgeDetailedShips-" + Guid.NewGuid().ToString("N"));
        try
        {
            BridgeAccountContext owner = new("test", "synthetic", "fixture-owner");
            BridgeAccountContext other = new("test", "synthetic", "fixture-other");
            using (var store = new LocalRecordsStore(root, owner))
            {
                store.Acquire();
                var model = LocalShipRecords.Model(First) ?? throw new Exception("Fixture model missing from catalog.");
                var records = store.ReadShips();
                var reference = store.Digest("ship", model + "\n" + instance);
                records.ObserveOwn(reference, model, Inventory([First]))!.Drive(Day);
                store.WriteShips(records);
                var raw = File.ReadAllText(Path.Combine(root, "gameplay-records-v1", store.OwnerHash, "ships.json"));
                Require(!raw.Contains(instance, StringComparison.Ordinal) && !raw.Contains(First.PledgeKey, StringComparison.Ordinal));
                using var isolated = new LocalRecordsStore(root, other);
                Require(isolated.ReadShips().Instances.Count == 0);
                Require(isolated.Digest("ship", model + "\n" + instance) != reference);
            }
            using var reopened = new LocalRecordsStore(root, owner);
            var restored = reopened.ReadShips();
            Require(restored.Instances.Values.Single().FirstDriven == Day);
            Require(restored.Assignments.Values.Single() == First.Id);
            return Task.CompletedTask;
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, recursive: true);
        }
    }

    private static LocalHangarShip Ship(string id, string title) => new(id, "synthetic-package", title, null, null, Now);

    private static LocalHangarSnapshot Inventory(LocalHangarShip[] active, LocalHangarShip[]? former = null) =>
        new(1, Now, null, active, FormerShips: former);

    private static void Require(bool condition)
    {
        if (!condition) throw new Exception("Detailed ship records assertion failed.");
    }
}
