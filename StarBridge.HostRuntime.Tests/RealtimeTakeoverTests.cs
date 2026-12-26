using StarBridge.HostRuntime.Auth;

internal static class RealtimeTakeoverTests
{
    private static void Check(bool ok)
    {
        if (!ok) throw new Exception("Unexpected takeover hint state");
    }

    private static void Fail(CelebrationTestClock clock, RealtimeTakeoverHint hint, int count)
    {
        for (var i = 0; i < count; i++) hint.Failed(clock.GetTimestamp());
    }

    internal static Task Conditions()
    {
        foreach (var proxy in new[] { false, true })
        foreach (var kind in Enum.GetValues<NetworkPathKind>())
        foreach (var china in new[] { false, true })
        foreach (var failures in new[] { 0, 2, 3, 4 })
        {
            var clock = new CelebrationTestClock();
            using var hint = new RealtimeTakeoverHint(clock, () => china ? "China Standard Time" : "UTC");
            hint.Select(new(proxy, kind));
            Fail(clock, hint, failures);
            Check(hint.Visible == (china && failures >= 3 && (proxy || kind == NetworkPathKind.Virtual)));
        }
        return Task.CompletedTask;
    }

    internal static Task Recovery()
    {
        var clock = new CelebrationTestClock();
        using var hint = new RealtimeTakeoverHint(clock, () => "China Standard Time");
        var changes = new List<bool>();
        hint.Changed += () => changes.Add(hint.Visible);
        hint.Select(new(true, NetworkPathKind.Unknown));
        Fail(clock, hint, 1);
        clock.Advance(TimeSpan.FromMinutes(1));
        Fail(clock, hint, 3);
        clock.Advance(TimeSpan.FromSeconds(299));
        Check(hint.Visible && changes.Count == 1);
        clock.Advance(TimeSpan.FromSeconds(1));
        Check(!hint.Visible && changes.SequenceEqual(new[] { true, false }) && clock.NextDelay() is null);
        Fail(clock, hint, 2);
        Check(!hint.Visible);
        return Task.CompletedTask;
    }

    internal static Task Reselect()
    {
        var clock = new CelebrationTestClock();
        using var hint = new RealtimeTakeoverHint(clock, () => "China Standard Time");
        var state = new ScmRouteState("unused") { Takeover = hint };
        var uri = new Uri("https://example.invalid/");
        var route = new ScmRegionRoute(uri, uri, "test", clock.GetUtcNow())
            { NetworkPath = new(false, NetworkPathKind.Virtual) };
        state.SetActive(route);
        Fail(clock, hint, 3);
        Check(hint.Visible);
        state.SetActive(route with { NetworkPath = new(false, NetworkPathKind.Physical) });
        Check(!hint.Visible && clock.NextDelay() is null);
        Fail(clock, hint, 3);
        Check(!hint.Visible);
        state.SetActive(route);
        Fail(clock, hint, 2);
        Check(!hint.Visible);
        return Task.CompletedTask;
    }

    internal static Task Idle()
    {
        var clock = new CelebrationTestClock();
        using var hint = new RealtimeTakeoverHint(clock, () => "China Standard Time");
        hint.Select(new(true, NetworkPathKind.Physical));
        Check(clock.TimerCount == 0);
        Fail(clock, hint, 2);
        clock.Advance(TimeSpan.FromMinutes(5));
        Fail(clock, hint, 1);
        Check(!hint.Visible && clock.TimerCount == 0);
        return Task.CompletedTask;
    }
}
