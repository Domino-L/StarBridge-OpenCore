using System.IO;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// 夜影 v2 W3-2: the notice band's own motion (appear, update, a minute going by, the last-minute blink with its wake and frame cap,
/// disappear, and disappear as its own window closes), the members' scene change (old content kept for the hold, then drawn) and a
/// module that goes (folded, then nothing left). The default look keeps its behaviour: no lifecycle, no hold, gone at once.
/// </summary>
internal static partial class OverlayVisorTests
{
    private static void CheckAppearanceBand(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        CheckAppearanceBandDefault(surface, scene);
        CheckDefaultNoticeLine(surface, scene);
        CheckAppearanceBandMotion(surface, alternate);
        CheckAppearanceBandDwell(surface, alternate);
        CheckAppearanceBandGone(surface, alternate);
        CheckAppearanceSceneHold(surface, scene, alternate);
        CheckAppearanceModuleGone(surface, scene, alternate);
        CheckAppearanceBandHint();
        CheckAppearanceBlinkWakeZone();
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        CheckVerdictBandMotion(surface, scene);
#endif
        RunVisorCheck(nameof(CheckAppearanceBandWindowClose), CheckAppearanceBandWindowClose);
        RunVisorCheck(nameof(CheckAppearanceBandWindowHidden), CheckAppearanceBandWindowHidden);
    }

    private static OverlayVisorScene AppearanceBandScene(OverlayVisorScene look) =>
        look with { ShowTeam = false, ShowEvents = false, ShowChat = false, ShowNotice = true };

    /// <summary>The band's area in the frame (screen pixels).</summary>
    private static (int X0, int Y0, int X1, int Y1) AppearanceBandArea(OverlayVisorRenderer renderer, OverlayVisorScene look, (float X, float Y) at)
    {
        var scale = AppearanceHeight / 1080f;
        var g = OverlayVisorRenderer.Compact * look.Style.SizeFactor;
        return ((int)(at.X * scale), Math.Max(0, (int)((at.Y - 20 * g) * scale)),
            Math.Min(AppearanceWidth, (int)((at.X + OverlayVisorDraw.TopWidth * g) * scale)), Math.Min(AppearanceHeight, (int)((at.Y + 200 * g) * scale)));
    }

