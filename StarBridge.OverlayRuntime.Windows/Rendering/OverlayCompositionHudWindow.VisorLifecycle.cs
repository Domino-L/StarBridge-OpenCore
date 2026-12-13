using StarBridge.Core.Overlay;
using System.Windows.Threading;

namespace StarBridge.Desktop;

internal sealed partial class OverlayCompositionHudWindow
{
    // Render thread only. Closing belongs to closing the overlay, never to
    // replacing its look. Start the incoming opening on the selection frame.
    private OverlayVisorScene AnimateVisorAppearanceChange(OverlayVisorScene scene, double now)
    {
        if (_visorClosing) return scene;
        var changed = scene.Style.Appearance != _visorAppearance;
        var motion = VisorMotion && VisorTransitionAllowed(scene.Style.Appearance);
        if (!changed)
        {
            // Preview may explicitly request an opening while the persisted
            // startup switch is off. Only reduced motion cancels that timeline.
            if (VisorModuleMotion) return scene;
            _visorOpenPending = _visorOpenAwaitsScheduler = false;
            _visorOpenAt = double.NegativeInfinity;
            _visorCloseAt = double.PositiveInfinity;
            return scene with { OpenAt = _visorOpenAt, CloseAt = _visorCloseAt };
        }

        ClearVisorVisibilityMotion();
        _visorOpenPending = _visorOpenAwaitsScheduler = false;
        _visorCloseAt = double.PositiveInfinity;
        _visorOpenAt = _isVisible && FirstFrameCommitted && motion ? now : double.NegativeInfinity;
        if (double.IsFinite(_visorOpenAt))
            _frameScheduler?.Start(_adaptiveFramePacer.Resolve(
                ResolveStartupTransitionFramesPerSecond(_settings.StartupTransitionFrameRate), Environment.TickCount64));
        return scene with
        {
            OpenAt = _visorOpenAt, CloseAt = _visorCloseAt,
            HideAt = double.NegativeInfinity, RestoreAt = double.NegativeInfinity, RestoreFromHidden = false,
        };
    }

    // The visor's own open and close (user, 11-10: "转场动画应该做专属的"; "头盔上线", closing "反着收回"). It replaces the
    // shared startup cover for the visor, and follows the existing startup transition switch and reduced motion.
    private bool _visorOpenPending, _visorClosing, _visorOpenAwaitsScheduler;
    private double _visorOpenAt = double.NegativeInfinity, _visorCloseAt = double.PositiveInfinity;
    private const double MaximumVisibilityHideDelay = 0.5;
    // User 11-22 (D25, 甲): a temporary hide goes at once; only the restore animates. The fold-before-hide path stays for tests.
    private const bool VisorFoldBeforeHide = false;
    // Render dispatcher only. Retain the last presented scene when the rally is handed to the standalone window.
    private OverlayVisorScene? _visorLastScene;
    private volatile int _visorHideVersion;
    private int _preparedVisorHideVersion;
    private int _completedVisorHideVersion;
    private int _restoredNativeHideVersion;
    private bool _visorHideFrameFinished;
    private bool _visorVisibilityHidden, _visorRestorePending, _visorRestoreFromHidden;
    private double _visorHideRequestedAt;
    private double _visorHideAt = double.NegativeInfinity, _visorRestoreAt = double.NegativeInfinity;
    private bool VisorTemporarilyHidden => _visorVisibilityHidden ||
        (_nativeHideCompletion is { } hide && hide.Version != _restoredNativeHideVersion);
    /// <summary>The time zone must be read again before the next minute is armed (start, clock refresh, clock notice, hidden).</summary>
    private bool _visorZoneStale = true;
    /// <summary>The appearance of the last visor frame (render thread writes, the owner thread reads for the band window's close).</summary>
    private volatile OverlayVisorAppearance _visorAppearance;
    /// <summary>
    /// False from Show until the first visor frame. That frame sets the baseline look instead of being taken for an
    /// appearance change: <see cref="_visorAppearance"/> starts as Default, so a fresh Show with 裁决 or 夜影 used to
    /// play Default's close before its own opening (user report 11-28).
    /// </summary>
    private volatile bool _visorDrawnSinceShow;
    /// <summary>Tests only: the visor drawn with this appearance instead of the settings'.</summary>
    private OverlayVisorAppearance? _visorAppearanceOverride;
    internal OverlayVisorAppearance? VisorAppearanceOverride
    {
        get => _visorAppearanceOverride;
        set
        {
            if (VisorMusicSource is null)
            {
                _visorAppearanceOverride = value;
                return;
            }

            lock (_visorMusicGate)
            {
                var previousAppearance = SettingsVisorAppearance;
                _visorAppearanceOverride = value;
                if (previousAppearance == OverlayVisorAppearance.Alternate3 &&
                    SettingsVisorAppearance != OverlayVisorAppearance.Alternate3)
                    InvalidateVisorMusic();
            }
        }
    }
    /// <summary>The look the settings ask for (W5: the saved visor appearance, already checked as owned when drawn).</summary>
    private OverlayVisorAppearance SettingsVisorAppearance => VisorAppearanceOverride ?? OverlaySkinCatalog.VisorAppearanceOf(_settings);
    internal bool? VisorModuleMotionOverride { get; set; }
    internal bool? VisorFoldBeforeHideOverride { get; set; }
    private bool VisorModuleMotion => VisorModuleMotionOverride ?? UiMotion.IsEnabled;
    /// <summary>The armed refresh is a module clock's minute (false: only an appearance's wake).</summary>
    private bool _visorRefreshIsClock = true;
    private EventHandler? _visorCloseOnShutdown;
    private DispatcherTimer? _visorCloseTimer, _visorCloseFallback;
    private bool VisorMotion => VisorSelected && _settings.EnableStartupTransition && UiMotion.IsEnabled;
    private bool VisorTransitionAllowed(OverlayVisorAppearance appearance) =>
        !OverlayVisorRenderer.HasExactTransition(appearance) ||
        VisorModuleMotion;

