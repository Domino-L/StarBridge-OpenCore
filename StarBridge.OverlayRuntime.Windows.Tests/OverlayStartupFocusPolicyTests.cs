// Same regression runs against both the internal client and the independent renderer.
using StarBridge.Core.Overlay;

namespace StarBridge.Desktop.Tests;

internal static class OverlayStartupFocusPolicyTests
{
    internal static void RunAll()
    {
        var settings = OverlayDisplaySettings.Default with
        { EnableStartupTransition = true, StartupTransitionStyle = OverlayStartupTransitionStyle.BridgeTerminal };
        // D101: the old startup reveal is gone, but the handoff keeps the value it always had (2150 x 0.494, rounded up)
        Check(OverlayStartupFocusPolicy.DelayMs(settings, true) == OverlayStartupFocusPolicy.WithOpeningDelayMs &&
            OverlayStartupFocusPolicy.WithOpeningDelayMs == 1063,
            "Default overlay keeps its 1063 ms game-focus handoff instead of focusing immediately.");
        var visor = settings with { Skin = OverlaySkin.Visor };
        Check(OverlayStartupFocusPolicy.DelayMs(visor, true) == 1063 && OverlayStartupFocusPolicy.DelayMs(visor, false) == 120,
            "A selected visor hands the game focus back exactly as before: 1063 ms with startup motion, 120 ms with motion off (never earlier, never later).");
        Check(OverlayStartupFocusPolicy.DelayMs(settings, true) > 120,
            "Default animated startup must not use the no-transition delay.");
        Check(OverlayStartupFocusPolicy.DelayMs(settings with { EnableStartupTransition = false }, true) == 120 &&
            OverlayStartupFocusPolicy.DelayMs(settings, false) == 120,
            "Disabled/reduced motion retains WPF's short non-animation handoff.");
        var skipped = OverlayStartupTransitionPolicy.ResolveForOpen(settings with
        { SkipStartupTransitionWhenGameForeground = true }, true);
        Check(!skipped.EnableStartupTransition && OverlayStartupFocusPolicy.DelayMs(skipped, true) == 120,
            "Foreground skip is applied before choosing focus timing.");
        foreach (var style in new[] { OverlayStartupTransitionStyle.NightShadowFlowField,
                     OverlayStartupTransitionStyle.NightShadowCrimsonFold, OverlayStartupTransitionStyle.VerdictProtocol })
        {
            var legacy = settings with { StartupTransitionStyle = style };
            Check(OverlayStartupFocusPolicy.DelayMs(legacy, true) == 120,
                $"Archived startup {style} no longer controls focus timing.");
        }
    }
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
}
