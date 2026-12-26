using System.Collections.Frozen;

namespace StarBridge.Core.Achievements;

[System.Text.Json.Serialization.JsonConverter(typeof(AchievementQualityConverter))]
public enum AchievementQuality { Steel, Cyan, Gold, Red }

public sealed class AchievementQualityConverter : System.Text.Json.Serialization.JsonStringEnumConverter<AchievementQuality>
{
    public AchievementQualityConverter() : base(System.Text.Json.JsonNamingPolicy.CamelCase) { }
}

public static class AchievementQualityPolicy
{
    // Kept in sync with achievement_points.dart by the Core regression suite.
    internal static readonly FrozenDictionary<string, AchievementQuality> Own =
        new Dictionary<string, AchievementQuality>(StringComparer.Ordinal)
        {
            ["first-entry"] = AchievementQuality.Steel,
            ["journey-fatal-collision"] = AchievementQuality.Steel,
            [CollectionAchievementPolicy.PearlId] = AchievementQuality.Cyan,
            [CollectionAchievementPolicy.GunsId] = AchievementQuality.Red,
            ["collection-dog-handler"] = AchievementQuality.Steel,
            ["collection-worm-slayer"] = AchievementQuality.Steel,
            ["collection-hunter"] = AchievementQuality.Steel,
            [CollectionItemPolicy.ZoologistId] = AchievementQuality.Cyan,
            ["collection-wild-gifts"] = AchievementQuality.Steel,
            ["collection-home-grown"] = AchievementQuality.Steel,
            ["collection-mind-mushrooms"] = AchievementQuality.Steel,
            [CollectionItemPolicy.BotanistId] = AchievementQuality.Cyan,
            ["collection-rock-breaker"] = AchievementQuality.Cyan,
            ["collection-more-power"] = AchievementQuality.Cyan,
            ["collection-orbital-laser"] = AchievementQuality.Cyan,
            [CollectionItemPolicy.GeologistId] = AchievementQuality.Gold,
            ["journey-first-death"] = AchievementQuality.Steel,
            ["journey-last-drink"] = AchievementQuality.Steel,
            ["journey-narrow-escape"] = AchievementQuality.Red,
            ["journey-lorville"] = AchievementQuality.Steel,
            ["journey-area18"] = AchievementQuality.Steel,
            ["journey-orison"] = AchievementQuality.Steel,
            ["journey-new-babbage"] = AchievementQuality.Steel,
            ["journey-stanton"] = AchievementQuality.Cyan,
            ["journey-grimhex"] = AchievementQuality.Steel,
            ["journey-levski"] = AchievementQuality.Cyan,
            ["journey-pyro-majors"] = AchievementQuality.Cyan,
            ["journey-pyro-all"] = AchievementQuality.Gold,
            ["contract-first"] = AchievementQuality.Steel,
            ["contract-total-10"] = AchievementQuality.Steel,
            ["contract-total-50"] = AchievementQuality.Cyan,
            ["contract-total-100"] = AchievementQuality.Gold,
            ["contract-total-500"] = AchievementQuality.Gold,
            ["contract-tsg-complete"] = AchievementQuality.Cyan,
            ["contract-tsg-lead"] = AchievementQuality.Cyan,
            ["contract-tsg-swift"] = AchievementQuality.Gold,
            ["contract-tsg-deathless"] = AchievementQuality.Gold,
            ["contract-tsg-veteran"] = AchievementQuality.Gold,
            ["contract-hyperion-open"] = AchievementQuality.Cyan,
            ["contract-hyperion-lead"] = AchievementQuality.Cyan,
            ["contract-hyperion-deathless"] = AchievementQuality.Gold,
            ["contract-hyperion-swift"] = AchievementQuality.Gold,
            ["contract-hyperion-veteran"] = AchievementQuality.Gold,
            ["contract-orison-complete"] = AchievementQuality.Cyan,
            ["contract-orison-deathless"] = AchievementQuality.Gold,
            ["contract-orison-swift"] = AchievementQuality.Gold,
            ["contract-orison-veteran"] = AchievementQuality.Gold,
            ["contract-gauntlet-1"] = AchievementQuality.Steel,
            ["contract-gauntlet-2"] = AchievementQuality.Steel,
            ["contract-gauntlet-3"] = AchievementQuality.Steel,
            ["contract-gauntlet-4"] = AchievementQuality.Steel,
            ["contract-gauntlet-5"] = AchievementQuality.Cyan,
            ["contract-gauntlet-6"] = AchievementQuality.Cyan,
            ["contract-gauntlet-7"] = AchievementQuality.Gold,
            ["contract-gauntlet-8"] = AchievementQuality.Gold,
            ["contract-gauntlet-graduate"] = AchievementQuality.Gold,
        }.ToFrozenDictionary(StringComparer.Ordinal);

