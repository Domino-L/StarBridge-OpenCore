using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Collections.Concurrent;
using System.Threading.Channels;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;
using static DirectMessageGatewayRecoveryTests;
using LegacyFriends = StarBridge.HostRuntime.Tests.Legacy073.Friends.FriendsReader;
using LegacyRealtime = StarBridge.HostRuntime.Tests.Legacy073.Realtime.RelayRealtimeClient;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static Task LegacyRealtimeWaitMatches073WithActivitiesOpenAsync() => CompareLegacyWaitAsync("open");
    private static Task LegacyRealtimeWaitMatches073WithActivitiesClosedAsync() => CompareLegacyWaitAsync("closed");
    private static Task LegacyRealtimeWaitMatches073WithoutActivityCallbackAsync() => CompareLegacyWaitAsync("no-callback");

    private sealed record WaitObservation(JsonElement? Payload, string? Error, bool Retryable);
    private sealed record TimedWait(WaitObservation Result, TimeSpan Elapsed);

    private static async Task<TimedWait> TimeWaitAsync(Func<Task<WaitObservation>> wait)
    {
        var start = Stopwatch.GetTimestamp();
        return new(await wait(), Stopwatch.GetElapsedTime(start));
    }

    private static async Task CompareLegacyWaitAsync(string mode)
    {
        using var relay = new ActivityHandshakeFixture();
        var fixture = relay.HostFixture;
        if (mode != "no-callback")
        {
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
            var scopeRef = await fixture.OpenAsync();
            fixture.Wire.Reply = _ => mode == "closed"
                ? Response(null, HttpStatusCode.ServiceUnavailable) : Response(PollActivityRead(false));
            var page = await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef });
            if (mode == "closed") Error(page, "activities.unavailable");
            else Ok(page);
        }

        var token = relay.Token;
        var actualPaths = new ConcurrentQueue<string>();
        var referencePaths = new ConcurrentQueue<string>();
        var fallbackStatus = HttpStatusCode.OK;
        string? invalidReply = null;
        HttpResponseMessage Fallback(HttpRequestMessage request, ConcurrentQueue<string> paths)
        {
            Check(request.Method == HttpMethod.Get, "both versions use GET for legacy fallback");
            paths.Enqueue(request.RequestUri!.PathAndQuery);
            if (invalidReply is not null) return new(HttpStatusCode.OK)
            {
                Content = new StringContent(invalidReply, System.Text.Encoding.UTF8, "application/json")
            };
            return fallbackStatus == HttpStatusCode.OK
                ? Response(new { instanceId = new string('d', 32), version = 7, presenceEvents = true })
                : Response(null, fallbackStatus);
        }
        relay.SocialFallback = request => Fallback(request, actualPaths);
        using var reference = new LegacyWaitFixture(request => Fallback(request, referencePaths));

        async Task<WaitObservation> CurrentAsync(bool community, string instance, long version)
        {
            var body = new { schemaVersion = 1, instance, version };
            if (mode == "no-callback")
                return await ObserveDirectAsync(() => relay.Friends.WaitActivityAsync(FixtureBearer,
                    JsonSerializer.SerializeToElement(body, Json), token, community));
            var reply = await fixture.DispatchAsync(community ? "communities.wait" : "social.wait", body);
            return reply.Status == BridgeResponseStatuses.Ok ? new(reply.Payload, null, false) :
                new(null, reply.Error?.Code, reply.Error?.Retryable == true);
        }

        static async Task<WaitObservation> ObserveDirectAsync(Func<Task<object>> wait)
        {
            try { return new(JsonSerializer.SerializeToElement(await wait(), Json), null, false); }
            catch (AccountBridgeHostException error) { return new(null, error.Code, error.Retryable); }
        }

        (Task<TimedWait> Actual, Task<TimedWait> Reference) Start(bool community,
            string instance = "", string baselineInstance = "", long version = -1) =>
            (TimeWaitAsync(() => CurrentAsync(community, instance, version)),
             TimeWaitAsync(() => ObserveDirectAsync(() => reference.Friends.WaitActivityAsync(FixtureBearer,
                 JsonSerializer.SerializeToElement(new { schemaVersion = 1, instance = baselineInstance, version }, Json), token, community))));

        async Task<(JsonElement? Actual, JsonElement? Reference)> CompareAsync(
            (Task<TimedWait> Actual, Task<TimedWait> Reference) pair, string? onlyHttpPath = null,
            bool heartbeat = false, bool pushed = false)
        {
            await Task.WhenAll(pair.Actual, pair.Reference).WaitAsync(token);
            var actual = await pair.Actual;
            var baseline = await pair.Reference;
            Check(actual.Result.Error == baseline.Result.Error && actual.Result.Retryable == baseline.Result.Retryable,
                mode + " preserves the legacy wait error and retryability");
            var a = actual.Result.Payload;
            var b = baseline.Result.Payload;
            Check(a.HasValue == b.HasValue, mode + " preserves whether the wait returns a projection");
            if (a is { } projection && b is { } expected)
            {
                var left = JsonNode.Parse(projection.GetRawText())!.AsObject();
                var right = JsonNode.Parse(expected.GetRawText())!.AsObject();
                if (pushed)
                {
                    Check(Guid.TryParseExact(left["instance"]!.GetValue<string>(), "N", out _) &&
                        Guid.TryParseExact(right["instance"]!.GetValue<string>(), "N", out _),
                        "each realtime client returns its own local instance cursor");
                    left.Remove("instance");
                    right.Remove("instance");
                }
                Check(JsonNode.DeepEquals(left, right), mode + " preserves the legacy wait projection and cursor");
            }
            Check((actual.Elapsed - baseline.Elapsed).Duration() < TimeSpan.FromSeconds(2),
                mode + " preserves the wait duration");
            if (heartbeat)
                Check(actual.Elapsed >= TimeSpan.FromSeconds(7.5) && baseline.Elapsed >= TimeSpan.FromSeconds(7.5),
                    mode + " still waits for the eight-second push heartbeat");
            string[] expectedPaths = onlyHttpPath is null ? [] : [onlyHttpPath];
            Check(actualPaths.ToArray().SequenceEqual(expectedPaths) && referencePaths.ToArray().SequenceEqual(expectedPaths),
                mode + " selects the same push or HTTP path");
            actualPaths.Clear();
            referencePaths.Clear();
            return (a, b);
        }

        const string socialPath = "/api/social/activity?instance=&after=-1&waitSeconds=8";
        const string communityPath = "/api/fleets/activity?instance=&after=-1&waitSeconds=8";
        await CompareAsync(Start(true), communityPath); // First presence-capability read.
        await CompareAsync(Start(false), socialPath); // Starts the socket while still polling.
        using var socket = await relay.ConnectAsync(startFromHost: false);
        using var baselineSocket = await reference.ConnectAsync(token);
        foreach (var invalid in new[]
        {
            """{"instanceId":"dddddddddddddddddddddddddddddddd","version":7,"version":8}""",
            """{"instanceId":"invalid","version":7}""",
            """{"instanceId":"dddddddddddddddddddddddddddddddd","version":-1}"""
        })
        {
            invalidReply = invalid;
            var pair = Start(false);
            await CompareAsync(pair, socialPath);
            Check((await pair.Reference).Result.Error == "friends.data_invalid", "0.7.3 rejects the successful but invalid HTTP body");
        }
        invalidReply = null;
        foreach (var status in new[] { HttpStatusCode.Unauthorized, HttpStatusCode.ServiceUnavailable })
        {
            fallbackStatus = status;
            await CompareAsync(Start(false), socialPath);
            await CompareAsync(Start(true), communityPath);
        }

        // The reminder journal's commit runs under this exact gate. Hold it
        // across ready/resumed and make HTTP fail if either wait falls back.
        async Task HandshakeWithoutActivityGateAsync(WebSocket connection, WebSocket legacyConnection, string operation)
        {
            var gate = fixture.Host.ActivityRegistrationGate ?? new object();
            var acquired = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var held = Task.Run(() =>
            {
                lock (gate)
                {
                    acquired.TrySetResult();
                    release.Task.WaitAsync(token).GetAwaiter().GetResult();
                }
            }, token);
            try
            {
                await acquired.Task.WaitAsync(token);
                await Task.WhenAll(relay.HandshakeAsync(connection, operation), relay.HandshakeAsync(legacyConnection, operation));
                await relay.ReadConnectedAsync().AsTask().WaitAsync(TimeSpan.FromSeconds(4), token);
                await reference.ReadConnectedAsync(token).AsTask().WaitAsync(TimeSpan.FromSeconds(4), token);
                await CompareAsync(Start(false), pushed: true);
                await CompareAsync(Start(true), pushed: true);
            }
            finally
            {
                release.TrySetResult();
                await held;
            }
        }

        await HandshakeWithoutActivityGateAsync(socket, baselineSocket, "ready");
        var (social, oldSocial) = await CompareAsync(Start(false), pushed: true);
        var (community, oldCommunity) = await CompareAsync(Start(true), pushed: true);
        string Instance(JsonElement? value) => value!.Value.GetProperty("instance").GetString()!;
        long Version(JsonElement? value) => value!.Value.GetProperty("version").GetInt64();
        var socialInstance = Instance(social);
        var oldSocialInstance = Instance(oldSocial);
        var communityInstance = Instance(community);
        var oldCommunityInstance = Instance(oldCommunity);
        var socialVersion = Version(social);
        var communityVersion = Version(community);
        var (oldCursor, _) = await CompareAsync(Start(false, socialInstance, oldSocialInstance, 0), pushed: true);
        Check(!oldCursor!.Value.GetProperty("directMessagesOnly").GetBoolean(), "ready resets the generic social cursor");

        long sequence = 1;
        foreach (var (types, socialAdvance, communityAdvance) in new (string[], int, int)[]
        {
            (["community.future-fixture"], 0, 1),
            (["social.future-fixture"], 1, 0),
            (["activities.future-fixture"], 1, 0),
            (["activities.changed"], 1, 0),
            (["social.changed", "room.closed", "community.changed", "community.members.changed"], 1, 1),
            (["dm.message.created"], 1, 0)
        })
        {
            var friends = Start(false, socialInstance, oldSocialInstance, socialVersion);
            var communities = Start(true, communityInstance, oldCommunityInstance, communityVersion);
            await Task.Delay(TimeSpan.FromMilliseconds(100), token);
            Check(!friends.Actual.IsCompleted && !friends.Reference.IsCompleted &&
                !communities.Actual.IsCompleted && !communities.Reference.IsCompleted,
                mode + " both implementations wait with matching cursors before delivery");
            var batch = new { events = types.Select(type => new { seq = ++sequence, type }).ToArray() };
            await Task.WhenAll(Send(socket, "events", batch, token), Send(baselineSocket, "events", batch, token));
            (social, _) = await CompareAsync(friends, pushed: true);
            (community, _) = await CompareAsync(communities, pushed: true);
            socialVersion += socialAdvance;
            communityVersion += communityAdvance;
            Check(Version(social) == socialVersion && Version(community) == communityVersion &&
                Instance(social) == socialInstance && Instance(community) == communityInstance,
                mode + " advances only the domain selected by the 0.7.3 event classification");
        }

        await Task.WhenAll(socket.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", token),
            baselineSocket.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", token));
        using var resumed = await relay.ConnectAsync(startFromHost: false);
        using var baselineResumed = await reference.ConnectAsync(token);
        await CompareAsync(Start(false), socialPath);
        await CompareAsync(Start(true), communityPath);
        await HandshakeWithoutActivityGateAsync(resumed, baselineResumed, "resumed");
        (oldCursor, _) = await CompareAsync(Start(false, socialInstance, oldSocialInstance, socialVersion - 1), pushed: true);
        Check(!oldCursor!.Value.GetProperty("directMessagesOnly").GetBoolean(), "resumed resets the generic social cursor");
        var quietFriends = Start(false, socialInstance, oldSocialInstance, socialVersion);
        var quietCommunities = Start(true, communityInstance, oldCommunityInstance, communityVersion);
        (social, _) = await CompareAsync(quietFriends, heartbeat: true, pushed: true);
        (community, _) = await CompareAsync(quietCommunities, heartbeat: true, pushed: true);
        Check(Version(social) == socialVersion && Version(community) == communityVersion,
            mode + " resumed waits retain both cursors");
    }

    private sealed class LegacyWaitFixture : IDisposable
    {
        private readonly TcpListener _listener = new(IPAddress.Loopback, 0);
        private readonly WireHandler _wire = new();
        private readonly Channel<bool> _connected = Channel.CreateUnbounded<bool>();
        private readonly HttpClient _http;
        private readonly LegacyRealtime _realtime;
        internal LegacyFriends Friends { get; }

        internal LegacyWaitFixture(Func<HttpRequestMessage, HttpResponseMessage> fallback)
        {
            _listener.Start();
            var origin = new Uri($"http://127.0.0.1:{((IPEndPoint)_listener.LocalEndpoint).Port}/");
            _wire.Reply = request => request.RequestUri!.AbsolutePath == "/api/realtime/v1/ticket"
                ? Response(new { protocol = 1, ticket = "fixture", gateway = "/fixture-ws" })
                : fallback(request);
            _http = new(_wire, disposeHandler: false);
            _realtime = new(origin, _wire);
            _realtime.Diagnostic = (kind, value) => { if (kind == "state" && value == "connected") _connected.Writer.TryWrite(true); };
            Friends = new(origin, _http, _realtime);
        }

        internal ValueTask<bool> ReadConnectedAsync(CancellationToken token) => _connected.Reader.ReadAsync(token);

        internal async Task<WebSocket> ConnectAsync(CancellationToken token)
        {
            var tcp = await _listener.AcceptTcpClientAsync(token);
            try { return await Accept(tcp, token); }
            catch { tcp.Dispose(); throw; }
        }

        public void Dispose()
        {
            _realtime.Dispose();
            _listener.Dispose();
            _http.Dispose();
            _wire.Dispose();
        }
    }
}
