namespace StarBridge.HostRuntime.Storage;

/// <summary>Revokes a startup worker's publication rights and leases. Slow probes,
/// serialization and durable flushes must run outside the publication lock.</summary>
internal sealed class StoragePreflightGuard(CancellationToken cancellation) : IDisposable
{
    private readonly object _gate = new();
    // Leases have their own lock so Abandon can release them without waiting for a stuck publish.
    private readonly object _leaseGate = new();
    private readonly CancellationTokenSource _cancel = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
    private readonly List<IDisposable> _leases = [];
    private volatile bool _abandoned;
    internal CancellationToken Token => _cancel.Token;
    internal bool Abandoned => _abandoned;

    internal void Check()
    {
        if (_abandoned) throw new OperationCanceledException();
        Token.ThrowIfCancellationRequested();
    }

    internal void Publish(Action publish)
    {
        lock (_gate)
        {
            Check();
            publish();
        }
    }

    internal T Hold<T>(T lease) where T : IDisposable
    {
        lock (_leaseGate)
        {
            try { Check(); _leases.Add(lease); return lease; }
            catch { lease.Dispose(); throw; }
        }
    }

    /// <summary>Never waits for a publish stuck in disk I/O (it does not take _gate), and
    /// releases every lease before returning so the Host can take its writer lease at
    /// once. A publish already inside _gate may still finish on the worker.</summary>
    internal void Abandon()
    {
        _abandoned = true;
        _cancel.Cancel();
        lock (_leaseGate)
        {
            foreach (var lease in _leases) lease.Dispose();
            _leases.Clear();
        }
    }

    public void Dispose() => _cancel.Dispose();
}
