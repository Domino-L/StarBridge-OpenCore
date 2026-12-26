namespace StarBridge.Core.Achievements;

public static class CollectionAchievementPolicy
{
    public const string PearlId = "collection-irradiated-pearl";
    public const string GunsId = "collection-weapon-master";
    public const int Target = 48;
    public static bool IsAward(string id) => id is PearlId or GunsId || CollectionItemPolicy.IsAward(id);

    // D1293 总表，按基础类名计数。
    public static IReadOnlyList<string> Guns { get; } = Array.AsReadOnly<string>([
        "apar_hmg_ballistic_01",
        "apar_special_ballistic_01",
        "apar_special_ballistic_02",
        "behr_glauncher_ballistic_01",
        "behr_lmg_ballistic_01",
        "behr_pistol_ballistic_01",
        "behr_rifle_ballistic_01",
        "behr_rifle_ballistic_02",
        "behr_rifle_ballistic_03",
        "behr_shotgun_ballistic_01",
        "behr_smg_ballistic_01",
        "behr_sniper_ballistic_01",
        "gmni_lmg_ballistic_01",
        "gmni_pistol_ballistic_01",
        "gmni_rifle_ballistic_01",
        "gmni_shotgun_ballistic_01",
        "gmni_smg_ballistic_01",
        "gmni_sniper_ballistic_01",
        "hdgw_pistol_ballistic_01",
        "hdgw_rifle_ballistic_01",
        "klwe_lmg_energy_01",
        "klwe_pistol_energy_01",
        "klwe_rifle_energy_01",
        "klwe_smg_energy_01",
        "klwe_sniper_energy_01",
        "ksar_lmg_energy_01",
        "ksar_pistol_ballistic_01",
        "ksar_pistol_energy_01",
        "ksar_rifle_energy_01",
        "ksar_shotgun_ballistic_01",
        "ksar_shotgun_energy_01",
        "ksar_smg_energy_01",
        "ksar_sniper_ballistic_01",
        "lbco_pistol_energy_01",
        "lbco_rifle_energy_01",
        "lbco_sniper_energy_01",
        "none_lmg_ballistic_01",
        "none_pistol_ballistic_01",
        "none_rifle_multi_01",
        "none_shotgun_ballistic_01",
        "none_smg_energy_01",
        "none_special_ballistic_01",
        "volt_lmg_energy_01",
        "volt_pistol_energy_01",
        "volt_rifle_energy_01",
        "volt_shotgun_energy_01",
        "volt_smg_energy_01",
        "volt_sniper_energy_01",
    ]);

    private static readonly string[] Excluded = ["mag", "magazine", "rocket", "ammo", "battery", "clip"];

    public static string? GunBase(string item)
    {
        foreach (var gun in Guns)
        {
            if (item == gun) return gun;
            if (!item.StartsWith(gun, StringComparison.Ordinal) || item.Length <= gun.Length + 1 ||
                item[gun.Length] != '_') continue;
            var suffix = item[(gun.Length + 1)..];
            return Excluded.Any(word => suffix.Contains(word, StringComparison.OrdinalIgnoreCase)) ? null : gun;
        }
        return null;
    }
}
