using StarBridge.Core.Overlay;

namespace StarBridge.Desktop;

/// <summary>
/// Mirrors the WPF MainWindow overlay focus handoff, not the animation duration.
/// No timers, activation calls, content refreshes or entitlement decisions here.
/// </summary>
internal static class OverlayStartupFocusPolicy
{
    internal const double WithoutTransitionDelayMs = 120;

    /// <summary>
    /// The game-focus handoff while the startup motion plays. It was taken from the old startup reveal's timing
    /// (2150 ms x (0.549 - 0.055), rounded up); that reveal no longer plays (D101), but the visor keeps exactly this
    /// handoff, neither earlier nor later.
    /// </summary>
    internal const double WithOpeningDelayMs = 1063;

    internal static double DelayMs(OverlayDisplaySettings settings, bool motionEnabled)
    {
        if (!motionEnabled || !settings.EnableStartupTransition) return WithoutTransitionDelayMs;
        if (settings.StartupTransitionStyle == OverlayStartupTransitionStyle.BridgeTerminal)
            return WithOpeningDelayMs;
        return WithoutTransitionDelayMs;
    }

}
