using System.IO;

namespace StarBridge.Desktop.Tests;

// D1478 round 4 (board preview only): the top-100 notice carried by each visor appearance's own top slot,
// so it is drawn by that appearance's band code. Usage: --rank-notice-band <out> <backdrop>.
internal static partial class OverlayVisorTests
{
    internal static void RankNoticeBandPictures(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var looks = new List<(string Name, OverlayVisorAppearance Look)> { ("default", OverlayVisorAppearance.Default) };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        looks.Add(("nightshade", OverlayVisorAppearance.Alternate));
        looks.Add(("verdict", OverlayVisorAppearance.Alternate2));
        looks.Add(("nightfall", OverlayVisorAppearance.Alternate3));
#endif
        var report = new List<string>();
        foreach (var (name, look) in looks)
            foreach (var place in new[] { 37, 8, 2 })
            {
                var fixture = AppearanceFixture();
                var band = AppearanceBandScene(fixture) with
                {
                    Style = fixture.Style with { Appearance = look },
                    NoticeIsRally = look != OverlayVisorAppearance.Default,
                    RankPlace = place,
                    NoticeTitle = "进入排行榜前 100 · 打击群·闪击",
                    NoticeBody = $"第 {place} 名",
                    NoticeTimer = "",
                    NoticeHint = "用时 18 分 42 秒",
                };
                var clip = $"{name}-{place}";
                var dir = Path.Combine(output, clip);
                Directory.CreateDirectory(dir);
                var clock = new AppearanceClock();
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock, Only = "top" };
                var off = band with { ShowNotice = false };
                surface.Draw(renderer, off, 5);
                surface.Draw(renderer, off, 9.5);
                const int fps = 30;
                var count = (int)Math.Round(3.2 * fps);
                for (var n = 0; n < count; n++)
                {
                    if (n > 0) clock.Now += TimeSpan.FromSeconds(1.0 / fps);
                    surface.Draw(renderer, band, 10 + n / (double)fps);
                    Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(dir, $"f{n:000}.png"));
                }
                report.Add($"{clip}: {count} frames, animating after {renderer.Animating(10 + 4.5)}");
            }
        // D1506 排法一: a settled rally, the rank cutting in, the same rally back in place (one renderer, real sequence)
        foreach (var (name, look) in looks)
        {
            var fixture = AppearanceFixture();
            var rally = AppearanceBandScene(fixture) with
            {
                Style = fixture.Style with { Appearance = look }, NoticeIsRally = true, RankPlace = 0,
                NoticeTitle = "主舰队召集", NoticeBody = "今晚八点奥里森集合", NoticeTimer = "剩余 12 分钟", NoticeHint = "",
            };
            var rank = rally with
            {
                RankPlace = 8, NoticeTitle = "进入排行榜前 100 · 打击群·闪击", NoticeBody = "第 8 名", NoticeTimer = "", NoticeHint = "用时 18 分 42 秒",
            };
            var dir = Path.Combine(output, $"cutin-{name}");
            Directory.CreateDirectory(dir);
            var clock = new AppearanceClock();
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock, Only = "top" };
            double t = 5;
            var frame = 0;
            void Run(OverlayVisorScene scene, double seconds, bool save)
            {
                var until = t + seconds;
                for (; t < until; t += 1.0 / 30)
                {
                    clock.Now += TimeSpan.FromSeconds(1.0 / 30);
                    surface.Draw(renderer, scene, t);
                    if (save) Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(dir, $"f{frame++:000}.png"));
                }
            }
            Run(rally with { ShowNotice = false }, 1, false);
            Run(rally, 7, false);
            Run(rally, 1, true);
            Run(rank, 3.4, true);
            Run(rally, 1.5, true);
            report.Add($"cutin-{name}: {frame} frames, animating after {renderer.Animating(t)}");
        }
        File.WriteAllLines(Path.Combine(output, "report.txt"), report);
        Console.WriteLine("PASS|rank-notice-band|" + string.Join(" | ", report));
    }
}
