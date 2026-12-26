namespace StarBridge.HostRuntime.Auth;

// Only the three newest RTDIAG failures can affect the rolling threshold.
internal sealed class RealtimeTakeoverHint(TimeProvider clock, Func<string> timeZoneId) : IDisposable
{
    internal const int Threshold = 3;
    internal static readonly TimeSpan Window = TimeSpan.FromMinutes(5);
    private readonly object _gate = new();
    private readonly Queue<long> _recent = new(Threshold);
    private ITimer? _expiry;
    private bool _eligible;
    private bool _disposed;
    internal event Action? Changed;
    internal bool Visible { get { lock (_gate) return _expiry is not null; } }

    internal void Select(NetworkPath path)
    {
        bool notify;
        lock (_gate)
        {
            if (_disposed) return;
            _eligible = (path.SystemProxy || path.Kind == NetworkPathKind.Virtual) &&
                timeZoneId() == "China Standard Time";
            _recent.Clear();
            notify = Update(clock.GetTimestamp());
        }
        if (notify) Changed?.Invoke();
    }

    internal void Failed(long timestamp) => Refresh(timestamp);

    private void Refresh(long? failure)
    {
        bool notify;
        lock (_gate)
        {
            if (_disposed || !_eligible) return;
            if (failure.HasValue)
            {
                if (_recent.Count == Threshold) _recent.Dequeue();
                _recent.Enqueue(failure.Value);
            }
            notify = Update(clock.GetTimestamp());
        }
        if (notify) Changed?.Invoke();
    }

    private bool Update(long now)
    {
        var wasVisible = _expiry is not null;
        while (_recent.TryPeek(out var oldest) && clock.GetElapsedTime(oldest, now) >= Window)
            _recent.Dequeue();
        if (_recent.Count == Threshold)
        {
            var remaining = Window - clock.GetElapsedTime(_recent.Peek(), now);
            _expiry ??= clock.CreateTimer(_ => Refresh(null), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            _expiry.Change(TimeSpan.FromMilliseconds(Math.Ceiling(remaining.TotalMilliseconds)), Timeout.InfiniteTimeSpan);
        }
        else
        {
            _expiry?.Dispose();
            _expiry = null;
        }
        return wasVisible != (_expiry is not null);
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _recent.Clear();
            _expiry?.Dispose();
            _expiry = null;
        }
    }
}
