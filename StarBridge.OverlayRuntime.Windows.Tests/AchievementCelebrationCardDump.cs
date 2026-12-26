using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using StarBridge.OverlayRuntime.Windows;

internal static class AchievementCelebrationCardDump
{
    private static readonly string[] Locales = ["zh-CN", "zh-TW", "en-US"];
    // CELEBRATION_CARD_DUMP_SCALE (1, 1.25, 1.5, 2) renders the cards at that display scale; default 1.25.
    private static readonly double Scale = double.TryParse(Environment.GetEnvironmentVariable("CELEBRATION_CARD_DUMP_SCALE"),
        NumberStyles.Float, CultureInfo.InvariantCulture, out var envScale) && envScale is >= 1 and <= 4 ? envScale : 1.25;
    private static double Dpi => 96 * Scale;
    private const string ArtworkDirectory = "Assets/Achievements";

    private sealed record Sample(string Key, string Id, int Rank = 0, string? Name = null,
        string? Artwork = null, int SummaryCount = 0, string? Rarity = null, int? BasisPoints = null, string? ScmType = null);

    internal static void Run(string output, bool scmNamesOnly = false, bool flightSchoolOnly = false, bool progressOnly = false)
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
                Directory.CreateDirectory(output);
                var written = progressOnly ? CaptureProgress(output) : flightSchoolOnly ? CaptureFlightSchool(output) :
                    scmNamesOnly ? CaptureScmNames(output) : Capture(output);
                Console.WriteLine($"Celebration card dump wrote {written} PNGs.");
            }
            catch (Exception error) { failure = error; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (failure is not null) throw new InvalidOperationException("Celebration card dump failed.", failure);
    }

    private static readonly Sample[] Samples =
    [
        new("first-entry", "first-entry"),
        new("collection-irradiated-pearl", "collection-irradiated-pearl"),
        new("collection-weapon-master", "collection-weapon-master"),
        new("collection-dog-handler", "collection-dog-handler"),
        new("collection-worm-slayer", "collection-worm-slayer"),
        new("collection-hunter", "collection-hunter"),
        new("collection-zoologist", "collection-zoologist"),
        new("collection-wild-gifts", "collection-wild-gifts"),
        new("collection-home-grown", "collection-home-grown"),
        new("collection-mind-mushrooms", "collection-mind-mushrooms"),
        new("collection-botanist", "collection-botanist"),
        new("collection-rock-breaker", "collection-rock-breaker"),
        new("collection-more-power", "collection-more-power"),
        new("collection-orbital-laser", "collection-orbital-laser"),
        new("collection-geologist", "collection-geologist"),
        new("journey-first-death", "journey-first-death"),
        new("journey-last-drink", "journey-last-drink"),
        new("journey-stanton", "journey-stanton", Rarity: "rare", BasisPoints: 840),
        new("journey-pyro-all", "journey-pyro-all", Rarity: "veryRare", BasisPoints: 60),
        new("hangar-home-3", "hangar-home", 3),
        new("hangar-home-5", "hangar-home", 5),
        new("scm-holiday", "scm-1", Name: "星际圣诞", Artwork: ArtworkDirectory + "/scm-holiday-christmas-512.webp", Rarity: "RARE", ScmType: "HOLIDAY"),
        new("scm-summary", "scm-summary", SummaryCount: 3)
    ];

    // D503 preview: 巡礼斯坦顿 at 1 / 4 and 3 / 4, light and dark, across the animation.
    private static int CaptureProgress(string output)
    {
        var written = 0;
        foreach (var locale in new[] { "zh-CN", "en-US" })
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
            foreach (var (done, step) in new[] { (1, locale == "en-US" ? "Reached Lorville" : "已到达 罗威尔"), (3, locale == "en-US" ? "Reached Orison" : "已到达 奥里森") })
            foreach (var light in new[] { false, true })
            foreach (var ms in new[] { 200d, 450d, 800d, 1300d, 2600d })
            {
                var card = new AchievementCelebrationCard(locale, light, reduced: false, "journey-stanton",
                    progressDone: done, progressTotal: 4, progressStep: step);
                Save(Render(card, ms), Path.Combine(output,
                    $"progress-{locale}-{done}of4-{(light ? "light" : "dark")}-{ms:0000}.png"));
                written++;
            }
        }
        return written;
    }

    private static int CaptureFlightSchool(string output)
    {
        const string locale = "zh-CN";
        CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
        var written = 0;
        foreach (var stage in new[] { 7, 2 })
        foreach (var light in new[] { false, true })
        {
            var id = $"contract-gauntlet-{stage}";
            var card = CreateCard(new(id, id), locale, light);
            Save(Render(card, card.EntryMilliseconds + AchievementCelebrationCard.HoldMilliseconds / 2),
                Path.Combine(output, $"celebration-{id}-{(light ? "light" : "dark")}.png"));
            written++;
        }
        return written;
    }

    private static int CaptureScmNames(string output)
    {
        var sample = Samples.Single(item => item.Key == "scm-holiday");
        var written = 0;
        foreach (var locale in Locales)
        foreach (var light in new[] { false, true })
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
            var card = CreateCard(sample, locale, light);
            var prefix = $"{locale}-{(light ? "light" : "dark")}-{sample.Key}";
            Save(Render(card, card.EntryMilliseconds + AchievementCelebrationCard.HoldMilliseconds / 2),
                Path.Combine(output, prefix + ".png"));
            written++;
        }
        return written;
    }

    private static AchievementCelebrationCard CreateCard(Sample sample, string locale, bool light)
    {
        var card = new AchievementCelebrationCard(locale, light, false, sample.Id, sample.Rank,
            sample.Name, sample.Artwork, summaryCount: sample.SummaryCount, rarityTier: sample.Rarity,
            rarityBasisPoints: sample.BasisPoints, scmType: sample.ScmType);
        if (sample.SummaryCount == 0 && !card.HasArtwork)
            throw new InvalidOperationException($"Missing artwork for {sample.Key}.");
        card.PrepareGlass(Scale);
        return card;
    }

    private static int Capture(string output)
    {
        var written = 0;
        var overview = new BitmapSource[Locales.Length, Samples.Length * 2];
        for (var column = 0; column < Locales.Length; column++)
        {
            var locale = Locales[column];
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
            for (var theme = 0; theme < 2; theme++)
            for (var row = 0; row < Samples.Length; row++)
            {
                var light = theme == 1;
                var sample = Samples[row];
                var card = CreateCard(sample, locale, light);
                var prefix = $"{locale}-{(light ? "light" : "dark")}-{sample.Key}";
                var bitmap = Render(card, card.EntryMilliseconds + AchievementCelebrationCard.HoldMilliseconds / 2);
                Save(bitmap, Path.Combine(output, prefix + ".png"));
                overview[column, theme * Samples.Length + row] = bitmap;
                written++;
                if (sample.SummaryCount == 0) continue;
                foreach (var elapsed in new[] { 440, 590, 5330 })
                {
                    Save(Render(card, elapsed), Path.Combine(output, $"{prefix}-{elapsed}.png"));
                    written++;
                }
            }
        }
        SaveOverview(overview, output);
        return written + 1;
    }

    private static void SaveOverview(BitmapSource[,] cards, string output)
    {
        const int width = 400, height = 144, header = 32;
        var rows = cards.GetLength(1);
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(Brushes.Black, null, new Rect(0, 0, width * Locales.Length, header + height * rows));
            for (var column = 0; column < Locales.Length; column++)
            {
                var label = new FormattedText(Locales[column], CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
                    new Typeface("Segoe UI"), 16, Brushes.White, 1);
                dc.DrawText(label, new Point(column * width + 20, 8));
                for (var row = 0; row < rows; row++)
                    dc.DrawImage(cards[column, row], new Rect(column * width + 6, header + row * height, 388, 132));
            }
        }
        var bitmap = new RenderTargetBitmap(width * Locales.Length, header + height * rows, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        Save(bitmap, Path.Combine(output, "overview.png"));
    }

    internal static RenderTargetBitmap Render(AchievementCelebrationCard card, double elapsed)
    {
        // The shipping window bakes the glass at the real display scale (NativeAchievementCelebrationRuntime); an
        // unhosted card would bake at 1.0 and be stretched, which is not what users see.
        card.PrepareGlass(Scale);
        card.Advance(elapsed, 0);
        card.Measure(new(card.Width, card.Height));
        card.Arrange(new Rect(0, 0, card.Width, card.Height));
        card.UpdateLayout();
        var bitmap = new RenderTargetBitmap((int)(card.Width * Scale), (int)(card.Height * Scale),
            Dpi, Dpi, PixelFormats.Pbgra32);
        bitmap.Render(card);
        return bitmap;
    }

    private static void Save(BitmapSource bitmap, string path)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var file = File.Create(path);
        encoder.Save(file);
    }
}
