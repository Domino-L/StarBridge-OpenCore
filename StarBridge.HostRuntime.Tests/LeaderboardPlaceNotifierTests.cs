using StarBridge.Core.Achievements;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;
using System.Text.Json;

internal static class LeaderboardPlaceNotifierTests
{
    private static readonly BridgeAccountContext Owner = new("test", "test", "synthetic");
    private static readonly DateTimeOffset At = new(2026, 1, 2, 1, 0, 0, TimeSpan.FromHours(3));
    private const long Ms = 600000;

    private sealed class Clock : TimeProvider
    {
        public DateTimeOffset Now = At.ToUniversalTime().AddHours(1);
        public override DateTimeOffset GetUtcNow() => Now;
        public readonly List<double> Slots = [];
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            // The request timeouts of the sync (8 and 32 seconds) use this clock too.
            if (dueTime.TotalSeconds is 5 or 30 or 120 or 600) Slots.Add(dueTime.TotalSeconds);
            return new Timer(callback, state, Timeout.Infinite, Timeout.Infinite);
        }
    }

    private static async Task Upload(string root)
    {
        var contracts = new ContractAchievementStore(root);
        var cloud = new ContractAchievementTests.Cloud { Offline = true };
        var clock = new Clock();
        var end = At.ToUniversalTime();
        var observation = new ContractObservation(1, ContractAchievementTests.HandleHash, Guid.NewGuid().ToString(),
            ContractAchievementPolicy.Tsg, null, "completed", true, true, 0,
            end.AddHours(-1), end.AddMilliseconds(-Ms), end);
        void Queue(ContractObservation item)
        {
            using var lease = contracts.Open(Owner);
            lease.Save(new(lease.Read().Runs.Append(new(item.MissionId, item.HandleHash, Guid.NewGuid(),
                AcceptedAt: item.AcceptedAt, Pending: item)).ToArray()), () => true);
        }
        using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 7), () => null, _ => { },
            time: clock, startTimer: false, contractStore: contracts, leaderboardRoot: root, leaderboardPlace: (_, _) => { });
        Queue(observation);
        await runtime.TickAsync(true);
        Check(cloud.Reports == 1 && clock.Slots.Count == 0);
        cloud.Offline = false;
        clock.Now = clock.Now.AddMinutes(10);
        await runtime.TickAsync(true);
        Check(cloud.Reports == 2 && clock.Slots.SequenceEqual([5d, 30, 120, 600]));
        Queue(observation with { MissionId = Guid.NewGuid().ToString(), CompleteRun = false });
        Queue(observation with { MissionId = Guid.NewGuid().ToString(), ArrivedAt = null });
        Queue(observation with { MissionId = Guid.NewGuid().ToString(), ArrivedAt = end.AddSeconds(-299) });
        Queue(observation with { MissionId = Guid.NewGuid().ToString(), Contract = "unlisted" });
        await runtime.TickAsync(true);
        Check(cloud.Reports == 6 && clock.Slots.Count == 4);
        // The other two timed families reach their boards the same way, on complete runs only.
        foreach (var contract in new[] { ContractAchievementPolicy.HyperionPrefix + "_Repeat_0", ContractAchievementPolicy.Orison })
            Queue(observation with { MissionId = Guid.NewGuid().ToString(), Contract = contract });
        Queue(observation with { MissionId = Guid.NewGuid().ToString(), Contract = ContractAchievementPolicy.Orison, CompleteRun = false });
        await runtime.TickAsync(true);
        Check(cloud.Reports == 9 && clock.Slots.Count == 12);
    }
    private static void Check(bool ok) { if (!ok) throw new InvalidOperationException("Leaderboard notice mismatch"); }

    private sealed class Fixture(string root)
    {
        public readonly List<LeaderboardPlaceNotice> Notices = [];
        public readonly List<int> Reads = [];
        public readonly List<SwiftTrack> Tracks = [];
        public bool Current = true;
        public Func<int, LeaderboardMe> Reply = _ => new(37, Ms, true);
        private readonly List<(int Seconds, Func<Task> Tick)> scheduled = [];
        private int now;

        public LeaderboardPlaceNotifier Create() => new(root,
            (owner, generation) => Current && owner == Owner && generation == 7,
            (_, _, track, _) => {
                Reads.Add(now);
                Tracks.Add(track);
                return Task.FromResult(new TsgSwiftLeaderboard(1, At.ToUniversalTime(), [], Reply(Reads.Count)));
            },
            (generation, notice) => { Check(generation == 7); Notices.Add(notice); },
            (delay, tick) => scheduled.Add(((int)delay.TotalSeconds, tick)));

        public async Task Run()
        {
            foreach (var item in scheduled.OrderBy(x => x.Seconds).ToArray())
            {
                now = item.Seconds;
                await item.Tick();
            }
            scheduled.Clear();
        }
    }

    internal static async Task Run()
    {
        var root = Directory.CreateTempSubdirectory("sb-place-");
        try
        {
            var f = new Fixture(root.FullName);
            f.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            Check(f.Reads.Count == 0);
            await f.Run();
            Check(f.Reads.SequenceEqual([5]) && f.Notices.Single().Place == 37);
            Console.WriteLine("PASS first read and stop");

            Check(f.Notices.Single().AchievedOn == new DateOnly(2026, 1, 1));
            string Fresh() => Path.Combine(root.FullName, Guid.NewGuid().ToString("N"));
            async Task Retry(string name, Func<int, LeaderboardMe> reply, bool expected, bool early = false)
            {
                var test = new Fixture(Fresh()) { Reply = reply };
                test.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
                await test.Run();
                Check(test.Reads.SequenceEqual(early ? new[] { 5 } : [5, 30, 120, 600]));
                Check(test.Notices.Count == (expected ? 1 : 0));
                Console.WriteLine("PASS " + name);
            }
            await Retry("fourth read", n => new(37, n == 4 ? Ms : Ms - 1, true), true);
            await Retry("no rank", _ => new(null, null, true), false);
            await Retry("outside top 100", _ => new(101, Ms, true), false);
            await Retry("opted out", _ => new(37, Ms, false), false);
            await Retry("older faster", _ => new(37, Ms - 1, true), false);
            await Retry("999", _ => new(1, Ms + 999, true), true, true);
            await Retry("1000", _ => new(100, Ms + 1000, true), true, true);
            await Retry("1001", _ => new(37, Ms + 1001, true), false);
            await Retry("transport recovery", n => n switch {
                1 => throw new HttpRequestException(null, null, System.Net.HttpStatusCode.NotFound),
                2 => throw new HttpRequestException(null, null, System.Net.HttpStatusCode.TooManyRequests),
                3 => throw new TaskCanceledException(),
                _ => new(37, Ms, true)
            }, true);

            var dir = Fresh();
            var d = new Fixture(dir);
            var notifier = d.Create();
            notifier.Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            notifier.Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            await d.Run();
            d.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At.ToUniversalTime());
            await d.Run();
            Check(d.Notices.Count == 1);
            d.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At.AddDays(1));
            await d.Run();
            d.Reply = _ => new(37, Ms + 1, true);
            d.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms + 1, At);
            await d.Run();
            Check(d.Notices.Count == 3);
            Console.WriteLine("PASS duplicate, restart and key boundaries");

            var file = Directory.GetFiles(dir, "*.json", SearchOption.AllDirectories).Single();
            File.WriteAllBytes(file, [255, 254, 0]);
            d.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            await d.Run();
            Check(d.Notices.Count == 4 && JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(file))!
                .Single() == "tsg-swift|600000|2026-01-01");
            Console.WriteLine("PASS corrupt file");
            File.WriteAllBytes(file, JsonSerializer.SerializeToUtf8Bytes(Enumerable.Range(0, 200)
                .Select(i => $"tsg-swift|{Ms + i}|2026-01-01")));
            d.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At.AddDays(1));
            await d.Run();
            var keys = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(file))!;
            Check(keys.Length == 200 && keys.First().Contains("|600001|") && keys.Last().EndsWith("2026-01-02"));
            Console.WriteLine("PASS latest 200");

            var switched = Fresh();
            var stale = new Fixture(switched);
            stale.Reply = _ => { stale.Current = false; return new(37, Ms, true); };
            stale.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            await stale.Run();
            Check(stale.Reads.Count == 1 && stale.Notices.Count == 0 &&
                (!Directory.Exists(switched) || !Directory.EnumerateFiles(switched, "*.json", SearchOption.AllDirectories).Any()));
            Console.WriteLine("PASS account switch");

            foreach (var (track, board, achievement) in new[] {
                (SwiftTrack.Tsg, "tsg-swift", "contract-tsg-swift"),
                (SwiftTrack.Hyperion, "hyperion-swift", "contract-hyperion-swift"),
                (SwiftTrack.Orison, "orison-swift", "contract-orison-swift") })
            {
                var one = new Fixture(Fresh());
                one.Create().Observe(Owner, 7, track, Ms, At);
                await one.Run();
                Check(one.Tracks.SequenceEqual([track]) && one.Notices.Single() is { Place: 37, BestMs: Ms } notice &&
                    notice.Track == track && notice.BoardId == board && notice.AchievementId == achievement);
                Console.WriteLine("PASS track " + board);
            }
            // The same time on the same day counts once per board, not once for all three.
            var shared = new Fixture(Fresh());
            foreach (var track in new[] { SwiftTrack.Tsg, SwiftTrack.Hyperion, SwiftTrack.Orison, SwiftTrack.Hyperion })
            {
                shared.Create().Observe(Owner, 7, track, Ms, At);
                await shared.Run();
            }
            Check(shared.Notices.Select(n => n.Track).SequenceEqual([SwiftTrack.Tsg, SwiftTrack.Hyperion, SwiftTrack.Orison]));
            Console.WriteLine("PASS tracks do not claim each other's score");

            // Each board has its own range: this is a Hyperion time, but too short for TSG.
            var ranges = new Fixture(Fresh()) { Reply = _ => new(5, 200000, true) };
            ranges.Create().Observe(Owner, 7, SwiftTrack.Tsg, 200000, At);
            await ranges.Run();
            Check(ranges.Reads.Count == 0);
            ranges.Create().Observe(Owner, 7, SwiftTrack.Hyperion, 200000, At);
            ranges.Create().Observe(Owner, 7, SwiftTrack.Hyperion, 1800001, At);
            await ranges.Run();
            Check(ranges.Notices.Single() is { Track: SwiftTrack.Hyperion, BestMs: 200000 });
            Console.WriteLine("PASS per-track range");

            // A file from when TSG was the only track: its score stays claimed, the other tracks are free.
            var oldRoot = Fresh();
            var old = new Fixture(oldRoot);
            old.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            await old.Run();
            File.WriteAllText(Directory.GetFiles(oldRoot, "*.json", SearchOption.AllDirectories).Single(),
                "[\"tsg-swift|600000|2026-01-01\"]");
            old.Notices.Clear();
            old.Create().Observe(Owner, 7, SwiftTrack.Tsg, Ms, At);
            await old.Run();
            Check(old.Notices.Count == 0);
            old.Create().Observe(Owner, 7, SwiftTrack.Orison, Ms, At);
            await old.Run();
            Check(old.Notices.Single().Track == SwiftTrack.Orison);
            Console.WriteLine("PASS file from before the other tracks");

            await Upload(Fresh());
            Console.WriteLine("PASS upload acknowledgement and retry");
        }
        finally { root.Delete(true); }
    }
}
