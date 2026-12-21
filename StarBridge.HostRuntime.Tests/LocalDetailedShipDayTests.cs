using System.Text.Json;
using StarBridge.HostRuntime.Records;

internal static partial class LocalDetailedGameplayRecordsTests
{
    internal static Task ShipDayAccumulation() => InDirectory(root =>
    {
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        var records = new LocalShipRecords();
        var ship = new GameplayShip(Model, Instance, true);
        GameplayRecordChange[] changes = [
            new(At, "board-a", "board", ship),
            new(At.AddSeconds(60), "time-a", "time", ship, Seconds: 60, Since: At),
            new(At, "board-b", "board", ship with { Instance = "202" }),
            new(At.AddSeconds(30), "time-b", "time", ship with { Instance = "202" }, Seconds: 30, Since: At),
            new(At, "board-other", "board", ship with { Own = false }),
            new(At.AddSeconds(20), "time-other", "time", ship with { Own = false }, Seconds: 20, Since: At),
            new(At, "destroy-own", "destroy", ship, Category: "collision"),
            new(At, "destroy-other", "destroy", ship with { Own = false }),
            // Instance binding follows the original model boarding; it must not count twice.
            new(At, "board-a", "board-instance", ship)];
        foreach (var change in changes) Require(records.Apply(store, change, null, TimeZoneInfo.Utc, "live"), "first event");
        foreach (var change in changes) Require(!records.Apply(store, change, null, TimeZoneInfo.Utc, "import"), "duplicate");
        store.WriteGameplay(records);
        var day = store.ReadShips().GameplayDays.Values.Single();
        var detail = day.ShipBreakdown!;
        var row = detail.Models.Single().Value;
        Require(detail.Complete && row.SecondsEstimate == 110 && row.OthersSecondsEstimate == 20 &&
            row.Boardings == 3 && row.OwnDestroyed == 1, "merged models, others, destruction and dedup");
        Require(day.Counts["shipSecondsEstimate"] == row.SecondsEstimate, "total agrees");
    });

    internal static Task ShipDayMidnight() => InDirectory(root =>
    {
        using var store = new LocalRecordsStore(root, Owner);
        var records = new LocalShipRecords();
        var change = new GameplayRecordChange(At.AddSeconds(5), "midnight", "time",
            new(Model, Instance, false), Seconds: 8, Since: At.AddSeconds(-3));
        Require(records.Apply(store, change, null, TimeZoneInfo.Utc, "live"), "midnight apply");
        Require(!records.Apply(store, change, null, TimeZoneInfo.Utc, "import"), "midnight duplicate");
        Require(records.GameplayDays.Count == 2, "two days");
        foreach (var day in records.GameplayDays.Values)
        {
            var seconds = day.Date == DateOnly.FromDateTime(At.Date) ? 5 : 3;
            var row = day.ShipBreakdown!.Models[Model];
            Require(day.ShipBreakdown.Complete && row.SecondsEstimate == seconds &&
                row.OthersSecondsEstimate == seconds && day.Counts["shipSecondsEstimate"] == seconds, "split detail");
        }
    });

    internal static Task ShipDayLegacyCoverage() => InDirectory(root =>
    {
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        var date = DateOnly.FromDateTime(At.Date);
        var records = new LocalShipRecords();
        records.GameplayDays[date.AddDays(-1)] = new(date.AddDays(-1));
        records.GameplayDays[date] = new(date);
        records.GameplayDays[date].Counts["shipSecondsEstimate"] = 50;
        store.WriteShips(records);
        records = store.ReadShips();
        Require(records.GameplayDays.Values.All(day => day.ShipBreakdown is null), "legacy unavailable");
        records.Apply(store, new(At.AddSeconds(10), "upgrade", "time", new(Model, Instance, true),
            Seconds: 10, Since: At), null, TimeZoneInfo.Utc, "live");
        store.WriteShips(records);
        records = store.ReadShips();
        Require(records.GameplayDays[date.AddDays(-1)].ShipBreakdown is null, "untouched old day unavailable");
        var partial = records.GameplayDays[date].ShipBreakdown!;
        Require(!partial.Complete && partial.Models[Model].SecondsEstimate == 10 &&
            records.GameplayDays[date].Counts["shipSecondsEstimate"] == 60, "upgrade day partial");
        records.Apply(store, new(At.AddDays(1).AddSeconds(5), "unknown-model", "time", Seconds: 5,
            Since: At.AddDays(1)), null, TimeZoneInfo.Utc, "live");
        var missing = records.GameplayDays[date.AddDays(1)];
        Require(!missing.ShipBreakdown!.Complete && missing.ShipBreakdown.Models.Count == 0 &&
            missing.Counts["shipSecondsEstimate"] == 5, "unattributed time is partial");
    });

