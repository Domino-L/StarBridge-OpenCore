using System.Reflection;
using System.Windows.Threading;

namespace StarBridge.Desktop.Tests;

/// User report 11-28: with 裁决 selected, turning the overlay on first played the default appearance's close, then
/// 裁决's opening. The renderer's "last drawn appearance" starts as Default, and the first visor frame of a fresh Show
/// was taken for an appearance change. Every appearance must open as itself; changing a shown look replaces it directly.
internal static partial class OverlayVisorTests
{
    internal static void RunOpenAppearance()
    {
        foreach (var (look, name) in new[]
        {
            (OverlayVisorAppearance.Default, "default"),
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            (OverlayVisorAppearance.Alternate, "nightshade (夜影)"),
            (OverlayVisorAppearance.Alternate2, "verdict (裁决)"),
            (OverlayVisorAppearance.Alternate3, "nightfall (夜幕之声)"),
#endif
        })
            RunVisorCheck($"open as {name}", () => CheckOpensAsSelected(look, name));
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        RunVisorCheck("change while shown replaces directly", CheckChangeWhileShown);
#endif
    }

    private static void CheckOpensAsSelected(OverlayVisorAppearance look, string name)
    {
        // no health reading before Show: the first frame has no state, as on a cold start
        using var window = Window(3, 960, 540, tweak: settings => settings with { EnableStartupTransition = true });
        window.VisorAppearanceOverride = look;
        window.VisorModuleMotionOverride = true;
        window.VisorFoldBeforeHideOverride = false;
        window.Show();
        var dispatcher = (Dispatcher)Get(window, "_renderDispatcher")!;
        // the first visor frame consumes the pending opening
        var drawn = SpinWait.SpinUntil(() => dispatcher.Invoke(() =>
            window.FirstFrameCommitted && !(bool)Get(window, "_visorOpenPending")!, DispatcherPriority.Background), 3000);
        RequireAppearance(drawn, $"{name}: the first visor frame was drawn");
        dispatcher.Invoke(() =>
        {
            var drawnLook = (OverlayVisorAppearance)Get(window, "_visorAppearance")!;
            var closeAt = (double)Get(window, "_visorCloseAt")!;
            // the opening really played: with system motion off nothing would switch and the check would pass vacuously
            RequireAppearance(double.IsFinite((double)Get(window, "_visorOpenAt")!),
                $"{name}: the opening played (system animations must be on for this check)");
            RequireAppearance(drawnLook == look && double.IsPositiveInfinity(closeAt),
                $"{name}: the first visor frame is drawn as the selected look with no close " +
                $"(drawn {drawnLook}, close at {closeAt})");
        }, DispatcherPriority.Background);
    }

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static void CheckChangeWhileShown()
    {
        using var window = Window(3, 960, 540, tweak: settings => settings with { EnableStartupTransition = true });
        window.VisorFoldBeforeHideOverride = false;
        var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Default);
        window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate2;
        typeof(OverlayCompositionHudWindow)
            .GetMethod("PublishStateToRenderer", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(window, [false]);
        var opened = SpinWait.SpinUntil(() => dispatcher.Invoke(() =>
            (OverlayVisorAppearance)Get(window, "_visorAppearance")! == OverlayVisorAppearance.Alternate2 &&
            double.IsPositiveInfinity((double)Get(window, "_visorCloseAt")!), DispatcherPriority.Background), 3000);
        RequireAppearance(opened && window.NativeWindowIsVisible, "the new look opens directly in the visible window");
    }
#endif
}
