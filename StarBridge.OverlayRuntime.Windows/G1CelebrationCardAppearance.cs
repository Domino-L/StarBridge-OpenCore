namespace StarBridge.OverlayRuntime.Windows;

using System.Globalization;
using StarBridge.Core.Achievements;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Brush = System.Windows.Media.Brush;
using Brushes = System.Windows.Media.Brushes;
using Color = System.Windows.Media.Color;
using FontFamily = System.Windows.Media.FontFamily;
using Pen = System.Windows.Media.Pen;
using Point = System.Windows.Point;
using static AchievementCelebrationCard;

internal sealed class G1CelebrationCardAppearance : ICelebrationCardAppearance
{
    internal const string AppearanceId = "g1";
    internal const double HoldMilliseconds = 4500, ExitDuration = 300;

    private readonly CelebrationCardContent _content;
    private readonly CelebrationCardPalette _palette;
    private readonly int _visualTier;

    internal G1CelebrationCardAppearance(CelebrationCardContent content)
    {
        _content = content;
        _visualTier = content.Progress is null ? (int?)content.Quality ?? 0 : -1;
        _palette = CreatePalette(content.Light, _visualTier);
        // Red shares every animation phase and effect with gold.
        if (_visualTier == (int)AchievementQuality.Red) _visualTier = (int)AchievementQuality.Gold;
    }

    internal CelebrationCardPalette Palette => _palette;
    private double RaritySize => _content.Quality is null ? 10.5 : 9.5;
    internal string? CitizenPointsLabel => _content.CitizenPoints is { } points
        ? "+" + points.ToString(CultureInfo.InvariantCulture) + " " +
            (_content.English ? "Citizen Points" : _content.Traditional ? "公民點數" : "公民点数")
        : null;
    internal Rect ArtworkBounds => _content.CitizenPoints.HasValue ? ArtAboveBadge : Art;
    internal Rect CitizenPointsBounds => _content.CitizenPoints.HasValue ? Badge : Rect.Empty;
    internal Rect EngravingBounds => new(TextX - 3, 0, TextWidth + 6, CardHeight);

    // Left corners: the whole card is reflected. Under that reflection a second
    // one about its own centre keeps words, artwork and the brand mark upright.
    private bool Mirrored => _content.Mirrored;
    private void Upright(DrawingContext dc, double centre) =>
        dc.PushTransform(Mirrored ? new ScaleTransform(-1, 1, centre, 0) : Transform.Identity);

    public string Id => AppearanceId;
    public double EntryMilliseconds => _content.Reduced ? 0 : _visualTier switch { 2 => 1100, 1 => 820, _ => 760 };
    public double HoldDurationMilliseconds => HoldMilliseconds;
    public double ExitMilliseconds => _content.Reduced ? 0 : ExitDuration;

    private double LifetimeMilliseconds => EntryMilliseconds + HoldDurationMilliseconds + ExitMilliseconds;

    internal const double CutWidth = 22, CutHeight = 12;
    private const double ArtSize = 80;
    // The points pill is wider than the card image, so those cards start their words 2 px later.
    private double TextX => _content.CitizenPoints.HasValue ? 116 : 114;
    private double TextWidth => CardWidth - TextX - 18;
    private const double RefractionRun = CardHeight * CutWidth / CutHeight;
    private static readonly Rect Plate = new(0, 0, CardWidth, CardHeight);
    private static readonly Rect Art = new(18, 14, ArtSize, ArtSize);
    // The points pill and the card image share one left edge (the same x as a card without points).
    private static readonly Rect ArtAboveBadge = new(18, 10, 68, 68);
    private static readonly Rect Badge = new(18, 85, 94, 16);
    private const double BadgeTextInset = 16, BadgeEndPadding = 4;
    private static readonly Rect Etch = new(CardWidth + 20 - 188, (CardHeight - 188) / 2, 188, 188);
    private static readonly Geometry Outline = Polygon(new(CutWidth, 0), new(CardWidth, 0),
        new(CardWidth, CardHeight), new(CutWidth, CardHeight), new(0, CardHeight - CutHeight), new(0, CutHeight));
    private static readonly Lazy<ImageSource?> DarkMark = new(() => Load("startup_meteor_mark.png", "Brand"));
    private static readonly Lazy<ImageSource?> LightMark = new(() => Load("notification_mark_light.png", "Brand"));
    private static readonly Lazy<ImageSource?> Star = new(() => Load("startup_meteor_star.png", "Brand"));

