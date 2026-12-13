using System.IO;
using Vortice.Direct2D1;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// 夜影 v2 W3-1: todo 57 (a group's never-cleared live layer is not composed in the opening or closing, on every appearance) and
/// 夜影's own opening and closing (the visor's brackets are not drawn; the grid's red notch sits on both screen edges; a module's panel
/// opens from its rim inward on its landing; the modules are composed, not redrawn; nothing keeps animating afterwards).
/// </summary>
internal static partial class OverlayVisorTests
{
    private static void CheckAppearanceTransitions(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        CheckAppearanceEmptyLiveLayer(surface, scene, "default visor");
        CheckAppearanceEmptyLiveLayer(surface, alternate, "夜影");
        CheckAppearanceNightOpening(surface, alternate);
        CheckAppearanceNightPanel(surface, alternate);
    }

    /// <summary>Premultiplied magenta, as painted into the rally band's live layer below (and nothing in the visor draws it).</summary>
    private static bool AppearanceMagenta(byte[] px, int i)
    {
        int b = px[i], g = px[i + 1], r = px[i + 2];
        return r > 60 && b > 60 && g * 10 < Math.Min(r, b) * 3;
    }

    private static int AppearanceMagentaCount(byte[] px)
    {
        var n = 0;
        for (var i = 0; i < px.Length; i += 4) if (AppearanceMagenta(px, i)) n++;
        return n;
    }

