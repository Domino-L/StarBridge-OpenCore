using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Presence;

internal static partial class CityAchievementTests
{
    internal static (string Name, Func<Task> Run)[] FirstDeathCases =>
    [
        ("first live death granted", () => FirstDeathRun(false)),
        ("repeat death suppressed", () => FirstDeathRun(true)),
        ("history ignored before EOF", FirstDeathHistory),
        ("other actor and non-live ignored", FirstDeathActor),
        ("account isolation", FirstDeathAccount),
        ("lost receipt idempotent retry", FirstDeathLost),
        ("404 and 405 route deadlines", FirstDeathRoute),
        ("restart resumes pending", FirstDeathRestart),
        ("retirement drains transport", FirstDeathRetire)
    ];

    private const string DeathId = "journey-first-death";
    private static FirstDeathEvidence DeathEvidence() =>
        new(Owner, 1, new(1, FirstEntryObservation.HashHandle("Pilot_A"), "player-died"));
    private static AchievementRuntime DeathRuntime(Harness h) =>
        new(new(h.Root), h.Remote, () => h.Current, () => null, _ => { }, h.UploadClock, false,
            firstDeathStore: new(h.Root), seriesEarned: (_, award, _, _) => h.Celebrated.Add(award));
    private static FirstDeathAchievementOutbox.State DeathState(Harness h)
    {
        using var lease = new FirstDeathAchievementOutbox(h.Root).Open(Owner);
        return lease.Read();
    }

    private static async Task FirstDeathAccount()
    {
        using var h = new Harness();
        using var runtime = DeathRuntime(h);
        runtime.ObserveFirstDeath(DeathEvidence());
        h.Current = (Owner with { Subject = "synthetic-other" }, 2);
        runtime.Invalidate(2);
        runtime.ObserveFirstDeath(DeathEvidence());
        await runtime.TickAsync(true);
        using var other = new FirstDeathAchievementOutbox(h.Root).Open(h.Current.Context);
        Require(h.Remote.FirstDeathReports == 0 && DeathState(h).Pending != null &&
            other.Read() is { Pending: null, Confirmed: false }, "pending crossed accounts");
    }

    private static async Task FirstDeathRestart()
    {
        using var h = new Harness();
        using (var first = DeathRuntime(h)) first.ObserveFirstDeath(DeathEvidence());
        Require(DeathState(h).Pending != null, "pending lost on shutdown");
        using var next = DeathRuntime(h);
        await next.TickAsync();
        Require(DeathState(h).Confirmed && h.Remote.FirstDeathReports == 1, "restart missed pending");
    }

    private static async Task FirstDeathLost()
    {
        using var h = new Harness();
        using var runtime = DeathRuntime(h);
        var grants = new HashSet<FirstDeathObservation>();
        h.Remote.FirstDeathTransport = (evidence, _) =>
        {
            if (grants.Add(evidence)) throw new HttpRequestException("lost after grant");
            return Task.FromResult(new AchievementReceipt(1, new() { [DeathId] = Now }, false));
        };
        runtime.ObserveFirstDeath(DeathEvidence());
        await runtime.TickAsync();
        Require(DeathState(h).Pending != null && grants.Count == 1, "lost receipt cleared pending");
        h.UploadClock.Advance(4);
        await runtime.TickAsync();
        Require(DeathState(h).Confirmed && grants.Count == 1 && h.Remote.FirstDeathReports == 2 &&
            h.Celebrated.Count == 0, "duplicate grant or celebration");
    }

    private static async Task FirstDeathRoute()
    {
        using var h = new Harness();
        using var runtime = DeathRuntime(h);
        runtime.ObserveFirstDeath(DeathEvidence());
        int attempts = 0;
        foreach (var code in new[] { System.Net.HttpStatusCode.NotFound, System.Net.HttpStatusCode.MethodNotAllowed })
        {
            h.Remote.FirstDeathFailure = new HttpRequestException("synthetic", null, code);
            await runtime.TickAsync();
            var seconds = AchievementObservationRetry.RouteDelaySeconds(++attempts);
            Require(DeathState(h).Backoff?.NextAttemptUtc == h.UploadClock.UtcNow.AddSeconds(seconds) &&
                h.Remote.FirstDeathReports == attempts && h.Celebrated.Count == 0, "missing route retry deadline");
            h.UploadClock.Advance(seconds - 1);
            await runtime.TickAsync(true);
            Require(h.Remote.FirstDeathReports == attempts, "early route retry");
            h.UploadClock.Advance(1);
        }
        h.Remote.FirstDeathFailure = null;
        await runtime.TickAsync();
        Require(DeathState(h).Confirmed && h.Remote.FirstDeathReports == 3, "route recovery delayed");
    }

