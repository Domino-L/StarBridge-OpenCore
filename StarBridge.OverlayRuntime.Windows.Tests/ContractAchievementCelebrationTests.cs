using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;
using StarBridge.OverlayRuntime.Windows;

internal static class ContractAchievementCelebrationTests
{
    internal static void Run()
    {
        Exception? failure = null; var rendered = 0;
        var thread = new Thread(() => {
            try
            {
                var names = new Dictionary<string, string[]> {
                    ["contract-first"] = ["开张大吉", "開張大吉", "Open for Business"],
                    ["contract-total-10"] = ["熟门熟路", "熟門熟路", "Old Hand"],
                    ["contract-total-50"] = ["接单能手", "接單能手", "Contract Regular"],
                    ["contract-total-100"] = ["靠谱承包人", "靠譜承包人", "Reliable Contractor"],
                    ["contract-total-500"] = ["金牌承包人", "金牌承包人", "Gold Contractor"],
                    ["contract-tsg-lead"] = ["打击群·领队", "打擊群·領隊", "TSG · Leader"],
                    ["contract-tsg-complete"] = ["打击群·凯旋", "打擊群·凱旋", "TSG · Triumph"],
                    ["contract-tsg-swift"] = ["打击群·闪击", "打擊群·閃擊", "TSG · Blitz"],
                    ["contract-tsg-deathless"] = ["打击群·不灭", "打擊群·不滅", "TSG · Undying"],
                    ["contract-tsg-veteran"] = ["打击群·老兵", "打擊群·老兵", "Strike Group Veteran"],
                    ["contract-hyperion-open"] = ["海伯利安·启封", "海伯利安·啟封", "Hyperion: Unsealed"],
                    ["contract-hyperion-lead"] = ["海伯利安·主事", "海伯利安·主事", "Hyperion: In Charge"],
                    ["contract-hyperion-deathless"] = ["海伯利安·无损", "海伯利安·無損", "Hyperion: Unscathed"],
                    ["contract-hyperion-swift"] = ["海伯利安·疾行", "海伯利安·疾行", "Hyperion: Swift"],
                    ["contract-hyperion-veteran"] = ["海伯利安·老手", "海伯利安·老手", "Hyperion Veteran"],
                    ["contract-orison-complete"] = ["奥里森之围·解围", "奧里森之圍·解圍", "Siege of Orison: Relief"],
                    ["contract-orison-deathless"] = ["奥里森之围·屹立", "奧里森之圍·屹立", "Siege of Orison: Unbroken"],
                    ["contract-orison-swift"] = ["奥里森之围·驰援", "奧里森之圍·馳援", "Siege of Orison: Rapid Response"],
                    ["contract-orison-veteran"] = ["奥里森之围·守望者", "奧里森之圍·守望者", "Siege of Orison: Watchkeeper"],
                };
                foreach (var stage in Enumerable.Range(1, 8))
                    names.Add($"contract-gauntlet-{stage}", [$"战斗试炼·{stage}", $"戰鬥試煉·{stage}", $"Combat Gauntlet · {stage}"]);
                names.Add(ContractAchievementPolicy.GauntletGraduate, ["优秀毕业生", "優秀畢業生", "Honor Graduate"]);
                // Offscreen tests initialize WPF resource loading without opening a window.
                _ = Application.ResourceAssembly;
                foreach (var id in names.Keys.Where(id => id.StartsWith("contract-gauntlet-", StringComparison.Ordinal) ||
                    id.StartsWith("contract-orison-", StringComparison.Ordinal) || id.StartsWith("contract-total-", StringComparison.Ordinal)))
                    Require(AchievementCelebrationCard.Load(id + "-earned.png") is not null &&
                        AchievementCelebrationCard.Load(id + "-locked.png") is not null, "paired contract artwork: " + id);
                Require(names.Keys.SequenceEqual(ContractAchievementPolicy.AwardIds), "all visible contract IDs");
                var locales = new[] { "zh-CN", "zh-TW", "en-US" };
                foreach (var (id, text) in names)
                foreach (var light in new[] { false, true })
                for (var i = 0; i < locales.Length; i++)
                {
                    var facts = new ContractAchievementRecord(new string('W', 160), DateTimeOffset.Parse("2026-11-04T12:00:00Z"),
                        DateTimeOffset.Parse("2026-11-04T13:00:00Z"), DateTimeOffset.Parse("2026-11-04T13:21:00Z"), 38, true, 0);
                    var lines = facts.Lines(id);
                    var card = new AchievementCelebrationCard(locales[i], light, false, id, record: lines);
                    Require(new AchievementCelebrationCard(locales[i], light, false, id).Memory == "", "no local record hides the line");
                    Require(System.Windows.Automation.AutomationProperties.GetName(card).EndsWith(text[i]) && card.Memory == (lines?.For(locales[i]) ?? ""),
                        "localized name and local record: " + id);
                    Require(lines is null ? card.HasArtwork :
                        card.HasArtwork == new AchievementCelebrationCard(locales[i], light, false).HasArtwork,
                        "contract artwork: " + id);
                    var locked = Draw(card, 450); var earned = Draw(card, 1400);
                    Require(!locked.SequenceEqual(earned), "offscreen reveal changes pixels");
                    var layout = card.MeasureText(1.25);
                    Require(layout.Top >= 5 && layout.Bottom <= AchievementCelebrationCard.CardHeight - 5 &&
                        (lines is null || layout.MemoryHeight > 0), "the glass fits the record");
                    rendered++;
                }
                foreach (var id in names.Keys)
                    Require(new AchievementCelebration(id, DateTimeOffset.UtcNow, 1, () => true).CanPresent, "visible celebration admitted");
                Require(!new AchievementCelebration("contract-future", DateTimeOffset.UtcNow, 1, () => true).CanPresent,
                    "unknown awards never present");
            }
            catch (Exception e) { failure = e; }
        });
        thread.SetApartmentState(ApartmentState.STA); thread.Start(); thread.Join();
        if (failure is not null) throw failure;
        Console.WriteLine($"SUMMARY CONTRACT OVERLAY passed={rendered} failed=0 (offscreen only, no HWND)");
    }
    private static byte[] Draw(AchievementCelebrationCard card, double ms)
    {
        card.Advance(ms, 0); var width = (int)card.Width; var height = (int)card.Height;
        card.Measure(new Size(width, height)); card.Arrange(new Rect(0, 0, width, height)); card.UpdateLayout();
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32); bitmap.Render(card);
        var pixels = new byte[width * height * 4]; bitmap.CopyPixels(pixels, width * 4, 0); return pixels;
    }
    private static void Require(bool condition, string message) { if (!condition) throw new Exception(message); }
}
