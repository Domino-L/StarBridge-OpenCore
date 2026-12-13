namespace StarBridge.Core.Achievements;

public enum AchievementPrerequisiteMode { Strict }

public sealed record AchievementPrerequisite(
    IReadOnlyList<string> Prerequisites, AchievementPrerequisiteMode Mode);

public static class AchievementPrerequisitePolicy
{
    public static IReadOnlyDictionary<string, AchievementPrerequisite> Rules { get; } =
        new System.Collections.ObjectModel.ReadOnlyDictionary<string, AchievementPrerequisite>(
            new Dictionary<string, AchievementPrerequisite>(StringComparer.Ordinal)
            {
                ["contract-gauntlet-2"] = Strict("contract-gauntlet-1"),
                ["contract-gauntlet-3"] = Strict("contract-gauntlet-2"),
                ["contract-gauntlet-4"] = Strict("contract-gauntlet-3"),
                ["contract-gauntlet-5"] = Strict("contract-gauntlet-4"),
                ["contract-gauntlet-6"] = Strict("contract-gauntlet-5"),
                ["contract-gauntlet-7"] = Strict("contract-gauntlet-6"),
                ["contract-gauntlet-8"] = Strict("contract-gauntlet-7"),
                [ContractAchievementPolicy.GauntletGraduate] = Strict(
                    "contract-gauntlet-1", "contract-gauntlet-2", "contract-gauntlet-3", "contract-gauntlet-4",
                    "contract-gauntlet-5", "contract-gauntlet-6", "contract-gauntlet-7", "contract-gauntlet-8")
            });

    public static bool IsSatisfied(string id, IReadOnlyDictionary<string, DateTimeOffset> earnedAt, DateTimeOffset at) =>
        !Rules.TryGetValue(id, out var rule) ||
        rule.Prerequisites.All(required => earnedAt.TryGetValue(required, out var earned) && earned <= at);

    private static AchievementPrerequisite Strict(params string[] ids) =>
        new(Array.AsReadOnly(ids), AchievementPrerequisiteMode.Strict);
}
