namespace StarBridge.Desktop;

using System.Windows.Threading;
using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Overlay;

// A running rally owns the top notice slot. With the overlay open it is drawn there; with
// the overlay closed the same slot is drawn alone at the same place over the game, click-
// through, and it goes away when the rally is answered, ended or over.
public sealed partial class NativeInformationOverlayRuntime : IRallyBannerSink
{
    private InformationOverlayReminder? _rally;
    private bool _rallyIsSample;
    private OverlayCompositionHudWindow? _rallyBanner;
    private OverlayCompositionHudWindow? _rallyShownOn;
    internal bool? TestRallyGameForeground { get; set; }

    public async ValueTask<bool> TryPresentAsync(RallyBannerNotice notice, CancellationToken cancellationToken)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return false;
        var reminder = new InformationOverlayReminder(notice.Id, 0, 0, notice.Preview, notice.IsCurrent)
            { Rally = new(notice.Text, notice.ExpiresAt, notice.Sample, notice.AcceptBinding, notice.DeclineBinding) };
        // Shown only once its frame is drawn, as for the other reminders (12-03 review P1, simple version).
        try
        {
            var operation = dispatcher.InvokeAsync(() =>
            {
                cancellationToken.ThrowIfCancellationRequested();
                return PresentRallyFrameOnControlThread(reminder);
            }, DispatcherPriority.Send, cancellationToken);
            var drawn = await operation.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
            return drawn is not null &&
                await drawn.WaitAsync(ReminderFrameTimeout, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception)
        {
            cancellationToken.ThrowIfCancellationRequested();
            return false;
        }
    }

