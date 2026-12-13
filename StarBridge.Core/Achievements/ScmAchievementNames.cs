using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace StarBridge.Core.Achievements;

public static class ScmAchievementNames
{
    internal sealed record Name(string ZhTw, string En);
    internal sealed record TextTranslation(string Source, string SourceHash, string ZhTw, string En);
    internal sealed record Entry(string? ScmId, string Group, string Title, string TitleHash, Name Name,
        TextTranslation? Condition, TextTranslation? Description);

    internal static IReadOnlyList<Entry> Entries { get; } =
    [
        new(null, "HOLIDAY", "新春快乐", "53a2c86a87a68fbe", new("新春快樂", "Happy New Year"),
            new("于春节期间登录", "caaaed30568a3928", "於春節期間登入", "Log in during the Spring Festival"), null),
        new(null, "HOLIDAY", "辞旧迎新", "4ac34a89446c883e", new("辭舊迎新", "Out with the Old"),
            new("于除夕夜登录", "17fb65bc51420ed9", "於除夕夜登入", "Log in on Lunar New Year's Eve"), null),
        new(null, "HOLIDAY", "花灯初上", "f958f7d98ea45736", new("花燈初上", "Lanterns Aglow"),
            new("于元宵节登录", "fbef4c4dc8b563fb", "於元宵節登入", "Log in on the Lantern Festival"), null),
        new(null, "HOLIDAY", "粽情端午", "0e528d1dd57705f2", new("粽情端午", "Dragon Boat Festival"),
            new("于端午节登录", "f976c534bc24b0ed", "於端午節登入", "Log in on the Dragon Boat Festival"), null),
        new(null, "HOLIDAY", "鹊桥相会", "25a1c1682ae6524f", new("鵲橋相會", "Magpie Bridge Reunion"),
            new("于七夕节登录", "6d925c723005f9a3", "於七夕節登入", "Log in on Qixi"), null),
        new(null, "HOLIDAY", "月圆人团圆", "8fdb7f3f57236083", new("月圓人團圓", "Full Moon Reunion"),
            new("于中秋节登录", "1e7dd432391452a2", "於中秋節登入", "Log in on the Mid-Autumn Festival"), null),
        new(null, "HOLIDAY", "腊八寒冬", "a8e5f0cc6333d29a", new("臘八寒冬", "Laba Winter"),
            new("于腊八节登录", "49b04f21e9c45d8f", "於臘八節登入", "Log in on the Laba Festival"), null),
        new(null, "HOLIDAY", "新年新气象", "62dca2177400f4c4", new("新年新氣象", "New Year, New Start"),
            new("于元旦登录", "101097383f8870d1", "於元旦登入", "Log in on New Year's Day"), null),
        new(null, "HOLIDAY", "星际有情人", "a29a50b55160e4f6", new("星際有情人", "Star-Crossed Lovers"),
            new("于情人节登录", "9bfad27b0cfa2c22", "於情人節登入", "Log in on Valentine's Day"), null),
        new(null, "HOLIDAY", "星际整蛊师", "da77ea3b85037387", new("星際整蠱師", "Interstellar Prankster"),
            new("于愚人节登录", "432faab12e1578c1", "於愚人節登入", "Log in on April Fools' Day"), null),
        new(null, "HOLIDAY", "星际劳模", "67014b814496dd7a", new("星際勞模", "Interstellar Model Worker"),
            new("于劳动节登录", "d67835a0faef1a59", "於勞動節登入", "Log in on Labour Day"), null),
        new(null, "HOLIDAY", "童心未泯", "673b02fc63cf64d1", new("童心未泯", "Young at Heart"),
            new("于儿童节登录", "c8a435834bc83ca6", "於兒童節登入", "Log in on Children's Day"), null),
        new(null, "HOLIDAY", "星际鬼才", "2a12469a9c099f18", new("星際鬼才", "Interstellar Mastermind"),
            new("在万圣节登录，Trick or Treat!", "c3b8b3929f707fa3", "在萬聖節登入，Trick or Treat!", "Log in on Halloween. Trick or treat!"), null),
        new(null, "HOLIDAY", "星际圣诞", "f453a760a9ed441c", new("星際聖誕", "Interstellar Christmas"),
            new("于圣诞节登录", "cffc673d006f9715", "於聖誕節登入", "Log in on Christmas Day"), null),
        new(null, "HOLIDAY", "登高望远", "a0ee5df982d35974", new("登高望遠", "Double Ninth Heights"),
            new("在重阳节登录，遍插茱萸", "33db7d4ecb05b5a1", "在重陽節登入，遍插茱萸", "Log in on the Double Ninth Festival and wear a sprig of dogwood"), null),
        new(null, "HOLIDAY", "国庆节", "0aaf1f62f7a179c2", new("國慶節", "National Day"),
            new("在国庆节登录，为祖国庆生", "70b4c50bd3432dce", "在國慶節登入，為祖國慶生", "Log in on National Day to celebrate the nation's birthday"), null),
        new(null, "EVENT_LIMITED", "春节欢庆", "09a56aaea7f655cb", new("春節歡慶", "Spring Festival Cheer"),
            new("参与2026年春节机器人QQ机器人签到活动!", "074539f41808ce31", "參與2026年春節機器人QQ機器人簽到活動！", "Join the 2026 Spring Festival QQ bot check-in event!"), null),
        new(null, "EVENT_LIMITED", "春节精英", "b0b282414229082e", new("春節精英", "Spring Festival Elite"),
            new("2026年春节签到活动累计签到排名前10%", "c586d2457591914e", "2026年春節簽到活動累計簽到排名前10%", "Finish in the top 10% of total check-ins in the 2026 Spring Festival event"), null),
        new(null, "EVENT_LIMITED", "签到达人", "6608669d70a1ecb2", new("簽到達人", "Daily Check-in Pro"),
            new("2026年春节签到活动中连续签到天数达到28天及以上", "b7c80b237215cc04", "2026年春節簽到活動中連續簽到天數達到28天及以上", "Check in 28 days in a row or more in the 2026 Spring Festival event"), null),
        new(null, "NORMAL|SPECIAL", "萌新启航", "a3fc36f1c85ca843", new("萌新啟航", "Rookie Launch"),
            new("注册账号30天", "d334df36538f1142", "註冊帳號30天", "Account registered for 30 days"), null),
        new(null, "NORMAL|SPECIAL", "中登", "e0e65ca7016281d1", new("中登", "Seasoned Pilot"),
            new("注册账号90天", "b2e53748065e3c9c", "註冊帳號90天", "Account registered for 90 days"), null),
        new(null, "NORMAL|SPECIAL", "纵横星海", "851f394204351914", new("縱橫星海", "Master of the Stars"),
            new("注册账号365天", "4b450f561867b0a5", "註冊帳號365天", "Account registered for 365 days"), null),
        new(null, "NORMAL|SPECIAL", "攻略新手", "6a1e4d28244ff0f4", new("攻略新手", "Guide Novice"),
            new("累计提交10次通过审核的物品攻略", "67cd6678545bd8ca", "累計提交10次通過審核的物品攻略", "Submit 10 approved item guides"), null),
        new(null, "NORMAL|SPECIAL", "攻略达人", "814a0ad1ab4a5e09", new("攻略達人", "Guide Expert"),
            new("累计提交50次通过审核的物品攻略", "22e1fadd0eeb6eae", "累計提交50次通過審核的物品攻略", "Submit 50 approved item guides"), null),
        new(null, "NORMAL|SPECIAL", "攻略大师", "0d4bc336e33164a3", new("攻略大師", "Guide Master"),
            new("累计提交100次通过审核的物品攻略", "58ab6685761a89a0", "累計提交100次通過審核的物品攻略", "Submit 100 approved item guides"), null),
        new(null, "NORMAL|SPECIAL", "初涉商海", "c62bdc3b517c136f", new("初涉商海", "First Trade"),
            new("累计完成10笔交易订单", "88bf415c9ea5255b", "累計完成10筆交易訂單", "Complete 10 trade orders"), null),
        new(null, "NORMAL|SPECIAL", "商业精英", "1385056e814b5742", new("商業精英", "Business Elite"),
            new("累计完成50笔交易订单", "4247ef6b20fc1cf0", "累計完成50筆交易訂單", "Complete 50 trade orders"), null),
        new(null, "NORMAL|SPECIAL", "商业大亨", "ae4ceab7b04a7287", new("商業大亨", "Business Tycoon"),
            new("累计完成100笔交易订单", "f81e8f832f3d1305", "累計完成100筆交易訂單", "Complete 100 trade orders"), null),
        new(null, "NORMAL|SPECIAL", "猎头帮", "187cd22a414fc8f8", new("獵頭幫", "Headhunters"),
            new("累计卖出10个头部物品", "0f04a547f4f4a53f", "累計賣出10個頭部物品", "Sell 10 head items"), null),
        new(null, "NORMAL|SPECIAL", "猎头帮首脑", "85d6f28c5faf89e4", new("獵頭幫首腦", "Headhunter Boss"),
            new("累计卖出100个头部物品", "78c9f39394ded36e", "累計賣出100個頭部物品", "Sell 100 head items"), null),
    ];

