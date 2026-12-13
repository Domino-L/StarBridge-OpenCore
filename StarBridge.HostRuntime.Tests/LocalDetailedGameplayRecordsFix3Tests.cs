using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;

internal static partial class LocalDetailedGameplayRecordsTests
{
    internal static Task LegacyLfDelivery() => InDirectory(root =>
    {
        var (log, _) = MakeLogs(root);
        var start = At.AddYears(-1);
        var parser = new RegexLogEventParser();
        string? delivered = null;
        FleetEvent? driver = null;
        var tracker = new GameLogSessionTracker
        {
            EventParser = line =>
            {
                var parsed = parser.TryParse(line);
                if (line.Contains("SetDriver:", StringComparison.Ordinal))
                    (delivered, driver) = (line, parsed);
                return parsed;
            }
        };
        var reader = new GameLogIdentityReader(tracker) { DetailedRecords = new(_ => { }, TimeZoneInfo.Utc) };
        var process = new GameProcessSession("running", log, start.AddSeconds(-1), "lf-fixture");
        File.WriteAllText(log, IdentityRow(start));
        Require(reader.ReadCurrent(log, process, At).State == "identified", "identity read");
        var prefix = Row(start.AddSeconds(1), "<Vehicle Control Flow>", "\r");
        var control = $"SetDriver: Local client node acquiring control token for '{Model}_{Instance}'";
        File.AppendAllText(log, prefix + control);
        reader.ReadCurrent(log, process, At);
        Require(delivered is null, "consumer waits for LF");
        File.AppendAllText(log, "\n");
        reader.ReadCurrent(log, process, At);
        Require(delivered == prefix + control && driver?.Type == FleetEventType.PlayerControllingShip &&
            driver?.ShipInstanceId == Instance, "legacy consumer received the complete timestamped line");
        File.AppendAllText(log, Row(start.AddSeconds(2), $"[Notice] nickname=\"{Pilot}\" playerGEID=42", "\r") +
            Row(start.AddSeconds(3), $"[Notice] nickname=\"{Other}\" playerGEID=43"));
        Require(reader.ReadCurrent(log, process, At).State == "identified" && !reader.DetailedOwnerMatches(Pilot),
            "W2 rejected a conflicting CR-delimited identity without changing the LF identity result");
    });

    internal static Task InvalidArchiveEvidence() => InDirectory(root =>
    {
        foreach (var variant in new[] { "foreign-in-long-line", "oversized-final-line", "invalid-w1-interval" })
        {
            var branch = Path.Combine(root, variant);
            var (log, backups) = MakeLogs(branch);
            var start = At.AddDays(-7);
            File.WriteAllText(log, "");
            var text = IdentityRow(start) + Row(start.AddSeconds(5),
                $"ClearDriver: Local client node releasing control token for '{Model}_{Instance}'");
            var padding = new string('x', GameplayLogLine.MaximumDetailedBytes + 1);
            text += variant switch
            {
                "foreign-in-long-line" => Row(start.AddSeconds(60), padding + $" nickname=\"{Other}\" playerGEID=43"),
                "oversized-final-line" => padding,
                _ => Row(start.AddSeconds(-1), "end before start")
            };
            File.WriteAllText(Path.Combine(backups, "past.log"), text);
            using var runtime = new LocalRecordsRuntime(branch, new RecordingClock(), upgrade: false);
            using var store = new LocalRecordsStore(branch, Owner);
            var commits = 0;
            runtime.Import(Owner, "start", () => true, () => true, log, Pilot, apply =>
            {
                Interlocked.Increment(ref commits);
                apply();
                return true;
            });
            WaitImport(runtime);
            var validW1 = variant == "oversized-final-line";
            Require(commits == (validW1 ? 1 : 0) && !store.HasShips, variant + " published no W2 batch");
            var directory = RecordDirectory(branch, store);
            Require(!File.Exists(Path.Combine(directory, "gameplay.jsonl")) &&
                !File.Exists(Path.Combine(directory, "legs.jsonl")), variant + " wrote no W2 projection");
            Require(store.Read().Days.Sum(row => row.Counts.GetValueOrDefault("history")) == (validW1 ? 5 : 0),
                variant + " preserved W1 interval rules");
        }
    });

