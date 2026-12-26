using System.Collections.Frozen;

namespace StarBridge.Core.Achievements;

/// <summary>
/// Hela's collection cards (D1615, D1616). Nine cards are filled by items, three group cards are derived by the
/// server. Classes are lower case because the game log mixes the case of the same class between versions.
/// Mirrors the server's CollectionItems.
/// </summary>
public static class CollectionItemPolicy
{
    public const string ZoologistId = "collection-zoologist";
    public const string BotanistId = "collection-botanist";
    public const string GeologistId = "collection-geologist";

    /// <summary>Card id to its slots. Any class of a slot fills it.</summary>
    public static IReadOnlyDictionary<string, IReadOnlyList<IReadOnlyList<string>>> Cards { get; } = CreateCards();

    public static IReadOnlyDictionary<string, IReadOnlyList<string>> Groups { get; } =
        new Dictionary<string, IReadOnlyList<string>>(StringComparer.Ordinal)
        {
            [ZoologistId] = ["collection-dog-handler", "collection-worm-slayer", "collection-hunter"],
            [BotanistId] = ["collection-wild-gifts", "collection-home-grown", "collection-mind-mushrooms"],
            [GeologistId] = ["collection-rock-breaker", "collection-more-power", "collection-orbital-laser"],
        }.ToFrozenDictionary(StringComparer.Ordinal);

    public static IReadOnlySet<string> Classes { get; } =
        Cards.Values.SelectMany(slots => slots).SelectMany(slot => slot).ToFrozenSet(StringComparer.Ordinal);

    public static bool IsAward(string id) => Cards.ContainsKey(id) || Groups.ContainsKey(id);

    /// <summary>
    /// Other spellings of a listed class. Dolivine and glacosite follow the pattern of the other minerals and the
    /// grazer tongue has no pickup on record, so the likely spellings are accepted as well. Whole names only: every
    /// entry still names that one item. When a log shows the real spelling, add it here. Clients and the server keep
    /// the listed class, so nothing else changes, and AchievementRuntime fills in what was held before the change.
    /// </summary>
    public static IReadOnlyDictionary<string, string> Aliases { get; } = CreateAliases();

    /// <summary>The listed class for an item class written by the game, whole name only, or null.</summary>
    public static string? Listed(string item)
    {
        var name = item.ToLowerInvariant();
        return Classes.Contains(name) ? name : Aliases.GetValueOrDefault(name);
    }

    private static FrozenDictionary<string, string> CreateAliases()
    {
        var aliases = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var mineral in new[] { "dolivine", "glacosite" })
            foreach (var prefix in new[] { "harvestable_mineral_1h_", "harvestable_ore_1h_", "harvestable_mineral_", "harvestable_ore_",
                "harvestable_1h_", "harvestable_" })
                foreach (var suffix in new[] { "", "ore", "_ore" })
                    aliases[prefix + mineral + suffix] = "harvestable_mineral_1h_" + mineral;
        foreach (var prefix in new[] { "harvestable_trophy_1h_", "harvestable_trophy_", "harvestable_1h_", "harvestable_" })
            foreach (var tongue in new[] { "quasigrazertongue", "quasigrazer_tongue" })
                foreach (var biome in new[] { "", "_grassland", "_jungle", "_borealforest", "_tundra", "_desert" })
                    aliases[prefix + tongue + biome] = "harvestable_trophy_1h_quasigrazertongue";
        foreach (var listed in Classes) aliases.Remove(listed);
        return aliases.ToFrozenDictionary(StringComparer.Ordinal);
    }

    public static int Filled(string card, IReadOnlyCollection<string> held) =>
        Cards.TryGetValue(card, out var slots) ? slots.Count(slot => slot.Any(held.Contains)) : 0;

    private static FrozenDictionary<string, IReadOnlyList<IReadOnlyList<string>>> CreateCards()
    {
        const string trophy = "harvestable_trophy_1h_", mineral = "harvestable_mineral_1h_", ore = "harvestable_ore_1h_";
        const string horn = trophy + "kopionhorn", egg = trophy + "quasigrazeregg";
        const string young = trophy + "vlkjuvenilefang", adult = trophy + "vlkadultfang";
        return new Dictionary<string, IReadOnlyList<IReadOnlyList<string>>>(StringComparer.Ordinal)
        {
            ["collection-dog-handler"] = Each(horn, horn + "_cave", horn + "_savannah", horn + "_tundra", horn + "_irradiated"),
            // Apex fangs do not count (D1616).
            ["collection-worm-slayer"] = Each(young, adult, young + "_irradiated", adult + "_irradiated"),
            // Any one egg will do (D1616).
            ["collection-hunter"] = [[trophy + "quasigrazertongue"],
                [egg, egg + "_grassland", egg + "_jungle", egg + "_borealforest", egg + "_tundra"]],
            ["collection-wild-gifts"] = Each("harvestable_sunsetberry", "harvestable_heartofthewoods", "harvestable_prota"),
            ["collection-home-grown"] = Each("harvestable_decari", "harvestable_revenant", "harvestable_pingala"),
            ["collection-mind-mushrooms"] = Each("harvestable_armillaria_lev"),
            ["collection-rock-breaker"] = Each(mineral + "dolivine", mineral + "hadanite", mineral + "aphorite"),
            ["collection-more-power"] = Each(mineral + "glacosite", mineral + "feynmaline", mineral + "beradom"),
            ["collection-orbital-laser"] = Each(mineral + "carinite", ore + "jacliumore", ore + "saldyniumore"),
        }.ToFrozenDictionary(StringComparer.Ordinal);
    }

    private static IReadOnlyList<IReadOnlyList<string>> Each(params string[] classes) =>
        [.. classes.Select(name => (IReadOnlyList<string>)[name])];
}
