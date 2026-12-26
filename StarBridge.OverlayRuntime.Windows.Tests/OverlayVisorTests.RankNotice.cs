namespace StarBridge.Desktop.Tests;

// D1478 round 4: the top-100 notice moves only while its passes run; afterwards the band is still and nothing redraws
// (合并线 12-18: hidden or settled, CPU close to zero).
internal static partial class OverlayVisorTests
{
    internal static void RunRankNotice()
    {
        using var surface = new AppearanceSurface();
        var looks = new List<OverlayVisorAppearance> { OverlayVisorAppearance.Default };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        looks.AddRange([OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2, OverlayVisorAppearance.Alternate3]);
#endif
        foreach (var look in looks)
            foreach (var place in new[] { 37, 8, 2 })
            {
                var fixture = AppearanceFixture();
                var band = AppearanceBandScene(fixture) with
                {
                    // The fixture takes the PC's own animation setting; a server has it off.
                    ModuleMotion = true,
                    Style = fixture.Style with { Appearance = look },
                    NoticeIsRally = look != OverlayVisorAppearance.Default, RankPlace = place,
                    NoticeTitle = "进入排行榜前 100 · 打击群·闪击", NoticeBody = $"第 {place} 名", NoticeTimer = "", NoticeHint = "用时 18 分 42 秒",
                };
                var tag = $"{look} place={place}";
                var clock = new AppearanceClock();
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock, Only = "top" };
                surface.Draw(renderer, band with { ShowNotice = false }, 5);
                var end = OverlayVisorDraw.RankMotionEnd(OverlayVisorDraw.RankTier(place));
                var movedDuringPasses = false;
                for (var n = 0; n <= (int)Math.Ceiling((end + 0.5) * 30); n++)
                {
                    var t = 10 + n / 30.0;
                    if (n > 0) clock.Now += TimeSpan.FromSeconds(1.0 / 30);
                    surface.Draw(renderer, band, t);
                    if (t - 10 > 0.3 && t - 10 < end && renderer.Animating(t)) movedDuringPasses = true;
                }
                RequireAppearance(movedDuringPasses, tag + ": the notice moves while its passes run");
                var settledAt = 10 + end + 0.6;
                RequireAppearance(!renderer.Animating(settledAt), tag + ": still once the last pass has run");
                surface.Draw(renderer, band, settledAt);
                var redraws = renderer.Redraws;
                for (var n = 1; n <= 30; n++) surface.Draw(renderer, band, settledAt + n / 30.0);
                RequireAppearance(renderer.Redraws == redraws, tag + $": no redraws after the passes ({renderer.Redraws - redraws} more)");
            }
        Console.WriteLine($"PASS visor rank notice: {looks.Count} looks x 3 places move only while their passes run");
    }

    /// <summary>
    /// D1506 「可以·排法一」: a top-100 notice cuts in front of a settled rally; when the same rally comes back it is back in
    /// place at once (no entrance or content change played again), drawn exactly as before.
    /// </summary>
    internal static void RunRankCutIn()
    {
        using var surface = new AppearanceSurface();
        var looks = new List<OverlayVisorAppearance> { OverlayVisorAppearance.Default };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        looks.AddRange([OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2, OverlayVisorAppearance.Alternate3]);
#endif
        foreach (var look in looks)
        {
            var fixture = AppearanceFixture();
            var rally = AppearanceBandScene(fixture) with
            {
                Style = fixture.Style with { Appearance = look }, ModuleMotion = true, NoticeIsRally = true, RankPlace = 0,
                NoticeTitle = "主舰队召集", NoticeBody = "今晚八点奥里森集合", NoticeTimer = "剩余 12 分钟", NoticeHint = "",
            };
            var rank = rally with
            {
                RankPlace = 8, NoticeTitle = "进入排行榜前 100 · 打击群·闪击", NoticeBody = "第 8 名", NoticeTimer = "", NoticeHint = "用时 18 分 42 秒",
            };
            var clock = new AppearanceClock();
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock, Only = "top" };
            double t = 5;
            void Run(OverlayVisorScene scene, double seconds)
            {
                var until = t + seconds;
                for (; t < until; t += 1.0 / 30)
                {
                    clock.Now += TimeSpan.FromSeconds(1.0 / 30);
                    surface.Draw(renderer, scene, t);
                }
            }
            Run(rally with { ShowNotice = false }, 1);
            Run(rally, 8);
            RequireAppearance(!renderer.Animating(t), $"{look}: the rally has settled before the rank cuts in");
            var before = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
            Run(rank, OverlayVisorDraw.RankMotionEnd(1) + 1.5);
            RequireAppearance(!renderer.Animating(t), $"{look}: the rank notice has settled");
            clock.Now += TimeSpan.FromSeconds(1.0 / 30); t += 1.0 / 30;
            surface.Draw(renderer, rally, t);
            RequireAppearance(!renderer.Animating(t + 0.001), $"{look}: the rally comes back without playing its entrance again");
            var after = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
            var diff = 0;
            for (var i = 0; i < before.Length; i++) diff = Math.Max(diff, Math.Abs(before[i] - after[i]));
            RequireAppearance(diff <= 2, $"{look}: the rally is back exactly as it was (largest channel difference {diff})");
        }
        Console.WriteLine($"PASS visor rank cut-in: {looks.Count} looks, the rally steps aside and comes back in place");
    }
}