    public CelebrationCardPalette CreatePalette(bool light, int tier) => (light, tier) switch
    {
        // D503: in-progress steps are a cool grey, distinct from every quality colour.
        (true, -1) => new(Hex(0x6E7A84), Hex(0x9AA6AF), Hex(0x6E7A84), .45, .35, .06),
        (false, -1) => new(Hex(0xA9B4BC), Hex(0xD7DEE3), Hex(0x76828C), .45, .35, .06),
        (true, (int)AchievementQuality.Red) => new(Hex(0xA3124A), Hex(0xD32A20), Hex(0x5F1F99), .95, .85, .22),
        (false, (int)AchievementQuality.Red) => new(Hex(0xC2185B), Hex(0xFF3B30), Hex(0x7B2CBF), .95, .85, .22),
        (true, 2) => new(Hex(0xA8740A), Hex(0xD9A23A), Hex(0xA8740A), .95, .85, .22),
        (true, 1) => new(Hex(0x1580B0), Hex(0x2F6BFF), Hex(0x1580B0), .80, .65, .16),
        (true, _) => new(Hex(0x5E7888), Hex(0x1580B0), Hex(0x1580B0), .55, .40, .08),
        (false, 2) => new(Hex(0xF2C35B), Hex(0xFFE3A1), Hex(0xF2C35B), .95, .85, .22),
        (false, 1) => new(Hex(0x54C7EA), Hex(0x2F7BFF), Hex(0x54C7EA), .80, .65, .16),
        _ => new(Hex(0xB9CCD8), Hex(0x54C7EA), Hex(0x5E7888), .55, .40, .08)
    };

    private sealed record GlassCache(double Scale, BitmapSource Unlit, BitmapSource Lit, BitmapSource? Glow,
        Dictionary<int, (DrawingGroup Unlit, DrawingGroup Lit, DrawingGroup? Glow)> SummaryNames);
    private GlassCache? _glass;
    private TextLayout? _stepLayout;
    private double _elapsed;
    private bool _hasFrame;
    private int _remaining;
    private DrawingGroup? _queueLabel;
    private ImageSource? Mark => _content.Light ? LightMark.Value : DarkMark.Value;
    private double LightStrength => _content.Light ? .55 : 1;
    private bool IsStill(double ms) => ms < LifetimeMilliseconds &&
        (_content.Reduced || ms >= EntryMilliseconds && ms <= EntryMilliseconds + HoldMilliseconds);

    public bool Advance(double elapsed, int remaining)
    {
        var oldElapsed = _elapsed;
        // A queue change during the hold must not cause a repaint. Keep the
        // count visible at the end of the entrance until the card is dismissed.
        var queueChanged = (!_hasFrame || !_content.Reduced && oldElapsed < EntryMilliseconds) && _remaining != remaining;
        if (queueChanged)
        {
            _remaining = remaining;
            _queueLabel = null;
        }
        _hasFrame = true;
        _elapsed = elapsed;
        return queueChanged || elapsed != oldElapsed && !(IsStill(elapsed) && IsStill(oldElapsed));
    }

    public bool IsPrepared => _glass is not null;

    // Called while the HWND is hidden and whenever its target scale changes.
    // The animation composites two complementary clips of opaque-or-translucent
    // pixels in the caches. Neither clip paints over the other.
    public bool Prepare(double scale)
    {
        if (_glass?.Scale == scale) return false;
        var layout = MeasureText(scale);
        var names = new Dictionary<int, (DrawingGroup, DrawingGroup, DrawingGroup?)>();
        if (_content.SummaryCount > 0)
        {
            foreach (var count in Enumerable.Range(0, 21).Select(step => SummaryCountAt(420 + step * 17)).Distinct())
            {
                var name = _content.SummaryName(count);
                names[count] = (
                    Drawing(dc => DrawName(dc, layout, false, name)),
                    Drawing(dc => DrawName(dc, layout, true, name)),
                    _content.Reduced ? null : Drawing(dc => DrawNameGlow(dc, layout, name)));
            }
        }
        if (!_content.Reduced && _visualTier == 2) _ = Star.Value;
        _glass = new(scale, Bake(scale, dc => DrawGlass(dc, layout, _palette, false)),
            Bake(scale, dc => DrawGlass(dc, layout, _palette, true)),
            _content.Reduced ? null : Bake(scale, dc => DrawEngravingGlow(dc, layout)), names);
        _queueLabel = null;
        return true;
    }

