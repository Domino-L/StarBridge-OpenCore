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

    internal static Task CatchUpReadsEachFinishedLogOnce() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        File.WriteAllText(log, "");
        var start = At.AddDays(-7);
        File.WriteAllText(Path.Combine(backups, "first.log"), IdentityRow(start) +
            Select(start.AddSeconds(10), Model, "Stanton2") + Arrive(start.AddSeconds(70), Model) +
            Row(start.AddSeconds(600), "end"));
        using var store = new LocalRecordsStore(root, Owner);
        var commits = 0;
        (long Seconds, long Jumps) Run()
        {
            using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
            runtime.CatchUp(Owner, () => true, () => true, log, Pilot, apply =>
            {
                Interlocked.Increment(ref commits);
                apply();
                return true;
            });
            WaitImport(runtime);
            var saved = store.ReadShips();
            return (store.Read().Days.Sum(row => (long)row.Counts.GetValueOrDefault("history")),
                saved.GameplayDays.Values.Sum(day => day.Counts.GetValueOrDefault("quantumJumps")));
        }

        var first = Run();
        Require(first == (600, 1), "the finished log is read: " + first);
        var reads = commits;
        Require(Run() == first && commits == reads, "a restart reads nothing again");

        File.WriteAllText(Path.Combine(backups, "second.log"), IdentityRow(start.AddDays(1)) +
            Row(start.AddDays(1).AddSeconds(300), "end"));
        var second = Run();
        Require(second == (900, 1), "only the new log adds time: " + second);
    });

    private static void WriteFlight(string backups, string name, DateTimeOffset start) =>
        File.WriteAllText(Path.Combine(backups, name + ".log"), IdentityRow(start) +
            Select(start.AddSeconds(10), Model, "Stanton2") + Arrive(start.AddSeconds(70), Model) +
            Row(start.AddSeconds(600), "end"));

    private static JsonElement ReadJournal(LocalRecordsRuntime runtime, bool history = false) =>
        JsonSerializer.SerializeToElement(runtime.Journal(Owner, history, null, () => null, () => true), Json);

    private static bool Waiting(LocalRecordsRuntime runtime) =>
        ReadJournal(runtime).TryGetProperty("backfill", out var value) && value.GetString() == "waitingForGame";

    private static JsonElement ImportStatus(LocalRecordsRuntime runtime, string action = "status") =>
        JsonSerializer.SerializeToElement(runtime.Import(Owner, action, () => true, () => true, null, null, _ => false));

    internal static Task CatchUpWaitsForGame() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        File.WriteAllText(log, "");
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var running = true;
        var commits = 0;
        void Start() => runtime.CatchUp(Owner, () => true, () => true, log, Pilot, apply =>
        {
            Interlocked.Increment(ref commits);
            apply();
            return true;
        }, gameRunning: () => Volatile.Read(ref running));

        Start();
        Require(!ReadJournal(runtime).TryGetProperty("backfill", out _), "no archives to wait for");
        WriteFlight(backups, "one", At.AddDays(-2));
        Start();
        Require(Waiting(runtime) && !ReadJournal(runtime, history: true).TryGetProperty("backfill", out _),
            "only the month reports waiting");
        Require(ImportStatus(runtime).GetProperty("filesTotal").GetInt32() == 0 &&
            Volatile.Read(ref commits) == 0 && !store.HasShips, "no scan or commit during the game");
        WriteFlight(backups, "rotated", At.AddDays(-1));
        Volatile.Write(ref running, false);
        WaitImport(runtime);
        Require(commits > 0 && store.ReadShips().GameplayDays.Values.Sum(day =>
            day.Counts.GetValueOrDefault("quantumJumps")) == 1, "resumed only the original snapshot");
        Start();
        WaitImport(runtime);
        Require(store.ReadShips().GameplayDays.Values.Sum(day =>
            day.Counts.GetValueOrDefault("quantumJumps")) == 2, "the new archive belongs to the next cutoff");
        Volatile.Write(ref running, true);
        Start();
        Require(!ReadJournal(runtime).TryGetProperty("backfill", out _), "no pending logs after completion");
        WriteFlight(backups, "two", At.AddDays(-3));
        Start();
        Require(Waiting(runtime), "new pending log");
        ImportStatus(runtime, "cancel");
        WaitImport(runtime);
        Require(!ReadJournal(runtime).TryGetProperty("backfill", out _), "cancel wakes a parked job");
    });

    internal static Task CatchUpCheckpoints() => InDirectory(root =>
    {
        (long Seconds, long Jumps) Run(string mode)
        {
            var branch = Path.Combine(root, mode);
            var (log, backups) = MakeLogs(branch);
            File.WriteAllText(log, "");
            // Both sides of the first live day, with overlapping and disjoint sessions.
            WriteFlight(backups, "a", At.AddDays(-2));
            WriteFlight(backups, "b", At.AddDays(-2).AddSeconds(300));
            WriteFlight(backups, "c", At.AddSeconds(120));
            WriteFlight(backups, "d", At.AddSeconds(1200));
            using var store = new LocalRecordsStore(branch, Owner);
            var cursor = Path.Combine(RecordDirectory(branch, store), "catchup.json");
            var running = false;
            var pause = mode != "once";
            var batches = 0;
            void Start(LocalRecordsRuntime runtime) => runtime.CatchUp(Owner, () => true, () => true, log, Pilot, apply =>
            {
                apply();
                Interlocked.Increment(ref batches);
                if (pause && File.Exists(cursor))
                {
                    pause = false;
                    Volatile.Write(ref running, true);
                }
                return true;
            }, gameRunning: () => Volatile.Read(ref running));

            using var first = new LocalRecordsRuntime(branch, new RecordingClock(), upgrade: false);
            first.Sample(Owner, At, At.AddSeconds(60), 60, ended: true);
            Start(first);
            if (mode == "once") WaitImport(first);
            else
            {
                Require(SpinWait.SpinUntil(() => Waiting(first), TimeSpan.FromSeconds(10)), "paused at a checkpoint");
                var read = LocalRecordsRuntime.CatchUpLogs.Load(cursor).Read;
                Require(read.Count == 1 && store.Read().Days.Sum(d => d.Counts.GetValueOrDefault("history")) > 0 &&
                    store.ReadShips().GameplayDays.Values.Sum(d => d.Counts.GetValueOrDefault("quantumJumps")) == 1,
                    "exactly one file has durable events and time");
                var before = Volatile.Read(ref batches);
                Start(first);
                Require(Waiting(first) && before == Volatile.Read(ref batches), "no competing catch-up");
                // A second content read of the committed file would fail with a sharing violation.
                using var block = File.Open(Path.Combine(backups, read.Keys.Single().Split('|')[0]),
                    FileMode.Open, FileAccess.Read, FileShare.None);
                if (mode == "restart") first.Dispose();
                using var reopened = mode == "restart" ? new LocalRecordsRuntime(branch, new RecordingClock(), false) : null;
                Volatile.Write(ref running, false);
                if (reopened is not null) Start(reopened);
                var active = reopened ?? first;
                WaitImport(active);
                var status = ImportStatus(active);
                Require(status.GetProperty("refused").ValueKind == JsonValueKind.Null &&
                    status.GetProperty("filesSkipped").GetInt32() == 0 &&
                    !ReadJournal(active).TryGetProperty("backfill", out _), "resume skips the locked completed file");
            }
            Require(LocalRecordsRuntime.CatchUpLogs.Load(cursor).Read.Count == 4, "all four files finished");
            return (store.Read().Days.Sum(d => d.Counts.GetValueOrDefault("history") + d.Counts.GetValueOrDefault("playtime")),
                store.ReadShips().GameplayDays.Values.Sum(d => d.Counts.GetValueOrDefault("quantumJumps")));
        }
        var once = Run("once");
        Require(once == (2100, 4), "union and daily maximum: " + once);
        Require(Run("resume") == once && Run("restart") == once, "resume and restart match one pass");
    });

    internal static Task CatchUpRequiresBothCommits() => InDirectory(root =>
    {
        foreach (var denied in new[] { 1, 2 })
        {
            var branch = Path.Combine(root, "deny-" + denied);
            var (log, backups) = MakeLogs(branch);
            File.WriteAllText(log, "");
            WriteFlight(backups, "one", At.AddDays(-2));
            using var runtime = new LocalRecordsRuntime(branch, new RecordingClock(), false);
            using var store = new LocalRecordsStore(branch, Owner);
            var cursor = Path.Combine(RecordDirectory(branch, store), "catchup.json");
            var commits = 0;
            void Start() => runtime.CatchUp(Owner, () => true, () => true, log, Pilot, apply =>
            {
                if (++commits == denied) return false;
                apply();
                return true;
            });
            Start();
            WaitImport(runtime);
            Require(!File.Exists(cursor) && store.HasShips == (denied == 2), "refused commit never advances progress");
            Start();
            WaitImport(runtime);
            Require(LocalRecordsRuntime.CatchUpLogs.Load(cursor).Read.Count == 1 &&
                store.Read().Days.Sum(d => d.Counts.GetValueOrDefault("history")) == 600 &&
                store.ReadShips().GameplayDays.Values.Sum(d => d.Counts.GetValueOrDefault("quantumJumps")) == 1,
                "retry in the same runtime preserves the event and time exactly once");
        }
    });

    internal static Task CatchUpPriority() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        File.WriteAllText(log, "");
        WriteFlight(backups, "one", At.AddDays(-2));
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), false);
        var threads = new List<(int Id, bool Background, bool Pool, ThreadPriority Priority)>();
        runtime.CatchUp(Owner, () => true, () => true, log, Pilot, apply =>
        {
            var thread = Thread.CurrentThread;
            threads.Add((thread.ManagedThreadId, thread.IsBackground, thread.IsThreadPoolThread, thread.Priority));
            apply();
            return true;
        });
        WaitImport(runtime);
        Require(threads.Count > 0 && threads.Distinct().Count() == 1 &&
            threads[0] is (_, true, false, ThreadPriority.Lowest), "one dedicated lowest-priority background thread");
    });

    internal static Task CatchUpJournalRequests() => InDirectory(root =>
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
            var reply = Read(endpoint);
            Require(Triggered() && host.NetworkCalls == 0, endpoint + " starts local catch-up");
            if (SharedGameProcesses.IsRunning())
            {
                Require(reply.TryGetProperty("backfill", out _) == endpoint.EndsWith(".month", StringComparison.Ordinal),
                    "only month carries the waiting state");
                Read("localRecords.import", new { action = "cancel" });
            }
            Require(SpinWait.SpinUntil(() => !Status().GetProperty("running").GetBoolean(), TimeSpan.FromSeconds(10)),
                "request worker finished");
        }
    });
}
