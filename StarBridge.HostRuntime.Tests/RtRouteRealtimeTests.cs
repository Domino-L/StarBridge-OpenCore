using System.Net.WebSockets;
using System.Threading.Channels;
using StarBridge.HostRuntime.Auth;

internal static partial class RtRouteTests
{
    private sealed class RouteSocket : IScmChatTransport
    {
        internal readonly Channel<string?> Frames = Channel.CreateUnbounded<string?>();
        public WebSocketCloseStatus? ReceivedCloseStatus => null;
        internal TaskCompletionSource? ConnectGate;
        internal readonly TaskCompletionSource Connecting = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource HeartbeatSent = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task ConnectAsync(Uri endpoint, CancellationToken token)
        {
            Connecting.TrySetResult();
            return ConnectGate?.Task.WaitAsync(token) ?? Task.CompletedTask;
        }
        public Task SendAsync(string text, CancellationToken token)
        {
            if (text.Contains("member-online-heartbeat")) HeartbeatSent.TrySetResult();
            return Task.CompletedTask;
        }
        public async Task<string?> ReceiveAsync(CancellationToken token) => await Frames.Reader.ReadAsync(token);
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }

    private static ScmRealtimeClient StartAttempt(Run r, RouteSocket socket, CelebrationTestClock clock,
        TaskCompletionSource? acknowledged = null)
    {
        var session = new ScmOAuthSession("fixture", "fixture", "Fixture", string.Empty,
            clock.GetUtcNow().AddHours(1), ["profile.read"]);
        var client = new ScmRealtimeClient(null!, r.State.Resolved.Options, "fixture",
            (_, _) => { }, (_, _) => acknowledged?.TrySetResult(), (_, _) => { }, (_, _, _, _) => { },
            issueTicket: _ => Task.FromResult(new ScmWebSocketTicketResult(
                new("fixture", clock.GetUtcNow().AddMinutes(1)), session)),
            transportFactory: () => socket, clock: clock);
        client.TrackRoute(r.State, () => true);
        client.Start(session);
        return client;
    }

    internal static async Task StaleHeartbeatSuccess()
    {
        using var r = new Run();
        await r.Start();
        var old = r.State.Capture()!;
        var socket = new RouteSocket();
        var ack = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        await using var client = StartAttempt(r, socket, new CelebrationTestClock(), ack);
        await socket.HeartbeatSent.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await r.State.RedetectAsync(default);
        Check(r.State.Capture()!.Revision != old.Revision, "redetect advances revision");
        await r.Fail(2);
        Check(r.Probes.Count == 0, "two fresh failures");
        socket.Frames.Writer.TryWrite("""{"type":"member-status-update","content":{"signInStatus":2}}""");
        await ack.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await r.Fail(1);
        Check(r.State.IsDomestic && r.Probes.SequenceEqual(new[] { Domestic, Overseas }),
            "old heartbeat cannot clear the two fresh failures");
    }

