using System.Threading.Channels;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class SharingReviewRegressionTests
{
    private sealed class GraceFixture : IDisposable
    {
        private readonly string _root = Directory.CreateTempSubdirectory("rtgrace-").FullName;
        private readonly OfflineHandlerForGrace _handler = new();
        private readonly AccountBridgeRuntime _runtime;
        internal readonly CelebrationTestClock Clock = new();
        internal readonly ScmAccountBridgeHost Host;
        internal int Events, AuthorityEvents;

        private sealed class OfflineHandlerForGrace : HttpMessageHandler
        {
            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
                => Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.ServiceUnavailable));
        }

        private static ScmOAuthSession Pilot(string subject) =>
            new("fixture-scm", subject, "Fixture", "synthetic-only", DateTimeOffset.UtcNow.AddHours(1), []);

        internal GraceFixture()
        {
            Host = new(new OAuthPkceClient(new ScmHttpClient(_handler), new NoM04gVault(), RelayTestOptions.Create()),
                new ScmProfileCacheStore(_root), "fixture", () => null, initialSession: Pilot("first"))
                { RealtimeClock = Clock };
            _runtime = new(Host, privacy: new LocalPrivacyStore(_root), visibility: new PresenceVisibilityStore(_root),
                backgroundTime: new SharingTestClock());
            _runtime.EventReady += e => { if (e.Name == "presence.changed") Events++; };
            Host.RealtimePresenceChanged += _ => AuthorityEvents++;
            Observe(1);
            Check(Clock.TimerCount == 0 && Events == 1, "Healthy presence must not create a grace timer");
        }

        internal void Observe(int? status) =>
            Host.GetType().GetMethod("ObserveRealtime", PrivateInstance)!.Invoke(Host,
                [Host.CurrentContext, Host.Generation, new Func<bool>(() => true), status]);

        internal async Task<int?> Display()
        {
            var reply = (await _runtime.DispatchAsync(BridgeEnvelope.Request("presence.read",
                Guid.NewGuid().ToString("N"), Host.Generation, new { schemaVersion = 1 }, Host.CurrentContext))).Response;
            var status = reply.Payload.GetProperty("realtimeStatus");
            return status.ValueKind == System.Text.Json.JsonValueKind.Null ? null : status.GetInt32();
        }

        internal void Retire(string reason)
        {
            var type = Host.GetType();
            if (reason == "force")
            {
                lock (type.GetField("_realtimeGate", PrivateInstance)!.GetValue(Host)!)
                    type.GetMethod("RevokeRealtimeSession", PrivateInstance)!.Invoke(Host, null);
                return;
            }
            var publish = type.GetMethod("PublishSession", PrivateInstance)!;
            var args = publish.GetParameters().Select(p => p.DefaultValue).ToArray();
            args[0] = reason == "switch" ? Pilot("second") : null;
            args[1] = false;
            publish.Invoke(Host, args);
        }

        public void Dispose()
        {
            _runtime.Dispose();
            Host.Dispose();
            _handler.Dispose();
            Directory.Delete(_root, true);
        }
    }

    internal static async Task GraceExpiry()
    {
        foreach (var age in new[] { 0, 30 })
        {
            using var f = new GraceFixture();
            f.Clock.Advance(TimeSpan.FromSeconds(age));
            f.Observe(null);
            Check(f.Host.ReadObservedPublicationVisibility() is { Observation: null } && f.AuthorityEvents == 2,
                "Disconnect must immediately invalidate publication even at live TTL");
            f.Clock.Advance(TimeSpan.FromMilliseconds(4900));
            f.Observe(null);
            Check(f.Clock.TimerCount == 1 && f.Events == 2 && await f.Display() == 1,
                "Retry must neither clear nor renew display grace");
            Check(f.Host.ReadObservedPublicationVisibility() is { Observation: null }, "Self read restored authority");
            var gate = f.Host.GetType().GetField("_realtimeGate", PrivateInstance)!.GetValue(f.Host)!;
            var notifiedOutsideGate = false;
            f.Host.SelfPresenceChanged += generation =>
                notifiedOutsideGate = generation == f.Host.Generation && !Monitor.IsEntered(gate);
            f.Clock.Advance(TimeSpan.FromMilliseconds(100));
            Check(notifiedOutsideGate && f.Events == 3 && f.Clock.NextDelay() is null,
                "Expiry must push outside the realtime gate before another read");
            Check(await f.Display() is null && f.AuthorityEvents == 2, "Expiry affected publication");
        }
    }

    internal static async Task GraceReadOnly()
    {
        using var f = new Fixture();
        var owner = new BridgeAccountContext("test", "scm", "fixture");
        const long generation = 1;
        var store = new PresenceVisibilityStore(f.Root);
        using var bridge = new PresenceVisibilityBridge(store, () => (owner, generation),
            async (_, _, change, token) => { await change(token); return true; },
            (_, _, mode, _) => Task.FromResult(mode), () => true, () => null);
        var reads = 0;
        bridge.SelfDisplayFallback = _ => { reads++; return 1; };
        var reply = (await bridge.DispatchAsync(BridgeEnvelope.Request("presence.set",
            Guid.NewGuid().ToString("N"), generation,
            new { schemaVersion = 1, expectedRevision = store.Read().Revision, mode = "online" }, owner))).Response;
        Check(reply.Payload.GetProperty("realtimeStatus").ValueKind == System.Text.Json.JsonValueKind.Null &&
            reads == 0, "Write response used display grace");
        var read = (await bridge.DispatchAsync(BridgeEnvelope.Request("presence.read",
            Guid.NewGuid().ToString("N"), generation, new { schemaVersion = 1 }, owner))).Response;
        Check(read.Payload.GetProperty("realtimeStatus").GetInt32() == 1 && reads == 1, "Read lost display grace");
    }

    internal static Task AchievementRecoveryEdge()
    {
        using var f = new GraceFixture();
        var recoveries = 0;
        f.Host.RealtimeRecovered += (owner, generation) =>
        {
            Check(owner == f.Host.CurrentContext && generation == f.Host.Generation, "Wrong recovery owner");
            recoveries++;
        };
        f.Observe(2);
        f.Observe(1);
        Check(recoveries == 0, "Presence is not a recovery");
        f.Observe(null);
        f.Observe(null);
        f.Observe(1);
        f.Observe(1);
        f.Observe(2);
        Check(recoveries == 1, "Duplicate drops and ACKs must coalesce");
        return Task.CompletedTask;
    }

    internal static async Task GraceRecovery()
    {
        using var f = new GraceFixture();
        f.Observe(null);
        f.Clock.Advance(TimeSpan.FromMilliseconds(4900));
        f.Observe(1);
        Check(f.Clock.NextDelay() is null && f.AuthorityEvents == 3, "ACK must restore live state and cancel timer");
        f.Clock.Advance(TimeSpan.FromSeconds(1));
        Check(f.Events == 3 && await f.Display() == 1, "Disconnect and recovery must each invalidate once");
    }

    internal static async Task GraceInvisible()
    {
        using var f = new GraceFixture();
        f.Observe(null);
        f.Observe(3);
        Check(f.Clock.NextDelay() is null && f.Events == 3 && await f.Display() == 3, "Invisible ACK lost");
        f.Observe(1);
        f.Observe(null);
        SetM04gObservation(f.Host, null);
        Check(f.Clock.NextDelay() is null && await f.Display() is null, "Explicit clear retained display");
    }

    internal static async Task GraceRetirement()
    {
        foreach (var reason in new[] { "switch", "logout", "force" })
        {
            using var f = new GraceFixture();
            f.Observe(null);
            var generation = f.Host.Generation;
            f.Retire(reason);
            Check(f.Host.Generation != generation && f.Clock.NextDelay() is null, reason + " retained grace");
            if (reason == "switch") Check(await f.Display() is null, "New owner inherited display");
            else Check(f.Host.CurrentContext is null, reason + " retained context");
            var events = f.Events;
            f.Clock.Advance(TimeSpan.FromSeconds(6));
            Check(f.Events == events, reason + " leaked an old timer");
        }
    }
}

