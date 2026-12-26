using System.Net;
using System.Net.WebSockets;
using System.Threading.Channels;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Account;

internal static partial class SharingReviewRegressionTests
{
    private sealed class RenewalSocket : IScmChatTransport
    {
        private readonly Channel<string?> _frames = Channel.CreateUnbounded<string?>();
        public WebSocketCloseStatus? ReceivedCloseStatus { get; private set; }
        public Task ConnectAsync(Uri endpoint, CancellationToken token) => Task.CompletedTask;
        public Task SendAsync(string text, CancellationToken token) => Task.CompletedTask;
        public async Task<string?> ReceiveAsync(CancellationToken token) => await _frames.Reader.ReadAsync(token);
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
        internal void Ack() => _frames.Writer.TryWrite("""{"type":"member-status-update","content":{"signInStatus":2}}""");
        internal void Close(int code)
        {
            ReceivedCloseStatus = (WebSocketCloseStatus)code;
            _frames.Writer.TryWrite(null);
        }
    }

    private sealed class Renewal : IAsyncDisposable
    {
        internal readonly GraceFixture F = new();
        internal readonly ScmRealtimeClient Client;
        internal readonly ScmOAuthSession Session;
        internal int Requests;
        internal readonly RenewalSocket Socket = new();
        internal CelebrationTestClock Clock => F.Clock;

        internal Renewal(params int[] results)
        {
            var host = F.Host;
            var type = host.GetType();
            Session = (ScmOAuthSession)type.GetField("_session", PrivateInstance)!.GetValue(host)!;
            Task<ScmWebSocketTicketResult> Issue(CancellationToken token)
            {
                token.ThrowIfCancellationRequested();
                var n = Interlocked.Increment(ref Requests);
                var status = n == 1 ? 200 : results[Math.Min(n - 2, results.Length - 1)];
                if (status == 0) throw new TimeoutException();
                if (status == -1) throw new HttpRequestException();
                if (status != 200) throw new HttpRequestException(null, null, (HttpStatusCode)status);
                return Task.FromResult(new ScmWebSocketTicketResult(new("fixture", Clock.GetUtcNow().AddMinutes(1)), Session));
            }
            Client = new(null!, RelayTestOptions.Create(), "fixture", (_, _) => { },
                (_, status) => F.Observe(status), (_, _) => { }, (_, _, _, _) => { },
                issueTicket: Issue, disconnected: _ => F.Observe(null), transportFactory: () => Socket, clock: Clock);
            type.GetField("_accountRealtime", PrivateInstance)!.SetValue(host, Client);
            Client.ReticketFailed += () => type.GetMethod("EndReticketGrace", PrivateInstance)!
                .Invoke(host, [new Func<bool>(() => true)]);
            Client.Start(Session);
        }

        internal async Task Close(int code = 4000)
        {
            Socket.Ack();
            await CelebrationTestClock.Until(() => F.AuthorityEvents == 2 && Clock.Waiting(TimeSpan.FromSeconds(15)));
            Socket.Close(code);
            await CelebrationTestClock.Until(() => F.AuthorityEvents == 3 && Clock.Waiting(TimeSpan.FromSeconds(2)));
        }

        internal async Task Held()
        {
            Check(await F.Display() == 2, "Lost last confirmed status");
            Check(F.Host.ReadObservedPublicationVisibility() is { Observation: null } && F.AuthorityEvents == 3,
                "Grace restored publication before ACK");
        }

        public async ValueTask DisposeAsync()
        {
            F.Dispose();
            await Client.StopCompletion;
        }
    }

    internal static async Task RenewalRecovery()
    {
        await using var r = new Renewal(503, 503, 200);
        await r.Close();
        await r.Held();
        r.Clock.Advance(TimeSpan.FromSeconds(2));
        await CelebrationTestClock.Until(() => r.Clock.Waiting(TimeSpan.FromSeconds(5)));
        await r.Held();
        r.Clock.Advance(TimeSpan.FromSeconds(5));
        await CelebrationTestClock.Until(() => r.Requests == 4 && r.Clock.Waiting(TimeSpan.FromSeconds(15)));
        await r.Held();
        r.Socket.Ack();
        await CelebrationTestClock.Until(() => r.F.AuthorityEvents == 4);
        Check(!r.Client.Reticketing && await r.F.Display() == 2 &&
            r.F.Host.ReadObservedPublicationVisibility() is { Observation: 2 }, "ACK did not recover");
    }

    internal static async Task RenewalExpiry()
    {
        await using var r = new Renewal(503);
        await r.Close();
        var requests = 2;
        foreach (var seconds in new[] { 2, 5, 10, 20, 20, 20, 20, 20 })
        {
            await r.Held();
            r.Clock.Advance(TimeSpan.FromSeconds(seconds));
            requests++;
            var next = requests switch { 3 => 5, 4 => 10, _ => 20 };
            await CelebrationTestClock.Until(() => r.Requests == requests && r.Clock.Waiting(TimeSpan.FromSeconds(next)));
        }
        r.Clock.Advance(TimeSpan.FromMilliseconds(2999));
        await r.Held();
        var events = r.F.Events;
        r.Clock.Advance(TimeSpan.FromMilliseconds(1));
        Check(await r.F.Display() is null && r.F.Events == events + 1 && r.F.AuthorityEvents == 3,
            "Expiry must notify only self at 120s");
    }

    internal static async Task RenewalRefusal(int code)
    {
        await using var r = new Renewal(code);
        await r.Close();
        Check(r.Requests == 2 && await r.F.Display() is null && !r.Client.Reticketing, "Refusal retained grace");
    }

    internal static async Task RenewalTransient()
    {
        await using var r = new Renewal(502, 0, -1, 504);
        await r.Close();
        foreach (var (delay, next) in new[] { (2, 5), (5, 10), (10, 20) })
        {
            r.Clock.Advance(TimeSpan.FromSeconds(delay));
            await CelebrationTestClock.Until(() => r.Clock.Waiting(TimeSpan.FromSeconds(next)));
            await r.Held();
        }
    }

    internal static async Task RenewalOtherClose()
    {
        await using var r = new Renewal(503);
        await r.Close(1001);
        Check(r.Requests == 1 && !r.Client.Reticketing, "Ordinary close fast retried");
        await r.Held();
        r.Clock.Advance(TimeSpan.FromSeconds(5));
        Check(await r.F.Display() is null, "Ordinary close extended grace");
    }

    internal static async Task RenewalRetire(string reason)
    {
        await using var r = new Renewal(503);
        await r.Close();
        await r.Held();
        var host = r.F.Host;
        if (reason == "invisible")
        {
            var version = (long)host.GetType().GetField("_realtimeObservationVersion", PrivateInstance)!.GetValue(host)!;
            host.CommitPresenceVisibilityReceipt(host.CurrentContext!, host.Generation, r.Session,
                new(new(3, 0, true), r.Session), version);
            Check(await r.F.Display() == 3, "Invisible did not take effect");
        }
        else if (reason == "offline")
            Check(host.StopSessionLoopsForLocalMode(host.Generation), "Failed to stop");
        else r.F.Retire(reason);
        await r.Client.StopCompletion;
        Check(!r.Client.Reticketing && r.Clock.NextDelay() is null, reason + " retained timer");
        r.Clock.Advance(TimeSpan.FromMinutes(3));
        Check(r.Requests == 2, reason + " continued retries");
    }
}
