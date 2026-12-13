using System.Collections.Concurrent;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Overlay;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Notifications.ContractCollaborationNotices;

internal static class ContractOutcomeNoticeTests
{
    private static readonly BridgeAccountContext Owner = new("test", "legacy", "synthetic-outcomes");
    private const string Definition = "ee000000-0000-0000-0000-000000000001";
    private const string Objective = "ed000000-0000-0000-0000-000000000001";
    private const string LimitHud = "<SHUDEvent_OnNotification> Added notification \"Contract Not Accepted: Contract Limit Exceeded\" [0] to queue.";

    internal static async Task VerifyAsync()
    {
        await EndingsAsync();
        await TimingAsync();
        await RecordsAsync();
        await BurstAsync();
        await GapAndReplayAsync();
        await DroppedShareAcrossSamplesAsync();
        await IdentifiedDamagedLineAsync();
        DamagedLineThroughReader();
        await LateHeartbeatAsync();
        await SameRunRecordAsync();
        VerifyPresetCompatibility();
    }

    private static async Task EndingsAsync()
    {
        await using var f = new Fixture();
        f.Accept(1);
        f.Clock.Advance(760);
        f.End(1, "COMPLETED");
        f.Fallback(1, "Fail");
        f.Fallback(2, "Fail");
        f.Fallback(3, "Abandon");
        await f.FlushAsync(5);
        f.End(4, "ENDED");
        f.Fallback(5, "Deactivate");
        f.Log(LimitHud);
        await f.FlushAsync(5);

        var rows = f.Rows;
        Check(rows.Count(r => r.Kind == Completed) == 1 && rows.Count(r => r.Kind == Failed) == 1 &&
            rows.Count(r => r.Kind == Abandoned) == 1 && rows.Count(r => r.Kind == Ended) == 2 &&
            rows.Count(r => r.Kind == OwnAccepted) == 1 && rows.Count(r => r.Kind == LimitReached) == 1,
            "every kind is retained and the first ending wins");
        Check(Copy(rows.Single(r => r.Kind == Completed), "zh-CN") ==
            ("完成《护航》", "用时 12 分 40 秒"), "own contract acceptance sets the clock");
        Check(Copy(rows.Single(r => r.Kind == Failed), "zh-CN") ==
            ("合约失败一份合约", ""), "unknown contract and unknown timing");
        Check(Copy(rows.Single(r => r.Kind == LimitReached), "zh-TW") ==
            ("接不了新合約", "合約數已滿"), "contract capacity notice");
        f.JournalBatch.Complete(() => true);
        var lease = new EventSourceLease(Owner, 1, 1, SharedActivityEventTypes.All);
        using var shared = new SharedActivityEventSource(f.Journal, f.Clock);
        shared.Activate(lease);
        var exported = JsonSerializer.Serialize(shared.Take(lease));
        var kinds = new[] { Completed, Failed, Abandoned, Ended, OwnAccepted, LimitReached };
        Check(kinds.All(kind => SharedActivityEvent.Category(kind) == SharedActivityEventTypes.None &&
            !exported.Contains(kind, StringComparison.Ordinal) && f.Journal.Entries.All(e => e.EventType != kind)),
            "new presentation types never enter the journal or shared event output");
        Check(!f.EventTypes.Contains(FleetEventType.ContractLimitReached), "capacity does not enter contract upload evidence");
    }