    private void DrawGlass(DrawingContext dc, TextLayout text, CelebrationCardPalette palette, bool lit)
    {
        dc.PushClip(Outline);
        DrawBackgroundAndBorder(dc);
        var etchTint = _content.Light ? Hex(0x203344) : !lit || _visualTier == 0 ? Colors.White : palette.Main;
        DrawEtch(dc, etchTint, lit ? palette.EtchAlpha : .05, shadow: true);
        DrawArtwork(dc, palette, lit);
        if (CitizenPointsLabel is { } points) DrawCitizenPoints(dc, text.Scale, palette, lit, points);
        DrawText(dc, text, palette, lit);
        dc.Pop();
    }

    public void DrawBackgroundAndBorder(DrawingContext dc)
    {
        var white = Colors.White;
        var black = Colors.Black;
        var opacity = _content.Light ? .95 : .93;
        dc.DrawRectangle(Gradient(Hex(_content.Light ? 0xF4F7FA : 0x0E151C), opacity,
            Hex(_content.Light ? 0xE4EBF0 : 0x06090D), opacity, vertical: true), null, Plate);
        Line(dc, white, _content.Light ? .85 : .16, 1, CutWidth, .5, CardWidth, .5);
        dc.DrawRectangle(Gradient(black, _content.Light ? .14 : .32, black, 0, vertical: true), null, new(0, 1, CardWidth, 4));
        Line(dc, white, _content.Light ? .54 : .045, 1, CutWidth + 3, 4.5, CardWidth, 4.5);
        Line(dc, white, _content.Light ? .50 : .06, 1, CutWidth, CardHeight - 2.5, CardWidth, CardHeight - 2.5);
        Line(dc, black, _content.Light ? .15 : .60, 1, CutWidth, CardHeight - .5, CardWidth, CardHeight - .5);
        dc.DrawRectangle(Gradient(white, 0, white, _content.Light ? .62 : .07), null, new(CardWidth - 26, 0, 26, CardHeight));
        dc.DrawGeometry(Brush(white, _content.Light ? .34 : .025), null,
            Polygon(new(314, 0), new(350, 0), new(350 - RefractionRun, CardHeight), new(314 - RefractionRun, CardHeight)));
    }

    public void DrawText(DrawingContext dc, TextLayout text, CelebrationCardPalette palette, bool lit)
    {
        var title = _content.Progress is not null
            ? _content.English ? "ACHIEVEMENT IN PROGRESS" : _content.Traditional ? "成就進行中" : "成就进行中"
            : _content.English ? "ACHIEVEMENT UNLOCKED" : _content.Traditional ? "成就已解鎖" : "成就已解锁";
        Engrave(dc, title, 10.5, true, text.Top, palette.Main, .6, lit, text.Scale);
        if (_content.SummaryCount == 0) DrawName(dc, text, lit, _content.Name);
        Engrave(dc, ShownMemory(text.Scale), 11.5, false, text.MemoryY, Hex(_content.Light ? 0x536875 : 0xAABCC7), .5, lit, text.Scale, 2);
        Engrave(dc, _content.RarityLine, RaritySize, true, text.RarityY,
            Hex(_content.Light ? 0x536875 : 0x91A5B2),
            .5, lit, text.Scale);
        if (_content.Progress is { } progress) DrawSteps(dc, text, progress.Done - 1, lit);
    }

    // Segmented step bar under the step line; the newest step is drawn per frame (DrawNewestStep).
    private Rect StepBounds(TextLayout text) => new(TextX, text.RarityY + 3, Math.Min(TextWidth, 150), 5);

    private void DrawSteps(DrawingContext dc, TextLayout text, int filled, bool lit)
    {
        var bounds = StepBounds(text);
        var total = _content.Progress!.Total;
        var gap = 4d;
        var width = (bounds.Width - gap * (total - 1)) / total;
        Upright(dc, bounds.X + bounds.Width / 2);
        for (var i = 0; i < total; i++)
        {
            var cell = new Rect(bounds.X + i * (width + gap), bounds.Y, width, bounds.Height);
            dc.DrawRectangle(Brush(_palette.Main, i < filled ? (lit ? .85 : .5) : .16), null, cell);
        }
        dc.Pop();
    }

