namespace StarBridge.OverlayRuntime.Windows;

using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using StarBridge.Core.Achievements;

internal sealed partial class AchievementCelebrationCard : FrameworkElement
{
    internal const double CardWidth = 364, CardHeight = 108, Bleed = 24;
    internal const double HoldMilliseconds = G1CelebrationCardAppearance.HoldMilliseconds,
        ExitMilliseconds = G1CelebrationCardAppearance.ExitDuration;
    private readonly string _locale, _name, _memory;
    private readonly int _summaryCount;
    private readonly ImageSource? _earned, _locked;
    private readonly ICelebrationCardAppearance _appearance;
    // Appearance coordinates start with Bleed on the left and above the body.
    // For Mirrored the appearance reflects the whole element (x -> Width - x):
    // the body then occupies [0, CardWidth] and Bleed stays on the right.
    internal bool Mirrored { get; }
    internal bool AtTop { get; }
    internal double BodyTop => AtTop ? 0 : Bleed;
    internal AchievementCelebrationCard(string? locale, bool light, bool reduced, string id = "first-entry", int rank = 0,
        string? displayName = null, string? localImagePath = null, StarBridge.HostRuntime.Achievements.ContractRecordLines? record = null,
        int summaryCount = 0, string? rarityTier = null, int? rarityBasisPoints = null,
        string? appearanceId = CelebrationCardAppearances.DefaultId, string? scmType = null,
        int progressDone = 0, int progressTotal = 0, string? progressStep = null,
        bool mirrored = false, bool atTop = false)
    {
        Mirrored = mirrored;
        AtTop = atTop;
        _locale = locale ?? CultureInfo.CurrentUICulture.Name;
        var (quality, points) = AchievementQualityPolicy.Resolve(id, rank, displayName, scmType);
        (id, rank) = AchievementQualityPolicy.NormalizeHangar(id, rank);
        _summaryCount = id == "scm-summary" ? Math.Clamp(summaryCount, 0, 4096) : 0;
        Width = CardWidth + Bleed;
        Height = CardHeight + Bleed;
        ClipToBounds = true;
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
        var english = English;
        var traditional = Traditional;
        RarityLine = id == "scm-summary" ? "" : DescribeRarity(
            id.StartsWith("scm-", StringComparison.Ordinal), rarityTier, rarityBasisPoints);
        var (prefix, name, memory) = id switch {
            CollectionAchievementPolicy.PearlId => (id,
                english ? "Why Is This Glowing?" : traditional ? "這玩意怎麼發綠光" : "这玩意怎么发绿光",
                (english ? "Good news: it glows. Bad news: no heat." : traditional ? "好消息：它在發光，壞消息：它不發熱" : "好消息：它在发光，坏消息：它不发热") + "\n—— 海拉"),
            CollectionAchievementPolicy.GunsId => (id,
                english ? "Weapon Master" : traditional ? "武器大師" : "武器大师",
                english ? "Every grip felt different." : traditional ? "每一把握起來都不一樣。" : "每一把握起来都不一样。"),
            "collection-dog-handler" => (id,
                english ? "Dog Handler" : traditional ? "馴犬師" : "驯犬师",
                (english ? "Kopion guarding its food? Hand it over!" : traditional ? "寇駢犬護食啊？發來！" : "寇骈犬护食啊？发来！") + "\n—— 海拉"),
            "collection-worm-slayer" => (id,
                english ? "Worm Slayer" : traditional ? "蠕蟲殺手" : "蠕虫杀手",
                (english ? "Five times the protein of beef." : traditional ? "蛋白質是牛肉的五倍" : "蛋白质是牛肉的五倍") + "\n—— 海拉"),
            "collection-hunter" => (id,
                english ? "Hunter" : traditional ? "獵人" : "猎人",
                (english ? "Fresh is the only way to eat it." : traditional ? "就得吃新鮮的" : "就得吃新鲜的") + "\n—— 海拉"),
            "collection-zoologist" => (id,
                english ? "Zoologist" : traditional ? "動物學家" : "动物学家",
                (english ? "You know where every animal lives, how it behaves, and how to cook it." : traditional ? "你已充分了解各種動物的分佈、生態與烹飪方法。" : "你已充分了解各种动物的分布，生态与烹饪方法。") + "\n—— 海拉"),
            "collection-wild-gifts" => (id,
                english ? "Gifts of the Wild" : traditional ? "荒野的饋贈" : "荒野的馈赠",
                (english ? "A survey of Stanton's surface ecology." : traditional ? "斯坦頓星球地表生態調查" : "斯坦顿星球地表生态调查") + "\n—— 海拉"),
            "collection-home-grown" => (id,
                english ? "Home Grown" : traditional ? "人工種植" : "人工种植",
                (english ? "Cash crops of the Pyro settlements." : traditional ? "派羅聚居地的經濟作物" : "派罗聚居地的经济作物") + "\n—— 海拉"),
            "collection-mind-mushrooms" => (id,
                english ? "Mind the Mushrooms" : traditional ? "先菌子後小人" : "先菌子后小人",
                (english ? "Don't eat random mushrooms, even in Levski." : traditional ? "不要亂吃菌子，哪怕你在列夫斯基" : "不要乱吃菌子，哪怕你在列夫斯基") + "\n—— 海拉"),
            "collection-botanist" => (id,
                english ? "Botanist" : traditional ? "植物學家" : "植物学家",
                (english ? "You know how to gather, grow and cook every plant." : traditional ? "你已充分了解各種植物的採集、種植與烹飪方法。" : "你已充分了解各种植物的采集，种植与烹饪方法。") + "\n—— 海拉"),
            "collection-rock-breaker" => (id,
                english ? "Rock Breaker" : traditional ? "敲碎石頭" : "敲碎石头",
                (english ? "Watch your mining power." : traditional ? "注意你的採礦功率" : "注意你的采矿功率") + "\n—— 海拉"),
            "collection-more-power" => (id,
                english ? "More Power" : traditional ? "加大功率" : "加大功率",
                (english ? "You'll need a bigger laser." : traditional ? "需要更大的雷射器" : "需要更大的激光器") + "\n—— 海拉"),
            "collection-orbital-laser" => (id,
                english ? "Orbital Laser" : traditional ? "軌道雷射" : "轨道激光",
                (english ? "Nobody farms the wasteland, until somebody does." : traditional ? "荒地無人耕，一耕有人爭" : "荒地无人耕，一耕有人争") + "\n—— 海拉"),
            "collection-geologist" => (id,
                english ? "Geologist" : traditional ? "地質學家" : "地质学家",
                (english ? "You know every ore's nature, how to mine it, and how to cook it." : traditional ? "你已充分了解各種礦石的性質、開掘與烹飪方法。" : "你已充分了解各种矿石的性质，开掘与烹饪方法。") + "\n—— 海拉"),
            JourneyAchievementPolicy.NarrowEscapeId => (id,
                english ? "Narrow Escape" : traditional ? "死裡逃生" : "死里逃生",
                english ? "Good to see the stars again." : traditional ? "還能看見星星，真好。" : "还能看见星星，真好。"),
            JourneyAchievementPolicy.LastDrinkId => (id,
                english ? "One for the Road" : traditional ? "最後一杯" : "最后一杯",
                english ? "Don't drink the ship, don't fly the drink." : traditional ? "喝船不開酒，開酒不喝船" : "喝船不开酒，开酒不喝船"),
            JourneyAchievementPolicy.FatalCollisionId => (id,
                english ? "Stanton Transit Reminds You" : traditional ? "斯坦頓交通委提醒您" : "斯坦顿交通委提醒您",
                (english ? "Fly sloppy, and insurance weeps." : traditional ? "行船不規範，保險兩行淚" : "行船不规范，保险两行泪") + "\n—— S.G.Winterlight"),
            JourneyAchievementPolicy.FirstDeathId => (id,
                english ? "Welcome to Star Citizen" : traditional ? "歡迎來到星際公民" : "欢迎来到星际公民",
                (english ? "Everyone has a first time." : traditional ? "誰還沒有個第一次呢？" : "谁还没有个第一次呢？") + "\n—— 千禧"),
            ContractAchievementPolicy.GauntletGraduate => (id, english ? "Honor Graduate" : traditional ? "優秀畢業生" : "优秀毕业生", ""),
            var stageId when stageId.StartsWith("contract-gauntlet-", StringComparison.Ordinal) &&
                ContractAchievementPolicy.IsAward(stageId) => (id,
                    english ? $"Combat Gauntlet · {stageId[^1]}" : traditional ? $"戰鬥試煉·{stageId[^1]}" : $"战斗试炼·{stageId[^1]}", ""),
            "contract-first" => (id,english ? "Open for Business" : traditional ? "開張大吉" : "开张大吉", ""),
            "contract-total-10" => (id, english ? "Old Hand" : traditional ? "熟門熟路" : "熟门熟路", ""),
            "contract-total-50" => (id, english ? "Contract Regular" : traditional ? "接單能手" : "接单能手", ""),
            "contract-total-100" => (id, english ? "Reliable Contractor" : traditional ? "靠譜承包人" : "靠谱承包人", ""),
            "contract-total-500" => (id, english ? "Gold Contractor" : "金牌承包人", ""),
            "contract-tsg-lead" => (id, english ? "TSG · Leader" : traditional ? "打擊群·領隊" : "打击群·领队", ""),
            "contract-tsg-complete" => (id, english ? "TSG · Triumph" : traditional ? "打擊群·凱旋" : "打击群·凯旋", ""),
            "contract-tsg-swift" => (id, StarBridge.Desktop.LeaderboardPlaceText.AchievementName(StarBridge.HostRuntime.Achievements.SwiftTrack.Tsg, english, traditional), ""),
            "contract-tsg-veteran" => (id, english ? "Strike Group Veteran" : traditional ? "打擊群·老兵" : "打击群·老兵", ""),
            "contract-hyperion-open" => (id, english ? "Hyperion: Unsealed" : traditional ? "海伯利安·啟封" : "海伯利安·启封", ""),
            "contract-hyperion-lead" => (id, english ? "Hyperion: In Charge" : traditional ? "海伯利安·主事" : "海伯利安·主事", ""),
            "contract-hyperion-deathless" => (id, english ? "Hyperion: Unscathed" : traditional ? "海伯利安·無損" : "海伯利安·无损", ""),
            "contract-hyperion-swift" => (id, StarBridge.Desktop.LeaderboardPlaceText.AchievementName(StarBridge.HostRuntime.Achievements.SwiftTrack.Hyperion, english, traditional), ""),
            "contract-hyperion-veteran" => (id, english ? "Hyperion Veteran" : traditional ? "海伯利安·老手" : "海伯利安·老手", ""),
            "contract-orison-complete" => (id, english ? "Siege of Orison: Relief" : traditional ? "奧里森之圍·解圍" : "奥里森之围·解围", ""),
            "contract-orison-deathless" => (id, english ? "Siege of Orison: Unbroken" : traditional ? "奧里森之圍·屹立" : "奥里森之围·屹立", ""),
            "contract-orison-swift" => (id, StarBridge.Desktop.LeaderboardPlaceText.AchievementName(StarBridge.HostRuntime.Achievements.SwiftTrack.Orison, english, traditional), ""),
            "contract-orison-veteran" => (id, english ? "Siege of Orison: Watchkeeper" : traditional ? "奧里森之圍·守望者" : "奥里森之围·守望者", ""),
            "contract-tsg-deathless" => (id, english ? "TSG · Undying" : traditional ? "打擊群·不滅" : "打击群·不灭", ""),
            "journey-lorville" => (id, english ? "Lorville Dusk" : traditional ? "羅威爾黃昏" : "罗威尔黄昏", english ? "Dusk lingers; the towers stand like mountains" : traditional ? "夕照未盡，塔影如山" : "夕照未尽，塔影如山"),
            "journey-area18" => (id, english ? "Neon Area18" : traditional ? "霓虹十八區" : "霓虹十八区", english ? "The city that never dims" : traditional ? "燈火通明，不眠不休" : "灯火通明，不眠不休"),
            "journey-orison" => (id, english ? "Orison Above the Clouds" : traditional ? "雲上奧里森" : "云上奥里森", english ? "A city afloat on a sea of cloud" : traditional ? "雲海之上，自有人間" : "云海之上，自有人间"),
            "journey-new-babbage" => (id, english ? "Snowfall over New Babbage" : traditional ? "雪落新巴貝奇" : "雪落新巴贝奇", english ? "Snow falls quietly; the lights come on to meet you" : traditional ? "雪落無聲，燈火相迎" : "雪落无声，灯火相迎"),
            "journey-stanton" => (id, english ? "Stanton Pilgrimage" : traditional ? "巡禮斯坦頓" : "巡礼斯坦顿", english ? "Four cities reached; the stars are home" : traditional ? "四城皆至，星海為家" : "四城皆至，星海为家"),
            "journey-levski" => (id, english ? "Levski in the Rock" : traditional ? "岩中列夫斯基" : "岩中列夫斯基", english ? "Deep in the rock, the lights still burn" : traditional ? "岩壁深處，自有燈火" : "岩壁深处，自有灯火"),
            "journey-pyro-majors" => (id, english ? "First Steps in Pyro" : traditional ? "初探派羅" : "初探派罗", english ? "A lawless star, first seen up close" : traditional ? "無主之地，初見火光" : "无主之地，初见火光"),
            "journey-pyro-all" => (id, english ? "Walker of the Fire Sea" : traditional ? "火海行者" : "火海行者", english ? "Across the sea of fire, every harbour known" : traditional ? "火海茫茫，處處留航" : "火海茫茫，处处留航"),
            "journey-grimhex" => (id, english ? "Lawless Grim HEX" : traditional ? "法外六角灣" : "法外六角湾", english ? "A hidden reef in the ring, a harbour of its own" : traditional ? "環中暗礁，自成一港" : "环中暗礁，自成一港"),
            "hangar-home" => ("home", english ? "Fleet Builder" : traditional ? "艦隊成軍" : "舰队成军", english ? "And all I ask is a tall ship\nand a star to steer her by;" : traditional ? "滿船清夢壓星河" : "满船清梦压星河"),
            "hangar-collection" => ("collection", english ? "Model Collector" : traditional ? "型號收藏家" : "型号收藏家", english ? "I am a part of all\nthat I have met;" : traditional ? "星河欲轉千帆舞" : "星河欲转千帆舞"),
            "hangar-paths" => ("paths", english ? "Every Role Covered" : traditional ? "全能機庫" : "全能机库", english ? "I dwell in Possibility -" : traditional ? "大海從魚躍，長空任鳥飛" : "大海从鱼跃，长空任鸟飞"),
            _ => ("first-entry", english ? "First Light" : "初入星海", english ? "Look’d up in perfect silence\nat the stars" : traditional ? "星漢燦爛，若出其裏" : "星汉灿烂，若出其里")
        };
        _name = name + (rank > 0 ? " · " + StarBridge.Core.Achievements.HangarAchievementPolicy.Roman(rank) : ""); _memory = memory;
        if (StarBridge.Core.Achievements.ContractAchievementPolicy.IsAward(id)) _memory = record?.For(_locale) ?? "";
        // Every bundled artwork ships an earned/locked pair; a missing locked
        // image falls back to the shared first-entry locked art.
        var rankedArt = id is "hangar-home" or "hangar-collection" or "hangar-paths";
        var artRank = rank is >= 1 and <= 5 ? rank : 1;
        _earned = Load(rankedArt ? $"{prefix}-{artRank}.png" : prefix + "-earned.png");
        _locked = Load(prefix + "-locked.png") ??
            (id is CollectionAchievementPolicy.PearlId ? Load("journey-fatal-collision-locked.png") : null) ??
            Load("first-entry-locked.png");
        if (id.StartsWith("scm-", StringComparison.Ordinal) && displayName is not null)
        {
            var key = ScmAchievementKey.FromDisplayTitle(scmType, displayName);
            _name = id == "scm-summary" ? displayName :
                ScmAchievementNames.Resolve(key, displayName, english ? "en" : traditional ? "zh-TW" : "zh-CN")
                    .Replace('\n', ' ').Replace('\t', ' ');
            _memory = "";
            _earned = LoadLocal(localImagePath);
            _locked = LoadLocal(localImagePath?.Replace("-512.webp", "-locked-512.webp", StringComparison.Ordinal));
        }
        if (_summaryCount > 0)
        {
            _name = SummaryName(_summaryCount);
            _memory = english ? "See them in the achievement centre" : "到成就中心查看";
            _earned = null; _locked = null;
        }
        CelebrationProgress? progress = null;
        if (progressTotal > 1 && progressDone >= 1 && progressDone < progressTotal)
        {
            // D503: an unfinished achievement's step: grey card, step count instead of rarity and points.
            progress = new(progressDone, progressTotal);
            _memory = $"{progressDone} / {progressTotal}" + (string.IsNullOrWhiteSpace(progressStep) ? "" : " · " + progressStep);
            RarityLine = "";
            points = null;
        }
        _appearance = CelebrationCardAppearances.Create(appearanceId, new(
            light, reduced, english, traditional, _name, _memory, RarityLine,
            _earned, _locked, _summaryCount, SummaryName, quality, points, progress, mirrored));
        System.Windows.Automation.AutomationProperties.SetName(this,
            (progress is null ? english ? "Achievement unlocked: " : "成就已解锁：" :
                english ? "Achievement in progress: " : "成就进行中：") + _name);
    }
    // D503 step text: the place just reached, or which run this was. Pyro stations stay unnamed.
    internal static string ProgressStep(string? locale, StarBridge.HostRuntime.Achievements.AchievementProgress progress)
    {
        locale ??= CultureInfo.CurrentUICulture.Name;
        var english = locale.StartsWith("en", StringComparison.OrdinalIgnoreCase);
        var traditional = locale.StartsWith("zh-TW", StringComparison.OrdinalIgnoreCase);
        if (progress.Place is null) return english ? $"Run {progress.Done} complete" : traditional ? $"完成第 {progress.Done} 次" : $"完成第 {progress.Done} 次";
        var place = progress.Place switch
        {
            "lorville" => english ? "Lorville" : traditional ? "羅威爾" : "罗威尔",
            "area18" => english ? "Area18" : traditional ? "十八區" : "十八区",
            "orison" => english ? "Orison" : traditional ? "奧瑞森" : "奥瑞森",
            "new-babbage" => english ? "New Babbage" : traditional ? "新巴貝奇" : "新巴贝奇",
            _ => english ? "a new station" : traditional ? "新站點" : "新站点"
        };
        return english ? $"Reached {place}" : traditional ? $"已到達 {place}" : $"已到达 {place}";
    }
    private bool English => _locale.StartsWith("en", StringComparison.OrdinalIgnoreCase);
    private bool Traditional => _locale.StartsWith("zh-TW", StringComparison.OrdinalIgnoreCase);
    internal string AppearanceId => _appearance.Id;
    internal ICelebrationCardAppearance Appearance => _appearance;
    internal double EntryMilliseconds => _appearance.EntryMilliseconds;
    internal double LifetimeMilliseconds => EntryMilliseconds + _appearance.HoldDurationMilliseconds + _appearance.ExitMilliseconds;
    internal bool HasArtwork => _earned is not null && _locked is not null;
    internal string Memory => _memory;
    internal string RarityLine { get; }
    private string SummaryName(int count) => English ? $"{count} more SCM achievement{(count == 1 ? "" : "s")} unlocked" :
        Traditional ? $"另有 {count} 個 SCM 成就已解鎖" : $"另有 {count} 个 SCM 成就已解锁";

