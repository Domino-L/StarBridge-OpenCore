using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static class LocalDetailedRecordsFixTests
{
    private static readonly BridgeAccountContext Owner = new("test", "synthetic", "owner-a");
    private static readonly BridgeAccountContext Other = new("test", "synthetic", "owner-b");
    private static readonly DateTimeOffset Start = new(2027, 1, 2, 0, 0, 0, TimeSpan.Zero);

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = Start;
        internal int Timers;
        public override DateTimeOffset GetUtcNow() => Now;
        public override long GetTimestamp() => (Now - Start).Ticks;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            Timers++;
            return TimeProvider.System.CreateTimer(callback, state, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        }
    }

    internal static (string Name, Func<Task> Test)[] Cases =>
    [
        ("Local detailed records sample the overlay switch and generation at the meter", () => InRoot(Overlay)),
        ("Local detailed records recover details without restoring an old opt-in", () => InRoot(ChoiceRecovery)),
        ("Local detailed records retain and read newer schemas without fallback", () => InRoot(NewerSchema)),
        ("Local detailed records preserve a newer primary with invalid UTF-8 after its header", () => InRoot(NewerSchemaInvalidUtf8)),
        ("Local detailed records preserve a primary with an unrecognized header", () => InRoot(UnrecognizedHeader)),
        ("Local detailed records keep an empty primary aside and recover from the backup", () => InRoot(root => QuarantinedPrimary(root, []))),
        ("Local detailed records keep an all-zero primary aside and recover from the backup", () => InRoot(root => QuarantinedPrimary(root, new byte[64]))),
        ("Local detailed records read newer hangar rows with omitted change lists", () => InRoot(NewerHangar)),
        ("Local detailed records stage first-use choices without candidate timers or files", () => InRoot(Candidate)),
        ("Local detailed records persist an accepted candidate first-use choice on activation", () => InRoot(CandidateChoiceOnActivation)),
        ("Local detailed records count approved room membership once and checkpoint confirmed time", () => InRoot(RoomApproval)),
        ("Local detailed records discard late trade and hangar writes at generation change", LateCommit),
        ("Local detailed records keep inferred valuation empty and compute current valuation separately", () => InRoot(HangarValuation)),
        ("Local detailed records fill unknown SCM achievement dates only from later evidence", () => InRoot(Achievements)),
        ("Local detailed records bridge uses request retirement and caller cancellation", BridgeRetirement),
        ("Local detailed records discard an in-flight history import on owner retirement", RetiredImport)
    ];

    private static void Overlay(string root)
    {
        var clock = new Clock();
        var account = Owner;
        var generation = 1;
        var gate = new object();
        using var records = new LocalRecordsRuntime(root, clock, upgrade: false, commitGate: gate,
            overlayOwner: () => (account, generation));
        void Advance(int seconds) => clock.Now = clock.Now.AddSeconds(seconds);
        void ChangeOwner(BridgeAccountContext next)
        {
            lock (gate)
            {
                records.OwnerChanged(null, generation + 1);
                account = next;
                generation++;
                records.StartOverlaySegment();
            }
        }

        records.Settings(Owner, true, enabled: false);
        records.SampleOverlay(true);
        Advance(2);
        records.Settings(Owner, true, enabled: true);
        Advance(1);
        records.Settings(Owner, true, enabled: false);
        Advance(1);
        records.Settings(Owner, true, enabled: true);
        Advance(1);
        records.SampleOverlay(true); // Two enabled seconds, with three off seconds excluded.
        Advance(1);
        ChangeOwner(Owner); // A new generation of the same account cuts the segment too.
        Advance(1);
        ChangeOwner(Other); // Settle the old account before installing the next one.
        Advance(2);
        records.SampleOverlay(true);
        Advance(1);
        generation++; // Simulate an ownership change without a boundary notification.
        Advance(1);
        records.SampleOverlay(true); // The endpoints differ, so both seconds are discarded.
        Advance(2);
        records.SampleOverlay(false);
        records.Flush();
        using var owner = new LocalRecordsStore(root, Owner);
        using var other = new LocalRecordsStore(root, Other);
        Equal(4L, Total(owner.Read(), "overlaySeconds"));
        Equal(4L, Total(other.Read(), "overlaySeconds"));
    }

    private static void ChoiceRecovery(string root)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        using (var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false))
        {
            records.Count(Owner, "tradesSell");
            records.Flush();
            records.Count(Owner, "tradesSell");
            records.Settings(Owner, true, enabled: false);
        }
        Check(File.Exists(path + ".bak"), "expected durable details backup");
        var damaged = Header(1, "on") + "\nmalformed";
        File.WriteAllText(path, damaged);
        using (var records = new LocalRecordsRuntime(root, new Clock(), upgrade: true))
        {
            Equal("off", View(records.Settings(Owner, true)).GetProperty("choice").GetString());
            records.Count(Owner, "tradesSell");
            records.Flush();
            Equal(damaged, File.ReadAllText(path));
        }
        File.Delete(path + ".choice");
        using (var records = new LocalRecordsRuntime(root, new Clock(), upgrade: true))
        {
            Equal("unavailable", View(records.Settings(Owner, true)).GetProperty("state").GetString());
            records.Count(Owner, "tradesSell");
            records.Flush();
            Equal(damaged, File.ReadAllText(path));
        }

        // W1 placed user choice in the primary header. A surviving W1
        // backup whose header says "on" cannot establish that choice.
        File.Delete(path + ".choice.required");
        File.WriteAllText(path + ".bak", Header(1, "on") + Environment.NewLine + Day(1, 7));
        using var legacy = new LocalRecordsRuntime(root, new Clock(), upgrade: true);
        Equal("unavailable", View(legacy.Settings(Owner, true)).GetProperty("state").GetString());
        Equal(7L, Total(store.Read(), "tradesSell"));
    }

    private static void NewerSchema(string root)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path + ".bak", Header(1, "on") + Environment.NewLine + Day(1, 99));
        foreach (var (headerVersion, dayVersion) in new[] { (2, 1), (1, 2) })
        {
            var primary = Header(headerVersion, "on") + Environment.NewLine + Day(dayVersion, 7) + Environment.NewLine +
                """{"type":"future","schemaVersion":2,"data":{}}""";
            File.WriteAllText(path, primary);
            using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
            var summary = View(records.Summary(Owner, true, null, null, null));
            Check(summary.GetProperty("readOnly").GetBoolean(), "summary marks the forward schema read-only");
            Equal(7L, summary.GetProperty("month").GetProperty("tradesSell").GetInt64());
            records.Settings(Owner, true, enabled: false);
            records.Count(Owner, "tradesSell");
            records.Flush();
            Equal(primary, File.ReadAllText(path));
            Check(!File.Exists(path + ".choice"), "forward schema cannot write a choice");
        }
    }

    private static void NewerSchemaInvalidUtf8(string root)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        EnableIndependentChoice(root);
        File.WriteAllText(path + ".bak", Header(1, "on") + "\n" + Day(1, 99));
        byte[] primary = [.. System.Text.Encoding.UTF8.GetBytes(Header(2, "on") + "\n"),
            0xFF, (byte)'\n', .. System.Text.Encoding.UTF8.GetBytes(Day(1, 7))];
        File.WriteAllBytes(path, primary);

        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        var summary = View(records.Summary(Owner, true, null, null, null));
        Check(summary.GetProperty("readOnly").GetBoolean(), "a newer schema with invalid UTF-8 is read-only");
        Equal(7L, summary.GetProperty("month").GetProperty("tradesSell").GetInt64());
        records.Count(Owner, "tradesSell");
        records.Flush();
        Check(File.ReadAllBytes(path).SequenceEqual(primary), "newer primary bytes were preserved");
    }

    private static void UnrecognizedHeader(string root)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        EnableIndependentChoice(root);
        File.WriteAllText(path + ".bak", Header(1, "on") + "\n" + Day(1, 99));
        const string primary = """{"type":"settings","data":{}}""";
        File.WriteAllText(path, primary);

        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        var snapshot = store.Read();
        Check(snapshot.ReadOnly, "an unrecognized header is read-only");
        Equal(0L, Total(snapshot, "tradesSell"));
        records.Count(Owner, "tradesSell");
        records.Flush();
        Equal(primary, File.ReadAllText(path));
    }

    private static void QuarantinedPrimary(string root, byte[] primary)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        EnableIndependentChoice(root);
        File.WriteAllText(path + ".bak", Header(1, "on") + "\n" + Day(1, 99));
        File.WriteAllBytes(path, primary);
        using (var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false))
        {
            var summary = View(records.Summary(Owner, true, null, null, null));
            Check(!summary.GetProperty("readOnly").GetBoolean(), "an unreadable primary does not stop recording");
            Equal(99L, summary.GetProperty("month").GetProperty("tradesSell").GetInt64());
            records.Count(Owner, "tradesSell");
            records.Flush();
        }
        var kept = Directory.GetFiles(Path.GetDirectoryName(path)!, "records.jsonl.corrupt-*");
        Equal(1, kept.Length);
        Check(File.ReadAllBytes(kept[0]).SequenceEqual(primary), "the unreadable primary is kept byte for byte");
        Equal(100L, Total(store.Read(), "tradesSell"));
        Check(File.ReadAllText(path + ".bak").Contains("99"), "the last good backup is not replaced by the unreadable file");
    }

    private static void NewerHangar(string root)
    {
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllLines(path,
        [
            Header(2, "on"),
            """{"type":"hangar","schemaVersion":1,"data":{"date":"2027-01-01","ships":1,"models":1,"basis":"saved","added":["a"],"removed":["b"]}}""",
            """{"type":"hangar","schemaVersion":2,"data":{"date":"2027-01-02","ships":2,"models":2,"basis":"saved"}}""",
            Day(1, 7)
        ]);
        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        var summary = View(records.Summary(Owner, true, null, null, null));
        Check(summary.GetProperty("readOnly").GetBoolean(), "newer hangar summary is read-only");
        var hangar = summary.GetProperty("hangar");
        Equal(2, hangar.GetProperty("Ships").GetInt32());
        Equal(1, hangar.GetProperty("added").GetArrayLength());
        Equal(1, hangar.GetProperty("removed").GetArrayLength());
        Equal(7L, summary.GetProperty("month").GetProperty("tradesSell").GetInt64());
    }

    private static void EnableIndependentChoice(string root)
    {
        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        records.Settings(Owner, true, enabled: true);
    }

    private static void Candidate(string root)
    {
        var clock = new Clock();
        using (var candidate = new LocalRecordsRuntime(root, clock, upgrade: false, active: false))
        {
            candidate.StageSetupChoice(Owner, () => true, false)!(true);
            candidate.Count(Owner, "tradesSell");
            candidate.Sample(Owner, Start, Start.AddSeconds(2), 2, ended: true);
            Equal("unavailable", View(candidate.Import(Owner, "start", () => true, () => true, "synthetic", "Pilot_A",
                _ => throw new InvalidOperationException("Candidate scheduled an import."))).GetProperty("refused").GetString());
            candidate.Flush();
            Check(!Directory.Exists(root), "candidate left no directory");
            Equal(0, clock.Timers);
            candidate.Stop();
            candidate.Activate();
        }
        Check(!Directory.Exists(root), "retired candidate left no bytes");

        using var installed = new LocalRecordsRuntime(root, clock, upgrade: false, active: false);
        installed.StageSetupChoice(Owner, () => true, false)!(true);
        Check(!Directory.Exists(root), "setup opt-out is staged in memory");
        installed.Activate();
        Equal("off", View(installed.Settings(Owner, true)).GetProperty("choice").GetString());
        Equal(0, clock.Timers);
        installed.Settings(Owner, true, enabled: true);
        installed.Count(Owner, "tradesSell");
        Equal(1, clock.Timers);
    }

    private static void CandidateChoiceOnActivation(string root)
    {
        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false, active: false);
        using var store = new LocalRecordsStore(root, Owner);
        var choicePath = Path.Combine(root, "gameplay-records-v1", store.OwnerHash, "records.jsonl.choice");

        records.StageSetupChoice(Owner, () => true, enabled: false)!(true);
        Check(!Directory.Exists(root), "accepting a candidate choice creates no directory");

        records.Activate();
        Check(File.Exists(choicePath), "activation writes the account choice file");
        Check(store.Read() is { Choice: "off", ChoiceConfirmed: true, InheritedSetupChoice: false },
            "the account file contains the accepted opt-out");
    }

    private static void RoomApproval(string root)
    {
        var clock = new Clock();
        using var records = new LocalRecordsRuntime(root, clock, upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var path = RecordsPath(root, store);
        records.Count(Owner, "tradesSell");
        records.Flush();
        var before = File.ReadAllText(path);
        records.Room(Owner, 1, "room-a", null, action: "pending");
        clock.Now = Start.AddSeconds(20);
        records.Room(Owner, 1, null, null);
        clock.Now = Start.AddSeconds(40);
        records.Room(Owner, 1, "room-a", null);
        clock.Now = Start.AddSeconds(60);
        records.Room(Owner, 1, "room-a", null);
        Equal(before, File.ReadAllText(path));
        Check(!File.Exists(path + ".room"), "directory refresh does not checkpoint");
        clock.Now = Start.AddSeconds(70);
        records.Room(Owner, 1, "room-a", null, heartbeat: true);
        Equal(before, File.ReadAllText(path));
        Equal(30L, Total(store.Read(), "roomSecondsEstimate"));
        records.Room(Owner, 1, "room-a", null, action: "roomsJoined");
        records.Flush();
        Equal(1L, Total(store.Read(), "roomsJoined"));
        Equal(30L, Total(store.Read(), "roomSecondsEstimate"));
    }

    private static async Task LateCommit()
    {
        var root = Root();
        try
        {
            var gate = new object();
            var generation = 1;
            using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false, commitGate: gate);
            using var started = new ManualResetEventSlim();
            using var store = new LocalRecordsStore(root, Owner);
            var inventory = Inventory();
            Task late;
            lock (gate)
            {
                var captured = generation;
                late = Task.Run(() =>
                {
                    started.Set();
                    bool Current() => generation == captured;
                    records.Count(Owner, "tradesBuy", current: Current);
                    records.ObserveTrade(Owner, "synthetic", "seller", true, false, Start, Current);
                    records.HangarSaved(Owner, null, inventory, Current);
                    records.HangarRead(Owner, inventory, Current);
                });
                Check(started.Wait(TimeSpan.FromSeconds(10)), "commit started");
                records.OwnerChanged(null, ++generation);
            }
            await late;
            Check(!File.Exists(RecordsPath(root, store)), "late commits created no old account file");
            records.Count(Other, "tradesSell", current: () => generation == 2);
            records.Flush();
            Check(!Directory.Exists(Path.GetDirectoryName(RecordsPath(root, store))!), "late commits created no old account directory");
        }
        finally { Clean(root); }
    }

    private static LocalHangarSnapshot Inventory() => new(1, Start, "synthetic",
        [new("instance", "pledge", "Aurora MR", null, "2026-12-15", Start)]);

    private static void HangarValuation(string root)
    {
        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var inventory = Inventory();
        records.HangarRead(Owner, inventory);
        records.Flush();
        Equal<decimal?>(null, store.Read().Hangar.Single().ValueEstimate);
        var summary = View(records.Summary(Owner, true, null, null, null, inventory));
        var current = summary.GetProperty("hangar");
        Equal(1, current.GetProperty("Ships").GetInt32());
        records.HangarSaved(Owner, inventory, inventory);
        records.Flush();
        Equal(store.Read().Hangar.Last().ValueEstimate, current.GetProperty("ValueEstimate").Deserialize<decimal?>());
    }

    private static void Achievements(string root)
    {
        using var records = new LocalRecordsRuntime(root, new Clock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var item = new ScmAchievementItem("scm-test", "synthetic", null, null, null, null, null,
            "normal", true, null, null, null, 0);
        void Record(ScmAchievementItem value) =>
            records.Achievements(Owner, AccountBridgeRuntime.ScmEarnedRecords(new(1, Start, [value])));
        Record(item);
        records.Flush();
        Equal<DateOnly?>(null, store.Read().Achievements.Single().Date);
        var earned = Start.AddDays(-2);
        Record(item with { UnlockedAtUtc = earned });
        Record(item with { UnlockedAtUtc = Start });
        records.Flush();
        Equal<DateOnly?>(LocalRecordsRuntime.Date(earned, TimeZoneInfo.Local), store.Read().Achievements.Single().Date);
        // A contract award is granted after the run ends: the journal keeps the day it was finished, and a later grant never moves it back.
        records.Achievements(Owner, [new(new(2026, 12, 3), "contract-late", "starbridge")]);
        records.Flush();
        records.Achievements(Owner, [new(new(2026, 12, 2), "contract-late", "starbridge")]);
        records.Flush();
        Equal<DateOnly?>(new(2026, 12, 2), store.Read().Achievements.Single(row => row.Achievement == "contract-late").Date);
        records.Achievements(Owner, [new(new(2026, 12, 5), "contract-late", "starbridge")]);
        records.Flush();
        Equal<DateOnly?>(new(2026, 12, 2), store.Read().Achievements.Single(row => row.Achievement == "contract-late").Date);
    }

    private static async Task BridgeRetirement()
    {
        using var runtime = new AccountBridgeRuntime(new EnvironmentLockedAccountBridgeHost("test"));
        foreach (var (method, payload) in new (string, object)[]
        {
            ("settings", new { }), ("setEnabled", new { enabled = true }), ("noticeShown", new { }),
            ("summary", new { }), ("import", new { action = "status" })
        })
        {
            var request = BridgeEnvelope.Request("localRecords." + method, Guid.NewGuid().ToString("N"), runtime.Generation, payload, Owner);
            using var caller = new CancellationTokenSource();
            caller.Cancel();
            var response = (await runtime.DispatchAsync(request, caller.Token)).Response;
            Equal(BridgeEnvelope.CancelledResponse(request).Error?.Code, response.Error?.Code);
        }
        runtime.BlockFirstUseAccountRequests();
        var retired = BridgeEnvelope.Request("localRecords.settings", Guid.NewGuid().ToString("N"), runtime.Generation, new { }, Owner);
        Equal("account.local_mode", (await runtime.DispatchAsync(retired)).Response.Error?.Code);
    }

    private static async Task RetiredImport()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = Root();
        try
        {
            var live = Path.Combine(root, "LIVE");
            var archives = Directory.CreateDirectory(Path.Combine(live, "logbackups")).FullName;
            var path = Path.Combine(live, "Game.log");
            File.WriteAllText(path, "");
            File.WriteAllText(Path.Combine(archives, "sample.log"),
                """<2025-01-01T12:00:00Z> nickname="Pilot_A" playerGEID=123""" + Environment.NewLine +
                "<2025-01-01T12:01:00Z> <SystemQuit> CSystem::Quit");
            var clock = new Clock();
            using var records = new LocalRecordsRuntime(root, clock, upgrade: false);
            using var store = new LocalRecordsStore(root, Owner);
            var beforeCommit = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var afterCommit = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var release = new ManualResetEventSlim();
            records.Import(Owner, "start", () => true, () => true, path, "Pilot_A", commit =>
            {
                try
                {
                    beforeCommit.TrySetResult();
                    if (!release.Wait(TimeSpan.FromSeconds(10))) throw new InvalidOperationException("Commit was not released.");
                    commit();
                    afterCommit.TrySetException(new InvalidOperationException("Retired import token was not cancelled."));
                    return true;
                }
                catch (OperationCanceledException) { afterCommit.TrySetResult(); return false; }
            });
            try
            {
                await beforeCommit.Task.WaitAsync(TimeSpan.FromSeconds(10));
                records.OwnerChanged(null, 2);
            }
            finally { release.Set(); }
            await afterCommit.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Check(!File.Exists(RecordsPath(root, store)), "retired import wrote no record file");
        }
        finally { Clean(root); }
    }

    private static string Header(int version, string choice) => JsonSerializer.Serialize(new
        { type = "settings", schemaVersion = version, data = new { choice } });
    private static string Day(int version, long count) => JsonSerializer.Serialize(new
        { type = "day", schemaVersion = version, data = new { date = "2027-01-02", counts = new { tradesSell = count } } });
    private static long Total(RecordsSnapshot data, string key) => data.Days.Sum(day => day.Counts.GetValueOrDefault(key));
    private static JsonElement View(object value) => JsonSerializer.SerializeToElement(value);
    private static string RecordsPath(string root, LocalRecordsStore store) =>
        Path.Combine(root, "gameplay-records-v1", store.OwnerHash, "records.jsonl");
    private static string Root() => Path.Combine(Path.GetTempPath(), "starbridge-local-records-fix-" + Guid.NewGuid().ToString("N"));
    private static void Clean(string root) { if (Directory.Exists(root)) Directory.Delete(root, recursive: true); }

    private static Task InRoot(Action<string> test)
    {
        var root = Root();
        try { test(root); }
        finally { Clean(root); }
        return Task.CompletedTask;
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private static void Equal<T>(T expected, T actual) =>
        Check(EqualityComparer<T>.Default.Equals(expected, actual), $"Expected {expected}, got {actual}.");
}
