using StarBridge.HostRuntime.Tools;
using StarBridge.HostRuntime.Wallpapers;

internal static class IdleHostDemandTests
{
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    internal static async Task EmptyWallpaperQueueHasNoTimer()
    {
        var root = Path.Combine(AppContext.BaseDirectory, "idle-wallpaper-" + Guid.NewGuid().ToString("N"));
        var clock = new PeriodicClock();
        using var http = new HttpClient(new Offline());
        try
        {
            await using var downloads = new WallpaperDownloads(new(root, null, clock, WallpaperStorage.VisitorLimit),
                new(http, [], clock, (_, _, _) => { }), new Dictionary<string, string>(), clock,
                () => false, (_, _, _) => { }, _ => null, remoteConfigured: false);
            downloads.Start();
            await Task.Delay(100);
            Check(clock.NextDelay() is null, "Empty wallpaper queue must not arm a maintenance timer");
            downloads.SetSettings(new("auto", false));
            await Task.Delay(100);
            Check(clock.NextDelay() is null, "Settings wake with no jobs must return to timer-free idle");
            clock.Advance(TimeSpan.FromMinutes(5));
            Check(clock.NextDelay() is null, "Idle queue stays asleep across elapsed time");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private sealed class Offline : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new InvalidOperationException("Network is forbidden in idle tests");
    }

    internal static async Task HangarUnpinnedHasNoTimer()
    {
        var clock = new PeriodicClock();
        var reads = 0;
        using var overlay = new ExecHangarGameOverlay(_ =>
        {
            Interlocked.Increment(ref reads);
            return Task.FromException<ExecHangarSnapshot>(new InvalidOperationException("No calibration"));
        }, new HangarSink(), () => 1);
        using var driver = new ExecHangarGameOverlayDriver(overlay, clock);
        Check(clock.NextDelay() is null, "Unpinned hangar must not arm a timer");
        clock.Advance(TimeSpan.FromSeconds(30));
        Check(reads == 0, "Unpinned hangar must not read");
        overlay.Change("topLeft", () => true);
        await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(1)));
        clock.Advance(TimeSpan.FromSeconds(1));
        await CelebrationTestClock.Until(() => Volatile.Read(ref reads) == 1);
        overlay.Change(null, () => true);
        await CelebrationTestClock.Until(() => clock.NextDelay() is null);
        clock.Advance(TimeSpan.FromSeconds(30));
        Check(reads == 1, "Unpin stops the active clock");
        overlay.Change("topRight", () => true);
        await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(1)));
        clock.Advance(TimeSpan.FromSeconds(1));
        await CelebrationTestClock.Until(() => Volatile.Read(ref reads) == 2);
        overlay.Dispose();
        await CelebrationTestClock.Until(() => clock.NextDelay() is null);
    }

    private sealed class HangarSink : IExecHangarGameOverlaySink
    {
        public bool Available => true;
        public void Present(ExecHangarGameOverlayFrame frame, Func<bool> isCurrent) { }
        public void Clear() { }
        public void Dispose() { }
    }

    private sealed class PeriodicClock : CelebrationTestClock
    {
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            ITimer? timer = null;
            timer = base.CreateTimer(value =>
            {
                if (period > TimeSpan.Zero) timer!.Change(period, period);
                callback(value);
            }, state, dueTime, period);
            return timer;
        }
    }
}
