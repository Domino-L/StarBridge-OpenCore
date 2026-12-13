using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Tools;
using StarBridge.NativeBridge;

internal static partial class ExecHangarTests
{
    private static async Task PipeReadbackOrdering()
    {
        using var f = new Fixture();
        var initial = await f.Runtime.ReadAsync();
        using var bridge = new ExecHangarBridgeDispatcher(f.Runtime, () => 3);
        using var paused = new PauseSaveDispatcher(bridge);
        var pair = InMemoryBridgeConnection.CreatePair();
        await using var client = pair.Left;
        await using var serverConnection = pair.Right;
        using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var server = NativeHostPipeServer.ServeConnectionAsync(serverConnection, paused, lifetime.Token);
        await using var responses = client.ReadAllAsync(lifetime.Token).GetAsyncEnumerator();

        async Task<BridgeEnvelope> Receive(string id)
        {
            Check(await responses.MoveNextAsync(), "the pipe returns a response for " + id);
            Check(responses.Current.CorrelationId == id, "the pipe response matches " + id);
            return responses.Current;
        }

        try
        {
            await client.SendAsync(SaveRequest(initial.Revision), lifetime.Token);
            await paused.SaveStarted.Task.WaitAsync(lifetime.Token);

            await client.SendAsync(BridgeEnvelope.Request("execHangar.refresh", "refresh", 3,
                new { schemaVersion = 1 }), lifetime.Token);
            await client.SendAsync(BridgeEnvelope.Request("execHangar.stop", "stop", 3,
                new { schemaVersion = 1, expectedRevision = initial.Revision + 1 }), lifetime.Token);
            await client.SendAsync(BridgeEnvelope.Request("bridge.cancel", "cancel-stop", 3,
                new { targetCorrelationId = "stop" }), lifetime.Token);
            Check((await Receive("cancel-stop")).Payload.GetProperty("cancelled").GetBoolean(),
                "bridge.cancel reaches the queued monitoring command while the save is paused");

            await client.SendAsync(BridgeEnvelope.Request("execHangar.preview", "preview", 3, new {
                schemaVersion = 1, durationMinutes = 60, onlyNext = false, enabled = true, onOpen = true,
                beforeOpen = true, beforeOpenMinutes = 7, beforeChange = true, beforeChangeMinutes = 5,
                beforeClose = true, beforeCloseMinutes = 5, onClose = false
            }), lifetime.Token);
            await client.SendAsync(BridgeEnvelope.Request("execHangar.test", "test", 3,
                new { schemaVersion = 1 }), lifetime.Token);
            for (var i = 4; i < NativeHostPipeServer.ExecHangarQueueCapacity; i++)
                await client.SendAsync(BridgeEnvelope.Request("execHangar.read", $"read-{i}", 3,
                    new { schemaVersion = 1 }), lifetime.Token);
            await client.SendAsync(BridgeEnvelope.Request("execHangar.read", "overflow", 3,
                new { schemaVersion = 1 }), lifetime.Token);

            var overflow = await Receive("overflow");
            Check(overflow.Error is { Code: BridgeErrorCodes.Backpressure, Retryable: true },
                "a full hangar queue returns backpressure while the save is paused");
            await client.SendAsync(BridgeEnvelope.Request("execHangar.gameOverlay.read", "overlay", 3,
                new { schemaVersion = 1 }), lifetime.Token);
            Check((await Receive("overlay")).Error?.Code == "execHangar.unavailable",
                "overlay reads still dispatch independently while the hangar queue is full");

            paused.ReleaseSave.TrySetResult();
            await paused.SaveFinished.Task.WaitAsync(lifetime.Token);
            await client.SendAsync(BridgeEnvelope.Request("bridge.cancel", "cancel-save", 3,
                new { targetCorrelationId = "save" }), lifetime.Token);
            Check(!(await Receive("cancel-save")).Payload.GetProperty("cancelled").GetBoolean(),
                "bridge.cancel cannot cancel a claimed save while its response is pending");
            paused.ReleaseSaveResponse.TrySetResult();
            Check((await Receive("save")).Status == BridgeResponseStatuses.Ok, "ordered save succeeds first");
            var refresh = await Receive("refresh");
            Check(refresh.Status == BridgeResponseStatuses.Ok &&
                refresh.Payload.GetProperty("revision").GetInt32() == initial.Revision + 1 &&
                refresh.Payload.GetProperty("reminders").GetProperty("enabled").GetBoolean() &&
                refresh.Payload.GetProperty("reminders").GetProperty("beforeOpenMinutes").GetInt32() == 7,
                "the later refresh sees the saved revision and settings");
            Check((await Receive("stop")).Status == BridgeResponseStatuses.Cancelled && !paused.StopDispatched,
                "the queued stop is skipped and responds cancelled");
            Check((await Receive("preview")).Status == BridgeResponseStatuses.Ok,
                "preview uses the hangar queue behind the earlier requests");
            Check((await Receive("test")).Status == BridgeResponseStatuses.Ok,
                "test uses the hangar queue behind preview");
            var read = await Receive("read-4");
            Check(read.Status == BridgeResponseStatuses.Ok &&
                read.Payload.GetProperty("revision").GetInt32() == initial.Revision + 1 &&
                read.Payload.GetProperty("reminders").GetProperty("enabled").GetBoolean(),
                "the cancelled stop leaves the revision and enabled state unchanged");
        }
        finally
        {
            paused.ReleaseSave.TrySetResult();
            paused.ReleaseSaveResponse.TrySetResult();
            lifetime.Cancel();
            try { await server; }
            catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        }
    }

