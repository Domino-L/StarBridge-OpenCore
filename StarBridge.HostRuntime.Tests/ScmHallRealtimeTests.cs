using System.Collections.Immutable;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading.Channels;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Notifications;

internal static class ScmHallRealtimeTests
{
    private static readonly ImmutableArray<string> Frames =
    [
        """{"type":"message-subscribe","content":"{}"}""",
        """{"type":"transaction-subscribe"}""",
        """{"type":"order-list-subscribe","content":"{\"type\":\"order-list-subscribe\",\"filter\":\"market\"}"}""",
        """{"type":"order-list-subscribe","content":"{\"type\":\"order-list-subscribe\",\"filter\":\"my-orders\"}"}""",
        "ping"
    ];

    private static void Check(bool condition, string detail)
    {
        if (!condition) throw new InvalidOperationException(detail);
    }

    internal static async Task Protocol()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var attempts = 0;
        var clock = new AcceleratedClock();
        var log = new ConcurrentQueue<string>();
        var sockets = Channel.CreateUnbounded<FakeTransport>();
        var pushes = Channel.CreateUnbounded<string>();
        var connection = new ScmHallRealtimeConnection(new("wss://hall.invalid/infra/ws/realtime"), true, true,
            _ => Task.FromResult("fixture +/?" + ++attempts), () =>
            {
                var socket = new FakeTransport();
                sockets.Writer.TryWrite(socket);
                return socket;
            }, (kind, _) => pushes.Writer.TryWrite(kind), clock,
            (phase, detail) => log.Enqueue(phase + " " + detail));
        var running = connection.RunAsync(deadline.Token);
        try
        {
            for (var attempt = 1; attempt <= 2; ++attempt)
            {
                var socket = await sockets.Reader.ReadAsync(deadline.Token);
                foreach (var expected in Frames)
                    Check(await socket.Sent.Reader.ReadAsync(deadline.Token) == expected, "Unexpected SCM wire frame");
                Check(socket.Address?.PathAndQuery == "/infra/ws/realtime?ticket=fixture%20%2B%2F%3F" + attempt,
                    "Each connection has a fresh escaped ticket");
                Check(await pushes.Reader.ReadAsync(deadline.Token) == "connected", "Each connection announces itself");
                socket.Inbound.Writer.TryWrite("pong");
                socket.Inbound.Writer.TryWrite("not JSON");
                socket.Inbound.Writer.TryWrite("""{"type":"device-force-logout","content":{}}""");
                socket.Inbound.Writer.TryWrite("""{"type":"unread-count-update","content":"{\"total\":1,\"byType\":{}}"}""");
                socket.Inbound.Writer.TryWrite("""{"type":"transaction-subscribe-confirm","content":"{\"success\":true}"}""");
                Check(await pushes.Reader.ReadAsync(deadline.Token) == "unread-count-update", "String content is accepted");
                Check(await pushes.Reader.ReadAsync(deadline.Token) == "transaction-subscribe-confirm", "Confirmation is accepted");
                Check(await socket.Sent.Reader.ReadAsync(deadline.Token) == "ping", "Heartbeat repeats without resubscribing");
                if (attempt == 1)
                {
                    // A business frame refreshes the silence clock but cannot acknowledge a ping.
                    socket.Inbound.Writer.TryWrite("""{"type":"new-message","content":{"id":1}}""");
                    Check(await pushes.Reader.ReadAsync(deadline.Token) == "new-message", "Object content is accepted");
                    Check(await pushes.Reader.ReadAsync(deadline.Token) == "disconnected", "Missing pong disconnects");
                    Check(socket.Disposed, "Old socket is disposed before its replacement");
                }
                else
                {
                    clock.Advance(TimeSpan.FromSeconds(61));
                    Check(await pushes.Reader.ReadAsync(deadline.Token) == "disconnected",
                        "The independent silence limit retires an idle socket");
                    var live = await sockets.Reader.ReadAsync(deadline.Token);
                    foreach (var expected in Frames)
                        Check(await live.Sent.Reader.ReadAsync(deadline.Token) == expected, "The silence timeout reconnects in protocol order");
                    deadline.Cancel();
                    await running;
                    Check(live.Disposed, "Account cancellation closes the socket");
                }
            }
            Check(log.Any(line => line.StartsWith("heartbeat-timeout")) &&
                  log.Any(line => line.StartsWith("silence-timeout")), "Both idle checks fire");
            Check(log.All(line => !line.Contains("fixture") && !line.Contains("not JSON") &&
                  !line.Contains("new-message") && !line.Contains("ticket=")), "Diagnostics omit addresses and data");
            Check(clock.Delays.Any(delay => delay.TotalSeconds is > 10 and <= 20) &&
                  clock.Delays.Contains(TimeSpan.FromSeconds(10)) &&
                  clock.Delays.Contains(TimeSpan.FromSeconds(2)), "Heartbeat and reconnect use protocol timing");
        }
        finally
        {
            deadline.Cancel();
            await running;
        }
    }

    internal static async Task TicketFailures()
    {
        foreach (var status in new[] { HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden })
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            using var invoker = new HttpMessageInvoker(new HandshakeHandler(status));
            var attempts = 0;
            var clock = new AcceleratedClock(400);
            var log = new ConcurrentQueue<string>();
            var fixture = new ScmHallRealtimeConnection(new("wss://hall.invalid/infra/ws/realtime"), true, true,
                _ => Task.FromResult("fixture"), () =>
                {
                    if (++attempts == 2) timeout.Cancel();
                    return new ClientWebSocketChatTransport(hall: true, hallInvoker: invoker);
                }, (_, _) => { }, clock, (phase, detail) => log.Enqueue(phase + " " + detail));
            await fixture.RunAsync(timeout.Token);
            Check(attempts == 2 && clock.Delays.Contains(ScmHallRealtimeConnection.RefusalFirst) &&
                  !clock.Delays.Contains(TimeSpan.FromSeconds(2)), "An HTTP handshake refusal waits the slow refusal delay, then retries");
            Check(log.Any(line => line == $"authorization-required reason={(status == HttpStatusCode.Unauthorized ? "sign_in_required" : "forbidden")} status={(int)status} retryMinutes=5"),
                "The refusal diagnostic names the reason and HTTP status");
        }
        foreach (var refusal in new[] { "marketplace.sign_in_required", "marketplace.forbidden" })
        {
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            var attempts = 0;
            var clock = new AcceleratedClock(10000);
            var connection = new ScmHallRealtimeConnection(new("wss://hall.invalid/infra/ws/realtime"), true, false,
                _ =>
                {
                    if (++attempts <= 10) throw new HttpRequestException();
                    if (attempts == 12) { deadline.Cancel(); throw new OperationCanceledException(deadline.Token); }
                    throw new AccountBridgeHostException(refusal);
                },
                () => throw new InvalidOperationException("A failed ticket must not dial a socket"), (_, _) => { }, clock);
            await connection.RunAsync(deadline.Token);
            Check(attempts == 12, "An authorization refusal no longer ends the run: it is retried");
            var expected = new[] { 2d, 3, 4.5, 6.75, 10.125, 15.1875, 22.78125, 30, 30, 30, 300 };
            // The connection schedules whole milliseconds; compare within one millisecond.
            var delays = clock.Delays.Where(delay => delay != TimeSpan.FromSeconds(10)).ToArray();
            Check(delays.Length == expected.Length && delays.Zip(expected)
                  .All(pair => Math.Abs(pair.First.TotalMilliseconds - pair.Second * 1000) < 1),
                "Ticket failures follow the capped backoff; the refusal then waits five minutes");
        }
    }

    // User feedback 11-23: a refused hall ticket used to stop pushes for the whole run.
    internal static async Task RefusalBackoff()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var clock = new AcceleratedClock(10000);
        var log = new ConcurrentQueue<string>();
        var kinds = new ConcurrentQueue<string>();
        var sockets = Channel.CreateUnbounded<FakeTransport>();
        var attempts = 0;
        var connection = new ScmHallRealtimeConnection(new("wss://hall.invalid/infra/ws/realtime"), true, false,
            _ => ++attempts switch
            {
                1 => throw new AccountBridgeHostException("marketplace.forbidden", httpStatus: HttpStatusCode.Forbidden),
                2 => throw new AccountBridgeHostException("marketplace.sign_in_required", httpStatus: HttpStatusCode.OK),
                3 => throw new AccountBridgeHostException("marketplace.reauthorize_required"),
                4 or 5 or 7 => throw new AccountBridgeHostException("marketplace.forbidden", httpStatus: HttpStatusCode.Forbidden),
                _ => Task.FromResult("secret-ticket-value"),
            },
            () =>
            {
                var socket = new FakeTransport();
                sockets.Writer.TryWrite(socket);
                return socket;
            }, (kind, _) => kinds.Enqueue(kind), clock, (phase, detail) => log.Enqueue(phase + " " + detail));
        var running = connection.RunAsync(deadline.Token);
        try
        {
            var first = await sockets.Reader.ReadAsync(deadline.Token);
            first.Inbound.Writer.TryComplete();
            await sockets.Reader.ReadAsync(deadline.Token);
        }
        finally
        {
            deadline.Cancel();
            await running;
        }
        var slow = clock.Delays.Where(delay => delay >= TimeSpan.FromMinutes(1)).Select(delay => delay.TotalMinutes).ToArray();
        Check(slow.SequenceEqual([5d, 10, 20, 30, 30, 5]), "Refusals back off 5, 10, 20, then 30 minutes at most; a connection resets it to 5");
        Check(clock.Delays.Contains(TimeSpan.FromSeconds(2)), "Once connected, the slow backoff stops: a drop reconnects at the normal pace");
        Check(kinds.Count(kind => kind == "authorization-required") == 6 && kinds.Count(kind => kind == "connected") == 2,
            "Each refusal marks pushes unavailable; the connection clears it");
        var refusals = log.Where(line => line.StartsWith("authorization-required")).ToArray();
        Check(refusals.SequenceEqual([
            "authorization-required reason=forbidden status=403 retryMinutes=5",
            "authorization-required reason=sign_in_required status=200 retryMinutes=10",
            "authorization-required reason=reauthorize_required retryMinutes=20",
            "authorization-required reason=forbidden status=403 retryMinutes=30",
            "authorization-required reason=forbidden status=403 retryMinutes=30",
            "authorization-required reason=forbidden status=403 retryMinutes=5"]), "Each refusal names its reason and status");
        Check(log.All(line => !line.Contains("secret-ticket-value") && !line.Contains("ticket=") && !line.Contains("Bearer")),
            "Diagnostics never carry the ticket or a token");
    }

    internal static Task Projection()
    {
        using var created = JsonDocument.Parse("""
            {"event":"created","transactionNumber":"T-21","orderNumber":"O-22","actorRole":"seller",
            "transactionStatus":1,"deliveryStatus":0,"snapshot":{"creatorType":1,"itemsName":"Item","number":2,"amount":5,
            "tradinger":{"userName":"Exact Name","userId":985983,"userMobile":"private-mobile",
            "contact":"private-contact","email":"private-email","userAvatar":"https://untrusted.invalid/face.png"}}}
            """);
        var result = JsonSerializer.Serialize(ScmHallProjection.Trade(created.RootElement));
        Check(result.Contains("Exact Name") && result.Contains("T-21"), "SCM display name and trade number survive");
        foreach (var forbidden in new[] { "985983", "userId", "userMobile", "private-", "untrusted.invalid" })
            Check(!result.Contains(forbidden), "Private and non-RSI data stay inside Host");
        using var invalid = JsonDocument.Parse("""{"orderNumber":"O-1","tradeTime":[0,1,0,1,0,1,{"contact":"private-value"}]}""");
        var quote = JsonSerializer.Serialize(StarBridge.HostRuntime.Marketplace.ScmMarketplaceReader.Quote(invalid.RootElement, null));
        Check(!quote.Contains("tradeTime") && !quote.Contains("private-value"), "Invalid weekday data stays inside Host");
        using var valid = JsonDocument.Parse("""{"orderNumber":"O-1","tradeTime":"[0, 1, 0, 1, 0, 1, 1]"}""");
        var days = (Dictionary<string, object?>)StarBridge.HostRuntime.Marketplace.ScmMarketplaceReader.Quote(valid.RootElement, null);
        Check(Equals(days["tradeTime"], "[0,1,0,1,0,1,1]"), "Valid weekday data is canonically encoded");
        using var marketAck = JsonDocument.Parse("""{"scope":"market","event":"subscribe-confirm","data":{"filter":"market","success":true}}""");
        using var selfAck = JsonDocument.Parse("""{"scope":"self","event":"subscribe-confirm","data":{"filter":"my-orders","success":true}}""");
        using var failed = JsonDocument.Parse("""{"scope":"self","event":"subscribe-confirm","data":{"filter":"my-orders","success":false}}""");
        using var mismatched = JsonDocument.Parse("""{"scope":"market","event":"subscribe-confirm","data":{"filter":"my-orders","success":true}}""");
        Check(ScmHallProjection.OrderConfirmation("order-market-event", marketAck.RootElement) == "market" &&
            ScmHallProjection.OrderConfirmation("order-self-event", selfAck.RootElement) == "self" &&
            ScmHallProjection.OrderConfirmation("order-market-event", mismatched.RootElement) is null &&
            ScmHallProjection.OrderConfirmation("order-self-event", failed.RootElement) is null,
            "Each order confirmation only enables its own subscription");
        return Task.CompletedTask;
    }

    internal static async Task HostInbox()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        using var handler = new TicketHandler();
        var endpoint = new Uri("https://hall.invalid/");
        var options = new ScmOAuthOptions("fixture", endpoint, endpoint, endpoint, "fixture", "fixture", "", "/callback");
        var socket = new FakeTransport();
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new FixtureVault(), options)
        {
            HallRealtimeTransport = () => socket,
        };
        var root = Directory.CreateTempSubdirectory("starbridge-hall-fixture-");
        try
        {
            var session = new ScmOAuthSession("fixture", "fixture", "Fixture", "synthetic-only",
                DateTimeOffset.UtcNow.AddHours(1), ["profile.read"]);
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(root.FullName), "fixture",
                () => null, initialSession: session);
            var notices = Channel.CreateUnbounded<TradeNotificationEvent>();
            var health = Channel.CreateUnbounded<bool>();
            host.MarketplaceNoticePushed += (_, _, notice) => notices.Writer.TryWrite(notice);
            host.HallRealtimeChanged += (_, _) => health.Writer.TryWrite(host.HallInboxConnection > 0);
            await host.GetCurrentAsync(deadline.Token);
            Check(await socket.Sent.Reader.ReadAsync(deadline.Token) == Frames[0] &&
                await socket.Sent.Reader.ReadAsync(deadline.Token) == "ping",
                "Profile-only accounts subscribe only to station messages");
            Check(!socket.Sent.Reader.TryRead(out _) && host.HallInboxConnection == 0, "The connection alone is not ready");
            socket.Inbound.Writer.TryWrite("pong");
            socket.Inbound.Writer.TryWrite("""{"type":"unread-count-update","content":{"total":1,"byType":{"1":1}}}""");
            while (!await health.Reader.ReadAsync(deadline.Token)) { }
            Check(host.HallInboxConnection > 0 && !host.InboxPushHealthy, "The valid unread update establishes inbox health");
            const string noticeFrame = """{"type":"new-message","content":{"id":91,"type":1,"subType":4,"isRead":false}}""";
            socket.Inbound.Writer.TryWrite(noticeFrame);
            socket.Inbound.Writer.TryWrite(noticeFrame);
            var observer = new TradeNotificationObserver(TimeProvider.System);
            var first = await notices.Reader.ReadAsync(deadline.Token);
            var repeat = await notices.Reader.ReadAsync(deadline.Token);
            Check(observer.Observe(host.CurrentContext!, host.Generation, first) is not null &&
                observer.Observe(host.CurrentContext!, host.Generation, repeat) is null,
                "Repeated push and pull observations share the Windows notice dedup key");
            while (health.Reader.TryRead(out _)) { }
            socket.Inbound.Writer.TryComplete();
            while (await health.Reader.ReadAsync(deadline.Token)) { }
            Check(host.HallInboxConnection == 0, "Disconnect immediately disables the inbox push cache");
        }
        finally { root.Delete(recursive: true); }
    }

    private sealed class HandshakeHandler(HttpStatusCode status) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(new HttpResponseMessage(status)
            {
                Version = HttpVersion.Version11,
                RequestMessage = request,
                Content = new StringContent("fixture handshake refusal")
            });
    }

    private sealed class TicketHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri?.AbsolutePath != "/app-api/member/websocket/ticket")
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Forbidden));
            Check(request.Method == HttpMethod.Post, "Hall ticket is a POST");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new StringContent("""{"code":0,"data":"fixture-ticket"}""", null, "application/json") });
        }
    }

    private sealed class FixtureVault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string value) => throw new InvalidOperationException("No writes in fixture");
        public void DeleteRefreshToken(string key) { }
    }

    internal sealed class FakeTransport : IScmChatTransport
    {
        internal Channel<string> Sent { get; } = Channel.CreateUnbounded<string>();
        internal Channel<string> Inbound { get; } = Channel.CreateUnbounded<string>();
        internal Uri? Address { get; private set; }
        internal bool Disposed { get; private set; }
        public Task ConnectAsync(Uri endpoint, CancellationToken token)
        {
            Address = endpoint;
            return Task.CompletedTask;
        }
        public Task SendAsync(string text, CancellationToken token)
        {
            Check(Frames.Contains(text, StringComparer.Ordinal), "Unexpected message on SCM hall channel");
            return Sent.Writer.WriteAsync(text, token).AsTask();
        }
        public async Task<string?> ReceiveAsync(CancellationToken token) =>
            await Inbound.Reader.WaitToReadAsync(token) ? await Inbound.Reader.ReadAsync(token) : null;
        public ValueTask DisposeAsync()
        {
            Disposed = true;
            return ValueTask.CompletedTask;
        }
    }

    private sealed class AcceleratedClock(int factor = 40) : TimeProvider
    {
        private readonly long _origin = System.GetTimestamp();
        private long _offset;
        internal ConcurrentQueue<TimeSpan> Delays { get; } = new();
        public override long TimestampFrequency => System.TimestampFrequency;
        public override long GetTimestamp() => (System.GetTimestamp() - _origin) * factor + Interlocked.Read(ref _offset);
        internal void Advance(TimeSpan time) =>
            Interlocked.Add(ref _offset, (long)(time.TotalSeconds * TimestampFrequency));
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            Delays.Enqueue(dueTime);
            return System.CreateTimer(callback, state, Scale(dueTime), Scale(period));
        }
        private TimeSpan Scale(TimeSpan value) =>
            value == Timeout.InfiniteTimeSpan ? value : TimeSpan.FromTicks(value.Ticks / factor);
    }
}