    private static async Task TimingAsync()
    {
        await using var f = new Fixture();
        f.Share(1);
        f.Accept(1);
        f.Clock.Advance(2);
        f.ObjectiveState(1, "INPROGRESS", created: true);
        f.Clock.Advance(1683);
        f.Fallback(1, "Complete");
        await f.FlushAsync(5);
        Check(Copy(f.Rows.Single(r => r.Kind == Completed), "zh-CN") ==
            ("完成《护航》", "用时 28 分 05 秒（从你加入算）"), "full shared contract times from acceptance");

        f.Share(2);
        f.ObjectiveState(2, "COMPLETED", created: false);
        f.Accept(2);
        f.Clock.Advance(15);
        f.ObjectiveState(2, "INPROGRESS", created: true);
        f.End(2, "FAILED");
        await f.FlushAsync(5);
        Check(f.Rows.Single(r => r.Kind == Failed).ElapsedSeconds is null, "partial shared run hides timing");

        f.Accept(3);
        f.Clock.Advance(60);
        f.Log("<Channel Disconnection> gamerules=\"SC_Default\" reason=\"Remote Disconnect\"");
        f.Connect();
        f.Accept(3);
        f.End(3, "COMPLETED");
        await f.FlushAsync(5);
        Check(f.Rows.First(r => r.Kind == Completed).ElapsedSeconds is null, "same-shard reconnect invalidates timing");

        f.Accept(4);
        await f.FlushAsync();
        f.Session.Reset();
        f.Identify();
        f.Connect();
        f.Accept(4, live: false);
        f.End(4, "COMPLETED");
        await f.FlushAsync(5);
        Check(f.Rows.First(r => r.Kind == Completed).ElapsedSeconds is null, "replayed acceptance after restart cannot time a run");

        f.Accept(5);
        f.Clock.Advance(43201);
        f.End(5, "COMPLETED");
        await f.FlushAsync(5);
        Check(f.Rows.First(r => r.Kind == Completed).ElapsedSeconds is null, "rejects durations above twelve hours");

        f.Accept(6);
        f.Clock.Advance(-1);
        f.End(6, "FAILED");
        await f.FlushAsync(6);
        Check(f.Rows.First(r => r.Kind == Failed).ElapsedSeconds is null, "rejects negative durations");

        f.Accept(7);
        f.Clock.Advance(3900);
        f.End(7, "FAILED");
        await f.FlushAsync(5);
        Check(Copy(f.Rows.First(r => r.Kind == Failed), "zh-CN").Detail == "用时 1 小时 05 分",
            "hours use a two-digit minute component");
    }

    private static async Task RecordsAsync()
    {
        await using var f = new Fixture();
        var past = f.Clock.GetUtcNow().AddHours(-1);
        await f.Records.MergeAsync(Owner, [
            new(Id(90), Definition, "escort", past.AddSeconds(-902), past, "live", false, false),
            new(Id(91), Definition, "escort", past.AddSeconds(-901), past, "live", true, false, true),
            new(Id(92), Definition, "escort", past.AddSeconds(-10), past, "live", true, false, false),
            new(Id(1), Definition, "escort", past.AddSeconds(-50), past, "live", false, false)
        ], () => true);
        f.Accept(1);
        f.Define(1);
        f.Clock.Advance(760);
        f.End(1, "COMPLETED");
        await f.FlushAsync(5);
        Check(Copy(f.Rows.Single(r => r.Kind == Completed), "zh-CN") ==
            ("完成《护航》· 新纪录", "用时 12 分 40 秒（原最快 15 分 01 秒）"),
            "uses eligible history, excluding the current mission and partial shared runs");

        await using var tie = new Fixture();
        await tie.Records.MergeAsync(Owner, [
            new(Id(91), Definition, "escort", past.AddSeconds(-901), past, "live", true, false, true)
        ], () => true);
        tie.Accept(2);
        tie.Define(2);
        tie.Clock.Advance(901);
        tie.End(2, "COMPLETED");
        await tie.FlushAsync(5);
        Check(tie.Rows.Single(r => r.Kind == Completed).PreviousSeconds is null, "a tie is not a new record");

        var path = Path.Combine(f.Records.DirectoryFor(Owner)!, LocalMissionRecordsStore.FileName);
        File.WriteAllText(path, "{ malformed");
        f.Accept(3);
        f.Define(3);
        f.Clock.Advance(60);
        f.End(3, "COMPLETED");
        await f.FlushAsync(5);
        Check(f.Rows.First(r => r.Kind == Completed) is { ElapsedSeconds: 60, PreviousSeconds: null },
            "unreadable history still allows current timing");
        Check(File.ReadAllText(path) == "{ malformed", "comparison does not rewrite the task records");
    }

    private static async Task BurstAsync()
    {
        await using var f = new Fixture();
        for (var i = 1; i <= 5; i++)
        {
            f.Clock.Advance(1);
            f.End(i, i <= 3 ? "COMPLETED" : "FAILED");
            await f.FlushAsync();
        }
        Check(f.Rows.Length == 5 && f.Sink.Notices.IsEmpty, "rows are saved individually while the window is open");
        await f.FlushAsync(1);
        var titles = f.Sink.Notices.Select(n => n.Copy!("zh-CN").Title).ToArray();
        Check(titles.Length == 2 && titles.Contains("完成 3 份合约") && titles.Contains("2 份合约失败"),
            "more than three endings in five seconds aggregate by outcome");
    }