    // Deliberately has only the pre-extension day fields and no extension-data sink.
    public sealed class OldShipSnapshot
    {
        public int SchemaVersion { get; set; }
        public SortedDictionary<DateOnly, OldShipDay> GameplayDays { get; set; } = [];
        public Dictionary<string, DateOnly> GameplayReceipts { get; set; } = [];
    }
    public sealed record OldShipDay(int SchemaVersion, DateOnly Date, Dictionary<string, long> Counts,
        Dictionary<string, GameplayVisit> Places, HashSet<string> Ships, int LoginStreak);

    internal static Task ShipDayRollback() => InDirectory(root =>
    {
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        var records = new LocalShipRecords();
        records.Apply(store, new(At, "old-board", "board", new(Model, Instance, true)), null, TimeZoneInfo.Utc, "live");
        store.WriteGameplay(records);
        var path = Path.Combine(RecordDirectory(root, store), "ships.json");
        var old = JsonSerializer.Deserialize<OldShipSnapshot>(File.ReadAllText(path), Json)!;
        Require(old.SchemaVersion == 1 && old.GameplayDays.Values.Single().Counts["ownShipBoardings"] == 1,
            "old structure accepts new fields");
        // Simulate the old writer removing unknown day fields, retaining all other top-level fields.
        var document = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!;
        document["gameplayDays"] = JsonSerializer.SerializeToNode(old.GameplayDays, Json);
        File.WriteAllText(path, document.ToJsonString(Json), System.Text.Encoding.UTF8);
        records = store.ReadShips();
        Require(records.GameplayDays.Values.Single().ShipBreakdown is null, "rollback gap unavailable");
        records.Apply(store, new(At, "new-board", "board", new(Model, Instance, true)), null, TimeZoneInfo.Utc, "live");
        Require(records.GameplayDays.Values.Single().ShipBreakdown is { Complete: false }, "rollback gap stays partial");
    });

    internal static Task ShipDayHistory() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        File.WriteAllText(log, "");
        var lines = new List<string>();
        Observe(At.AddDays(-7), "clear", lines);
        File.WriteAllText(Path.Combine(backups, "ship-days.log"), string.Join("\r\n", lines) + "\r\n");
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
        runtime.Import(Owner, "start", () => true, () => true, log, Pilot, commit => { commit(); return true; });
        WaitImport(runtime);
        using var store = new LocalRecordsStore(root, Owner);
        var days = store.ReadShips().GameplayDays.Values.ToArray();
        Require(days.Length > 0 && days.All(day => day.ShipBreakdown is { Complete: true }), "import persisted details");
        Require(days.Sum(day => day.ShipBreakdown!.Models.Values.Sum(row => row.SecondsEstimate)) ==
            days.Sum(day => day.Counts.GetValueOrDefault("shipSecondsEstimate")), "history total agrees");
        Require(days.Sum(day => day.ShipBreakdown!.Models.Values.Sum(row => row.OwnDestroyed)) == 1, "history destroy");
        runtime.Import(Owner, "start", () => true, () => true, log, Pilot, commit => { commit(); return true; });
        WaitImport(runtime);
        Require(store.ReadShips().GameplayDays.Values.Sum(day => day.ShipBreakdown!.Models.Values.Sum(row => row.OwnDestroyed)) == 1,
            "history repeated import deduplicates");
    });

    internal static Task ShipDayRetentionIsolation() => InDirectory(root =>
    {
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        var records = new LocalShipRecords();
        for (var index = 0; index < 3661; index++)
            records.Apply(store, new(At.AddDays(index), "retention:" + index, "board", new(Model, null, false)),
                null, TimeZoneInfo.Utc, "import");
        records.TrimGameplay();
        store.WriteGameplay(records);
        Require(records.GameplayDays.Count == 3660 && !records.GameplayDays.ContainsKey(DateOnly.FromDateTime(At.Date)),
            "detail follows existing day trim");
        Require(store.ReadShips().GameplayDays.Values.All(day => day.ShipBreakdown is { Complete: true } &&
            day.ShipBreakdown.Models[Model].Boardings == 1), "retained detail");
        using var isolated = new LocalRecordsStore(root, Owner with { Subject = "different-ship-days-fixture" });
        Require(isolated.ReadShips().GameplayDays.Count == 0, "account isolation");
    });
}
