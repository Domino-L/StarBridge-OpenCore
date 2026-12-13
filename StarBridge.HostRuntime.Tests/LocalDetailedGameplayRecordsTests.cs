using System.Text.Json;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static partial class LocalDetailedGameplayRecordsTests
{
    private const string Model = "ANVL_Arrow";
    private const string Instance = "98765432123456789";
    private const string Pilot = "FixtureOwnerRecord";
    private const string Other = "FixtureOtherPilot";
    private const string Killer = "FixtureKiller";
    private const string Shard = "pub_sc_alpha_apse1_98476";
    private static readonly DateTimeOffset At = new(2026, 11, 24, 0, 0, 0, TimeSpan.Zero);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly BridgeAccountContext Owner = new("test", "synthetic", "detailed-gameplay");
    private static readonly LocalHangarShip First = new("local-1", "fixture-package", "Arrow", null, null, At);
    private static readonly LocalHangarShip Second = First with { Id = "local-2" };
    private static readonly LocalHangarShip Third = First with { Id = "local-3" };

    internal static Task Formats() => InDirectory(root =>
    {
        RestrictedSamples.RequireCityLocationCatalog();
        var modern = Observe(At, end: "clear");
        var legacy = Observe(At.AddYears(-1), end: "clear");
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        var records = store.ReadShips();
        foreach (var change in modern.Concat(legacy))
            Require(records.Apply(store, change, Hangar(First), TimeZoneInfo.Utc, "live"), change.Kind);
        foreach (var change in modern.Concat(legacy))
            Require(!records.Apply(store, change, Hangar(First), TimeZoneInfo.Utc, "import"), "duplicate " + change.Kind);
        records.TrimGameplay();
        store.WriteGameplay(records);
        var saved = store.ReadShips();
        foreach (var day in saved.GameplayDays.Values)
        {
            Require(day.Counts["login"] == 1 && day.LoginStreak == 1, "R1");
            Require(day.Counts["quantumJumps"] == 1, "R2");
            Require(day.Counts.Keys.Count(key => key.StartsWith("region:", StringComparison.Ordinal)) == 1, "R3");
            Require(day.Ships.Count == 1, "R4");
            Require(day.Counts["ownShipBoardings"] == 1, "R5");
            Require(day.Counts["shipSecondsEstimate"] > 0, "R6");
            Require(day.Counts["othersShipBoardings"] == 1, "R7");
            Require(day.Places.Count >= 2 && day.Places.Values.All(visit => visit.First <= day.Date), "R8");
            Require(day.Counts["downs"] == 1 && day.Counts["deaths"] == 1 && day.Counts["respawns"] == 1, "R9");
            Require(day.Counts["destroy:collision"] == 1, "R10");
        }
        var ship = saved.Instances.Values.Single();
        Require(ship.Driven && ship.Boardings == 2 && ship.Destroyed == 2, "ship totals");
        Require(saved.Assignments.Values.Single() == First.Id && saved.Legs.Count == 2, "bindings and legs");
        var directory = Path.Combine(root, "gameplay-records-v1", store.OwnerHash);
        var combined = string.Join("\n", Directory.GetFiles(directory, "*.json*").Where(path => !path.EndsWith(".lock", StringComparison.Ordinal)).Select(File.ReadAllText));
        foreach (var excluded in new[] { Pilot, Other, Killer, Instance, Shard, "198.51.100.9", "328.44", First.PledgeKey, "00:00:" })
            Require(!combined.Contains(excluded, StringComparison.Ordinal), "private value persisted");
        Require(File.ReadAllLines(Path.Combine(directory, "legs.jsonl")).Length == 2, "leg line count");
        Require(File.ReadAllLines(Path.Combine(directory, "gameplay.jsonl")).Length == 2, "day line count");
    });

    internal static Task ArchiveReplay() => InDirectory(root =>
    {
        var live = Path.Combine(root, "LIVE");
        var backups = Path.Combine(live, "logbackups");
        Directory.CreateDirectory(backups);
        var log = Path.Combine(live, "Game.log");
        File.WriteAllText(log, "");
        var lines = new List<string>();
        var liveChanges = Observe(At.AddDays(-30), "clear", lines);
        var text = string.Join("\r\n", lines) + "\r\n";
        File.WriteAllText(Path.Combine(backups, "first.log"), text);
        File.WriteAllText(Path.Combine(backups, "rotated.log"), text);
        File.WriteAllText(Path.Combine(backups, "foreign.log"), text.Replace(Pilot, "AnotherFixture"));
        var scanned = new List<GameplayRecordChange>();
        GameplayHistoryScanner.ScanIntervals(log, Pilot, At, CancellationToken.None, _ => { },
            (_, _, _) => { }, TimeZoneInfo.Utc, scanned.AddRange);
        Require(liveChanges.Count > 0 && scanned.Count == liveChanges.Count * 2, "verified archives only");
        using var store = new LocalRecordsStore(root, Owner);
        var records = store.ReadShips();
        foreach (var change in liveChanges)
            Require(records.Apply(store, change, Hangar(First), TimeZoneInfo.Utc, "live"), "live change");
        foreach (var change in scanned)
            Require(!records.Apply(store, change, Hangar(First), TimeZoneInfo.Utc, "import"), "archive replay");
    });

    internal static Task InterruptedLegs()
    {
        foreach (var end in new[] { "exit", "swap", "death", "disconnect", "inventory", "wrong-release", "down-after-arrival" })
            Require(Observe(At, end).All(row => row.Kind != "leg"), end);
        return Task.CompletedTask;
    }

    internal static Task BridgeFixture() => InDirectory(root =>
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(FindFixture()));
        using var runtime = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: false);
        var hangar = Hangar(First, Second, Third);
        object Read(LocalHangarShip ship) => runtime.Ship(Owner, "localRecords.ship.read", ship.Id, null, () => hangar, () => true);
        void Match(string state, object actual) =>
            VerifyShape(fixture.RootElement.GetProperty(state), JsonSerializer.SerializeToElement(actual, Json));
        Match("empty", Read(First));
        var model = LocalShipRecords.Model(First)!;
        GameplayShip Ship(string id) => new(model, id, true);
        var first = Ship(Instance);
        var next = Ship("98765432123456790");
        runtime.Gameplay(Owner, [new(At, "file:1", "drive", first, Category: model),
            new(At, "file:2", "place", first, new("area04", "Stanton"))], Hangar(First), () => true, ended: true);
        Match("ok", Read(First));
        runtime.Gameplay(Owner, [new(At, "file:3", "drive", next, Category: model)], hangar, () => true, ended: true);
        var reply = JsonSerializer.SerializeToElement(Read(First), Json);
        var reference = reply.GetProperty("unassigned")[0].GetProperty("ref").GetString();
        Require(reference is not null && !reply.GetRawText().Contains(Instance, StringComparison.Ordinal), "opaque references");
        VerifyShape(fixture.RootElement.GetProperty("unassigned").GetProperty("unassigned"),
            reply.GetProperty("unassigned"));
        Match("neverFlown", Read(Third));
        var assigned = runtime.Ship(Owner, "localRecords.ship.assign", Second.Id, reference, () => hangar, () => true);
        Require(JsonSerializer.SerializeToElement(assigned, Json).GetProperty("assignedRefs").GetArrayLength() == 1, "assign");
        var removed = First with { RemovedAt = At };
        hangar = Hangar(Second, Third) with { FormerShips = [removed] };
        Match("removed", Read(removed));
        var refusal = runtime.Ship(Owner, "localRecords.ship.assign", removed.Id, reference, () => hangar, () => true);
        Require(JsonSerializer.SerializeToElement(refusal, Json).GetProperty("refused").GetString() == "readOnly", "removed target");
        hangar = Hangar(First, Second, Third);
        Match("ok", Read(First));
        runtime.Settings(Owner, false, enabled: false);
        Match("off", Read(First));
        runtime.Gameplay(Owner, [new(At, "file:off", "drive", Ship("42"), Category: model)], hangar, () => true, ended: true);
        runtime.Settings(Owner, false, enabled: true);
        Require(JsonSerializer.SerializeToElement(Read(First), Json).GetProperty("unassigned").GetArrayLength() == 0, "disabled write");
        var isolated = runtime.Ship(new BridgeAccountContext("test", "synthetic", "different"), "localRecords.ship.read", First.Id,
            null, () => hangar, () => true);
        Match("empty", isolated);
    });

    private static List<GameplayRecordChange> Observe(DateTimeOffset start, string end, List<string>? lines = null)
    {
        var changes = new List<GameplayRecordChange>();
        var tracker = new GameLogSessionTracker { DetailedRecords = new(changes.Add, TimeZoneInfo.Utc) };
        const string header = "synthetic archive";

        lines?.Add(header);
        long offset = header.Length + 2;
        var at = start;
        void Line(string body)
        {
            at = at.AddSeconds(10);
            var text = $"<{at:yyyy-MM-ddTHH:mm:ss.fffZ}> {body}";
            tracker.DetailedSourceLine(System.Text.Encoding.UTF8.GetBytes(text));
            tracker.Observe(text, offset: offset, stamp: at, record: true);
            lines?.Add(text);
            offset += text.Length + 2;
        }
        Line($"[Notice] nickname=\"{Pilot}\" playerGEID=42");
        Line($"<Join PU> 198.51.100.9 shard[{Shard}]");
        Line($"<RequestLocationInventory> Player[{Pilot}] requested inventory for Location[Area04]");
        Line($"<SHUDEvent_OnNotification> Added notification \"joined channel 'Arrow : {Pilot}'\"");
        if (start.Year == 2025)
            Line($"<Vehicle Control Flow> SetDriver: Local client node acquiring control token for '{Model}_{Instance}'");
        Line($"<Player Selected Quantum Target - Local> | AUTH | {Model}_{Instance}[1]| Player has selected point Stanton2 as their destination");
        if (end == "exit") Line($"<SHUDEvent_OnNotification> Added notification \"left channel 'Arrow : {Pilot}'\"");
        if (end == "swap") Line($"SetDriver: Local client node acquiring control token for '{Model}_202'");
        if (end == "death") Line("<SHUDEvent_OnNotification> Added notification \"local medical responders are on the way\"");
        if (end == "disconnect") Line("<Channel Disconnected> gamerules=\"SC_Default\" reason=\"Remote Disconnect\"");
        if (end == "inventory") Line($"<RequestLocationInventory> Player[{Pilot}] requested inventory for Location[Stanton2]");
        Line($"<Quantum Drive Arrived - Arrived at Final Destination> | AUTH | {Model}_{Instance}[1]| CSCItemNavigation::OnQuantumDriveArrived");
        if (end == "down-after-arrival") Line("<SHUDEvent_OnNotification> Added notification \"local medical responders are on the way\"");
        if (end == "unrelated-exit") Line($"<SHUDEvent_OnNotification> Added notification \"left channel 'Gladius : {Pilot}'\"");
        var release = end == "wrong-release" ? "202" : Instance;
        Line($"<Vehicle Control Flow> ClearDriver: Local client node releasing control token for '{Model}_{release}'");
        if (end != "clear") return changes;
        Line($"<SHUDEvent_OnNotification> Added notification \"joined channel 'Arrow : {Other}'\"");
        Line($"<SHUDEvent_OnNotification> Added notification \"left channel 'Arrow : {Other}'\"");
        // The existing parser admits one explicit local medical episode.
        Line("<SHUDEvent_OnNotification> Added notification \"local medical responders are on the way\"");
        if (start.Year >= 2026) Line("<UpdateNotificationItem> Notification \"Incapacitated\", Action: RemoveIgnore");
        if (start.Year == 2025)
        {
            Line($"<Actor Death> CActor::Kill: '{Pilot}' killed by '{Killer}'");
            Line("[CSessionManager::OnClientSpawned] Spawned!");
        }
        else
        {
            Line("<Recv Unbind Batch Add Player> playerGEID=42 entityId=42, className=\"Player\", parentEntityId=100");
            Line("<Recv Bind Batch End Player> playerGEID=42 entityId=42, className=\"Player\", parentEntityId=200");
            Line($"<Update Inventory Location> Player [{Pilot}] is changing location.");
            Line("[CSessionManager::OnClientSpawned] Spawned!");
        }
        Line($"<Vehicle Destroyed> {Model}_{Instance} (owner player [{Pilot}]) killer [{Killer}] reason [Collision] position 328.44");
        return changes;
    }

    private static LocalHangarSnapshot Hangar(params LocalHangarShip[] ships) => new(1, At, null, ships);

    private static void VerifyShape(JsonElement expected, JsonElement actual)
    {
        Require(expected.ValueKind == actual.ValueKind, "fixture type");
        if (expected.ValueKind == JsonValueKind.Object)
        {
            Require(expected.EnumerateObject().Select(field => field.Name).Order().SequenceEqual(
                actual.EnumerateObject().Select(field => field.Name).Order()), "fixture properties");
            foreach (var field in expected.EnumerateObject())
            {
                var value = actual.GetProperty(field.Name);
                VerifyShape(field.Value, value);
                if (field.Name is "state" or "readOnly")
                    Require(field.Value.GetRawText() == value.GetRawText(), "fixture value " + field.Name);
            }
        }
        if (expected.ValueKind == JsonValueKind.Array && expected.GetArrayLength() == 0)
            Require(actual.GetArrayLength() == 0, "fixture empty array");
        if (expected.ValueKind == JsonValueKind.Array && expected.GetArrayLength() > 0)
        {
            Require(actual.GetArrayLength() > 0, "fixture array");
            foreach (var value in actual.EnumerateArray()) VerifyShape(expected[0], value);
        }
    }

    private static string FindFixture()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            var file = Path.Combine(dir.FullName, "StarBridge.Flutter", "test", "fixtures", "local_flight_records_fake.json");
            if (File.Exists(file)) return file;
        }
        throw new FileNotFoundException("The repository flight-record fixture could not be located.");
    }

    private static Task InDirectory(Action<string> run)
    {
        var root = Path.Combine(Path.GetTempPath(), "StarBridgeDetailedGameplay-" + Guid.NewGuid().ToString("N"));
        try { run(root); }
        finally { if (Directory.Exists(root)) Directory.Delete(root, recursive: true); }
        return Task.CompletedTask;
    }

    private static void Require(bool condition, string detail)
    {
        if (!condition) throw new InvalidOperationException("Local detailed records: " + detail);
    }
}