    private void DrawNewestStep(DrawingContext dc, TextLayout text, double fill, double glow)
    {
        if (_content.Progress is not { } progress || fill <= 0) return;
        var bounds = StepBounds(text);
        var gap = 4d;
        var width = (bounds.Width - gap * (progress.Total - 1)) / progress.Total;
        var cell = new Rect(bounds.X + (progress.Done - 1) * (width + gap), bounds.Y, width * fill, bounds.Height);
        Upright(dc, bounds.X + bounds.Width / 2);
        dc.DrawRectangle(Brush(_palette.Secondary, .95), null, cell);
        if (glow > 0) dc.DrawRectangle(null, Pen(_palette.Secondary, .55 * glow, 3), Rect.Inflate(cell, 1.5, 1.5));
        dc.Pop();
    }

    private void DrawEtch(DrawingContext dc, Color tint, double alpha, bool shadow)
    {
        if (Mark is not { } mark) return;
        var mask = new ImageBrush(mark) { Stretch = Stretch.Uniform };
        if (Mirrored) mask.RelativeTransform = new ScaleTransform(-1, 1, .5, .5);
        mask.Freeze();
        if (shadow)
        {
            var inset = Etch;
            inset.Offset(1, 1);
            dc.PushOpacityMask(mask);
            dc.DrawRectangle(Gradient(Colors.Black, 0, Colors.Black, alpha * .65), null, inset);
            dc.Pop();
        }
        dc.PushOpacityMask(mask);
        dc.DrawRectangle(Gradient(tint, alpha * .12, tint, alpha), null, Etch);
        dc.Pop();
    }

    private void DrawArtwork(DrawingContext dc, CelebrationCardPalette palette, bool lit)
    {
        var art = ArtworkBounds;
        dc.PushClip(new RectangleGeometry(art));
        dc.DrawRectangle(Brush(Hex(_content.Light ? 0xD2DCE4 : 0x030508)), null, art);
        var artwork = _content.Earned is null ? null : _content.Progress is not null ? _content.Locked ?? _content.Earned :
            lit ? _content.Earned : _content.Locked ?? _content.Earned;
        if (artwork is not null) { Upright(dc, art.X + art.Width / 2); dc.DrawImage(artwork, art); dc.Pop(); }
        else if (Mark is { } mark)
        {
            dc.PushOpacity(lit ? 1 : .30);
            var bounds = Rect.Inflate(art, -12, -12);
            Upright(dc, bounds.X + bounds.Width / 2);
            dc.DrawImage(mark, FitImage(mark, bounds));
            dc.Pop();
            dc.Pop();
        }
        var sheen = Gradient(Colors.White, _content.Light ? .36 : .17, Colors.White, 0);
        sheen.StartPoint = new(1, 0); sheen.EndPoint = new(0, 1);
        dc.DrawRectangle(sheen, null, art);
        dc.DrawRectangle(Gradient(Colors.Black, _content.Light ? .27 : .65, Colors.Black, 0), null, new(art.X, art.Y, 9, art.Height));
        dc.DrawRectangle(Gradient(Colors.Black, _content.Light ? .22 : .52, Colors.Black, 0, vertical: true), null, new(art.X, art.Y, art.Width, 6));
        var edge = lit ? palette.Main : Colors.White;
        Line(dc, edge, lit ? .75 * LightStrength : .08, 1, art.Right - .5, art.Top, art.Right - .5, art.Bottom);
        Line(dc, edge, lit ? .45 * LightStrength : .06, 1, art.Left, art.Bottom - .5, art.Right, art.Bottom - .5);
        dc.Pop();
    }

    private void DrawCitizenPoints(DrawingContext dc, double scale, CelebrationCardPalette palette, bool lit, string label)
    {
        var bounds = CitizenPointsBounds;
        Upright(dc, bounds.X + bounds.Width / 2);
        var ink = Brush(palette.Main, lit ? 1 : .60);
        var fill = Hex(_content.Light ? 0xE4EBF0 : 0x0E151C);
        dc.DrawRoundedRectangle(Brush(fill, .94), Pen(palette.Main, lit ? .46 : .24, .75), bounds, 8, 8);
        var coin = new Point(bounds.X + 9, bounds.Y + bounds.Height / 2);
        dc.DrawEllipse(null, new Pen(ink, 1), coin, 4, 4);
        dc.DrawGeometry(ink, null, Polygon(new(coin.X, coin.Y - 2), new(coin.X + 2, coin.Y),
            new(coin.X, coin.Y + 2), new(coin.X - 2, coin.Y)));
        // Light cards read the small number in the existing dark etch ink; the quality
        // colour stays on the coin and rim (review R1: 8.5 DIP needs 4.5:1).
        var textInk = _content.Light ? Brush(Hex(0x203344), lit ? 1 : .60) : ink;
        var text = MeasureCitizenPoints(label, textInk, scale);
        dc.DrawText(text, new(bounds.X + BadgeTextInset, bounds.Y + (bounds.Height - text.Height) / 2));
        dc.Pop();
    }