    private static async Task GapAndReplayAsync()
    {
        await using var f = new Fixture();
        f.Accept(1, live: false);
        f.End(1, "COMPLETED", live: false);
        f.Fallback(1, "Complete");
        f.Session.Reset();
        f.Identify();
        f.Connect();
        f.Fallback(1, "Complete");

        f.Clock.Advance(16);
        f.Accept(2);
        f.Log($"<PlayerJoined> Received PlayerJoined push message for: mission_id {Id(2)} - player_id 7777");
        f.Session.EventParser = _ => throw new InvalidDataException();
        f.Log($"<MissionShared> Received share push message: mission_id {Id(2)}");
        f.Session.EventParser = null;
        f.Share(3); // This line is skipped in the faulted sample.
        await f.FlushAsync(31);
        f.Unblock();
        f.Accept(3);
        f.Log($"<PlayerJoined> Received PlayerJoined push message for: mission_id {Id(3)} - player_id 8888");
        f.End(3, "COMPLETED");
        f.End(4, "COMPLETED");
        await f.FlushAsync(31);

        Check(f.Skipped == 1, "a MissionShared with mission_id is quarantined on the blocked path");
        Check(f.Rows.Count(r => r.Kind == Completed) == 2, "backfill/duplicate suppressed, gap rows retained");
        Check(f.Sink.Notices.Select(n => n.Type).SequenceEqual([Completed]),
            "classifier gap keeps affected teammates and outcomes out of the overlay");
    }

    // FIX1 P1-1: an incoming share lost in one sample, its acceptance read in the next.
    private static async Task DroppedShareAcrossSamplesAsync()
    {
        await using var f = new Fixture();
        f.Clock.Advance(30);
        f.Interrupt();
        await f.FlushAsync();
        f.Accept(1);
        f.Define(1);
        f.ObjectiveState(1, "INPROGRESS", created: true);
        f.Clock.Advance(40);
        f.Join(1, "777");
        await f.FlushAsync(31);
        f.Clock.Advance(600);
        f.End(1, "COMPLETED");
        await f.FlushAsync(6);
        Check(f.Sink.Notices.IsEmpty, "an acceptance after an unidentified gap neither times nor announces the contract");
        Check(f.Rows.Single(r => r.Kind == Completed).ElapsedSeconds is null, "no own-run time after a lost share");
        Check(!f.Rows.Any(r => r.Kind == Accepted && r.Count > 0) || f.Sink.Notices.All(n => n.Type != Accepted),
            "the join card is never shown for an uncertain contract");

        f.Clock.Advance(1000);
        f.Accept(2);
        f.Clock.Advance(60);
        f.End(2, "COMPLETED");
        await f.FlushAsync(6);
        Check(f.Rows.First(r => r.Kind == Completed).ElapsedSeconds == 60 && f.Sink.Notices.Any(n => n.Type == Completed),
            "after the window a new contract is timed and shown again");
    }

    // FIX1 P1-1: a damaged line that names its mission quarantines only that mission.
    private static async Task IdentifiedDamagedLineAsync()
    {
        await using var f = new Fixture();
        f.Clock.Advance(30);
        f.Interrupt(Id(2));
        await f.FlushAsync();
        f.Accept(2);
        f.Accept(3);
        f.Clock.Advance(60);
        f.End(2, "COMPLETED");
        f.End(3, "COMPLETED");
        await f.FlushAsync(6);
        var rows = f.Rows.Where(r => r.Kind == Completed).ToArray();
        Check(rows.Length == 2 && rows.Count(r => r.ElapsedSeconds == 60) == 1 && f.Sink.Notices.Count(n => n.Type == Completed) == 1,
            "only the named mission is silenced; the other contract is timed and shown");
    }

