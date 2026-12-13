namespace StarBridge.OverlayRuntime.Windows;

internal sealed partial class AchievementCelebrationCard
{
    internal const double CutWidth = G1CelebrationCardAppearance.CutWidth,
        CutHeight = G1CelebrationCardAppearance.CutHeight;

    internal sealed record TextLayout(double Scale, double NameSize, double Top, double NameY, double MemoryY,
        double RarityY, double Bottom, double MemoryHeight);

    internal TextLayout MeasureText(double scale) => _appearance.MeasureText(scale);

    internal void PrepareGlass(double scale)
    {
        if (_appearance.Prepare(scale)) InvalidateVisual();
    }
}