    internal FormattedText MeasureCitizenPoints(string label, Brush brush, double scale)
    {
        const double size = 8.5;
        var available = Badge.Width - BadgeTextInset - BadgeEndPadding;
        var text = Format(label, size, true, brush, scale, maxWidth: 1000);
        return text.Width <= available ? text :
            Format(label, size * (available - 1) / text.Width, true, brush, scale, maxWidth: 1000);
    }

    internal double CitizenPointsTextWidth => Badge.Width - BadgeTextInset - BadgeEndPadding;
    private static Rect FitImage(ImageSource image, Rect bounds)
    {
        var fit = Math.Min(bounds.Width / image.Width, bounds.Height / image.Height);
        var width = fit * image.Width;
        var height = fit * image.Height;
        return new(bounds.X + (bounds.Width - width) / 2, bounds.Y + (bounds.Height - height) / 2, width, height);
    }

    // A signature stands on its own line. When the sentence already takes both lines it follows the sentence instead.
    internal string ShownMemory(double scale)
    {
        var signature = _content.Memory.IndexOf("\n—— ", StringComparison.Ordinal);
        if (signature < 0 || MemoryFits(_content.Memory, scale)) return _content.Memory;
        var joined = _content.Memory[..signature] + " " + _content.Memory[(signature + 1)..];
        return MemoryFits(joined, scale) ? joined : _content.Memory;
    }

    internal bool MemoryFits(string memory, double scale) =>
        Format(memory, 11.5, false, Brushes.Black, scale, 3).Height <= Format(memory, 11.5, false, Brushes.Black, scale, 2).Height + .01;

    public TextLayout MeasureText(double scale)
    {
        var size = _content.Name.Length > 9 ? 17d : 20d;
        if (_content.English && _content.Name.Contains(" · ", StringComparison.Ordinal)) size = Math.Min(size, 15);
        var width = Format(_content.Name, size, true, Brushes.Black, scale, maxWidth: 10000).Width;
        if (width > TextWidth) size = Math.Max(_content.SummaryCount > 0 ? 11.5 : 14, Math.Floor(size * TextWidth / width * 2) / 2);
        var headingHeight = Format("成就已解锁", 10.5, true, Brushes.Black, scale).Height;
        var nameHeight = Format(_content.Name, size, true, Brushes.Black, scale).Height;
        var memoryHeight = _content.Memory.Length == 0 ? 0 : 2 + Format(ShownMemory(scale), 11.5, false, Brushes.Black, scale, 2).Height;
        var rarityHeight = _content.Progress is not null ? 11 :
            _content.RarityLine.Length == 0 ? 0 : 3 + Format(_content.RarityLine, RaritySize, true, Brushes.Black, scale).Height;
        var top = (CardHeight - headingHeight - 3 - nameHeight - memoryHeight - rarityHeight) / 2;
        var nameY = top + headingHeight + 3;
        return new(scale, size, top, nameY, nameY + nameHeight + 2, nameY + nameHeight + memoryHeight + 3,
            CardHeight - top, Math.Max(0, memoryHeight - 2));
    }

    private void DrawName(DrawingContext dc, TextLayout text, bool lit, string name) =>
        Engrave(dc, name, text.NameSize, true, text.NameY, Hex(_content.Light ? 0x182B36 : 0xE8F0F5), 1, lit, text.Scale);

