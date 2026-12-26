using System.Text.RegularExpressions;
using StarBridge.Core.Achievements;

namespace StarBridge.Core.Tests;

internal static class AchievementQualityPolicyTests
{
    internal static void RunAll()
    {
        if (System.Text.Json.JsonSerializer.Serialize(AchievementQuality.Red) != "\"red\"" ||
            AchievementQualityPolicy.PointsFor(AchievementQuality.Red) != 3000)
            throw new InvalidOperationException("Red must serialize as red and award 3000 points.");

        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(Path.Combine(directory.FullName, "StarBridge.sln")))
            directory = directory.Parent;
        if (directory is null) throw new InvalidOperationException("StarBridge.sln was not found above the test executable.");
        var source = File.ReadAllText(Path.Combine(directory.FullName,
            "StarBridge.Flutter/lib/features/achievements/achievement_points.dart"));

        var aliases = Regex.Matches(source, @"\b(_[a-zA-Z]\w*)\s*=\s*AchievementQuality\.(steel|cyan|gold|red)\b")
            .ToDictionary(match => match.Groups[1].Value,
                match => Enum.Parse<AchievementQuality>(match.Groups[2].Value, ignoreCase: true), StringComparer.Ordinal);
        AchievementQuality Quality(string token) => aliases.TryGetValue(token.Trim(), out var quality)
            ? quality : throw new InvalidOperationException($"Unrecognized Dart quality alias {token}.");

        // Only these four may exist on one side: the 0.8.0 pair achievements have no judging in Core yet.
        // 0.8.0 补齐判定后删：adding them to Core must also remove them from this list.
        var dartOwn = Parse(source, "_ownQuality", "AchievementQuality", Quality);
        foreach (var id in new[] { "partners-man", "partners-legend-captain", "partners-medic", "partners-revived" })
            if (!dartOwn.Remove(id) || AchievementQualityPolicy.Own.ContainsKey(id))
                throw new InvalidOperationException($"{id} is no longer a Dart-only quality.");
        Compare("_ownQuality", dartOwn, AchievementQualityPolicy.Own);
        foreach (var quality in Enum.GetValues<AchievementQuality>())
            if (!Regex.IsMatch(source, $@"(?m)^  AchievementQuality\.{quality.ToString().ToLowerInvariant()} => {AchievementQualityPolicy.PointsFor(quality)},"))
                throw new InvalidOperationException($"Dart and Core award different points for {quality}.");
        var scm = Regex.Match(source, @"(?ms)^const _scmQuality = <String, Map<String, AchievementQuality>>\{(.*?)^\};");
        if (!scm.Success) throw new InvalidOperationException("Dart SCM quality groups are missing.");
        var groups = Regex.Matches(scm.Groups[1].Value, @"(?m)^  '([^']+)': \{([^{}]*)\},");
        var dartGroups = groups.ToDictionary(group => group.Groups[1].Value, group =>
            Regex.Matches(group.Groups[2].Value, @"'([^']+)'\s*:\s*(_\w+)\s*(?:,|$)")
                .ToDictionary(row => row.Groups[1].Value, row => Quality(row.Groups[2].Value)));
        if (!dartGroups.Keys.ToHashSet().SetEquals(AchievementQualityPolicy.Scm.Keys))
            throw new InvalidOperationException("Dart and Core SCM groups differ.");
        foreach (var group in dartGroups)
            Compare(group.Key, group.Value, AchievementQualityPolicy.Scm[group.Key]);
        Compare("_seriesQuality",
            Parse(source, "_seriesQuality", "List<AchievementQuality>", value =>
                value.StartsWith('[') && value.EndsWith(']')
                    ? string.Join(",", value[1..^1].Split(',').Select(Quality))
                    : throw new InvalidOperationException($"Unrecognized Dart rank list {value}.")),
            AchievementQualityPolicy.Series.ToDictionary(pair => pair.Key, pair => string.Join(",", pair.Value)));
        Console.WriteLine($"PASS Dart quality parity (own={AchievementQualityPolicy.Own.Count}, " +
            $"series={AchievementQualityPolicy.Series.Count}, SCM={AchievementQualityPolicy.Scm.Sum(group => group.Value.Count)} / {AchievementQualityPolicy.Scm.Count} groups)");
        CheckPrerequisites(directory.FullName);

