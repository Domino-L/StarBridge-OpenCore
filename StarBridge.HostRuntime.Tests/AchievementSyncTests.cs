using System.Net;
using System.Text.Json;
using StarBridge.Core.Achievements;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;
using static ContractAchievementTests;

internal static class AchievementSyncTests
{
    private sealed class ManualClock : TimeProvider
    {
        private DateTimeOffset _now = DateTimeOffset.Parse("2026-10-18T15:59:58Z");
        private readonly List<Alarm> _alarms = [];
        public override DateTimeOffset GetUtcNow() => _now;
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            var alarm = new Alarm(this, callback, state);
            alarm.Change(dueTime, period);
            return alarm;
        }
        internal void Advance(int seconds)
        {
            _now = _now.AddSeconds(seconds);
            foreach (var alarm in _alarms.ToArray()) alarm.Fire();
        }
        private sealed class Alarm(ManualClock clock, TimerCallback callback, object? state) : ITimer
        {
            private DateTimeOffset _at;
            public bool Change(TimeSpan dueTime, TimeSpan period)
            {
                Dispose();
                if (dueTime != Timeout.InfiniteTimeSpan)
                {
                    _at = clock._now + dueTime;
                    clock._alarms.Add(this);
                }
                return true;
            }
            internal void Fire()
            {
                if (clock._now < _at) return;
                Dispose();
                callback(state);
            }
            public void Dispose() => clock._alarms.Remove(this);
            public ValueTask DisposeAsync() { Dispose(); return default; }
        }
    }

    private sealed class Fixture : IAchievementRemote, IDisposable
    {
        internal readonly ManualClock Time = new();
        private readonly string _root = Root();
        internal (BridgeAccountContext? Context, long Generation) Current = (Owner, 1);
        internal readonly List<(string Kind, string Payload, BridgeAccountContext Account)> Posts = [];
        internal readonly List<AchievementSnapshot> Published = [];
        internal readonly HashSet<string> Accepted = [];
        internal readonly List<string> Celebrated = [];
        internal Action<string, CancellationToken>? Before;
        internal TaskCompletionSource<AchievementReceipt>? Stuck;
        internal TaskCompletionSource<AchievementSnapshot>? StuckRead;
        internal bool Lose;
        internal int Gets, Changes;
        internal AchievementRuntime Runtime;
        private HangarAchievementEvidence? _hangar;
        internal Fixture() => Runtime = Create();
        private AchievementRuntime Create() => new(new(_root), this, () => Current, () => null, _ => Changes++, Time, false,
            earned: (_, _) => Celebrated.Add("first-entry"), hangarStore: new(_root), hangarEvidence: () => _hangar,
            seriesEarned: (_, id, _, _) => Celebrated.Add(id), confirmed: (_, snapshot, _) => Published.Add(snapshot),
            cityStore: new(_root), contractStore: new(_root), crashStore: new(_root), escapeStore: new(_root),
            collectionStore: new(_root), firstDeathStore: new(_root));
        internal void Restart()
        {
            Runtime.Dispose();
            _hangar = null;
            Runtime = Create();
        }
        internal void Queue()
        {
            Runtime.Observe(new(Owner, 1, new(1, HandleHash, "LIVE")));
            Runtime.ObserveCity(new(Owner, 1, new(1, HandleHash, "orison", "PLAYER_LOCATION")));
            _hangar = new(Owner, 1, new(1, 1, 1, 1, 1));
            Runtime.ObserveCrash(new(Owner, 1, new(1, HandleHash, "player-pilot")));
            Runtime.ObserveFirstDeath(new(Owner, 1, new(1, HandleHash, "player-died")));
            Runtime.ObserveEscape(new(Owner, 1, new(1, HandleHash, "medbed-t1x3")));
            Runtime.ObserveCollection(new(Owner, 1, HandleHash, null));
            Runtime.ObserveCollection(new(Owner, 1, HandleHash, CollectionAchievementPolicy.Guns.First()));
            using var lease = new ContractAchievementStore(_root).Open(Owner);
            var observation = new ContractObservation(1, HandleHash, Mission, "unknown", null, "completed",
                false, false, 0, Ended.AddMinutes(-5), null, Ended);
            lease.Save(new([new(Mission, HandleHash, Guid.NewGuid(), Pending: observation)]), () => true);
        }
        internal void Grow()
        {
            _hangar = new(Owner, 1, new(1, 1, 2, 2, 2));
            Runtime.ObserveCollection(new(Owner, 1, FirstEntryObservation.HashHandle("Pilot_B"),
                CollectionAchievementPolicy.Guns.Skip(1).First()));
        }
        internal void CheckDisk(bool pending)
        {
            Runtime.Dispose();
            using var entry = new AchievementOutbox(_root).Open(Owner);
            using var city = new CityAchievementOutbox(_root).Open(Owner);
            using var hangar = new HangarAchievementOutbox(_root).Open(Owner);
            using var contract = new ContractAchievementStore(_root).Open(Owner);
            using var crash = new CrashAchievementOutbox(_root).Open(Owner);
            using var death = new FirstDeathAchievementOutbox(_root).Open(Owner);
            using var escape = new EscapeAchievementOutbox(_root).Open(Owner);
            var collection = new CollectionAchievementOutbox(_root);
            using var pearl = collection.Open(Owner, CollectionObservation.Pearl);
            using var guns = collection.Open(Owner, CollectionObservation.Guns);
            Require((entry.Read() is not null) == pending && (hangar.Read() is not null) == pending &&
                city.Read().Pending.Length == (pending ? 1 : 0) && city.Read().Confirmed.Length == (pending ? 0 : 1) &&
                contract.Read().Runs.Single().Confirmed != pending && (contract.Read().Runs.Single().Pending is not null) == pending &&
                crash.Read().Confirmed != pending && (crash.Read().Pending is not null) == pending &&
                death.Read().Confirmed != pending && (death.Read().Pending is not null) == pending &&
                escape.Read().Confirmed != pending && (escape.Read().Pending is not null) == pending &&
                pearl.Read().Pending == pending && guns.Read().Pending == pending, "durable state for all nine uploads");
        }
        public void Dispose()
        {
            Runtime.Dispose();
            Directory.Delete(_root, true);
        }
        public Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation,
            CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
        public Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        {
            Gets++;
            Before?.Invoke("get", token);
            return StuckRead?.Task ?? Task.FromResult(new AchievementSnapshot(1, []));
        }
        private bool Send(string kind, object observation, BridgeAccountContext owner, CancellationToken token)
        {
            Posts.Add((kind, JsonSerializer.Serialize(observation), owner));
            Before?.Invoke(kind, token);
            token.ThrowIfCancellationRequested();
            var first = Accepted.Add(kind);
            if (Lose) throw new EndOfStreamException();
            return first;
        }
        private Task<AchievementReceipt> Single(string id, object observation, BridgeAccountContext owner, CancellationToken token) =>
            Task.FromResult(new AchievementReceipt(1, new() { [id] = Ended }, Send(id, observation, owner, token)));
        public Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation,
            FirstEntryObservation observation, CancellationToken token) => Stuck?.Task ?? Single("first-entry", observation, owner, token);
        public Task<AchievementReceipt> ObserveCrashAsync(BridgeAccountContext owner, long generation,
            CrashObservation observation, CancellationToken token) => Single(JourneyAchievementPolicy.FatalCollisionId, observation, owner, token);
        public Task<AchievementReceipt> ObserveFirstDeathAsync(BridgeAccountContext owner, long generation,
            FirstDeathObservation observation, CancellationToken token) => Single(JourneyAchievementPolicy.FirstDeathId, observation, owner, token);
        public Task<AchievementReceipt> ObserveEscapeAsync(BridgeAccountContext owner, long generation,
            EscapeObservation observation, CancellationToken token) => Single(JourneyAchievementPolicy.NarrowEscapeId, observation, owner, token);
        public Task<AchievementReceipt> ObserveCollectionAsync(BridgeAccountContext owner, long generation,
            CollectionObservation observation, CancellationToken token) => Single(observation.Id, observation, owner, token);
        public Task<CityAchievementReceipt> ObserveCityAsync(BridgeAccountContext owner, long generation,
            CityObservation observation, CancellationToken token)
        {
            const string id = "journey-orison";
            var first = Send(id, observation, owner, token);
            return Task.FromResult(new CityAchievementReceipt(1, new() { [id] = Ended }, first ? [id] : []));
        }
        public Task<ContractAchievementReceipt> ObserveContractAsync(BridgeAccountContext owner, long generation,
            ContractObservation observation, CancellationToken token)
        {
            const string id = "contract-first";
            var first = Send(id, observation, owner, token);
            return Task.FromResult(new ContractAchievementReceipt(1, new() { [id] = Ended }, first ? [id] : [])
                { CompletedContracts = 1 });
        }
        public Task<HangarAchievementReceipt> ObserveHangarAsync(BridgeAccountContext owner, long generation,
            HangarAchievementObservation observation, CancellationToken token)
        {
            Send("hangar", observation, owner, token);
            return Task.FromResult(new HangarAchievementReceipt(1, [],
                HangarAchievementPolicy.Ids.ToDictionary(id => id, id => HangarAchievementPolicy.Progress(id, observation.Counts)), []));
        }
    }

    private static async Task<BridgeEnvelope> Local(Fixture f, long localRevision = 0) =>
        (await f.Runtime.DispatchAsync(BridgeEnvelope.Request("achievements.read", Guid.NewGuid().ToString("N"),
            1, new { schemaVersion = 1, localRevision }, Owner), default)).Response;

    private static async Task EmptyTimeout()
    {
        using var f = new Fixture();
        f.Before = (_, token) => { f.Time.Advance(8); token.ThrowIfCancellationRequested(); };
        await f.Runtime.TickAsync();
        Require(f.Changes == 0 && f.Published.Count == 0 &&
            (await Local(f)).Status != BridgeResponseStatuses.Ok && f.Gets == 1, "no empty success after timeout");
    }

    private static async Task Edge()
    {
        using var f = new Fixture();
        await f.Runtime.TickAsync();
        f.Time.Advance(1);
        f.Runtime.Recovered(Owner, 2);
        f.Runtime.Recovered(Owner with { Subject = "other" }, 1);
        await f.Runtime.TickAsync();
        Require(f.Gets == 1, "299 seconds left, stale edges ignored");
        f.Runtime.Recovered(Owner, 1);
        await f.Runtime.TickAsync();
        Require(f.Gets == 2, "force once before deadline");
        f.Queue();
        f.Before = (_, _) => throw new HttpRequestException();
        await f.Runtime.TickAsync(true);
        Require(f.Posts.Count == 9 && f.Accepted.Count == 0, "offline");
        var failed = (await Local(f)).Payload;
        Require(failed.GetProperty("refreshFailed").GetBoolean(), "offline flag");
        f.Before = (kind, _) => { if (kind == "get") throw new HttpRequestException(); };
        var start = f.Time.GetUtcNow();
        f.Runtime.Recovered(Owner, 1);
        var receipt = (await Local(f, failed.GetProperty("revision").GetInt64())).Payload;
        Require(f.Gets == 4 && f.Accepted.Count == 9 && f.Time.GetUtcNow() - start < TimeSpan.FromSeconds(5) &&
            receipt.GetProperty("refreshFailed").GetBoolean() &&
            receipt.GetProperty("earnedAt").TryGetProperty("contract-first", out _) &&
            receipt.GetProperty("earnedAt").TryGetProperty("first-entry", out _) &&
            receipt.GetProperty("progress").TryGetProperty("hangar-home", out _), "receipts despite GET failure");
        var rev = receipt.GetProperty("revision").GetInt64();
        Require((await Local(f, rev)).Payload.GetProperty("unchanged").GetBoolean() && f.Gets == 4,
            "version check never forces GET");
        var changes = f.Changes;
        f.Before = null;
        await f.Runtime.TickAsync(true);
        Require(!(await Local(f, rev)).Payload.GetProperty("refreshFailed").GetBoolean() &&
            f.Changes == changes + 1, "same awards, failure cleared");
        f.CheckDisk(false);
    }

    private static async Task Busy(int seconds)
    {
        using var f = new Fixture();
        f.Before = (_, token) =>
        {
            f.Before = null;
            f.Runtime.Recovered(Owner, 1);
            f.Runtime.Recovered(Owner, 1);
            f.Time.Advance(seconds);
            token.ThrowIfCancellationRequested();
        };
        await f.Runtime.TickAsync();
        await f.Runtime.TickAsync();
        Require(f.Gets == 2 && f.Published.Count == (seconds == 0 ? 2 : 1), "one followup after gate release");
    }

    private static async Task Refused(HttpStatusCode status)
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (_, _) => throw new HttpRequestException(null, null, status);
        await f.Runtime.TickAsync();
        f.Before = null;
        f.Runtime.Recovered(Owner, 1);
        Require(f.Gets == 2 && f.Posts.Count == 9 && f.Accepted.Count == 0, "respect HTTP backoff");
        f.CheckDisk(true);
    }

    private static async Task Recovery(Exception failure, bool restart = false, int wait = 4)
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (_, _) => throw failure;
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 9 && f.Accepted.Count == 0 && f.Published.Count == 0, "offline queue");
        if (restart) { f.CheckDisk(true); f.Restart(); }
        f.Before = null;
        f.Time.Advance(wait);
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 18 && f.Accepted.Count == 9 && f.Published.Last().EarnedAt.Count == 8,
            "all families recover without another event");
        f.CheckDisk(false);
    }

    private static async Task Lost()
    {
        using var f = new Fixture();
        f.Queue();
        f.Lose = true;
        await f.Runtime.TickAsync();
        Require(f.Accepted.Count == 9 && f.Celebrated.Count == 0, "lost after commit");
        f.CheckDisk(true);
        f.Restart();
        f.Lose = false;
        f.Time.Advance(4);
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 18 && f.Posts.GroupBy(x => x.Kind).All(g => g.Count() == 2 && g.Distinct().Count() == 1)
            && f.Celebrated.Count == 0 && f.Published.Last().CompletedContracts == 1, "same payload, no duplicate grant");
        f.CheckDisk(false);
        f.Restart();
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 18, "confirmed cleanup survives restart");
    }

    private static async Task Growth()
    {
        using var f = new Fixture();
        f.Queue();
        f.Lose = true;
        await f.Runtime.TickAsync();
        f.Restart();
        f.Grow();
        f.Lose = false;
        f.Time.Advance(4);
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 18 && f.Posts.GroupBy(p => p.Kind).All(g => g.Distinct().Count() == 1),
            "replay original handle, set and peaks before growth");
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 20 && f.Posts.TakeLast(2).All(p =>
            (p.Kind == "hangar" || p.Kind == CollectionAchievementPolicy.GunsId) &&
            p.Payload != f.Posts.First(old => old.Kind == p.Kind).Payload), "growth stays pending");
        f.CheckDisk(false);
    }

    private static async Task Budget()
    {
        using var f = new Fixture();
        f.Queue();
        var timed = 0;
        f.Before = (kind, token) =>
        {
            if (kind is not ("get" or "first-entry")) return;
            f.Time.Advance(8);
            if (token.IsCancellationRequested) timed++;
            token.ThrowIfCancellationRequested();
        };
        await f.Runtime.TickAsync();
        Require(timed == 2 && f.Accepted.Count == 8 && f.Published.Last().EarnedAt.ContainsKey("contract-first"),
            "independent GET and first-entry timeouts");
        f.Before = null;
        f.Time.Advance(4);
        await f.Runtime.TickAsync();
        f.CheckDisk(false);
    }

    private static async Task StuckRequest()
    {
        using var f = new Fixture();
        f.Queue();
        var stuck = f.Stuck = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var round = f.Runtime.TickAsync();
        Require(!round.IsCompleted, "first entry still in flight");
        f.Time.Advance(8);
        try { await round.WaitAsync(TimeSpan.FromSeconds(3)); }
        finally { stuck.TrySetResult(new(1, new() { ["first-entry"] = Ended }, true)); }
        Require(f.Accepted.Count == 8 && !f.Celebrated.Contains("first-entry"), "late result ignored");
        f.Stuck = null;
        f.Time.Advance(4);
        await f.Runtime.TickAsync();
        f.CheckDisk(false);
    }

    private static async Task RetireDuringUpload()
    {
        using var f = new Fixture();
        f.Queue();
        var stuck = f.Stuck = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var round = f.Runtime.TickAsync();
        Require(!round.IsCompleted, "first entry still in flight");
        var retired = f.Runtime.RetireAsync();
        try { Require(!retired.IsCompleted, "retirement must wait for first entry"); }
        finally { stuck.TrySetException(new IOException("late upload failure")); }
        await retired.WaitAsync(TimeSpan.FromSeconds(3));
        try { await round.WaitAsync(TimeSpan.FromSeconds(3)); }
        catch (OperationCanceledException) when (round.IsCanceled) { }
        Require(f.Posts.Count == 0 && f.Celebrated.Count == 0, "no later uploads or celebrations");
    }

    // The read is held by the test and ends only when the test says so, in every way a real one can.
    private static async Task RetireDuringRead(string start, string end)
    {
        using var f = new Fixture();
        f.Queue();
        var read = f.StuckRead = new(TaskCreationOptions.RunContinuationsAsynchronously);
        Task<BridgeDispatchBatch>? request = null;
        Task? forced = null;
        switch (start)
        {
            case "timer": Require(f.Runtime.StartDeferredWork(), "timer started"); f.Time.Advance(0); break;
            case "wake": f.Runtime.Wake(); break;
            case "forced": forced = f.Runtime.TickAsync(force: true); break;
            case "request":
                request = f.Runtime.DispatchAsync(BridgeEnvelope.Request("achievements.read", Guid.NewGuid().ToString("N"),
                    1, new { schemaVersion = 1 }, Owner), default);
                break;
        }
        Require(f.Gets == 1, "one read in flight");
        var retired = f.Runtime.RetireAsync();
        // Long enough for the cancellation to reach a retirement that does not wait.
        await Task.Delay(100);
        try { Require(!retired.IsCompleted, "retirement must wait for the read"); }
        finally
        {
            if (end == "cancelled") read.TrySetCanceled();
            else if (end == "failed") read.TrySetException(new IOException("late read failure"));
            else read.TrySetResult(new(1, []));
        }
        await retired.WaitAsync(TimeSpan.FromSeconds(3));
        if (forced is not null) await forced.WaitAsync(TimeSpan.FromSeconds(3));
        if (request is not null)
            Require((await request.WaitAsync(TimeSpan.FromSeconds(3))).Response.Error is not null, "a retired reader answers with an error");
        Require(f.Posts.Count == 0 && f.Published.Count == 0 && f.Changes == 0, "nothing after retirement");
        f.StuckRead = null;
        f.CheckDisk(true);
        f.Restart();
        await f.Runtime.TickAsync();
        Require(f.Accepted.Count > 0, "the next start uploads what was waiting");
    }

    // Only the cancellation that retirement causes is an ordinary exit.
    private static async Task RetirementKeepsOtherFailures()
    {
        using var f = new Fixture();
        var read = f.StuckRead = new(TaskCreationOptions.RunContinuationsAsynchronously);
        using var caller = new CancellationTokenSource();
        var round = f.Runtime.TickAsync(force: true, caller.Token);
        caller.Cancel();
        try
        {
            await round.WaitAsync(TimeSpan.FromSeconds(3));
            throw new InvalidOperationException("a caller's own cancellation must reach the caller");
        }
        catch (OperationCanceledException) { }
        read.TrySetResult(new(1, []));
        f.StuckRead = null;
        await f.Runtime.RetireAsync().WaitAsync(TimeSpan.FromSeconds(3));

        // A fault that is not a cancellation still fails the retirement of its timer.
        var clock = new ManualClock();
        var timer = new StarBridge.HostRuntime.Lifecycle.DeferredWorkTimer(clock,
            () => Task.FromException(new InvalidDataException("broken")), TimeSpan.Zero, TimeSpan.FromSeconds(2));
        Require(timer.Start(), "timer started");
        clock.Advance(0);
        try
        {
            await timer.RetireAsync().WaitAsync(TimeSpan.FromSeconds(3));
            throw new InvalidOperationException("a real fault must stay in the receipt");
        }
        catch (InvalidDataException) { }
    }

    private static async Task Rotation()
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (kind, token) =>
        {
            if (kind == "first-entry") return;
            f.Time.Advance(8);
            token.ThrowIfCancellationRequested();
        };
        await f.Runtime.TickAsync();
        Require(f.Published.Single().EarnedAt.ContainsKey("first-entry") && f.Posts.Count == 4,
            "receipt published before 32 second cutoff");
        f.Time.Advance(30);
        f.Before = null;
        await f.Runtime.TickAsync();
        Require(f.Posts[4].Kind == "journey-orison", "next round starts with city");
        f.CheckDisk(false);
    }

    private static async Task RotateAll()
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (kind, _) => { if (kind != "get") throw new IOException(); };
        var starts = new HashSet<string>();
        // Eleven families rotate; the fixture queues receipts for nine of them (no last-drink
        // or collection-item store), so a round starting at an idle family begins with the next one.
        for (var i = 0; i < 11; i++)
        {
            var offset = f.Posts.Count;
            await f.Runtime.TickAsync();
            Require(f.Posts.Count == offset + 9, "every queued family is posted each round");
            starts.Add(f.Posts[offset].Kind);
            f.Time.Advance(30);
        }
        Require(starts.Count == 9, "each family gets first slot");
        f.Before = null;
        await f.Runtime.TickAsync();
        f.CheckDisk(false);
    }

    private static async Task Isolated(string target)
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (kind, _) => { if (kind == target) throw new IOException(); };
        await f.Runtime.TickAsync();
        Require(f.Accepted.Count == (target == "get" ? 9 : 8), "unrelated receipts admitted");
        f.Before = null;
        f.Time.Advance(3);
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 9, "no early POST");
        f.Time.Advance(1);
        await f.Runtime.TickAsync();
        Require(f.Accepted.Count == 9, "deadline schedules retry");
        f.CheckDisk(false);
    }

    private static async Task Switch()
    {
        using var f = new Fixture();
        f.Queue();
        f.Before = (kind, _) =>
        {
            if (kind != "first-entry") return;
            f.Current = (Owner with { Subject = "synthetic-other" }, 2);
            f.Runtime.Invalidate(2);
        };
        await f.Runtime.TickAsync();
        Require(f.Published.Count == 0 && f.Celebrated.Count == 0, "discard obsolete receipt");
        f.Before = null;
        await f.Runtime.TickAsync();
        Require(f.Posts.Single().Account == Owner && f.Published.Single().EarnedAt.Count == 0, "no owner leak");
        f.Current = (Owner, 3);
        await f.Runtime.TickAsync();
        Require(f.Posts.Count == 10 && f.Posts.All(p => p.Account == Owner), "original owner resumes");
        f.CheckDisk(false);
    }

    internal static async Task Run()
    {
        (string Name, Func<Task> Test)[] cases =
        [
            ("realtime ACK after repeated drops", SharingReviewRegressionTests.AchievementRecoveryEdge),
            ("no baseline after first GET timeout", EmptyTimeout),
            ("same-owner recovery, local versions and partial receipts", Edge),
            ("busy recovery wins over deadline", () => Busy(0)),
            ("busy recovery after GET timeout", () => Busy(8)),
            ("busy recovery after round expiry", () => Busy(32)),
            ("recovery respects 429", () => Refused(HttpStatusCode.TooManyRequests)),
            ("recovery respects rejection", () => Refused(HttpStatusCode.BadRequest)),
            ("offline recovery without events", () => Recovery(new IOException())),
            ("mid-request drop", () => Recovery(new HttpRequestException())),
            ("503 then success", () => Recovery(new HttpRequestException(null, null, HttpStatusCode.ServiceUnavailable))),
            ("TLS reset", () => Recovery(new System.Security.Authentication.AuthenticationException())),
            ("half response", () => Recovery(new EndOfStreamException())),
            ("cancelled request", () => Recovery(new TaskCanceledException())),
            ("timeout", () => Recovery(new TimeoutException())),
            ("lost receipt and durable cleanup", Lost),
            ("growth during lost receipt", Growth),
            ("restart pending", () => Recovery(new IOException(), true)),
            ("days offline across UTC+8 midnight", () => Recovery(new IOException(), wait: 259200)),
            ("independent request budgets", Budget),
            ("transport ignores cancellation", StuckRequest),
            ("retirement drains a late upload failure", RetireDuringUpload),
            .. from start in new[] { "timer", "wake", "forced", "request" }
               from end in new[] { "cancelled", "failed", "answered" }
               select ($"retirement during a {start} read that is {end}", (Func<Task>)(() => RetireDuringRead(start, end))),
            ("retirement keeps other failures", RetirementKeepsOtherFailures),
            ("early publication and round cap", Rotation),
            ("all upload starts rotate", RotateAll),
            ("overview unavailable", () => Isolated("get")),
            ("first death deadline", () => Isolated(JourneyAchievementPolicy.FirstDeathId)),
            ("hangar deadline", () => Isolated("hangar")),
            ("account switch during upload", Switch),
            ("404 and 405 crash recovery", CityAchievementTests.CrashRun),
            ("404 and 405 escape recovery", CityAchievementTests.EscapeRun),
            ("404 and 405 collection recovery", CityAchievementTests.CollectionRun),
            ("bound contract quarantine", ContractAchievementTests.SyncQuarantine),
            ("gauntlet retry deadlines", GauntletQueue),
            .. ContractRecoveryCases()
        ];
        foreach (var (name, test) in cases)
        {
            await test();
            Console.WriteLine("PASS " + name);
        }
    }
}

internal static partial class ContractAchievementTests
{
    internal static Task SyncQuarantine()
    {
        foreach (var mode in new[] { "restore", "expired", "switch", "mismatch", "unbound" })
        {
            using var h = new ReaderHarness();
            if (mode == "unbound") h.Expected = null!;
            h.Select();
            h.Expected = null!;
            h.Game.Sample();
            h.Append(LocalMissionRecordsTests.Accepted(Mission) + "\n" + LocalMissionRecordsTests.Ended(Mission, seconds: 120) + "\n");
            Require(h.Queued == 0, "no upload while unverified");
            if (mode == "expired") h.Time.Now = h.Time.Now.AddMinutes(30);
            if (mode == "switch") h.Current = (Owner with { Subject = "synthetic-other" }, 2);
            h.Expected = mode == "mismatch" ? "Other_Pilot" : "Pilot_A";
            h.Game.Sample();
            h.Expected = "Pilot_A";
            h.Game.Sample();
            Require(h.Queued == (mode == "restore" ? 1 : 0), "quarantine " + mode);
        }
        return Task.CompletedTask;
    }
}
