using System.Net;
using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class ContractAchievementTests
{
    private static readonly string FirstLine = $"<{LocalMissionRecordsTests.At:O}> [Notice] <SHUDEvent_OnNotification> Added notification \"已接受合约：";
    private static readonly string MiddleLine = $"<{LocalMissionRecordsTests.At.AddSeconds(1):O}> 竞速训练";
    private static readonly string LastLine = $"<{LocalMissionRecordsTests.At.AddSeconds(2):O}> 第三关: \" [10] to queue. New queue size: 1, MissionId: [{Mission}], ObjectiveId: []";

    private static (List<FleetEvent> Events, int Gaps) ReadTitle(params string[] lines)
    {
        using var h = new ReaderHarness();
        var session = new GameLogSessionTracker();
        var reader = new GameLogIdentityReader(session);
        var events = new List<FleetEvent>();
        var gaps = 0;
        session.ContractEvidence += (e, live) => { if (live) events.Add(e); };
        reader.ContractReadInterrupted += () => gaps++;
        var process = new GameProcessSession("running", h.Log, h.StartedAt, h.Session);
        reader.ReadCurrent(h.Log, process, Ended);
        foreach (var line in lines)
        {
            File.AppendAllText(h.Log, line + "\r\n");
            reader.ReadCurrent(h.Log, process, Ended);
        }
        reader.Reset();
        return (events, gaps);
    }

    internal static Task ThreeLineTitle()
    {
        foreach (var lines in new[] { new[] { FirstLine, MiddleLine, LastLine }, new[] { FirstLine, LastLine } })
        {
            var (events, gaps) = ReadTitle(lines);
            Require(gaps == 0 && events is [{ Type: FleetEventType.ContractAccepted, Contract.MissionId: Mission }] &&
                events[0].Timestamp == LocalMissionRecordsTests.At, "live title preserves first timestamp across reads");
            using var h = new ReaderHarness();
            var backups = Directory.CreateDirectory(Path.Combine(h.DirectoryRoot, "LIVE", "logbackups"));
            File.WriteAllLines(Path.Combine(backups.FullName, "title.log"),
                [ReaderHarness.Header("2026-10-18T03:00:01Z"), .. lines, LocalMissionRecordsTests.Ended(Mission)]);
            var row = GameplayHistoryScanner.ScanMissions(h.Log, "Pilot_A").Records.Single();
            Require(row.AcceptedAt == LocalMissionRecordsTests.At, "archive joins the same title within one file");
        }
        return Task.CompletedTask;
    }

    internal static Task InterruptedTitle()
    {
        foreach (var invalid in new[] { "no timestamp", "<2026-10-18T03:30:01Z>   ", MiddleLine + "\"",
            MiddleLine.Replace("竞速训练", "[Notice] text"), MiddleLine.Replace("竞速训练", "<Marker> text") })
        {
            var (events, gaps) = ReadTitle(FirstLine, invalid, LastLine);
            Require(gaps == 1 && events.Count == 0, "only timestamped plain text can extend an open title");
        }
        var repeated = ReadTitle(FirstLine, MiddleLine, MiddleLine, LastLine);
        Require(repeated.Gaps == 1 && repeated.Events.Count == 0, "a second middle line interrupts");
        var next = ReadTitle(FirstLine, MiddleLine, LocalMissionRecordsTests.Accepted(Mission), LastLine);
        Require(next.Gaps == 1 && next.Events is [{ Type: FleetEventType.ContractAccepted }],
            "unrelated record parsed normally after interruption");
        var oversized = ReadTitle(FirstLine, MiddleLine + new string('a', 65400), LastLine);
        Require(oversized.Gaps == 1 && oversized.Events.Count == 0, "combined title length remains bounded");
        return Task.CompletedTask;
    }

    private static ContractObservation Stage(int stage, int seconds = 0) =>
        new(1, HandleHash, Guid.NewGuid().ToString(), stage == 0 ? "unknown" : ContractAchievementPolicy.GauntletPrefix + stage,
            null, "completed", false, false, 0, Ended.AddHours(-1), null, Ended.AddSeconds(seconds));

    private static void Enqueue(ContractAchievementStore store, params ContractObservation[] observations)
    {
        using var lease = store.Open(Owner);
        var runs = observations.Select(o => new ContractAchievementStore.Run(o.MissionId, HandleHash, Guid.NewGuid(), Pending: o));
        lease.Save(new([.. lease.Read().Runs, .. runs]), () => true);
    }

    internal static async Task RecentRejection()
    {
        var root = Root();
        var store = new ContractAchievementStore(root);
        var clock = new Clock();
        var cloud = new Cloud();
        var journal = new List<string>();
        using var capture = IdentityGateJournal.Capture((stage, value) => { if (stage == "contract-upload") journal.Add(value); });
        using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 1), () => null, _ => { },
            time: clock, startTimer: false, contractStore: store);
        var observation = Stage(0);
        Enqueue(store, observation);
        var rejection = new HttpRequestException(observation.MissionId, null, HttpStatusCode.BadRequest);
        cloud.ContractGrants = _ => throw rejection;
        var attempts = 0;
        foreach (var delay in new[] { 15, 30, 60, 120, 300 })
        {
            await runtime.TickAsync();
            attempts++;
            Require(cloud.Reports == attempts && journal.LastOrDefault() == $"code=400 attempt={attempts}",
                "recent rejection records only status and attempt");
            clock.Now = clock.Now.AddSeconds(delay - 1);
            await runtime.TickAsync(true);
            Require(cloud.Reports == attempts, "forced reads honor the contract deadline");
            clock.Now = clock.Now.AddSeconds(1);
        }
        cloud.ContractGrants = null;
        await runtime.TickAsync();
        Require(journal.Count == 6 && journal.Last() == "code=ok" && Read(store).Runs.Single().Confirmed,
            "upload recovers after capped retries");
        Require(AchievementObservationRetry.DelaySeconds(rejection, 1) == 300, "city rejection policy stays unchanged");
        Require(AchievementObservationRetry.ContractDelaySeconds(rejection, 1, clock.Now.AddSeconds(30), clock.Now) == 15 &&
            AchievementObservationRetry.ContractDelaySeconds(rejection, 1, clock.Now.AddMinutes(10), clock.Now) == 300,
            "small forward clock skew uses the same strict ten-minute boundary");
        foreach (var error in new Exception[] { rejection, new HttpRequestException(null, null, HttpStatusCode.Forbidden),
            new HttpRequestException(null, null, HttpStatusCode.TooManyRequests), new InvalidDataException(observation.MissionId) })
        {
            Enqueue(store, Stage(0, (int)(clock.Now - Ended).TotalSeconds - (error == rejection ? 600 : 1)));
            cloud.ContractGrants = _ => throw error;
            var before = cloud.Reports;
            await runtime.TickAsync(true);
            if (error is InvalidDataException)
                Require(journal.Last() == "code=InvalidDataException attempt=1", "never log exception messages");
            clock.Now = clock.Now.AddSeconds(299);
            await runtime.TickAsync(true);
            Require(cloud.Reports == before + 1, "lasting rejections retain 300 seconds");
            clock.Now = clock.Now.AddSeconds(1);
            cloud.ContractGrants = null;
            await runtime.TickAsync();
            Require(cloud.Reports == before + 2 && Read(store).Runs.All(r => r.Confirmed), "retry lasting rejection");
        }
    }

    internal static async Task GauntletQueue()
    {
        foreach (var failUntil in new[] { 1, 6 })
        {
            var root = Root();
            var store = new ContractAchievementStore(root);
            var clock = new Clock();
            var first = Stage(1);
            var second = Stage(2, 1);
            var unrelated = Stage(0, 2);
            Enqueue(store, unrelated, second, first);
            var calls = new List<ContractObservation>();
            var reads = 0;
            var cloud = new Cloud { ContractGrants = o =>
            {
                calls.Add(o);
                if (o == first && calls.Count(p => p == first) <= failUntil) throw new IOException();
                return ["contract-first"];
            }};
            using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 1), () => null, _ => { },
                time: clock, startTimer: false, contractStore: store, confirmed: (_, _, _) => reads++);
            await runtime.TickAsync();
            Require(calls.SequenceEqual([first, unrelated]), "completion order and independent contracts");
            foreach (var delay in new[] { 4, 8, 16, 30, 30 })
            {
                var before = reads;
                clock.Now = clock.Now.AddSeconds(delay - 1);
                await runtime.TickAsync();
                Require(reads == before, "blocked stage must not wake collection reads");
                clock.Now = clock.Now.AddSeconds(1);
                await runtime.TickAsync();
                if (calls.Contains(second)) break;
            }
            Require(calls.Last() == second && calls.Count(o => o == first) == (failUntil == 1 ? 2 : 6) &&
                Read(store).Runs.Single(r => r.MissionId == first.MissionId).Confirmed == (failUntil == 1),
                "release after acknowledgement or six failures");
        }
    }
}
