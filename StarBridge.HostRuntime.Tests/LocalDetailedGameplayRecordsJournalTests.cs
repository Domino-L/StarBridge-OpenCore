using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static partial class LocalDetailedGameplayRecordsTests
{
    private static IReadOnlyList<GameplayRecordChange> Replay(IEnumerable<string> rows)
    {
        var changes = new List<GameplayRecordChange>();
        var tracker = new GameLogSessionTracker { DetailedRecords = new(changes.Add, TimeZoneInfo.Utc) };
        long offset = 0;
        foreach (var row in rows)
        {
            var line = row.TrimEnd('\r', '\n');
            tracker.DetailedSourceLine(System.Text.Encoding.UTF8.GetBytes(line));
            tracker.Observe(line, offset: offset,
                stamp: DateTimeOffset.Parse(line[1..line.IndexOf('>')]), record: true);
            offset += System.Text.Encoding.UTF8.GetByteCount(row);
        }
        return changes;
    }

    private static string Select(DateTimeOffset at, string ship, string destination) => Row(at,
        $"<Player Selected Quantum Target - Local> | AUTH | {ship}_{Instance}[1]|CSCItemNavigation::OnPlayerSelectedQuantumTarget|Player has selected point {destination} as their destination");

    private static string Arrive(DateTimeOffset at, string ship) => Row(at,
        $"<Quantum Drive Arrived - Arrived at Final Destination> | AUTH | {ship}_{Instance}[1]| CSCItemNavigation::OnQuantumDriveArrived");

    internal static Task RoutedShipCountsWithoutSeatLog() => InDirectory(_ =>
    {
        // No seat log at all, and a destination name with spaces.
        var changes = Replay([IdentityRow(At),
            Select(At.AddSeconds(10), Model, "Port Tressler Rest Stop"), Arrive(At.AddSeconds(70), Model),
            Select(At.AddSeconds(90), Model, "Stanton2"), Arrive(At.AddSeconds(150), Model)]);
        Require(changes.Count(change => change.Kind == "drive") == 1, "the routed ship is flown once a day");
        Require(changes.Count(change => change.Kind == "quantum") == 2, "both arrivals are jumps");

        // Losing the control channel mid-flight must not lose the jump.
        var revoked = Replay([IdentityRow(At),
            Row(At.AddSeconds(5), $"SetDriver: Local client node acquiring control token for '{Model}_{Instance}'"),
            Select(At.AddSeconds(10), Model, "Stanton2"),
            Row(At.AddSeconds(20), $"ClearDriver: Local client node releasing control token for '{Model}_{Instance}'"),
            Arrive(At.AddSeconds(70), Model)]);
        Require(revoked.Count(change => change.Kind == "quantum") == 1, "a selected route still counts after release");

        // A class the name catalog does not know yet is still the ship flown.
        var unlisted = Replay([IdentityRow(At), Select(At.AddSeconds(10), "GAMA_FixtureHull", "Stanton2"),
            Arrive(At.AddSeconds(70), "GAMA_FixtureHull")]);
        Require(unlisted.Any(change => change.Kind == "drive" && change.Category == "GAMA_FixtureHull"), "unlisted hull");

        // Someone else's ship with no local selection is not a jump of mine.
        var passenger = Replay([IdentityRow(At), Arrive(At.AddSeconds(70), Model)]);
        Require(passenger.All(change => change.Kind is not ("quantum" or "drive")), "unselected arrival ignored");
    });

    private static void WriteFlight(string backups, string name, DateTimeOffset start) =>
        File.WriteAllText(Path.Combine(backups, name + ".log"), IdentityRow(start) +
            Select(start.AddSeconds(10), Model, "Stanton2") + Arrive(start.AddSeconds(70), Model) +
            Row(start.AddSeconds(600), "end"));

    internal static Task JournalIgnoresArchives() => InDirectory(root =>
    {
        foreach (var endpoint in new[] { "localRecords.journal.month", "localRecords.journal.history" })
        {
            var branch = Path.Combine(root, endpoint);
            var (log, backups) = MakeLogs(branch);
            File.WriteAllText(log, "");
            WriteFlight(backups, "one", At.AddDays(-2));
            var host = new LocalAccountTestHost();
            var owner = host.CurrentContext!;
            host.HangarIdentity = new(owner, host.Generation,
                new(StarBridge.Core.Identity.ScmGameIdentityStatus.Verified, Pilot, Pilot.ToLowerInvariant()));
            var logs = new GameLogSettingsStore(branch);
            using (var lease = logs.Open(owner))
                lease.Save(lease.Read(), new(Path: log, Selection: "manual", Enabled: false), () => true);
            var time = new GameplayTimeStore(branch);
            using (var lease = time.Open(owner))
                lease.Save(lease.Read(), GameplayRecordingConsent.Allowed, 0, () => true);
            using var runtime = new AccountBridgeRuntime(host, gameplayTime: time, gameLog: logs,
                achievementDataRoot: branch, backgroundTime: new RecordingClock());
            JsonElement Read(string name, object? body = null) => runtime.DispatchAsync(BridgeEnvelope.Request(name,
                Guid.NewGuid().ToString("N"), host.Generation, body ?? new { }, owner)).GetAwaiter().GetResult().Response.Payload;
            JsonElement Status() => Read("localRecords.import", new { action = "status" });
            bool Triggered() => Status().GetProperty("running").GetBoolean() ||
                Status().GetProperty("lastFinished").ValueKind != JsonValueKind.Null;
            Require(Read("localRecords.settings").GetProperty("gameplayConsent").GetBoolean() && !Triggered(),
                "settings does not start archive work");
            using var store = new LocalRecordsStore(branch, owner);
            var folder = RecordDirectory(branch, store);
            Directory.CreateDirectory(folder);
            var cursor = Path.Combine(folder, "catchup.json");
            var history = endpoint.EndsWith(".history", StringComparison.Ordinal);
            const string previous = "{ }";
            if (history) File.WriteAllText(cursor, previous);

            var reply = history ? Read(endpoint) : Read(endpoint, new { month = "2026-11" });
            Require(!Triggered() && host.NetworkCalls == 0, endpoint + " starts no import");
            Require(!reply.TryGetProperty("backfill", out _) &&
                reply.GetProperty(history ? "months" : "days").GetArrayLength() == 0,
                endpoint + " ignores the archived flight");
            Require(Read("localRecords.journal.history").GetProperty("months").GetArrayLength() == 0 &&
                !Triggered(), "no archived flight persisted");
            Require(history ? File.ReadAllText(cursor) == previous : !File.Exists(cursor),
                endpoint + " leaves the archive cursor untouched");
        }
    });
}