    private static async Task BridgeCancellationAtCommit(bool beforeCommit)
    {
        using var f = new Fixture();
        var initial = await f.Runtime.ReadAsync();
        initial = await f.Runtime.SaveAsync(initial.Reminders with { AutoDuringGame = true }, initial.Revision, () => true);
        f.Game = new("running", SessionId: "commit-test");
        await using var cancellation = new BridgeReadCancellation(CancellationToken.None);
        var generationChecks = 0;
        bool? cancelled = null;
        using var bridge = new ExecHangarBridgeDispatcher(f.Runtime, () =>
        {
            // The second check is inside the runtime gate, and the third is after the command writes.
            if (++generationChecks == (beforeCommit ? 2 : 3))
                cancelled = cancellation.Cancel(BridgeEnvelope.Request("bridge.cancel", "cancel-monitor", 3,
                    new { targetCorrelationId = "monitor" }));
            return 3;
        });

        var request = BridgeEnvelope.Request("execHangar.continuous", "monitor", 3,
            new { schemaVersion = 1, expectedRevision = initial.Revision });
        Check(cancellation.Register(request), "the monitoring command is registered for cancellation");
        var result = await cancellation.DispatchExecHangarAsync(bridge, request, cancellation.TokenFor(request));
        var saved = new ExecHangarStore(f.Root).Read();
        if (beforeCommit)
            Check(cancelled == true && result.Response.Status == BridgeResponseStatuses.Cancelled &&
                saved.Revision == initial.Revision && saved.Reminders?.Enabled == false && saved.GameMonitoring is null,
                "bridge cancellation before the first replacement prevents both writes");
        else
            Check(cancelled == false && result.Response.Status == BridgeResponseStatuses.Ok &&
                saved.Revision == initial.Revision + 1 && saved.Reminders?.Enabled == true && saved.GameMonitoring is not null,
                "one request can persist game observation and then monitoring, and late bridge cancellation is refused");
    }

    private static async Task GenerationChangeWhileWaitingForRuntime()
    {
        using var f = new Fixture();
        var initial = await f.Runtime.ReadAsync();
        var generationChecks = 0;
        // The first check admits the command; the second runs inside the runtime gate.
        using var bridge = new ExecHangarBridgeDispatcher(f.Runtime, () => ++generationChecks == 1 ? 3 : 4);
        var result = await bridge.DispatchAsync(BridgeEnvelope.Request("execHangar.continuous", "monitor", 3,
            new { schemaVersion = 1, expectedRevision = initial.Revision }), CancellationToken.None);
        var saved = new ExecHangarStore(f.Root).Read();
        Check(result.Response.Error?.Code == "execHangar.stale_generation" &&
            saved.Revision == initial.Revision && saved.Reminders?.Enabled == false,
            "a generation change before the commit reports stale_generation and writes nothing");
    }