        Check("contract-total-10", 0, null, AchievementQuality.Steel, 250);
        Check("contract-total-50", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-total-100", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-total-500", 0, null, AchievementQuality.Gold, 1500);
        if (ContractAchievementPolicy.IsAward("contract-total-11") ||
            new[] { 10, 50, 100, 500 }.Any(n => !ContractAchievementPolicy.IsAward($"contract-total-{n}") ||
                ContractAchievementPolicy.HasProgress($"contract-total-{n}")))
            throw new InvalidOperationException("Contract totals are awards with a separate counter.");
        Check("contract-tsg-veteran", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-hyperion-open", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-hyperion-lead", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-hyperion-deathless", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-hyperion-swift", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-hyperion-veteran", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-orison-complete", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-orison-deathless", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-orison-swift", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-orison-veteran", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-gauntlet-1", 0, null, AchievementQuality.Steel, 250);
        Check("contract-gauntlet-2", 0, null, AchievementQuality.Steel, 250);
        Check("contract-gauntlet-3", 0, null, AchievementQuality.Steel, 250);
        Check("contract-gauntlet-4", 0, null, AchievementQuality.Steel, 250);
        Check("contract-gauntlet-5", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-gauntlet-6", 0, null, AchievementQuality.Cyan, 600);
        Check("contract-gauntlet-7", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-gauntlet-8", 0, null, AchievementQuality.Gold, 1500);
        Check("contract-gauntlet-graduate", 0, null, AchievementQuality.Gold, 1500);
        for (var stage = 1; stage <= 8; stage++)
        {
            var id = $"contract-gauntlet-{stage}";
            if (ContractAchievementPolicy.GauntletAward($"{ContractAchievementPolicy.GauntletPrefix}{stage}_V2") != id ||
                !ContractAchievementPolicy.IsAward(id))
                throw new InvalidOperationException($"Unexpected Gauntlet mapping for stage {stage}.");
        }
        if (ContractAchievementPolicy.GauntletAward("GillysPilotSchool_Mission09") is not null ||
            !ContractAchievementPolicy.IsAward(ContractAchievementPolicy.GauntletGraduate))
            throw new InvalidOperationException("Unexpected Gauntlet bounds or graduation mapping.");
        Check("first-entry", 0, null, AchievementQuality.Steel, 250);
        Check(CollectionAchievementPolicy.GunsId, 0, null, AchievementQuality.Red, 3000);
        Check("journey-narrow-escape", 0, null, AchievementQuality.Red, 3000);
        Check("journey-stanton", 0, null, AchievementQuality.Cyan, 600);
        Check("journey-pyro-all", 0, null, AchievementQuality.Gold, 1500);
        Check("hangar-home", 3, null, AchievementQuality.Cyan, 600);
        Check("hangar-home-3", 0, null, AchievementQuality.Cyan, 600);
        // Out-of-range levels are unknown: steel, no points (review R1).
        Check("hangar-home", 99, null, AchievementQuality.Steel, null);
        Check("hangar-home", 6, null, AchievementQuality.Steel, null);
        Check("hangar-home", 0, null, AchievementQuality.Steel, null);
        Check("hangar-home-6", 0, null, AchievementQuality.Steel, null);
        Check("hangar-collection-3", 0, null, AchievementQuality.Cyan, 600);
        Check("hangar-paths-5", 0, null, AchievementQuality.Gold, 1500);
        ScmAchievementKeyTests.RunAll(directory.FullName);
        Check("scm-2", 0, "未知标题", AchievementQuality.Steel, null);
        Check("scm-summary", 0, "星际圣诞", null, null);
        Check("unknown", 0, null, AchievementQuality.Steel, null);
        Console.WriteLine("PASS achievement rank, fallback and point eligibility");
    }

    private static void CheckPrerequisites(string root)
    {
        // The definition class (default prerequisite mode) and the catalog entries live in two files.
        var achievements = Path.Combine(root, "StarBridge.Flutter/lib/features/achievements");
        var catalog = File.ReadAllText(Path.Combine(achievements, "achievement_definition.dart")) + "\n" +
            File.ReadAllText(Path.Combine(achievements, "achievement_catalog.dart"));
        var defaultMode = Regex.Match(catalog, @"this\.prerequisiteMode\s*=\s*AchievementPrerequisiteMode\.(\w+)");
        var dartRules = new Dictionary<string, AchievementPrerequisite>(StringComparer.Ordinal);
        foreach (Match definition in Regex.Matches(catalog, @"(?ms)^  AchievementDefinition\((.*?)^  \),"))
        {
            var body = definition.Groups[1].Value;
            var required = Regex.Match(body, @"prerequisites:\s*\[([^\]]*)\]");
            if (!required.Success) continue;
            var id = Regex.Match(body, @"\bid:\s*'([^']+)'").Groups[1].Value;
            var mode = Regex.Match(body, @"prerequisiteMode:\s*AchievementPrerequisiteMode\.(\w+)");
            var ids = Regex.Matches(required.Groups[1].Value, @"'([^']+)'").Select(m => m.Groups[1].Value).ToArray();
            dartRules.Add(id, new(ids, Enum.Parse<AchievementPrerequisiteMode>(
                (mode.Success ? mode : defaultMode).Groups[1].Value, ignoreCase: true)));
        }
        var rules = AchievementPrerequisitePolicy.Rules;
        if (rules.Count != 8 || !dartRules.Keys.ToHashSet().SetEquals(rules.Keys) ||
            rules.Any(pair => pair.Value.Mode != dartRules[pair.Key].Mode ||
                !pair.Value.Prerequisites.SequenceEqual(dartRules[pair.Key].Prerequisites)))
            throw new InvalidOperationException("Dart and Core strict prerequisites differ.");
        Console.WriteLine("PASS Dart prerequisite parity (7 stages and graduation)");
    }

    private static Dictionary<string, T> Parse<T>(string source, string name, string type, Func<string, T> parseValue)
    {
        var blocks = Regex.Matches(source,
            @"(?ms)^const\s+" + Regex.Escape(name) + @"\s*=\s*<String,\s*" + Regex.Escape(type) + @">\s*\{(.*?)^\};");
        if (blocks.Count != 1) throw new InvalidOperationException($"Expected exactly one Dart table {name}.");
        var result = new Dictionary<string, T>(StringComparer.Ordinal);
        foreach (var line in blocks[0].Groups[1].Value.Split('\n'))
        {
            var row = line.Trim();
            if (row.Length == 0 || row.StartsWith("//", StringComparison.Ordinal)) continue;
            var entry = Regex.Match(row, @"^'([^']+)'\s*:\s*(.+?),\s*(?://.*)?$");
            if (!entry.Success) throw new InvalidOperationException($"Unrecognized row in {name}: {row}");
            result.Add(entry.Groups[1].Value, parseValue(entry.Groups[2].Value.Trim()));
        }
        if (result.Count == 0) throw new InvalidOperationException($"Dart table {name} is empty.");
        return result;
    }

    private static void Compare<T>(string name, IReadOnlyDictionary<string, T> dart, IReadOnlyDictionary<string, T> core)
    {
        foreach (var key in dart.Keys.Union(core.Keys, StringComparer.Ordinal))
            if (!dart.TryGetValue(key, out var expected) || !core.TryGetValue(key, out var actual) ||
                !EqualityComparer<T>.Default.Equals(expected, actual))
                throw new InvalidOperationException($"Dart and Core differ in {name} at {key}.");
    }

    private static void Check(string id, int rank, string? title, AchievementQuality? quality, int? points)
    {
        if (AchievementQualityPolicy.Resolve(id, rank, title) != (quality, points))
            throw new InvalidOperationException($"Unexpected quality or points for {id} at rank {rank}.");
    }
}
