using System.Runtime.CompilerServices;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static class PipeOverflowTests
{
    internal static Task EventOverflowReconnect() => ExerciseServer(overflowFirst: true);
    internal static Task ServerCancellation() => ExerciseServer(overflowFirst: false);

    private static async Task ExerciseServer(bool overflowFirst)
    {
        var dispatcher = new Probe();
        await using var server = new NativeHostPipeServer("pipe-overflow", dispatcher);
        using var stop = new CancellationTokenSource();
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var first = overflowFirst ? new BlockedConnection(dispatcher) : null;
        var (client, connection) = InMemoryBridgeConnection.CreatePair();
        await using var clientEnd = client;
        await using var serverEnd = connection;
        var accepted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var accepts = 0;
        Task<IBridgeConnection> Accept(CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            if (++accepts == 1 && first != null) return Task.FromResult<IBridgeConnection>(first);
            Check(accepts == (overflowFirst ? 2 : 1), "unexpected additional accept");
            if (first != null)
                Check(first.Disposed && first.WriteCancelled, "previous connection still active at reconnect");
            accepted.SetResult();
            return Task.FromResult(connection);
        }

        var running = server.RunAsync(Accept, stop.Token);
        await using var replies = client.ReadAllAsync(deadline.Token).GetAsyncEnumerator();
        try
        {
            if (await Task.WhenAny(running, accepted.Task).WaitAsync(deadline.Token) == running)
            {
                await running;
                throw new InvalidOperationException("server exited before accepting the client");
            }
            await client.SendAsync(BridgeEnvelope.Request("probe.ok", "ping", 1, new { schemaVersion = 1 }), deadline.Token);
            Check(await replies.MoveNextAsync() && replies.Current is { CorrelationId: "ping", Status: "ok" },
                "ordinary request did not receive its response");
            Check(!running.IsCompleted, "server exited before shutdown");
        }
        finally
        {
            stop.Cancel();
            await running.WaitAsync(TimeSpan.FromSeconds(5));
        }
        Check(!await replies.MoveNextAsync(), "server shutdown did not close the active connection");
    }

    private sealed class Probe : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady;
        public void Publish(int sequence) =>
            EventReady?.Invoke(BridgeEnvelope.Event("probe.changed", 1, sequence, new { schemaVersion = 1 }));

        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) =>
            ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request, new { schemaVersion = 1 }), []));

        public void Dispose() { }
    }

    private sealed class BlockedConnection(Probe dispatcher) : IBridgeConnection
    {
        private readonly TaskCompletionSource _writing = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource _blocked = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public bool WriteCancelled { get; private set; }
        public bool Disposed { get; private set; }

        public async ValueTask SendAsync(BridgeEnvelope envelope, CancellationToken token = default)
        {
            _writing.SetResult();
            try { await _blocked.Task.WaitAsync(token); }
            finally { WriteCancelled = token.IsCancellationRequested; }
        }

        public async IAsyncEnumerable<BridgeEnvelope> ReadAllAsync(
            [EnumeratorCancellation] CancellationToken token = default)
        {
            dispatcher.Publish(1);
            // The sole consumer holds the first event outside the queue until cancellation.
            await _writing.Task.WaitAsync(token);
            for (var i = 0; i < BridgeProtocol.DefaultQueueCapacity; i++)
                dispatcher.Publish(i + 2);
            Check(!token.IsCancellationRequested, "connection cancelled before overflow");
            dispatcher.Publish(BridgeProtocol.DefaultQueueCapacity + 2);
            Check(token.IsCancellationRequested, "full event queue did not cancel the read");
            token.ThrowIfCancellationRequested();
            yield break;
        }

        public ValueTask DisposeAsync()
        {
            Disposed = true;
            return ValueTask.CompletedTask;
        }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