    internal int SummaryCountAt(double elapsed) => _appearance.SummaryCountAt(elapsed);

    private string DescribeRarity(bool scm, string? tier, int? basisPoints)
    {
        if (scm) return tier switch
        {
            "RARE" => English ? "Rare" : "稀有",
            "EPIC" => English ? "Epic" : Traditional ? "史詩" : "史诗",
            "LEGENDARY" => English ? "Legendary" : Traditional ? "傳說" : "传说",
            _ => ""
        };

        var label = tier switch
        {
            "rare" => English ? "Rare" : "稀有",
            "veryRare" => English ? "Ultra rare" : Traditional ? "極稀有" : "极稀有",
            _ => ""
        };
        if (basisPoints is not (>= 0 and <= 10000)) return label;
        var percent = (basisPoints.Value / 100d).ToString("0.0", CultureInfo.InvariantCulture);
        var ratio = English
            ? basisPoints < 10 ? "Earned by fewer than 0.1% of players" : $"Earned by {percent}% of players"
            : (basisPoints < 10 ? (Traditional ? "少於 0.1%" : "少于 0.1%") : $"{percent}%") +
                (Traditional ? " 的玩家獲得" : " 的玩家获得");
        return label.Length == 0 ? ratio : label + " · " + ratio;
    }
    internal static ImageSource? Load(string file, string folder = "Achievements")
    {
        try
        {
            var image = new BitmapImage(new Uri($"pack://application:,,,/StarBridge.OverlayRuntime.Windows;component/Assets/{folder}/{file}"));
            image.Freeze(); return image;
        }
        catch { return null; } // An optional image never suppresses the achievement text.
    }
    private static ImageSource? LoadLocal(string? relative)
    {
        // Only bundled artwork, never ImageUrl, a URI, an arbitrary file or a WIC network codec.
        // SCM holiday, daily and limited-event art (daily/event added for 0.7.3 build 105).
        if (relative is null || !(relative.StartsWith("Assets/Achievements/scm-holiday-", StringComparison.Ordinal) ||
            relative.StartsWith("Assets/Achievements/scm-daily-", StringComparison.Ordinal) ||
            relative.StartsWith("Assets/Achievements/scm-event-", StringComparison.Ordinal)) ||
            !relative.EndsWith("-512.webp", StringComparison.Ordinal) || relative.Contains("..") || relative.Contains('\\') ||
            relative["Assets/Achievements/".Length..].Contains('/')) return null;
        try
        {
            using var bitmap = SkiaSharp.SKBitmap.Decode(System.IO.Path.Combine(AppContext.BaseDirectory, relative));
            if (bitmap is null) return null;
            using var converted = bitmap.Copy(SkiaSharp.SKColorType.Bgra8888);
            var image = BitmapSource.Create(converted.Width, converted.Height, 96, 96, PixelFormats.Pbgra32, null,
                converted.GetPixels(), converted.ByteCount, converted.RowBytes);
            image.Freeze(); return image;
        }
        catch { return null; }
    }
}