    public void Clear(Guid id)
    {
        var dispatcher = _dispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished) return;
        dispatcher.BeginInvoke(() => { if (_rally?.Id == id) ClearRallyOnControlThread(); }, DispatcherPriority.Send);
    }

    // A real rally that arrives while the game is in the background is kept and
    // shown once the game is in front again, while it is current.
    private Task<bool>? PresentRallyFrameOnControlThread(InformationOverlayReminder reminder)
    {
        if (_disposed || _workspace is null || !reminder.IsCurrent()) return null;
        // "Try it" never takes the slot from a running real rally.
        if (reminder.Rally!.Sample && _rally is { } held && !_rallyIsSample && held.IsCurrent()) return null;
        // only a rally still current is updated in place; one already due (its clear not run yet) is shown again from the start
        var updating = _rally is { } current && current.Id == reminder.Id && current.IsCurrent();
        if (!updating) ClearRallyOnControlThread();
        _rally = reminder;
        // "Try it" in the client shows the banner even with the game in the background.
        _rallyIsSample = reminder.Rally!.Sample;
        return SyncRally(StarCitizenProcessProbe.IsForeground(), refreshCurrent: updating);
    }

    private Task<bool>? SyncRally(bool gameForeground, bool refreshCurrent = false)
    {
        gameForeground = TestRallyGameForeground ?? gameForeground;
        SyncRank(gameForeground);
        // a band window still playing its disappear goes at once when the menu opens, the game is in the background, the overlay
        // shows, a live preview runs or a new rally is held
        if (_fadingRallyBanner is not null && (!gameForeground || MenuActive || _livePreviewSurface is not null || _window is { IsVisible: true }
                || _rally is not null))
            DropFadingRallyBanner();
        if (_rally is not { } rally) return null;
        if (_disposed || !rally.IsCurrent() || _workspace is null) { ClearRallyOnControlThread(); return null; }
        var bannerAllowed = !MenuActive && _livePreviewSurface is null && (gameForeground || _rallyIsSample);
        SourceFrame? openedFrame = null;
        OverlayCompositionHudWindow? target = _window is { IsVisible: true } open ? open
            : bannerAllowed ? _rallyBanner ?? OpenRallyBanner(out openedFrame) : null;
        if (!ReferenceEquals(target, _rallyBanner)) CloseRallyBanner();
        if (ReferenceEquals(target, _rallyShownOn))
        {
            if (!refreshCurrent || target is null) return null;
        }
        else _rallyShownOn?.ClearRally(rally.Id);
        if (!ReferenceEquals(_rally, rally)) return null;
        if (_disposed || !rally.IsCurrent() || _workspace is not { } workspace)
        {
            ClearRallyOnControlThread();
            return null;
        }
        if (openedFrame is { IsCurrent: false })
        {
            CloseRallyBanner();
            return null;
        }
        if (target is null || !target.ShowRally(RallySlotFor(rally, workspace.Language)))
        {
            _rallyShownOn = null;
            return null;
        }
        _rallyShownOn = target;
        return target.LastPublishedFrameDrawn;
    }

    private void ClearRallyOnControlThread()
    {
        // shutting down: nothing plays, the band window goes at once
        if (_controlThreadCleanedUp) DropFadingRallyBanner();
        var rally = _rally;
        _rally = null;
        _rallyIsSample = false;
        if (rally is not null) _rallyShownOn?.ClearRally(rally.Id);
        _rallyShownOn = null;
        // the rally ended: the band window may play the band's disappear first (an appearance that animates it, motion on)
        CloseRallyBanner(rallyEnded: true);
    }

    // Runs before the menu and live-preview early returns of the game-window check: a
    // revoked message preview and a banner that must not show never wait for them.
    private void SyncNoticeSafety()
    {
        RevokeReminderPreview();
        if (_livePreviewSurface is not null || MenuActive) SyncRally(gameForeground: false);
    }

    private OverlayCompositionHudWindow? OpenRallyBanner(out SourceFrame? openedFrame)
    {
        openedFrame = null;
        if (_graphicsUnsupported || _livePreviewSurface is not null || MenuActive || _workspace is not { } workspace) return null;
        for (var attempt = 0; attempt < 3; attempt++)
        {
            OverlayCompositionHudWindow? opened = null;
            var frame = WithSourceFrame(source => TryOpenRallyBanner(workspace, source, out opened) ? source : null);
            if (frame is null) continue;
            openedFrame = frame;
            return opened;
        }
        return null;
    }

    private bool TryOpenRallyBanner(InformationOverlayRuntimeWorkspace workspace, SourceFrame frame,
        out OverlayCompositionHudWindow? opened)
    {
        opened = null;
        var surface = ResolveTargetSurfaceBounds(out var dpi);
        var settings = RallyBannerSettings(OverlaySkinCatalog.ResolveForDrawing(workspace.Settings,
            SafeReadEntitlements(), ReadFramePoints).Settings);
        var rosterSettings = ReadRosterSettings();
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, workspace)) return false;
        TestRallyWindowCreationAttempts++;
        var banner = new OverlayCompositionHudWindow(new OverlayAuthorizedRoster([]), [], ToDesktopLayout(workspace.Layout),
            settings, rosterSettings, workspace.Language, hasFleet: false, BuildCommandState(workspace.Language) with
            { NoticeTitle = "", NoticeText = "" }, PlayerPresenceKind.AppOnline, string.Empty, surface,
            OverlayStartupTransitionContext.ForLanguage(workspace.Language), OverlaySceneContext.Local(settings.ScenePreference), dpi);
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, workspace))
        {
            banner.Dispose();
            return false;
        }
        banner.SetMenuAbove(_menuWindow);
        Exception? failure = null;
        if (!OverlayStartupBoundary.TryShow(banner.Show, banner.Close, exception => failure = exception))
        {
            if (RememberGraphicsUnsupported(failure)) return true;
            DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-rally-banner-failed | {failure}");
            return true;
        }
        banner.Closed += RallyBannerClosed;
        opened = _rallyBanner = banner;
        return true;
    }

    // Only the notice slot: every other module, the crosshair and the startup transition stay off.
    private static OverlayDisplaySettings RallyBannerSettings(OverlayDisplaySettings drawn) => drawn with
    {
        ShowNotice = false, ShowSquads = false, ShowMission = false, ShowMembers = false, ShowChat = false,
        ShowEventNotifications = false, ShowCrosshair = false, EnableStartupTransition = false,
        AutoFocusGameWindowOnOpen = false
    };

    private bool RefreshRallyBannerAppearance(InformationOverlayRuntimeWorkspace workspace,
        OverlayDisplaySettings drawn, SourceFrame frame)
    {
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, workspace)) return false;
        if (_rallyBanner is not { } banner) return true;
        var surface = ResolveTargetSurfaceBounds(out var dpi);
        var settings = RallyBannerSettings(drawn);
        var rosterSettings = ReadRosterSettings();
        if (!frame.IsCurrent || !ReferenceEquals(_workspace, workspace)) return false;
        banner.RefreshWithDpi(new OverlayAuthorizedRoster([]), [], ToDesktopLayout(workspace.Layout),
            settings, rosterSettings, workspace.Language, hasFleet: false, BuildCommandState(workspace.Language) with
            { NoticeTitle = "", NoticeText = "" }, PlayerPresenceKind.AppOnline, string.Empty, surface,
            OverlayStartupTransitionContext.ForLanguage(workspace.Language), OverlaySceneContext.Local(settings.ScenePreference), dpi);
        return true;
    }

    /// <param name="rallyEnded">The rally was cleared or is due (the band may disappear first); any other reason (menu, game in the
    /// background, the overlay taking the band over) closes at once.</param>
    private void CloseRallyBanner(bool rallyEnded = false)
    {
        if (_rallyBanner is not { } banner) return;
        if (ReferenceEquals(_rankShownOn, banner))
        {
            // a top-100 place still plays on it: the window goes when that ends
            if (rallyEnded && !_controlThreadCleanedUp) return;
            DropRank();
        }
        _rallyBanner = null;
        if (ReferenceEquals(_rallyShownOn, banner)) _rallyShownOn = null;
        if (_rally is { } rally) banner.ClearRally(rally.Id); // stops its minute clock
        banner.Closed -= RallyBannerClosed;
        try
        {
            if (rallyEnded && !_controlThreadCleanedUp)
            {
                // held until it has closed, so a menu, the game in the background or the overlay can still take it away at once
                DropFadingRallyBanner();
                _fadingRallyBanner = banner;
                banner.Closed += FadingRallyBannerClosed;
                banner.CloseAfterBand();
            }
            else banner.Close();
        }
        catch (Exception exception) { DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-rally-banner-close-failed | {exception}"); }
    }

    /// <summary>The band window playing its disappear after the rally ended (null once it has closed or was taken away).</summary>
    private OverlayCompositionHudWindow? _fadingRallyBanner;

    private void FadingRallyBannerClosed(object? sender, EventArgs e)
    {
        if (sender is OverlayCompositionHudWindow banner) banner.Closed -= FadingRallyBannerClosed;
        if (ReferenceEquals(_fadingRallyBanner, sender)) _fadingRallyBanner = null;
    }

    /// <summary>The band window playing its disappear goes at once (it never waits for the disappear to finish).</summary>
    private void DropFadingRallyBanner()
    {
        if (_fadingRallyBanner is not { } fading) return;
        _fadingRallyBanner = null;
        fading.Closed -= FadingRallyBannerClosed;
        try { fading.Dispose(); }
        catch (Exception exception) { DesktopRuntimeDiagnostics.WriteDiagnosticLog($"native-overlay-rally-banner-drop-failed | {exception}"); }
    }

    private void RallyBannerClosed(object? sender, EventArgs e)
    {
        if (sender is OverlayCompositionHudWindow banner) banner.Closed -= RallyBannerClosed;
        if (!ReferenceEquals(_rallyBanner, sender)) return;
        _rallyBanner = null;
        if (ReferenceEquals(_rankShownOn, sender)) DropRank();
        if (ReferenceEquals(_rallyShownOn, sender)) _rallyShownOn = null;
    }
}
