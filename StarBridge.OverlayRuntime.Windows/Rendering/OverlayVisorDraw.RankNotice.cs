using Vortice.DirectWrite;
using Vortice.Mathematics;

namespace StarBridge.Desktop;

/// <summary>
/// D1478 round 4 (default visor): the top-100 notice built from the notice's own parts (heading, the large body, the hint,
/// the outer pulse and the centre-out line with its running light), with the rank as the body. The celebration is the
/// notice's own high point, once. D1506 (user 「不用太花 不加背板 … 装饰走简约科技风」): no plate, text outlined, thin ticks and
/// corner marks; the place shows only in the colour (accent 11–100, gold 4–10, red top 3).
/// </summary>
internal sealed partial class OverlayVisorDraw
{
    internal const double RankPassGap = 0.55;
    internal static int RankTier(int place) => place <= 0 ? -1 : place <= 3 ? 2 : place <= 10 ? 1 : 0;
    // the appearances light their own parts after their entry (up to about 0.95 s), so the window covers that too
    // D1506 「不用太花」: one move for every place; the place shows only in the colour
    internal static double RankMotionEnd(int tier) => NoticeBeamStart + NoticeBeamTravel + 0.9;
    internal const float RankHalo = 0.6f;
    private static readonly Color4 RankGold = new(0.95f, 0.76f, 0.36f, 1), RankRed = new(1f, 0.36f, 0.33f, 1);

    private float RankTop(OverlayVisorScene s, double age)
    {
        const float cx = TopWidth / 2, ry = 60;
        var tier = RankTier(s.RankPlace);
        var color = tier == 2 ? RankRed : tier == 1 ? RankGold : st.Accent;
        p.Alpha = NoticeFade(age);
        p.Halo = RankHalo;
        Center(s.NoticeTitle, cx, ry, false, FontWeight.SemiBold, 14, color);
        // the number lights once in the band's colour as the notice's light crosses the middle
        var flash = 1 - MathF.Abs((float)(age - NoticeBeamStart - 0.05) / 0.18f);
        var half = RankMark(cx, ry + 14, s.RankPlace, s.NoticeBody, st.Dim, st.Ink, color, MathF.Max(0, flash));
        // three thin ticks either side of the rank, lit once the light has passed them
        var lit = Ease((age - 0.35) / 0.3);
        for (var i = 0; i < 3; i++)
        {
            var dx = half + 18 + i * 7;
            var a = lit * (1 - i * 0.22f);
            p.Fill(cx - dx - 1, ry + 36, 1.4f, 14, color, a * 0.9f);
            p.Fill(cx + dx, ry + 36, 1.4f, 14, color, a * 0.9f);
        }
        if (s.NoticeHint.Length > 0)
            NoticeField(1, cx, ry + 80, NoticePlateWidth, new(s.NoticeHint, false, FontWeight.Medium, 14, st.Dim));
        RankDecor(s.NoticeTitle, cx, ry, half, color, lit);
        NoticeLine(cx, ry + 104, color, age);
        p.Halo = 0;
        p.Alpha = 1;
        return 180;
    }

    // D1511 「默认再加点装饰线条吧」, board answer 「可以·多一点」: the default look's thin lines

    private void RankDecor(string title, float cx, float ry, float half, Color4 color, float lit)
    {
        if (lit <= 0) return;
        // thin rules either side of the heading, each ending in a small square
        var tw = p.Measure(title, false, FontWeight.SemiBold, 14) / 2;
        foreach (var side in new[] { -1f, 1f })
        {
            var from = cx + side * (tw + 14);
            var to = cx + side * (tw + 14 + 72);
            p.Line(from, ry + 10, to, ry + 10, color, 0.6f * lit, 1);
            p.Fill(MathF.Min(to, to + side * 3), ry + 9, 3, 3, color, 0.8f * lit);
        }
        // the four corners of the notice's area, small and open
        foreach (var side in new[] { -1f, 1f })
        {
            var x = cx + side * NoticeLineHalf;
            p.Line(x, ry - 8, x - side * 12, ry - 8, color, 0.7f * lit, 1.2f);
            p.Line(x, ry - 8, x, ry, color, 0.7f * lit, 1.2f);
            p.Line(x, ry + 104, x, ry + 96, color, 0.7f * lit, 1.2f);
        }
        // the rank's ticks run on as a fine rule, a short tab over the heading, a second short line under the main one,
        // and the area's sides drawn faintly
        foreach (var side in new[] { -1f, 1f })
        {
            var from = cx + side * (half + 18 + 3 * 7 + 8);
            var to = cx + side * 210;
            if (side * (to - from) > 0)
            {
                p.Line(from, ry + 43, to, ry + 43, color, 0.4f * lit, 1);
                p.Line(to, ry + 39, to, ry + 47, color, 0.55f * lit, 1);
            }
            var x = cx + side * NoticeLineHalf;
            p.Line(x, ry + 6, x, ry + 90, color, 0.18f * lit, 1);
        }
        p.Line(cx - 14, ry - 8, cx + 14, ry - 8, color, 0.85f * lit, 2);
        p.Line(cx - 90, ry + 110, cx + 90, ry + 110, color, 0.4f * lit, 1);
        p.Line(cx, ry + 104, cx, ry + 110, color, 0.6f * lit, 1);
    }

    /// <summary>The notice's body ("第 N 名", "Rank N") centred at cx: the number large and bright, the words around it smaller;
    /// returns its half width.</summary>
    internal float RankMark(float cx, float y, int place, string body, Color4 dim, Color4 ink, Color4 flashColor, float flash)
    {
        var digits = place.ToString(System.Globalization.CultureInfo.InvariantCulture);
        var at = body.IndexOf(digits, StringComparison.Ordinal);
        var (lead, tail) = at < 0 ? ("", "") : (body[..at].Trim(), body[(at + digits.Length)..].Trim());
        var before = new OverlayVisorRun(lead, false, FontWeight.SemiBold, 20, dim);
        var number = new OverlayVisorRun(digits, true, FontWeight.Bold, 54, ink);
        var after = new OverlayVisorRun(tail, false, FontWeight.SemiBold, 20, dim);
        // a word that is not there (English has none after the number) leaves no gap either
        float bw = lead.Length > 0 ? p.Width(before) + 8 : 0, nw = p.Width(number), aw = tail.Length > 0 ? 8 + p.Width(after) : 0;
        var total = bw + nw + aw;
        var x0 = cx - total / 2;
        if (lead.Length > 0) p.Draw(before, x0, y + 26);
        p.Draw(number, x0 + bw, y);
        if (tail.Length > 0) p.Draw(after, x0 + bw + nw + 8, y + 26);
        if (flash > 0)
        {
            var saved = p.Alpha;
            p.Alpha = saved * flash;
            p.Draw(number with { Color = flashColor }, x0 + bw, y);
            p.Alpha = saved;
        }
        return total / 2;
    }

    /// <summary>How brightly pass k lights at this age, for an appearance whose passes start at <paramref name="start"/>.</summary>
    internal static float RankPassFlash(double age, int k, double start) =>
        MathF.Max(0, 1 - MathF.Abs((float)(age - start - k * RankPassGap) / 0.18f));
}