    private bool VisorIntroBusy(double now) => VisorTransitionAllowed(_visorAppearance) &&
        OverlayVisorRenderer.IntroBusy(_visorAppearance, _visorOpenAt, _visorCloseAt, now);

    private bool VisorVisibilityMotionEnabled =>
        _settings.AnimationFrameRate != OverlayAnimationFrameRate.Off &&
        _state is { VisorStyle: true, AnimationFrameRate: not OverlayAnimationFrameRate.Off } &&
        _visorAppearance == SettingsVisorAppearance &&
        OverlayVisorRenderer.SupportsVisibilityMotion(_visorAppearance, VisorModuleMotion) &&
        !_visorClosing;

    private bool PrepareVisorHide(double at)
    {
        var now = VisorNow;
        if (_glowDevicePathDisabled || _visorLastScene is null || !VisorVisibilityMotionEnabled ||
            _visorOpenPending || _visorOpenAwaitsScheduler || OverlayVisorRenderer.IntroBusy(_visorOpenAt, _visorCloseAt, now))
        {
            ClearVisorVisibilityMotion();
            return false;
        }
        _visorRestorePending = true;
        _visorRestoreFromHidden = false;
        if (_visorHideVersion == 0) _visorHideAt = at;
        return true;
    }

    private bool TryBeginVisorHide(int version, double requestedAt)
    {
        _preparedVisorHideVersion = version;
        var now = VisorNow;
        var canFold = now < requestedAt + MaximumVisibilityHideDelay && !VisorTemporarilyHidden && NativeWindowIsVisible;
        if (!PrepareVisorHide(canFold ? now : requestedAt) || !canFold) return false;

        ObserveCalmVisibility(false);
        _visorHideRequestedAt = requestedAt;
        _visorHideVersion = version;
        _visorHideFrameFinished = false;
        _frameScheduler?.Start(ResolveMotionFramesPerSecond(_settings.AnimationFrameRate));
        return true;
    }

