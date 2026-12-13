#if STARBRIDGE_COMMERCIAL_APPEARANCES
using StarBridge.Core.Overlay;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    /// <summary>
    /// D624 (user): 夜幕之声's members follow their content, with an overall minimum as narrow as the Visor or narrower.
    /// The title readout may shrink to four Chinese characters; longer titles scroll without widening the members.
    /// </summary>
    private static void CheckNightfallAutoWidth(AppearanceSurface surface)
    {
        var fixture = NightfallFixture();
        var members = Enumerable.Range(0, 4).Select(i => fixture.Members[i % fixture.Members.Count]).ToArray();
        var team = fixture with { MembersAutoWidth = true, MembersWidth = 480, Members = members[..2], TeamCount = "共 2 人" };
        float Width(OverlayVisorScene scene, OverlayVisorAppearance appearance)
        {
            scene = scene with { Style = scene.Style with { Appearance = appearance } };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "team" };
            for (var t = 0.0; t < 4; t += 0.25) surface.Draw(renderer, scene, t);
            return renderer.TeamWidth;
        }
        foreach (var count in new[] { 1, 2, 4 })
        {
            var input = team with { Members = members[..count], TeamCount = $"共 {count} 人" };
            var visor = Width(input, OverlayVisorAppearance.Default);
            var nightfall = Width(input, OverlayVisorAppearance.Alternate3);
            RequireAppearance(nightfall <= visor + 0.5f,
                FormattableString.Invariant($"D624 adaptive members width ({count} members: nightfall {nightfall:F2} <= visor {visor:F2} + 0.50)"));
        }
        var playing = Width(team, OverlayVisorAppearance.Alternate3);
        var silent = Width(team with { Music = null }, OverlayVisorAppearance.Alternate3);
        var fixedWidth = Width(team with { MembersAutoWidth = false, MembersWidth = 480 }, OverlayVisorAppearance.Alternate3);
        RequireAppearance(silent <= playing && fixedWidth == 480,
            FormattableString.Invariant($"D624 members width (silent {silent:F2} <= playing {playing:F2}, fixed {fixedWidth:F2} == 480)"));
        var shortTitle = Width(team with { Music = team.Music! with { Title = "夜" } }, OverlayVisorAppearance.Alternate3);
        var longTitle = Width(team with { Music = team.Music! with { Title = "Lights Over the Outer Stations Extended Mix" } }, OverlayVisorAppearance.Alternate3);
        RequireAppearance(MathF.Abs(longTitle - shortTitle) <= 0.5f,
            FormattableString.Invariant($"D624 title does not widen members (2 members: long {longTitle:F2}, short {shortTitle:F2}, tolerance 0.50)"));

        // Keep CX-074 reachable through RunNightfallMembers / --nightfall-members-only.
        foreach (var span in new[] { 27f, 28f })
            RunVisorCheck($"CX-074 top hologram span {span}", () => CheckNightfallHoloBoundary(surface, span));
    }

    private static void CheckNightfallHoloBoundary(AppearanceSurface surface, float availableSpan)
    {
        var options = new NightfallVisorOptions(Hologram: NightfallHologram.Above, Bloom: 0);
        var seed = NightfallFixture();
        var music = seed.Music! with
        {
            Title = "Lights Over the Outer Stations Extended Mix",
            RecentBeats = [], BeatCount = 0,
        };
        // The long title saturates the existing head geometry: 164 + 8 + 12 + 27/28 = 211/212.
        var panelWidth = OverlayVisorDraw.NightfallHeadMaxU1 + 8 + 12 + availableSpan;
        var scene = NightfallSide(seed, "L-top") with
        {
            MembersAutoWidth = false, MembersWidth = panelWidth, Music = music,
            Style = (seed.Style with { Tilt = 0 }).ForAppearance(OverlayVisorAppearance.Alternate3, options),
        };
        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        var chrome = OverlayVisorDraw.DescribeModule(scene, "team", AppearanceTime);
        RequireAppearance(chrome is { Group: "team" }, "CX-074 uses the members chrome only");
        var draw = new OverlayVisorDraw(painter, OverlayVisorDraw.ModuleStyle(scene.Style, chrome), false, 20, panelWidth)
        {
            Chrome = chrome, Music = music,
        };
        Call(draw, "CyLayoutHead", chrome);
        // Reuse the existing reflection helpers to read the renderer's real geometry, without a new accessor.
        var headEnd = (float)Get(draw, "CyHeadU1")!;
        var (a, b) = ((float A, float B))Get(draw, "CyHoloSpan")!;
        var flagTop = (float)Get(draw, "FlagTop")!;
        var shown = availableSpan == 28;
        RequireAppearance(headEnd == OverlayVisorDraw.NightfallHeadMaxU1 &&
            panelWidth - 12 - (headEnd + 8) == availableSpan,
            $"CX-074 width {panelWidth} leaves exactly {availableSpan} units after the maximum head");
        RequireAppearance(a == headEnd + 8 && (shown ? b == panelWidth - 12 && b - a == 28 : b == a),
            $"CX-074 span {availableSpan} is {(shown ? "shown" : "collapsed")}");

        // Draw the actual bars and emitter separately so other members chrome cannot hide their regression.
        var transform = System.Numerics.Matrix3x2.CreateTranslation(160, 160);
        AppearanceLayerPixels HologramPart(string method, params object?[] arguments)
        {
            var dc = surface.Context;
            var previousTarget = dc.Target;
            var previousTransform = dc.Transform;
            try
            {
                dc.Target = surface.Bitmap;
                dc.Transform = transform;
                dc.BeginDraw();
                try
                {
                    dc.Clear(new Vortice.Mathematics.Color4(0, 0, 0, 0));
                    Call(draw, method, arguments);
                }
                finally { dc.EndDraw(); }
            }
            finally
            {
                dc.Transform = previousTransform;
                dc.Target = previousTarget;
                previousTarget?.Dispose();
            }
            return new AppearanceLayerPixels(surface, surface.Bitmap, transform);
        }
        foreach (var part in new[] { "CyHolo3D", "CyEmitter" })
        {
            var pixels = HologramPart(part).Raw;
            var lit = Enumerable.Range(0, pixels.Length / 4).Any(i => pixels[i * 4 + 3] > 0);
            RequireAppearance(lit == shown, $"CX-074 span {availableSpan}: {part} {(shown ? "draws" : "is hidden")}");
        }
        var spill = HologramPart("CySpill", 200f);
        // Beyond the head's warm light, above the corner: only the projector's flood reaches this area.
        var flood = spill.Area(headEnd + 8, flagTop - 32, panelWidth - 24, flagTop - 20).ToArray();
        RequireAppearance(flood.Length > 0 && flood.Any(p => spill.Alpha(p.X, p.Y) > 0) == shown,
            $"CX-074 span {availableSpan}: hologram flood {(shown ? "draws" : "is hidden")}");

        AppearanceLayerPixels Frame(bool withBeat)
        {
            using var renderer = NightfallRenderer(surface, options);
            var input = scene with { Music = music with { RecentBeats = withBeat ? [(0.1, 1f)] : [], BeatCount = withBeat ? 1 : 0 } };
            surface.DrawSettled(renderer, input);
            RequireAppearance(renderer.TeamWidth == panelWidth, $"CX-074 renderer keeps fixed width {panelWidth}");
            // Shapes is before bloom; the same frozen animation time isolates the beat from title/spectrum motion.
            return new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "team"), "Shapes");
        }
        var quiet = Frame(false);
        var beat = Frame(true);
        // CyShock's corner flare always draws, and the corner's echo also follows the beat. Leave that corner out.
        // This interior band still covers the sweep at age 0.1 s, from head+8 towards its advancing tip.
        var band = quiet.Area(headEnd + 8, flagTop - 8, panelWidth - 24, flagTop - 4).ToArray();
        RequireAppearance(band.Length > 0, "CX-074 samples a nonempty top sweep band");
        bool Yellow(AppearanceLayerPixels pixels, (int X, int Y) p)
        {
            var bgra = pixels.Pixel(p.X, p.Y);
            var blue = bgra & 255;
            var green = (bgra >> 8) & 255;
            var red = (bgra >> 16) & 255;
            return red > blue + 16 && green > blue + 16;
        }
        if (!shown)
        {
            RequireAppearance(band.All(p => !Yellow(beat, p)), "CX-074 span 27: beat adds no yellow top sweep");
            RequireAppearance(band.All(p => quiet.Alpha(p.X, p.Y) == beat.Alpha(p.X, p.Y)),
                "CX-074 span 27: every top-band alpha equals the no-beat frame");
        }
        else
        {
            RequireAppearance(band.Any(p => Yellow(beat, p) && beat.Alpha(p.X, p.Y) > quiet.Alpha(p.X, p.Y)),
                "CX-074 span 28: beat adds yellow light and alpha in the top band");
        }
    }
}
#endif
