using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using StarBridge.Core.Presence;
using SharpGen.Runtime;
using Vortice;
using Vortice.DCommon;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectComposition;
using Vortice.DirectWrite;
using Vortice.DXGI;
using Vortice.Mathematics;
using D2DFactoryType = Vortice.Direct2D1.FactoryType;
using D2DTextAntialiasMode = Vortice.Direct2D1.TextAntialiasMode;
using D3DFeatureLevel = Vortice.Direct3D.FeatureLevel;
using D3D11Api = Vortice.Direct3D11.D3D11;
using DCompApi = Vortice.DirectComposition.DComp;
using DWriteFontStretch = Vortice.DirectWrite.FontStretch;
using DWriteFontStyle = Vortice.DirectWrite.FontStyle;
using DWriteFontWeight = Vortice.DirectWrite.FontWeight;
using DWriteFactoryType = Vortice.DirectWrite.FactoryType;
using DWriteTextAlignment = Vortice.DirectWrite.TextAlignment;
using DxgiAlphaMode = Vortice.DXGI.AlphaMode;
using DxgiFormat = Vortice.DXGI.Format;
using WpfRect = System.Windows.Rect;
using WpfVisibility = System.Windows.Visibility;

namespace StarBridge.Desktop;

internal sealed partial class OverlayCompositionHudWindow : IOverlayHost, IDisposable
{
    private const int WsPopup = unchecked((int)0x80000000);
    private const int WsVisible = 0x10000000;
    private const int SwHide = 0;
    private const int SwShowna = 8;
    private const int WmNcHitTest = 0x0084;
    private const int WmMouseActivate = 0x0021;
    private const int WmMouseMove = 0x0200;
    private const int WmLButtonDown = 0x0201;
    private const int WmLButtonUp = 0x0202;
    private const int WmRButtonDown = 0x0204;
    private const int WmRButtonUp = 0x0205;
    private const int WmMButtonDown = 0x0207;
    private const int WmMButtonUp = 0x0208;
    private const int WmMouseWheel = 0x020A;
    private const int WmXButtonDown = 0x020B;
    private const int WmXButtonUp = 0x020C;
    private const int HtTransparent = -1;
    private const int MaNoActivate = 3;
    private const double EventSlideMs = 260;
    private const double EventFlowFrameMs = 1000.0 / 30.0;
    private const double ContentRevealMs = 360;
    private const double ContentRevealMaxDelayMs = 150;
    private const float ContentRevealOffsetY = 10.0f;
    private const float PanelFrameInset = 0.0f;
    private const float PanelChromeInset = 11.0f;
    private const float PanelCornerDiagonalOpacity = 0.82f;
    private const float PanelCornerDiagonalStrokeWidth = 1.32f;
    private const float PanelCornerLineOpacity = 0.66f;
    private const float PanelCornerLineStrokeWidth = 1.0f;
    private const int SlowOperationThresholdMs = 80;
    // Local diagnostics have observed otherwise-successful DirectComposition
    // cold starts taking just over three seconds under GPU contention.
    internal const int StartupReadyTimeoutMilliseconds = 5000;
    private readonly Dispatcher _ownerDispatcher;
    private readonly ManualResetEventSlim _started = new(false);
    private readonly object _disposeLock = new();
    private readonly OverlayViewModel _viewModel;
    private readonly OverlayAdaptiveFramePacer _adaptiveFramePacer = new();
    private readonly DateTimeOffset _frameClockStartedAtUtc = DateTimeOffset.UtcNow;
    private readonly Stopwatch _frameClock = Stopwatch.StartNew();

    private IEnumerable<OverlayLayoutItem> _layout;
    private OverlayDisplaySettings _settings;
    private string _language;
    private WpfRect _surfaceBounds;
    private OverlayStartupTransitionContext _startupTransitionContext;
    private double _dpiScaleX;
    private double _dpiScaleY;
    private double _renderDpiScaleX;
    private double _renderDpiScaleY;
    private double? _targetDpiScale;
    private Thread? _thread;
    private Dispatcher? _renderDispatcher;
    private Exception? _startupException;
    private volatile bool _disposed;
    private bool _renderThreadDisposed;
    private volatile bool _isVisible;
    private int _visibilityHideCalls;
    internal int VisibilityHideCalls => Volatile.Read(ref _visibilityHideCalls);