    private void CompleteVisorHide(int version, double requestedAt)
    {
        if (_disposed || _isVisible || Volatile.Read(ref _visibilityVersion) != version || _completedVisorHideVersion == version) return;
        // Native completion can be queued before the render-side hide request.
        if (_preparedVisorHideVersion != version) PrepareVisorHide(requestedAt);
        _completedVisorHideVersion = version;
        _visorVisibilityHidden = true;
        ClearPendingVisorHide();
        _visorLastScene = null;
        ScheduleVisorRefresh(null);
        _visorRenderer?.PauseAppearanceMotion();
        _frameScheduler?.Stop();
        ObserveCalmVisibility(false);
        ResetExtendedAppearanceLifecycle();
    }

    private void BeginVisorRestore()
    {
        var wasHidden = VisorTemporarilyHidden;
        if (_nativeHideCompletion is { } hide && hide.Version != _restoredNativeHideVersion)
        {
            if (_preparedVisorHideVersion != hide.Version && _completedVisorHideVersion != hide.Version)
                PrepareVisorHide(hide.RequestedAt);
            _restoredNativeHideVersion = hide.Version;
        }
        _visorVisibilityHidden = false;
        if (!_visorRestorePending || !VisorVisibilityMotionEnabled)
        {
            ClearVisorVisibilityMotion();
            return;
        }
        ClearPendingVisorHide();
        _visorRestorePending = false;
        _visorRestoreFromHidden = wasHidden;
        _visorRestoreAt = VisorNow;
    }

    private void ClearPendingVisorHide()
    {
        _visorHideVersion = 0;
        _visorHideFrameFinished = false;
    }

    private void ClearVisorVisibilityMotion()
    {
        ClearPendingVisorHide();
        _visorRestorePending = _visorRestoreFromHidden = false;
        _visorHideAt = _visorRestoreAt = double.NegativeInfinity;
        _visorLastScene = null;
    }

    /// <summary>Show: the opening starts with the first visor frame; event cards wait until it is done.</summary>
    private bool TryBeginVisorIntro(ref bool started, ref double durationMs)
    {
        if (!VisorMotion || !VisorTransitionAllowed(SettingsVisorAppearance)) return false;
        _visorOpenPending = true;
        started = true;
        durationMs = OverlayVisorRenderer.Durations.Open * 1000;
        return true;
    }

    /// <summary>
    /// Close: a shown visor plays the closing, then disposes. A window never shown, or with motion off, closes at once (the
    /// caller then disposes). Returns true when the closing took over (or the window is already closing or closed).
    /// </summary>
    private bool TryBeginVisorClose(bool? motionEnabled = null)
    {
        var dispatcher = _renderDispatcher;
        lock (_disposeLock)
        {
            if (_disposed || _visorClosing) return true;
            if (!(motionEnabled ?? VisorMotion) || !VisorTransitionAllowed(_visorAppearance) || !_isVisible || _visorHideVersion != 0 ||
                !FirstFrameCommitted || dispatcher is null || dispatcher.HasShutdownStarted ||
                dispatcher.HasShutdownFinished || _ownerDispatcher.HasShutdownStarted || _ownerDispatcher.HasShutdownFinished)
                return false;
            _visorClosing = true;
        }
        // the owner thread is going away: clean up here (a Dispose from another thread may have queued its cleanup too late)
        _visorCloseOnShutdown = (_, _) => { StopVisorCloseTimers(); Dispose(); };
        _ownerDispatcher.ShutdownStarted += _visorCloseOnShutdown;
        // a backstop in case the render thread never starts the closing
        _visorCloseFallback = StartOwnerTimer(OverlayVisorRenderer.Durations.Close + 1.0);
        dispatcher.BeginInvoke(() =>
        {
            if (_disposed || _renderThreadDisposed) return;
            ScheduleVisorRefresh(null);
            _visorCloseAt = VisorNow;
            _frameScheduler?.Start(_adaptiveFramePacer.Resolve(
                ResolveStartupTransitionFramesPerSecond(_settings.StartupTransitionFrameRate), Environment.TickCount64));
            DrawFrame();
            // the closing has started: dispose once it has played (counted from here, not from Close)
            _ownerDispatcher.BeginInvoke(() =>
            {
                if (_disposed) return;
                _visorCloseTimer = StartOwnerTimer(OverlayVisorRenderer.Durations.Close + 0.12);
            });
        }, DispatcherPriority.Send);
        return true;
    }