internal static class RealtimeGraceHeartbeatTests
{
    private sealed class Socket(bool block) : IScmChatTransport
    {
        internal readonly Channel<string> Frames = Channel.CreateUnbounded<string>();
        internal CancellationToken SendToken;
        public Task ConnectAsync(Uri endpoint, CancellationToken token) => throw new InvalidOperationException();
        public Task SendAsync(string text, CancellationToken token)
        {
            SendToken = token;
            return block ? Task.Delay(Timeout.Infinite, token) : Task.CompletedTask;
        }
        public async Task<string?> ReceiveAsync(CancellationToken token) => await Frames.Reader.ReadAsync(token);
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }

    internal static Task LateAck() => Run(false);
    internal static Task BlockedSend() => Run(true);

    private static async Task Run(bool block)
    {
        var clock = new CelebrationTestClock();
        var ack = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        await using var client = new ScmRealtimeClient(null!, null!, "fixture", (_, _) => { },
            (_, status) => ack.TrySetResult(status), (_, _) => { }, (_, _, _, _) => { }, clock: clock);
        await using var socket = new Socket(block);
        using var stop = new CancellationTokenSource();
        var loop = client.HeartbeatLoopAsync(socket, 1, stop.Token);
        if (clock.NextDelay() != TimeSpan.FromSeconds(15)) throw new Exception("Missing deadline");
        clock.Advance(TimeSpan.FromMilliseconds(14900));
        if (loop.IsCompleted) throw new Exception("Early timeout");
        if (block)
        {
            clock.Advance(TimeSpan.FromMilliseconds(100));
            try { await loop; throw new Exception("Blocked send continued"); }
            catch (TimeoutException) when (socket.SendToken.IsCancellationRequested) { }
        }
        else
        {
            socket.Frames.Writer.TryWrite("""{"type":"member-status-update","content":{"signInStatus":1}}""");
            if (await Task.WhenAny(ack.Task, loop) != ack.Task || await ack.Task != 1 || loop.IsCompleted)
                throw new Exception("Late ACK rejected");
            stop.Cancel();
            try { await loop; } catch (OperationCanceledException) { }
        }
        if (clock.NextDelay() is not null) throw new Exception("Deadline leaked after stop");
    }
}
