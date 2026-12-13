using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text.Json;
using System.Threading.Channels;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.Realtime;
using StarBridge.NativeBridge;
using static DirectMessageGatewayRecoveryTests;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string ConnectionChanged = "organizationActivities.connectionChanged";

    private static async Task ClosedActivitiesSuppressFlutterRetryAndRealtimeRefreshAsync()
    {
        using var relay = new ActivityHandshakeFixture();
        var fixture = relay.HostFixture;
        var invalidations = 0;
        var firstInvalidation = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Runtime.EventReady += frame =>
        {
            if (frame.Name != Invalidation) return;
            Interlocked.Increment(ref invalidations);
            firstInvalidation.TrySetResult();
        };
        var scopeRef = await fixture.AttachAsync();
        var page = new { schemaVersion = 1, scopeRef };
        using (var first = await relay.ConnectAsync())
        {
            await relay.HandshakeAsync(first, "ready");
            await relay.ReadConnectedAsync();
            await firstInvalidation.Task.WaitAsync(relay.Token);
            Check(invalidations == 1, "open activities have a reconnect invalidation");

            var reads = 0;
            var closed = false;
            fixture.Wire.Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                reads++;
                return closed ? Response(null, HttpStatusCode.ServiceUnavailable) : Response(PollActivityRead(false));
            };
            Ok(await fixture.DispatchAsync(Read, page));
            closed = true;
            Error(await fixture.DispatchAsync(Read, page), "activities.unavailable");
            fixture.ActivityClock.Advance(TimeSpan.FromSeconds(30));
            Error(await fixture.DispatchAsync(Read, page), "activities.unavailable");
            Check(reads == 2, "the Flutter 30-second retry sends no GET on the closed scope");

            await first.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
            using var second = await relay.ConnectAsync();
            await relay.HandshakeAsync(second, "resumed");
            await relay.ReadConnectedAsync();
            Check(invalidations == 1, "a real reconnect while activities are closed emits no activity invalidation");
            Error(await fixture.DispatchAsync(Read, page), "activities.unavailable");
            Check(reads == 2, "the existing scope still sends no GET after the real reconnect");

            var overBudgetScope = await fixture.OpenAsync(openIntent: true);
            var overBudgetPage = new { schemaVersion = 1, scopeRef = overBudgetScope };
            Error(await fixture.DispatchAsync(Read, overBudgetPage), "activities.readBudgetExceeded");
            fixture.ActivityClock.Advance(TimeSpan.FromSeconds(30));
            closed = false;
            Error(await fixture.DispatchAsync(Read, overBudgetPage), "activities.unavailable");
            Check(reads == 2, "a retry cannot spend the exhausted open intent when budget becomes available");

            // Menu hand-back and staleScope recovery each register a new scope
            // without an explicit open intent, just like the Flutter reader.
            var handedBack = await fixture.OpenAsync();
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = handedBack }), "activities.unavailable");
            Error(await fixture.DispatchAsync(Read, page), "activities.staleScope");
            var reRegistered = await fixture.OpenAsync();
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = reRegistered }), "activities.unavailable");
            Check(reads == 2, "handoff and staleScope recovery cannot spend a probe after the budget rolls over");

            var reopened = await fixture.OpenAsync(openIntent: true);
            var reopenedPage = new { schemaVersion = 1, scopeRef = reopened };
            Ok(await fixture.DispatchAsync(Read, reopenedPage));
            Ok(await fixture.DispatchAsync(Read, reopenedPage));
            Check(reads == 4, "an explicit open with a valid first page restores activity reads");
        }
    }

    private static async Task RealtimeHandshakeFinishesStartedActivityFrameAsync()
    {
        foreach (var handoff in new[] { "ready", "resumed" })
        {
            using var relay = new ActivityHandshakeFixture();
            var fixture = relay.HostFixture;
            using var initial = await relay.ConnectAsync();
            await relay.HandshakeAsync(initial, "ready");
            await relay.ReadConnectedAsync();
            var scopeRef = await fixture.OpenAsync();
            var page = new { schemaVersion = 1, scopeRef };
            fixture.Wire.Reply = _ => Response(PollActivityRead(false));
            var selected = new TaskCompletionSource<BridgeEnvelope>(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseFrame = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var atPublish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releasePublish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            fixture.Runtime.EventReady += frame =>
            {
                if (frame.Name != ConnectionChanged || frame.Payload.GetProperty("connectionGeneration").GetInt64() != 2) return;
                atPublish.TrySetResult();
                releasePublish.Task.WaitAsync(relay.Token).GetAwaiter().GetResult();
            };

            await using var pipe = await ActivityPipe.StartAsync(fixture, async (frame, _) =>
            {
                if (frame.Name != Read || frame.MessageType != BridgeMessageTypes.Response) return;
                selected.TrySetResult(frame);
                await releaseFrame.Task.WaitAsync(relay.Token);
            });
            try
            {
                await pipe.SendAsync(Read, page);
                var old = await selected.Task.WaitAsync(relay.Token);
                Check(Ok(old).GetProperty("connectionGeneration").GetInt64() == 1,
                    "the writer has already selected an activity frame from the old connection");
                await initial.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
                using var replacement = await relay.ConnectAsync();
                await relay.HandshakeAsync(replacement, handoff);
                await atPublish.Task.WaitAsync(relay.Token);
                await relay.ReadConnectedAsync();
                Check(relay.Realtime.CurrentState == RelayRealtimeClient.State.Connected,
                    "the handshake has published Connected while activity notification is paused");
                releaseFrame.TrySetResult();
                Check(Ok(await pipe.ReceiveAsync(old.CorrelationId!)).GetProperty("connectionGeneration").GetInt64() == 1,
                    "the write already in progress keeps its original connection generation");
                releasePublish.TrySetResult();
                Check(Ok(await pipe.RoundTripAsync(Read, page)).GetProperty("connectionGeneration").GetInt64() == 2,
                    "the same pipe, account and scope can read using the new connection generation");
            }
            finally
            {
                releaseFrame.TrySetResult();
                releasePublish.TrySetResult();
            }
        }
    }

    private static async Task PendingActivityRegistrationDoesNotBlockRealtimeHandshakeAsync()
    {
        using var relay = new ActivityHandshakeFixture(profileRead: false);
        var fixture = relay.HostFixture;
        var scopeRef = await fixture.OpenAsync();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var held = Task.Run(() =>
        {
            lock (fixture.Host.ActivityRegistrationGate!)
            {
                entered.TrySetResult();
                release.Task.WaitAsync(relay.Token).GetAwaiter().GetResult();
            }
        });
        try
        {
            await entered.Task.WaitAsync(relay.Token);
            using var socket = await relay.ConnectAsync();
            await relay.HandshakeAsync(socket, "ready");
            await relay.ReadConnectedAsync();
            Check(!fixture.Host.HasAttachedActivities, "the ordinary handshake completes with the cold activity gate held");
        }
        finally
        {
            release.TrySetResult();
            await held;
        }
        fixture.Wire.Reply = _ => Response(PollActivityRead(false));
        var first = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        Check(first.GetProperty("connectionGeneration").GetInt64() == 1, "first attachment uses the published handshake generation");
    }

    private sealed class ActivityHandshakeFixture : IDisposable
    {
        private readonly TcpListener _listener = new(IPAddress.Loopback, 0);
        private readonly CancellationTokenSource _lifetime = new(TimeSpan.FromSeconds(20));
        private readonly WireHandler _wire = new();
        private readonly Channel<bool> _connected = Channel.CreateUnbounded<bool>();
        private bool _started;

        internal Func<HttpRequestMessage, HttpResponseMessage>? SocialFallback { get; set; }
        internal FriendsReader Friends { get; }

        internal ActivityHandshakeFixture(bool profileRead = true)
        {
            _listener.Start();
            var origin = new Uri($"http://127.0.0.1:{((IPEndPoint)_listener.LocalEndpoint).Port}/");
            _wire.Reply = request => request.RequestUri!.AbsolutePath == "/api/realtime/v1/ticket"
                ? Response(new { protocol = 1, ticket = "fixture", gateway = "/fixture-ws" })
                : SocialFallback?.Invoke(request) ?? Response(new { instanceId = new string('b', 32), version = 0 });
            Friends = new FriendsReader(origin, _wire, realtime: true);
            Realtime = Friends.RealtimeClient!;
            Realtime.Diagnostic = (kind, value) => { if (kind == "state" && value == "connected") _connected.Writer.TryWrite(true); };
            HostFixture = new(profileRead: profileRead, friends: Friends);
        }

        internal Fixture HostFixture { get; }
        internal RelayRealtimeClient Realtime { get; }
        internal CancellationToken Token => _lifetime.Token;
        internal ValueTask<bool> ReadConnectedAsync() => _connected.Reader.ReadAsync(Token);

        internal async Task<WebSocket> ConnectAsync(bool startFromHost = true)
        {
            if (!_started)
            {
                _started = true;
                if (startFromHost)
                    Ok(await HostFixture.DispatchAsync("social.wait", new { schemaVersion = 1, instance = "", version = -1 }));
            }
            var tcp = await _listener.AcceptTcpClientAsync(Token);
            try { return await Accept(tcp, Token); }
            catch { tcp.Dispose(); throw; }
        }

        internal async Task HandshakeAsync(WebSocket socket, string operation)
        {
            await Send(socket, "hello", new { heartbeatIntervalMs = 5000 }, Token);
            var buffer = new byte[4096];
            var command = await socket.ReceiveAsync(buffer.AsMemory(), Token);
            Check(command is { EndOfMessage: true, MessageType: WebSocketMessageType.Text }, "expected a handshake command");
            using var json = JsonDocument.Parse(buffer.AsMemory(0, command.Count));
            if (operation == "resumed")
                Check(json.RootElement.GetProperty("op").ValueEquals("resume"), "resume uses the previous socket cursor");
            await Send(socket, operation, new { instance = "fixture-instance", latestSeq = 1 }, Token);
        }

        public void Dispose()
        {
            _lifetime.Cancel();
            try { HostFixture.Dispose(); }
            finally
            {
                _listener.Dispose();
                _wire.Dispose();
                _lifetime.Dispose();
            }
        }
    }
}