    private static void CheckAppearanceBandDefault(AppearanceSurface surface, OverlayVisorScene scene)
    {
        var band = AppearanceBandScene(scene);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, band with { ShowNotice = false }, 1);
        surface.Draw(renderer, band, 2);
        RequireAppearance(renderer.Animating(2.5) && typeof(OverlayVisorRenderer).GetField("_groupTimes", All)!.GetValue(renderer) is null, "default visor: the band keeps its own pulse, no appearance lifecycle");
        var area = AppearanceBandArea(renderer, band, renderer.Positions["top"]);
        surface.Draw(renderer, band, 9);
        var gone = AppearanceFrame(surface, renderer, band with { ShowNotice = false }, 10);
        var none = AppearanceFrame(surface, empty, band with { ShowNotice = false }, 10);
        RequireAppearance(AppearanceAreaSame(gone, none, area) && !renderer.Animating(10) && renderer.MotionFrameCap == 0,
            "default visor: a band that goes is gone at once");
    }

    private static void CheckAppearanceBandMotion(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var band = AppearanceBandScene(alternate);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, band with { ShowNotice = false }, 1);
        surface.Draw(renderer, band, 2);
        var redraws = renderer.Redraws;
        foreach (var at in new[] { 2.1, 2.3, 2.5, 2.7, 2.9 })
        {
            surface.Draw(renderer, band, at);
            RequireAppearance(renderer.Animating(at), $"夜影 band: it appears with its own motion ({at - 2:F1} s)");
        }
        RequireAppearance(renderer.Redraws == redraws, "夜影 band: the appear is composed, the band is not redrawn");
        surface.Draw(renderer, band, 2.95);
        RequireAppearance(!renderer.Animating(2.95), "夜影 band: still once it has appeared (about 0.9 s)");

        var updated = band with { NoticeBody = "八点半，新巴贝奇" };
        surface.Draw(renderer, updated, 5);
        redraws = renderer.Redraws;
        foreach (var at in new[] { 5.1, 5.2, 5.4 }) surface.Draw(renderer, updated, at);
        RequireAppearance(renderer.Animating(5.4) && renderer.Redraws == redraws, "夜影 band: an update is composed after its one redraw (no replay)");
        surface.Draw(renderer, updated, 5.5);
        RequireAppearance(!renderer.Animating(5.5), "夜影 band: still after the update (about 0.45 s)");

        var ticked = updated with { NoticeTimer = "剩余 26 分钟" };
        surface.Draw(renderer, ticked, 7);
        surface.Draw(renderer, ticked, 7.2);
        RequireAppearance(renderer.Animating(7.2), "夜影 band: a minute going by ticks");
        surface.Draw(renderer, ticked, 7.6);
        RequireAppearance(!renderer.Animating(7.6), "夜影 band: the tick lasts under half a second");
    }

    private static void CheckAppearanceBandDwell(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var clock = new AppearanceClock();
        var due = clock.Now + TimeSpan.FromSeconds(50);
        var band = AppearanceBandScene(alternate) with { NoticeTimer = "剩余 1 分钟", NoticeExpiresAt = due };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock };
        surface.Draw(renderer, band, 1);
        surface.Draw(renderer, band, 3);
        // 10 s into the last minute: a blink starts every 2 s and lasts 0.8 s
        RequireAppearance(renderer.Animating(3) && renderer.MotionFrameCap == 30, "夜影 band: the last-minute blink runs, capped at 30 frames a second");
        renderer.PauseAppearanceMotion();
        RequireAppearance(!renderer.Animating(3) && renderer.MotionFrameCap == 0, "夜影 band: hidden, the blink asks for no frames");
        surface.Draw(renderer, band, 3);
        clock.Now += TimeSpan.FromSeconds(0.9);
        surface.Draw(renderer, band, 3.9);
        RequireAppearance(!renderer.Animating(3.9) && renderer.NextRefreshAt is { } wake &&
            Math.Abs((wake - clock.Now).TotalSeconds - 1.1) < 0.01 && !renderer.RefreshIsClock,
            "夜影 band: between blinks nothing draws; the next blink wakes it");
        var busy = 0;
        for (var n = 0; n < 120; n++)
        {
            clock.Now += TimeSpan.FromSeconds(1 / 60.0);
            surface.Draw(renderer, band, 4 + n / 60.0);
            if (renderer.Animating(4 + n / 60.0)) busy++;
        }
        RequireAppearance(busy is >= 40 and <= 56, $"夜影 band: about four in ten frames of a 2 s cycle blink ({busy}/120)");
        clock.Now = due - TimeSpan.FromMinutes(3);
        surface.Draw(renderer, band with { NoticeTimer = "剩余 3 分钟" }, 20);
        surface.Draw(renderer, band with { NoticeTimer = "剩余 3 分钟" }, 21);
        RequireAppearance(!renderer.Animating(21) && renderer.NextRefreshAt == due - TimeSpan.FromMinutes(1),
            "夜影 band: before the last minute it waits for it");
        clock.Now = due + TimeSpan.FromSeconds(5);
        surface.Draw(renderer, band, 22);
        surface.Draw(renderer, band, 22.6);
        RequireAppearance(!renderer.Animating(22.6) && renderer.NextRefreshAt is null, "夜影 band: past the rally time no blink and no wake");
        var fleet = band with { NoticeIsRally = false, NoticeExpiresAt = null, NoticeTimer = "" };
        using var notice = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(notice, fleet, 1);
        surface.Draw(notice, fleet, 3);
        RequireAppearance(!notice.Animating(3) && notice.NextRefreshAt is null, "夜影 band: a fleet notice has no dwell");
    }

    private static void CheckAppearanceBandGone(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var band = AppearanceBandScene(alternate);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, band, 1);
        surface.Draw(renderer, band, 5);
        var area = AppearanceBandArea(renderer, band, renderer.Positions["top"]);
        var cleared = band with { ShowNotice = false };
        var none = AppearanceFrame(surface, empty, cleared, 10.12);
        var going = AppearanceFrame(surface, renderer, cleared, 10);
        going = AppearanceFrame(surface, renderer, cleared, 10.12);
        RequireAppearance(renderer.Animating(10.12) && !AppearanceAreaSame(going, none, area), "夜影 band: it closes after it goes");
        var gone = AppearanceFrame(surface, renderer, cleared, 10.4);
        RequireAppearance(!renderer.Animating(10.4) && AppearanceAreaSame(gone, none, area), "夜影 band: nothing of it is left once closed");
        surface.Draw(renderer, cleared, 11);
        RequireAppearance(AppearanceAreaSame(ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight), none, area),
            "夜影 band: and it does not come back");

        // the band's own window: the band is cleared and the window closes in the same moment
        using var window = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(window, band, 1);
        surface.Draw(window, band, 5);
        var closing = cleared with { CloseAt = 12 };
        surface.Draw(window, closing, 12);
        var mid = AppearanceFrame(surface, window, closing, 12.1);
        RequireAppearance(!AppearanceAreaSame(mid, none, area), "夜影 band: its own window closing plays its disappear");
        var end = AppearanceFrame(surface, window, closing, 12.42);
        RequireAppearance(end.All(v => v == 0), "夜影 band: its window closed leaves no trace");

        using var still = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var reduced = band with { ModuleMotion = false };
        surface.Draw(still, reduced with { ShowNotice = false }, 1);
        surface.Draw(still, reduced, 2);
        RequireAppearance(!still.Animating(2.2), "夜影 band: with motion off it simply shows");
        var off = AppearanceFrame(surface, still, reduced with { ShowNotice = false }, 3);
        RequireAppearance(!still.Animating(3) && AppearanceAreaSame(off, none, area), "夜影 band: with motion off it simply goes");
    }

    private static void CheckAppearanceSceneHold(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        var team = alternate with { ShowEvents = false, ShowChat = false, ShowNotice = false, TeamTitle = "小队" };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, team, 1);
        surface.Draw(renderer, team, 5);
        var redraws = renderer.Redraws;
        var command = team with { TeamTitle = "指挥" };
        surface.Draw(renderer, command, 20);
        surface.Draw(renderer, command, 20.1);
        RequireAppearance(renderer.Redraws == redraws && renderer.Animating(20.1), "夜影 scene change: the old members stay while they fold away");
        surface.Draw(renderer, command, 20.25);
        RequireAppearance(renderer.Redraws == redraws + 1 && renderer.Animating(20.25), "夜影 scene change: then the new ones are drawn and open");
        surface.Draw(renderer, command, 21);
        RequireAppearance(!renderer.Animating(21), "夜影 scene change: still afterwards");
        redraws = renderer.Redraws;
        surface.Draw(renderer, team, 30);
        surface.Draw(renderer, command, 30.1);
        RequireAppearance(!renderer.Animating(30.1) && renderer.Redraws == redraws, "夜影 scene change: switched back before the fold, nothing plays");

        var plain = scene with { ShowEvents = false, ShowChat = false, ShowNotice = false, TeamTitle = "小队" };
        using var visor = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(visor, plain, 1);
        surface.Draw(visor, plain, 5);
        redraws = visor.Redraws;
        surface.Draw(visor, plain with { TeamTitle = "指挥" }, 20);
        RequireAppearance(visor.Redraws == redraws + 1 && !visor.Animating(20), "default visor: a scene change is drawn at once");
    }

    private static void CheckAppearanceModuleGone(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        foreach (var (look, name) in new[] { (alternate, "夜影"), (scene, "default visor") })
        {
            var shown = look with { ShowEvents = false, ShowChat = true, ChatPlaced = true, ShowNotice = false };
            var hidden = shown with { ShowChat = false, ChatPlaced = false };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.Draw(renderer, shown, 1);
            surface.Draw(renderer, shown, 5);
            surface.Draw(empty, hidden, 1);
            surface.Draw(empty, hidden, 5);
            var none = AppearanceFrame(surface, empty, hidden, 10.1);
            surface.Draw(renderer, hidden, 10);
            var going = AppearanceFrame(surface, renderer, hidden, 10.1);
            if (name == "夜影")
                RequireAppearance(renderer.Animating(10.1) && !going.AsSpan().SequenceEqual(none), "夜影: a module that goes folds away");
            else
                RequireAppearance(!renderer.Animating(10.1) && going.AsSpan().SequenceEqual(none), "default visor: a module that goes is gone at once");
            var gone = AppearanceFrame(surface, renderer, hidden, 10.4);
            RequireAppearance(!renderer.Animating(10.4) && gone.AsSpan().SequenceEqual(AppearanceFrame(surface, empty, hidden, 10.4)),
                $"{name}: nothing of a module that went is left");
        }
    }

    /// <summary>
    /// The band and the module transitions as frame sequences at 60 fps (1440p): appear (top and bottom), update, a minute going by
    /// (and one in the last five), the last-minute blink, disappear, its own window closing, the overlay's opening and closing with the
    /// band, the members' scene change and a module that goes.
    /// </summary>
    static partial void SaveAlternateBandFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop)
    {
        var alternate = AlternateAppearance(scene);
        if (OverlayVisorDraw.DescribeModule(alternate, "team", AppearanceTime) is null) return;
        var report = new List<string>();
        void Clip(string name, OverlayVisorScene start, Func<double, OverlayVisorScene> at, double seconds, AppearanceClock? clock = null, int fps = 60)
        {
            clock ??= new AppearanceClock();
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock };
            surface.Draw(renderer, start, 5);
            surface.Draw(renderer, start, 9.5);
            var redraws = renderer.Redraws;
            var times = new List<double>();
            var watch = new System.Diagnostics.Stopwatch();
            var count = (int)Math.Round(seconds * fps);
            var busy = 0;
            OverlayVisorScene last = start;
            for (var n = 0; n < count; n++)
            {
                var t = n / (double)fps;
                if (n > 0) clock.Now += TimeSpan.FromSeconds(1.0 / fps);
                last = at(t);
                watch.Restart();
                surface.Draw(renderer, last, 10 + t);
                times.Add(watch.Elapsed.TotalMilliseconds);
                if (renderer.Animating(10 + t)) busy++;
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"{name}-{n:000}.png"));
            }
            var during = renderer.Redraws - redraws;
            surface.Draw(renderer, last, 10 + seconds + 2);
            times.Sort();
            report.Add(FormattableString.Invariant(
                $"{name}: frames {times.Count}, busy {busy}, median {times[times.Count / 2]:F2} ms, p90 {times[(int)(times.Count * 0.9)]:F2} ms, redraws during {during}, animating after {renderer.Animating(10 + seconds + 2)}"));
        }
        var band = AppearanceBandScene(alternate);
        var off = band with { ShowNotice = false };
        Clip("band-appear", off, _ => band, 1.3);
        Clip("band-appear-bottom", off with { RallyBottom = true }, _ => band with { RallyBottom = true }, 1.3);
        Clip("band-update", band, t => t < 0.1 ? band : band with { NoticeBody = "八点半，新巴贝奇" }, 0.9);
        var tickClock = new AppearanceClock();
        var minutes = band with { NoticeTimer = "剩余 28 分钟", NoticeExpiresAt = tickClock.Now + TimeSpan.FromMinutes(27.9) };
        Clip("band-tick", minutes, t => t < 0.1 ? minutes : minutes with { NoticeTimer = "剩余 27 分钟" }, 0.7, tickClock);
        var lateClock = new AppearanceClock();
        var late = band with { NoticeTimer = "剩余 5 分钟", NoticeExpiresAt = lateClock.Now + TimeSpan.FromMinutes(4.9) };
        Clip("band-tick-last5", late, t => t < 0.1 ? late : late with { NoticeTimer = "剩余 4 分钟" }, 0.7, lateClock);
        var blinkClock = new AppearanceClock();
        var blink = band with { NoticeTimer = "剩余 1 分钟", NoticeExpiresAt = blinkClock.Now + TimeSpan.FromSeconds(59.9) };
        Clip("band-last-minute", blink, _ => blink, 4.2, blinkClock, 30);
        Clip("band-disappear", band, t => t < 0.05 ? band : off, 0.5);
        Clip("band-window-close", band, t => t < 0.05 ? band : off with { CloseAt = 10.05 }, 0.5);
        var full = alternate with { ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..2], ShowChat = true, ChatPlaced = true, ShowNotice = true };
        Clip("open-with-band", full, _ => full with { OpenAt = 10 }, 1.2);
        Clip("close-with-band", full, _ => full with { CloseAt = 10 }, 0.45);
        var squad = alternate with { ShowEvents = false, ShowChat = false, ShowNotice = false, TeamTitle = "小队" };
        Clip("scene-change", squad, t => t < 0.05 ? squad : squad with { TeamTitle = "指挥" }, 1.0);
        var chat = alternate with { ShowEvents = false, ShowChat = true, ChatPlaced = true, ShowNotice = false };
        Clip("module-gone", chat, t => t < 0.05 ? chat : chat with { ShowChat = false, ChatPlaced = false }, 0.45);
        File.WriteAllLines(Path.Combine(output, "report.txt"), report);
    }

    /// <summary>The real rally hint ("Ctrl+Alt+Y 马上到 · Ctrl+Alt+N 来不了") and a queue count become keycap groups and plain text.</summary>
    private static void CheckAppearanceBandHint()
    {
        var parts = typeof(OverlayVisorDraw).GetMethod("NightBandHintParts", All)!;
        (string Keys, string Label)[] Parse(string hint) => ((string Keys, string Label)[])parts.Invoke(null, [hint])!;
        RequireAppearance(Parse("Ctrl+Alt+Y 马上到 · Ctrl+Alt+N 来不了").SequenceEqual([("Ctrl+Alt+Y", "马上到"), ("Ctrl+Alt+N", "来不了")]),
            "夜影 band: the rally hint's two key groups");
        RequireAppearance(Parse("Ctrl+Alt+Y on my way · Ctrl+Alt+N can't make it").SequenceEqual([("Ctrl+Alt+Y", "on my way"), ("Ctrl+Alt+N", "can't make it")]),
            "夜影 band: labels with spaces stay whole");
        RequireAppearance(Parse("+2 · Ctrl+Alt+Y 马上到").SequenceEqual([("", "+2"), ("Ctrl+Alt+Y", "马上到")]), "夜影 band: a queue count is plain text, not a keycap");
        RequireAppearance(Parse("Ctrl+Alt+Y 马上到　Ctrl+Alt+N 来不了").Length == 2, "夜影 band: the full-width space still splits");
    }

    /// <summary>The band's blink wakes the visor without reading the time zone; a clock refresh reads it.</summary>
    private static void CheckAppearanceBlinkWakeZone()
    {
        var window = Window(1, 480, 320);
        try
        {
            var reads = 0;
            window.VisorZoneKey = () => { reads++; return "zone"; };
            var refresh = window.GetType().GetMethod("RefreshVisorClock", All)!;
            refresh.Invoke(window, [false]);
            var afterBlink = reads;
            var staleAfterBlink = (bool)Get(window, "_visorZoneStale")!;
            window.GetType().GetField("_visorZoneStale", All)!.SetValue(window, false);
            refresh.Invoke(window, [false]);
            RequireAppearance(afterBlink == 0 && reads == 0 && (bool)Get(window, "_visorZoneStale")! == false,
                "a blink wake reads no time zone and leaves the zone as read");
            // a clock notice already queued (its coalescing timer running) survives a blink wake, and goes with a clock refresh
            var notice = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(30) };
            notice.Start();
            window.GetType().GetField("_visorClockTimer", All)!.SetValue(window, notice);
            refresh.Invoke(window, [false]);
            RequireAppearance(notice.IsEnabled, "a blink wake leaves a queued clock notice to refresh");
            refresh.Invoke(window, [true]);
            RequireAppearance(reads == 1 && (bool)Get(window, "_visorZoneStale")! && staleAfterBlink && !notice.IsEnabled,
                "a clock refresh reads the zone and marks it to read again");
        }
        finally { window.Dispose(); }
    }

    /// <summary>
    /// A 夜影 band window in its rally's last minute, its renderer's clock held at a blink: shown, a frame keeps the blink going (capped);
    /// hidden, a frame drawn for a state update starts no blink and asks for no frames.
    /// </summary>
    private static void CheckAppearanceBandWindowHidden()
    {
        var due = DateTimeOffset.UtcNow.AddSeconds(50);
        var slot = new OverlayRallySlot(Guid.NewGuid(), "舰队召集", "「今晚八点奥里森集合」", "Ctrl+Alt+Y 马上到 · Ctrl+Alt+N 来不了", "召集中",
            due, Chinese: true, Traditional: false);
        var window = Window(1, 960, 540, tweak: s => s with
        {
            ShowNotice = false, ShowSquads = false, ShowMission = false, ShowMembers = false, ShowChat = false,
            ShowEventNotifications = false, ShowCrosshair = false, EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
        });
        try
        {
            window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate;
            window.Show();
            RequireAppearance(window.ShowRally(slot), "夜影 band window: the render dispatcher accepts the rally before hiding");
            var rallyFrame = window.LastPublishedFrameDrawn;
            RequireAppearance(rallyFrame.Wait(TimeSpan.FromSeconds(5)) && rallyFrame.Result,
                "夜影 band window: the rally frame is drawn before hiding");
            var wait = System.Diagnostics.Stopwatch.StartNew();
            while (Get(window, "_visorRenderer") is null && wait.ElapsedMilliseconds < 5000) Thread.Sleep(20);
            var renderer = (OverlayVisorRenderer)Get(window, "_visorRenderer")!;
            // 10 s into the last minute: a blink starts there and the held clock keeps it lit
            typeof(OverlayVisorRenderer).GetProperty("Clock", All)!.SetValue(renderer, new AppearanceClock { Now = due - TimeSpan.FromSeconds(50) });
            var dispatcher = (System.Windows.Threading.Dispatcher)Get(window, "_renderDispatcher")!;
            var draw = window.GetType().GetMethod("DrawFrame", All)!;
            double Now() => (double)window.GetType().GetProperty("VisorNow", All)!.GetValue(null)!;
            Thread.Sleep(1100); // past the band's own appear
            dispatcher.Invoke(() => draw.Invoke(window, null));
            RequireAppearance(renderer.Animating(Now()) && renderer.MotionFrameCap == 30, "夜影 band window: shown, the blink runs at its cap");
            window.SetVisible(false);
            dispatcher.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.Background);
            SpinWait.SpinUntil(() => !window.NativeWindowIsVisible, 1000);
            dispatcher.Invoke(() => draw.Invoke(window, null));
            RequireAppearance(!renderer.Animating(Now()) && renderer.MotionFrameCap == 0, "夜影 band window: hidden, a frame for a state update starts no blink");
        }
        finally
        {
            if (!(bool)Get(window, "_disposed")!) window.Dispose();
        }
    }

    /// <summary>
    /// The standalone band window plays the appearance's rally exit before disposal. Other closes go at once.
    /// </summary>
    private static void CheckAppearanceBandWindowClose()
    {
        var slot = new OverlayRallySlot(Guid.NewGuid(), "舰队召集", "「今晚八点奥里森集合」", "Ctrl+Alt+Y 马上到 · Ctrl+Alt+N 来不了", "召集中",
            DateTimeOffset.UtcNow.AddMinutes(20), Chinese: true, Traditional: false);
        var nightBand = OverlayVisorRenderer.HasOwnBandDisappear(OverlayVisorAppearance.Alternate);
        var verdictBand = OverlayVisorRenderer.HasOwnBandDisappear(OverlayVisorAppearance.Alternate2);
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        RequireAppearance(nightBand && verdictBand && !OverlayVisorRenderer.HasOwnBandDisappear(OverlayVisorAppearance.Default),
            "band disappear: 夜影 and 裁决 have their own exit motion");
        RequireAppearance(Math.Abs(OverlayVisorRenderer.BandDisappearSeconds(OverlayVisorAppearance.Alternate2) - 0.35) < 1e-9,
            "裁决 band window: the close delay includes the 50 ms buffer after its 300 ms motion");
#endif
        var cases = new (OverlayVisorAppearance? Look, bool RallyEnded, bool Plays, bool TakenAway, string Name)[]
        {
            (OverlayVisorAppearance.Alternate, true, nightBand, false, "夜影 band window: the rally ending plays the band's disappear before the window goes"),
            (OverlayVisorAppearance.Alternate, true, nightBand, true, "夜影 band window: the rally ending plays the band's disappear"),
            (OverlayVisorAppearance.Alternate, false, false, false, "夜影 band window: closing for any other reason goes at once"),
            (null, true, false, false, "default visor band window: the rally ending closes at once as before"),
            (OverlayVisorAppearance.Alternate2, true, verdictBand, false, "裁决 band window: the rally ending waits for the band's disappear"),
        };
        foreach (var (look, ended, plays, takenAway, name) in cases)
        {
            // as NativeInformationOverlayRuntime.OpenRallyBanner opens it: only the notice slot, no startup transition
            var window = Window(1, 960, 540, tweak: s => s with
            {
                ShowNotice = false, ShowSquads = false, ShowMission = false, ShowMembers = false, ShowChat = false,
                ShowEventNotifications = false, ShowCrosshair = false, EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            });
            try
            {
                window.VisorAppearanceOverride = look;
                window.Show();
                RequireAppearance(window.ShowRally(slot), $"{name}: the render dispatcher accepts the rally");
                var rallyFrame = window.LastPublishedFrameDrawn;
                RequireAppearance(rallyFrame.Wait(TimeSpan.FromSeconds(5)) && rallyFrame.Result,
                    $"{name}: the rally frame is drawn before clearing the slot");
                var wait = System.Diagnostics.Stopwatch.StartNew();
                var expected = look ?? OverlayVisorAppearance.Default;
                while ((!window.FirstFrameCommitted || (OverlayVisorAppearance)Get(window, "_visorAppearance")! != expected) && wait.ElapsedMilliseconds < 5000)
                    Thread.Sleep(20);
                RequireAppearance(window.FirstFrameCommitted && (OverlayVisorAppearance)Get(window, "_visorAppearance")! == expected,
                    $"band window drawn ({expected})");
#if STARBRIDGE_COMMERCIAL_APPEARANCES
                if (expected == OverlayVisorAppearance.Alternate2)
                {
                    var renderer = (OverlayVisorRenderer)Get(window, "_visorRenderer")!;
                    var dispatcher = (System.Windows.Threading.Dispatcher)Get(window, "_renderDispatcher")!;
                    var bandShown = dispatcher.Invoke(() =>
                        Get(renderer, "_groupTimes") is Dictionary<string, OverlayVisorRenderer.GroupTimes> groups
                        && groups.TryGetValue("top", out var top) && double.IsFinite(top.ShownAt));
                    RequireAppearance(bandShown && !double.IsFinite((double)Get(window, "_visorOpenAt")!),
                        "裁决 band window: the first rally starts its own appearance with visor startup disabled");
                }
#endif
                window.ClearRally(slot.Id);
                var sinceClose = System.Diagnostics.Stopwatch.StartNew();
                if (ended) window.CloseAfterBand(motionEnabled: true);
                else window.Close();
                var fading = (bool)Get(window, "_bandFading")!;
                var disposed = (bool)Get(window, "_disposed")!;
                // 11-29 (user: "夜影也有那个召集带出转场的问题"): the visor's closing never starts in the band window, for any look
                RequireAppearance(!(bool)Get(window, "_visorClosing")! && !double.IsFinite((double)Get(window, "_visorCloseAt")!),
                    $"{name} (the visor's closing never starts)");
                RequireAppearance(plays ? fading && !disposed : disposed, name);
                if (!plays) continue;
                if (takenAway)
                {
                    // the menu opens (or the game goes to the background) while it plays: the runtime disposes it at once
                    window.Dispose();
                    RequireAppearance((bool)Get(window, "_disposed")!, "夜影 band window: taken away while it plays, it goes at once");
                    continue;
                }
                var frame = new System.Windows.Threading.DispatcherFrame();
                var disposedMs = -1L;
                System.Windows.Threading.Dispatcher.CurrentDispatcher.BeginInvoke(new Action(async () =>
                {
                    while (!(bool)Get(window, "_disposed")! && sinceClose.ElapsedMilliseconds < 4000) await Task.Delay(5);
                    if ((bool)Get(window, "_disposed")!) disposedMs = sinceClose.ElapsedMilliseconds;
                    frame.Continue = false;
                }));
                System.Windows.Threading.Dispatcher.PushFrame(frame);
                // The dispatcher timer can wake slightly early (345 ms seen against 350 under load). The configured buffer is
                // checked separately above; 夜影 allows 20 ms of timer slack.
                var minimumMs = look == OverlayVisorAppearance.Alternate2 ? 300 : OverlayVisorRenderer.BandDisappearSeconds(look!.Value) * 1000 - 20;
                RequireAppearance(!(bool)Get(window, "_visorClosing")! && disposedMs >= minimumMs && disposedMs < 1500,
                    FormattableString.Invariant($"{name} (disposed after {disposedMs} ms, without the visor close)"));
            }
            finally
            {
                if (!(bool)Get(window, "_disposed")!) window.Dispose();
            }
        }
    }
}
