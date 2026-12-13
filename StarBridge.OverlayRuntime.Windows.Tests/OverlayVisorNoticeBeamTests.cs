using System.IO;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// The default visor's top notice (rally and fleet notice) as it appears: frame sequences at 60 fps (1440p) for review,
/// and the checks that its motion settles.
/// </summary>
internal static partial class OverlayVisorTests
{
    /// <summary>Usage: --visor-notice-frames &lt;out&gt; [backdrop].</summary>
    internal static void NoticeBeamPictures(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var band = AppearanceBandScene(AppearanceFixture());
        var report = new List<string>();
        void Clip(string name, OverlayVisorScene shown, double seconds)
        {
            var clock = new AppearanceClock();
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock, Only = "top" };
            var off = shown with { ShowNotice = false };
            surface.Draw(renderer, off, 5);
            surface.Draw(renderer, off, 9.5);
            var busy = 0;
            var count = (int)Math.Round(seconds * 60);
            for (var n = 0; n < count; n++)
            {
                var t = n / 60.0;
                if (n > 0) clock.Now += TimeSpan.FromSeconds(1.0 / 60);
                surface.Draw(renderer, shown, 10 + t);
                if (renderer.Animating(10 + t)) busy++;
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"{name}-{n:000}.png"));
            }
            report.Add(FormattableString.Invariant($"{name}: frames {count}, busy {busy}, animating after {renderer.Animating(10 + seconds + 1)}"));
        }
        Clip("rally", band, 2.6);
        Clip("fleet", band with { NoticeIsRally = false, NoticeTitle = "舰队通知", NoticeBody = "周六晚八点舰队行动", NoticeTimer = "", NoticeHint = "" }, 2.6);
        File.WriteAllLines(Path.Combine(output, "report.txt"), report);
        Console.WriteLine("PASS|visor-notice-frames|" + string.Join(" | ", report));
    }

    /// <summary>
    /// The default notice's line (user 11-24 中心展开): the light runs while the line grows, then everything is still and the
    /// settled line stays as drawn; nothing parks at an end.
    /// </summary>
    private static void CheckDefaultNoticeLine(AppearanceSurface surface, OverlayVisorScene scene)
    {
        var band = AppearanceBandScene(scene);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "top" };
        surface.Draw(renderer, band with { ShowNotice = false }, 1);
        surface.Draw(renderer, band, 2);
        var running = AppearanceFrame(surface, renderer, band, 2.6);
        RequireAppearance(renderer.Animating(2.6), "default notice: the light is still running at 0.6 s");
        var settled = AppearanceFrame(surface, renderer, band, 2 + OverlayVisorDraw.NoticeBeamStart + OverlayVisorDraw.NoticeBeamTravel + 0.02);
        RequireAppearance(!renderer.Animating(2 + OverlayVisorDraw.NoticeBeamStart + OverlayVisorDraw.NoticeBeamTravel + 0.02),
            "default notice: still once the light has reached both ends (about 1.2 s)");
        var later = AppearanceFrame(surface, renderer, band, 6);
        RequireAppearance(settled.AsSpan().SequenceEqual(later) && !running.AsSpan().SequenceEqual(settled),
            "default notice: the settled line is what stays; the running light was visible before it");

        // After the box pulse (0.8 s) only the two lights differ from the settled frame: they mirror each other about
        // the middle, stay on the line (a thin band) and dim as they go.
        var (mid, late) = (Lights(AppearanceFrame(surface, renderer, band, 2.9), settled),
            Lights(AppearanceFrame(surface, renderer, band, 3.05), settled));
        RequireAppearance(late.Total > 0 && mid.Total > late.Total * 2,
            FormattableString.Invariant($"default notice: the lights dim as they run and are still there at 1.05 s ({mid.Total} then {late.Total})"));
        // the outer edge is already near the line's end, so compare where the light's energy sits, not its extent
        RequireAppearance(late.Spread > mid.Spread + 1,
            FormattableString.Invariant($"default notice: the lights move outward (mean distance from the middle {mid.Spread:F1} then {late.Spread:F1})"));
        RequireAppearance(Math.Abs(mid.Left - mid.Right) <= 0.15 * Math.Max(mid.Left, mid.Right) &&
            Math.Abs(mid.Centre - (mid.MinX + mid.MaxX) / 2.0) <= 2,
            FormattableString.Invariant($"default notice: one light each way, mirrored (left {mid.Left}, right {mid.Right})"));
        RequireAppearance(mid.MaxY - mid.MinY <= 12,
            FormattableString.Invariant($"default notice: the lights stay on the line (rows {mid.MinY}..{mid.MaxY})"));
        RequireAppearance(!OverlayVisorDraw.TopAnimating(-0.01) && OverlayVisorDraw.TopAnimating(0) &&
            OverlayVisorDraw.TopAnimating(OverlayVisorDraw.NoticeBeamStart + OverlayVisorDraw.NoticeBeamTravel - 0.01) &&
            !OverlayVisorDraw.TopAnimating(OverlayVisorDraw.NoticeBeamStart + OverlayVisorDraw.NoticeBeamTravel) &&
            OverlayVisorDraw.NoticeBeamStart + OverlayVisorDraw.NoticeBeamTravel < 1.3,
            "default notice: motion runs from the first frame and ends before 1.3 s");
    }

    private readonly record struct LightSpread(long Total, long Left, long Right, double Centre, int MinX, int MaxX, int MinY, int MaxY, double Spread = 0);

    /// <summary>Where <paramref name="frame"/> differs from <paramref name="settled"/> (sum of channel differences).</summary>
    private static LightSpread Lights(byte[] frame, byte[] settled)
    {
        long total = 0;
        double weighted = 0;
        int minX = int.MaxValue, maxX = -1, minY = int.MaxValue, maxY = -1;
        var columns = new long[AppearanceWidth];
        for (var i = 0; i + 3 < frame.Length && i + 3 < settled.Length; i += 4)
        {
            var d = Math.Abs(frame[i] - settled[i]) + Math.Abs(frame[i + 1] - settled[i + 1]) +
                Math.Abs(frame[i + 2] - settled[i + 2]) + Math.Abs(frame[i + 3] - settled[i + 3]);
            if (d < 6) continue;
            var x = i / 4 % AppearanceWidth;
            var y = i / 4 / AppearanceWidth;
            total += d;
            weighted += (double)d * x;
            columns[x] += d;
            (minX, maxX, minY, maxY) = (Math.Min(minX, x), Math.Max(maxX, x), Math.Min(minY, y), Math.Max(maxY, y));
        }
        if (total == 0) return new LightSpread(0, 0, 0, 0, 0, 0, 0, 0);
        var centre = weighted / total;
        long left = 0, right = 0;
        double spread = 0;
        for (var x = 0; x < columns.Length; x++)
        {
            if (x < centre) left += columns[x]; else right += columns[x];
            spread += columns[x] * Math.Abs(x - centre);
        }
        return new LightSpread(total, left, right, centre, minX, maxX, minY, maxY, spread / total);
    }
}