    private static readonly Dictionary<ScmAchievementKey, Entry> ByKey = Entries.ToDictionary(
        row => ScmAchievementKey.FromDisplayTitle(row.Group == ScmAchievementKey.Daily ? "NORMAL" : row.Group, row.Title));

    private static Entry? Find(ScmAchievementKey key)
    {
        foreach (var candidate in key.Candidates())
            if (ByKey.TryGetValue(candidate, out var row))
                return row;
        return null;
    }

    public static string Resolve(ScmAchievementKey key, string sourceTitle, string language)
    {
        var row = Find(key);
        // Fingerprint of the lookup key title: punctuation variants share a translation (review R1).
        return row is not null && row.TitleHash == SourceHash(key.Title)
            ? Localize(row.Name.ZhTw, row.Name.En, language) ?? sourceTitle
            : sourceTitle;
    }

    internal static string ResolveCondition(ScmAchievementKey key, string sourceCondition, string language)
    {
        var displayCondition = DisplayText(sourceCondition);
        var translation = Find(key)?.Condition;
        return translation is not null && translation.SourceHash == SourceHash(displayCondition)
            ? Localize(translation.ZhTw, translation.En, language) ?? displayCondition
            : displayCondition;
    }

    private static string? Localize(string zhTw, string en, string language) =>
        language.Equals("zh-TW", StringComparison.OrdinalIgnoreCase) ||
        language.Equals("zh-Hant", StringComparison.OrdinalIgnoreCase) ||
        language.StartsWith("zh-Hant-", StringComparison.OrdinalIgnoreCase)
            ? zhTw
            : language.Equals("en", StringComparison.OrdinalIgnoreCase) ||
              language.StartsWith("en-", StringComparison.OrdinalIgnoreCase) ? en : null;

    // Same display cleanup as scmDisplayText in Flutter. The source fingerprint
    // uses the displayed condition and the unnormalized display title respectively.
    internal static string DisplayText(string source) =>
        Regex.Replace(Regex.Replace(source, @"(登[录錄入])(?:网站|網站)", "$1"),
            @"\b(log(?:ging)? ?in|logged in|sign(?:ing)? ?in|signed in) (?:to|into|on|at) (?:the )?(?:web)?site\b",
            "$1", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.ECMAScript);

    internal static string SourceHash(string text) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text)))[..16].ToLowerInvariant();
}