    private static async Task FirstDeathRetire()
    {
        using var h = new Harness();
        using var runtime = DeathRuntime(h);
        var started = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
        var transport = new TaskCompletionSource<AchievementReceipt>(TaskCreationOptions.RunContinuationsAsynchronously);
        h.Remote.FirstDeathTransport = (_, ct) => { started.SetResult(ct); return transport.Task; };
        runtime.ObserveFirstDeath(DeathEvidence());
        var tick = runtime.TickAsync();
        var token = await started.Task.WaitAsync(TimeSpan.FromSeconds(3));
        var retirement = runtime.RetireAsync();
        try
        {
            Require(token.IsCancellationRequested && await Task.WhenAny(retirement, Task.Delay(100)) != retirement,
                "retired with active transport");
        }
        finally { transport.SetResult(new(1, new() { [DeathId] = Now }, true)); }
        await retirement.WaitAsync(TimeSpan.FromSeconds(3));
        try { await tick.WaitAsync(TimeSpan.FromSeconds(3)); }
        catch (OperationCanceledException) when (tick.IsCanceled) { }
        Require(DeathState(h).Pending != null && h.Celebrated.Count == 0, "late receipt applied");
    }

    private static Task FirstDeathActor()
    {
        const string id = "journey-first-death";
        var tracker = new GameLogSessionTracker();
        tracker.Observe(Identity.TrimEnd());
        tracker.Observe(Join.TrimEnd());
        int signals = 0;
        tracker.FirstDeath += _ => signals++;
        tracker.EventParser = _ => new(FleetEventType.PlayerDied, "Other_Pilot");
        tracker.Observe(Stamp + "synthetic kill", true);
        Require(signals == 0, "another player's death ignored");
        tracker.EventParser = _ => new(FleetEventType.PlayerDied, "LocalPlayer");
        tracker.Observe(Stamp + "historical death", false);
        Require(signals == 0, "non-live local death ignored");
        tracker.Observe(Stamp + "synthetic death", true);
        Require(signals == 1, "local actor admitted");
        try
        {
            new CityAchievementReceipt(1, new() { [id] = Now }, [id]).Validate();
            throw new Exception("city endpoint admitted first death");
        }
        catch (InvalidDataException) { }
        try
        {
            FirstDeathObservation.ValidateReceipt(new(1, new() { ["first-entry"] = Now }, true));
            throw new Exception("missing first death confirmation admitted");
        }
        catch (InvalidDataException) { }

        return Task.CompletedTask;
    }

    private static Task FirstDeathHistory()
    {
        using var history = new Harness(history: FirstDeathFixtures.Death);
        var historical = false;
        history.Game.FirstDeath += _ => historical = true;
        history.Select();
        history.Game.Sample();
        Require(!historical, "no history backfill");

        // As in the city catch-up fixture, the initial bounded read cannot reach EOF.
        using var catchingUp = new Harness(history: new string('x', 16 * 1024 * 1024) + "\n");
        catchingUp.Game.FirstDeath += _ => historical = true;
        catchingUp.Select();
        catchingUp.Append(FirstDeathFixtures.Death);
        Require(!historical && catchingUp.Game.DetectedHandle == "Pilot_A",
            "death appended before reaching EOF must stay historical");
        return Task.CompletedTask;
    }

    private static async Task FirstDeathRun(bool repeat)
    {
        const string id = DeathId;
        using var h = new Harness();
        var store = new FirstDeathAchievementOutbox(h.Root);
        FirstDeathAchievementOutbox.State Read()
        {
            using var lease = store.Open(Owner);
            return lease.Read();
        }
        AchievementSnapshot? published = null;
        var clock = new Clock();
        using var runtime = new AchievementRuntime(new(h.Root), h.Remote, () => h.Current, () => null,
            _ => { }, clock, false, firstDeathStore: store, confirmed: (_, snapshot, _) => published = snapshot,
            seriesEarned: (_, award, _, _) => h.Celebrated.Add(award));
        var observed = 0;
        h.Game.FirstDeath += e => { observed++; runtime.ObserveFirstDeath(e); };
        h.Select();
        h.Game.Sample();
        h.Append(FirstDeathFixtures.OtherCorpse + "\n" + FirstDeathFixtures.Downed + "\n");
        Require(observed == 0 && Read().Pending is null, "kill and downed are insufficient");
        h.Append(FirstDeathFixtures.Confirm + "\n");
        Require(Read().Pending?.IsValid == true && h.Celebrated.Count == 0, "pending before acknowledgement");
        await runtime.TickAsync();
        Require(Read().Confirmed && h.Remote.FirstDeathReports == 1 && published?.EarnedAt[id] == Now && h.Celebrated.SequenceEqual(new[] { id }),
            "first confirmed death earned once");
        if (!repeat) return;
        using var nextSession = new Harness();
        nextSession.Game.FirstDeath += e => { observed++; runtime.ObserveFirstDeath(e); };
        nextSession.Select();
        nextSession.Game.Sample();
        nextSession.Append(FirstDeathFixtures.Death);
        Require(observed == 2, "second session also recognized a confirmed death");
        await runtime.TickAsync(force: true);
        Require(Read().Pending is null && h.Remote.FirstDeathReports == 1 && h.Celebrated.Count == 1,
            "second death never re-earns");
    }
}
