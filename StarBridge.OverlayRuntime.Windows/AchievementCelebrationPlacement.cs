namespace StarBridge.OverlayRuntime.Windows;

using System.Drawing;

internal readonly record struct AchievementCelebrationPlacement(Rectangle Bounds, Rectangle CardBounds, double Scale,
    bool Mirrored, bool AtTop)
{
    internal static (bool Mirrored, bool AtTop) Orientation(string position) => position switch
    {
        "topLeft" => (true, true),
        "topRight" => (false, true),
        "bottomLeft" => (true, false),
        "bottomRight" => (false, false),
        _ => throw new ArgumentOutOfRangeException(nameof(position))
    };

    internal static AchievementCelebrationPlacement ForWorkArea(Rectangle work, uint windowDpi, string position = "bottomRight")
    {
        var (mirrored, atTop) = Orientation(position);
        return ForWorkArea(work, windowDpi, mirrored, atTop);
    }

    internal static AchievementCelebrationPlacement ForWorkArea(Rectangle work, uint windowDpi, bool mirrored, bool atTop)
    {
        if (work.Width <= 0 || work.Height <= 0 || windowDpi == 0)
            throw new ArgumentException("An available work area and window DPI are required.");
        var scale = windowDpi / 96d;
        const double widthDip = AchievementCelebrationCard.CardWidth + AchievementCelebrationCard.Bleed;
        const double heightDip = AchievementCelebrationCard.CardHeight + AchievementCelebrationCard.Bleed;
        // Retain the whole composition even on a small work area at high scale.
        var fit = Math.Min(scale, Math.Min(work.Width / widthDip, work.Height / heightDip));
        var width = Math.Min(work.Width, (int)Math.Ceiling(widthDip * fit));
        var height = Math.Min(work.Height, (int)Math.Ceiling(heightDip * fit));
        var cardWidth = (int)Math.Ceiling(AchievementCelebrationCard.CardWidth * fit);
        var cardHeight = (int)Math.Ceiling(AchievementCelebrationCard.CardHeight * fit);
        Rectangle Anchor(int w, int h) => new(mirrored ? work.Left : work.Right - w, atTop ? work.Top : work.Bottom - h, w, h);
        return new(Anchor(width, height), Anchor(cardWidth, cardHeight), fit, mirrored, atTop);
    }

    internal bool ContainsCard(Point pointer)
    {
        if (!CardBounds.Contains(pointer)) return false;
        // Measure from the square (screen) edge, keeping the cut corners on the inward edge.
        var fromSide = Mirrored ? pointer.X + .5 - CardBounds.Left : CardBounds.Right - (pointer.X + .5);
        var x = AchievementCelebrationCard.CardWidth - fromSide / Scale;
        var y = (AtTop ? pointer.Y + .5 - CardBounds.Top : CardBounds.Bottom - (pointer.Y + .5)) / Scale;
        var fromLongEdge = Math.Min(y, AchievementCelebrationCard.CardHeight - y);
        return x >= 0 && fromLongEdge >= 0 &&
            x / AchievementCelebrationCard.CutWidth + fromLongEdge / AchievementCelebrationCard.CutHeight >= 1;
    }
}
