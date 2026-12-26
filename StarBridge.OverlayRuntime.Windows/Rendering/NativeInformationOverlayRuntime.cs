namespace StarBridge.Desktop;

using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using WinForms = System.Windows.Forms;

/// <summary>
/// Native Host adapter for the existing DirectComposition information overlay.
/// It owns one STA control thread and keeps every Windows implementation detail
/// behind <see cref="IInformationOverlayRuntime"/>.
/// </summary>
public sealed partial class NativeInformationOverlayRuntime :
    IInformationOverlayRuntime,
    IInformationOverlayLiveUpdateSink,
    IInformationOverlayAppearanceCatalog,
    IInformationOverlayAppearanceConfigurationCatalog,
    IInformationOverlayReminderSink
{
    private const int WmGameCompatibleHotkey = 0x8053;
    private const int ErrorHotkeyAlreadyRegistered = 1409;
    private const int WsPopup = unchecked((int)0x80000000);
    private const int WsExToolWindow = 0x00000080;
    private const int WsExNoActivate = 0x08000000;

    private readonly NativeAccountRuntimeBinding? _accountBinding;
    private SourceFrame? _sourceFrame;
    private SourceFrame? _presentedSourceFrame;
    private readonly Func<GameLogSessionSnapshot> _sessionProvider;
    private readonly IInformationOverlayLocalSource? _localSource;
    /// <summary>The local player's ship as the game log identifies it (confirmed, likely or possible), or null.</summary>
    internal static string? CurrentShip(GameLogSessionSnapshot? session) =>
        session?.Ship is { State: "confirmed" or "likely" or "possible" } ship
            ? ship.Key ?? ship.EnglishName
            : null;

    private InformationOverlayLocalSourceFrame? ReadLocalSource()
    {
        if (CurrentSourceFrame is { } frame)
            return frame.IsCurrent ? frame.Local : InformationOverlayLocalSourceFrame.Unavailable;
        var local = CaptureLocalSource();
        return local ?? (_accountBinding?.CaptureOverlayScope().AllowsOnline == false
            ? InformationOverlayLocalSourceFrame.Unavailable : null);
    }

    private InformationOverlayLocalSourceFrame? CaptureLocalSource()
    {
        try { return _localSource?.Capture(); }
        catch { return InformationOverlayLocalSourceFrame.Unavailable; }
    }
    private readonly Func<LocalGamePresenceSnapshot>? _localPresenceProvider;
    private PlayerPresenceKind? _confirmedLocalPresence;
    private PlayerPresenceKind? _lastRenderedLocalPresence;
    private readonly Func<IReadOnlyList<string>> _entitlementProvider;
    private readonly Func<InformationOverlayRoomContent?> _roomProvider;
    private readonly Func<InformationOverlayCommunityContent?> _communityProvider;
    private readonly Func<CancellationToken, Task>? _prepareCommunity;
    private CancellationTokenSource? _openingCancellation;
    internal Action<OverlaySceneSnapshot>? BeforeWindowCreation;
    // Regression harness only: exercise the real HWND/render lifecycle outside
    // every desktop surface, without replacing the maintainer's visible client.
    internal Rect? TestSurfaceBounds;
    internal IntPtr TestWindowHandle => _window?.NativeHandle ?? IntPtr.Zero;
    internal bool TestStartupTransitionEnabled => _window?.StartupTransitionEnabled ?? false;
    private readonly Func<string?> _sceneModeProvider;
    private readonly Func<bool>? _automaticCandidatesPending;
    private readonly Func<string?>? _languageProvider;
    private readonly Func<InformationOverlayRosterPreferences> _rosterPreferences;
    private InformationOverlayRosterPreferences? _lastRosterPreferences;
    private string? _lastRenderedSourceMode;
    private bool _lastRenderedAutomaticCandidatesPending;
    private InformationOverlayRoomContent? _lastRenderedRoom;
    private InformationOverlayCommunityContent? _lastRenderedCommunity;
    private int _contentRefreshQueued;
    private Guid? _lastRenderedSourceContinuity;
    private OverlaySceneKind? _lastRenderedSceneKind;
    private readonly ManualResetEventSlim _started = new(false);
    private readonly Thread _thread;
    private readonly object _lifetimeLock = new();
    private Dispatcher? _dispatcher;
    private readonly PointsOverlayAppearanceOwnershipSource? _pointsAppearanceOwnership;
    private Exception? _startupException;
    private bool _disposed;
    private bool _controlThreadCleanedUp;

    private HwndSource? _messageWindow;
    private DispatcherTimer? _gameWindowTimer;
    private DispatcherTimer? _appearanceFocusTimer;
    private readonly GameCompatibleHotkeyListener _gameCompatibleHotkey = new();
    private readonly OverlayHotkeyTriggerGate _hotkeyTriggerGate = new(TimeSpan.FromMilliseconds(180));
    private string _hotkeyState = "disabled";
    private OverlayHotkeyBindingPlan? _hotkeyPlan;
    private long _hotkeyConfigurationRevision;
    internal long HotkeyConfigurationRevision => Interlocked.Read(ref _hotkeyConfigurationRevision);
    private string _followGameState = "manual";
    private bool? _previousGameRunning;
    private bool? _previousGameForeground;

    private InformationOverlayRuntimeWorkspace? _workspace;
    private InformationOverlayModuleDemand? _moduleDemand;
    private OverlayCompositionHudWindow? _window;
    private Rect _surfaceBounds;
    private Rect? _lastRenderedBounds;
    private double _lastRenderedDpiScale;
    private GameLogSessionSnapshot? _lastRenderedSession;
    private string[] _lastRenderedEntitlements = [];
    private InformationOverlayRuntimeSnapshot _snapshot =
        InformationOverlayRuntimeSnapshot.Unavailable;

    public NativeInformationOverlayRuntime(
        Func<GameLogSessionSnapshot>? sessionProvider = null,
        Func<IReadOnlyList<string>>? entitlementProvider = null,
        Func<InformationOverlayRoomContent?>? roomProvider = null,
        Func<InformationOverlayCommunityContent?>? communityProvider = null,
        Func<string?>? sceneModeProvider = null,
        Func<string?>? languageProvider = null,
        Func<InformationOverlayRosterPreferences>? rosterPreferences = null,
        Func<LocalGamePresenceSnapshot>? localPresenceProvider = null,
        Func<CancellationToken, Task>? prepareCommunity = null,
        Func<InformationOverlayRuntimeWorkspace, InformationOverlayModuleReadResult>? moduleProvider = null,
        string? installedAppearanceDataRoot = null,
        IInstalledAppearanceProgress? installedAppearanceProgress = null,
        IInformationOverlayLocalSource? localSource = null,
        StarBridge.HostRuntime.Notifications.GlobalQuietRuntime? quiet = null,
        StarBridge.HostRuntime.Account.PointsOwnershipState? pointsOwnership = null,
        StarBridge.HostRuntime.NativeAccountRuntimeBinding? accountBinding = null)
    {
        GlobalQuiet = quiet;
        _localSource = localSource;
        _accountBinding = accountBinding;
        _sessionProvider = sessionProvider ?? (() => GameLogSessionSnapshot.Empty);
        _localPresenceProvider = localPresenceProvider;
        _entitlementProvider = entitlementProvider ?? (() => []);
        _roomProvider = roomProvider ?? (() => null);
        _communityProvider = communityProvider ?? (() => null);
        _prepareCommunity = prepareCommunity;
        _moduleProvider = moduleProvider;
        _sceneModeProvider = sceneModeProvider ?? (() => null);
        if (accountBinding is not null)
            _automaticCandidatesPending = () => accountBinding.Read(owner => owner.AutomaticOverlayCandidatesPending, false);
        _languageProvider = languageProvider;
        _rosterPreferences = rosterPreferences ?? (() => InformationOverlayRosterPreferences.Empty);
        InitializeInstalledAppearanceRuntime(installedAppearanceDataRoot, installedAppearanceProgress);
        _thread = new Thread(RunControlThread)
        {
            IsBackground = true,
            Name = "StarBridge.InformationOverlayRuntime"
        };
        _thread.SetApartmentState(ApartmentState.STA);
        _thread.Start();
        if (!_started.Wait(TimeSpan.FromSeconds(5)))
        {
            throw new TimeoutException("Information overlay control thread did not start.");
        }
        if (_startupException is not null)
        {
            throw new InvalidOperationException(
                "Information overlay control thread failed to start.",
                _startupException);
        }
        if (accountBinding is not null || pointsOwnership is not null)
        {
            _pointsAppearanceOwnership = new(accountBinding, pointsOwnership, _dispatcher!, RefreshAppearanceOwnership);
            OverlayAppearanceOwnership.Source = _pointsAppearanceOwnership;
            if (accountBinding is not null) accountBinding.OverlaySourceChanged += QueueOverlaySourceRefresh;
        }
    }

    private void RefreshAppearanceOwnership()
    {
        if (_disposed) return;
        _appearanceRevision++;
        try
        {
            OverlaySkinResolution? resolution = null;
            for (var attempt = 0; attempt < 3 && resolution is null; attempt++)
            {
                if (_workspace is not { HasInvalidConfiguration: false } workspace) return;
                resolution = WithSourceFrame(frame =>
                {
                    var value = OverlaySkinCatalog.ResolveForDrawing(workspace.Settings, SafeReadEntitlements(), ReadFramePoints);
                    return RefreshRallyBannerAppearance(workspace, value.Settings, frame) ? value : null;
                });
            }
            if (resolution is null) CloseRallyBanner();
            RefreshWindow(force: true, allowHidden: true);
            if (resolution is null) return;
            _snapshot = _snapshot with
            {
                RequestedSkin = resolution.RequestedSkin.ToString(),
                EffectiveSkin = resolution.EffectiveSkin.ToString(),
                UsedFallbackSkin = !resolution.IsAvailable,
            };
        }
        catch (Exception error)
        {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-ownership-refresh-failed | {error.GetType().Name}");
        }
        finally { PublishStateIfChanged(); }
    }

    public async ValueTask<InformationOverlayRuntimeSnapshot> ExecuteAsync(
        InformationOverlayRuntimeCommand command,
        InformationOverlayRuntimeWorkspace workspace,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(workspace);
        Dispatcher? dispatcher;
        lock (_lifetimeLock)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            dispatcher = _dispatcher;
        }

        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished)
        {
            return FailedSnapshot(workspace, "overlay.runtime_unavailable", retryable: true);
        }

        var operation = dispatcher.InvokeAsync(
            () => ExecuteOnControlThread(command, workspace),
            DispatcherPriority.Send,
            cancellationToken);
        return await operation.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
    }

    public IReadOnlyList<InformationOverlayAppearanceProfile> GetAppearances()
    {
        var entitlements = SafeReadEntitlements();
        return OverlaySkinCatalog.Listed
            .Select(profile =>
            {
                var isAvailable = OverlaySkinCatalog.CanUse(profile.Id, entitlements);
                return new InformationOverlayAppearanceProfile(
                    profile.Id.ToString(),
                    profile.DisplayNameZh,
                    profile.DisplayNameEn,
                    profile.Presentation.SummaryZh,
                    profile.Presentation.SummaryEn,
                    profile.Presentation.TraitsZh,
                    profile.Presentation.TraitsEn,
                    profile.Presentation.PreviewSurface,
                    profile.Presentation.PreviewPrimary,
                    profile.Presentation.PreviewSecondary,
                    profile.LocksTheme,
                    profile.SupportsBloom,
                    profile.StartupTransition.ToString(),
                    RequiresEntitlement: profile.Entitlement is not null,
                    IsReleased: profile.IsReleased,
                    IsAvailable: isAvailable,
                    IsPreviewAvailable: profile.IsPreviewAvailable,
                    IsOwnershipPending: profile.Entitlement is not null && !isAvailable && OverlayAppearanceOwnership.Source.Pending);
            })
            .ToArray();
    }

    public IReadOnlyList<System.Text.Json.JsonElement> GetAppearanceConfigurations()
    {
        List<System.Text.Json.JsonElement> descriptions = [];
        CollectExtendedAppearanceConfigurations(descriptions);
        return descriptions.AsReadOnly();
    }

    partial void CollectExtendedAppearanceConfigurations(List<System.Text.Json.JsonElement> descriptions);

    private InformationOverlayRuntimeSnapshot ExecuteOnControlThread(
        InformationOverlayRuntimeCommand command,
        InformationOverlayRuntimeWorkspace workspace)
    {
        try
        {
            ApplyWorkspace(workspace);
            if (_livePreviewSurface is not null)
            {
                if (command == InformationOverlayRuntimeCommand.Close) _livePreviewRestore = false;
                return SetHealthySnapshot("closed", false);
            }
            return command switch
            {
                InformationOverlayRuntimeCommand.Open => OpenCore(retry: false),
                InformationOverlayRuntimeCommand.Close => CloseCore(),
                InformationOverlayRuntimeCommand.Retry => OpenCore(retry: true),
                _ => SynchronizeCore()
            };
        }
        catch (Exception exception)
        {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-runtime-failed | {exception}");
            TryCloseWindow();
            _snapshot = FailedSnapshot(workspace, ResolveFailureCode(exception), retryable: true);
            return _snapshot;
        }
        finally { PublishStateIfChanged(); }
    }

    private void ApplyWorkspace(InformationOverlayRuntimeWorkspace workspace)
    {
        if (!workspace.UsesModuleSources || workspace.HasInvalidConfiguration) _chatSourceAssignments.Clear();
        var session = SafeReadSession();
        _workspace = workspace with { Session = session };
        Volatile.Write(ref _moduleDemand, workspace.UsesModuleSources
            ? new InformationOverlayModuleDemand(workspace.Sources, OverlayModuleSourceResolver.VisibleModules(workspace.Settings), workspace.TemporarySource)
            : null);
        RefreshPresentationLanguage();
        if (workspace.HasInvalidConfiguration)
        {
            // Close must work for a damaged preset, but must not first refresh
            // the old HWND or leave hotkey/game-follow able to read legacy data.
            TryCloseWindow();
            ConfigureHotkey(workspace.HotkeyBinding, false);
            _snapshot = FailedSnapshot(workspace, "overlay.workspace_invalid_preset", retryable: false);
            PublishGraphicsUnsupported(); // sticky graphics failure keeps priority (12-05 review P2)
            return;
        }
        ConfigureHotkey(workspace.HotkeyBinding, workspace.HotkeyEnabled);
        UpdateFollowGameState(); RevokeReminderPreview(); SyncDirectUnread();
        if (_window is { IsVisible: true })
        {
            OverlayVisorRefreshCounts.Forced();
            RefreshWindow(force: true);
        }

        var resolution = OverlaySkinCatalog.ResolveForDrawing(
            workspace.Settings,
            SafeReadEntitlements());
        _snapshot = _snapshot with
        {
            AppliedRevision = workspace.Revision,
            HotkeyState = _hotkeyState,
            FollowGameState = _followGameState,
            RequestedSkin = resolution.RequestedSkin.ToString(),
            EffectiveSkin = resolution.EffectiveSkin.ToString(),
            UsedFallbackSkin = !resolution.IsAvailable,
            FailureCode = _snapshot.WindowState == "failed" ? _snapshot.FailureCode : null,
            Retryable = _snapshot.WindowState == "failed" && _snapshot.Retryable
        };
    }

    private InformationOverlayRuntimeSnapshot SynchronizeCore()
    {
        EvaluateGameWindowRules(initialSync: _previousGameRunning is null);
        if (_window is { IsVisible: true })
        {
            return SetHealthySnapshot("open", isVisible: true);
        }
        if (_openingCancellation is not null) return _snapshot;
        if (_snapshot.WindowState != "failed")
        {
            return SetHealthySnapshot("closed", isVisible: false);
        }
        return _snapshot;
    }

    private InformationOverlayRuntimeSnapshot? OpenWithSourceFrame(InformationOverlayRuntimeWorkspace workspace,
        bool prepared, SourceFrame frame)
    {
        var entitlements = SafeReadEntitlements();
        var resolution = OverlaySkinCatalog.ResolveForDrawing(workspace.Settings, entitlements, ReadFramePoints);
        var settings = OverlayStartupTransitionPolicy.ResolveForOpen(
            resolution.Settings,
            StarCitizenProcessProbe.IsForeground());
        if (MenuActive) settings = settings with { EnableStartupTransition = false };
        _surfaceBounds = ResolveTargetSurfaceBounds(out var targetDpiScale);
        var room = !workspace.UsesModuleSources ? SafeReadRoom() : null;
        var sourceMode = SafeReadSourceMode();
        var preference = SourcePreference(sourceMode, settings.ScenePreference);
        var community = !workspace.UsesModuleSources && (sourceMode == "community" || preference == OverlayScenePreference.Auto && room is null) ? SafeReadCommunity() : null;
        if (ReadLocalSource() is null && !workspace.UsesModuleSources && !prepared && _prepareCommunity is not null && community is null &&
            (sourceMode == "community" || preference == OverlayScenePreference.Auto && room is null))
        {
            if (!frame.IsCurrent) return null;
            var pending = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            _openingCancellation = pending;
            SetHealthySnapshot("opening", isVisible: false);
            _ = PrepareOpenAsync(pending);
            return _snapshot;
        }
        if (!workspace.UsesModuleSources && prepared && sourceMode == "community" && community is null)
            return _snapshot = FailedSnapshot(workspace, "overlay.runtime_unavailable", retryable: true);
        var localSession = SafeReadSession();
        // the palette of the current ship, when the user asked for it (it was only ever done in the old main window)
        settings = OverlaySkinCatalog.WithShipTheme(settings, CurrentShip(localSession));
        var localPresence = ReadLocalDisplayPresence();
        // Opening a new window starts the sync window for sources re-read after a lapse.
        StartModuleSync(DateTimeOffset.UtcNow);
        var modules = ReadModules(workspace, localSession, localPresence);
        var content = modules is null
            ? ReadLocalSource() is { } localFrame ? ProjectLocalOwned(localFrame.Read(), workspace.Language)
                : ProjectSource(room, community, preference, workspace.Language, sourceMode == "community", localSession, localPresence)
            : (Scene: modules.Members.Scene, Command: modules.Notice.Command, Chat: modules.Chat.Chat.ToArray());
        content.Scene = MarkSelfInvisible(content.Scene, SelfInvisible);
        var automaticCandidatesPending = !workspace.UsesModuleSources && room is null && community is null &&
            sourceMode == "auto" && SafeReadAutomaticCandidatesPending();
        if (automaticCandidatesPending)
            content.Scene = content.Scene with { Context = content.Scene.Context with { WaitingForAutomaticCandidate = true } };
        BeforeWindowCreation?.Invoke(content.Scene);
        var rosterSettings = ReadRosterSettings();
        if (!frame.IsCurrent) return null;
        _lastRenderedAutomaticCandidatesPending = automaticCandidatesPending;
        _lastRenderedSourceMode = sourceMode;
        var overlay = new OverlayCompositionHudWindow(
            new OverlayAuthorizedRoster(content.Scene.Players),
            content.Chat,
            ToDesktopLayout(workspace.Layout),
            settings,
            rosterSettings,
            workspace.Language,
            hasFleet: content.Scene.HasContent,
            content.Command,
            localPresence ?? PlayerPresenceKind.AppOnline,
            localSession.Server.Shard ?? string.Empty,
            _surfaceBounds,
            OverlayStartupTransitionContext.ForLanguage(workspace.Language),
            content.Scene.Context, targetDpiScale, modules, quiet: GlobalQuiet);
        if (!frame.IsCurrent)
        {
            overlay.Dispose();
            return null;
        }
        overlay.Closed += OverlayClosed;
        // 夜幕之声's music: one source for the runtime, started by the window only while that look is shown
        overlay.VisorMusicSource = VisorMusicSource;
        // the local player's health, if a reader has reported one (it survives closing and opening the overlay)
        var vitals = Volatile.Read(ref _localVitals);
        overlay.SetLocalVitals(vitals.Vitals, vitals.Health);
        if (Volatile.Read(ref _telemetry) is { } telemetry) overlay.SetTelemetry(telemetry);
        _window = overlay;
        PrepareInstalledAppearanceWindow(overlay);
        overlay.SetMenuAbove(_menuWindow);
        Exception? failure = null;
        var opened = OverlayStartupBoundary.TryShow(
            overlay.Show,
            overlay.Close,
            exception => failure = exception);
        if (!opened)
        {
            overlay.Closed -= OverlayClosed;
            if (ReferenceEquals(_window, overlay))
            {
                _window = null;
            }
            throw failure ?? new InvalidOperationException("Information overlay did not open.");
        }
        // the overlay is up: a band window still playing its disappear goes at once
        DropFadingRallyBanner();
        if (_rank is not null) SyncRally(TestRallyGameForeground ?? StarCitizenProcessProbe.IsForeground());

        _presentedSourceFrame = frame;
        _lastRenderedSession = localSession;
        _lastRenderedLocalPresence = localPresence;
        _lastRenderedRoom = room;
        _lastRenderedCommunity = community;
        _lastRenderedSceneKind = content.Scene.Context.Kind;
        _lastRenderedSourceContinuity = SourceContinuity(content.Scene.Context.Kind, room, community);
        _lastRenderedBounds = _surfaceBounds;
        _lastRenderedDpiScale = targetDpiScale;
        _lastRenderedEntitlements = entitlements;
        _lastRenderedModules = modules;
        ObserveShownForStandby();
        ScheduleModuleValidation(modules);
        if (modules is not null) ModulesPresented?.Invoke(modules, overlay.ObserveModules());

        if (settings.AutoFocusGameWindowOnOpen && !MenuActive)
        {
            ScheduleAppearanceFocus(overlay, settings);
        }
        return SetHealthySnapshot("open", isVisible: true);
    }

    private InformationOverlayRuntimeSnapshot CloseCore()
    {
        TryCloseWindow();
        return SetHealthySnapshot("closed", isVisible: false);
    }

    private async Task PrepareOpenAsync(CancellationTokenSource pending)
    {
        try
        {
            var token = pending.Token;
            try { await Task.Run(() => _prepareCommunity!(token), token).WaitAsync(token).ConfigureAwait(false); }
            catch (Exception) { /* Re-read authority on the STA; failure never supplies display data. */ }
            var dispatcher = _dispatcher;
            if (dispatcher is null || dispatcher.HasShutdownStarted) return;
            await dispatcher.InvokeAsync(() =>
            {
                if (_disposed || !ReferenceEquals(_openingCancellation, pending)) return;
                _openingCancellation = null;
                try { _ = OpenCore(retry: false, prepared: true); }
                catch (Exception error)
                {
                    TryCloseWindow();
                    _snapshot = FailedSnapshot(_workspace!, ResolveFailureCode(error), retryable: true);
                }
                PublishStateIfChanged();
            }).Task.ConfigureAwait(false);
        }
        catch (Exception error) when (error is OperationCanceledException or InvalidOperationException)
        { /* The dispatcher may shut down after the pending open was canceled. */ }
        finally { pending.Dispose(); }
    }

    private bool FinishPreparedOpenIfReady()
    {
        if (_openingCancellation is not { } pending) return false;
        var mode = SafeReadSourceMode();
        var room = SafeReadRoom();
        var ready = _workspace?.UsesModuleSources == true || (mode == "community" ? SafeReadCommunity() is not null :
            room is not null || SafeReadCommunity() is not null);
        if (!ready) return false;
        _openingCancellation = null;
        pending.Cancel();
        try { _ = OpenCore(retry: false, prepared: true); }
        catch (Exception error)
        {
            TryCloseWindow();
            _snapshot = FailedSnapshot(_workspace!, ResolveFailureCode(error), retryable: true);
        }
        return true;
    }

    private void ScheduleAppearanceFocus(OverlayCompositionHudWindow overlay, OverlayDisplaySettings settings)
    {
        _appearanceFocusTimer?.Stop();
        _appearanceFocusTimer = null;
        if (StarCitizenProcessProbe.IsForeground()) return;
        var delay = OverlayStartupFocusPolicy.DelayMs(settings, UiMotion.IsEnabled);
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(Math.Max(1, delay)) };
        _appearanceFocusTimer = timer;
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (!ReferenceEquals(_appearanceFocusTimer, timer)) return;
            if (_disposed || !ReferenceEquals(_window, overlay) || !overlay.IsVisible ||
                _workspace?.Settings.AutoFocusGameWindowOnOpen != true)
            { _appearanceFocusTimer = null; return; }
            TryFocusGameWindow();
            _appearanceFocusTimer = null;
        };
        timer.Start();
    }

    private void RefreshWindow(bool force = false, bool allowHidden = false)
    {
        force |= RefreshPresentationLanguage();
        if (_window is not { } window || (!window.IsVisible && !allowHidden) || _workspace is null)
        {
            return;
        }

        for (var attempt = 0; attempt < 3; attempt++)
            if (WithSourceFrame(frame => RefreshWithSourceFrame(window, frame, force))) return;

        window.ClearAuthorizedContent(preserveDeviceLocalEvents: true, preserveAnnouncementReceipt: true);
        _presentedSourceFrame = null;
        RequestContentRefresh();
    }

    private bool RefreshWithSourceFrame(OverlayCompositionHudWindow window, SourceFrame frame, bool force)
    {
        if (_workspace is not { HasInvalidConfiguration: false } currentWorkspace) return true;
        var session = SafeReadSession();
        var localPresence = ReadLocalDisplayPresence();
        var workspace = currentWorkspace with { Session = session };
        var entitlements = SafeReadEntitlements();
        var resolution = OverlaySkinCatalog.ResolveForDrawing(workspace.Settings, entitlements, ReadFramePoints);
        // a ship change arrives as a new session, which redraws (Equals(_lastRenderedSession, session) below)
        var settings = OverlaySkinCatalog.WithShipTheme(resolution.Settings, CurrentShip(session));
        var bounds = ResolveTargetSurfaceBounds(out var targetDpiScale);
        var rosterPreferences = SafeReadRosterPreferences();
        var rosterSettings = OverlayRosterSelectionSettings.FromHostPreferences(rosterPreferences);
        var rosterChanged = !Equals(_lastRosterPreferences, rosterPreferences);
        var room = !workspace.UsesModuleSources ? SafeReadRoom() : null;
        var sourceMode = SafeReadSourceMode();
        var preference = SourcePreference(sourceMode, settings.ScenePreference);
        var community = !workspace.UsesModuleSources && (sourceMode == "community" || preference == OverlayScenePreference.Auto && room is null) ? SafeReadCommunity() : null;
        var modules = ReadModules(workspace, session, localPresence);
        var automaticCandidatesPending = !workspace.UsesModuleSources && room is null && community is null &&
            sourceMode == "auto" && SafeReadAutomaticCandidatesPending();
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, currentWorkspace)) return false;
        ScheduleModuleValidation(modules);
        _snapshot = _snapshot with { FailureCode = _moduleFailure, Retryable = ModuleFailureRetryable };

        if (!force && _presentedSourceFrame?.IsCurrent == true && !rosterChanged && _lastRenderedLocalPresence == localPresence && _lastRenderedDpiScale == targetDpiScale &&
            (modules is null ? _lastRenderedModules is null : modules.HasSameContent(_lastRenderedModules)) &&
            _lastRenderedSourceMode == sourceMode &&
            _lastRenderedAutomaticCandidatesPending == automaticCandidatesPending &&
            ReferenceEquals(_lastRenderedRoom, room) &&
            ReferenceEquals(_lastRenderedCommunity, community) &&
            Equals(_lastRenderedSession, session) &&
            _lastRenderedBounds is Rect lastBounds &&
            lastBounds == bounds &&
            _lastRenderedEntitlements.SequenceEqual(
                entitlements,
                StringComparer.OrdinalIgnoreCase))
        {
            return true;
        }

        var content = modules is null
            ? ReadLocalSource() is { } localFrame ? ProjectLocalOwned(localFrame.Read(), workspace.Language)
                : ProjectSource(room, community, preference, workspace.Language, sourceMode == "community", session, localPresence)
            : (Scene: modules.Members.Scene, Command: modules.Notice.Command, Chat: modules.Chat.Chat.ToArray());
        content.Scene = MarkSelfInvisible(content.Scene, SelfInvisible);
        if (automaticCandidatesPending)
            content.Scene = content.Scene with { Context = content.Scene.Context with { WaitingForAutomaticCandidate = true } };
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, currentWorkspace)) return false;
        var continuity = SourceContinuity(content.Scene.Context.Kind, room, community);
        if (modules is null && (_lastRenderedSourceContinuity != continuity ||
            _lastRenderedSceneKind != content.Scene.Context.Kind))
            window.ClearAuthorizedContent(preserveDeviceLocalEvents: true, preserveAnnouncementReceipt: true);
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, currentWorkspace)) return false;
        _workspace = workspace;
        _surfaceBounds = bounds;
        _lastRenderedAutomaticCandidatesPending = automaticCandidatesPending;
        _lastRenderedSourceMode = sourceMode;
        window.RefreshWithDpi(
            new OverlayAuthorizedRoster(content.Scene.Players),
            content.Chat,
            ToDesktopLayout(_workspace.Layout),
            settings,
            rosterSettings,
            workspace.Language,
            hasFleet: content.Scene.HasContent,
            content.Command,
            localPresence ?? PlayerPresenceKind.AppOnline,
            session.Server.Shard ?? string.Empty,
            bounds,
            OverlayStartupTransitionContext.ForLanguage(workspace.Language),
            content.Scene.Context, targetDpiScale, modules);
        _presentedSourceFrame = frame;
        _lastRenderedSession = session;
        _lastRenderedLocalPresence = localPresence;
        _lastRenderedRoom = room;
        _lastRenderedCommunity = community;
        _lastRenderedSceneKind = content.Scene.Context.Kind;
        _lastRenderedSourceContinuity = continuity;
        _lastRenderedBounds = bounds;
        _lastRenderedDpiScale = targetDpiScale;
        _lastRosterPreferences = rosterPreferences;
        _lastRenderedEntitlements = entitlements;
        _lastRenderedModules = modules;
        if (modules is not null) ModulesPresented?.Invoke(modules, window.ObserveModules());
        return true;
    }

    // fromTimer: called by the game-window timer (diagnostics only: refresh.timer vs refresh.sync)
    private void EvaluateGameWindowRules(bool initialSync = false, bool fromTimer = false)
    {
        SampleOverlayUsage(); SyncNoticeSafety(); if (_livePreviewSurface is not null) { ValidateLivePreviewScope(); return; }
        if (ValidateMenuInformationLayer()) return;
        if (_workspace is null)
        {
            return;
        }

        var settings = _workspace.Settings;
        var running = StarCitizenProcessProbe.IsRunning();
        var foreground = TestRallyGameForeground ?? StarCitizenProcessProbe.IsForeground();
        ValidateReminder(foreground); SyncRally(foreground); SyncDirectUnread();
        var wasRunning = _previousGameRunning;
        var wasForeground = _previousGameForeground;
        _previousGameRunning = running;
        _previousGameForeground = foreground;
        ObserveStandbyGameRunning(running);
        UpdateFollowGameState(running, foreground);

        var openForStart = settings.AutoOpenOverlayOnGameStart && running &&
                           (initialSync || wasRunning == false);
        var openForForeground = settings.AutoOpenOverlayOnGameForeground && foreground &&
                                (initialSync || wasForeground == false);
        if (_window is not { IsVisible: true } && (openForStart || openForForeground))
        {
            _ = OpenCore(retry: false);
            return;
        }

        if ((_window is { IsVisible: true } || _openingCancellation is not null) &&
            settings.AutoCloseOverlayOnGameBackground &&
            wasForeground == true && !foreground)
        {
            _ = CloseCore();
            return;
        }

        if (_window is { IsVisible: true })
        {
            // 11-15 diagnostics: the game-window timer (750 ms) rebuilds the members scene each time while the HUD is up;
            // a sync takes the same path (review CX-HUD-RINGFLICKER-073-R3 P2)
            if (fromTimer) OverlayVisorRefreshCounts.Timer(); else OverlayVisorRefreshCounts.Sync();
            RefreshWindow();
        }
        else if (FinishPreparedOpenIfReady()) return;
        // An open HUD reports hotkey and follow-game changes too.
        _snapshot = _snapshot with
        {
            HotkeyState = _hotkeyState,
            FollowGameState = _followGameState
        };
    }

    private void UpdateFollowGameState(bool? running = null, bool? foreground = null)
    {
        if (_workspace is null)
        {
            _followGameState = "unavailable";
            return;
        }

        var settings = _workspace.Settings;
        if (!settings.AutoOpenOverlayOnGameStart &&
            !settings.AutoOpenOverlayOnGameForeground &&
            !settings.AutoCloseOverlayOnGameBackground)
        {
            _followGameState = "manual";
            return;
        }

        var gameRunning = running ?? StarCitizenProcessProbe.IsRunning();
        var gameForeground = foreground ?? StarCitizenProcessProbe.IsForeground();
        _followGameState = gameForeground
            ? "followingGame"
            : gameRunning ? "gameInBackground" : "waitingForGame";
    }

    private void ConfigureHotkey(string binding, bool enabled)
    {
        var menu = _menuHotkey;
        var plan = OverlayHotkeyBindingPolicy.Build(binding, enabled,
            menu?.Binding, menu is { Enabled: true } && menu.IsCurrent());
        if (plan.InformationState != OverlayHotkeyBindingState.Ready)
            plan = plan with { InformationHotkey = null };
        if (plan.MenuState != OverlayHotkeyBindingState.Ready)
            plan = plan with { MenuHotkey = null };
        // Workspace/content refresh is not a hotkey configuration change.
        // Preserve the raw-input key-down filter and the duplicate-trigger gate,
        // and avoid stopping its message thread on every source refresh.
        if (plan == _hotkeyPlan &&
            ((plan.InformationHotkey is null && plan.MenuHotkey is null && _hotkeyRoutes.Host.Count == 0 && _temporaryHotkeys.Count == 0) || _gameCompatibleHotkey.IsRunning))
            return;

        var previousState = _hotkeyState;
        var previousMenuState = _menuHotkeyState;
        _hotkeyPlan = plan;
        Interlocked.Increment(ref _hotkeyConfigurationRevision);
        _firstUseAcceptedHotkeyInputs = 0;
        _firstUseLastHotkeyOutcome = null;
        if (_messageWindow is null)
        {
            _hotkeyState = _menuHotkeyState = "unavailable";
            return;
        }

        var routes = _hotkeyRoutes.Build(plan.CreateGameCompatibleRoutes(0, MenuHotkeyCommand));
        var gameCompatible = (routes.Length > 0 || _gameCompatibleHotkey.IsRunning) && _gameCompatibleHotkey.Start(
            _messageWindow.Handle, WmGameCompatibleHotkey, routes);
        _menuHotkeyState = plan.MenuState switch
        {
            OverlayHotkeyBindingState.Ready => gameCompatible ? "registered" : "failed",
            OverlayHotkeyBindingState.Disabled => "disabled",
            OverlayHotkeyBindingState.ConflictWithInformation => "conflictWithInformation",
            OverlayHotkeyBindingState.ModifierRequired => "modifierRequired",
            OverlayHotkeyBindingState.Reserved => "reserved",
            _ => "invalid"
        };
        if (_menuHotkeyState != previousMenuState)
            DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=registration state=" + _menuHotkeyState);
        _hotkeyState = plan.InformationState == OverlayHotkeyBindingState.Disabled ? "disabled" :
            plan.InformationState != OverlayHotkeyBindingState.Ready ? "invalid" :
            gameCompatible ? "registered" : "failed";
        if (_hotkeyState != previousState)
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-raw-input | state={_hotkeyState}");
    }

    public bool IsVisible => !_disposed && Volatile.Read(ref _snapshot).IsVisible;

    private StarBridge.HostRuntime.Telemetry.OverlayTelemetryFacts? _telemetry;

    public void ReportTelemetry(StarBridge.HostRuntime.Telemetry.OverlayTelemetryFacts facts)
    {
        Volatile.Write(ref _telemetry, facts);
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return;
        dispatcher.BeginInvoke(() =>
        {
            if (!_disposed) _window?.SetTelemetry(facts);
        });
    }

    private sealed record LocalVitals(OverlayVisorVitals Vitals, float Health);
    private LocalVitals _localVitals = new(OverlayVisorVitals.Unknown, 0);

    /// <summary>
    /// The local player's own health for the visor's own row (user, 11-10: "连自己的血量一起做"; never shared): 0..1 while
    /// alive; <see cref="OverlayVisorVitals.Unknown"/> when there is no fresh reading. Any thread; only a change redraws.
    /// </summary>
    internal void ReportLocalVitals(OverlayVisorVitals vitals, float health)
    {
        var next = new LocalVitals(vitals, vitals == OverlayVisorVitals.Alive ? Math.Clamp(float.IsFinite(health) ? health : 0, 0, 1) : 0);
        if (Volatile.Read(ref _localVitals) == next) return;
        Volatile.Write(ref _localVitals, next);
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return;
        dispatcher.BeginInvoke(() =>
        {
            if (_disposed) return;
            var latest = Volatile.Read(ref _localVitals);
            _window?.SetLocalVitals(latest.Vitals, latest.Health);
        });
    }
    public bool HasDisplayDemand => !_disposed && Volatile.Read(ref _snapshot).WindowState is "open" or "suppressed";
    public InformationOverlayModuleDemand? ModuleDemand => Volatile.Read(ref _moduleDemand);

    public void RequestContentRefresh()
    {
        var dispatcher = _dispatcher;
        if ((!HasDisplayDemand && _snapshot.WindowState != "opening") || dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished ||
            Interlocked.CompareExchange(ref _contentRefreshQueued, 1, 0) != 0) return;
        try
        {
            dispatcher.BeginInvoke(() =>
            {
                Interlocked.Exchange(ref _contentRefreshQueued, 0);
                if (!_disposed && !FinishPreparedOpenIfReady() && HasDisplayDemand)
                {
                    if (!ValidateMenuInformationLayer()) { OverlayVisorRefreshCounts.Push(); RefreshWindow(); }
                }
            }, DispatcherPriority.DataBind);
        }
        catch (InvalidOperationException) { Interlocked.Exchange(ref _contentRefreshQueued, 0); }
    }

    private void StopHotkeyListener()
    {
        _hotkeyPlan = null;
        _gameCompatibleHotkey.Stop();
        _hotkeyTriggerGate.Reset();
    }

    private IntPtr MessageWindowProc(
        IntPtr hwnd,
        int message,
        IntPtr wParam,
        IntPtr lParam,
        ref bool handled)
    {
        _ = hwnd;
        _ = lParam;
        if (message == WmGameCompatibleHotkey)
        {
            handled = true;
            DispatchHotkey(wParam.ToInt32());
        }
        return IntPtr.Zero;
    }

    private void DispatchHotkey(int command)
    {
        if (command == MenuHotkeyCommand)
        {
            try { HandleMenuHotkeyTrigger(); }
            catch { DesktopRuntimeDiagnostics.WriteDiagnosticLog("menu-hotkey-intent-unavailable"); }
        }
        else if (command == 0) HandleHotkeyTrigger();
        else TriggerTemporaryHotkey(command);
    }

    private void HandleHotkeyTrigger()
    {
        if (_livePreviewSurface is not null) return;
        RefreshPresentationLanguage();
        if (_workspace?.HotkeyEnabled != true ||
            !_hotkeyTriggerGate.TryAccept(unchecked((uint)GetMessageTime())))
        {
            return;
        }

        try
        {
            // Only an admitted information-hotkey message reaches this point;
            // registration, timer ticks, menu keys and normal Open never count.
            if (_firstUseAcceptedHotkeyInputs < 9007199254740991) _firstUseAcceptedHotkeyInputs++;
            _firstUseLastHotkeyOutcome = "failed";
            var result = _window is { IsVisible: true } || _openingCancellation is not null ? CloseCore() : OpenCore(retry: false);
            _firstUseLastHotkeyOutcome = result.WindowState;
        }
        catch (Exception exception)
        {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-hotkey-failed | {exception}");
            if (_workspace is not null)
            {
                _snapshot = FailedSnapshot(_workspace, ResolveFailureCode(exception), retryable: true);
            }
        }
        finally { PublishStateIfChanged(); }
    }

    private void RunControlThread()
    {
        try
        {
            _dispatcher = Dispatcher.CurrentDispatcher;
            var parameters = new HwndSourceParameters("StarBridge.NativeOverlayRuntime")
            {
                WindowStyle = WsPopup,
                ExtendedWindowStyle = WsExToolWindow | WsExNoActivate,
                PositionX = -32000,
                PositionY = -32000,
                Width = 1,
                Height = 1
            };
            _messageWindow = new HwndSource(parameters);
            _messageWindow.AddHook(MessageWindowProc);
            _gameWindowTimer = new DispatcherTimer(
                TimeSpan.FromMilliseconds(750),
                DispatcherPriority.Background,
                (_, _) =>
                {
                    try
                    {
                        EvaluateGameWindowRules(fromTimer: true);
                        ObserveInstalledAppearanceRuntime();
                    }
                    catch (Exception exception)
                    {
                        DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-follow-game-failed | {exception}");
                    }
                    PublishStateIfChanged();
                },
                _dispatcher);
            _gameWindowTimer.Start();
            _started.Set();
            Dispatcher.Run();
        }
        catch (Exception exception)
        {
            _startupException = exception;
            _started.Set();
        }
        finally
        {
            CleanupOnControlThread();
        }
    }

    private void CleanupOnControlThread()
    {
        if (_controlThreadCleanedUp)
        {
            return;
        }
        _controlThreadCleanedUp = true;
        CloseLivePreviewCore(restore: false);
        CloseAppearancePreviewCore(); EndRank(atOnce: true); ClearRallyOnControlThread();
        _gameWindowTimer?.Stop();
        _gameWindowTimer = null;
        StopHotkeyListener();
        _gameCompatibleHotkey.Dispose();
        TryCloseWindow();
        DisposeInstalledAppearanceRuntime();
        if (_messageWindow is not null)
        {
            _messageWindow.RemoveHook(MessageWindowProc);
            _messageWindow.Dispose();
            _messageWindow = null;
        }
    }

    private void OverlayClosed(object? sender, EventArgs e)
    {
        if (sender is OverlayCompositionHudWindow overlay)
        {
            overlay.Closed -= OverlayClosed;
        }
        if (ReferenceEquals(_window, sender))
        {
            _appearanceFocusTimer?.Stop();
            _appearanceFocusTimer = null;
            _window = null;
            _lastRenderedModules = null;
            _moduleFailure = null;
            ScheduleModuleValidation(null);
        }
        _snapshot = SetHealthySnapshot("closed", isVisible: false);
        PublishStateIfChanged();
    }

    private void TryCloseWindow()
    {
        StartModuleSync(null);
        var pending = _openingCancellation;
        _openingCancellation = null;
        pending?.Cancel();
        _appearanceFocusTimer?.Stop();
        _appearanceFocusTimer = null;
        var window = _window;
        _window = null;
        ObserveInstalledAppearanceRuntime();
        _lastRenderedSession = null;
        _lastRenderedBounds = null;
        _lastRenderedEntitlements = [];
        _lastRenderedModules = null;
        _moduleFailure = null;
        ScheduleModuleValidation(null);
        if (window is null)
        {
            return;
        }
        window.Closed -= OverlayClosed;
        try
        {
            window.Close();
        }
        catch (Exception exception)
        {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-close-failed | {exception}");
        }
    }

    private InformationOverlayRuntimeSnapshot SetHealthySnapshot(string state, bool isVisible)
    {
        if (PublishGraphicsUnsupported()) return _snapshot; var workspace = _workspace;
        var resolution = OverlaySkinCatalog.ResolveForDrawing(
            workspace?.Settings ?? InformationOverlayDefaults.DefaultSettings,
            SafeReadEntitlements());
        _snapshot = new InformationOverlayRuntimeSnapshot(
            state,
            isVisible,
            workspace?.Revision ?? 0,
            _hotkeyState,
            _followGameState,
            resolution.RequestedSkin.ToString(),
            resolution.EffectiveSkin.ToString(),
            !resolution.IsAvailable,
            isVisible ? _moduleFailure : null,
            Retryable: isVisible && ModuleFailureRetryable);
        ObserveInstalledAppearanceRuntime();
        return _snapshot;
    }

    // An installed private appearance may account for normal runtime use.
    // Preview has its own owner and never publishes a normal open receipt.
    // Public builds erase this hook and contain no appearance progress policy.
    partial void ObserveInstalledAppearanceRuntime();
    partial void InitializeInstalledAppearanceRuntime(string? dataRoot, IInstalledAppearanceProgress? progress);
    partial void PrepareInstalledAppearanceWindow(OverlayCompositionHudWindow overlay);
    partial void DisposeInstalledAppearanceRuntime();

    private static InformationOverlayRuntimeSnapshot FailedSnapshot(
        InformationOverlayRuntimeWorkspace workspace,
        string failureCode,
        bool retryable)
    {
        var requested = workspace.Settings.EffectiveRequestedSkin.ToString();
        return new InformationOverlayRuntimeSnapshot(
            "failed",
            IsVisible: false,
            workspace.Revision,
            HotkeyState: workspace.HotkeyEnabled ? "failed" : "disabled",
            FollowGameState: "unavailable",
            RequestedSkin: requested,
            EffectiveSkin: OverlaySkin.Default.ToString(),
            UsedFallbackSkin: workspace.Settings.EffectiveRequestedSkin != OverlaySkin.Default,
            failureCode,
            retryable);
    }

    private static string ResolveFailureCode(Exception exception) => exception switch
    {
        _ when FindGraphicsUnsupported(exception) is not null => "overlay.graphics_unsupported",
        TimeoutException => "overlay.runtime_start_timeout",
        UnauthorizedAccessException => "overlay.runtime_permission_denied",
        _ => "overlay.runtime_open_failed"
    };

    private static IReadOnlyList<OverlayLayoutItem> ToDesktopLayout(
        IReadOnlyList<InformationOverlayLayoutItem> layout) =>
        OverlayLayoutItem.ParseMany(InformationOverlayLayoutItem.SerializeMany(layout)).ToArray();

    private static OverlayCommandState BuildCommandState(string language)
    {
        if (language.Equals("zh-Hant", StringComparison.OrdinalIgnoreCase))
        {
            return new OverlayCommandState(
                "資訊浮層",
                "已準備就緒，可用資訊會自動顯示。",
                null, null, null, null);
        }
        if (language.Equals("zh", StringComparison.OrdinalIgnoreCase))
        {
            return new OverlayCommandState(
                "信息浮层",
                "已准备就绪，可用信息会自动显示。",
                null, null, null, null);
        }
        return new OverlayCommandState(
            "INFORMATION OVERLAY",
            "Ready. Available information will appear automatically.",
            null, null, null, null);
    }

    private GameLogSessionSnapshot SafeReadSession()
    {
        if (ReadLocalSource() is { } frame) return frame.Read().Session;
        try
        {
            return ReadFrameAccount(owner => owner.CurrentGameSession, _sessionProvider, GameLogSessionSnapshot.Empty)
                ?? GameLogSessionSnapshot.Empty;
        }
        catch
        {
            return GameLogSessionSnapshot.Empty;
        }
    }

    private OverlayRosterSelectionSettings ReadRosterSettings()
    {
        var prefs = SafeReadRosterPreferences();
        _lastRosterPreferences = prefs;
        return OverlayRosterSelectionSettings.FromHostPreferences(prefs);
    }

    private InformationOverlayRosterPreferences SafeReadRosterPreferences()
    {
        if (ReadLocalSource() is not null) return InformationOverlayRosterPreferences.Empty;
        try
        {
            return ReadFrameAccount(owner => owner.CurrentOverlayRosterPreferences, _rosterPreferences,
                InformationOverlayRosterPreferences.Empty) ?? InformationOverlayRosterPreferences.Empty;
        }
        catch { return InformationOverlayRosterPreferences.Empty; }
    }

    private string[] SafeReadEntitlements()
    {
        if (ReadLocalSource() is not null) return [];
        try
        {
            return (ReadFrameAccount<IReadOnlyList<string>>(owner => owner.CurrentOverlayEntitlements, _entitlementProvider, []) ?? [])
                .Select(value => value?.Trim())
                .Where(value => !string.IsNullOrWhiteSpace(value) && value.Length <= 80)
                .Select(value => value!)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .OrderBy(value => value, StringComparer.OrdinalIgnoreCase)
                .Take(64)
                .ToArray();
        }
        catch
        {
            return [];
        }
    }

    private Rect ResolveTargetSurfaceBounds(out double targetDpiScale)
    {
        targetDpiScale = 1;
        if (TestSurfaceBounds is { } testBounds) return testBounds;
        var gameWindow = StarCitizenProcessProbe.FindMainWindow();
        if (TryResolveScreenBounds(gameWindow, out var gameBounds, out targetDpiScale))
        {
            return gameBounds;
        }
        var primary = WinForms.Screen.PrimaryScreen;
        if (primary is not null && primary.Bounds.Width > 1 && primary.Bounds.Height > 1)
        {
            var dpi = GetDpiForSystem();
            var scale = dpi > 0 ? dpi / 96d : 1d;
            targetDpiScale = scale;
            return new Rect(
                primary.Bounds.Left / scale,
                primary.Bounds.Top / scale,
                primary.Bounds.Width / scale,
                primary.Bounds.Height / scale);
        }
        return new Rect(
            SystemParameters.VirtualScreenLeft,
            SystemParameters.VirtualScreenTop,
            Math.Max(1, SystemParameters.VirtualScreenWidth),
            Math.Max(1, SystemParameters.VirtualScreenHeight));
    }

    private static bool TryResolveScreenBounds(IntPtr handle, out Rect bounds, out double targetDpiScale)
    {
        bounds = default;
        targetDpiScale = 1;
        if (handle == IntPtr.Zero)
        {
            return false;
        }
        try
        {
            var screen = WinForms.Screen.FromHandle(handle);
            var dpi = GetDpiForWindow(handle);
            var scale = dpi > 0 ? dpi / 96d : 1d;
            targetDpiScale = scale;
            bounds = new Rect(
                screen.Bounds.Left / scale,
                screen.Bounds.Top / scale,
                screen.Bounds.Width / scale,
                screen.Bounds.Height / scale);
            return bounds.Width > 1 && bounds.Height > 1;
        }
        catch
        {
            return false;
        }
    }

    private static void TryFocusGameWindow()
    {
        var handle = StarCitizenProcessProbe.FindMainWindow();
        if (handle != IntPtr.Zero)
        {
            _ = SetForegroundWindow(handle);
        }
    }

    public void Dispose()
    {
        Dispatcher? dispatcher;
        IOverlayVisorMusicSource? source;
        lock (_lifetimeLock)
        {
            if (_disposed)
            {
                return;
            }
            _disposed = true;
            dispatcher = _dispatcher;
            source = _visorMusicSource;
        }

        source?.Stop();
        var musicStop = source is IAsyncDisposable music ? music.DisposeAsync().AsTask() : Task.CompletedTask;
        var cleanup = Task.Run(async () =>
        {
            try { DisposeRuntime(dispatcher); }
            finally { await musicStop.ConfigureAwait(false); }
        });

        // A window may have been detached while its dispatcher is still running.
        // Its dispatcher must stay available for control-thread cleanup.
        var currentThread = Thread.CurrentThread;
        bool onControlThread = ReferenceEquals(currentThread, _thread);
        if (!onControlThread && Dispatcher.FromThread(currentThread) is not null) return;

        // The control dispatcher cannot wait for a cleanup that invokes that same dispatcher.
        if (!(onControlThread ? musicStop : cleanup).Wait(TimeSpan.FromSeconds(2)))
            DesktopRuntimeDiagnostics.WriteDiagnosticLog("overlay runtime stop timed out");
    }

    private void DisposeRuntime(Dispatcher? dispatcher)
    {
        if (_accountBinding is not null) _accountBinding.OverlaySourceChanged -= QueueOverlaySourceRefresh;
        if (_pointsAppearanceOwnership is not null)
        {
            _pointsAppearanceOwnership.Dispose();
            OverlayAppearanceOwnership.ClearSource(_pointsAppearanceOwnership);
        }

        if (dispatcher is not null && !dispatcher.HasShutdownStarted && !dispatcher.HasShutdownFinished)
        {
            try
            {
                dispatcher.Invoke(CleanupOnControlThread, DispatcherPriority.Send);
                dispatcher.BeginInvokeShutdown(DispatcherPriority.Send);
            }
            catch
            {
            }
        }
        if (_thread.IsAlive && !ReferenceEquals(Thread.CurrentThread, _thread))
        {
            _ = _thread.Join(TimeSpan.FromSeconds(5));
        }
        _started.Dispose();
    }

    /// <summary>
    /// Creates the visor's music source (0.7.4 夜幕之声); set by the Windows runtime factory, null where there is no music
    /// capture (then the look draws without music).
    /// </summary>
    internal Func<IOverlayVisorMusicSource>? VisorMusicSourceFactory { get; init; }
    private IOverlayVisorMusicSource? _visorMusicSource;
    private IOverlayVisorMusicSource? VisorMusicSource
    {
        get
        {
            lock (_lifetimeLock)
                return _disposed ? null : _visorMusicSource ??= VisorMusicSourceFactory?.Invoke();
        }
    }

    [DllImport("user32.dll")]
    private static extern int GetMessageTime();

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr handle);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForSystem();

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr handle);
}
