namespace StarBridge.OverlayRuntime.Windows;

using System.Windows.Media;

internal sealed partial class AchievementCelebrationCard
{
    internal void Advance(double elapsed, int remaining)
    {
        if (_appearance.Advance(elapsed, remaining)) InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        if (!_appearance.HasFrameToDraw) return;
        if (!_appearance.IsPrepared) PrepareGlass(VisualTreeHelper.GetDpi(this).PixelsPerDip);
        _appearance.DrawFrame(dc);
    }
}
