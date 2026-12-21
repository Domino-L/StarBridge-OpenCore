using StarBridge.Core.Events;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Achievements;

internal static partial class ContractAchievementTests
{
    private const string SiegePhase = "phase_ee0c3464-ca0f-48e6-9f5b-5418113d449b";
    private const string OtherSiege = "00000000-0000-4000-8000-000000000002";
    private static DateTimeOffset SiegeStart => Ended.AddMinutes(-85);
    private static string SiegeLine(int minute, string body) => $"<{SiegeStart.AddMinutes(minute):O}> [Notice] {body}";
    private static string SiegeHud(string title, string objective = "") =>
        $"<SHUDEvent_OnNotification> Added notification \"{title}: \" [1] to queue. New queue size: 1, MissionId: [{Mission}], ObjectiveId: [{objective}]";
    private static string SiegeAccept => SiegeHud("已接受合约：从九尾手中夺回平台 <Synthetic>");
    private static string SiegeStartHud => SiegeHud("新的任务：抵达索兰奇平台");
    private static string SiegeLines(params (int Minute, string Text)[] lines) =>
        string.Concat(lines.Select(l => SiegeLine(l.Minute, l.Text) + "\n"));
    private static string SiegeFinish => SiegeLines((84, SiegeObjective()), (85, SiegeEnd()));
    private static string SiegeObjective(string state = "COMPLETED", string mission = Mission) =>
        $"<ObjectiveUpserted> Received ObjectiveUpserted push message for: mission_id {mission} - objective_id {SiegePhase} - state MISSION_OBJECTIVE_STATE_{state} - created 0 - flags=Hidden|ShowInLog|";
    private static string SiegeEnd(string type = "Complete", string pilot = "Pilot_A") =>
        $"<EndMission> Ending mission for player. MissionId[{Mission}] Player[{pilot}] PlayerId[12345] CompletionType[{type}] Reason[{(type == "Abandon" ? "Player left" : "Mission Ended")}]";
    private static (FleetEvent Event, bool Live) SiegeEvent(int minute, string body, bool live = true) =>
        (new RegexLogEventParser().TryParse(SiegeLine(minute, body))! with { SourceLine = null }, live);
    private static (FleetEvent Event, bool Live) SiegeMarker(bool live = true) =>
        SiegeEvent(0, SiegeHud("新的任务：抵达索兰奇平台"), live);
    private static ContractAchievementStore SiegeRun(params (FleetEvent Event, bool Live)[] events)
    {
        var store = new ContractAchievementStore(Root());
        new ContractRunTracker(store).Observe(Owner, HandleHash, events, () => true, ownershipCovered: true);
        return store;
    }

