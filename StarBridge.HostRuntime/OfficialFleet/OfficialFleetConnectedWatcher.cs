namespace StarBridge.HostRuntime.OfficialFleet;

// Long-polls the fleet's connected version and reads the list only when the
// version moved (r54). 404 stops for this session so the existing whole-fleet
// path stays the only source; transport failures back off up to 60 s.
internal sealed class OfficialFleetConnectedWatcher : IDisposable
{
    internal static readonly TimeSpan LocalRecheck = TimeSpan.FromSeconds(5);
    internal static readonly TimeSpan RefusedPause = TimeSpan.FromSeconds(60);
    internal static readonly TimeSpan MaximumBackoff = TimeSpan.FromSeconds(60);
    internal static readonly TimeSpan SameVersionPause = TimeSpan.FromSeconds(1);

    private readonly Func<bool> _enabled;
    private readonly Func<OfficialFleetConnectedTarget?> _viewer;
    private readonly Func<OfficialFleetConnectedTarget, string?> _source;
    private readonly IOfficialFleetConnectedTransport _transport;
    private readonly Action<OfficialFleetConnectedSnapshot?> _published;
    private readonly TimeProvider _clock;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Task? _loop;
    private TaskCompletionSource _wake = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private CancellationTokenSource? _inFlight;
    private (OfficialFleetConnectedTarget Viewer, string Source)? _scope;
    private long _demandVersion;
    private long _polledDemandVersion;
    private long? _version;
    private long? _pendingSeen;
    // 404 (HK has no r54 yet): quiet until the viewer, the fleet or the set of
    // consumers changes (a new consumer after none); then one more try.
    private volatile bool _unsupported;
    private bool _unsupportedSawIdle;
    private bool _unsupportedRecorded;
    private int _failures;
    private DateTimeOffset _retryAt;
    private OfficialFleetConnectedSnapshot? _snapshot;
    private volatile bool _available;
    private readonly List<Action<OfficialFleetConnectedSnapshot?>> _consumers = [];
    private volatile bool _disposed;

    internal OfficialFleetConnectedWatcher(Func<bool> enabled, Func<OfficialFleetConnectedTarget?> viewer,
        Func<OfficialFleetConnectedTarget, string?> source, IOfficialFleetConnectedTransport transport,
        Action<OfficialFleetConnectedSnapshot?> published, TimeProvider? clock = null, bool start = true)
    {
        _enabled = enabled; _viewer = viewer; _source = source; _transport = transport; _published = published;
        _clock = clock ?? TimeProvider.System;
        if (start) _loop = Task.Run(RunAsync);
    }

    internal Action<string>? Diagnostic { get; init; }
    internal Action? BeforePoll { get; init; }
    internal bool Unsupported => _unsupported;
    internal OfficialFleetConnectedSnapshot? Snapshot => Volatile.Read(ref _snapshot);
    // A retained activity baseline is not a currently available client read.
    internal OfficialFleetConnectedSnapshot? ClientSnapshot => _available && HasConsumers &&
        Interlocked.Read(ref _demandVersion) == Interlocked.Read(ref _polledDemandVersion) ? Snapshot : null;

    // Account or fleet changed: end a wait held for the old scope now.
    internal void Interrupt()
    {
        try { Interlocked.Exchange(ref _inFlight, null)?.Cancel(); }
        catch (ObjectDisposedException) { }
        Wake();
    }

    internal void Wake() => _wake.TrySetResult();

    // The long poll runs only while at least one consumer is registered; with
    // none, no activity or list request is sent (reporting is independent).
    internal bool HasConsumers { get { lock (_consumers) return _consumers.Count > 0; } }

    internal IDisposable Subscribe(Action<OfficialFleetConnectedSnapshot?> consumer)
    {
        ArgumentNullException.ThrowIfNull(consumer);
        var subscription = new Subscription(this, consumer);
        lock (_consumers) _consumers.Add(subscription.Consumer);
        Wake();
        return subscription;
    }

    private void Unsubscribe(Action<OfficialFleetConnectedSnapshot?> consumer)
    {
        bool last;
        lock (_consumers)
        {
            if (!_consumers.Remove(consumer)) return;
            last = _consumers.Count == 0;
            if (last) Interlocked.Increment(ref _demandVersion);
        }
        // The last consumer left: end a wait in flight now.
        if (last) Interrupt();
    }