    // FIX1 P1-1: the real reader recovers mission ids from a line that is not valid UTF-8.
    private static void DamagedLineThroughReader()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-cx-damaged-" + Guid.NewGuid().ToString("N"));
        var log = Path.Combine(root, "LIVE", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(log)!);
        try
        {
            var session = new GameLogSessionTracker();
            session.ContractEvidence += (_, _) => { };
            var reader = new GameLogIdentityReader(session);
            var interruptions = new List<(IReadOnlyList<string> Missions, bool Identified)>();
            reader.ContractReadInterrupted += () => interruptions.Add(reader.TakeDamagedContractLine());
            File.WriteAllText(log, "<2026-10-18T03:00:01Z> [Notice] nickname=\"Pilot_A\" playerGEID=12345" + "\n" +
                "<2026-10-18T03:00:01Z> <Join PU> connected to shard[pub_sc_alpha_apse1_123]" + "\n");
            var process = new GameProcessSession("running", log, DateTimeOffset.Parse("2026-10-18T03:00:00Z"), "synthetic-game-1");
            var now = DateTimeOffset.Parse("2026-10-18T03:05:00Z");
            reader.ReadCurrent(log, process, now);
            using (var stream = new FileStream(log, FileMode.Append))
            {
                stream.Write(System.Text.Encoding.ASCII.GetBytes(
                    $"<2026-10-18T03:01:00Z> [Notice] <MissionShared> Received share push message: ownerId[1] - missionId[{Id(5)}] "));
                stream.Write([0xC3, 0x28, 0x0A]);
            }
            reader.ReadCurrent(log, process, now);
            Check(interruptions.Count == 1 && interruptions[0].Identified && interruptions[0].Missions.SequenceEqual([Id(5)]),
                "a damaged share line reports its mission id as identified");
            Check(reader.TakeDamagedContractLine() is { Identified: false, Missions.Count: 0 },
                "damaged-line ids are valid only inside the interruption");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    // FIX1 P2-4: a late heartbeat with complete lines only voids the elapsed time.
    private static async Task LateHeartbeatAsync()
    {
        await using var f = new Fixture();
        f.Accept(1);
        f.Clock.Advance(30);
        f.Notifier.InvalidateTiming();
        f.End(1, "COMPLETED");
        await f.FlushAsync(6);
        Check(f.Rows.Single(r => r.Kind == Completed).ElapsedSeconds is null &&
            f.Sink.Notices.Any(n => n.Type == Completed), "the completion is still shown, without a time");
    }

    // FIX1 P2-3: two completions of one kind in the same run compare in ending order.
    private static async Task SameRunRecordAsync()
    {
        await using var f = new Fixture();
        var past = f.Clock.GetUtcNow().AddHours(-1);
        await f.Records.MergeAsync(Owner, [
            new(Id(90), Definition, "escort", past.AddSeconds(-100), past, "live", false, false)
        ], () => true);
        f.Accept(1); f.Define(1);
        f.Accept(2); f.Define(2);
        f.Clock.Advance(60);
        f.End(1, "COMPLETED");
        f.Clock.Advance(20);
        f.End(2, "COMPLETED");
        await f.FlushAsync(6);
        var rows = f.Rows.Where(r => r.Kind == Completed).ToArray();
        Check(rows.Single(r => r.ElapsedSeconds == 60).PreviousSeconds == 100 &&
            rows.Single(r => r.ElapsedSeconds == 80).PreviousSeconds is null,
            "only the faster run is a new record, independent of record writes");
    }

    private static void VerifyPresetCompatibility()
    {
        var baseline = StarBridge.Core.Overlay.OverlayDisplaySettings.Default;
        var layout = StarBridge.Core.Overlay.InformationOverlayDefaults.CreateLayout(StarBridge.Core.Overlay.InformationOverlayPresetCodec.DefaultPresetId);
        var preset = new OverlayPresetDocument(baseline with { ContractEventTypes = 0 }, layout, OverlayPresetSources.Default);
        var oldDocument = preset.Serialize();
        var sidecar = preset.SerializeVisor(oldDocument);
        Check(!oldDocument.Contains("contractEventTypes"), "strict legacy workspace JSON keeps its original fields");
        Check(OverlayPresetDocument.Parse(oldDocument, sidecar).Settings.ContractEventTypes == 0,
            "a matching sidecar retains explicitly disabled entries");
        Check(OverlayPresetDocument.Parse(oldDocument).Settings.ContractEventTypes == baseline.ContractEventTypes,
            "old presets read the default entries");
    }

    private static string Id(int n) => $"fa000000-0000-0000-0000-{n:X12}".ToLowerInvariant();

    private sealed class Fixture : IAsyncDisposable
    {
        private readonly string _root = Path.Combine(Path.GetTempPath(), "starbridge-cx-outcomes-" + Guid.NewGuid().ToString("N"));
        private readonly ContractCollaborationNotices _store;
        private readonly ContractJoinNotifier _notifier;
        private bool _blocked;
        internal readonly ManualClock Clock = new();
        internal readonly OverlaySink Sink = new();
        internal readonly LocalMissionRecords Records;
        internal readonly LocalGameEventJournal Journal;
        internal readonly GameLogJournalBatch JournalBatch;
        internal readonly GameLogSessionTracker Session;
        internal readonly List<FleetEventType> EventTypes = [];
        internal int Skipped { get; private set; }
        internal ContractCollaborationNotice[] Rows => _store.Read(Owner);

        internal Fixture()
        {
            _store = new(_root, Clock);
            Records = new(_root);
            Journal = new(Path.Combine(_root, "local-event-log.json"), Clock.GetUtcNow);
            Journal.Load();
            JournalBatch = new(Journal);
            JournalBatch.BeginRead();
            _notifier = new(Clock);
            _notifier.Configure(_store, Sink);
            Session = new(JournalBatch)
            {
                ContractCollaboration = _notifier,
                ContractReadingBlocked = () => _blocked,
                ContractLineSkipped = line => { Skipped++; Quarantine(line); }
            };
            Session.ContractEvidence += (e, _) => EventTypes.Add(e.Type);
            Session.ContractFault += (_, line) =>
            {
                _blocked = true;
                _notifier.MarkSampleGap();
                Quarantine(line);
            };
            Identify();
            Connect();
        }

        private void Quarantine(string line)
        {
            for (var i = 0; i + 36 <= line.Length; i++)
                if (Guid.TryParseExact(line.AsSpan(i, 36), "D", out var id))
                    _notifier.Quarantine(id.ToString("D"));
        }

        internal void Unblock() => _blocked = false;
        internal ContractJoinNotifier Notifier => _notifier;
        internal void Interrupt(params string[] missions) => _notifier.ObserveReadInterruption(missions, missions.Length > 0);
        internal void Join(int id, string player) =>
            Log($"<PlayerJoined> Received PlayerJoined push message for: mission_id {Id(id)} - player_id {player}");
        internal void Log(string message, bool live = true) =>
            Session.Observe($"<{Clock.GetUtcNow():yyyy-MM-ddTHH:mm:ss.fffZ}> [Notice] {message}", live);
        internal void Identify() => Log("nickname=\"SyntheticPilot\" playerGEID=123456");
        internal void Connect() => Log("<Join PU> shard[pub_stanton_us_100]");
        internal void Accept(int id, bool live = true) =>
            Log($"<SHUDEvent_OnNotification> Added notification \"Contract Accepted: 护航\" MissionId: [{Id(id)}]", live);
        internal void Share(int id) => Log($"<MissionShared> Received share push message: mission_id {Id(id)}");
        internal void Define(int id) =>
            Log($"<CLocalMissionPhaseMarker::CreateMarker> missionId[{Id(id)}] contract [escort][{Definition}]");
        internal void ObjectiveState(int id, string state, bool created) =>
            Log($"<ObjectiveUpserted> mission_id {Id(id)} objective_id {Objective} state MISSION_OBJECTIVE_STATE_{state} created {(created ? 1 : 0)}");
        internal void End(int id, string state, bool live = true) =>
            Log($"<MissionEnded> mission_id {Id(id)} mission_state MISSION_STATE_{state}", live);
        internal void Fallback(int id, string state) =>
            Log($"<EndMission> MissionId[{Id(id)}] Player[SyntheticPilot] CompletionType[{state}]");

        internal async Task FlushAsync(int seconds = 0)
        {
            Clock.Advance(seconds);
            await Task.WhenAll(_notifier.Flush(Owner, () => true, Records));
            _notifier.BeginSample();
        }

        public async ValueTask DisposeAsync()
        {
            await Records.DisposeAsync();
            Journal.Dispose();
            if (Directory.Exists(_root)) Directory.Delete(_root, true);
        }
    }

    private sealed class ManualClock : TimeProvider
    {
        private DateTimeOffset _now = new(2026, 11, 23, 10, 0, 0, TimeSpan.Zero);
        public override DateTimeOffset GetUtcNow() => _now;
        internal void Advance(int seconds) => _now = _now.AddSeconds(seconds);
    }

    private sealed class OverlaySink : ILocalGameOverlayEventSink
    {
        internal readonly ConcurrentQueue<LocalGameOverlayNotice> Notices = new();
        public ValueTask<bool> TryPresentLocalGameEventAsync(LocalGameOverlayNotice notice, CancellationToken cancellation)
        {
            Notices.Enqueue(notice);
            return ValueTask.FromResult(true);
        }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
