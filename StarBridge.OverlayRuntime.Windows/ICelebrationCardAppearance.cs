namespace StarBridge.OverlayRuntime.Windows;

using System.Windows.Media;
using StarBridge.Core.Achievements;
using Color = System.Windows.Media.Color;
using TextLayout = AchievementCelebrationCard.TextLayout;

internal sealed record CelebrationCardContent(bool Light, bool Reduced, bool English, bool Traditional,
    string Name, string Memory, string RarityLine, ImageSource? Earned, ImageSource? Locked,
    int SummaryCount, Func<int, string> SummaryName, AchievementQuality? Quality, int? CitizenPoints,
    CelebrationProgress? Progress = null, bool Mirrored = false);

/// D503: a sub-goal step of an unfinished achievement (e.g. 巡礼斯坦顿 1 / 4).
internal sealed record CelebrationProgress(int Done, int Total);

internal sealed record CelebrationCardPalette(Color Main, Color Secondary, Color Seam,
    double SeamAlpha, double EdgeAlpha, double EtchAlpha);

internal interface ICelebrationCardAppearance
{
    string Id { get; }
    double EntryMilliseconds { get; }
    double HoldDurationMilliseconds { get; }
    double ExitMilliseconds { get; }

    CelebrationCardPalette CreatePalette(bool light, int tier);
    TextLayout MeasureText(double scale);
    void DrawBackgroundAndBorder(DrawingContext dc);
    void DrawText(DrawingContext dc, TextLayout text, CelebrationCardPalette palette, bool lit);
    int SummaryCountAt(double elapsed);

    bool IsPrepared { get; }
    bool Prepare(double scale);
    // Reports whether WPF needs a new drawing for this frame.
    bool Advance(double elapsed, int remaining);
    bool HasFrameToDraw { get; }
    void DrawFrame(DrawingContext dc);
}
