namespace StarBridge.HostRuntime.Overlay;

using StarBridge.HostRuntime.Notifications;

public sealed record MenuShortcutHintGrant(string Binding, Func<bool> IsCurrent);
public sealed record GameStartupSession(string State, int ProcessId = 0, DateTimeOffset? StartedAt = null);

/// <summary>One silent shortcut hint per observed game launch. Not a gameplay/identity reader.</summary>
public sealed class GameStartupHintRuntime : IDisposable
{
    private readonly Func<GameStartupSession> _game;
    private readonly Func<MenuShortcutHintGrant?> _shortcut;
    private readonly IDesktopNotificationSink _sink;
    private readonly Func<(string Locale, string Appearance, bool ReduceMotion)> _presentation;
    private readonly Func<DateTimeOffset> _now;
    private readonly GlobalQuietRuntime? _quiet;
    // A launch is its PID plus its start time when known, so a reused PID seen without an
    // observed exit (for example while the shortcut was unavailable) is still a new launch.
    // An unknown start time never splits one launch into two.
    private readonly Dictionary<int, DateTimeOffset?> _shown = [];
    private (int Pid, DateTimeOffset? StartedAt) _pending;
    private DateTimeOffset _detected;
    private bool _attempted;
    private volatile bool _disposed;
    public GameStartupHintRuntime(Func<GameStartupSession> game, Func<MenuShortcutHintGrant?> shortcut,
        IDesktopNotificationSink sink, Func<(string Locale, string Appearance, bool ReduceMotion)> presentation,
        Func<DateTimeOffset>? now = null, GlobalQuietRuntime? quiet = null)
    { _quiet = quiet; _game = game; _shortcut = shortcut; _sink = sink; _presentation = presentation; _now = now ?? (() => DateTimeOffset.UtcNow); }
    public async Task TickAsync(CancellationToken token = default)
    {
        if (_disposed) return;
        // No shortcut to advertise: the process list is not read at all.
        var grant = _shortcut();
        if (grant is null || !grant.IsCurrent()) return;
        var session = _game();
        if (session.State == "notRunning") { _pending = default; _attempted = false; _shown.Clear(); return; }
        if (session.State != "running" || session.ProcessId <= 0) return;
        var launch = (session.ProcessId, session.StartedAt);
        if (_shown.TryGetValue(launch.ProcessId, out var shownStart) && SameLaunch(shownStart, launch.StartedAt))
        {
            // Learn a start time read late, so a later reuse of this PID is told apart.
            if (shownStart is null && launch.StartedAt is not null) _shown[launch.ProcessId] = launch.StartedAt;
            return;
        }
        var now = _now();
        if (_pending.Pid != launch.ProcessId || !SameLaunch(_pending.StartedAt, launch.StartedAt))
        {
            // Unread while the shortcut was unavailable, a launch is still timed from the
            // game's own start, so an old launch is never advertised as new.
            _pending = launch;
            _attempted = false;
            _detected = launch.StartedAt is { } started && started <= now ? started : now;
        }
        else if (_pending.StartedAt is null && launch.StartedAt is { } learned)
        {
            // The start time arrived after the first sighting: the window follows the real start.
            _pending = launch;
            if (learned <= now && learned < _detected) _detected = learned;
        }
        if (_now() < _detected || _now() - _detected > TimeSpan.FromMinutes(5)) return;
        var pid = session.ProcessId;
        var admission = _quiet is null ? QuietAdmission.Allow :
            _attempted ? _quiet.Peek(QuietKind.StartupHint) : _quiet.Admit(QuietKind.StartupHint);
        _attempted = true;
        if (admission != QuietAdmission.Allow)
        {
            RememberLaunch(pid, launch.StartedAt);
            return;
        }
        bool Current() => !_disposed && _quiet?.Peek(QuietKind.StartupHint) is not (QuietAdmission.Hold or QuietAdmission.Drop) && grant.IsCurrent() && _game() is { State: "running" } current && current.ProcessId == pid;
        var view = _presentation();
        var notice = new DesktopNotification(Guid.NewGuid(), false, 0, 0, "fullContent", "topRight",
            view.Locale, view.Appearance, Current, view.ReduceMotion, BackgroundOnly: false,
            GameStartupHint: new(grant.Binding, pid)) { PresentUntil = _now().AddSeconds(8) };
        if (await _sink.TryPresentAsync(notice, token) && Current()) RememberLaunch(pid, launch.StartedAt);
    }

    private void RememberLaunch(int pid, DateTimeOffset? started)
    {
        // Bound this observer even if transient unknown states hide many successive launches.
        if (_shown.Count >= 16) _shown.Clear();
        _shown[pid] = started;
    }
    private static bool SameLaunch(DateTimeOffset? a, DateTimeOffset? b) => a is null || b is null || a == b;
    public void Dispose() => _disposed = true;
}

public sealed class GameStartupHintDriver : IDisposable
{
    private readonly CancellationTokenSource _stop = new();
    private readonly Task _work;
    public GameStartupHintDriver(GameStartupHintRuntime runtime) => _work = Run(runtime);
    private async Task Run(GameStartupHintRuntime runtime)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(1));
        try { while (await timer.WaitForNextTickAsync(_stop.Token)) { try { await runtime.TickAsync(_stop.Token); } catch (Exception) when (!_stop.IsCancellationRequested) { } } }
        catch (OperationCanceledException) when (_stop.IsCancellationRequested) { }
    }
    public void Dispose() { _stop.Cancel(); _ = _work.ContinueWith(_ => _stop.Dispose(), TaskScheduler.Default); }
}
