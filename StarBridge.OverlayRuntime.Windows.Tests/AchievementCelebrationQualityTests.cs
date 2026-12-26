using System.Globalization;
using StarBridge.Core.Achievements;
using System.Windows.Media;
using StarBridge.OverlayRuntime.Windows;

internal static class AchievementCelebrationQualityTests
{
    internal static void Run()
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                CheckQuality();
                CheckBadgeLayout();
                CheckScmNames();
                Console.WriteLine("PASS quality palettes and entry timings, point eligibility and 3 locales × 3 scales");
            }
            catch (Exception error) { failure = error; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (failure is not null) throw new InvalidOperationException("Celebration quality regression failed.", failure);
    }

    private static void CheckQuality()
    {
        foreach (var light in new[] { false, true })
        {
            CheckCard("first-entry", "veryRare", 760, light ? "#FF5E7888" : "#FFB9CCD8", "+250 Citizen Points");
            CheckCard("journey-stanton", "veryRare", 820, light ? "#FF1580B0" : "#FF54C7EA", "+600 Citizen Points");
            CheckCard("journey-pyro-all", "rare", 1100, light ? "#FFA8740A" : "#FFF2C35B", "+1500 Citizen Points");
            CheckCard("hangar-home-3", "veryRare", 820, light ? "#FF1580B0" : "#FF54C7EA", "+600 Citizen Points");
            CheckCard("hangar-home-5", null, 1100, light ? "#FFA8740A" : "#FFF2C35B", "+1500 Citizen Points");
            CheckCard("scm-1", "EPIC", 1100, light ? "#FFA8740A" : "#FFF2C35B", null, "星际圣诞！", scmType: "HOLIDAY");
            CheckCard("scm-2", null, 760, light ? "#FF5E7888" : "#FFB9CCD8", null, "春节欢庆!", scmType: "HOLIDAY");
            CheckCard("scm-summary", "EPIC", 760, light ? "#FF5E7888" : "#FFB9CCD8", null, count: 3);
            CheckCard("unknown", "veryRare", 760, light ? "#FF5E7888" : "#FFB9CCD8", null);

            var synthetic = new CelebrationCardContent(light, false, true, false,
                "synthetic-red", "", "", null, null, 0, _ => "", AchievementQuality.Red,
                AchievementQualityPolicy.PointsFor(AchievementQuality.Red));
            var red = new G1CelebrationCardAppearance(synthetic);
            Require(red.EntryMilliseconds == 1100 && red.CitizenPointsLabel == "+3000 Citizen Points" &&
                red.Palette.Main.ToString() == (light ? "#FFA3124A" : "#FFC2185B"), "Red unlock card");
            Require(new G1CelebrationCardAppearance(synthetic with { Reduced = true }).EntryMilliseconds == 0,
                "Reduced motion skips the red entry");

            void CheckCard(string id, string? rarity, double entry, string mainColor, string? points,
                string? name = null, int count = 0, string? scmType = null)
            {
                var card = new AchievementCelebrationCard("en-US", light, false, id,
                    displayName: name, summaryCount: count, rarityTier: rarity, scmType: scmType);
                var appearance = (G1CelebrationCardAppearance)card.Appearance;
                Require(card.EntryMilliseconds == entry, $"Entry time for {id}: {card.EntryMilliseconds}");
                Require(appearance.Palette.Main.ToString() == mainColor, $"Palette for {id}: {appearance.Palette.Main}");
                Require(appearance.CitizenPointsLabel == points && appearance.CitizenPointsBounds.IsEmpty == (points is null),
                    $"Badge for {id}: {appearance.CitizenPointsLabel}");
                var reduced = new AchievementCelebrationCard("en-US", light, true, id,
                    displayName: name, summaryCount: count, rarityTier: rarity, scmType: scmType);
                Require(reduced.EntryMilliseconds == 0, $"Reduced-motion entry time for {id}: {reduced.EntryMilliseconds}");
                if (id == "journey-pyro-all") Require(card.RarityLine == "Rare", "Rarity line was lost");
            }
        }
    }

    private static void CheckBadgeLayout()
    {
        foreach (var (locale, label) in new[]
        {
            ("zh-CN", "+1500 公民点数"), ("zh-TW", "+1500 公民點數"), ("en-US", "+1500 Citizen Points")
        })
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(locale);
            foreach (var scale in new[] { 1.0, 1.25, 1.5 })
            {
                var card = new AchievementCelebrationCard(locale, false, false, "journey-pyro-all", rarityTier: "rare");
                var appearance = (G1CelebrationCardAppearance)card.Appearance;
                Require(appearance.CitizenPointsLabel == label, $"Wrong badge label for {locale}");
                var text = appearance.MeasureCitizenPoints(label, Brushes.Black, scale);
                var badge = appearance.CitizenPointsBounds;
                Require(text.Width <= appearance.CitizenPointsTextWidth && text.Height < badge.Height,
                    $"Badge label overflow at {locale} {scale}");
                badge.Inflate(.375, .375); // Include the outline.
                Require(!badge.IntersectsWith(appearance.ArtworkBounds) &&
                    !badge.IntersectsWith(appearance.EngravingBounds), $"Badge overlap at {locale} {scale}");
                card.PrepareGlass(scale);
            }
        }
    }

    private static void CheckScmNames()
    {
        foreach (var (locale, expected) in new[]
        {
            ("zh-CN", "星际圣诞"), ("zh-TW", "星際聖誕"), ("en-US", "Interstellar Christmas")
        })
        {
            Check(locale, "星际圣诞", expected);
            Check(locale, "星际圣诞庆典", "星际圣诞庆典");
            // Punctuation variants share the lookup key and the translation (review R1); simplified keeps the source.
            Check(locale, "星际圣诞！", locale == "zh-CN" ? "星际圣诞！" : expected);
        }
        Console.WriteLine("PASS SCM celebration names in 3 locales and changed-source fallback");

        static void Check(string locale, string sourceTitle, string expected)
        {
            var card = new AchievementCelebrationCard(locale, false, false, "scm-1", displayName: sourceTitle, scmType: "HOLIDAY");
            var prefix = locale == "en-US" ? "Achievement unlocked: " : "成就已解锁：";
            var label = System.Windows.Automation.AutomationProperties.GetName(card);
            Require(label == prefix + expected, $"SCM celebration name for {locale}: {label}");
        }
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