    private static async Task GenerationChangeAfterCommit()
    {
        using var f = new Fixture();
        var initial = await f.Runtime.ReadAsync();
        var store = new ExecHangarStore(f.Root);
        // Change generation only once the new revision is durably visible.
        using var bridge = new ExecHangarBridgeDispatcher(f.Runtime, () => store.Read().Revision > initial.Revision ? 4 : 3);

        var result = await bridge.DispatchAsync(SaveRequest(initial.Revision));
        Check(result.Response.Error?.Code == "execHangar.committed_unconfirmed",
            "a generation change after a save commits reports committed_unconfirmed");
        var saved = store.Read();
        Check(saved.Revision == initial.Revision + 1 && saved.Reminders?.BeforeOpenMinutes == 7,
            "the save remains on disk after the generation change");
        var stale = await bridge.DispatchAsync(SaveRequest(saved.Revision));
        Check(stale.Response.Error?.Code == "execHangar.stale_generation" && store.Read().Revision == saved.Revision,
            "a request already stale before commit remains stale and does not write");
    }

    private static async Task CancellationAfterCommit()
    {
        using var f = new Fixture();
        var initial = await f.Runtime.ReadAsync();
        var store = new ExecHangarStore(f.Root);
        using var cancellation = new CancellationTokenSource();
        using var bridge = new ExecHangarBridgeDispatcher(f.Runtime, () =>
        {
            if (store.Read().Revision > initial.Revision) cancellation.Cancel();
            return 3;
        });

        var request = BridgeEnvelope.Request("execHangar.continuous", "monitor", 3,
            new { schemaVersion = 1, expectedRevision = initial.Revision });
        var result = await bridge.DispatchAsync(request, cancellation.Token);
        Check(result.Response.Error?.Code == "execHangar.committed_unconfirmed" && cancellation.IsCancellationRequested,
            "cancellation after a monitoring command commits reports committed_unconfirmed");
        var saved = store.Read();
        Check(saved.Revision == initial.Revision + 1 && saved.Reminders?.Enabled == true,
            "the monitoring command remains on disk after cancellation");
    }

    private static BridgeEnvelope SaveRequest(int revision) => BridgeEnvelope.Request("execHangar.save", "save", 3, new {
        schemaVersion = 1, expectedRevision = revision, enabled = true, onOpen = true,
        beforeOpen = true, beforeOpenMinutes = 7, beforeChange = true, beforeChangeMinutes = 5,
        beforeClose = true, beforeCloseMinutes = 5, onClose = false
    });

    private sealed class PauseSaveDispatcher(ExecHangarBridgeDispatcher bridge) : IBridgeRequestDispatcher
    {
        internal TaskCompletionSource SaveStarted { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource ReleaseSave { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource SaveFinished { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TaskCompletionSource ReleaseSaveResponse { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal bool StopDispatched { get; private set; }
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

        public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
        {
            if (request.Name == "bridge.cancel")
                return new(BridgeEnvelope.Response(request, new { cancelled = false }), []);
            if (request.Name == "execHangar.stop") StopDispatched = true;
            if (request.Name == "execHangar.save")
            {
                SaveStarted.TrySetResult();
                await ReleaseSave.Task.WaitAsync(cancellationToken);
                var batch = await bridge.DispatchAsync(request, cancellationToken);
                SaveFinished.TrySetResult();
                await ReleaseSaveResponse.Task.WaitAsync(cancellationToken);
                return batch;
            }
            return await bridge.DispatchAsync(request, cancellationToken);
        }

        public void Dispose() { }
    }
}
