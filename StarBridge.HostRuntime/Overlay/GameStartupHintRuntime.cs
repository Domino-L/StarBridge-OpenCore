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
    private readonly Func<int, bool>? _isGameForeground;
    private readonly GlobalQuietRuntime? _quiet;
    private readonly Action<string>? _log;
    private readonly Dictionary<int, HintLog> _launchLogs = [];
    private HintLog? _activeLog;
    // A launch is its PID plus its start time when known, so a reused PID seen without an
    // observed exit (for example while the shortcut was unavailable) is still a new launch.
    // An unknown start time never splits one launch into two.
    private readonly Dictionary<int, DateTimeOffset?> _shown = [];
    private (int Pid, DateTimeOffset? StartedAt) _pending;
    private DateTimeOffset? _detected;
    private bool _attempted;
    private volatile bool _disposed;
    public GameStartupHintRuntime(Func<GameStartupSession> game, Func<MenuShortcutHintGrant?> shortcut,
        IDesktopNotificationSink sink, Func<(string Locale, string Appearance, bool ReduceMotion)> presentation,
        Func<DateTimeOffset>? now = null, GlobalQuietRuntime? quiet = null, Action<string>? log = null,
        Func<int, bool>? isGameForeground = null)
    {
        _isGameForeground = isGameForeground;
        _log = log;
        _activeLog = log is null ? null : new(log, null);
        _quiet = quiet;
        _game = game;
        _shortcut = shortcut;
        _sink = sink;
        _presentation = presentation;
        _now = now ?? (() => DateTimeOffset.UtcNow);
    }
    public async Task TickAsync(CancellationToken token = default)
    {
        if (_disposed) return;
        // No shortcut to advertise: the process list is not read at all.
        var grant = _shortcut();
        if (grant is null || !grant.IsCurrent()) { _activeLog?.Result("no-shortcut"); return; }
        var session = _game();
        if (session.State == "notRunning")
        {
            _pending = default; _detected = null; _attempted = false; _shown.Clear();
            if (_log != null && _launchLogs.Count > 0)
            {
                _launchLogs.Clear();
                _activeLog = new(_log, null);
            }
            _activeLog?.Result("game-state-notRunning");
            return;
        }
        if (session.State != "running" || session.ProcessId <= 0)
        {
            _activeLog?.Result(session.State == "running" ? "game-state-running" : "game-state-unknown");
            return;
        }
        var launch = (session.ProcessId, session.StartedAt);
        if (_log != null)
        {
            if (!_launchLogs.TryGetValue(launch.ProcessId, out var trace) || !SameLaunch(trace.StartedAt, launch.StartedAt))
            {
                // Bound history even when successive exits are hidden by unavailable observations.
                if (_launchLogs.Count >= 16 && !_launchLogs.ContainsKey(launch.ProcessId))
                    _launchLogs.Remove(_launchLogs.Keys.First());
                trace = new(_log, launch.StartedAt);
                _launchLogs[launch.ProcessId] = trace;
                trace.Write($"stage=launch pid={launch.ProcessId} startKnown={(launch.StartedAt.HasValue ? "true" : "false")}");
            }
            trace.StartedAt ??= launch.StartedAt;
            _activeLog = trace;
        }
        if (_shown.TryGetValue(launch.ProcessId, out var shownStart) && SameLaunch(shownStart, launch.StartedAt))
        {
            // Learn a start time read late, so a later reuse of this PID is told apart.
            if (shownStart is null && launch.StartedAt is not null) _shown[launch.ProcessId] = launch.StartedAt;
            return;
        }
        var now = _now();
        if (_pending.Pid != launch.ProcessId || !SameLaunch(_pending.StartedAt, launch.StartedAt))
        {
            _pending = launch;
            _attempted = false;
            var start = launch.StartedAt is { } started && started <= now ? started : now;
            _detected = _isGameForeground is null ? start : null;
            // Age is checked only at first sighting. Background time never ages an eligible launch out.
            if (_isGameForeground != null && now - start > TimeSpan.FromMinutes(5))
            {
                RememberLaunch(launch.ProcessId, launch.StartedAt);
                _activeLog?.Result("old-launch");
                return;
            }
        }
        else if (_pending.StartedAt is null && launch.StartedAt is { } learned)
        {
            // Learn identity for PID reuse. Only the legacy clock follows a late start time.
            _pending = launch;
            if (_isGameForeground is null && learned <= now && learned < _detected) _detected = learned;
        }
        if (_detected is null && _isGameForeground != null)
        {
            if (!_isGameForeground(launch.ProcessId))
            {
                _activeLog?.Result("waiting-foreground");
                return;
            }
            _detected = now;
            _activeLog?.Write("stage=foreground");
        }
        if (_now() < _detected || _now() - _detected > TimeSpan.FromMinutes(5))
        {
            _activeLog?.Result("window-expired");
            return;
        }
        var pid = session.ProcessId;
        var admission = _quiet is null ? QuietAdmission.Allow :
            _attempted ? _quiet.Peek(QuietKind.StartupHint) : _quiet.Admit(QuietKind.StartupHint);
        _attempted = true;
        if (admission != QuietAdmission.Allow)
        {
            RememberLaunch(pid, launch.StartedAt);
            _activeLog?.Result("quiet-" + admission);
            return;
        }
        bool Current() => !_disposed && _quiet?.Peek(QuietKind.StartupHint) is not (QuietAdmission.Hold or QuietAdmission.Drop) && grant.IsCurrent() && _game() is { State: "running" } current && current.ProcessId == pid;
        var view = _presentation();
        var notice = new DesktopNotification(Guid.NewGuid(), false, 0, 0, "fullContent", "topRight",
            view.Locale, view.Appearance, Current, view.ReduceMotion, BackgroundOnly: false,
            GameStartupHint: new(grant.Binding, pid)) { PresentUntil = _now().AddSeconds(8) };
        if (_activeLog is not { } log)
        {
            if (await _sink.TryPresentAsync(notice, token) && Current()) RememberLaunch(pid, launch.StartedAt);
            return;
        }
        // A celebration can defer a submitted card. Only windowShown confirms that queue drained.
        var queued = false;
        notice = notice with { Diagnostic = outcome =>
        {
            if (outcome == "queued") queued = true;
            else if (queued)
            {
                queued = false;
                if (outcome == "windowShown") log.Result("shown");
                else log.Refused(outcome switch {
                    "expired" => "not-current", "showFailed" => "show-failed", _ => outcome
                });
            }
        }};
        var result = await _sink.TryPresentDetailedAsync(notice, token);
        if (!result.Submitted) log.Refused(result.Reason);
        else if (Current())
        {
            RememberLaunch(pid, launch.StartedAt);
            if (result.DiagnosticOutcome != "queued") log.Result("shown");
        }
        else log.Refused("not-current");
    }

    private sealed class HintLog(Action<string> write, DateTimeOffset? start)
    {
        internal DateTimeOffset? StartedAt = start;
        private int _lines;
        private string? _last;
        internal void Result(string result) => Write("result=" + result);
        internal void Refused(string reason) => Result("sink-refused reason=" + SafeReason(reason));
        internal void Write(string message)
        {
            lock (this)
            {
                if (_lines >= 20 || message == _last) return;
                _last = message;
                _lines++;
                try { write("startup-hint | " + message); } catch { /* Best effort only. */ }
            }
        }

        private static string SafeReason(string reason)
        {
            const string foreground = "game-not-foreground fg=";
            const string shell = "shell-state-";
            if (reason is "not-current" or "do-not-disturb" or "queueFull" or "show-failed" or
                "desktop-input-desktop-unavailable" or "desktop-secure-or-inactive-desktop" or
                "desktop-unavailable" or "shell-state-unavailable") return reason;
            if (reason.StartsWith(shell, StringComparison.Ordinal) && int.TryParse(reason.AsSpan(shell.Length), out var state))
                return shell + state;
            if (!reason.StartsWith(foreground, StringComparison.Ordinal)) return "unavailable";
            var name = reason[foreground.Length..];
            return foreground + (name.Length is > 0 and <= 128 &&
                name.All(c => char.IsLetterOrDigit(c) || c is '_' or '-' or '.') ? name : "unknown");
        }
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
