using System.Collections.Frozen;
using System.Diagnostics;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

public sealed class PointsOwnershipState
{
    private sealed record Snapshot(BridgeAccountContext Context, long Generation, FrozenSet<string>? Items);

    private readonly object _gate = new();
    private readonly Func<BridgeAccountContext, long, bool> _isCurrent;
    private readonly Action? _demand;
    private Snapshot? _snapshot;
    private long _nextRead;
    private long _appliedRead;
    private long _revokedGeneration = -1;
    private long _revokedRead;

    internal PointsOwnershipState(Func<BridgeAccountContext, long, bool> isCurrent, Action? demand = null)
    {
        _isCurrent = isCurrent;
        _demand = demand;
    }

    /// <summary>Asking is what starts the first read for a ready session; null until it replies.</summary>
    public IReadOnlySet<string>? OwnedItemIds
    {
        get
        {
            var snapshot = Volatile.Read(ref _snapshot);
            if (snapshot?.Items is not null && _isCurrent(snapshot.Context, snapshot.Generation)) return snapshot.Items;
            _demand?.Invoke();
            return null;
        }
    }

    public event EventHandler? Changed;
    internal event Action<BridgeAccountContext, long>? OwnershipChangedForAccount;

    internal long BeginRead() => Interlocked.Increment(ref _nextRead);

    internal void ApplyRead(BridgeAccountContext context, long generation, long read, FrozenSet<string>? items)
    {
        lock (_gate)
        {
            if (read <= _appliedRead || (generation == _revokedGeneration && read <= _revokedRead) ||
                !_isCurrent(context, generation)) return;
            _appliedRead = read;
            var previous = _snapshot;
            Volatile.Write(ref _snapshot, new(context, generation, items));
            if (previous?.Items is not { } oldItems ? items is null :
                previous.Context == context && previous.Generation == generation && items is not null && oldItems.SetEquals(items))
                return;
        }
        RaiseChanged(context, generation);
    }

    internal void InvalidateOwner(BridgeAccountContext? authorizationOwner = null, long generation = 0)
    {
        Snapshot? previous;
        lock (_gate)
        {
            if (authorizationOwner is not null && generation >= _revokedGeneration &&
                !_isCurrent(authorizationOwner, generation))
            {
                // A read admitted before scope revocation stays retired even if the scope returns.
                _revokedGeneration = generation;
                _revokedRead = Volatile.Read(ref _nextRead);
            }
            previous = _snapshot;
            if (previous is null || _isCurrent(previous.Context, previous.Generation)) return;
            Volatile.Write(ref _snapshot, null);
            if (previous.Items is null) return;
        }
        // The account event can be raised inside the host's session transition.
        ThreadPool.QueueUserWorkItem(_ => RaiseChanged(previous.Context, previous.Generation));
    }

    private void RaiseChanged(BridgeAccountContext context, long generation)
    {
        if (OwnershipChangedForAccount is { } accountChanged)
            foreach (Action<BridgeAccountContext, long> handler in accountChanged.GetInvocationList())
                Notify(() => handler(context, generation));
        if (Changed is not { } handlers) return;
        foreach (EventHandler handler in handlers.GetInvocationList())
            Notify(() => handler(this, EventArgs.Empty));
    }

    private static void Notify(Action observer)
    {
        try { observer(); }
        catch (Exception error)
        {
            try { Trace.TraceWarning("Points ownership observer failed ({0}).", error.GetType().Name); }
            catch (Exception) { /* A trace listener must not interrupt notification. */ }
        }
    }
}