    private void Engrave(DrawingContext dc, string value, double size, bool bold, double y, Color ink,
        double depth, bool lit, double scale, int lines = 1)
    {
        if (value.Length == 0) return;
        var text = Format(value, size, bold, Brush(Colors.Black, (_content.Light ? .22 : .60) * depth), scale, lines);
        if (Mirrored) text.TextAlignment = TextAlignment.Right;
        Upright(dc, TextX + TextWidth / 2);
        dc.DrawText(text, new(TextX, y + 1));
        text.SetForegroundBrush(Brush(Colors.White, (_content.Light ? .70 : .09) * depth));
        dc.DrawText(text, new(TextX, y - .7));
        text.SetForegroundBrush(lit ? Brush(ink) : Brush(Hex(_content.Light ? 0xAABAC6 : 0x465662), .55));
        dc.DrawText(text, new(TextX, y));
        dc.Pop();
    }

    private void DrawEngravingGlow(DrawingContext dc, TextLayout text)
    {
        dc.PushClip(Outline);
        DrawEtch(dc, _content.Light ? Hex(0x203344) : _palette.Main, .15 * LightStrength, shadow: false);
        if (_content.SummaryCount == 0) DrawNameGlow(dc, text, _content.Name);
        dc.Pop();
    }

    private void DrawNameGlow(DrawingContext dc, TextLayout text, string name)
    {
        var glyphs = Format(name, text.NameSize, true, Brushes.White, text.Scale);
        if (Mirrored) glyphs.TextAlignment = TextAlignment.Right;
        var shape = glyphs.BuildGeometry(new(TextX, text.NameY));
        Upright(dc, TextX + TextWidth / 2);
        dc.DrawGeometry(null, Pen(_palette.Main, .12 * LightStrength, 6), shape);
        dc.DrawGeometry(null, Pen(_palette.Main, .26 * LightStrength, 2.2), shape);
        dc.Pop();
    }

    private FormattedText Format(string value, double size, bool bold, Brush brush, double scale, int lines = 1, double? maxWidth = null)
    {
        var family = _content.English ? "Segoe UI, Microsoft YaHei UI" : "Microsoft YaHei UI, Segoe UI";
        var font = new Typeface(new FontFamily(family), FontStyles.Normal,
            bold ? FontWeights.SemiBold : FontWeights.Normal, FontStretches.Normal);
        return new(value, CultureInfo.CurrentUICulture, System.Windows.FlowDirection.LeftToRight, font, size, brush, scale)
        {
            MaxTextWidth = maxWidth ?? TextWidth, MaxLineCount = lines, Trimming = TextTrimming.CharacterEllipsis
        };
    }

    private static DrawingGroup Drawing(Action<DrawingContext> draw)
    {
        var group = new DrawingGroup();
        using (var dc = group.Open()) draw(dc);
        group.Freeze();
        return group;
    }

