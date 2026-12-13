namespace StarBridge.HostRuntime.Notifications;

// D413 step 1: SCM Core pushes an empty social.chat.changed after every group,
// room or private message. A busy group can push many per second; the client
// only needs to know "something changed". The first hint publishes at once, later
// hints inside the window collapse into one trailing publish at the window's end.
// Carries no space key, message or count: the client rereads with its own
// authority. Generation is checked again by the publisher.
internal sealed class SocialChatHintCoalescer(Action<long> publish, TimeProvider? time = null) : IDisposable
{
    internal static readonly TimeSpan Window = TimeSpan.FromSeconds(2);
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly object _gate = new();
    private ITimer? _timer;
    private long? _trailing;
    private bool _disposed;

    internal void Hint(long generation)
    {
        lock (_gate)
        {
            if (_disposed) return;
            if (_timer is not null) { _trailing = generation; return; }
            _timer = _time.CreateTimer(_ => Elapsed(), null, Window, Timeout.InfiniteTimeSpan);
        }
        publish(generation);
    }

    private void Elapsed()
    {
        long? trailing;
        lock (_gate)
        {
            if (_disposed) return;
            trailing = _trailing;
            _trailing = null;
            _timer?.Dispose();
            // A trailing publish opens a fresh window, so a steady stream still
            // publishes at most once per window.
            _timer = trailing is null ? null : _time.CreateTimer(_ => Elapsed(), null, Window, Timeout.InfiniteTimeSpan);
        }
        if (trailing is { } generation) publish(generation);
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _timer?.Dispose();
            _timer = null;
            _trailing = null;
        }
    }
}