    /// <summary>
    /// The standalone rally band's window closing because the rally ended (cleared or due): a look whose band has a disappear of its
    /// own (夜影) with motion on lets the band play it, then disposes; the visor's closing never plays in the band window. The default
    /// look, 裁决 (no band disappear of its own yet) or motion off close at once. Every other reason to close (menu, game in the
    /// background, the overlay taking the band over) uses Close and goes at once.
    /// </summary>
    /// <param name="motionEnabled">Tests only: the motion policy instead of the system's.</param>
    internal void CloseAfterBand(bool? motionEnabled = null)
    {
        // 11-29 (user: "夜影也有那个召集带出转场的问题"): the band window never plays the visor's closing. The rally was cleared just
        // before (ClearRally), so a look whose band disappears on its own draws that as its notice going; the window waits for it.
        if (BandDisappearsOnClose(_visorAppearance, motionEnabled ?? UiMotion.IsEnabled) && TryBeginBandFade()) return;
        Close();
    }

    /// <summary>True while the band window waits for its band's own disappear before it goes (never the visor's closing).</summary>
    private bool _bandFading;

    private bool TryBeginBandFade()
    {
        lock (_disposeLock)
        {
            if (_disposed || _visorClosing || _bandFading) return true;
            if (!_isVisible || !FirstFrameCommitted || _ownerDispatcher.HasShutdownStarted || _ownerDispatcher.HasShutdownFinished)
                return false;
            _bandFading = true;
        }
        _visorCloseOnShutdown = (_, _) => { StopVisorCloseTimers(); Dispose(); };
        _ownerDispatcher.ShutdownStarted += _visorCloseOnShutdown;
        _visorCloseTimer = StartOwnerTimer(OverlayVisorRenderer.BandDisappearSeconds(_visorAppearance));
        return true;
    }

    /// <summary>
    /// Whether the band window's close waits for the band's disappear: a look whose band has a disappear of its own (夜影), motion
    /// on. 11-29 (user: "裁决的召集需要优化，现在试听召集结束后会把关闭转场带出来"): 裁决's closing is the full-screen close and the
    /// default look has none, so both go at once.
    /// </summary>
    internal static bool BandDisappearsOnClose(OverlayVisorAppearance appearance, bool motion) =>
        motion && OverlayVisorRenderer.HasOwnBandDisappear(appearance);

    /// <summary>
    /// Render thread, once the frame scheduler exists: an opening that began on a frame drawn before the window was shown
    /// starts again from here (that frame was its all but empty first moment) and gets its frames.
    /// </summary>
    private void StartVisorOpeningFrames()
    {
        if (!_visorOpenAwaitsScheduler || _frameScheduler is null) return;
        _visorOpenAwaitsScheduler = false;
        if (_visorClosing || _disposed || _renderThreadDisposed) return;
        _visorOpenAt = VisorNow;
        _frameScheduler.Start(_adaptiveFramePacer.Resolve(
            ResolveStartupTransitionFramesPerSecond(_settings.StartupTransitionFrameRate), Environment.TickCount64));
    }

    /// <summary>An owner-thread timer that disposes the window once (whichever of the closing timers fires first).</summary>
    private DispatcherTimer StartOwnerTimer(double seconds)
    {
        var timer = new DispatcherTimer(DispatcherPriority.Normal, _ownerDispatcher) { Interval = TimeSpan.FromSeconds(seconds) };
        timer.Tick += (_, _) => Dispose();
        timer.Start();
        return timer;
    }

    /// <summary>Stops the closing timers and the shutdown hook (owner thread); called from Dispose.</summary>
    private void StopVisorCloseTimers()
    {
        _visorCloseTimer?.Stop(); _visorCloseTimer = null;
        _visorCloseFallback?.Stop(); _visorCloseFallback = null;
        if (_visorCloseOnShutdown is { } handler) _ownerDispatcher.ShutdownStarted -= handler;
        _visorCloseOnShutdown = null;
    }

}
