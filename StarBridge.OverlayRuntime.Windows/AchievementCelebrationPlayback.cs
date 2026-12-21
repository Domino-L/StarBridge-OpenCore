namespace StarBridge.OverlayRuntime.Windows;

using StarBridge.HostRuntime.Achievements;

// The schedule is independent of HWNDs so desktop transitions can be replayed
// without opening a window, producing sound or manufacturing cloud awards.
internal interface IAchievementCelebrationSurface : IDisposable
{
    // A simple playback substitute can model its whole lifetime as entry.
    double EntryMilliseconds => LifetimeMilliseconds;
    double LifetimeMilliseconds { get; }
    bool IsVisible { get; }
    void Show();
    void Hide();
    void Advance(double elapsed, int remaining);
    void UpdatePosition();
}

internal sealed class AchievementCelebrationPlayback(
    Func<AchievementCelebration, IAchievementCelebrationSurface?> create,
    Func<bool> allowed, Func<AchievementCelebration, Func<bool>, bool> play, Action stop,
    AchievementCelebrationActivity? activity = null, Func<bool>? gameForeground = null) : IDisposable
{
    internal const double ForegroundBacklogGapMilliseconds = 30_000;
    internal const double CardGapMilliseconds = 220;
    private readonly LinkedList<AchievementCelebration> _pending = new();
    private IAchievementCelebrationSurface? _surface;
    private AchievementCelebration? _notice;
    private double _elapsed, _gap;
    private double _sinceBacklog = ForegroundBacklogGapMilliseconds;
    private bool _wasPaused;
    private bool _soundEnabled;
    private bool _disposed;
    private bool _protectedGap;
    private readonly HashSet<string> _receipts = new(StringComparer.Ordinal);
    internal bool HasActive => _surface is not null;
    internal void Submit(AchievementCelebration notice) => SubmitCore(notice, accepted: false);
    // Native's synchronous boundary has checked this receipt before posting to the STA.
    internal void SubmitAccepted(AchievementCelebration notice) => SubmitCore(notice, accepted: true);
    private void SubmitCore(AchievementCelebration notice, bool accepted)
    {
        if (_disposed || !notice.CanPresent || !notice.IsCurrent()) return;
        if (!accepted && !notice.TryAcceptReceipt()) return;
        if (notice.Receipt is { } receipt && !_receipts.Add(receipt)) return;
        if (notice.Backlog || IsOwn(notice))
        {
            for (var node = _pending.First; node is not null; node = node.Next)
            {
                var queued = node.Value;
                if ((!notice.Backlog && queued.Backlog) ||
                    (notice.Backlog == queued.Backlog && (queued.Backlog || IsOwn(queued)) && notice.EarnedAt < queued.EarnedAt))
                {
                    _pending.AddBefore(node, notice);
                    return;
                }
            }
        }
        _pending.AddLast(notice);
    }
    private static bool IsOwn(AchievementCelebration notice) => notice.Receipt?.StartsWith("own:", StringComparison.Ordinal) == true;
    internal void Advance(double delta)
    {
        if (_disposed) return;
        try { AdvanceCore(double.IsFinite(delta) ? Math.Max(0, delta) : 0); }
        catch
        {
            // A transient HWND failure does not consume a trusted earned receipt.
            var interrupted = _notice;
            try { Remove(); }
            finally
            {
                if (interrupted is not null && interrupted.IsCurrent() && !_pending.Contains(interrupted))
                    _pending.AddFirst(interrupted);
                _protectedGap = false; _gap = 250;
            }
        }
        finally { activity?.Report(_surface is not null || _protectedGap && _pending.Any(p => p.IsCurrent())); }
    }
    private void AdvanceCore(double delta)
    {
        if (_notice is not null && !_notice.IsCurrent()) Remove();
        while (_pending.First is { } retired && !retired.Value.IsCurrent()) _pending.RemoveFirst();
        if (delta > 1000)
        {
            // The dispatcher may have slept without observing the lock transition.
            // Do not charge time nobody could read against the remaining display.
            _wasPaused = true;
            Pause(); return;
        }
        if (!allowed())
        {
            _wasPaused = true;
            Pause(); return;
        }
        var resumed = _wasPaused;
        if (!resumed) _sinceBacklog = Math.Min(ForegroundBacklogGapMilliseconds, _sinceBacklog + delta);
        _wasPaused = false;
        if (_surface is not null)
        {
            if (!_surface.IsVisible)
            {
                var restartEntrance = _elapsed < _surface.EntryMilliseconds;
                if (restartEntrance) _elapsed = 0;
                _surface.UpdatePosition();
                _surface.Advance(_elapsed, _pending.Count);
                _surface.Show();
                if (restartEntrance) Play();
                return; // Do not count the unlocking interval as visible dwell.
            }
            _elapsed += delta;
            _surface.Advance(_elapsed, _pending.Count);
            _surface.UpdatePosition();
            if (_elapsed >= _surface.LifetimeMilliseconds)
            {
                // The whole visible dwell has elapsed (paused time is not counted):
                // only now is the unlock recorded as celebrated (build 105).
                var shown = _notice;
                Remove(); _gap = CardGapMilliseconds; _protectedGap = true;
                if (shown?.Backlog == true) _sinceBacklog = 0;
                shown?.MarkPresented();
            }
            return;
        }
        // The first tick after a pause straddles the unlock; for own cards it does not
        // spend the short gap either (R1 P2-2). SCM cards keep their 0.7.3 timing.
        var ownNext = _pending.First?.Value.Receipt?.StartsWith("own:", StringComparison.Ordinal) == true;
        if (!(resumed && ownNext)) _gap = Math.Max(0, _gap - delta);
        if (_gap > 0) return;
        _protectedGap = false;
        var waitForBacklog = _pending.First?.Value.Backlog == true &&
            _sinceBacklog < ForegroundBacklogGapMilliseconds && gameForeground?.Invoke() == true;
        for (var node = _pending.First; node is not null;)
        {
            var next = node.Value;
            if (!next.IsCurrent())
            {
                var retired = node;
                node = node.Next;
                _pending.Remove(retired);
                continue;
            }
            // A queued card may have waited through a settings change or a locked desktop.
            var reminders = next.Reminders;
            if (!reminders.Card)
            {
                var suppressed = node;
                node = node.Next;
                _pending.Remove(suppressed);
                next.MarkSuppressed();
                continue;
            }
            if (waitForBacklog && next.Backlog) { node = node.Next; continue; }
            var surface = create(next);
            if (surface is null) { _protectedGap = false; _gap = 250; return; }
            if (!next.IsCurrent() || !allowed()) { _protectedGap = false; surface.Dispose(); return; }
            _surface = surface; _notice = next; _elapsed = 0; _soundEnabled = reminders.Sound;
            _protectedGap = false; activity?.Report(true);
            surface.Advance(0, _pending.Count - 1); surface.Show();
            _pending.Remove(node); // Commit only after presentation actually started.
            Play();
            break;
        }
    }
    private void Play()
    {
        if (!_soundEnabled || _notice is not { } notice) return;
        play(notice, () => !_disposed && notice.IsCurrent() && allowed());
    }
    private void Pause()
    {
        if (_surface?.IsVisible != true) return;
        _surface.Hide(); stop();
    }
    private void Remove()
    {
        var surface = _surface;
        _surface = null; _notice = null;
        if (surface is not null)
        {
            try { surface.Dispose(); } catch { /* Cleanup cannot consume the trusted receipt. */ }
            finally { try { stop(); } catch { /* Release visual ownership even if the output failed. */ } }
        }
    }
    internal void Suppress()
    {
        if (_notice is { } current && current.IsCurrent()) current.MarkSuppressed();
        foreach (var notice in _pending)
            if (notice.IsCurrent() && !ReferenceEquals(notice, _notice)) notice.MarkSuppressed();
        Clear();
    }

    internal void Clear()
    {
        try { _pending.Clear(); _receipts.Clear(); Remove(); }
        finally
        {
            _gap = 0; _protectedGap = false; _wasPaused = false;
            _sinceBacklog = ForegroundBacklogGapMilliseconds;
            activity?.Report(false);
        }
    }
    public void Dispose() { if (_disposed) return; _disposed = true; try { Clear(); } finally { activity?.Report(false); } }
}