    private void HideNativeWindow(IntPtr handle)
    {
        ShowWindow(handle, SwHide);
        Interlocked.Increment(ref _visibilityHideCalls);
    }
    private int _firstFrameCommitted;
    // how many frames were asked to draw (counts only; tests read it to see a refresh reach the draw)
    private int _drawFrameCalls;
    private int _committedFrameCount;
    private OverlayModulePresentation? _projectedModules;
    private bool _coalescingChatColorRefresh;
    private DispatcherTimer? _delayedEventRevealTimer;
    private DispatcherTimer? _hitTraceTimer;
    private DispatcherTimer? _topmostGuardTimer;

    private HwndSource? _source;
    private OverlayFrameScheduler? _frameScheduler;
    private ID3D11Device? _d3dDevice;
    private IDXGIDevice? _dxgiDevice;
    private ID2D1Device? _d2dDevice;
    private ID2D1DeviceContext? _d2dDeviceContext;
    private IDCompositionDevice? _compositionDevice;
    private IDCompositionTarget? _target;
    private IDCompositionVisual? _rootVisual;
    private IDCompositionSurface? _surface;
    private ID2D1Factory1? _d2dFactory;
    private IDWriteFactory? _writeFactory;
    private IDWriteTextFormat? _titleFormat;
    private IDWriteTextFormat? _textFormat;
    private IDWriteTextFormat? _textRightFormat;
    private IDWriteTextFormat? _mutedFormat;
    private IDWriteTextFormat? _overviewValueFormat;
    private IDWriteTextFormat? _overviewNumberFormat;
    private IDWriteTextFormat? _mutedRightFormat;
    private IDWriteTextFormat? _sourceLabelFormat;
    private IDWriteTextFormat? _tinyFormat;
    private IDWriteTextFormat? _tinyCenterFormat;
    private IDWriteTextFormat? _centerFormat;
    private IDWriteTextFormat? _eventTitleFormat;
    private IDWriteTextFormat? _eventDetailFormat;
    private IDWriteTextFormat? _chatBarrageTitleFormat;
    private IDWriteTextFormat? _chatBarrageTextFormat;
    private IDWriteTextFormat? _chatBarrageTimestampFormat;
    private float _chatBarrageFormatSize;
    private readonly OverlayBarrageTextMeasurementCache _chatBarrageTextMeasurementCache = new();
    private readonly Dictionary<(string Text, IDWriteTextFormat Format), float> _textWidthCache = [];
    private ID2D1StrokeStyle? _cornerStrokeStyle;
    private Dictionary<BrushKey, ID2D1SolidColorBrush>? _frameBrushes;
    private OverlayCompositionFrameState? _state;
    private readonly OverlayAppearanceFrameInvalidator _appearanceMotionInvalidator = new();
    private bool _glowDevicePathDisabled;
    private DateTimeOffset _frameNowUtc;
    private DateTimeOffset _eventSlideStartedAtUtc = DateTimeOffset.MinValue;
    private DateTimeOffset _lastEventFlowFrameAtUtc = DateTimeOffset.MinValue;
    private DateTimeOffset _contentRevealStartedAtUtc = DateTimeOffset.MinValue;
    private int _lastEventPulse;
    private bool _deferEventNotificationsUntilContentRevealCompletes;
    private int _left;
    private int _top;
    private int _pixelWidth;
    private int _pixelHeight;
    private int _hitTestDiagnosticsCount;
    private int _mouseActivateDiagnosticsCount;
    private int _hitTraceDiagnosticsCount;
    private int _mouseInputDiagnosticsCount;

