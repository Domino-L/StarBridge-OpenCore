using System.Reflection;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;

internal static partial class ContractAchievementTests
{
    internal static async Task LocalRunWithoutShard()
    {
        using var h = new ReaderHarness(connected: false);
        await using var missions = new LocalMissionRecords(h.DirectoryRoot);
        h.Game.ConfigureMissionRecords(missions);
        var drops = new List<string>();
        using var capture = CaptureDrops(drops);
        h.Select();
        h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n");
        Require(h.Game.CurrentSession.Server.State == "unknown" &&
            Read(h.Store).Runs.SingleOrDefault()?.AcceptedAt == LocalMissionRecordsTests.At,
            "missing shard must not suppress live acceptance");
        h.Append(LocalMissionRecordsTests.Ended(Mission, seconds: 120) + "\n");
        Require(h.Game.CurrentSession.Server.State == "unknown" && h.Queued == 1 &&
            Pending(h.Store).CompletedAt == LocalMissionRecordsTests.At.AddMinutes(2),
            "two-minute local run is pending exactly once without publishing a connection");
        await missions.FlushAsync();
        var row = (await missions.ReadAsync(Owner)).Records.Single();
        Require(row.MissionId == Mission && row.AcceptedAt == LocalMissionRecordsTests.At &&
            row.CompletedAt == Pending(h.Store).CompletedAt, "mission record matches the pending run");
        Require(drops.Count == 0, "consumed events must not be logged as discarded");
    }

    internal static Task DisconnectedDeath()
    {
        foreach (var died in new[] { false, true })
        {
            using var h = new ReaderHarness();
            h.Select();
            h.Append("<2026-10-18T03:29:00Z> <Channel Disconnection> gamerules=\"SC_Default\" reason=\"Remote Disconnect\"\n");
            Require(h.Game.CurrentSession.Server.State == "notConnected", "disconnect observed");
            h.Append(LocalMissionRecordsTests.Accepted() + "\n" + LocalMissionRecordsTests.Defined() + "\n" +
                LocalMissionRecordsTests.LiveObjective() + "\n");
            if (died) h.Append(DeathSequence(false).Replace("T05:09:", "T03:31:"));
            h.Append(LocalMissionRecordsTests.Ended(seconds: 120) + "\n");
            var pending = Read(h.Store).Runs.Single().Pending ?? throw new Exception("missing disconnected completion");
            Require(pending.CompleteRun && pending.Deaths == (died ? 1 : 0) &&
                Cloud.Awards(pending).Contains("contract-tsg-deathless") == !died,
                "only the death-free control qualifies, death plus respawn counts once");
        }
        return Task.CompletedTask;
    }

    internal static Task LocalEvidenceOnly()
    {
        var session = new GameLogSessionTracker();
        var seen = new List<FleetEvent>();
        session.ContractEvidence += (e, _) => seen.Add(e);
        void ObserveAs(string player)
        {
            foreach (var type in new[] { FleetEventType.ContractAccepted, FleetEventType.ContractShared,
                FleetEventType.ContractEnded, FleetEventType.PlayerDied, FleetEventType.PlayerRespawned })
            {
                session.EventParser = _ => new(type, player, Timestamp: Ended, SourceLine: "synthetic",
                    Contract: type is FleetEventType.PlayerDied or FleetEventType.PlayerRespawned ? null : new(Mission));
                session.Observe("synthetic", live: true);
            }
        }
        ObserveAs("LocalPlayer");
        Require(seen.Count == 0, "alias alone does not establish a local identity");
        session.EventParser = _ => new(FleetEventType.PlayerOnline, "Pilot_A");
        session.Observe("synthetic");
        ObserveAs("Other_Pilot");
        Require(seen.Count == 0, "foreign contract and life events must be ignored");
        ObserveAs("pilot_a");
        Require(seen.Count == 5 && seen.All(e => e.SourceLine is null),
            "case-insensitive local handle admits contract and life events without source text");
        return Task.CompletedTask;
    }

    private static IDisposable CaptureDrops(List<string> drops) =>
        IdentityGateJournal.Capture((stage, value) =>
        {
            if (stage == "gamelog-contract-drop") drops.Add(value);
        });