    internal static async Task ConcurrentConnectRevisions()
    {
        using var r = new Run();
        await r.Start();
        var old = r.State.Capture()!;
        var first = new RouteSocket { ConnectGate = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        var second = new RouteSocket { ConnectGate = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        var firstClock = new CelebrationTestClock();
        var secondClock = new CelebrationTestClock();
        await using var firstClient = StartAttempt(r, first, firstClock);
        await first.Connecting.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await r.State.RedetectAsync(default);
        var current = r.State.Capture()!;
        Check(current.Revision != old.Revision, "distinct attempt revisions");
        await using var secondClient = StartAttempt(r, second, secondClock);
        await second.Connecting.Task.WaitAsync(TimeSpan.FromSeconds(5));

        // Retry timers are armed after reporting. Keep both clocks frozen to prevent retries.
        first.ConnectGate.SetException(new TimeoutException());
        await CelebrationTestClock.Until(() => firstClock.Waiting(TimeSpan.FromSeconds(2)));
        await r.Fail(2);
        Check(r.Probes.Count == 0, "first connect must not borrow the second revision");

        // Isolate the second report from the two control failures.
        r.State.RuntimeSuccess(current);
        r.Now = r.Now.AddSeconds(3);
        second.ConnectGate.SetException(new TimeoutException());
        await CelebrationTestClock.Until(() => secondClock.Waiting(TimeSpan.FromSeconds(2)));
        await r.Fail(1);
        Check(r.Probes.Count == 0, "second connect counts at most once");
        await r.Fail(1);
        Check(r.State.IsDomestic && r.Probes.SequenceEqual(new[] { Domestic, Overseas }),
            "second connect must count against its own revision");
    }

    internal static Task RealtimeRedetect() => RetryAfterReset(false, false);
    internal static Task RealtimeMode() => RetryAfterReset(true, false);
    internal static Task LateTicketFailure() => RetryAfterReset(false, true);

    private static async Task RetryAfterReset(bool changeMode, bool pendingTicket)
    {
        using var r = new Run();
        await r.Start();
        var clock = new CelebrationTestClock();
        var socket = new RouteSocket();
        var session = new ScmOAuthSession("fixture", "fixture", "Fixture", string.Empty,
            clock.GetUtcNow().AddHours(1), ["profile.read"]);
        var ack = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var pending = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var changed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        r.State.RuntimeChanged += () => changed.TrySetResult();
        int requests = 0;
        async Task<ScmWebSocketTicketResult> Issue(CancellationToken token)
        {
            var number = Interlocked.Increment(ref requests);
            if (number == 1) return new(new("fixture", clock.GetUtcNow().AddMinutes(1)), session);
            if (pendingTicket && number == 2)
            {
                pending.SetResult();
                await release.Task.WaitAsync(token);
            }
            throw new TimeoutException();
        }

        await using var client = new ScmRealtimeClient(null!, r.State.Resolved.Options, "fixture",
            (_, _) => { }, (_, _) => ack.TrySetResult(), (_, _) => { }, (_, _, _, _) => { },
            issueTicket: Issue, transportFactory: () => socket, clock: clock);
        client.TrackRoute(r.State, () => true);
        client.Start(session);
        socket.Frames.Writer.TryWrite("""{"type":"member-status-update","content":{"signInStatus":2}}""");
        await ack.Task.WaitAsync(TimeSpan.FromSeconds(5));

        async Task Retry(double seconds)
        {
            var delay = TimeSpan.FromSeconds(seconds);
            await CelebrationTestClock.Until(() => clock.Waiting(delay));
            r.Now += delay;
            clock.Advance(delay);
        }

        if (pendingTicket)
        {
            socket.Frames.Writer.TryWrite(null);
            await Retry(2);
            await pending.Task.WaitAsync(TimeSpan.FromSeconds(5));
        }
        if (changeMode)
        {
            r.State.SaveMode("overseas");
            r.State.SaveMode("auto");
        }
        else await r.State.RedetectAsync(default);
        Check(!r.State.Inspect().RestartRequired && !r.State.IsDomestic, "same route without restart");

        if (pendingTicket)
        {
            release.SetResult();
            await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(3)));
            // Await both reports so an incorrectly counted late ticket cannot race the assertion.
            await r.Fail(2);
            Check(r.Probes.Count == 0, "late ticket must not seed the new revision");
            await Retry(3);
        }
        else
        {
            Check(requests == 1, "keep the established socket");
            socket.Frames.Writer.TryWrite(null);
            await Retry(2);
            await Retry(3);
            await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(4.5)));
            Check(r.Probes.Count == 0, "old socket failure must not count");
            await Retry(4.5);
        }
        await changed.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(r.State.IsDomestic && r.Probes.SequenceEqual(new[] { Domestic, Overseas }),
            "fresh retries trigger one route change");
    }
}
