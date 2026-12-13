using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Text.Json;
using System.Threading.Channels;
using StarBridge.HostRuntime.Auth;

internal static class IdleHeartbeatTests
{
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    internal static async Task DeadlineAndSubscriptionWake()
    {
        var clock = new CelebrationTestClock();
        await using var client = Client(clock);
        await using var socket = new Socket();
        using var stop = new CancellationTokenSource();
        var work = client.HeartbeatLoopAsync(socket, 1, stop.Token);
        try
        {
            await CelebrationTestClock.Until(() => clock.NextDelay() is not null);
            // The acknowledgement deadline can be present until the reader runs.
            await CelebrationTestClock.Until(() => clock.NextDelay() != TimeSpan.FromSeconds(10));
            Check(clock.NextDelay() == TimeSpan.FromSeconds(15), "Heartbeat must sleep directly to its 15-second deadline");
            clock.Advance(TimeSpan.FromSeconds(14));
            Check(socket.Count("member-online-heartbeat") == 1, "No early heartbeat");
            client.SetFleetBroadcastScope(new("fleet", 7));
            await CelebrationTestClock.Until(() => socket.Count("fleet-broadcast-subscribe") == 1);
            await CelebrationTestClock.Until(() => clock.NextDelay() == TimeSpan.FromSeconds(1));
            clock.Advance(TimeSpan.FromSeconds(1));
            await CelebrationTestClock.Until(() => socket.Count("member-online-heartbeat") == 2);
            await CelebrationTestClock.Until(() => clock.NextDelay() == TimeSpan.FromSeconds(15));
            client.SetFleetBroadcastScope(null);
            await CelebrationTestClock.Until(() => socket.Count("fleet-broadcast-unsubscribe") == 1);
            socket.Close();
            try { await work.WaitAsync(TimeSpan.FromSeconds(2)); throw new Exception("Receiver closure was ignored"); }
            catch (WebSocketException) { }
            Check(clock.NextDelay() is null, "Receiver completion cancels the pending heartbeat timer");
        }
        finally
        {
            stop.Cancel();
            try { await work; } catch (OperationCanceledException) { } catch (WebSocketException) { }
        }
    }

    internal static async Task AcknowledgementTimeoutUnchanged()
    {
        var clock = new CelebrationTestClock();
        await using var client = Client(clock);
        await using var socket = new Socket { Acknowledge = false };
        using var stop = new CancellationTokenSource();
        var work = client.HeartbeatLoopAsync(socket, 1, stop.Token);
        try
        {
            await CelebrationTestClock.Until(() => clock.NextDelay() == TimeSpan.FromSeconds(10));
            clock.Advance(TimeSpan.FromSeconds(9));
            Check(!work.IsCompleted, "Acknowledgement must retain its full ten seconds");
            clock.Advance(TimeSpan.FromSeconds(1));
            try { await work.WaitAsync(TimeSpan.FromSeconds(2)); throw new Exception("Missing acknowledgement accepted"); }
            catch (TimeoutException error) { Check(error.Message.Contains("not acknowledged"), "Protocol acknowledgement timeout"); }
            Check(socket.Count("member-online-heartbeat") == 1 && clock.NextDelay() is null, "Timeout ends the connection without an extra heartbeat");
        }
        finally
        {
            stop.Cancel();
            try { await work; } catch (OperationCanceledException) { } catch (TimeoutException) { }
        }
    }

    private static ScmRealtimeClient Client(TimeProvider clock) =>
        new(null!, null!, "idle-fixture", (_, _) => { }, (_, _) => { }, (_, _) => { }, (_, _, _, _) => { }, clock: clock);

    private sealed class Socket : IScmChatTransport
    {
        private readonly ConcurrentQueue<string> _sent = new();
        private readonly Channel<string?> _received = Channel.CreateUnbounded<string?>();
        internal bool Acknowledge = true;
        internal int Count(string type) => _sent.Count(value => value == type);
        public Task ConnectAsync(Uri endpoint, CancellationToken token) => throw new InvalidOperationException("No network");
        public Task SendAsync(string text, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            using var frame = JsonDocument.Parse(text);
            var type = frame.RootElement.GetProperty("type").GetString()!;
            _sent.Enqueue(type);
            if (type == "member-online-heartbeat" && Acknowledge)
                _received.Writer.TryWrite("{\"type\":\"member-status-update\",\"content\":{\"signInStatus\":1}}");
            return Task.CompletedTask;
        }
        internal void Close() => _received.Writer.TryWrite(null);
        public Task<string?> ReceiveAsync(CancellationToken token) => _received.Reader.ReadAsync(token).AsTask();
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }
}