    internal static Task OrisonFull()
    {
        var first = SiegeEvent(-1, SiegeAccept);
        var accepted = Pending(SiegeRun(first, SiegeMarker(), SiegeEvent(23, SiegeAccept),
            SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(accepted is { Contract: "Orison_Siege", CompleteRun: true, Owner: false, Deaths: 0 } &&
            accepted.AcceptedAt == SiegeStart.AddMinutes(-1) && accepted.ArrivedAt == SiegeStart &&
            accepted.CompletedAt - accepted.ArrivedAt <= TimeSpan.FromMinutes(90), "full run supplies all four award conditions");
        Require(Pending(SiegeRun(first, SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd()))) is
            { CompleteRun: true, ArrivedAt: null, Contract: "Orison_Siege" }, "mid-join with a real acceptance has no start");
        Require(Pending(SiegeRun(first, SiegeEvent(85, SiegeEnd()))).Contract == "unknown", "accept title alone is not a siege");
        var full = Pending(SiegeRun(SiegeMarker(), SiegeEvent(1, SiegeHud("新的任务：抵达索兰奇平台")),
            SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(full is { Contract: "Orison_Siege", Owner: false, CompleteRun: true, Deaths: 0, DefinitionId: null } &&
            full.AcceptedAt == SiegeStart && full.ArrivedAt == SiegeStart && full.CompletedAt == Ended,
            "first live start preserved without acceptance or created flag");
        var mid = Pending(SiegeRun(SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(mid is { Contract: "Orison_Siege", ArrivedAt: null, CompleteRun: true, Owner: false } &&
            mid.AcceptedAt == SiegeStart.AddMinutes(84), "phase alone opens a mid-join without arrival");
        var reversed = Pending(SiegeRun(SiegeEvent(1, SiegeObjective("INPROGRESS")),
            SiegeEvent(2, SiegeHud("新的任务：抵达索兰奇平台")), SiegeEvent(84, SiegeEnd()), SiegeEvent(85, SiegeObjective())));
        Require(reversed.AcceptedAt == SiegeStart.AddMinutes(1) && reversed.ArrivedAt == SiegeStart.AddMinutes(2) &&
            reversed.CompletedAt == SiegeStart.AddMinutes(84), "late phase confirmation retains local completion time");
        return Task.CompletedTask;
    }

    internal static Task OrisonDeaths()
    {
        using var h = new ReaderHarness();
        h.Select();
        h.Append(SiegeLines((-1, SiegeAccept)) + DeathSequence(false).Replace("T05:09:", "T04:40:") +
            SiegeLines((0, SiegeAccept), (0, SiegeStartHud)) + DeathSequence(true) +
            SiegeLines((30, SiegeAccept), (31, SiegeStartHud), (32, SiegeAccept)) + SiegeFinish);
        var repeated = Pending(h.Store);
        Require(repeated.Deaths == 2 && repeated.AcceptedAt == SiegeStart.AddMinutes(-1) &&
            repeated.ArrivedAt == SiegeStart, "before identification and afterwards each death counts once across repeated HUD pushes");
        (FleetEvent, bool) Life(int minute, FleetEventType type) =>
            (new(type, "LocalPlayer", Timestamp: SiegeStart.AddMinutes(minute)), true);
        var observation = Pending(SiegeRun(Life(-1, FleetEventType.PlayerDied), SiegeMarker(),
            Life(1, FleetEventType.PlayerDowned), Life(2, FleetEventType.PlayerRevived),
            Life(3, FleetEventType.PlayerDied), Life(4, FleetEventType.PlayerRespawned),
            Life(5, FleetEventType.PlayerRespawned), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(observation.Deaths == 2, "count deaths from the marker, including a standalone respawn");
        return Task.CompletedTask;
    }

    internal static Task OrisonContinuity()
    {
        foreach (var restart in new[] { false, true })
        {
            var store = new ContractAchievementStore(Root());
            var tracker = new ContractRunTracker(store);
            tracker.Observe(Owner, HandleHash, [SiegeMarker()], () => true);
            if (restart) tracker = new(store); else tracker.Break(Owner);
            tracker.Observe(Owner, HandleHash, [SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())], () => true);
            var observation = Pending(store);
            Require(observation.CompleteRun && observation.ArrivedAt is null,
                "uncovered restart or damaged data retains completion only");
        }
        using var h = new ReaderHarness();
        h.Select();
        h.Append(SiegeLines((-1, SiegeAccept)));
        h.Time.Now = h.Time.Now.AddSeconds(11);
        h.Append(SiegeLines((0, SiegeStartHud)) + SiegeFinish);
        Require(Pending(h.Store) is { CompleteRun: true, Deaths: 0 } stalled && stalled.ArrivedAt == SiegeStart,
            "delayed sampling with intact bytes costs neither award");
        using var broken = new ReaderHarness();
        broken.Select();
        broken.Append(SiegeLines((-1, SiegeAccept)));
        broken.Append(SiegeLine(0, "<SHUDEvent_OnNotification> Added notification \"新的任务：") + "\n" +
            SiegeLines((1, SiegeStartHud)) + SiegeFinish);
        Require(Pending(broken.Store) is { CompleteRun: true, ArrivedAt: null }, "truncated title before identification");
        using var split = new ReaderHarness();
        split.Select();
        split.Append(SiegeLines((-1, SiegeAccept), (0, SiegeStartHud), (84, SiegeObjective()),
            (84, "<SHUDEvent_OnNotification> Added notification \"新的任务："), (85, SiegeEnd())));
        Require(Pending(split.Store) is { CompleteRun: true, ArrivedAt: null },
            "valid live phase and end on opposite sides of a damaged line still count");
        using var truncated = new ReaderHarness();
        truncated.Select();
        truncated.Append(SiegeLines((0, SiegeStartHud), (1, SiegeObjective().Split(" - state")[0])) + SiegeFinish);
        Require(Pending(truncated.Store) is { CompleteRun: true, ArrivedAt: null }, "truncated objective with valid UTF-8");
        return Task.CompletedTask;
    }

    internal static Task OrisonReplay()
    {
        var replay = SiegeRun(SiegeMarker(false), SiegeEvent(84, SiegeObjective(), false), SiegeEvent(85, SiegeEnd(), false));
        Require(Read(replay).Runs.All(r => r.Pending is null && r.Outcome is null), "replay cannot finish a run");
        var mid = Pending(SiegeRun(SiegeMarker(false), SiegeEvent(1, SiegeObjective("INPROGRESS")),
            SiegeEvent(2, SiegeHud("新的任务：抵达索兰奇平台"), false), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(mid.ArrivedAt == SiegeStart && mid.AcceptedAt == SiegeStart, "startup can reconstruct a previously unseen start");
        foreach (var phaseLive in new[] { false, true })
            Require(Read(SiegeRun(SiegeMarker(), SiegeEvent(84, SiegeObjective(), phaseLive),
                SiegeEvent(85, SiegeEnd(), !phaseLive))).Runs.Single().Pending is null, "both final facts must be live");
        using var h = new ReaderHarness(SiegeLines((-1, SiegeAccept), (0, SiegeStartHud)) + DeathSequence(false));
        h.Select();
        Require(h.Queued == 0, "opening mid-siege grants nothing");
        h.Append(SiegeFinish);
        Require(Pending(h.Store) is { CompleteRun: true, Deaths: 1 } opened && opened.ArrivedAt == SiegeStart,
            "reader replay can supply start and a death with no prior journal");
        return Task.CompletedTask;
    }

    internal static Task OrisonRestart()
    {
        foreach (var coverage in new[] { "start", "span", "missing" })
        {
            var store = new ContractAchievementStore(Root());
            var checkpoint = SiegeEvent(20, SiegeAccept);
            var death = new FleetEvent(FleetEventType.PlayerDied, "LocalPlayer", Timestamp: SiegeStart.AddMinutes(10));
            var respawn = new FleetEvent(FleetEventType.PlayerRespawned, "LocalPlayer", Timestamp: SiegeStart.AddMinutes(11));
            new ContractRunTracker(store).Observe(Owner, HandleHash,
                [SiegeEvent(-1, SiegeAccept), SiegeMarker(), (death, true), (respawn, true), checkpoint], () => true);
            var restarted = new ContractRunTracker(store);
            List<(FleetEvent, bool)> catchup = [];
            if (coverage == "start") catchup.AddRange([SiegeMarker(false), (death, false), (respawn, false)]);
            if (coverage == "span") catchup.Add((checkpoint.Event, false));
            catchup.Add((death with { Timestamp = SiegeStart.AddMinutes(25) }, false));
            restarted.Observe(Owner, HandleHash, catchup, () => true);
            restarted.Observe(Owner, HandleHash, [SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())], () => true);
            var observed = Pending(store);
            Require(observed.CompleteRun && observed.Deaths == 2 && observed.ArrivedAt == (coverage == "missing" ? null : SiegeStart),
                "persisted and replayed deaths merge once, coverage " + coverage);
        }
        return Task.CompletedTask;
    }

    internal static Task OrisonReturn()
    {
        foreach (var live in new[] { true, false })
        {
            var left = SiegeRun(SiegeEvent(-1, SiegeAccept, live), SiegeMarker(live), SiegeEvent(5, SiegeEnd("Abandon"), live));
            Require(Read(left).Runs.Single() is { Outcome: null, Pending: null }, "voluntary leave is not terminal");
            new ContractRunTracker(left).Observe(Owner, HandleHash, [SiegeEvent(53, SiegeAccept),
                SiegeEvent(54, SiegeStartHud), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())], () => true);
            Require(Pending(left) is { CompleteRun: true, ArrivedAt: null }, "return cannot restore either award");
        }
        var samePeriod = Pending(SiegeRun(SiegeMarker(), SiegeEvent(3, SiegeEnd("Abandon")),
            SiegeEvent(51, SiegeAccept), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(samePeriod is { CompleteRun: true, ArrivedAt: null }, "same-session return keeps the abandon flag");
        var mid = Pending(SiegeRun(SiegeEvent(0, SiegeAccept), SiegeEvent(3, SiegeEnd("Abandon")),
            SiegeEvent(51, SiegeAccept), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(mid is { CompleteRun: true, ArrivedAt: null }, "late phase can identify an abandoned mid-join");
        var replayLeave = Pending(SiegeRun(SiegeMarker(false), SiegeEvent(3, SiegeEnd("Abandon"), false),
            SiegeEvent(51, SiegeAccept), SiegeEvent(84, SiegeObjective()), SiegeEvent(85, SiegeEnd())));
        Require(replayLeave is { CompleteRun: true, ArrivedAt: null }, "replay alone can disprove uninterrupted participation");
        var abandoned = Enumerable.Range(1, 70).SelectMany(i =>
        {
            var id = $"00000000-0000-4000-8000-{i:D12}";
            return new[] { SiegeEvent(i, SiegeStartHud.Replace(Mission, id)), SiegeEvent(i, SiegeEnd("Abandon").Replace(Mission, id)) };
        }).ToArray();
        Require(Read(SiegeRun(abandoned)).Runs.Length == 64, "bound abandoned sieges without a time-based expiry");
        return Task.CompletedTask;
    }

    internal static Task OrisonReconnect()
    {
        const string down = "<SHUDEvent_OnNotification> Added notification \"Please wait, local medical responders are on the way.: \" [6] to queue.";
        const string disconnect = "<Channel Disconnected> gamerules=\"SC_Default\" reason=\"Remote Disconnect\"";
        const string join = "<Join PU> connected to shard[pub_sc_alpha_apse1_123]";
        const string enter = "<Instance> Player[Pilot_A] entered instance StreamingSOC_siege_instance_main[123]";
        foreach (var (gap, downed, revived, entry, penalty) in new[] {
            (2, false, false, false, 0), (10, false, false, true, 0), (11, false, false, true, 1),
            (2, true, false, true, 1), (2, true, true, true, 0) })
        {
            using var h = new ReaderHarness();
            h.Select();
            h.Append(SiegeLines((-1, SiegeAccept), (0, SiegeStartHud)));
            if (downed) h.Append(SiegeLines((17, down)));
            if (revived) h.Append(SiegeLines(
                (18, "<UpdateNotificationItem> Notification \"Please wait, local medical responders are on the way.: \" [6], Action: Remove"),
                (19, "<AttachmentReceived> Player[Pilot_A] Attachment[tool_123, tool, 123] Status[persistent] Port[weapon_attach_hand_right]")));
            h.Append(SiegeLines((20, disconnect), (21, join), (21, enter.Replace("Pilot_A", "Pilot_B"))));
            if (entry) h.Append(SiegeLines((20 + gap, enter)));
            h.Append(SiegeLines((20 + gap + (entry ? 1 : 0), SiegeAccept), (40, SiegeAccept)) + SiegeFinish);
            var wire = Pending(h.Store);
            using var records = h.Records.Open(Owner);
            Require(wire.CompleteRun && wire.ArrivedAt == SiegeStart && wire.Deaths == penalty &&
                Read(h.Store).Runs.Single().Deaths == 0 && records.Read().Runs[Mission].Deaths == 0,
                $"reconnect gap={gap} downed={downed} revived={revived} uses only the first local return");
        }
        return Task.CompletedTask;
    }

    internal static Task OrisonRotation()
    {
        foreach (var transition in new[] { "exit", "replacement", "quit" })
        {
            using var h = new ReaderHarness();
            h.Select();
            h.Append(SiegeLines((-1, SiegeAccept), (0, SiegeStartHud), (20, "unrelated timestamped diagnostic")));
            var back = ReaderHarness.Header(SiegeStart.AddMinutes(21).ToString("O")) +
                SiegeLines((22, "[CSessionManager::OnClientSpawned] Spawned!"), (22, SiegeAccept));
            if (transition == "quit")
                h.Append(SiegeLines((20, "<SystemQuit> CSystem::Quit")) + back);
            else
            {
                if (transition == "exit") { h.ProcessState = "notRunning"; h.Game.Sample(); }
                File.Move(h.Log, h.Log + ".old");
                h.Session = "synthetic-new-game";
                h.StartedAt = SiegeStart.AddMinutes(21);
                h.ProcessState = "running";
                File.WriteAllText(h.Log, back);
                h.Game.Sample();
            }
            h.Append(SiegeFinish);
            Require(Pending(h.Store) is { CompleteRun: true, Deaths: 0 } observation && observation.ArrivedAt == SiegeStart,
                "measure from the last diagnostic, not the last objective: " + transition);
        }
        return Task.CompletedTask;
    }

    internal static Task OrisonEvidence()
    {
        var phase = SiegeEvent(84, SiegeObjective());
        var end = SiegeEvent(85, SiegeEnd());
        var push = SiegeEvent(84, $"<MissionEnded> mission_id {Mission} - mission_state MISSION_STATE_COMPLETED");
        foreach (var store in new[] {
            SiegeRun(phase), SiegeRun(end), SiegeRun(SiegeMarker(), end), SiegeRun(phase, push),
            SiegeRun(SiegeMarker(), SiegeEvent(84, SiegeObjective(mission: OtherSiege)), end),
            SiegeRun(SiegeMarker(), SiegeEvent(84, SiegeObjective("INPROGRESS")), end),
            SiegeRun(SiegeMarker(), SiegeEvent(84, SiegeHud("任务完成：抵达索兰奇平台", SiegePhase)), end),
            SiegeRun(SiegeEvent(0, SiegeHud("新的任务：其他平台", OtherSiege)), end),
            SiegeRun(SiegeMarker(), phase, SiegeEvent(85, SiegeEnd("Abandon")), end),
            SiegeRun(SiegeMarker(), phase, SiegeEvent(85, SiegeEnd("Deactivate")), end),
            SiegeRun(SiegeMarker(), phase, SiegeEvent(85, SiegeEnd("Fail")), end) })
            Require(Read(store).Runs.All(r => r.Pending is null), "both same-mission facts and a successful local end required");
        const string other = "Synthetic_Other";
        var template = SiegeEvent(2, $"<CLocalMissionPhaseMarker::CreateMarker> missionId [{Mission}], contract [{other}]");
        var acceptance = SiegeEvent(1, SiegeHud("Contract Accepted: Synthetic"));
        var ordinary = Pending(SiegeRun(SiegeMarker(), acceptance, template, end));
        Require(ordinary.Contract == other && ordinary.Owner && ordinary.AcceptedAt == SiegeStart.AddMinutes(1) &&
            ordinary.ArrivedAt is null, "ordinary acceptance keeps its own clock and ownership");
        var normal = Pending(SiegeRun(acceptance, template, SiegeEvent(3, SiegeStartHud),
            SiegeEvent(4, SiegeAccept), end));
        Require(normal.Contract == other && normal.Owner && normal.ArrivedAt is null &&
            normal.AcceptedAt == acceptance.Event.Timestamp, "defined contract remains ordinary");
        var historical = SiegeRun((acceptance.Event, false), acceptance, template, end);
        Require(Read(historical).Runs.Single() is { Historical: true, Pending: null, AcceptedAt: null },
            "replay does not admit an ordinary contract");
        foreach (var store in new[] { SiegeRun(SiegeMarker(), template, end),
            SiegeRun(SiegeMarker(), (acceptance.Event, false), template, end),
            SiegeRun(SiegeMarker(), (acceptance.Event, false), end) })
            Require(Read(store).Runs.All(r => r.Pending is null), "neither the marker nor replay admits an ordinary contract");
        Require(Pending(SiegeRun(phase, push, end)).CompletedAt == Ended, "generic push cannot consume the local end");
        return Task.CompletedTask;
    }

    internal static Task OrisonReader()
    {
        using var h = new ReaderHarness();
        h.Select();
        h.Append(SiegeLine(-1, "<SHUDEvent_OnNotification> Added notification \"已接受合约：从九尾手中夺回平台 <Synthetic>") + "\r\n");
        h.Append($"<{SiegeStart.AddSeconds(-59):O}> (Synthetic): \" [2] to queue. New queue size: 1, MissionId: [{Mission}], ObjectiveId: []\r\n");
        h.Append(SiegeLine(0, "<SHUDEvent_OnNotification> Added notification \"新的任务：") + "\r\n");
        h.Append($"<{SiegeStart.AddSeconds(1):O}> 抵达索兰奇平台\r\n");
        h.Append($"<{SiegeStart.AddSeconds(2):O}> (Synthetic Platform): \" [10] to queue. MissionId: [{Mission}], ObjectiveId: []\r\n");
        h.Append(SiegeLine(84, SiegeObjective()) + "\n" + SiegeLine(84, SiegeEnd(pilot: "Pilot_B")) + "\n");
        Require(h.Queued == 0, "another player cannot end the siege");
        h.Append(SiegeLine(85, SiegeEnd()) + "\n");
        var observation = Pending(h.Store);
        Require(h.Queued == 1 && observation.CompleteRun && observation.ArrivedAt == SiegeStart &&
            observation.AcceptedAt == SiegeStart.AddMinutes(-1), "multiline acceptance and start preserve separate first timestamps");
        return Task.CompletedTask;
    }

    internal static Task OrisonReceipts()
    {
        string[] ids = ["contract-first", "contract-orison-complete", "contract-orison-deathless",
            "contract-orison-swift", "contract-orison-veteran", "contract-total-10"];
        var receipt = new ContractAchievementReceipt(1, ids.ToDictionary(id => id, _ => Ended), ids,
            new() { ["hangar-home"] = 1, ["hangar-collection"] = 2, ["hangar-paths"] = 3, ["journey-stanton"] = 4 })
        {
            ContractProgress = new() { ["contract-tsg-veteran"] = 1, ["contract-hyperion-veteran"] = 2,
                ["contract-orison-veteran"] = 5 }
        };
        receipt.Validate();
        Require(receipt.Snapshot.Progress is { Count: 7 } counts && counts["contract-orison-veteran"] == 5,
            "all seven counters survive receipt validation");
        try
        {
            (receipt with { ContractProgress = new() { ["contract-orison-complete"] = 1 } }).Validate();
            throw new Exception("unexpected non-veteran progress");
        }
        catch (InvalidDataException) { }
        return Task.CompletedTask;
    }
}