    public OverlayCompositionHudWindow(
        OverlayAuthorizedRoster roster,
        IEnumerable<OverlayChatMessage> chatMessages,
        IEnumerable<OverlayLayoutItem> layout,
        OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings rosterSelectionSettings,
        string language,
        bool hasFleet,
        OverlayCommandState commandState,
        PlayerPresenceKind localPresence,
        string localShard,
        WpfRect surfaceBounds,
        OverlayStartupTransitionContext startupTransitionContext,
        OverlaySceneContext sceneContext,
        double? targetDpiScale = null,
        OverlayModulePresentation? modules = null,
        StarBridge.HostRuntime.Notifications.GlobalQuietRuntime? quiet = null)
    {
        _ownerDispatcher = Dispatcher.CurrentDispatcher;
        _projectedModules = modules;
        _layout = layout;
        _settings = settings;
        _language = language;
        _surfaceBounds = NormalizeSurfaceBounds(surfaceBounds);
        _targetDpiScale = targetDpiScale;
        _startupTransitionContext = startupTransitionContext;
        ResolveDpiScale();
        _viewModel = new OverlayViewModel(
            roster,
            settings,
            rosterSelectionSettings,
            language,
            hasFleet,
            commandState,
            localPresence,
            localShard,
            sceneContext,
            chatMessages,
            modules,
            quiet);
        _viewModel.PropertyChanged += OverlayViewModel_PropertyChanged;
        UpdateExtendedAppearanceScope(settings.Skin, sceneContext, modules);
        if (settings.ShowEventNotifications)
        {
            _viewModel.QueueEventReceiverConnectionIfNeeded(language);
        }
        ApplyLayoutDependentViewModelState();
    }

    public event EventHandler? Closed;

    public bool IsVisible => _isVisible;
    private readonly OverlayMenuZOrder _menuZOrder = new();
    internal IntPtr NativeHandle => _nativeWindowDispatcher is null
        ? _source?.Handle ?? IntPtr.Zero
        : Volatile.Read(ref _nativeHandle);
    internal bool FirstFrameCommitted => Volatile.Read(ref _firstFrameCommitted) == 1;
    internal bool NativeWindowIsVisible => NativeHandle is var handle && handle != IntPtr.Zero && IsWindowVisible(handle);
    internal bool StartupTransitionEnabled => _settings.EnableStartupTransition;
    internal void SetMenuAbove(IntPtr menu)
    {
        _menuZOrder.Set(menu);
        var dispatcher = _nativeWindowDispatcher ?? _renderDispatcher;
        if (dispatcher is { HasShutdownStarted: false, HasShutdownFinished: false })
            dispatcher.BeginInvoke(() => _menuZOrder.Apply(NativeHandle), DispatcherPriority.Send);
    }

    public void Show()
    {
        if (_isVisible)
        {
            return;
        }

        var stopwatch = Stopwatch.StartNew();
        try
        {
            _isVisible = true;
            BeginAppearanceStartup(out var playAppearanceStartup, out var startupDurationMs);

            StartRenderThread();
            if (playAppearanceStartup)
            {
                _viewModel.HoldEventNotificationsForStartupReveal(startupDurationMs + 1000);
                _deferEventNotificationsUntilContentRevealCompletes = true;
                PublishStateToRenderer(forceEventPulse: false);
                ScheduleEventRevealAfter(startupDurationMs + 90);
            }
            else
            {
                // D101: the old composition startup reveal never plays; without an own opening the content shows at once
                PublishStateToRenderer(forceEventPulse: true);
            }
        }
        finally
        {
            LogPerformance("dcomp-hud-show", stopwatch);
        }
    }

