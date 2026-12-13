using System.Text.Json;
using StarBridge.Core.Achievements;

namespace StarBridge.Core.Tests;

internal static class ScmAchievementKeyTests
{
    internal static void RunAll(string root)
    {
        if (ScmAchievementKey.DisplayTitle(" ×国庆节！× ") != "国庆节！" ||
            ScmAchievementKey.DisplayTitle("\uFEFF登高望远\u0085") != "登高望远")
            throw new InvalidOperationException("SCM display cleanup changed.");

        const string sample = "shared/test-fixtures/scm-achievement-title-normalize.json";
        string source;
        try { source = File.ReadAllText(Path.Combine(root, sample)); }
        catch (IOException error) when (error is FileNotFoundException or DirectoryNotFoundException)
        {
            Console.WriteLine($"SKIP SCM title normalization and grouped quality: open-core restricted sample {sample} absent");
            return;
        }
        using var fixture = JsonDocument.Parse(source);
        var rows = fixture.RootElement;
        if (rows.GetArrayLength() != 44) throw new InvalidOperationException("Incomplete SCM sample file.");
        var count = 0;
        foreach (var row in rows.EnumerateArray())
        {
            count++;
            var type = row.GetProperty("type").GetString();
            var title = row.GetProperty("title").GetString();
            var name = row.GetProperty("name").GetString()!;
            var key = ScmAchievementKey.FromWire(type, title, name);
            var (group, quality) = AchievementQualityPolicy.MatchScm(key);
            var expectedQuality = Enum.Parse<AchievementQuality>(row.GetProperty("quality").GetString()!, true);
            int? points = group is null ? null : quality switch
            {
                AchievementQuality.Gold => 1500,
                AchievementQuality.Cyan => 600,
                _ => 250,
            };
            var expectedPoints = row.GetProperty("points");
            if (key.Title != row.GetProperty("key").GetString() ||
                group != row.GetProperty("group").GetString() || quality != expectedQuality ||
                points != (expectedPoints.ValueKind == JsonValueKind.Null ? (int?)null : expectedPoints.GetInt32()))
                throw new InvalidOperationException($"SCM sample {count}: {key} matched {group}, {quality}, {points}.");
            var display = ScmAchievementKey.DisplayTitle(title) ?? name;
            if (AchievementQualityPolicy.Resolve("scm-1", scmTitle: display, scmType: type) != (quality, (int?)null))
                throw new InvalidOperationException($"SCM sample {count}: card quality or point eligibility differs.");
        }
        Console.WriteLine($"PASS SCM title normalization and grouped quality ({count} shared samples)");
    }
}
