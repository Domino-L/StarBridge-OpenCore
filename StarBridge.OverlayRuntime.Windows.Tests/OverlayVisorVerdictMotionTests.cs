using System.IO;
using System.Numerics;
using Vortice.Direct2D1;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private sealed record VerdictMotionCase(string Name, string Group, OverlayVisorScene Before, OverlayVisorScene After, double Duration);

    private static IEnumerable<VerdictMotionCase> VerdictMotionFixtures()
    {
        var fixture = VerdictAppearance(AppearanceFixture()) with
        {
            ModuleMotion = true, ModuleFrameRateOff = false, ShowTeam = false, ShowEvents = false,
            ShowChat = false, ShowNotice = false, EventsCount = 3, ChatPlate = true,
            OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
            {
                ["team"] = new(1, 0, 1), ["events"] = new(1, 0, 1), ["chat"] = new(1, 0, 1),
            },
        };
        var team = fixture with
        {
            ShowTeam = true, MembersAutoHeight = true,
            Members = [.. Enumerable.Range(0, 8).Select(i => fixture.Members[0] with
            {
                Name = $"Pilot {i}", Ship = "Scout", Place = "Orison", Pinned = false, Vitals = OverlayVisorVitals.Unknown,
            })],
        };
        var changed = team with { Members = [.. team.Members.Select((member, i) => i == 1 ? member with { SameServer = !member.SameServer } : member)] };
        var events = fixture with { ShowEvents = true, Events = AppearanceEvents[1..4] };
        var chat = fixture with { ShowChat = true, Chat = [fixture.Chat[0]] };
        yield return new("events", "events", events, events with { Events = AppearanceEvents[..3] }, 0.43);
        yield return new("members-appear", "team", fixture, team, 1);
        yield return new("members-change", "team", team, changed, 0.9);
        yield return new("chat", "chat", chat, chat with { Chat = fixture.Chat }, 0.6);
    }

    internal static void RunVerdictMotion()
    {
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        using var surface = new AppearanceSurface();
        // Open core has no appearance chrome at all; a build with the commercial looks must have the 裁决 chrome (R1 P2).
        if (OverlayVisorDraw.DescribeModule(AlternateAppearance(AppearanceFixture()), "team", AppearanceTime) is null) return;
        foreach (var sample in VerdictMotionFixtures())
        {
            RequireAppearance(OverlayVisorDraw.DescribeModule(sample.After, sample.Group, AppearanceTime) is { ComposeMotion: true },
                $"{sample.Name}: the 裁决 module composes its own motion");
            CheckVerdictModuleMotion(surface, sample);
            CheckVerdictMotionDisabled(surface, sample, systemOff: true);
            CheckVerdictMotionDisabled(surface, sample, systemOff: false);
        }
        CheckVerdictDisabledEdges(surface);
        CheckVerdictFirstChatLine(surface);
        CheckVerdictBrokenChatRenders(surface);
#else
        Console.WriteLine("SKIP Verdict motion: commercial renderer unavailable");
#endif
    }

    #if STARBRIDGE_COMMERCIAL_APPEARANCES
    /// <summary>
    /// R2 P2: real renders of a broken chat motion through the same new-message path and measure. A seam held settled
    /// (never charges) and one that dims and relights with no surge must both fail the strength check.
    /// </summary>
    private static void CheckVerdictBrokenChatRenders(AppearanceSurface surface)
    {
        var sample = VerdictMotionFixtures().Single(c => c.Name == "chat");
        var broken = new (string Name, Func<float, float> Phase)[]
        {
            ("never charges", _ => 1),
            ("never surges", c => c < 0.62f ? MathF.Min(c, 0.449f) : 1),
        };
        foreach (var (name, phase) in broken)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, sample.Before);
            renderer.VerdictChatPhaseForTests = phase;
            var (settled, dimmest, surge) = VerdictChatStrengths(surface, renderer, sample.After, 30);
            RequireAppearance(!VerdictChatCharges(settled, dimmest, surge),
                FormattableString.Invariant($"a rendered chat seam that {name} fails the strength check (settled {settled}, dimmest {dimmest}, surge {surge})"));
        }
    }

    #endif

    private static bool VerdictChatCharges(int settled, int low, int high) => low * 10 < settled * 6 && high > settled;

    /// <summary>Red in the inner seam at motion start (settled), at the dimmest point and at the surge.</summary>
    private static (int Settled, int Dimmest, int Surge) VerdictChatStrengths(
        AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene scene, double start)
    {
        surface.Draw(renderer, scene, start);
        var (initial, edge, inward) = VerdictMotionPixels(surface, renderer, "chat");
        var layer = AppearanceLayer(renderer, "chat");
        var bottom = (float)Get(layer, "ContentH")! + 13;
        var reach = MathF.Max(((float)Get(layer, "ContentWidth")! + 26) * 0.58f, 120);
        int Inner(AppearanceLayerPixels pixels) =>
            VerdictMotionSignal(pixels, edge + inward * (reach - 44), bottom - 5, edge + inward * (reach - 12), bottom - 2, true);
        var settled = Inner(initial);
        surface.Draw(renderer, scene, start + 0.6 * 0.2);
        var dimmest = Inner(VerdictMotionPixels(surface, renderer, "chat").Pixels);
        surface.Draw(renderer, scene, start + 0.6 * 0.72);
        return (settled, dimmest, Inner(VerdictMotionPixels(surface, renderer, "chat").Pixels));
    }

    /// <summary>Reduced motion settles the independent transition. Both settings settle the last leaving row.</summary>
    private static void CheckVerdictDisabledEdges(AppearanceSurface surface)
    {
        var events = VerdictMotionFixtures().Single(c => c.Name == "events").Before;
        foreach (var systemOff in new[] { true, false })
        {
            OverlayVisorScene Off(OverlayVisorScene scene) => scene with { ModuleMotion = !systemOff, ModuleFrameRateOff = !systemOff };
            var name = systemOff ? "system reduced motion" : "overlay frame rate Off";
            using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
            {
                surface.DrawSettled(renderer, Off(events));
                surface.Draw(renderer, Off(events) with { OpenAt = 29.9, CloseAt = 31 }, 30);
                RequireAppearance(renderer.Animating(30) == !systemOff && renderer.Animating(31.1) == !systemOff,
                    $"{name}: only system reduced motion suppresses an independently scheduled transition");
            }
            using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
            {
                var only = Off(events) with { Events = [events.Events[0]] };
                surface.DrawSettled(renderer, only);
                var leaving = only with { Events = [events.Events[0] with { Leave = 0.3f, LeaveFrom = 1 }] };
                surface.Draw(renderer, leaving, 30);
                var empty = Off(events) with { Events = [], ShowEvents = true };
                RequireAppearance(!renderer.Animating(30) && ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)
                    .AsSpan().SequenceEqual(VerdictPixels(surface, empty with { ModuleMotion = false })),
                    $"{name}: the last leaving row hides the module at once, with no empty frame");
            }
        }
    }

    /// <summary>An empty chat that gets its first line recharges; lines already there when the scene starts do not (R1 P2).</summary>
    private static void CheckVerdictFirstChatLine(AppearanceSurface surface)
    {
        var chat = VerdictMotionFixtures().Single(c => c.Name == "chat").Before;
        OverlayVisorModuleMotion ChatMotion(OverlayVisorRenderer renderer) =>
            (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "chat"), "Motion")!;
        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            surface.DrawSettled(renderer, chat with { Chat = [] });
            surface.Draw(renderer, chat, 30);
            surface.Draw(renderer, chat, 30.1);
            RequireAppearance(!double.IsNaN(ChatMotion(renderer).Chat), "an empty chat's first line recharges the sill");
        }
        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            surface.Draw(renderer, chat, 30);
            surface.Draw(renderer, chat, 30.1);
            RequireAppearance(double.IsNaN(ChatMotion(renderer).Chat), "a line already there when the scene starts plays nothing");
        }
    }

    #if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static void CheckVerdictModuleMotion(AppearanceSurface surface, VerdictMotionCase sample)
    {
        const double start = 30;
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var still = VerdictPixels(surface, sample.After with { ModuleMotion = false });
        surface.DrawSettled(renderer, sample.Before);
        // R2 P2: baselines before the first motion frame; the haze is evaluated for motion exactly once, then never again
        var paints = renderer.VerdictMotionStaticPaints;
        var hazeAfterPaint = -1;
        void Frame(double t)
        {
            surface.Draw(renderer, sample.After, t);
            if (hazeAfterPaint < 0 && renderer.VerdictMotionStaticPaints > paints) hazeAfterPaint = renderer.HazeBlurDraws;
        }
        Frame(start);
        var redraws = renderer.Redraws;
        var middle = start + sample.Duration * 0.35;
        Frame(middle);
        RequireAppearance(renderer.Animating(middle) && !ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)
            .AsSpan().SequenceEqual(still), $"{sample.Name}: visible motion asks for frames");
        RequireAppearance(renderer.Redraws == redraws, $"{sample.Name}: motion reuses the static module cache");
        RequireAppearance(renderer.MotionFrameCap == 30, $"{sample.Name}: the animation caps its overlay frames at 30");

        switch (sample.Name)
        {
            case "events": CheckVerdictEventGeometry(surface, renderer, sample.After, start); break;
            case "members-change": CheckVerdictMemberMarker(surface, renderer, sample.After, start); break;
            case "chat": CheckVerdictChatCharge(surface, renderer, sample.After, start); break;
        }

        for (var t = middle; t < start + sample.Duration; t += 1 / 60.0) Frame(t);
        RequireAppearance(renderer.VerdictMotionStaticPaints - paints == 1 && renderer.HazeBlurDraws == hazeAfterPaint,
            $"{sample.Name}: the static haze and shapes are painted once for the whole motion and no frame evaluates the haze blur again ({renderer.VerdictMotionStaticPaints - paints} paints, {renderer.HazeBlurDraws - hazeAfterPaint} later haze draws)");
        var end = start + sample.Duration + 0.001;
        surface.Draw(renderer, sample.After, end);
        RequireAppearance(!renderer.Animating(end) && ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)
            .AsSpan().SequenceEqual(still), $"{sample.Name}: its deadline restores the full static bitmap and requests zero further frames");
        redraws = renderer.Redraws;
        surface.Draw(renderer, sample.After, end + 1);
        RequireAppearance(!renderer.Animating(end + 1) && renderer.Redraws == redraws, $"{sample.Name}: an idle render reuses its layers");
    }

    #endif

    private static void CheckVerdictMotionDisabled(AppearanceSurface surface, VerdictMotionCase sample, bool systemOff)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        OverlayVisorScene Disabled(OverlayVisorScene scene) => scene with
        {
            ModuleMotion = !systemOff, ModuleFrameRateOff = !systemOff,
        };
        surface.DrawSettled(renderer, Disabled(sample.Before));
        var after = Disabled(sample.After);
        if (sample.Group == "events")
            after = after with { Events = [after.Events[0] with { Reveal = 0.25f }, .. after.Events.Skip(1)] };
        surface.Draw(renderer, after, 30);
        RequireAppearance(!renderer.Animating(30) && ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)
            .AsSpan().SequenceEqual(VerdictPixels(surface, sample.After with { ModuleMotion = false })),
            $"{sample.Name}: {(systemOff ? "system reduced motion" : "overlay frame rate Off")} displays settled pixels immediately");
    }

    private static (AppearanceLayerPixels Pixels, float Edge, float Inward) VerdictMotionPixels(
        AppearanceSurface surface, OverlayVisorRenderer renderer, string group)
    {
        var layer = AppearanceLayer(renderer, group);
        var motion = Get(layer, "VerdictMotion")!;
        var right = (bool)Get(layer, "Right")!;
        var width = (float)Get(layer, "ContentWidth")!;
        return (new(surface, (ID2D1Bitmap1)Get(motion, "Shapes")!, (Matrix3x2)Get(motion, "Transform")!),
            right ? width + 13 : -13, right ? -1 : 1);
    }

    private static int VerdictMotionSignal(AppearanceLayerPixels pixels, float x0, float y0, float x1, float y1, bool red)
    {
        var total = 0;
        foreach (var (x, y) in pixels.Area(MathF.Min(x0, x1), y0, MathF.Max(x0, x1), y1))
        {
            var pixel = pixels.PixelOrTransparent(x, y);
            var r = (int)((pixel >> 16) & 255);
            var g = (int)((pixel >> 8) & 255);
            var b = (int)(pixel & 255);
            total += red ? Math.Max(0, r - Math.Max(g, b)) : Math.Min(r, Math.Min(g, b));
        }
        return total;
    }

    private static void CheckVerdictEventGeometry(AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene scene, double start)
    {
        surface.Draw(renderer, scene, start + 0.05);
        var (early, edge, inward) = VerdictMotionPixels(surface, renderer, "events");
        float X(float u) => edge + inward * u;
        int White(AppearanceLayerPixels pixels, float y0, float y1, float u0, float u1) =>
            VerdictMotionSignal(pixels, X(u0), y0, X(u1), y1, false);
        RequireAppearance(White(early, 29, 61, -26, -17) > 0 && White(early, -6, 13, -26, -17) == 0,
            "event plate is visible outside its own row without a plate sliding down from the header");

        surface.Draw(renderer, scene, start + 0.18);
        var firstExit = VerdictMotionPixels(surface, renderer, "events").Pixels;
        surface.Draw(renderer, scene, start + 0.29);
        var lastExit = VerdictMotionPixels(surface, renderer, "events").Pixels;
        const float pushedRow = 22 + 3 * 70;
        var earlierTop = White(firstExit, pushedRow + 18, pushedRow + 25, -4.5f, -2);
        var laterTop = White(lastExit, pushedRow + 18, pushedRow + 25, -4.5f, -2);
        var earlierBottom = White(firstExit, pushedRow + 64, pushedRow + 70, -4.5f, -2);
        var laterBottom = White(lastExit, pushedRow + 64, pushedRow + 70, -4.5f, -2);
        RequireAppearance(earlierTop > laterTop && laterBottom > earlierBottom,
            "the displaced oldest clip sinks downward while its upper pixels fade");
    }

    private static void CheckVerdictMemberMarker(AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene scene, double start)
    {
        surface.Draw(renderer, scene, start + 0.56);
        var (pixels, edge, inward) = VerdictMotionPixels(surface, renderer, "team");
        var layer = AppearanceLayer(renderer, "team");
        var motion = Get(layer, "VerdictMotion")!;
        var draw = Get(motion, "BaseDraw")!;
        var baseline = new AppearanceLayerPixels(surface, (ID2D1Bitmap1)Get(motion, "Base")!, (Matrix3x2)Get(motion, "Transform")!);
        var rows = (Dictionary<string, float>)Get(draw, "_verdictMemberRows")!;
        var changed = scene.Members[1].Name;
        var row = rows[changed];
        var span = (float)Get(layer, "ContentWidth")! + 26;
        float X(float u) => edge + inward * u;
        int AddedWhite(float y, float u0, float u1) =>
            VerdictMotionSignal(pixels, X(u0), y - 0.6f, X(u1), y + 0.6f, false) -
            VerdictMotionSignal(baseline, X(u0), y - 0.6f, X(u1), y + 0.6f, false);
        var rowCenter = (rows[scene.Members[0].Name] + row) / 2;
        RequireAppearance(AddedWhite(row, span * 0.52f, span * 0.55f) > 0 && AddedWhite(row, span * 0.57f, span * 0.63f) == 0
            && rows.Where(pair => pair.Key != changed).All(pair => AddedWhite(pair.Value, span * 0.43f, span * 0.52f) == 0)
            && AddedWhite(rowCenter, -7, -3.8f) == 0 && AddedWhite(row, -7, -3.8f) == 0,
            "only the changed row has a 55% divider with no outside tab (checked on the changed row's outer edge too)");
    }

    private static void CheckVerdictChatCharge(AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene scene, double start)
    {
        surface.Draw(renderer, scene, start);
        var (initial, edge, inward) = VerdictMotionPixels(surface, renderer, "chat");
        var layer = AppearanceLayer(renderer, "chat");
        var bottom = (float)Get(layer, "ContentH")! + 13;
        var reach = MathF.Max(((float)Get(layer, "ContentWidth")! + 26) * 0.58f, 120);
        float X(float u) => edge + inward * u;
        int NearPost(AppearanceLayerPixels pixels) => VerdictMotionSignal(pixels, X(2), bottom - 20, X(5), bottom - 12, true);
        int Inner(AppearanceLayerPixels pixels) => VerdictMotionSignal(pixels, X(reach - 44), bottom - 5, X(reach - 12), bottom - 2, true);
        surface.Draw(renderer, scene, start + 0.12);
        var dim = VerdictMotionPixels(surface, renderer, "chat").Pixels;
        surface.Draw(renderer, scene, start + 0.22);
        var charging = VerdictMotionPixels(surface, renderer, "chat").Pixels;
        RequireAppearance(NearPost(dim) < NearPost(initial) && Inner(dim) < Inner(initial) && NearPost(charging) > NearPost(dim)
            && Inner(charging) <= Inner(dim) + 32, "the chat seam dims along its length and recharges from the post");
        // strengths (spec: down to 15%, then a surge up to 60% more). The red measure includes the dark channel, which does
        // not dim, and saturates near the core, so: the dimmest point is under 60% of the settled seam and the surge is above it
        // rendered counter-examples (a seam that never charges or never surges) are in CheckVerdictBrokenChatRenders
        surface.Draw(renderer, scene, start + 0.6 * 0.2);
        var dimmest = VerdictMotionPixels(surface, renderer, "chat").Pixels;
        surface.Draw(renderer, scene, start + 0.6 * 0.72);
        var surge = VerdictMotionPixels(surface, renderer, "chat").Pixels;
        RequireAppearance(VerdictChatCharges(Inner(initial), Inner(dimmest), Inner(surge)),
            FormattableString.Invariant($"the chat seam drops well down and surges above its settled strength (settled {Inner(initial)}, dimmest {Inner(dimmest)}, surge {Inner(surge)})"));
    }

    internal static void VerdictMotionPictures(string output, string? backdrop)
    {
        if (backdrop is not null)
        {
            backdrop = Path.GetFullPath(backdrop);
            if (!File.Exists(backdrop)) throw new FileNotFoundException("Provide a local backdrop file.", backdrop);
        }
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        foreach (var sample in VerdictMotionFixtures())
        {
            var directory = Path.Combine(output, sample.Name);
            Directory.CreateDirectory(directory);
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, sample.Before);
            var extension = backdrop is null ? "png" : "jpg";
            var frames = (int)Math.Ceiling(sample.Duration * 60) + 1;
            for (var frame = 0; frame <= frames; frame++)
            {
                surface.Draw(renderer, sample.After, 30 + frame / 60.0);
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight,
                    Path.Combine(directory, $"{frame:D3}.{extension}"));
            }
        }
    }
}
