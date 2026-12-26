using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;

internal static partial class ContractAchievementTests
{
    // A Hyperion run as a bilingual localization writes it: the facility notice breaks after the
    // Chinese name, so both "new objective" and "objective complete" span three physical lines.
    // Line shapes follow a real game log; ids, names and the facility code are synthetic.
    // 0.7.4.2 joined only two lines, so each of these interrupted reading and voided the run.
    // The finale's first run and its repeat are separate contract codes under one family prefix;
    // both count. The repeat's title may come without the blueprint tag.
    internal static Task HyperionThreeLineArrival()
    {
        foreach (var (variant, tag) in new[] { ("_Intro_0", "<EM4>[蓝图]</EM4>"), ("_Intro_2", "<EM4>[蓝图]</EM4>"),
            ("_Repeat", ""), ("_Repeat_0", ""), ("_Repeat_2", "<EM4>[蓝图]</EM4>") })
            VerifyHyperionRun(variant, tag);
        return Task.CompletedTask;
    }

    private static void VerifyHyperionRun(string variant, string tag)
    {
        var contract = ContractAchievementPolicy.HyperionPrefix + variant;
        var lines = HyperionLines(contract, tag);
        var (events, gaps) = ReadTitle(lines);
        Require(gaps == 0, "a three-line facility notice is read without interrupting the run");

        var store = new ContractAchievementStore(Root());
        new ContractRunTracker(store).Observe(Owner, HandleHash, events.Select(e => (e, true)).ToArray(),
            () => true, ownershipCovered: true);
        var observation = Pending(store);
        Require(observation.Contract == contract && observation.CompleteRun && observation.Owner && observation.Deaths == 0,
            "the whole Hyperion run qualifies");
        Require(observation.ArrivedAt == LocalMissionRecordsTests.At.AddSeconds(690),
            "the swift clock starts when the exhaust diagnostic is done");
    }

    private static string[] HyperionLines(string contract, string tag)
    {
        const string travel = "a1000000-0000-4000-8000-000000000001";
        const string wing = "a1000000-0000-4000-8000-000000000002";
        const string exhaust = "a1000000-0000-4000-8000-000000000003";
        string Stamp(int seconds) => $"<{LocalMissionRecordsTests.At.AddSeconds(seconds):O}>";
        string Notice(int seconds, string title, string objective) =>
            $"{Stamp(seconds)} [Notice] <SHUDEvent_OnNotification> Added notification \"{title}: \" [1] to queue. " +
            $"New queue size: 1, MissionId: [{Mission}], ObjectiveId: [{objective}]";
        string[] Facility(int seconds, string kind) =>
        [
            $"{Stamp(seconds)} [Notice] <SHUDEvent_OnNotification> Added notification \"{kind}：前往 玛瑙设施 SxCy",
            $"{Stamp(seconds)} Onyx Facility SxCy",
            $"{Stamp(seconds)} : \" [2] to queue. New queue size: 1, MissionId: [{Mission}], ObjectiveId: [{travel}]",
        ];
        return
        [
            $"{Stamp(0)} [Notice] <CLocalMissionPhaseMarker::CreateMarker> Creating objective marker: missionId [{Mission}], " +
                $"generator name [HockrowAgency_FacilityDelve], contract [{contract}]",
            Notice(0, "已接受合约：约里特卷宗：海伯利安项目" + tag, ""),
            .. Facility(1, "新的任务"),
            .. Facility(400, "任务完成"),
            Notice(401, "新的任务：前往工程翼楼获取一种反应物代码", wing),
            Notice(560, "新的任务：获取热力排放口的诊断数据", exhaust),
            Notice(690, "任务完成：获取热力排放口的诊断数据", exhaust),
            $"{Stamp(2400)} [Notice] <MissionEnded> Received MissionEnded push message for: mission_id {Mission} - " +
                "mission_state MISSION_STATE_COMPLETED",
        ];
    }

    internal static Task HyperionPendingOwner()
    {
        VerifyPendingOwner(changeGeneration: false, changeProcess: false);
        VerifyPendingOwner(changeGeneration: true, changeProcess: false);
        VerifyPendingOwner(changeGeneration: false, changeProcess: true);
        return Task.CompletedTask;
    }

    private static void VerifyPendingOwner(bool changeGeneration, bool changeProcess)
    {
        var contract = ContractAchievementPolicy.HyperionPrefix + "_Repeat_0";
        var text = string.Join("\n", HyperionLines(contract, "")) + "\n";
        const string old = "bbbbbbbb-0000-4000-8000-000000000001";
        var ready = false;
        long generation = 1;
        using var host = new ReaderHarness(text.Replace(Mission, old),
            continuity: () => new(Owner, generation, ready, "not-observed"));
        using (var lease = new StarBridge.HostRuntime.Presence.GameLogSettingsStore(host.DirectoryRoot).Open(Owner))
        {
            var before = lease.Read();
            lease.Save(before, before with { Enabled = true, Selection = "manual", Path = host.Log, Channel = "LIVE" }, () => true);
        }
        host.Current = (null, generation);
        host.Game.Sample();
        host.Append(text);
        Require(Read(host.Store).Runs.Length == 0 && host.Queued == 0, "no owner writes while pending");
        if (changeGeneration) generation++;
        if (changeProcess) host.Session = "synthetic-game-2";
        host.Current = (Owner, generation);
        ready = true;
        host.Game.Sample();
        host.Game.Sample();
        var runs = Read(host.Store).Runs;
        Require(runs.Any(r => r.MissionId == old && r.Historical && r.AcceptedAt is null && r.Pending is null),
            "pre-attach acceptance stays historical");
        var run = runs.Single(r => r.MissionId == Mission);
        if (changeGeneration || changeProcess)
        {
            Require(run.Historical && run.AcceptedAt is null && run.Pending is null && host.Queued == 0,
                "a new generation or process cannot inherit the pending append boundary");
            return;
        }
        Require(!run.Historical && run.Contract == contract && run.Owner && !run.Shared &&
            run.AcceptedAt == LocalMissionRecordsTests.At && run.Objectives?.Length == 3 &&
            run.Outcome == "COMPLETED" && run.Pending is { CompleteRun: true, Owner: true } &&
            run.Pending.ArrivedAt == LocalMissionRecordsTests.At.AddSeconds(690) && host.Queued == 1,
            "owner recovery must retain the appended Hyperion definition, acceptance, objectives and completion exactly once");
    }
}
