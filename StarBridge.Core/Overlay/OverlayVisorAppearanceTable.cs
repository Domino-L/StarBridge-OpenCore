namespace StarBridge.Core.Overlay;

public sealed record OverlayVisorAppearanceEntry(
    string Id,
    string ItemId,
    string? Entitlement,
    OverlaySkin SavedSkin,
    string RenderKind,
    string? CardImage,
    string? HoverAnimation,
    string? NoticeKey,
    bool HasAppearanceSettings,
    bool LocksTheme,
    bool MediaOptional = false);

public static class OverlayVisorAppearanceTable
{
    public const string NightShadowEntitlement = "overlay.skin.night-shadow";
    public const string VerdictEntitlement = "overlay.skin.verdict";
    public const string NightfallSignalEntitlement = "overlay.skin.nightfall-signal";

    public static IReadOnlyList<OverlayVisorAppearanceEntry> Entries { get; } = Array.AsReadOnly<OverlayVisorAppearanceEntry>(
    [
        new("Visor", "visor.default", null, OverlaySkin.Visor, "Default",
            "Visor.png", null, null, false, false),
        new("NightShadow", "visor.nightshade-v2", NightShadowEntitlement, OverlaySkin.NightShadow, "Alternate",
            null, null, "overlay.workspace.nightShadowNotice", true, true),
        new("Verdict", "visor.verdict-v2", VerdictEntitlement, OverlaySkin.Verdict, "Alternate2",
            "Verdict.png", "Verdict-transition.gif", "overlay.workspace.verdictNotice.body", false, true, MediaOptional: true),
        new("NightfallSignal", "visor.nightfall-signal", NightfallSignalEntitlement, OverlaySkin.NightfallSignal, "Alternate3",
            "NightfallSignal.png", null, null, false, true, MediaOptional: true),
    ]);

    public static bool HasLegacyEntitlement(OverlaySkin skin, IEnumerable<string> entitlements) =>
        Entries.Any(entry => entry.SavedSkin == skin && entry.Entitlement is { } entitlement &&
            entitlements.Contains(entitlement, StringComparer.OrdinalIgnoreCase));
}
