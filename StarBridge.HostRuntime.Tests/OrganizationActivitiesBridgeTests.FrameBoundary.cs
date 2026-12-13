using System.IO.Pipes;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    internal static async Task OversizedActivityWriteRefreshKeepsPipeOpenAsync()
    {
        var ballot = PollIntents().Single(intent => intent.Name == "poll-first-ballot");
        var signup = EventIntents().Single(intent => intent.Action == "signup");
        foreach (var (method, path, command, isEvent) in new[]
        {
            (ballot.Method, PollPath + ballot.Action, ballot.Command, false),
            (signup.Method, EventPath + signup.Action, signup.Command, true)
        })
        {
            using var fixture = new Fixture(profileRead: false);
            await using var pipe = await ActivityPipe.StartAsync(fixture);
            var scope = Ok(await pipe.RoundTripAsync(Scope,
                new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode }));
            var scopeRef = scope.GetProperty("scopeRef").GetString();
            var upstream = JsonSerializer.SerializeToNode(PollActivityRead(hasVoted: true, history: true), Json)!.AsObject();
            var organization = upstream["organizations"]![0]!.AsObject();
            var poll = organization["polls"]![0]!.AsObject();
            poll["title"] = "Fixture poll";
            if (isEvent)
            {
                upstream["features"] = new JsonArray(JsonValue.Create("events"));
                organization["events"] = JsonSerializer.SerializeToNode(new[] { EventRow(PollTime.AddDays(1), "GOING") }, Json);
            }

            var operationId = "";
            int writes = 0, reads = 0;
            fixture.Wire.Reply = request =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    reads++;
                    return Response(upstream);
                }
                ExpectRequest(request, HttpMethod.Post, path);
                writes++;
                return Response(isEvent ? EventReceipt(operationId, "signup") : PollReceipt(operationId, "ballot"));
            };

            // Scope registration is pending until the first authorized read attaches the module.
            Ok(await pipe.RoundTripAsync(Read, new { schemaVersion = 1, scopeRef }));
            Check(fixture.Host.HasAttachedActivities && reads == 1 && writes == 0,
                "one initial read attaches the activity module before any writes");
            reads = 0;

            async Task<BridgeEnvelope> WriteAsync(int attempt)
            {
                operationId = $"frame-write-{attempt}";
                fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
                var response = await pipe.RoundTripAsync(method, new { schemaVersion = 1, scopeRef, operationId, command });
                var payload = Ok(response);
                var receipt = payload.GetProperty("receipt");
                Check(receipt.GetProperty("operationId").ValueEquals(operationId), "the confirmed receipt keeps its operation ID");
                if (isEvent)
                    Check(payload.GetProperty("eventId").ValueEquals(EventId) &&
                        payload.GetProperty("operationId").ValueEquals(operationId) &&
                        payload.GetProperty("eventRevision").GetInt64() == 1 &&
                        payload.GetProperty("status").ValueEquals("SCHEDULED") &&
                        payload.GetProperty("signupRevision").GetInt64() == 4,
                        "the schedule receipt keeps its top-level fields");
                else
                    Check(receipt.GetProperty("pollId").ValueEquals(PollId) &&
                        receipt.GetProperty("ballotRevision").GetInt64() == 1, "the ballot receipt keeps its revision");
                return response;
            }

            static int FrameSize(BridgeEnvelope frame) =>
                JsonSerializer.SerializeToUtf8Bytes(frame, BridgeProtocol.JsonOptions).Length;
            var normal = await WriteAsync(1);
            Check(normal.Payload.GetProperty("activities").GetProperty("organizations")[0]
                .GetProperty("polls")[0].GetProperty("title").ValueEquals("Fixture poll"),
                "the normal receipt returns the refresh");
            var padding = BridgeProtocol.MaximumFrameBytes - FrameSize(normal);
            var fittingTitle = "Fixture poll" + new string('x', padding);
            poll["title"] = fittingTitle;
            var fitting = await WriteAsync(2);
            var refreshed = fitting.Payload.GetProperty("activities").GetProperty("organizations")[0];
            Check(FrameSize(fitting) == BridgeProtocol.MaximumFrameBytes &&
                refreshed.GetProperty("polls")[0].GetProperty("title").ValueEquals(fittingTitle) &&
                refreshed.GetProperty("nextPollHistory").GetProperty("pollId").ValueEquals(PollId),
                "the receipt at the wire limit keeps its projection and cursor");

            poll["title"] = fittingTitle + "x";
            var oversized = await WriteAsync(3);
            Check(!oversized.Payload.TryGetProperty("activities", out _) &&
                oversized.Payload.GetProperty("refreshError").ValueEquals("activities.unavailable") &&
                oversized.Payload.GetProperty("connectionGeneration").GetInt64() ==
                    normal.Payload.GetProperty("connectionGeneration").GetInt64(),
                "an oversized refresh is omitted and marked without changing the receipt's connection");
            Check(writes == 3 && reads == 3, "each confirmed write makes one refresh and is never replayed");
            await pipe.AssertReadyAsync();
        }
    }

    private static async Task ActivityFrameCompletesAfterHeaderAndDetachAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        var (page, reply) = await PrepareActivityFrameAsync(fixture, large: false);
        var delivery = ActivityResponseDelivery.For(reply)!;
        using var lifetime = new CancellationTokenSource(ActivityFrameDrain.WaitLimit + TimeSpan.FromSeconds(15));
        await using var transport = await FrameBoundaryPipe.ConnectAsync(pauseAfterHeader: true, lifetime.Token);
        using var writer = new BridgeConnectionWriter(transport);
        var frameWrite = writer.SendAsync(reply, lifetime.Token).AsTask();
        try
        {
            await transport.HeaderWritten.Task.WaitAsync(lifetime.Token);
            Check(!frameWrite.IsCompleted, "the real length header is in the pipe and the payload is paused");
            await Task.Run(() => ConfirmActivityClosureAsync(fixture, page))
                .WaitAsync(ActivityFrameDrain.WaitLimit + TimeSpan.FromSeconds(5), lifetime.Token);
            Check(!frameWrite.IsCompleted && !fixture.Host.HasAttachedActivities && !delivery.IsCurrent(),
                "detachment returns at its bound while the original frame still owns the writer");
            var stale = writer.SendAsync(ActivityResponseDelivery.Bind(
                BridgeEnvelope.Event(Invalidation, reply.SessionGeneration, 42, new { schemaVersion = 1 }), delivery),
                lifetime.Token).AsTask();
            var normalEvent = writer.SendAsync(BridgeEnvelope.Event("account.changed", reply.SessionGeneration, 42,
                new { schemaVersion = 1 }), lifetime.Token).AsTask();
            var ready = await transport.DispatchReadyAsync(fixture, lifetime.Token);
            var normalReply = writer.SendAsync(ready, lifetime.Token).AsTask();
            transport.Resume.TrySetResult();
            await using var frames = transport.Client.ReadAllAsync(lifetime.Token).GetAsyncEnumerator(lifetime.Token);
            Check(await frames.MoveNextAsync() && SameEnvelope(frames.Current, reply),
                "the client decodes the entire original activity envelope");
            var sawOrdinaryEvent = false;
            var sawOrdinaryResponse = false;
            for (var i = 0; i < 2; i++)
            {
                Check(await frames.MoveNextAsync(), "both ordinary frames survive on the same pipe");
                sawOrdinaryEvent |= frames.Current.Name == "account.changed" && frames.Current.Sequence == 1;
                if (frames.Current.CorrelationId == ready.CorrelationId)
                {
                    CheckHostReady(frames.Current, reply.SessionGeneration);
                    sawOrdinaryResponse = true;
                }
            }
            Check(sawOrdinaryEvent && sawOrdinaryResponse, "the dropped activity event consumes no ordinary sequence number");
            await Task.WhenAll(frameWrite, stale, normalEvent, normalReply).WaitAsync(lifetime.Token);
        }
        finally
        {
            transport.Resume.TrySetResult();
            await lifetime.CancelAsync();
            try { await frameWrite; } catch (OperationCanceledException) { }
        }
    }

    private static async Task ColdScopeReceiptDrainsOnSessionRetirementAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var receipt = await fixture.DispatchAsync(Scope,
            new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode });
        var delivery = ActivityResponseDelivery.For(receipt)!;
        Check(Ok(receipt).TryGetProperty("scopeRef", out _) && !fixture.Host.HasAttachedActivities && delivery.IsCurrent(),
            "a cold registration has an authorized scope receipt without attaching activities");
        await using var transport = await FrameBoundaryPipe.ConnectAsync(pauseAfterHeader: true, lifetime.Token);
        using var writer = new BridgeConnectionWriter(transport);
        var writing = writer.SendAsync(receipt, lifetime.Token).AsTask();
        Task retirement = Task.CompletedTask;
        try
        {
            await transport.HeaderWritten.Task.WaitAsync(lifetime.Token);
            retirement = Task.Run(fixture.RetireSession);
            while (delivery.IsCurrent()) await Task.Delay(1, lifetime.Token);
            Check(!retirement.IsCompleted && fixture.Host.Generation == receipt.SessionGeneration,
                "session retirement marks the cold receipt stale and waits for the started frame");
            transport.Resume.TrySetResult();
            await using var frames = transport.Client.ReadAllAsync(lifetime.Token).GetAsyncEnumerator(lifetime.Token);
            Check(await frames.MoveNextAsync() && SameEnvelope(frames.Current, receipt),
                "the started cold receipt finishes intact");
            await Task.WhenAll(writing, retirement).WaitAsync(lifetime.Token);
            var ready = await transport.DispatchReadyAsync(fixture, lifetime.Token);
            await writer.SendAsync(ready, lifetime.Token);
            Check(await frames.MoveNextAsync(), "the pipe still sends the ordinary response after session retirement");
            CheckHostReady(frames.Current, fixture.Host.Generation);
        }
        finally
        {
            transport.Resume.TrySetResult();
            await lifetime.CancelAsync();
            try { await writing; } catch (OperationCanceledException) { }
            await retirement;
        }
    }

    private static async Task BlockedActivityWriteUsesOrdinaryConnectionCancellationAsync()
    {
        using var deadline = new CancellationTokenSource(ActivityFrameDrain.WaitLimit + TimeSpan.FromSeconds(15));
        var ordinary = await CaptureBlockedWriteAsync("ordinary", deadline.Token);
        var retired = await Task.WhenAll(new[] { "closure", "session", "replacement" }
            .Select(reason => CaptureBlockedWriteAsync(reason, deadline.Token)));
        Check(ordinary is not null && retired.All(result => result == ordinary),
            "stalled activity and ordinary pipe writes exit through the same connection cancellation");
    }

    private static async Task<Type?> CaptureBlockedWriteAsync(string reason, CancellationToken deadline)
    {
        using var fixture = new Fixture(profileRead: false);
        var (page, reply) = await PrepareActivityFrameAsync(fixture, large: true);
        using var connection = CancellationTokenSource.CreateLinkedTokenSource(deadline);
        await using var transport = await FrameBoundaryPipe.ConnectAsync(pauseAfterHeader: false, deadline);
        using var writer = new BridgeConnectionWriter(transport);
        var frame = reason == "ordinary" ? reply with { Payload = BridgePayload.From(new { padding = new string('x', 640_000) }) } : reply;
        var write = writer.SendAsync(frame, connection.Token).AsTask();
        try
        {
            await transport.PayloadEntered.Task.WaitAsync(deadline);
            if (reason != "ordinary")
            {
                await Task.Run(async () =>
                {
                    if (reason == "closure") await ConfirmActivityClosureAsync(fixture, page);
                    else if (reason == "session") fixture.RetireSession();
                    else fixture.ChangeAccount();
                // Allow for scheduling around the 15-second production wait.
                }).WaitAsync(ActivityFrameDrain.WaitLimit + TimeSpan.FromSeconds(2), deadline);
                Check(!fixture.Host.HasAttachedActivities && ActivityResponseDelivery.For(frame)?.IsCurrent() == false,
                    reason + " detaches within the writer wait bound");
            }
            Check(!write.IsCompleted && !connection.IsCancellationRequested && transport.ServerConnected,
                reason + " leaves the physical payload write stalled while the client does not read");
        }
        finally
        {
            await connection.CancelAsync();
            try { await write.WaitAsync(deadline); }
            catch (OperationCanceledException) when (!deadline.IsCancellationRequested) { }
            await transport.CloseServerAsync();
        }
        Check(!transport.ServerConnected, "ending the connection closes the whole server pipe");

        try { await write; return null; }
        catch (OperationCanceledException error) { return error.GetType(); }
    }

    private static async Task<(object Page, BridgeEnvelope Reply)> PrepareActivityFrameAsync(Fixture fixture, bool large)
    {
        var page = new { schemaVersion = 1, scopeRef = await fixture.AttachAsync() };
        var activities = FixtureActivityInbox().Items;
        var padding = large ? Enumerable.Range(0, 80)
            .Select(index => OrdinaryInboxRows()[0] with { NotificationId = $"ordinary-{index}", Body = new string('x', 8000) })
            : OrdinaryInboxRows();
        fixture.Wire.Reply = request =>
        {
            if (request.RequestUri!.AbsolutePath == ActivityPath) return Response(null, System.Net.HttpStatusCode.ServiceUnavailable);
            ExpectRequest(request, HttpMethod.Get, "/api/notifications");
            return Response(new NotificationInboxContract([.. activities, .. padding], 1, 0, PollTime));
        };
        var reply = await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 });
        Check(Ok(reply).GetProperty("items").EnumerateArray().Any(row => row.GetProperty("category").ValueEquals("activities")) &&
            ActivityResponseDelivery.For(reply)?.IsCurrent() == true, "the dispatcher supplies a currently authorized activity frame");
        return (page, reply);
    }

    private static async Task ConfirmActivityClosureAsync(Fixture fixture, object page) =>
        Error(await fixture.DispatchAsync(Read, page), "activities.unavailable");

    private static async Task ActivityReadsKeepTheirOwnCancellationCapacityAsync()
    {
        await using var cancellations = new BridgeReadCancellation(CancellationToken.None);
        const int readCapacity = BridgeProtocol.DefaultQueueCapacity + 16;
        var owner = new BridgeAccountContext("fixture", "fixture", "fixture");
        BridgeEnvelope Activity(int i) => BridgeEnvelope.Request(Read, $"activity-{i}", 1, new { schemaVersion = 1 }, owner);
        for (var i = 0; i < readCapacity; i++)
            Check(cancellations.Register(Activity(i)), "activity reads can occupy their own registration capacity");
        Check(!cancellations.Register(Activity(readCapacity)), "activity registration is bounded");
        var ordinary = BridgeEnvelope.Request("account.readAvatar", "ordinary-read", 1, new { schemaVersion = 1 }, owner);
        Check(cancellations.Register(ordinary) && cancellations.TokenFor(ordinary).CanBeCanceled,
            "ordinary reads retain an independent cancellation registration");
    }

    private sealed class FrameBoundaryPipe(NamedPipeServerStream stream, NamedPipeBridgeConnection client, bool pauseAfterHeader)
        : Stream, IBridgeConnection
    {
        private delegate ValueTask FrameWriter(Stream stream, BridgeEnvelope frame, CancellationToken token);
        private delegate ValueTask<BridgeEnvelope?> FrameReader(Stream stream, CancellationToken token);
        private static readonly Type Codec = typeof(NamedPipeBridgeConnection).Assembly.GetType("StarBridge.NativeBridge.BridgeWireCodec")!;
        private static readonly FrameWriter WriteFrame = Codec
            .GetMethod("WriteFrameAsync", BindingFlags.Static | BindingFlags.NonPublic)!.CreateDelegate<FrameWriter>();
        private static readonly FrameReader ReadFrame = Codec
            .GetMethod("ReadFrameAsync", BindingFlags.Static | BindingFlags.NonPublic)!.CreateDelegate<FrameReader>();
        internal NamedPipeBridgeConnection Client { get; } = client;
        internal bool ServerConnected => stream.IsConnected;
        internal TaskCompletionSource HeaderWritten { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource PayloadEntered { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource Resume { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int _writes;

        internal static async Task<FrameBoundaryPipe> ConnectAsync(bool pauseAfterHeader, CancellationToken token)
        {
            var name = "cx-act074-frame-" + Guid.NewGuid().ToString("N");
            var server = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly, 4096, 4096);
            try
            {
                var accepting = server.WaitForConnectionAsync(token);
                var client = (NamedPipeBridgeConnection)await new NamedPipeBridgeConnector(name).ConnectAsync(TimeSpan.FromSeconds(5), token);
                await accepting;
                return new(server, client, pauseAfterHeader);
            }
            catch { await server.DisposeAsync(); throw; }
        }

        public ValueTask SendAsync(BridgeEnvelope envelope, CancellationToken cancellationToken = default) =>
            WriteFrame(this, envelope, cancellationToken);

        internal async Task<BridgeEnvelope> DispatchReadyAsync(Fixture fixture, CancellationToken token)
        {
            var request = BridgeEnvelope.Request(HostReady, "after-detach", fixture.Host.Generation, new { schemaVersion = 1 });
            await Client.SendAsync(request, token);
            var inbound = await ReadFrame(stream, token);
            Check(inbound is not null && SameEnvelope(inbound, request), "the ordinary request crosses the same pipe");
            var dispatcher = new HostBridgeDispatcher(HostInstance, () => fixture.Host.Generation);
            return (await dispatcher.DispatchAsync(inbound!, token)).Response;
        }

        internal ValueTask CloseServerAsync() => stream.DisposeAsync();

        public IAsyncEnumerable<BridgeEnvelope> ReadAllAsync(CancellationToken cancellationToken = default) =>
            throw new NotSupportedException();

        public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
        {
            var write = Interlocked.Increment(ref _writes);
            if (write == 2) PayloadEntered.TrySetResult();
            await stream.WriteAsync(buffer, cancellationToken);
            if (write != 1) return;
            HeaderWritten.TrySetResult();
            if (pauseAfterHeader) await Resume.Task.WaitAsync(cancellationToken);
        }

        public override async ValueTask DisposeAsync()
        {
            await Client.DisposeAsync();
            await stream.DisposeAsync();
        }

        public override Task FlushAsync(CancellationToken cancellationToken) => stream.FlushAsync(cancellationToken);
        public override bool CanRead => false;
        public override bool CanSeek => false;
        public override bool CanWrite => true;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => stream.Flush();
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
