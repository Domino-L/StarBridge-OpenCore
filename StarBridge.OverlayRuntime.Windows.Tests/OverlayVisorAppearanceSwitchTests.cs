using System.Windows.Threading;
using StarBridge.Core.Presence;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunAppearanceSwitch()
    {
        var looks = new List<(OverlaySkin Skin, OverlayVisorAppearance Look)>
        {
            (OverlaySkin.Visor, OverlayVisorAppearance.Default),
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            (OverlaySkin.NightShadow, OverlayVisorAppearance.Alternate),
            (OverlaySkin.Verdict, OverlayVisorAppearance.Alternate2),
            (OverlaySkin.NightfallSignal, OverlayVisorAppearance.Alternate3),
#endif
        };
        foreach (var from in looks)
        foreach (var to in looks)
        foreach (var hidden in new[] { false, true })
        foreach (var motion in new[] { false, true })
            RunVisorCheck($"switch {from.Look} to {to.Look}, hidden={hidden}, motion={motion}",
                () => CheckAppearanceSwitch(from, to, hidden, motion));
        RunVisorCheck("reduced motion cancels an in-flight opening", CheckSwitchReducedMotion);
    }

    // Refresh is the same window entry used by NativeInformationOverlayRuntime.
    // No override of the requested appearance: the actual settings build the scene.
    private static void RefreshSwitchLook(OverlayCompositionHudWindow window, OverlaySkin skin, bool motion)
    {
        var settings = ((OverlayDisplaySettings)Get(window, "_settings")!) with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = skin, EnableStartupTransition = motion,
        };
        window.Refresh(new(Enumerable.Range(0, 3).Select(Player).ToArray()), [],
            OverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload), settings,
            new OverlayRosterSelectionSettings(), "zh", true,
            new OverlayCommandState(null, null, null, null, null, null), PlayerPresenceKind.InGame, Shard,
            new System.Windows.Rect(0, 0, 960, 540), OverlayStartupTransitionContext.ForLanguage("zh"),
            OverlaySceneContext.Local(OverlayScenePreference.Auto));
    }

    private static void CheckAppearanceSwitch((OverlaySkin Skin, OverlayVisorAppearance Look) from,
        (OverlaySkin Skin, OverlayVisorAppearance Look) to, bool hidden, bool motion)
    {
        using var window = Window(3, 960, 540, tweak: s => s with
        {
            RequestedSkin = from.Skin, EnableStartupTransition = false,
        });
        window.VisorModuleMotionOverride = motion;
        window.VisorFoldBeforeHideOverride = false;
        var dispatcher = ShowVisibilityFixture(window, look: null, motion: motion);
        bool OnRender(Func<bool> check) => dispatcher.Invoke(check, DispatcherPriority.Background);
        RequireAppearance(SpinWait.SpinUntil(() => OnRender(() => window.FirstFrameCommitted &&
            (OverlayVisorAppearance)Get(window, "_visorAppearance")! == from.Look), 3000), "source look committed");
        var handle = window.NativeHandle;
        if (hidden)
        {
            window.SetVisible(false);
            RequireAppearance(SpinWait.SpinUntil(() => !window.NativeWindowIsVisible, 1000), "source window hidden");
            dispatcher.Invoke(() => { }, DispatcherPriority.Background);
        }

        RefreshSwitchLook(window, to.Skin, motion);
        RequireAppearance(window.LastPublishedFrameDrawn.Wait(TimeSpan.FromSeconds(3)), "refresh reached renderer");
        if (!hidden)
            RequireAppearance(OnRender(() => (OverlayVisorAppearance)Get(window, "_visorAppearance")! == to.Look &&
                double.IsPositiveInfinity((double)Get(window, "_visorCloseAt")!) &&
                (from.Look != to.Look || double.IsNegativeInfinity((double)Get(window, "_visorOpenAt")!))),
                "selection immediately replaces the look; repeating it does not restart or close it");
        if (hidden)
        {
            RequireAppearance(!window.IsVisible && !window.NativeWindowIsVisible, "refresh preserves collapsed state");
            // The hide transition may still be drawing its last frames; it must
            // then stop on its own (hidden ≈ no CPU), without a later show.
            RequireAppearance(SpinWait.SpinUntil(() => OnRender(() => Get(Get(window, "_frameScheduler")!, "_active") is 0), 3000),
                "collapsed refresh leaves continuous frame scheduling stopped");
            window.SetVisible(true);
        }

        RequireAppearance(SpinWait.SpinUntil(() => OnRender(() =>
            (OverlayVisorAppearance)Get(window, "_visorAppearance")! == to.Look &&
            double.IsPositiveInfinity((double)Get(window, "_visorCloseAt")!) &&
            // Check the last DRAWN time, not wall time: a frozen empty opening
            // must not pass just because its nominal duration has elapsed.
            !OverlayVisorRenderer.IntroBusy(to.Look, (double)Get(window, "_visorOpenAt")!,
                (double)Get(window, "_visorCloseAt")!, (double)Get(window, "_visorRenderedAt")!)), 5000),
            "target look renders through its opening without closing");
        RequireAppearance(window.IsVisible && window.NativeWindowIsVisible && window.NativeHandle == handle,
            "same HWND remains visible with the requested appearance");
        var scene = OnRenderScene(window, dispatcher);
        RequireAppearance(scene.Style.Appearance == to.Look && scene.Members.Count > 0, "current content is the target look");
        if (!motion)
            RequireAppearance(OnRender(() => double.IsNegativeInfinity((double)Get(window, "_visorOpenAt")!)),
                "disabled motion switches directly with no opening left pending");
        CheckSwitchPixels(from.Look, scene);
    }

    private static OverlayVisorScene OnRenderScene(OverlayCompositionHudWindow window, Dispatcher dispatcher) =>
        dispatcher.Invoke(() => (OverlayVisorScene)Call(window, "BuildVisorScene", Get(window, "_state")!)!,
            DispatcherPriority.Background);

    private static void CheckSwitchPixels(OverlayVisorAppearance from, OverlayVisorScene target)
    {
        using var surface = new AppearanceSurface();
        using var reused = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        using var fresh = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        // Settle both to the same reduced-motion pose so comparison is independent
        // of per-module arrival clocks. A reused renderer must contain no old look.
        var settled = target with { ModuleMotion = false, OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity };
        surface.Draw(reused, settled with { Style = settled.Style.ForAppearance(from, NightfallVisorOptions.Default) }, 1);
        surface.Draw(reused, settled, 10);
        var actual = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        surface.Draw(fresh, settled, 10);
        var expected = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        RequireAppearance(actual.Where((_, i) => i % 4 == 3).Any(a => a > 0), "target frame contains visible pixels");
        RequireAppearance(actual.AsSpan().SequenceEqual(expected), "reused renderer matches a fresh target without residual pixels");
    }

    private static void CheckSwitchReducedMotion()
    {
        using var window = Window(3, 960, 540);
        window.VisorModuleMotionOverride = false;
        typeof(OverlayCompositionHudWindow).GetField("_isVisible", All)!.SetValue(window, true);
        typeof(OverlayCompositionHudWindow).GetField("_firstFrameCommitted", All)!.SetValue(window, 1);
        typeof(OverlayCompositionHudWindow).GetField("_visorOpenAt", All)!.SetValue(window, 10d);
        var scene = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
        window.VisorModuleMotionOverride = true;
        var preview = (OverlayVisorScene)Call(window, "AnimateVisorAppearanceChange", scene with { OpenAt = 10 }, 10.1)!;
        RequireAppearance(preview.OpenAt == 10,
            "an explicit preview opening survives the persisted startup switch being off");
        window.VisorModuleMotionOverride = false;
        var result = (OverlayVisorScene)Call(window, "AnimateVisorAppearanceChange", scene with { OpenAt = 10 }, 10.1)!;
        RequireAppearance(double.IsNegativeInfinity(result.OpenAt) && double.IsPositiveInfinity(result.CloseAt),
            "motion disabled settles even a repeated selection during its opening");
        window.SetVisible(false);
    }
}