    /// <summary>
    /// Todo 57: the rally band has no scrolling fields or rings, so its live layer is never cleared; the opening and closing composed
    /// it anyway and showed whatever the bitmap held (a black block on the machine where it was seen). Painting that bitmap a colour
    /// the visor never uses makes the leak visible on any machine.
    /// </summary>
    private static void CheckAppearanceEmptyLiveLayer(AppearanceSurface surface, OverlayVisorScene look, string name)
    {
        var rally = look with { ShowNotice = true };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, rally, 0.5);
        var top = AppearanceLayer(renderer, "top");
        RequireAppearance(((OverlayVisorDraw.ScrollField[])Get(top, "Scrolls")!).Length == 0 && ((OverlayVisorDraw.RingSpot[])Get(top, "Rings")!).Length == 0,
            $"{name}: the rally band has no live content");
        // the live layer as composed (the scrolling fields and rings are drawn into it from Marquee; the band never has any)
        var marquee = (ID2D1Bitmap1)Get(top, "MarqueeCombined")!;
        surface.Context.Target = marquee;
        surface.Context.BeginDraw();
        surface.Context.Clear(new Color4(1, 0, 1, 1));
        surface.Context.EndDraw();
        surface.Context.Target = null;
        RequireAppearance(AppearanceMagentaCount(new AppearanceLayerPixels(surface, top, "MarqueeCombined").Raw) > 1000,
            $"{name}: the band's live layer holds the painted colour");
        foreach (var (at, label) in new[] { (1.40, "opening"), (1.70, "opening's end") })
        {
            surface.Draw(renderer, rally with { OpenAt = 1 }, at);
            RequireAppearance(AppearanceMagentaCount(ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)) == 0,
                $"{name}: the {label} does not compose the empty live layer (todo 57)");
        }
        surface.Draw(renderer, rally with { CloseAt = 2 }, 2.03);
        RequireAppearance(AppearanceMagentaCount(ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)) == 0,
            $"{name}: the closing does not compose the empty live layer (todo 57)");
        surface.Draw(renderer, rally, 3);
        RequireAppearance(AppearanceMagentaCount(ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)) == 0,
            $"{name}: nor does the settled frame");
    }

    /// <summary>A red pixel within a few pixels of the screen edge, around the screen's middle (the grid's red notch).</summary>
    private static bool AppearanceEdgeNotch(byte[] px, bool right)
    {
        for (var y = AppearanceHeight / 2 - 24; y < AppearanceHeight / 2 + 24; y++)
        for (var dx = 0; dx < 3; dx++)
        {
            var x = right ? AppearanceWidth - 1 - dx : dx;
            var i = (y * AppearanceWidth + x) * 4;
            int b = px[i], g = px[i + 1], r = px[i + 2];
            if (r > 60 && r > 2 * g && r > 2 * b) return true;
        }
        return false;
    }

    private static void CheckAppearanceNightOpening(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var shown = alternate with { ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..2], ShowChat = true, ChatPlaced = true };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        // shown long before, so the modules' own appear motion is over
        surface.Draw(renderer, shown, -3);
        surface.Draw(renderer, shown, 0.5);
        var opening = shown with { OpenAt = 1 };
        surface.Draw(renderer, opening, 1.25);
        var px = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        RequireAppearance(AppearanceEdgeNotch(px, false) && AppearanceEdgeNotch(px, true), "夜影 opening: the grid's red notch sits on both screen edges");
        RequireAppearance(Get(renderer, "_bracketScale") is 1f, "夜影 opening: the visor's brackets are not drawn");
        List<string> Order(OverlayVisorRenderer r) =>
            ((System.Collections.IEnumerable)typeof(OverlayVisorRenderer).GetMethod("NightLandingOrder", All)!.Invoke(r, null)!)
            .Cast<object>().Select(o => (string)o.GetType().GetField("Item1")!.GetValue(o)!).ToList();
        var order = Order(renderer);
        RequireAppearance(order.Count == 3 && order.SequenceEqual(order.OrderBy(id => renderer.Positions[id].Y)),
            "夜影 opening: the side modules land top to bottom");
        var (redraws, scrollRedraws) = (renderer.Redraws, renderer.ScrollRedraws);
        foreach (var at in new[] { 1.4, 1.6, 1.8, 1.95 }) surface.Draw(renderer, opening, at);
        RequireAppearance(renderer.Redraws == redraws && renderer.ScrollRedraws == scrollRedraws,
            "夜影 opening: the transition itself redraws no module (layers and live layers)");
        // the hand-over, with the rally band too: the opening's last frames and the closing's first frame are the settled frame
        var banded = shown with { ShowNotice = true };
        using (var band = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            surface.Draw(band, banded, -3);
            surface.Draw(band, banded, 0.5);
            var lastButOne = AppearanceFrame(surface, band, banded with { OpenAt = 1 }, 2.02);
            var last = AppearanceFrame(surface, band, banded with { OpenAt = 1 }, 2.035);
            var settled = AppearanceFrame(surface, band, banded, 2.5);
            RequireAppearance(lastButOne.AsSpan().SequenceEqual(settled) && last.AsSpan().SequenceEqual(settled),
                "夜影 opening: its last frames are the settled frame, band included (no jump at the hand-over)");
            RequireAppearance(AppearanceFrame(surface, band, banded with { CloseAt = 2.6 }, 2.6).AsSpan().SequenceEqual(settled),
                "夜影 closing: its first frame is the settled frame, band included");
            // the last side module hands over to the plain composition without a jump: just before and after its chain is done
            var lastLanding = 1 + OverlayVisorRenderer.BracketLock + 0.06 * (order.Count - 1);
            var before = AppearanceFrame(surface, band, banded with { OpenAt = 1 }, lastLanding + 0.455);
            var after = AppearanceFrame(surface, band, banded with { OpenAt = 1 }, lastLanding + 0.465);
            RequireAppearance(AppearanceAreaDiffShare(before, after, (0, 0, AppearanceWidth, AppearanceHeight)) < 0.002f,
                "夜影 opening: the last module's switch to the plain composition does not jump");
        }
        surface.Draw(renderer, shown, 2.9);
        using (var hidden = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            surface.Draw(hidden, shown with { ShowChat = false, ChatPlaced = true, OpenAt = 1 }, 1.26);
            var hiddenOrder = Order(hidden);
            RequireAppearance(!hiddenOrder.Contains("chat") && hiddenOrder.Count == 2, "夜影 opening: a placed but hidden module gets no landing");
        }
        RequireAppearance(!renderer.Animating(2.9) && !OverlayVisorRenderer.IntroBusy(1, double.PositiveInfinity, 2.9), "夜影 opening: nothing animates after it");
        CheckAppearanceNightLanding(surface, shown, order);
        surface.Draw(renderer, shown with { CloseAt = 3 }, 3.1);
        px = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        RequireAppearance(AppearanceEdgeNotch(px, false) && AppearanceEdgeNotch(px, true), "夜影 closing: the grid shows briefly");
        RequireAppearance(Get(renderer, "_bracketScale") is 1f, "夜影 closing: the visor's brackets are not drawn");
    }

    private static bool AppearanceAreaSame(byte[] a, byte[] b, (int X0, int Y0, int X1, int Y1) area)
    {
        for (var y = area.Y0; y < area.Y1; y++)
        for (var x = area.X0; x < area.X1; x++)
        {
            var i = (y * AppearanceWidth + x) * 4;
            if (a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] || a[i + 3] != b[i + 3]) return false;
        }
        return true;
    }

    /// <summary>The share of an area's pixels that differ between two frames.</summary>
    private static float AppearanceAreaDiffShare(byte[] a, byte[] b, (int X0, int Y0, int X1, int Y1) area)
    {
        int differ = 0, all = 0;
        for (var y = area.Y0; y < area.Y1; y++)
        for (var x = area.X0; x < area.X1; x++)
        {
            var i = (y * AppearanceWidth + x) * 4;
            all++;
            if (a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] || a[i + 3] != b[i + 3]) differ++;
        }
        return all == 0 ? 0 : (float)differ / all;
    }

    /// <summary>
    /// Each side module lands on its own beat (0.32 + 0.06 n s, top to bottom): 0.1 s after its landing its plate has not reached
    /// its inner part (only its own beam's red trail along the grid row may cross it: under three in ten pixels differ), 0.4 s after
    /// the plate covers it (over eight in ten differ). Checked against the same scene with only that module hidden (its place kept).
    /// </summary>
    private static void CheckAppearanceNightLanding(AppearanceSurface surface, OverlayVisorScene shown, List<string> order)
    {
        var g = OverlayVisorRenderer.Compact * shown.Style.SizeFactor;
        var scale = AppearanceHeight / 1080f;
        var k = scale * g;
        for (var i = 0; i < order.Count; i++)
        {
            var id = order[i];
            var without = id switch
            {
                "team" => shown with { ShowTeam = false },
                "events" => shown with { ShowEvents = false, EventsPlaced = true },
                _ => shown with { ShowChat = false, ChatPlaced = true },
            };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.Draw(renderer, shown, -3);
            surface.Draw(renderer, shown, 0.5);
            surface.Draw(empty, without, -3);
            surface.Draw(empty, without, 0.5);
            var layer = AppearanceLayer(renderer, id);
            var right = (bool)Get(layer, "Right")!;
            var left = (float)Get(layer, "ContentLeft")!;
            var width = (float)Get(layer, "ContentWidth")!;
            // the same 30-70 % band as before, measured on the plate: the members plate now ends at its last drawn row (D361)
            var high = (float)Get(layer, "PlateH")!;
            var pos = renderer.Positions[id];
            float x0 = pos.X * scale - OverlayVisorRenderer.Pad * k + left * k, top = pos.Y * scale - OverlayVisorRenderer.Pad * k;
            float edge = right ? x0 + width * k : x0, dir = right ? -1 : 1;
            float xa = edge + dir * 0.55f * width * k, xb = edge + dir * 0.75f * width * k;
            var area = (Math.Max(0, (int)MathF.Min(xa, xb)), Math.Max(0, (int)(top + (OverlayVisorRenderer.Pad + 0.3f * high) * k)),
                Math.Min(AppearanceWidth, (int)MathF.Max(xa, xb)), Math.Min(AppearanceHeight, (int)(top + (OverlayVisorRenderer.Pad + 0.7f * high) * k)));
            var land = 1 + OverlayVisorRenderer.BracketLock + 0.06 * i;
            // the rim side (10-35% in from the edge) and the inside (70-90%), between the rim, the brackets and the front line
            (int, int, int, int) Band(float from, float to)
            {
                float ba = edge + dir * from * width * k, bb = edge + dir * to * width * k;
                return (Math.Max(0, (int)MathF.Min(ba, bb)), area.Item2, Math.Min(AppearanceWidth, (int)MathF.Max(ba, bb)), area.Item4);
            }
            var rimSide = Band(0.10f, 0.35f);
            var inside = Band(0.70f, 0.90f);
            var waiting = AppearanceFrame(surface, renderer, shown with { OpenAt = 1 }, land - 0.02);
            var nothing = AppearanceFrame(surface, empty, without with { OpenAt = 1 }, land - 0.02);
            var waitingShare = AppearanceAreaDiffShare(waiting, nothing, rimSide);
            RequireAppearance(waitingShare < 0.3f, FormattableString.Invariant($"夜影 opening: {id} (landing {i + 1}) is not open just before its landing ({waitingShare:P0} differ)"));
            var half = AppearanceFrame(surface, renderer, shown with { OpenAt = 1 }, land + 0.17);
            nothing = AppearanceFrame(surface, empty, without with { OpenAt = 1 }, land + 0.17);
            var (rimShare, insideShare) = (AppearanceAreaDiffShare(half, nothing, rimSide), AppearanceAreaDiffShare(half, nothing, inside));
            RequireAppearance(rimShare > 0.8f && insideShare < 0.3f,
                FormattableString.Invariant($"夜影 opening: {id} (landing {i + 1}) is half open 0.17 s after its landing, from its rim ({rimShare:P0} / {insideShare:P0} differ)"));
            var early = AppearanceFrame(surface, renderer, shown with { OpenAt = 1 }, land + 0.1);
            var none = AppearanceFrame(surface, empty, without with { OpenAt = 1 }, land + 0.1);
            var earlyShare = AppearanceAreaDiffShare(early, none, area);
            RequireAppearance(area.Item3 - area.Item1 > 4 && earlyShare < 0.3f,
                FormattableString.Invariant($"夜影 opening: {id} (landing {i + 1}) has not opened 0.1 s after its landing ({earlyShare:P0} differ)"));
            var late = AppearanceFrame(surface, renderer, shown with { OpenAt = 1 }, land + 0.4);
            none = AppearanceFrame(surface, empty, without with { OpenAt = 1 }, land + 0.4);
            var lateShare = AppearanceAreaDiffShare(late, none, area);
            RequireAppearance(lateShare > 0.8f,
                FormattableString.Invariant($"夜影 opening: {id} (landing {i + 1}) has opened 0.4 s after its landing ({lateShare:P0} differ)"));
        }
    }

    private static byte[] AppearanceFrame(AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene look, double now)
    {
        surface.Draw(renderer, look, now);
        return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
    }

    /// <summary>
    /// The members module on its own: early in its chain the panel has opened only near its rim, so its inner part looks as if the
    /// module were absent; once the chain has run, it is there.
    /// </summary>
    private static void CheckAppearanceNightPanel(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var team = alternate with { ShowEvents = false, ShowChat = false, ShowNotice = false };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        using var empty = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, team, -3);
        surface.Draw(renderer, team, 0.5);
        var layer = AppearanceLayer(renderer, "team");
        var right = (bool)Get(layer, "Right")!;
        var g = OverlayVisorRenderer.Compact * team.Style.SizeFactor;
        var scale = AppearanceHeight / 1080f;
        var pos = renderer.Positions["team"];
        var box = renderer.Sizes["team"];
        var drawn = renderer.TeamWidth * g;
        var high = (float)Get(layer, "ContentH")! * g;
        float edge = right ? pos.X + box.W : pos.X, dir = right ? -1 : 1;
        (int X0, int Y0, int X1, int Y1) Band(float from, float to)
        {
            float xa = (edge + dir * from * drawn) * scale, xb = (edge + dir * to * drawn) * scale;
            return (Math.Max(0, (int)MathF.Min(xa, xb)), Math.Max(0, (int)((pos.Y + 0.3f * high) * scale)),
                Math.Min(AppearanceWidth, (int)MathF.Max(xa, xb)), Math.Min(AppearanceHeight, (int)((pos.Y + 0.7f * high) * scale)));
        }
        var inner = Band(0.55f, 0.75f);
        var rim = Band(0.02f, 0.12f);
        var (x0, y0, x1, y1) = inner;
        bool Same(byte[] a, byte[] b, (int X0, int Y0, int X1, int Y1)? area = null) => AppearanceAreaSame(a, b, area ?? inner);
        byte[] Frame(OverlayVisorRenderer r, OverlayVisorScene s, double now)
        {
            surface.Draw(r, s, now);
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        // one module lands at the lock (0.32 s); 0.12 s into its chain the panel is under a fifth open
        var early = Frame(renderer, team with { OpenAt = 1 }, 1.44);
        var none = Frame(empty, team with { ShowTeam = false, OpenAt = 1 }, 1.44);
        RequireAppearance(x1 - x0 > 4 && y1 - y0 > 4 && Same(early, none) && !Same(early, none, rim),
            "夜影 opening: the panel opens from its rim, shown by the rim and not yet inside");
        var open = Frame(renderer, team with { OpenAt = 1 }, 1.74);
        none = Frame(empty, team with { ShowTeam = false, OpenAt = 1 }, 1.74);
        RequireAppearance(!Same(open, none), "夜影 opening: the panel has opened by the end of its chain");
        var closing = Frame(renderer, team with { CloseAt = 3 }, 3.25);
        none = Frame(empty, team with { ShowTeam = false, CloseAt = 3 }, 3.25);
        RequireAppearance(Same(closing, none), "夜影 closing: the panel has folded back by 0.25 s");
    }

    /// <summary>
    /// The opening and closing as frame sequences at 60 fps (1440p): 夜影 with members, events, chat and the rally band, and the
    /// default visor with the rally band (todo 57 changes its frames where the band's live layer used to show).
    /// </summary>
    static partial void SaveAlternateTransitionFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop)
    {
        var alternate = AlternateAppearance(scene);
        if (OverlayVisorDraw.DescribeModule(alternate, "team", AppearanceTime) is null) return;
        var report = new List<string>();
        void Clip(string name, OverlayVisorScene look, bool closing)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            // the rally band came up long before, so its own entrance is over when the clip starts
            surface.Draw(renderer, look, 5);
            surface.Draw(renderer, look, 9.5);
            var redraws = renderer.Redraws;
            var timed = look with { OpenAt = closing ? double.NegativeInfinity : 10, CloseAt = closing ? 10 : double.PositiveInfinity };
            var times = new List<double>();
            var watch = new System.Diagnostics.Stopwatch();
            var count = closing ? 26 : 66;
            for (var n = 0; n < count; n++)
            {
                var now = 10 + n / 60.0;
                watch.Restart();
                surface.Draw(renderer, timed, now);
                times.Add(watch.Elapsed.TotalMilliseconds);
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"{name}-{n:000}.png"));
            }
            var during = renderer.Redraws - redraws;
            surface.Draw(renderer, timed, 12);
            times.Sort();
            report.Add(FormattableString.Invariant(
                $"{name}: frames {times.Count}, median {times[times.Count / 2]:F2} ms, p90 {times[(int)(times.Count * 0.9)]:F2} ms, module redraws during {during}, animating after {renderer.Animating(12)}"));
        }
        var full = scene with { ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..2], ShowChat = true, ChatPlaced = true, ShowNotice = true };
        Clip("night-open", AlternateAppearance(full), false);
        Clip("night-close", AlternateAppearance(full), true);
        Clip("default-open", full, false);
        Clip("default-close", full, true);
        File.WriteAllLines(Path.Combine(output, "report.txt"), report);
    }
}
