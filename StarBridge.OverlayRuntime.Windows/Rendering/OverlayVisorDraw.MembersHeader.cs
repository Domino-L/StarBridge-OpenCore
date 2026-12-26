using System.Numerics;
using Vortice.DirectWrite;

namespace StarBridge.Desktop;

internal sealed partial class OverlayVisorDraw
{
    internal readonly record struct MembersHeader(
        OverlayVisorRun Count, float CountWidth, OverlayVisorRun Server, float ServerWidth,
        OverlayVisorRun[] Counts, float CountsWidth, OverlayVisorRun Status, float StatusWidth, float SourceWidth = 0)
    {
        // An everyday source name (up to about six CJK characters) never scrolls; a longer one scrolls in place and
        // never widens the panel past this allowance (D1487: "来源名可能长 这个不应该导致面板变宽 放不下就滚动").
        public const float SourceAllowance = 80;
        public float ServerSpace => ServerWidth > 0 ? TitleGap + ServerWidth : 0;
        public float StatusSpace => StatusWidth > 0 ? TitleGap + StatusWidth : 0;
        public float MinimumWidth => MathF.Max(MathF.Min(SourceWidth, SourceAllowance) + CountWidth + ServerSpace, CountsWidth + StatusSpace);
    }

    // Measure exactly the runs we draw. Only the source takes leftover space and scrolls.
    internal MembersHeader MeasureMembersHeader(OverlayVisorScene s)
    {
        var count = TitleRun(s.TeamCount.Length == 0 ? "" : " · " + s.TeamCount);
        var server = new OverlayVisorRun(s.YouAt, false, FontWeight.Medium, 12, st.Dim);
        var counts = Chrome?.ReplaceMemberCounts == true ? [] : Counts(s);
        var status = s.QuantumText.Length > 0
            ? new OverlayVisorRun("◆ " + s.QuantumText, false, FontWeight.Medium, 13, st.Accent)
            : new OverlayVisorRun(string.IsNullOrWhiteSpace(s.TelemetryHint) ? "" : "◇ " + s.TelemetryHint,
                false, FontWeight.Medium, 13, st.Dim);
        return new(count, p.Width(count), server, p.Width(server), counts, counts.Sum(p.Width), status, p.Width(status), p.Width(TitleRun(s.TeamTitle)));
    }

    private void DrawMembersHeader(OverlayVisorScene s)
    {
        var h = MeasureMembersHeader(s);
        var title = TitleRun(s.TeamTitle);
        var nameWidth = MathF.Min(p.Width(title), MathF.Max(0, width - h.ServerSpace - h.CountWidth));
        if (nameWidth > 0) Field(10, right ? h.CountWidth : 0, 0, nameWidth, title);
        if (h.CountWidth > 0) p.Draw(h.Count, right ? width - h.CountWidth : nameWidth, 0);
        if (h.ServerWidth > 0) p.Draw(h.Server, At(width - h.ServerWidth, h.ServerWidth), 0);

        const float y = 20;
        var room = MathF.Max(0, width - h.StatusSpace);
        if (h.Counts.Length > 0 && room > 0)
        {
            if (s.MembersLocalReason.Length > 0) Field(12, 0, y, room, h.Counts[0]);
            else if (h.CountsWidth <= room) Seq(0, y, h.Counts);
            else
            {
                // A manually capped panel may be narrower than the localized counters plus status.
                // Keep the status at its normal size and fit the counters against the screen edge.
                var original = p.Dc.Transform;
                var anchor = new Vector2(right ? width : 0, y);
                p.Dc.Transform = Matrix3x2.CreateScale(room / h.CountsWidth, 1, anchor) * original;
                try { Seq(0, y, h.Counts); }
                finally { p.Dc.Transform = original; }
            }
        }
        if (h.StatusWidth > 0) p.Draw(h.Status, At(width - h.StatusWidth, h.StatusWidth), y);

        const float ruleY = TeamHeader - 7;
        Rule(ruleY);
        if (s.QuantumText.Length > 0 && s.Quantum?.LineProgress is double progress && progress > 0)
        {
            var span = width * (float)progress;
            var x = At(0, span);
            p.Line(x, ruleY + 0.6f, x + span, ruleY + 0.6f, st.Accent, SharedParts, 1.2f);
        }
    }
}
