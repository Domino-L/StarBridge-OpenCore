using System.Text.Json;
using StarBridge.Core.Achievements;
using Entry = StarBridge.Core.Achievements.ScmAchievementNames.Entry;

namespace StarBridge.Core.Tests;

internal static class ScmAchievementNamesTests
{
    internal static void RunAll()
    {
        CheckTables();
        Console.WriteLine("PASS SCM name and condition table parity and source fingerprints (30 rows)");
        CheckLookup();
        Console.WriteLine("PASS SCM grouped name and condition lookup, locales and stale fingerprint fallback");
        Console.WriteLine("SUMMARY SCM names passed=2 failed=0");
    }

    private static void CheckTables()
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "StarBridge.sln")))
            root = root.Parent;
        if (root is null)
            throw new InvalidOperationException("StarBridge.sln was not found above the test executable.");

        var source = File.ReadAllText(Path.Combine(root.FullName,
            "StarBridge.Flutter/lib/app/localization/achievement_scm_names.dart"));
        const string marker = "const _table = r'''";
        var start = source.IndexOf(marker, StringComparison.Ordinal);
        var end = start < 0 ? -1 : source.IndexOf("'''", start + marker.Length, StringComparison.Ordinal);
        if (end < 0)
            throw new InvalidOperationException("Missing SCM name table in Dart source.");

        using var json = JsonDocument.Parse(source[(start + marker.Length)..end]);
        var dart = json.RootElement.EnumerateArray().Select(row => new Entry(
            row.GetProperty("scmId").GetString(),
            row.GetProperty("group").GetString()!,
            row.GetProperty("title").GetString()!,
            row.GetProperty("titleHash").GetString()!,
            new(row.GetProperty("name").GetProperty("zh-TW").GetString()!,
                row.GetProperty("name").GetProperty("en").GetString()!),
            ReadTranslation(row.GetProperty("condition")),
            ReadTranslation(row.GetProperty("description")))).ToArray();
        var core = ScmAchievementNames.Entries;
        var failures = new List<string>();
        foreach (var (table, entries) in new[] { ("C#", core), ("Dart", (IReadOnlyList<Entry>)dart) })
        {
            if (entries.Count != 30)
                failures.Add($"{table}: expected 30 rows, got {entries.Count}");
            foreach (var row in entries)
            {
                if (row.Title != ScmAchievementKey.DisplayTitle(row.Title) ||
                    row.TitleHash != ScmAchievementNames.SourceHash(row.Title))
                    failures.Add($"{table}: stale title/hash at {row.Title} ({row.TitleHash})");
                var key = ScmAchievementKey.FromDisplayTitle(row.Group == ScmAchievementKey.Daily ? "NORMAL" : row.Group, row.Title);
                if (AchievementQualityPolicy.MatchScm(key).Group != row.Group || row.ScmId is not null)
                    failures.Add($"{table}: wrong lookup group at {row.Title}.");
                if (row.Condition is not { } condition ||
                    condition.Source != ScmAchievementNames.DisplayText(condition.Source) ||
                    condition.SourceHash != ScmAchievementNames.SourceHash(condition.Source) ||
                    string.IsNullOrEmpty(condition.ZhTw) || string.IsNullOrEmpty(condition.En) || row.Description is not null)
                    failures.Add($"{table}: missing condition, stale condition hash or populated description at {row.Title}.");
            }
        }
        for (var i = 0; i < Math.Min(core.Count, dart.Length); i++)
            if (core[i] != dart[i])
                failures.Add($"Row {i + 1}: C# {core[i].Title} differs from Dart {dart[i].Title}");
        if (failures.Count != 0)
            throw new InvalidOperationException(string.Join(Environment.NewLine, failures));
    }

    private static ScmAchievementNames.TextTranslation? ReadTranslation(JsonElement field) =>
        field.ValueKind == JsonValueKind.Null ? null : new(field.GetProperty("source").GetString()!,
            field.GetProperty("sourceHash").GetString()!,
            field.GetProperty("zh-TW").GetString()!, field.GetProperty("en").GetString()!);

    private static void CheckLookup()
    {
        const string source = "星际圣诞";
        var title = ScmAchievementKey.DisplayTitle(" 🎄× 星际圣诞 ·\t")!;
        var key = ScmAchievementKey.FromDisplayTitle("HOLIDAY", title);
        Check("holiday English", "Interstellar Christmas", ScmAchievementNames.Resolve(key, title, "en-US"));
        Check("holiday traditional", "星際聖誕", ScmAchievementNames.Resolve(key, title, "zh-TW"));
        Check("simplified original", source, ScmAchievementNames.Resolve(key, title, "zh-CN"));
        Check("wrong type", source, ScmAchievementNames.Resolve(ScmAchievementKey.FromDisplayTitle("NORMAL", title), title, "en"));
        const string punctuated = "星际圣诞！";
        Check("punctuation variant shares the translation", "Interstellar Christmas",
            ScmAchievementNames.Resolve(ScmAchievementKey.FromDisplayTitle("HOLIDAY", punctuated), punctuated, "en"));
        const string spring = "春节欢庆!";
        var fallback = ScmAchievementKey.FromDisplayTitle("HOLIDAY", spring);
        Check("limited group fallback", "Spring Festival Cheer", ScmAchievementNames.Resolve(fallback, spring, "en"));
        Check("condition matches after display cleanup", "Log in on Christmas Day",
            ScmAchievementNames.ResolveCondition(key, "于圣诞节登录网站", "en"));
        Check("traditional condition", "於聖誕節登入", ScmAchievementNames.ResolveCondition(key, "于圣诞节登录", "zh-TW"));
        Check("simplified condition", "于圣诞节登录", ScmAchievementNames.ResolveCondition(key, "于圣诞节登录网站", "zh-CN"));
        Check("changed condition", "于圣诞节登录。", ScmAchievementNames.ResolveCondition(key, "于圣诞节登录网站。", "en"));
    }

    private static void Check(string label, string expected, string actual)
    {
        if (expected != actual)
            throw new InvalidOperationException($"{label}: expected {expected}, got {actual}");
    }
}