    private static BitmapSource Bake(double scale, Action<DrawingContext> draw)
    {
        var visual = new DrawingVisual();
        RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.HighQuality);
        using (var dc = visual.RenderOpen()) draw(dc);
        var dpi = scale * 96;
        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(CardWidth * scale), (int)Math.Ceiling(CardHeight * scale),
            dpi, dpi, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        bitmap.Freeze();
        return bitmap;
    }

    private static Color Hex(int value) => Color.FromRgb((byte)(value >> 16), (byte)(value >> 8), (byte)value);
    private static Color Tint(Color color, double alpha) => Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), color.R, color.G, color.B);
    private static SolidColorBrush Brush(Color color, double alpha = 1) => new(Tint(color, alpha));
    private static Pen Pen(Color color, double alpha, double width) => new(Brush(color, alpha), width);
    private static LinearGradientBrush Gradient(Color from, double fromAlpha, Color to, double toAlpha, bool vertical = false) =>
        new(Tint(from, fromAlpha), Tint(to, toAlpha), vertical ? 90 : 0);
    private static void Line(DrawingContext dc, Color color, double alpha, double width, double x1, double y1, double x2, double y2) =>
        dc.DrawLine(Pen(color, alpha, width), new(x1, y1), new(x2, y2));

    private static Geometry Polygon(Point start, params Point[] rest)
    {
        var shape = new StreamGeometry();
        using (var path = shape.Open())
        {
            path.BeginFigure(start, true, true);
            path.PolyLineTo(rest, true, false);
        }
        shape.Freeze();
        return shape;
    }

    public int SummaryCountAt(double elapsed)
    {
        if (_content.SummaryCount == 0 || _content.Reduced || elapsed >= 760) return _content.SummaryCount;
        // At most 21 distinct numbers need text drawings, even for a large backlog.
        var step = Math.Clamp(Math.Floor((elapsed - 420) / 17), 0, 20) / 20;
        return 1 + (int)Math.Floor((_content.SummaryCount - 1) * step);
    }

    private static double Fraction(double time, double start, double end) => Math.Clamp((time - start) / (end - start), 0, 1);
    private static double EaseOut(double value) => 1 - Math.Pow(1 - value, 3);
    private static double Smooth(double value) => value * value * (3 - 2 * value);
    private static double Pulse(double progress) => progress is > 0 and < 1 ? Math.Sin(Math.PI * progress) : 0;

    public bool HasFrameToDraw => !(_elapsed >= LifetimeMilliseconds);

    public void DrawFrame(DrawingContext dc)
    {
        if (Mirrored) dc.PushTransform(new ScaleTransform(-1, 1, (CardWidth + Bleed) / 2, 0));
        var glass = _glass!;
        var still = IsStill(_elapsed);
        var exit = Math.Max(0, _elapsed - EntryMilliseconds - HoldMilliseconds);
        var slide = still ? 0 : _elapsed < EntryMilliseconds
            ? CardWidth * (1 - EaseOut(Fraction(_elapsed, 0, 300)))
            : CardWidth * Smooth(Fraction(exit, 110, 300));
        var front = still ? 1 : EaseSweep(_elapsed, exit);
        // Use the same device-pixel boundary for both sides of the glass.
        var split = Math.Clamp(Math.Round(CardWidth * (1 - front) * glass.Scale) / glass.Scale, 0, CardWidth);
        dc.PushTransform(new TranslateTransform(Bleed + slide, Bleed));
        if (split > 0) DrawSide(dc, glass, lit: false, 0, split);
        if (split < CardWidth) DrawSide(dc, glass, lit: true, split, CardWidth);
        DrawQueueCount(dc, glass.Scale, split);
        DrawLight(dc, glass, _palette, still, exit, front);
        if (_content.Progress is not null)
        {
            // D503: the newest step fills after the sweep, then breathes once.
            var layout = _stepLayout ??= MeasureText(glass.Scale);
            var fill = _content.Reduced ? 1 : Smooth(Fraction(_elapsed, 600, 1050));
            var glow = _content.Reduced ? 0 : Pulse(Fraction(_elapsed, 1050, 1850));
            if (split < CardWidth) DrawNewestStep(dc, layout, fill, glow);
        }
        dc.Pop();

        // The hinge stays at the edge of the screen even while the plate slides.
        dc.PushTransform(new TranslateTransform(Bleed, Bleed));
        var hinge = still ? 1 : EaseOut(Fraction(_elapsed, 0, 140)) * (1 - Smooth(Fraction(exit, 110, 300)));
        DrawSeam(dc, _palette, hinge);
        dc.Pop();
        if (Mirrored) dc.Pop();
    }

    private static double EaseSweep(double elapsed, double exit) =>
        Smooth(Fraction(elapsed, 280, 600)) * (1 - Smooth(Fraction(exit, 0, 150)));

    private void DrawSide(DrawingContext dc, GlassCache glass, bool lit, double left, double right)
    {
        var clipped = right - left < CardWidth;
        if (clipped) dc.PushClip(new RectangleGeometry(new Rect(left, 0, right - left, CardHeight)));
        dc.DrawImage(lit ? glass.Lit : glass.Unlit, Plate);
        if (_content.SummaryCount > 0)
        {
            var name = glass.SummaryNames[SummaryCountAt(_elapsed)];
            dc.DrawDrawing(lit ? name.Lit : name.Unlit);
        }
        if (clipped) dc.Pop();
    }

    private void DrawQueueCount(DrawingContext dc, double scale, double split)
    {
        if (_remaining <= 0 || split >= CardWidth) return;
        _queueLabel ??= Drawing(drawing =>
        {
            var label = Format($"+{_remaining}", 10.5, false, Brush(Hex(_content.Light ? 0x536875 : 0xAABCC7)),
                scale, maxWidth: 40);
            Upright(drawing, CardWidth - 12 - label.Width / 2); drawing.DrawText(label, new(CardWidth - 12 - label.Width, 10)); drawing.Pop();
        });
        dc.PushClip(new RectangleGeometry(new Rect(split, 0, CardWidth - split, CardHeight)));
        dc.DrawDrawing(_queueLabel);
        dc.Pop();
    }

    private void DrawSeam(DrawingContext dc, CelebrationCardPalette palette, double progress)
    {
        if (progress <= 0) return;
        var strength = progress * palette.SeamAlpha * LightStrength;
        dc.DrawRectangle(Gradient(palette.Seam, 0, palette.Seam, strength * .32), null, new(CardWidth - 22, 0, 22, CardHeight));
        var width = _visualTier == 0 ? 1.6 : 2.4;
        dc.DrawRectangle(Brush(palette.Seam, strength), null, new(CardWidth - width, 0, width, CardHeight));
        if (_visualTier == 2)
            dc.DrawRectangle(Brush(palette.Secondary, strength * .62), null, new(CardWidth - 5, 8, 1, CardHeight - 16));
    }

    private void DrawLight(DrawingContext dc, GlassCache glass, CelebrationCardPalette palette, bool still, double exit, double front)
    {
        if (front is > 0 and < 1)
        {
            var x = CardWidth * (1 - front);
            dc.PushClip(Outline);
            dc.DrawRectangle(Gradient(palette.Secondary, 0, palette.Secondary, .32 * LightStrength * Pulse(front)),
                null, new(x - 26, 0, 26, CardHeight));
            dc.Pop();
        }

        var glow = still ? 0 : Pulse(Fraction(_elapsed, 380, Math.Min(900, EntryMilliseconds)));
        if (glow > 0 && glass.Glow is { } engravingGlow)
        {
            dc.PushOpacity(glow * (_visualTier == 0 ? .60 : 1));
            dc.DrawImage(engravingGlow, Plate);
            if (_content.SummaryCount > 0 && glass.SummaryNames[SummaryCountAt(_elapsed)].Glow is { } summaryGlow)
                dc.DrawDrawing(summaryGlow);
            dc.Pop();
        }

        if (front > 0)
        {
            var edge = still || exit > 0 ? palette.EdgeAlpha :
                1 - (1 - palette.EdgeAlpha) * Fraction(_elapsed, 600, Math.Min(900, EntryMilliseconds));
            var left = Math.Max(CutWidth, CardWidth * (1 - front));
            LongEdges(dc, palette.Main, edge, left, CardWidth, 1.2);
        }
        var cut = still || exit > 0 ? palette.EdgeAlpha :
            Fraction(_elapsed, 560, 640) * (1 - (1 - palette.EdgeAlpha) * Fraction(_elapsed, 640, Math.Min(980, EntryMilliseconds)));
        cut *= 1 - Smooth(Fraction(exit, 0, 80));
        if (cut > 0)
        {
            EdgeLight(dc, palette.Secondary, cut, 1.4, CutWidth, .7, .6, CutHeight);
            EdgeLight(dc, palette.Secondary, cut, 1.4, CutWidth, CardHeight - .7, .6, CardHeight - CutHeight);
            if (_visualTier > 0)
                EdgeLight(dc, palette.Main, cut * (_visualTier == 2 ? .55 : .30), 1, .6, CutHeight, .6, CardHeight - CutHeight);
        }
        if (still || _visualTier != 2) return;

        var second = Fraction(_elapsed, 700, 1060);
        if (second is > 0 and < 1)
        {
            var head = CardWidth - (CardWidth - CutWidth) * Smooth(second);
            LongEdges(dc, palette.Secondary, Pulse(second), head, Math.Min(CardWidth, head + 60), 2);
        }
        var flash = Pulse(Fraction(_elapsed, 980, 1100));
        if (flash > 0 && Star.Value is { } star)
        {
            var size = 30 * flash;
            dc.PushOpacity(flash * LightStrength);
            Upright(dc, CutWidth / 2);
            dc.DrawImage(star, FitImage(star, new(CutWidth / 2 - size / 2, CutHeight / 2 - size / 2, size, size)));
            dc.Pop();
            dc.Pop();
        }
    }

    private void LongEdges(DrawingContext dc, Color color, double alpha, double left, double right, double width)
    {
        EdgeLight(dc, color, alpha, width, left, .7, right, .7);
        EdgeLight(dc, color, alpha * .8, width, left, CardHeight - .7, right, CardHeight - .7);
    }

    private void EdgeLight(DrawingContext dc, Color color, double alpha, double width, double x1, double y1, double x2, double y2)
    {
        var strength = alpha * LightStrength;
        Line(dc, color, .06 * strength, 7, x1, y1, x2, y2);
        Line(dc, color, .16 * strength, 3.2, x1, y1, x2, y2);
        Line(dc, color, strength, width, x1, y1, x2, y2);
    }
}
