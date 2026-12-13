using System.Numerics;
using System.Windows.Threading;
using StarBridge.Core.Overlay;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunVerdictOpening()
    {
        var fixture = VerdictOpeningFixture();
        var verdict = VerdictAppearance(fixture) with
        {
            ChatPlate = true,
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
            {
                ["team"] = OverlayVisorModuleOpacity.Full,
                ["events"] = OverlayVisorModuleOpacity.Full,
                ["chat"] = OverlayVisorModuleOpacity.Full,
            },
        };
        var available = OverlayVisorDraw.DescribeModule(verdict, "team", AppearanceTime) is not null;
        RequireAppearance(OverlayVisorRenderer.HasExactTransition(OverlayVisorAppearance.Alternate2) == available &&
            // 夜幕之声 (Alternate3) has its own opening too (N6); the default visor and 夜影 keep the shared path
            Enum.GetValues<OverlayVisorAppearance>().Where(a => a is not (OverlayVisorAppearance.Alternate2 or OverlayVisorAppearance.Alternate3))
                .All(a => !OverlayVisorRenderer.HasExactTransition(a)),
            "only the installed Alternate2 and Alternate3 appearances take the exact transition path");
        RunVisorCheck(nameof(CheckNoLegacyStartupReveal), () => CheckNoLegacyStartupReveal(available));
        if (!available) return;

        using var surface = new AppearanceSurface();
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        byte[] Frame(OverlayVisorScene scene, double now)
        {
            surface.Draw(renderer, scene, now);
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        const double openAt = 10, handoff = openAt + 0.92;
        var opening = verdict with { OpenAt = openAt };
        surface.Draw(renderer, opening, openAt);
        var redraws = renderer.Redraws;
        surface.Draw(renderer, opening, 10.60);
        var beforeHandoff = Frame(opening, handoff - 1 / 60.0);
        var final = Frame(opening, handoff);
        var clear = new byte[final.Length];
        foreach (var id in new[] { "team", "events", "chat" })
        {
            var (x, y, k, width, height) = VerdictModuleBounds(renderer, opening, id);
            var area = VerdictSample(x, y, k, width * 0.55f, height * 0.55f, width * 0.7f, height * 0.7f);
            RequireAppearance(!AppearanceAreaSame(beforeHandoff, clear, area) &&
                VerdictAreaWithin(beforeHandoff, final, area, tolerance: 10), $"the {id} plate and content are already present just before handoff");
        }
        var settled = Frame(opening, openAt + 0.95);
        RequireAppearance(final.AsSpan().SequenceEqual(settled) && final.Any(channel => channel != 0),
            "the final opening frame and settled frame have identical pixels, including the banner");
        RequireAppearance(renderer.Redraws == redraws && !renderer.Animating(openAt + 0.95),
            "opening uses cached module layers and settles without requesting more frames");
        var introFrames = renderer.IntroFrames;
        var closed = Frame(verdict with { CloseAt = 20 }, 20.18);
        RequireAppearance(closed.Any(channel => channel != 0) && renderer.Animating(20.18),
            "closing presents the cached modules and requests frames while in progress");
        closed = Frame(verdict with { CloseAt = 20 }, 20.30);
        RequireAppearance(closed.All(channel => channel == 0) && !renderer.Animating(20.30) &&
            renderer.IntroFrames == introFrames + 1 && renderer.Redraws == redraws,
            "closing ends clear, stops requesting frames and leaves the cache untouched");

        var screen = verdict with { ShowTeam = false, ShowChat = false, ShowEvents = false, ShowNotice = false, DirectMessage = null };
        var reduced = screen with { ModuleMotion = false };
        RequireAppearance(Frame(reduced with { OpenAt = 30 }, 30.35).All(channel => channel == 0) &&
            Frame(reduced with { CloseAt = 31 }, 31.23).All(channel => channel == 0) &&
            !renderer.Animating(31.23), "reduced motion bypasses the full-screen opening, flash and closing");
        var instant = verdict with { ModuleMotion = false };
        RequireAppearance(Frame(instant with { OpenAt = 32 }, 32.35).AsSpan()
            .SequenceEqual(Frame(instant, 32.35)), "reduced motion presents the settled modules immediately");

        var center = AppearanceHeight / 2;
        var before = Frame(screen with { OpenAt = 40 }, 40.51);
        var after = Frame(screen with { OpenAt = 0 }, 0.54);
        RequireAppearance(VerdictRedAt(before, center) - VerdictRedAt(before, center + 3) >= 8 &&
            Math.Abs(VerdictRedAt(after, center) - VerdictRedAt(after, center + 3)) <= 2,
            "the midline cut is visible before the cutoff and gone at 0.54 seconds");

        CheckVerdictScreenFlash(surface, verdict.Style);
        CheckVerdictArmourSlide(surface, verdict);
        CheckVerdictLandingOrder(surface, verdict);
        RunVisorCheck(nameof(CheckVerdictOpeningDisabled), CheckVerdictOpeningDisabled);
    }

    private static void CheckVerdictArmourSlide(AppearanceSurface surface, OverlayVisorScene verdict)
    {
        foreach (var id in new[] { "events", "chat" })
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory);
            var scene = verdict with
            {
                OpenAt = 0, ShowTeam = false, ShowNotice = false, DirectMessage = null,
                ShowEvents = id == "events", ShowChat = id == "chat", ChatPlate = true,
                Spots = new Dictionary<string, OverlayVisorSpot>(verdict.Spots) { [id] = new(null, 200, 150) },
                Style = verdict.Style with { Tilt = 0 },
                ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { [id] = OverlayVisorModuleOpacity.Full },
            };
            var hidden = scene with { ShowEvents = false, ShowChat = false };
            surface.Draw(renderer, scene with { OpenAt = double.NegativeInfinity }, -1);
            var layer = AppearanceLayer(renderer, id);
            var transitionShapes = layer.GetType().GetField("TransitionShapes", All)!;
            RequireAppearance(transitionShapes.GetValue(layer) is null, $"{id}: the settled render only invalidates transition images");
            surface.Draw(renderer, scene, 0);
            var redraws = renderer.Redraws;
            var (x, y, k, width, height) = VerdictModuleBounds(renderer, scene, id);
            var hairline = id == "events" ? -16 : -10;
            var detail = VerdictSample(x, y, k, 29, hairline - 2, 44, hairline + 2);
            var plate = VerdictSample(x, y, k, width * 0.70f, height * 0.55f, width * 0.80f, height * 0.65f);
            var armour = VerdictSample(x, y, k, -130, -75, 20, height + 35);
            byte[] Frame(OverlayVisorRenderer target, OverlayVisorScene input, double t) =>
                AppearanceFrame(surface, target, input, t);

            var sliding = Frame(renderer, scene, 0.38);
            var slidingScreen = Frame(empty, hidden, 0.38);
            var arriving = Frame(renderer, scene, 0.48);
            var arrivingScreen = Frame(empty, hidden, 0.48);
            var beforeLand = Frame(renderer, scene, 0.53);
            var beforeLandScreen = Frame(empty, hidden, 0.53);
            RequireAppearance(
                AppearanceAreaSame(sliding, slidingScreen, detail) && AppearanceAreaSame(sliding, slidingScreen, plate) &&
                AppearanceAreaSame(arriving, arrivingScreen, detail) && AppearanceAreaSame(arriving, arrivingScreen, plate) &&
                AppearanceAreaSame(beforeLand, beforeLandScreen, detail) && AppearanceAreaSame(beforeLand, beforeLandScreen, plate),
                $"{id}: linework and plate samples stay clear as the armour passes and just before landing");

            // Compare the locations of bright armour pixels after excluding the whole-screen effects.
            var whiteMotion = false;
            for (var py = armour.Item2; py < armour.Item4 && !whiteMotion; py++)
            for (var px = armour.Item1; px < armour.Item3; px++)
            {
                var i = (py * AppearanceWidth + px) * 4;
                if (sliding[i] - slidingScreen[i] > 80 && arriving[i] - arrivingScreen[i] < 20)
                {
                    whiteMotion = true;
                    break;
                }
            }
            RequireAppearance(whiteMotion, $"{id}: white armour moves away from its earlier position");

            var landed = Frame(renderer, scene, 0.82);
            var landedScreen = Frame(empty, hidden, 0.82);
            RequireAppearance(!AppearanceAreaSame(landed, landedScreen, detail) && !AppearanceAreaSame(landed, landedScreen, plate),
                $"{id}: the fixed samples fill after landing");

            const double closeAt = 2;
            foreach (var age in new[] { 0.093, 0.118 })
            {
                var closing = Frame(renderer, scene with { CloseAt = closeAt }, closeAt + age);
                var closingScreen = Frame(empty, hidden with { CloseAt = closeAt }, closeAt + age);
                RequireAppearance(!AppearanceAreaSame(closing, closingScreen, detail) &&
                    !AppearanceAreaSame(closing, closingScreen, plate),
                    $"{id}: detail and plate still cover the same samples during the white armour's exit");
            }
            RequireAppearance(renderer.Redraws == redraws, $"{id}: the opening and closing reuse the cached modules");

            surface.Draw(renderer, scene with { Style = scene.Style with { Appearance = OverlayVisorAppearance.Default } }, 3);
            RequireAppearance(transitionShapes.GetValue(layer) is null, $"{id}: switching appearance releases the transition images");
        }
    }

    private static void CheckVerdictLandingOrder(AppearanceSurface surface, OverlayVisorScene verdict)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var initial = verdict with { OpenAt = 0, ShowNotice = false };
        surface.Draw(renderer, initial, 0);
        var order = (Dictionary<string, int>)Get(renderer, "_verdictLandingOrder")!;
        var frozen = order.ToArray();
        surface.Draw(renderer, initial with { ShowNotice = true, ShowChat = false }, 0.43);
        surface.Draw(renderer, initial with { ShowNotice = true }, 0.48);
        RequireAppearance(frozen.Length == 3 && frozen.All(pair => order[pair.Key] == pair.Value) &&
            order["top"] == frozen.Length, "a new topmost module lands last and a returning module keeps its original beat");

        var changed = initial with { Events = [initial.Events[0] with { Opacity = 0.4f }, .. initial.Events.Skip(1)] };
        var eventLayer = AppearanceLayer(renderer, "events");
        var refresh = eventLayer.GetType().GetField("RefreshTransitionShapes", All)!;
        surface.Draw(renderer, changed, 0.52);
        RequireAppearance(refresh.GetValue(eventLayer) is not null, "a changed event marks the parts dirty without repainting them mid-opening");
        surface.Draw(renderer, changed with { CloseAt = 1 }, 1);
        RequireAppearance(refresh.GetValue(eventLayer) is null, "the first closing frame refreshes the dirty parts once");
    }

    /// <summary>
    /// D101 (user: never the old startup reveal): the old composition reveal window is gone, and every look shows its first
    /// frame straight away whether its own motion is on or off, with the old BridgeTerminal style still saved.
    /// </summary>
    private static void CheckNoLegacyStartupReveal(bool available)
    {
        var desktop = typeof(OverlayCompositionHudWindow);
        RequireAppearance(desktop.Assembly.GetType("StarBridge.Desktop.OverlayCompositionStartupTransitionWindow") is null &&
            desktop.GetField("_initialRevealTimer", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance) is null &&
            desktop.GetField("_compositionStartupTransition", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance) is null,
            "the old composition startup reveal and its deferred reveal timer are gone");
        var looks = available
            ? new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2 }
            : new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate };
        foreach (var look in looks)
        foreach (var motion in new[] { true, false })
        {
            using var window = Window(3, 960, 540, tweak: settings => settings with
            {
                EnableStartupTransition = true,
                StartupTransitionStyle = OverlayStartupTransitionStyle.BridgeTerminal,
                AnimationFrameRate = motion ? settings.AnimationFrameRate : OverlayAnimationFrameRate.Off,
            });
            window.VisorFoldBeforeHideOverride = false;
            // each look still shows (first frame within 3 s); the structural check above is what rules the old reveal out
            ShowVisibilityFixture(window, look, motion);
        }
    }

    private static void CheckVerdictOpeningDisabled()
    {
        foreach (var motion in new[] { false, true })
        {
            using var window = Window(3, 960, 540, tweak: settings => settings with
            {
                EnableStartupTransition = true,
                AnimationFrameRate = motion ? OverlayAnimationFrameRate.Off : settings.AnimationFrameRate,
            });
            // production keeps fold-before-hide off (D25); 裁决 has no fold path, so the fixture must not ask for one
            window.VisorFoldBeforeHideOverride = false;
            var dispatcher = ShowVisibilityFixture(window, OverlayVisorAppearance.Alternate2, motion);
            dispatcher.Invoke(() =>
            {
                var renderer = (OverlayVisorRenderer)Get(window, "_visorRenderer")!;
                var openAt = (double)Get(window, "_visorOpenAt")!;
                if (motion)
                {
                    RequireAppearance(double.IsFinite(openAt) && renderer.IntroFrames > 0,
                        "the verdict window plays the separately enabled opening with frame rate Off");
                }
                else
                {
                    RequireAppearance(double.IsNegativeInfinity(openAt) &&
                        !(bool)Get(window, "_visorOpenPending")! && !(bool)Get(window, "_visorOpenAwaitsScheduler")! &&
                        renderer.IntroFrames == 0, "the verdict window skips opening when system motion is disabled");
                }
            }, DispatcherPriority.Background);
        }
    }

    private static (float X, float Y, float K, float Width, float Height) VerdictModuleBounds(
        OverlayVisorRenderer renderer, OverlayVisorScene scene, string id)
    {
        var layer = AppearanceLayer(renderer, id);
        var (x, y) = renderer.Positions[id];
        const float scale = AppearanceHeight / 1080f;
        var k = scale * OverlayVisorRenderer.Compact * scene.Style.SizeFactor;
        return (MathF.Round(x * scale - OverlayVisorRenderer.Pad * k) + (float)Get(layer, "ContentLeft")! * k,
            MathF.Round(y * scale - OverlayVisorRenderer.Pad * k) + OverlayVisorRenderer.Pad * k, k,
            (float)Get(layer, "ContentWidth")!, (float)Get(layer, "ContentH")!);
    }

    private static (int, int, int, int) VerdictSample(float x, float y, float k, float x0, float y0, float x1, float y1) =>
        (Math.Clamp((int)(x + x0 * k), 0, AppearanceWidth), Math.Clamp((int)(y + y0 * k), 0, AppearanceHeight),
         Math.Clamp((int)MathF.Ceiling(x + x1 * k), 0, AppearanceWidth), Math.Clamp((int)MathF.Ceiling(y + y1 * k), 0, AppearanceHeight));

    private static bool VerdictAreaWithin(byte[] before, byte[] after, (int X0, int Y0, int X1, int Y1) area, int tolerance)
    {
        for (var y = area.Y0; y < area.Y1; y++)
        for (var x = area.X0; x < area.X1; x++)
        {
            var i = (y * AppearanceWidth + x) * 4;
            for (var channel = i; channel < i + 4; channel++)
                if (Math.Abs(before[channel] - after[channel]) > tolerance) return false;
        }
        return true;
    }

    private static int VerdictRedAt(byte[] pixels, int y) => pixels[(y * AppearanceWidth + AppearanceWidth / 2) * 4 + 2];

    private static void CheckVerdictScreenFlash(AppearanceSurface surface, OverlayVisorStyle style)
    {
        // Sample the component itself at screen centre so the opaque cut and its local halo do not mask it.
        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        var group = new OverlayVisorDraw(painter, style, false, 0);
        int CenterRed(float time)
        {
            var dc = surface.Context;
            dc.Target = surface.Bitmap;
            dc.BeginDraw();
            dc.Clear(new Color4(0, 0, 0, 1));
            dc.Transform = Matrix3x2.CreateScale(AppearanceHeight / 1080f);
            try { Call(group, "DrawVerdictRedFlash", AppearanceWidth * 1080f / AppearanceHeight, time); }
            finally
            {
                dc.Transform = Matrix3x2.Identity;
                var result = dc.EndDraw();
                dc.Target = null;
                result.CheckError();
            }
            return VerdictRedAt(ReadVisorPixels(dc, surface.Bitmap, AppearanceWidth, AppearanceHeight), AppearanceHeight / 2);
        }
        RequireAppearance(CenterRed(0.32f) == 0 && CenterRed(0.38f) == 0 &&
            CenterRed(0.319f) == 0 && CenterRed(0.381f) == 0 &&
            CenterRed(0.35f) is > 0 and <= 22,
            "the center pixel increases by at most 241 × 0.09, rounded to 8 bits, inside a 60 ms window");
    }
}
