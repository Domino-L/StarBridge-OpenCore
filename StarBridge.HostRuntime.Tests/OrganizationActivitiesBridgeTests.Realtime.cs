using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text.Json;
using System.Threading.Channels;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;
using static DirectMessageGatewayRecoveryTests;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task RealtimeConnectionPreservesLegacyCursorsAndInvalidatesScopeAsync()
    {
        using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var token = lifetime.Token;
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var origin = new Uri($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/");
        using var wire = new WireHandler();
        var tickets = 0;
        var fallbacks = 0;
        wire.Reply = request =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/realtime/v1/ticket")
            {
                Interlocked.Increment(ref tickets);
                return Response(new { protocol = 1, ticket = "fixture", gateway = "/fixture-ws" });
            }
            Check(request.RequestUri.AbsolutePath == "/api/social/activity", "expected the initial legacy HTTP wait");
            Interlocked.Increment(ref fallbacks);
            return Response(new { instanceId = new string('b', 32), version = 0 });
        };
        var friends = new FriendsReader(origin, wire, realtime: true);
        using var fixture = new Fixture(friends: friends);
        var realtime = friends.RealtimeClient!;
        var scopeRef = await fixture.AttachAsync();
        var generation = fixture.Host.Generation;
        var invalidations = Channel.CreateUnbounded<BridgeEnvelope>();
        var connected = Channel.CreateUnbounded<bool>();
        var hints = Channel.CreateUnbounded<string>();
        fixture.Runtime.EventReady += frame => { if (frame.Name == Invalidation) invalidations.Writer.TryWrite(frame); };
        realtime.Diagnostic = (kind, value) => { if (kind == "state" && value == "connected") connected.Writer.TryWrite(true); };
        realtime.EventReceived += (type, _) => hints.Writer.TryWrite(type);
        async Task<JsonElement> CommandAsync(WebSocket socket)
        {
            var buffer = new byte[4096];
            var message = await socket.ReceiveAsync(buffer.AsMemory(), token);
            Check(message is { EndOfMessage: true, MessageType: WebSocketMessageType.Text }, "expected a complete handshake command");
            using var json = JsonDocument.Parse(buffer.AsMemory(0, message.Count));
            return json.RootElement.Clone();
        }
        async Task<BridgeEnvelope> InvalidationAsync()
        {
            await connected.Reader.ReadAsync(token);
            return await invalidations.Reader.ReadAsync(token);
        }
        void CheckScope(BridgeEnvelope frame) => Check(frame.SessionGeneration == generation &&
            frame.Payload.GetProperty("scopeRef").GetString() == scopeRef, "handshake invalidates the registered scope and generation");
        async Task<JsonElement> SocialAsync(string instance = "", long version = -1) => Ok(await fixture.DispatchAsync(
            "social.wait", new { schemaVersion = 1, instance, version }).WaitAsync(token));

        // Enter via the real account wait, which binds the callback for this account before starting its socket.
        await SocialAsync();
        Check(fallbacks == 1, "connecting uses the baseline HTTP wait");
        const string gatewayInstance = "fixture-instance";
        string cursorInstance;
        long socialVersion, communityVersion, lastSeq;
        using (var first = await listener.AcceptTcpClientAsync(token))
        using (var socket = await Accept(first, token))
        {
            await Send(socket, "hello", new { heartbeatIntervalMs = 5000 }, token);
            Check((await CommandAsync(socket)).GetProperty("op").GetString() == "identify" &&
                !invalidations.Reader.TryRead(out _), "hello does not invalidate");
            await Send(socket, "ready", new { instance = gatewayInstance, latestSeq = 10 }, token);
            CheckScope(await InvalidationAsync());
            var initial = await SocialAsync();
            cursorInstance = initial.GetProperty("instance").GetString()!;
            socialVersion = initial.GetProperty("version").GetInt64();
            var community = await realtime.TryWaitAsync(FixtureBearer, true, "", -1, TimeSpan.Zero, token);
            communityVersion = community!.Value.Version;
            var roomClosedWait = realtime.TryWaitAsync(FixtureBearer, false, cursorInstance, socialVersion, TimeSpan.FromSeconds(8), token);
            Check(!roomClosedWait.IsCompleted, "room.closed has a pending social waiter before delivery");
            await Send(socket, "events", new { events = new[] { new { seq = 11, type = "room.closed", data = new { } } } }, token);
            var closed = await roomClosedWait.WaitAsync(TimeSpan.FromSeconds(4), token);
            Check(closed == (cursorInstance, socialVersion + 1), "a room.closed-only batch wakes the waiter and advances the social cursor");
            Check(await hints.Reader.ReadAsync(token).AsTask().WaitAsync(TimeSpan.FromSeconds(4), token) == "room.closed" &&
                !hints.Reader.TryRead(out _), "a room.closed-only batch dispatches exactly one hint");
            socialVersion++;
            var socialWait = SocialAsync(cursorInstance, socialVersion);
            var communityWait = realtime.TryWaitAsync(FixtureBearer, true, cursorInstance, communityVersion, TimeSpan.FromSeconds(8), token);
            string[] known = ["room.members.changed", "room.applications.changed", "room.message.created", "notifications.changed",
                "social.changed", "community.changed", "community.members.changed", "session.replaced", "dm.message.created"];
            var types = known.Append("activities.changed").ToArray();
            var events = types.Select((type, i) => new { seq = 12 + i, type, data = new { } }).ToArray();
            lastSeq = events[^1].seq;
            await Send(socket, "events", new { events }, token);
            foreach (var type in types)
                Check(await hints.Reader.ReadAsync(token) == type, "legacy dispatch order is preserved");
            var changed = await socialWait;
            Check(changed.GetProperty("version").GetInt64() == socialVersion + 2 &&
                !changed.GetProperty("directMessagesOnly").GetBoolean() && !changed.GetProperty("directMessagesPushHealthy").GetBoolean(),
                "one generic refresh and one legacy DM directory hint advance the social cursor");
            socialVersion += 2;
            Check((await communityWait.WaitAsync(token))?.Version == ++communityVersion, "the community batch advances its cursor once");
            Check(!hints.Reader.TryRead(out _) && !invalidations.Reader.TryRead(out _), "the unnegotiated event emits only the legacy hint");
            await socket.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", token);
        }

        using (var second = await listener.AcceptTcpClientAsync(token))
        using (var socket = await Accept(second, token))
        {
            await Send(socket, "hello", new { heartbeatIntervalMs = 5000 }, token);
            var command = await CommandAsync(socket);
            Check(command.GetProperty("op").GetString() == "resume" &&
                command.GetProperty("d").GetProperty("instance").GetString() == gatewayInstance &&
                command.GetProperty("d").GetProperty("afterSeq").GetInt64() == lastSeq, "resume includes the activity event sequence");
            await Send(socket, "resumed", new { }, token);
            CheckScope(await InvalidationAsync());
            var resumed = await SocialAsync();
            Check(resumed.GetProperty("version").GetInt64() == socialVersion && resumed.GetProperty("instance").GetString() == cursorInstance &&
                (await realtime.TryWaitAsync(FixtureBearer, true, "", -1, TimeSpan.Zero, token))?.Version == communityVersion,
                "resume preserves both local refresh cursors");
            await Send(socket, "events", new { events = new[] {
                new { seq = lastSeq, type = "room.members.changed" }, new { seq = lastSeq + 1, type = "notifications.changed" }
            } }, token);
            Check(await hints.Reader.ReadAsync(token) == "notifications.changed", "replayed event is skipped and inbox hint still dispatches");
            Check((await SocialAsync()).GetProperty("version").GetInt64() == socialVersion + 1, "inbox hint alone advances the social cursor");
            Ok(await fixture.DispatchAsync(Scope, new { schemaVersion = 1, scopeRef }));
            await socket.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", token);
        }

        using var third = await listener.AcceptTcpClientAsync(token);
        using var finalSocket = await Accept(third, token);
        await Send(finalSocket, "hello", new { heartbeatIntervalMs = 5000 }, token);
        _ = await CommandAsync(finalSocket);
        await Send(finalSocket, "resumed", new { }, token);
        await connected.Reader.ReadAsync(token);
        Check(!invalidations.Reader.TryRead(out _) && tickets == 3 && fallbacks == 1, "the real reconnect no longer invalidates a closed scope");
    }
}