    internal static async Task HistoricalSharedAcceptance()
    {
        var accepted = LocalMissionRecordsTests.Accepted() + "\n";
        using var h = new ReaderHarness(LocalMissionRecordsTests.Shared() + "\n" + accepted, connected: false);
        h.Select();
        h.Append(accepted + LocalMissionRecordsTests.Defined() + "\n" + LocalMissionRecordsTests.LiveObjective() +
            "\n" + LocalMissionRecordsTests.Ended() + "\n");
        Require(h.Queued == 0 && Read(h.Store).Runs.Single() is
            { Shared: true, Historical: true, AcceptedAt: null, Owner: false, Pending: null },
            "historical acceptance after sharing blocks a repeated live acceptance");
        await h.History.FlushAsync();
        var rows = new LocalEventJournalReader(h.DirectoryRoot, () => h.Time.Now, () => h.History.DirectoryFor(Owner)).Read().Entries;
        Require(rows.All(e => e.EventType != nameof(FleetEventType.ContractAccepted)) &&
            rows.Any(e => e.EventType == nameof(FleetEventType.ContractEnded) && !e.Detail.Contains("接单到完成")),
            "later live evidence remains visible without a replayed acceptance or duration");
    }

    private static GameLogIdentityReader Reader(GameLogRuntime game) =>
        (GameLogIdentityReader)typeof(GameLogRuntime).GetField("_reader", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(game)!;

    internal static Task LateHeartbeatBatch()
    {
        static string Start(string id, int seconds = 0) => LocalMissionRecordsTests.Accepted(id, seconds) + "\n" +
            LocalMissionRecordsTests.Defined(id, seconds + 1) + "\n" +
            LocalMissionRecordsTests.LiveObjective(seconds + 2).Replace(LocalMissionRecordsTests.Mission, id) + "\n";
        static string Finish(string id, int seconds = 120) => LocalMissionRecordsTests.Ended(id, seconds: seconds) + "\n";
        var active = Guid.NewGuid().ToString();
        var shared = Guid.NewGuid().ToString();
        var defined = Guid.NewGuid().ToString();
        using var h = new ReaderHarness();
        h.Time.Now = LocalMissionRecordsTests.At.AddSeconds(120);
        h.Select();
        h.Append(Start(active));
        var drops = new List<string>();
        using var capture = CaptureDrops(drops);
        var reader = Reader(h.Game);
        // Grow the file after the reader has advanced but before it can confirm EOF.
        reader.BeforeCatchUpCheck = () => File.AppendAllText(h.Log, "\n");
        h.Append(LocalMissionRecordsTests.Shared(shared) + "\n" + LocalMissionRecordsTests.Defined(defined) + "\n" +
            Start(Mission) + DeathSequence(false).Replace("T05:09:", "T03:31:") + Finish(Mission));
        reader.BeforeCatchUpCheck = null;
        Require(Read(h.Store).Runs.Single().MissionId == active, "catch-up holds the consumed batch");
        h.Time.Now = h.Time.Now.AddSeconds(11);
        h.Game.Sample();
        Require(drops.Count == 0 && Pending(h.Store) is { CompleteRun: false, Deaths: 1 },
            "a delayed heartbeat retains acceptance, death and completion without certifying continuity");
        h.Append(Finish(active, 121) + Start(shared, 122) + Finish(shared, 125) + Start(defined, 126) + Finish(defined, 129));
        var runs = Read(h.Store).Runs.ToDictionary(r => r.MissionId);
        Require(runs[active].Pending is { CompleteRun: false, Owner: true, Deaths: 1 } &&
            runs[shared] is { Shared: true, Pending: { CompleteRun: false, Owner: false } } &&
            runs[defined].Pending is { CompleteRun: false, Owner: false },
            "gap covers active and pre-acceptance runs without inventing ownership");
        var fresh = Guid.NewGuid().ToString();
        h.Time.Now = h.Time.Now.AddSeconds(3);
        h.Append(Start(fresh, 131) + Finish(fresh, 134));
        Require(Read(h.Store).Runs.Single(r => r.MissionId == fresh).Pending is { CompleteRun: true, Owner: true },
            "a later independent batch has normal coverage");
        return Task.CompletedTask;
    }

    internal static Task LateHeartbeatBatchBoundary()
    {
        using var h = new ReaderHarness();
        h.Time.Now = LocalMissionRecordsTests.At.AddSeconds(-22);
        h.Select();
        var reader = Reader(h.Game);
        reader.BeforeCatchUpCheck = () => File.AppendAllText(h.Log, "\n");
        var between = Guid.NewGuid().ToString();
        h.Append(LocalMissionRecordsTests.Accepted(Mission, -22) + "\n");
        h.Time.Now = h.Time.Now.AddSeconds(11);
        h.Append(LocalMissionRecordsTests.Accepted(between, -11) + "\n");
        h.Time.Now = h.Time.Now.AddSeconds(11);
        h.Game.Sample();
        Require(Read(h.Store).Runs.Length == 0, "both late heartbeats precede the same EOF");
        reader.BeforeCatchUpCheck = null;
        h.Time.Now = h.Time.Now.AddSeconds(3);
        h.Append(LocalMissionRecordsTests.Accepted() + "\n" + LocalMissionRecordsTests.Defined() + "\n" +
            LocalMissionRecordsTests.LiveObjective() + "\n" + LocalMissionRecordsTests.Ended(seconds: 3) + "\n");
        var runs = Read(h.Store).Runs.ToDictionary(r => r.MissionId);
        Require(runs[Mission].Gap && runs[between].Gap, "each late heartbeat covers its preceding sample inclusively");
        Require(runs[LocalMissionRecordsTests.Mission] is { Gap: false, Pending: { Owner: true, CompleteRun: true } },
            "an independent acceptance after the last gap retains full eligibility in the same batch");
        return Task.CompletedTask;
    }

    internal static Task LateHeartbeatSplitAcceptance()
    {
        foreach (var flushBeforeTrailer in new[] { false, true })
        {
            using var h = new ReaderHarness();
            h.Time.Now = LocalMissionRecordsTests.At;
            h.Select();
            var reader = Reader(h.Game);
            var parts = LocalMissionRecordsTests.AcceptedMultiline();
            // The reader has queued A and buffered B's first line when the file grows.
            reader.BeforeCatchUpCheck = () => File.AppendAllText(h.Log, parts[1]);
            h.Append(LocalMissionRecordsTests.Accepted(Mission, -1) + "\n" + parts[0] + "\n");
            reader.BeforeCatchUpCheck = null;
            Require(Read(h.Store).Runs.Length == 0, "first acceptance waits for EOF");
            h.Time.Now = h.Time.Now.AddSeconds(11);
            if (flushBeforeTrailer)
            {
                h.Game.Sample(); // EOF before the trailer's terminating newline.
                Require(Read(h.Store).Runs.Single() is { MissionId: Mission, Gap: true },
                    "the first batch drains while the second acceptance is still incomplete");
            }
            h.Append("\n" + LocalMissionRecordsTests.Defined(seconds: 6) + "\n" +
                LocalMissionRecordsTests.LiveObjective(7) + "\n" + LocalMissionRecordsTests.Ended(seconds: 11) + "\n");
            var runs = Read(h.Store).Runs.ToDictionary(r => r.MissionId);
            var split = runs[LocalMissionRecordsTests.Mission];
            Require(runs[Mission].Gap && split.AcceptedAt == LocalMissionRecordsTests.At &&
                split is { Gap: true, Pending: { Owner: false, CompleteRun: false } },
                $"split acceptance keeps the first timestamp and gap (prior flush: {flushBeforeTrailer})");
        }
        return Task.CompletedTask;
    }

    internal static Task HistoricalEndWithoutAcceptance()
    {
        foreach (var shared in new[] { false, true })
        {
            using var h = new ReaderHarness(shared ? LocalMissionRecordsTests.Shared() + "\n" +
                LocalMissionRecordsTests.Ended() + "\n" : LocalMissionRecordsTests.Defined() + "\n");
            if (!shared)
            {
                // Keep startup historical while the definition waits for the delayed end.
                var reader = Reader(h.Game);
                reader.BeforeCatchUpCheck = () =>
                {
                    reader.BeforeCatchUpCheck = null;
                    File.AppendAllText(h.Log, LocalMissionRecordsTests.Ended() + "\n");
                    h.Time.Now = h.Time.Now.AddSeconds(11);
                };
            }
            h.Select();
            h.Append(LocalMissionRecordsTests.Accepted() + "\n" + LocalMissionRecordsTests.Ended() + "\n");
            var run = Read(h.Store).Runs.Single();
            Require(run.Shared == shared && run.Gap == !shared && run.Historical &&
                run.AcceptedAt is null && run.Pending is null && h.Queued == 0,
                "historical end blocks replay after " + (shared ? "a share" : "a delayed definition"));
        }
        return Task.CompletedTask;
    }

    internal static async Task RejectedHistoryBatch()
    {
        using var h = new ReaderHarness(connected: false);
        h.Expected = "Other_Pilot";
        h.Select();
        h.Append(LocalMissionRecordsTests.Accepted() + "\n" + LocalMissionRecordsTests.Ended() + "\n");
        h.Expected = "Pilot_A";
        h.Game.Sample();
        await h.History.FlushAsync();
        var history = new LocalEventJournalReader(h.DirectoryRoot, () => h.Time.Now, () => h.History.DirectoryFor(Owner));
        Require(history.Read().Entries.Count == 0, "a later identity match cannot flush a rejected account's contracts");
        h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n" + LocalMissionRecordsTests.Ended(Mission) + "\n");
        await h.History.FlushAsync();
        Require(history.Read().Entries.Any(e => e.EventType == nameof(FleetEventType.ContractEnded)),
            "confirmed local history still records without a shard");
    }

    internal static Task RepeatedDiscardJournal()
    {
        using var h = new ReaderHarness();
        h.Select();
        h.Expected = "Other_Pilot";
        var drops = new List<string>();
        using var capture = CaptureDrops(drops);
        var line = LocalMissionRecordsTests.Accepted() + "\n";
        h.Append(line);
        // Fail every EOF check. The reader resets and replays the same source each time.
        Reader(h.Game).BeforeCatchUpCheck = () => throw new IOException();
        h.Game.Sample();
        h.Game.Sample();
        h.Time.Now = h.Time.Now.AddMilliseconds(500);
        h.Game.Sample();
        h.Append(LocalMissionRecordsTests.Ended() + "\n");
        h.Time.Now = h.Time.Now.AddMilliseconds(500);
        h.Game.Sample();
        Require(drops.SequenceEqual(["code=handle_mismatch count=1", "code=source_rejected count=1", "code=source_rejected count=2"]),
            "repeat drops are suppressed independently by reason and count");
        h.Time.Now = h.Time.Now.AddMilliseconds(59500);
        h.Game.Sample();
        Require(drops.Count == 4 && drops.Last() == "code=source_rejected count=2",
            "same fault logs again 60 seconds after its last report");
        return Task.CompletedTask;
    }

    internal static Task ContractDiscardJournal()
    {
        using var h = new ReaderHarness();
        h.Select();
        var drops = new List<string>();
        using var capture = CaptureDrops(drops);
        void Expect(string code, int count)
        {
            Require(drops.SequenceEqual([$"code={code} count={count}"]), "expected one sanitized drop for " + code);
            drops.Clear();
        }

        h.Expected = "Other_Pilot";
        h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n" + LocalMissionRecordsTests.Ended(Mission) + "\n");
        Expect("handle_mismatch", 2);
        Require(Read(h.Store).Runs.Length == 0 && h.Queued == 0, "wrong verified account never records");
        using (var quit = new ReaderHarness())
        {
            quit.Select();
            quit.Expected = "Other_Pilot";
            quit.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n<2026-10-18T03:31:00Z> <SystemQuit> CSystem::Quit\n");
            Expect("source_rejected", 1);
        }
        h.Expected = "Pilot_A";
        h.Game.EventParser = line => line.Contains("synthetic-fault")
            ? throw new InvalidDataException()
            : new FleetEvent(FleetEventType.ContractAccepted, "LocalPlayer", Contract: new(Mission));
        h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n<2026-10-18T03:31:00Z> synthetic-fault\n");
        Expect("read_fault", 1);
        h.Game.EventParser = null;
        h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n" + ReaderHarness.Header("2026-10-18T04:00:00Z")
            .Replace("Pilot_A", "Other_Pilot"));
        Expect("read_rejected", 1);

        // Isolate defensive clears that normally follow another drain (e.g. process exit
        // resets the reader before CompleteContractRead sees notRunning).
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        static void Stage(GameLogRuntime game)
        {
            var batch = (List<(FleetEvent, bool)>)typeof(GameLogRuntime).GetField("_contractEvents", flags)!.GetValue(game)!;
            batch.Add((new(FleetEventType.ContractAccepted, "LocalPlayer", Contract: new(Mission)), true));
        }
        static void Complete(GameLogRuntime game) => typeof(GameLogRuntime).GetMethod("CompleteContractRead", flags)!
            .Invoke(game, [CancellationToken.None, "Pilot_A"]);

        var reader = Reader(h.Game);
        Stage(h.Game);
        reader.Reset();
        reader.Reset();
        Expect("source_reset", 1);
        Stage(h.Game);
        h.Game.ConfigureContracts(h.Store);
        Expect("reconfigured", 1);
        h.ProcessState = "notRunning";
        h.Game.Sample();
        Stage(h.Game);
        Complete(h.Game);
        Expect("not_running", 1);
        using var inactive = new ReaderHarness(contracts: false);
        Stage(inactive.Game);
        Complete(inactive.Game);
        Expect("no_consumer", 1);
        return Task.CompletedTask;
    }
}
