using System.IO;
using StarBridge.Core.Overlay;
using StarBridge.Desktop;
using StarBridge.Desktop.Tests;
using StarBridge.OverlayRuntime.Windows;

// 0.7.3 overlay v2 (user, 11-07: "之前的外观都暂时隐藏 只留面罩这一个"; "藏，等之后做v2"): every other
// appearance stays listed, qualified and saved, but the overlay draws the visor. Off screen, no window.
internal static class OverlayV2HiddenAppearanceTests
{
    private static void Check(bool value, string name)
    {
        if (!value) throw new InvalidOperationException("FAIL " + name);
    }

    internal static void Run()
    {
        // Listing and qualification are unchanged (the private catalog gate reads them).
        var listed = OverlaySkinCatalog.Listed.Select(profile => profile.Id).ToArray();
        // Night Shadow is registered only in builds with the optional appearances; when it is, it stays listed.
        var nightShadowBuilt = OverlaySkinCatalog.All.Any(profile => profile.Id == OverlaySkin.NightShadow);
        Check(listed.Contains(OverlaySkin.Visor) && listed.Contains(OverlaySkin.Default) && (!nightShadowBuilt || listed.Contains(OverlaySkin.NightShadow)),
            "hidden appearances stay listed");
        Check(!OverlaySkinCatalog.IsHiddenUntilV2(OverlaySkin.Visor), "the visor is not hidden");
        var grantsAll = new[] { OverlaySkinCatalog.NightShadowEntitlement, OverlaySkinCatalog.VerdictEntitlement };
        // 0.7.4 W5: 夜影 is no longer put away; it is a visor appearance (checked below and in OverlayVisorAppearanceEntryTests).
        // Why the earlier assertion no longer holds: the user asked for 夜影 v2 in the appearance center (11-22 "1可以 2夜影 3要").
        Check(!OverlaySkinCatalog.IsHiddenUntilV2(OverlaySkin.NightShadow), "夜影 is not put away any more");
        foreach (var skin in new[] { OverlaySkin.Default, OverlaySkin.HajiCitizen })
        {
            Check(OverlaySkinCatalog.IsHiddenUntilV2(skin), skin + " is put away until v2");
            var saved = OverlayDisplaySettings.Default with { Skin = skin, RequestedSkin = skin };
            var skinOnly = OverlayDisplaySettings.Default with { Skin = skin };
            var legacyPayload = string.Join(',', skinOnly.Serialize().Split(',').Take(72));
            var fromDisk = OverlayDisplaySettings.Parse(legacyPayload);
            var resolvedFromDisk = OverlaySkinCatalog.ResolveForDrawing(fromDisk, grantsAll);
            Check(fromDisk.Skin == skin && resolvedFromDisk.RequestedSkin == skin &&
                resolvedFromDisk.Settings.RequestedSkin == skin && resolvedFromDisk.EffectiveSkin == OverlaySkin.Visor,
                $"{skin}: the old saved Skin survives parsing and resolves to the visor");
            Check(OverlayDisplaySettings.Parse(legacyPayload).Skin == skin, $"{skin}: resolving a frame preserves the saved payload");
            foreach (var grants in new[] { Array.Empty<string>(), grantsAll })
            {
                var tag = $"{skin} ({(grants.Length == 0 ? "no" : "with")} qualification)";
                // Drawing: the visor, its own drawing path and startup.
                var drawn = OverlaySkinCatalog.ResolveForDrawing(saved, grants);
                Check(drawn.EffectiveSkin == OverlaySkin.Visor, tag + ": drawn as the visor");
                Check(drawn.Profile.RenderKind == OverlaySkinRenderKind.Visor, tag + ": the visor drawing path");
                Check(drawn.Settings.Skin == OverlaySkin.Visor, tag + ": the window gets the visor");
                Check(drawn.Settings.StartupTransitionStyle == OverlayStartupTransitionStyle.BridgeTerminal, tag + ": the visor's startup");
                // Saving: Resolve is what it was before 0.7.3, so a saved or imported preset never becomes the visor.
                var kept = OverlaySkinCatalog.Resolve(saved, grants);
                Check(kept.EffectiveSkin != OverlaySkin.Visor && kept.Settings.Skin != OverlaySkin.Visor, tag + ": what can be saved is not the visor");
                Check(drawn.IsAvailable == kept.IsAvailable && drawn.RequestedSkin == kept.RequestedSkin, tag + ": qualification and request reported as before");
                // Resolving what would be saved again still finds the same request.
                var again = OverlaySkinCatalog.Resolve(OverlayDisplaySettings.Parse(kept.Settings.Serialize()), grants);
                Check(again.RequestedSkin == kept.RequestedSkin, tag + ": a second resolve keeps the request");
                Check(saved.Skin == skin && saved.RequestedSkin == skin, tag + ": the saved settings are unchanged");
            }
        }

        var explicitRequest = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Verdict, RequestedSkin = OverlaySkin.NightShadow,
        };
        var explicitDrawing = OverlaySkinCatalog.ResolveForDrawing(explicitRequest, grantsAll);
        Check(explicitDrawing.RequestedSkin == OverlaySkin.NightShadow,
            "a legacy Verdict skin cannot replace an explicit saved Night Shadow request");
        Check(OverlaySkinCatalog.VisorAppearanceOf(explicitDrawing.Settings) ==
            (nightShadowBuilt ? OverlayVisorAppearance.Alternate : OverlayVisorAppearance.Default),
            "the explicit request draws Night Shadow when built and defaults otherwise");

