namespace StarBridge.Core.Achievements;

// Template codes identify contracts. Grants and timing limits belong to Java.
public static class ContractAchievementPolicy
{
    public const string Tsg = "InterSec_Nyx_TSG_FullStrikeOnStation";
    public const string TsgDefinition = "24ac3c24-ed16-43f5-bb1c-626f0261fcb5";
    public static IReadOnlyList<string> TsgContracts { get; } = Array.AsReadOnly(new[] { Tsg });
    public const string HyperionPrefix = "Hockrow_FacilityDelve_P3MM";
    public const string Orison = "Orison_Siege";
    public const string OrisonPhase = "phase_ee0c3464-ca0f-48e6-9f5b-5418113d449b";
    public const string GauntletPrefix = "GillysPilotSchool_Mission0";
    public const string GauntletGraduate = "contract-gauntlet-graduate";
    private static readonly string[] GauntletAwards = Enumerable.Range(1, 8)
        .Select(stage => $"contract-gauntlet-{stage}").ToArray();

    public static string? GauntletAward(string? contract) =>
        contract is not null && contract.StartsWith(GauntletPrefix, StringComparison.Ordinal) &&
        contract.Length > GauntletPrefix.Length && contract[GauntletPrefix.Length] is >= '1' and <= '8'
            ? GauntletAwards[contract[GauntletPrefix.Length] - '1']
            : null;

    public static bool IsHyperion(string? contract) => contract?.StartsWith(HyperionPrefix, StringComparison.Ordinal) == true;

    public static bool IsHyperionArrival(string text) =>
        text.StartsWith("前往 玛瑙设施 ", StringComparison.Ordinal) ||
        text.StartsWith("前往 瑪瑙設施 ", StringComparison.Ordinal) ||
        text.StartsWith("Go to Onyx Facility ", StringComparison.OrdinalIgnoreCase);

    public static IReadOnlyList<string> AwardIds { get; } = Array.AsReadOnly(new[] {
        "contract-first", "contract-total-10", "contract-total-50", "contract-total-100", "contract-total-500",
        "contract-tsg-lead", "contract-tsg-complete", "contract-tsg-swift", "contract-tsg-deathless",
        "contract-tsg-veteran", "contract-hyperion-open", "contract-hyperion-lead",
        "contract-hyperion-deathless", "contract-hyperion-swift", "contract-hyperion-veteran",
        "contract-orison-complete", "contract-orison-deathless", "contract-orison-swift", "contract-orison-veteran"
    }.Concat(GauntletAwards).Append(GauntletGraduate).ToArray());
    public static bool HasProgress(string id) => id is "contract-tsg-veteran" or "contract-hyperion-veteran" or "contract-orison-veteran";
    public static bool IsAward(string id) => AwardIds.Contains(id, StringComparer.Ordinal);
}