    internal static readonly FrozenDictionary<string, AchievementQuality[]> Series =
        new Dictionary<string, AchievementQuality[]>(StringComparer.Ordinal)
        {
            ["hangar-home"] = [AchievementQuality.Steel, AchievementQuality.Steel, AchievementQuality.Cyan, AchievementQuality.Cyan, AchievementQuality.Gold],
            ["hangar-collection"] = [AchievementQuality.Steel, AchievementQuality.Steel, AchievementQuality.Cyan, AchievementQuality.Cyan, AchievementQuality.Gold],
            ["hangar-paths"] = [AchievementQuality.Steel, AchievementQuality.Steel, AchievementQuality.Cyan, AchievementQuality.Cyan, AchievementQuality.Gold],
        }.ToFrozenDictionary(StringComparer.Ordinal);

    internal static readonly FrozenDictionary<string, FrozenDictionary<string, AchievementQuality>> Scm =
        new Dictionary<string, FrozenDictionary<string, AchievementQuality>>(StringComparer.Ordinal)
        {
            ["HOLIDAY"] = new Dictionary<string, AchievementQuality>(StringComparer.Ordinal)
            {
                ["新春快乐"] = AchievementQuality.Gold,
                ["辞旧迎新"] = AchievementQuality.Gold,
                ["花灯初上"] = AchievementQuality.Gold,
                ["粽情端午"] = AchievementQuality.Gold,
                ["鹊桥相会"] = AchievementQuality.Gold,
                ["月圆人团圆"] = AchievementQuality.Gold,
                ["腊八寒冬"] = AchievementQuality.Gold,
                ["新年新气象"] = AchievementQuality.Gold,
                ["星际有情人"] = AchievementQuality.Gold,
                ["星际整蛊师"] = AchievementQuality.Gold,
                ["星际劳模"] = AchievementQuality.Gold,
                ["童心未泯"] = AchievementQuality.Gold,
                ["星际鬼才"] = AchievementQuality.Gold,
                ["星际圣诞"] = AchievementQuality.Gold,
                ["登高望远"] = AchievementQuality.Gold,
                ["国庆节"] = AchievementQuality.Gold,
            }.ToFrozenDictionary(StringComparer.Ordinal),
            ["EVENT_LIMITED"] = new Dictionary<string, AchievementQuality>(StringComparer.Ordinal)
            {
                ["春节欢庆"] = AchievementQuality.Steel,
                ["春节精英"] = AchievementQuality.Cyan,
                ["签到达人"] = AchievementQuality.Cyan,
            }.ToFrozenDictionary(StringComparer.Ordinal),
            ["NORMAL|SPECIAL"] = new Dictionary<string, AchievementQuality>(StringComparer.Ordinal)
            {
                ["萌新启航"] = AchievementQuality.Steel,
                ["中登"] = AchievementQuality.Cyan,
                ["纵横星海"] = AchievementQuality.Gold,
                ["攻略新手"] = AchievementQuality.Steel,
                ["攻略达人"] = AchievementQuality.Cyan,
                ["攻略大师"] = AchievementQuality.Gold,
                ["初涉商海"] = AchievementQuality.Steel,
                ["商业精英"] = AchievementQuality.Cyan,
                ["商业大亨"] = AchievementQuality.Gold,
                ["猎头帮"] = AchievementQuality.Steel,
                ["猎头帮首脑"] = AchievementQuality.Cyan,
            }.ToFrozenDictionary(StringComparer.Ordinal),
            [ScmAchievementKey.Hidden] = new Dictionary<string, AchievementQuality>().ToFrozenDictionary(),
        }.ToFrozenDictionary(StringComparer.Ordinal);

    internal static (string? Group, AchievementQuality Quality) MatchScm(ScmAchievementKey key)
    {
        foreach (var candidate in key.Candidates())
            if (Scm.TryGetValue(candidate.Group!, out var group) && group.TryGetValue(candidate.Title, out var quality))
                return (candidate.Group, quality);
        return (null, AchievementQuality.Steel);
    }

    public static (AchievementQuality? Quality, int? CitizenPoints) Resolve(
        string id, int rank = 0, string? scmTitle = null, string? scmType = null)
    {
        if (id == "scm-summary") return (null, null);
        if (id.StartsWith("scm-", StringComparison.Ordinal))
            return (MatchScm(ScmAchievementKey.FromDisplayTitle(scmType, scmTitle ?? "")).Quality, null);

        (id, rank) = NormalizeHangar(id, rank);
        // An out-of-range level is unknown, like an unknown id: steel, no points (review R1).
        if (Series.TryGetValue(id, out var levels))
            return rank is >= 1 and <= 5 ? WithPoints(levels[rank - 1]) : (AchievementQuality.Steel, null);
        return Own.TryGetValue(id, out var quality) ? WithPoints(quality) : (AchievementQuality.Steel, null);
    }

    public static (string Id, int Rank) NormalizeHangar(string id, int rank)
    {
        if (id.Length > 2 && id[^2] == '-' && id[^1] is >= '1' and <= '5' && Series.ContainsKey(id[..^2]))
            return (id[..^2], id[^1] - '0');
        return (id, rank);
    }

    private static (AchievementQuality?, int?) WithPoints(AchievementQuality quality) =>
        (quality, PointsFor(quality));

    public static int PointsFor(AchievementQuality quality) => quality switch
    {
        AchievementQuality.Red => 3000,
        AchievementQuality.Gold => 1500,
        AchievementQuality.Cyan => 600,
        _ => 250
    };
}