    private void ScheduleEventRevealAfter(double delayMs)
    {
        _delayedEventRevealTimer?.Stop();
        var timer = new DispatcherTimer
        {
            Interval = TimeSpan.FromMilliseconds(Math.Max(1, delayMs))
        };
        _delayedEventRevealTimer = timer;
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (!ReferenceEquals(_delayedEventRevealTimer, timer) || _disposed)
            {
                return;
            }

            _delayedEventRevealTimer = null;
            _deferEventNotificationsUntilContentRevealCompletes = false;
            _viewModel.ReplayEventNotificationsEnter();
            PublishStateToRenderer(forceEventPulse: true);
        };
        timer.Start();
    }

    public void Close()
    {
        InvalidateVisorMusic(closing: true);
        // the visor closes with its own animation first, then disposes (TryBeginVisorClose)
        if (TryBeginVisorClose()) return;
        Dispose();
    }

    public void SetVisible(bool visible)
    {
        var independentWindow = _nativeWindowDispatcher is not null;
        var requestedAt = !visible && independentWindow ? VisorNow : double.NaN;
        int version;
        lock (_disposeLock)
        {
            if (_disposed || _isVisible == visible)
            {
                return;
            }

            _isVisible = visible;
            version = independentWindow ? ++_visibilityVersion : 0;
            if (!visible) InvalidateVisorMusic();
        }
        if (independentWindow) UpdateNativeVisibilityDeadline(version, visible, requestedAt);

        var dispatcher = _renderDispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished)
        {
            return;
        }

        dispatcher.BeginInvoke(() =>
        {
            if (_disposed || (independentWindow ? Volatile.Read(ref _visibilityVersion) != version : _isVisible != visible)) return;
            if (!visible)
            {
                StopVisorMusic();
                if (independentWindow)
                {
                    if (_completedVisorHideVersion == version) return;
                    if (_nativeHideCompletion?.Version == version)
                        CompleteVisorHide(version, requestedAt);
                    else if (!TryBeginVisorHide(version, requestedAt))
                        RequestNativeHide(version, requestedAt, NativeHideReason.Immediate);
                    return;
                }
                PrepareVisorHide(VisorNow);
                ScheduleVisorRefresh(null);
                // an appearance's motion under way (the band's blink) asks for no frames while hidden
                _visorRenderer?.PauseAppearanceMotion();
            }
            var handle = NativeHandle;
            if (handle == IntPtr.Zero)
            {
                return;
            }

            ObserveCalmVisibility(visible);
            if (visible)
            {
                BeginVisorRestore();
                // Owner publishes refreshed authorized state at Render priority
                // before this reveal. Draw it while hidden, then show the HWND.
                DrawFrame();
                RunOnNativeWindowThread(() =>
                {
                    if (_nativeWindowDispatcher is not null)
                    {
                        lock (_disposeLock)
                        {
                            if (_disposed || _visibilityVersion != version) return;
                            ShowWindow(handle, SwShowna);
                            _hitTraceTimer?.Start();
                            _topmostGuardTimer?.Start();
                        }
                        // The reveal frame was committed with the HWND hidden.
                        dispatcher.BeginInvoke(() =>
                        {
                            if (!_disposed && _isVisible && _announcementOnScreen is not null) DrawFrame();
                        }, DispatcherPriority.Render);
                    }
                    else ShowWindow(handle, SwShowna);
                    OverlayHwndDiagnostics.EnsureTopmost(handle, "experimental-hud-show", force: true);
                });
            }
            else
            {
                HideNativeWindow(handle);
                if (_visorRestorePending)
                {
                    _visorVisibilityHidden = true;
                    _visorLastScene = null;
                    _frameScheduler?.Stop();
                }
                ResetExtendedAppearanceLifecycle();
            }
        }, visible ? DispatcherPriority.Render : DispatcherPriority.Send);
    }

    void IOverlayHost.QueueGameEventNotification(OverlayEventNotificationTypes eventType, string title, string detail,
        bool important, bool positive, string? displayName) =>
        QueueGameEventNotification(eventType, title, detail, important, positive, displayName: displayName);

    public void QueueGameEventNotification(
        OverlayEventNotificationTypes eventType,
        string title,
        string detail,
        bool important,
        bool positive,
        Func<bool>? isCurrent = null,
        Func<IReadOnlyList<PlayerRow>, string>? currentDetail = null,
        bool isDeviceLocal = false,
        string? displayName = null, string? contractMarkup = null)
    {
        if (_disposed || !_settings.ShowEventNotifications)
        {
            return;
        }

        _viewModel.QueueGameEventNotification(eventType, title, detail, important, positive, isCurrent, currentDetail, isDeviceLocal, displayName, contractMarkup);
        PublishStateToRenderer(forceEventPulse: true);
    }

    public void QueueCommunicationEvent(string title, string detail)
    {
        if (_disposed || !_settings.ShowNotice)
        {
            return;
        }

        _viewModel.QueueCommunicationEvent(title, detail);
        PublishStateToRenderer(forceEventPulse: false);
    }

    // The visor never draws a room reminder on top (0.7.3), and a notice source with nothing to show keeps its own line there.
    // Claiming such a reminder as shown makes the client drop its card, and the player sees neither.
    internal bool DrawsRoomReminder => !VisorSelected && _viewModel.ModuleEmptyStates.Notice is null;

    internal bool TryShowLiveCommunicationEvent(Guid id, string title, string detail, int minimumSeconds = 0)
    {
        if (_disposed || !_settings.ShowNotice || !_viewModel.TryShowLiveCommunicationEvent(id, title, detail, minimumSeconds)) return false;
        if (PublishStateToRenderer(forceEventPulse: false)) return true;
        // Not handed to the render thread: not shown, so the app shows its own card (12-03 review P1).
        _viewModel.ClearLiveCommunicationEvent(id);
        return false;
    }

    internal void ClearLiveCommunicationEvent(Guid id)
    {
        if (_disposed) return;
        _viewModel.ClearLiveCommunicationEvent(id);
        PublishStateToRenderer(forceEventPulse: false);
    }

    public void Dispose()
    {
        var notifyClosed = false;
        lock (_disposeLock)
        {
            if (_disposed)
            {
                return;
            }

            _disposed = true;
            notifyClosed = _isVisible;
            _isVisible = false;
            if (_nativeWindowDispatcher is not null) ++_visibilityVersion;
            InvalidateVisorMusic(closing: true);
        }
        if (_nativeWindowDispatcher is not null)
            RunOnNativeWindowThread(() =>
            {
                CancelVisorHideDeadline();
                var handle = NativeHandle;
                if (!notifyClosed && handle != IntPtr.Zero && IsWindowVisible(handle))
                {
                    HideNativeWindow(handle);
                    PauseNativeWindowTimers();
                }
            });

        // the visor's closing timers live on the owner thread. A window that was never constructed (a test's uninitialized
        // shell exercising Dispose alone) has no owner dispatcher and no timers (m86b)
        if (_ownerDispatcher is not { } owner) { }
        else if (owner.CheckAccess()) StopVisorCloseTimers();
        else if (!owner.HasShutdownStarted) owner.BeginInvoke(StopVisorCloseTimers);
        // the rally's minute clock holds the window until it ticks: stop it on its own dispatcher, as the closing timers (todo 85)
        if (_rallyClock?.Dispatcher is { } rallyDispatcher)
        {
            if (rallyDispatcher.CheckAccess()) StopRallyClock();
            else if (!rallyDispatcher.HasShutdownStarted) rallyDispatcher.BeginInvoke(StopRallyClock);
        }
        _viewModel.PropertyChanged -= OverlayViewModel_PropertyChanged;
        _viewModel.ClearAuthorizedContent();
        _delayedEventRevealTimer?.Stop();
        _delayedEventRevealTimer = null;
        var dispatcher = _renderDispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished)
        {
            NotifyClosedIfNeeded(notifyClosed);
            return;
        }

        if (dispatcher.CheckAccess())
        {
            DisposeOnRenderThread();
            NotifyClosedIfNeeded(notifyClosed);
        }
        else
        {
            dispatcher.BeginInvoke(() =>
            {
                DisposeOnRenderThread();
                NotifyClosedIfNeeded(notifyClosed);
            }, DispatcherPriority.Send);
        }
    }

    public void Refresh(
        OverlayAuthorizedRoster roster,
        IEnumerable<OverlayChatMessage> chatMessages,
        IEnumerable<OverlayLayoutItem> layout,
        OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings rosterSelectionSettings,
        string language, bool hasFleet, OverlayCommandState commandState,
        PlayerPresenceKind localPresence, string localShard, WpfRect surfaceBounds,
        OverlayStartupTransitionContext startupTransitionContext, OverlaySceneContext sceneContext) =>
        RefreshWithDpi(roster, chatMessages, layout, settings, rosterSelectionSettings, language,
            hasFleet, commandState, localPresence, localShard, surfaceBounds, startupTransitionContext, sceneContext);

    public void RefreshWithDpi(
        OverlayAuthorizedRoster roster,
        IEnumerable<OverlayChatMessage> chatMessages,
        IEnumerable<OverlayLayoutItem> layout,
        OverlayDisplaySettings settings,
        OverlayRosterSelectionSettings rosterSelectionSettings,
        string language,
        bool hasFleet,
        OverlayCommandState commandState,
        PlayerPresenceKind localPresence,
        string localShard,
        WpfRect surfaceBounds,
        OverlayStartupTransitionContext startupTransitionContext,
        OverlaySceneContext sceneContext,
        double? targetDpiScale = null,
        OverlayModulePresentation? modules = null)
    {
        if (_disposed)
        {
            return;
        }

        lock (_visorMusicGate)
        {
            var previousAppearance = SettingsVisorAppearance;
            _settings = settings;
            if (previousAppearance == OverlayVisorAppearance.Alternate3 &&
                SettingsVisorAppearance != OverlayVisorAppearance.Alternate3)
                InvalidateVisorMusic();
        }
        UpdateExtendedAppearanceScope(settings.Skin, sceneContext, modules);
        _layout = layout.ToArray();
        _language = language;
        _surfaceBounds = NormalizeSurfaceBounds(surfaceBounds);
        _targetDpiScale = targetDpiScale;
        _startupTransitionContext = startupTransitionContext;
        ResolveDpiScale();
        _coalescingChatColorRefresh = modules?.OnlyChatSourceColorsChanged(_projectedModules) == true;
        try
        {
            _viewModel.Refresh(
                roster,
                settings,
                rosterSelectionSettings,
                language,
                hasFleet,
                commandState,
                localPresence,
                localShard,
                sceneContext,
                chatMessages,
                modules);
            ApplyLayoutDependentViewModelState();
            _projectedModules = modules;
        }
        finally
        {
            _coalescingChatColorRefresh = false;
        }
        PublishStateToRenderer(forceEventPulse: false);
    }

    private void OverlayViewModel_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!_isVisible || _disposed || _coalescingChatColorRefresh)
        {
            return;
        }

        _ownerDispatcher.BeginInvoke(() =>
        {
            ApplyLayoutDependentViewModelState();
            PublishStateToRenderer(forceEventPulse: false);
        }, DispatcherPriority.Render);
    }

    internal void ClearAuthorizedContent(bool preserveDeviceLocalEvents = false, bool preserveAnnouncementReceipt = false)
    {
        _projectedModules = null;
        _viewModel.ClearAuthorizedContent(preserveDeviceLocalEvents, preserveAnnouncementReceipt);
    }

    internal OverlayModuleWindowObservation ObserveModules() => new(_viewModel.FleetNotice,
        _viewModel.SquadsTitle, _viewModel.MembersTitle, _viewModel.Members.Select(row => row.DisplayName).ToArray(),
        _viewModel.ChatMessages.Select(row => row.Detail).ToArray(), _viewModel.ChatPulse, _viewModel.SquadStatusPrimaryName)
        { SourceLabels = _viewModel.ModuleSourceLabels, EmptyStates = _viewModel.ModuleEmptyStates,
          Visibility = InformationOverlayRuntimeProjection.ResolveVisibility(_settings, new(
              _viewModel.NotificationVisibility == WpfVisibility.Visible, _viewModel.ChatVisibility == WpfVisibility.Visible,
              _viewModel.EventNotificationVisibility == WpfVisibility.Visible)) };

    private void StartRenderThread()
    {
        var stopwatch = Stopwatch.StartNew();
        try
        {
            ResolveDeviceBounds();
            if (_pixelWidth <= 1 || _pixelHeight <= 1)
            {
                throw new InvalidOperationException("Overlay composition bounds are empty.");
            }

            _thread = new Thread(RenderThreadMain)
            {
                IsBackground = true,
                Name = "StarBridge Overlay DirectComposition HUD"
            };
            _thread.SetApartmentState(ApartmentState.STA);
            if (VisorSelected && (VisorFoldBeforeHideOverride ?? VisorFoldBeforeHide) && OverlayVisorRenderer.SupportsVisibilityMotion(
                SettingsVisorAppearance, moduleMotion: true))
            {
                var windowThread = new Thread(NativeWindowThreadMain)
                {
                    IsBackground = true,
                    Name = "StarBridge Overlay HWND"
                };
                windowThread.SetApartmentState(ApartmentState.STA);
                windowThread.Start();
            }
            else _thread.Start();

            if (!_started.Wait(TimeSpan.FromMilliseconds(StartupReadyTimeoutMilliseconds)))
            {
                throw new TimeoutException("DirectComposition overlay startup timed out.");
            }

            if (_startupException is not null)
            {
                throw new InvalidOperationException("DirectComposition overlay startup failed.", _startupException);
            }
        }
        finally
        {
            LogPerformance("dcomp-hud-start-render-thread", stopwatch);
        }
    }

}