    internal static Task PartialHangarUnassign() => InDirectory(root =>
    {
        var hangar = new LocalHangarStore(root);
        var first = new StarBridge.Core.Hangar.CollectedHangarShip("fixture-a", 0, "Arrow", null, null);
        var second = first with { PledgeKey = "fixture-b" };
        var full = hangar.Save(Owner, 0, "initial", [first, second], false, false);
        var shipId = full.Ships.Single(ship => ship.PledgeKey == first.PledgeKey).Id;
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false,
            withInventory: hangar.WithRecordsInventory);
        using var store = new LocalRecordsStore(root, Owner);
        var model = LocalShipRecords.Model(First)!;
        var key = store.Digest("ship", model + "\n" + Instance);
        runtime.Gameplay(Owner, [new(At, "file:1", "drive", new(model, Instance, true), Category: model)],
            full, () => true, ended: true);
        runtime.Ship(Owner, "localRecords.ship.assign", shipId, "u-" + key, () => full, () => true);
        Require(store.ReadShips().Assignments[key] == shipId, "explicit assignment in complete inventory");
        hangar.Save(Owner, 1, "remove", [second], false, false);
        var partial = hangar.Save(Owner, 2, "partial", [second], true, false);
        Require(!LocalShipRecords.IsComplete(partial) && partial.FormerShips?.Single().Id == shipId, "partial snapshot retained former ship");
        object Ship(string operation, string target, string? reference) =>
            runtime.Ship(Owner, "localRecords.ship." + operation, target, reference, () => partial, () => true);
        Ship("assign", partial.Ships.Single().Id, "a-" + key);
        Require(store.ReadShips().Assignments[key] == shipId, "reassignment still requires complete inventory");
        var cleared = JsonSerializer.SerializeToElement(Ship("unassign", shipId, "a-" + key), Json);
        Require(cleared.GetProperty("state").GetString() == "empty" && cleared.GetProperty("readOnly").GetBoolean() &&
            store.ReadShips().Assignments.TryGetValue(key, out var binding) && binding is null,
            "former ship unassigned under the inventory lock");
    });

    internal static Task ArchiveWriteSharing() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        var archive = Path.Combine(backups, "open.log");
        var start = At.AddDays(-7);
        File.WriteAllText(log, "");
        File.WriteAllText(archive, IdentityRow(start) + Row(start.AddSeconds(30), "end"));
        using var writer = File.Open(archive, FileMode.Open, FileAccess.Write, FileShare.ReadWrite);
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        object Import(string action) => runtime.Import(Owner, action, () => true, () => true, log, Pilot, apply =>
        {
            apply();
            return true;
        });
        Import("start");
        WaitImport(runtime);
        var status = JsonSerializer.SerializeToElement(Import("status"), Json);
        Require(status.GetProperty("filesDone").GetInt32() == 0 && status.GetProperty("filesTotal").GetInt32() == 1 &&
            status.GetProperty("filesSkipped").GetInt32() == 1 && status.GetProperty("refused").GetString() == "unavailable" &&
            status.GetProperty("lastFinished").ValueKind == JsonValueKind.Null, "shared archive reported as partial");
        Require(!store.HasShips && store.Read().Days.Sum(row => row.Counts.GetValueOrDefault("history")) == 30,
            "readable W1 interval kept independently");
    });

    internal static Task ImportLabelBoundary() => InDirectory(root =>
    {
        const string earlierInstance = "98765432123456790";
        var (log, backups) = MakeLogs(root);
        var start = At.AddDays(-7).AddHours(23);
        var later = start.AddHours(1);
        File.WriteAllText(log, "");
        string Destroy(DateTimeOffset time, string id) =>
            Row(time, $"<Vehicle Destroyed> {Model}_{id} (owner player [{Pilot}]) reason [collision]");
        File.WriteAllText(Path.Combine(backups, "order.log"), IdentityRow(start) +
            string.Concat(Enumerable.Range(1, 512).Select(i => Destroy(later.AddSeconds(i), Instance))) +
            Destroy(start.AddSeconds(1), earlierInstance) + Row(later.AddMinutes(10), "end"));
        using var firstBatch = new ManualResetEventSlim();
        using var resume = new ManualResetEventSlim();
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var hangar = Hangar(First, Second);
        var model = LocalShipRecords.Model(First)!;
        var laterKey = store.Digest("ship", model + "\n" + Instance);
        var earlierKey = store.Digest("ship", model + "\n" + earlierInstance);
        var commits = 0;
        runtime.Import(Owner, "start", () => true, () => true, log, Pilot, apply =>
        {
            apply();
            if (Interlocked.Increment(ref commits) != 1) return true;
            firstBatch.Set();
            return resume.Wait(TimeSpan.FromSeconds(10));
        }, inventory: () => hangar);
        try
        {
            Require(firstBatch.Wait(TimeSpan.FromSeconds(10)), "first batch committed");
            Require(store.ReadShips().Instances[laterKey].Label == 0, "first batch stored without a label");
            var reply = runtime.Ship(Owner, "localRecords.ship.read", First.Id, null, () => hangar, () => true);
            Require(JsonSerializer.SerializeToElement(reply, Json).GetProperty("unassigned").GetArrayLength() == 0 &&
                store.ReadShips().Instances[laterKey].Label == 0, "ship read did not issue an early label");
        }
        finally { resume.Set(); }
        WaitImport(runtime);
        var records = store.ReadShips();
        Require(records.Instances[earlierKey].Label == 1 && records.Instances[laterKey].Label == 2,
            "successful backfill issued labels by first observed date");
    });

    internal static Task UnrelatedExit()
    {
        RestrictedSamples.RequireCityLocationCatalog();
        var changes = Observe(At, "unrelated-exit");
        Require(changes.Single(row => row.Kind == "leg").Ship?.Instance == Instance,
            "unrelated channel exit preserved the same-instance pending leg");
        return Task.CompletedTask;
    }

    // R3 P1: a game quit inside one physical file keeps the file fingerprint on
    // the live W2 path, as on the archive path, so later events dedupe across both.
    internal static Task QuitKeepsFileFingerprint() => InDirectory(root =>
    {
        var (log, _) = MakeLogs(root);
        var start = At.AddYears(-1);
        var live = new List<GameplayRecordChange>();
        var tracker = new GameLogSessionTracker();
        var reader = new GameLogIdentityReader(tracker) { DetailedRecords = new(live.Add, TimeZoneInfo.Utc) };
        var process = new GameProcessSession("running", log, start.AddSeconds(-1), "quit-fixture");
        File.WriteAllText(log, IdentityRow(start));
        Require(reader.ReadCurrent(log, process, At).State == "identified", "identity read");
        File.AppendAllText(log,
            Row(start.AddSeconds(1), $"<Vehicle Control Flow> SetDriver: Local client node acquiring control token for '{Model}_{Instance}'") +
            "diagnostic text\r" + Row(start.AddSeconds(2), "<SystemQuit> CSystem::Quit") +
            IdentityRow(start.AddSeconds(3)) +
            Row(start.AddSeconds(4), $"<Vehicle Control Flow> ClearDriver: Local client node releasing control token for '{Model}_{Instance}'"));
        reader.ReadCurrent(log, process, At);
        var sources = live.Where(change => change.Kind != "login")
            .Select(change => change.Position[..change.Position.LastIndexOf(':')]).Distinct().ToList();
        Require(live.Count(change => change.Kind == "drive") >= 2, "both driver lines were recorded live");
        Require(sources.Count == 1, "a quit inside one file keeps its fingerprint");
    });
}