    private sealed class Subscription(OfficialFleetConnectedWatcher owner, Action<OfficialFleetConnectedSnapshot?> consumer) : IDisposable
    {
        private int _disposed;
        // A distinct delegate per registration, so the same method can register twice.
        internal readonly Action<OfficialFleetConnectedSnapshot?> Consumer = snapshot => consumer(snapshot);
        public void Dispose() { if (Interlocked.Exchange(ref _disposed, 1) == 0) owner.Unsubscribe(Consumer); }
    }

    internal async Task<TimeSpan> PollOnceAsync(CancellationToken token = default)
    {
        await _gate.WaitAsync(token).ConfigureAwait(false);
        try { return await PollLockedAsync(token).ConfigureAwait(false); }
        finally { _gate.Release(); }
    }

    private async Task<TimeSpan> PollLockedAsync(CancellationToken token)
    {
        BeforePoll?.Invoke();
        var demand = Interlocked.Read(ref _demandVersion);
        if (demand != _polledDemandVersion)
        {
            _polledDemandVersion = demand;
            _version = null;
            Clear();
            if (_unsupported) _unsupportedSawIdle = true;
        }
        if (!HasConsumers)
        {
            // Nobody reads the list: no request. The next consumer starts from a fresh list.
            _version = null; Clear();
            if (_unsupported) _unsupportedSawIdle = true;
            return LocalRecheck;
        }
        OfficialFleetConnectedTarget? viewer = null; string? source = null;
        try {
            if (!_disposed && _enabled() && _viewer() is { } current) { viewer = current; source = _source(current); }
        } catch { viewer = null; }
        if (viewer is not { } who || !OfficialFleetConnectedContract.IsSourceRef(source))
        {
            _scope = null; Clear();
            return LocalRecheck;
        }
        if (_scope != (who, source!))
        {
            Clear();
            _scope = (who, source!); _version = null; _unsupported = false; _failures = 0; _retryAt = default;
        }
        if (_unsupported)
        {
            if (!_unsupportedSawIdle) return LocalRecheck;
            _unsupported = false; _unsupportedSawIdle = false; // Conditions changed: try once more.
        }
        var now = _clock.GetUtcNow();
        if (now < _retryAt) return Shorter(_retryAt - now);
        using var call = CancellationTokenSource.CreateLinkedTokenSource(token, _lifetime.Token);
        Volatile.Write(ref _inFlight, call);
        try
        {
            if (!DemandCurrent(demand, call.Token)) return TimeSpan.Zero;
            if (_pendingSeen is null && _version is { } after)
            {
                var activity = await _transport.WaitActivityAsync(who, source!, after,
                    OfficialFleetConnectedContract.MaximumWaitSeconds, call.Token, reason =>
                    {
                        // Retain the comparison baseline only, not a readable stale list.
                        _available = false;
                        if (!DemandCurrent(demand, call.Token) || _disposed || !_enabled() ||
                            _viewer() != who || _source(who) != source)
                        {
                            call.Cancel();
                            call.Token.ThrowIfCancellationRequested();
                        }
                        Record("retry=1 reason=" + reason);
                    }).ConfigureAwait(false);
                if (!DemandCurrent(demand, call.Token)) return TimeSpan.Zero;
                if (activity.Status != OfficialFleetConnectedStatus.Accepted) return Failed(activity);
                // As before RTLONGPOLL: an accepted wait makes the current list readable again
                // (a silent reopen only hid it while the retry was in flight).
                _available = true;
                // Same version: nothing changed, no list read. A short pause keeps a
                // server that answers early from turning the wait into a busy loop.
                if (activity.Version == after) { _failures = 0; return SameVersionPause; }
                // Another reader can advance the server cursor while we back off.
                // Keep the list due even if this read throws or returns no list.
                _pendingSeen = activity.Version;
                if (!DemandCurrent(demand, call.Token)) return TimeSpan.Zero;
            }
            return await ReadListAsync(who, source!, _pendingSeen ?? 0, demand, call.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (OperationCanceledException) when (call.IsCancellationRequested) { return TimeSpan.Zero; }
        catch (Exception error)
        {
            Record("code=watch-failed type=" + error.GetType().Name);
            return Failed(new(OfficialFleetConnectedStatus.Failed));
        }
        finally
        {
            Interlocked.CompareExchange(ref _inFlight, null, call);
            if (_disposed) _pendingSeen = null;
        }
    }

    private bool DemandCurrent(long demand, CancellationToken token) =>
        !token.IsCancellationRequested && demand == Interlocked.Read(ref _demandVersion) && HasConsumers;

    private async Task<TimeSpan> ReadListAsync(OfficialFleetConnectedTarget viewer, string source, long seen, long demand, CancellationToken token)
    {
        var read = await _transport.ReadListAsync(viewer, source, token).ConfigureAwait(false);
        if (!DemandCurrent(demand, token)) return TimeSpan.Zero;
        if (read.Status != OfficialFleetConnectedStatus.Accepted || read.List is not { } list) return Failed(read);
        if (_scope != (viewer, source) || !HasConsumers) return TimeSpan.Zero;
        _failures = 0;
        _version = Math.Max(list.Version, seen);
        _available = true;
        Publish(new(viewer.Owner, viewer.Generation, source, list.Version, list.Members));
        _pendingSeen = null;
        return TimeSpan.Zero;
    }

    private TimeSpan Failed(OfficialFleetConnectedResult result)
    {
        _available = false;
        var now = _clock.GetUtcNow();
        switch (result.Status)
        {
            case OfficialFleetConnectedStatus.Unsupported:
                // HK not live or switched off: fall back to the existing path for this session.
                if (!_unsupportedRecorded) { _unsupportedRecorded = true; Record("code=watch-unsupported status=404"); }
                _unsupported = true; _unsupportedSawIdle = false; Clear();
                return LocalRecheck;
            case OfficialFleetConnectedStatus.Refused:
                Record("code=watch-refused status=" + result.HttpStatus);
                Clear(); _version = null; _retryAt = now + RefusedPause;
                return LocalRecheck;
            case OfficialFleetConnectedStatus.RetryLater:
                var delay = result.RetryAfter is { } retry && retry > TimeSpan.Zero ? retry : TimeSpan.FromSeconds(5);
                if (delay > TimeSpan.FromMinutes(5)) delay = TimeSpan.FromMinutes(5);
                _retryAt = now + delay;
                return Shorter(delay);
            default:
                // Disconnected: reconnect with exponential backoff, at most 60 s.
                _failures = Math.Min(_failures + 1, 8);
                var backoff = TimeSpan.FromSeconds(Math.Min(MaximumBackoff.TotalSeconds, 1 << (_failures - 1)));
                _retryAt = now + backoff;
                return Shorter(backoff);
        }
    }

    internal TimeSpan CurrentBackoff => _retryAt == default ? TimeSpan.Zero : _retryAt - _clock.GetUtcNow();

    private void Publish(OfficialFleetConnectedSnapshot snapshot)
    {
        Volatile.Write(ref _snapshot, snapshot);
        Deliver(snapshot);
    }

    private void Deliver(OfficialFleetConnectedSnapshot? snapshot)
    {
        try { _published(snapshot); } catch { /* A consumer cannot stop the watch. */ }
        Action<OfficialFleetConnectedSnapshot?>[] consumers;
        lock (_consumers) consumers = [.. _consumers];
        foreach (var consumer in consumers)
            try { consumer(snapshot); } catch { }
    }

    private void Clear()
    {
        _pendingSeen = null;
        _available = false;
        if (Interlocked.Exchange(ref _snapshot, null) is null) return;
        Deliver(null);
    }

    private static TimeSpan Shorter(TimeSpan value) =>
        value < TimeSpan.Zero ? TimeSpan.Zero : value < LocalRecheck ? value : LocalRecheck;

    private void Record(string value)
    {
        try { Diagnostic?.Invoke(value); } catch { }
    }

    private async Task RunAsync()
    {
        while (!_lifetime.IsCancellationRequested)
        {
            TimeSpan delay;
            try { delay = await PollOnceAsync(_lifetime.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { return; }
            catch { delay = LocalRecheck; }
            var wake = Volatile.Read(ref _wake);
            if (delay > TimeSpan.Zero && !wake.Task.IsCompleted)
            {
                try { await Task.WhenAny(wake.Task, Task.Delay(delay, _clock, _lifetime.Token)).ConfigureAwait(false); }
                catch (OperationCanceledException) { return; }
            }
            if (wake.Task.IsCompleted) Interlocked.CompareExchange(ref _wake,
                new(TaskCreationOptions.RunContinuationsAsynchronously), wake);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Interlocked.Exchange(ref _inFlight, null)?.Cancel();
        _lifetime.Cancel();
        Clear();
    }
}