        // A hidden appearance's locked palette would start that appearance's own startup and colours: the visor
        // draws with its own palette instead. An ordinary palette the user chose stays.
        var nightShadow = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.NightShadow, RequestedSkin = OverlaySkin.NightShadow, Theme = OverlayVisualTheme.NightShadow,
        };
        var palette = OverlaySkinCatalog.ResolveForDrawing(nightShadow, grantsAll).Settings;
        Check(palette.Theme != OverlayVisualTheme.NightShadow && palette.Skin == OverlaySkin.Visor, "a locked palette is not drawn on the visor");
        var drake = OverlaySkinCatalog.ResolveForDrawing(nightShadow with { Theme = OverlayVisualTheme.Drake }, grantsAll).Settings;
        Check(drake.Theme == OverlayVisualTheme.Drake, "a palette the user chose is drawn on the visor");
        // The hidden locked palettes are fixed, not read from the registered profiles: a build without the optional
        // appearances (where the saved request already fell back) still does not draw the old palette.
        Check(OverlaySkinCatalog.HiddenLockedThemes.SetEquals(new[] { OverlayVisualTheme.NightShadow, OverlayVisualTheme.Verdict }), "hidden locked palettes are fixed");
        Check(OverlaySkinCatalog.ResolveForDrawing(nightShadow, []).Settings.Theme != OverlayVisualTheme.NightShadow, "without the optional appearances the old palette is not drawn");
        Check(OverlaySkinCatalog.DrawnTheme(OverlayVisualTheme.NightShadow) != OverlayVisualTheme.NightShadow
            && OverlaySkinCatalog.DrawnTheme(OverlayVisualTheme.Verdict) != OverlayVisualTheme.Verdict
            && OverlaySkinCatalog.DrawnTheme(OverlayVisualTheme.Drake) == OverlayVisualTheme.Drake, "previews drop only the hidden locked palettes");
        // D231: the same ownership gate handles the earlier saved form on the WPF drawing path.
        var legacy = OverlaySkinCatalog.ApplyLocks(nightShadow, OverlaySkin.NightShadow);
        var legacyBefore = legacy;
        var unowned = OverlaySkinCatalog.ResolveForDrawing(legacy, []).Settings;
        var owned = OverlaySkinCatalog.ResolveForDrawing(legacy, grantsAll).Settings;
        Check(unowned.Skin == OverlaySkin.Visor && OverlaySkinCatalog.VisorAppearanceOf(unowned) == OverlayVisorAppearance.Default &&
            legacy == legacyBefore, "unowned legacy Night Shadow draws as the visor and keeps its settings");
        Check(!nightShadowBuilt || OverlaySkinCatalog.VisorAppearanceOf(owned) == OverlayVisorAppearance.Alternate,
            "owned legacy Night Shadow draws its alternate look");

        var visor = OverlaySkinCatalog.ResolveForDrawing(OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor }, []);
        Check(visor.EffectiveSkin == OverlaySkin.Visor && visor.IsAvailable, "the visor itself resolves to the visor");

        // No preview of a hidden appearance through the native preview entry points.
        using (var runtime = WindowsInformationOverlayRuntimeFactory.Create(() => StarBridge.HostRuntime.Presence.GameLogSessionSnapshot.Empty))
        {
            var preview = (StarBridge.HostRuntime.Overlay.IInformationOverlayAppearancePreviewRuntime)runtime;
            Check(!preview.GetLivePreviewAppearanceIds().Any(id => Enum.TryParse<OverlaySkin>(id, out var s) && OverlaySkinCatalog.IsHiddenUntilV2(s)),
                "no preview is offered for a hidden appearance");
            Check(preview.OpenAppearancePreviewAsync(nameof(OverlaySkin.Verdict), OverlayAppearanceOptions.Empty).GetAwaiter().GetResult() is null,
                "Verdict uses its card animation");
            // 0.7.4 W5: 夜影 has no live preview yet (its card plays its motion); see the handoff.
            Check(preview.OpenAppearancePreviewAsync(nameof(OverlaySkin.NightShadow), OverlayAppearanceOptions.Empty).GetAwaiter().GetResult() is null,
                "夜影 offers no live preview yet");
        }
        CheckStandardDeviceFallback();
        Console.WriteLine("PASS 0.7.3 overlay v2: hidden appearances draw the visor, stay listed, qualified and saved, and offer no preview");
    }

    private static void CheckStandardDeviceFallback()
    {
        var desktop = Path.Combine(OverlayVisorTests.FindRepositoryRoot(), "StarBridge.Desktop");
        try { _ = File.GetAttributes(desktop); }
        catch (IOException error) when (error is FileNotFoundException or DirectoryNotFoundException)
        {
            Console.WriteLine("SKIP CheckStandardDeviceFallback: open-core restricted source StarBridge.Desktop absent");
            return;
        }
        string Source(string part) => File.ReadAllText(Path.Combine(desktop, $"OverlayCompositionHudWindow.{part}.cs"));

        var frame = Source("FrameDraw");
        var deviceFailure = frame.IndexOf("_glowDevicePathDisabled = true;", StringComparison.Ordinal);
        var fallbackCall = frame.IndexOf("DrawFrameWithoutGlow(dxgiSurface);", StringComparison.Ordinal);
        Check(deviceFailure >= 0 && fallbackCall > deviceFailure, "device-context failure continues into render-target fallback");
        var fallback = frame[frame.IndexOf("private void DrawFrameWithoutGlow", StringComparison.Ordinal)..
            frame.IndexOf("private void DrawFrameWithDeviceContext", StringComparison.Ordinal)];
        Check(fallback.Contains("DrawScene(target, _state);", StringComparison.Ordinal) &&
            !fallback.Contains("TryDrawVisorFrame", StringComparison.Ordinal),
            "render-target fallback uses the standard scene entry point");
        Check(Source("DirectMessages").Contains("DrawSceneModules(target, state);", StringComparison.Ordinal) &&
            Source("AppearanceRuntime").Contains("DrawStandardScene(target, state);", StringComparison.Ordinal),
            "fallback panel dispatch reaches DrawStandardScene");
        foreach (var part in new[] { "FrameDraw", "DirectMessages", "AppearanceRuntime", "Panels", "ChatPanel", "FrameChrome" })
        {
            var source = Source(part);
            Check(!source.Contains("NightShadowStyle", StringComparison.Ordinal) &&
                !source.Contains("VerdictStyle", StringComparison.Ordinal), part + " has no legacy draw branches");
        }
    }
}
