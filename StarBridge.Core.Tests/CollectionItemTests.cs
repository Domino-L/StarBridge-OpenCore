using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using StarBridge.Core.Parsing;

namespace StarBridge.Core.Tests;

internal static class CollectionItemTests
{
    internal static void Run()
    {
        static void Check(bool ok, string message)
        {
            if (!ok) throw new InvalidOperationException("collection items: " + message);
        }

        var cards = CollectionItemPolicy.Cards;
        Check(cards.Count == 9 && cards.Values.Sum(slots => slots.Count) == 27, "nine cards, twenty-seven slots");
        Check(CollectionItemPolicy.Classes.Count == 31 &&
            cards.Values.SelectMany(slots => slots).Sum(slot => slot.Count) == 31, "a class belongs to one slot");
        Check(CollectionItemPolicy.Classes.All(name => name == name.ToLowerInvariant() && name.Length <= 64), "lower case, stored length");
        Check(CollectionItemPolicy.Groups.Values.SelectMany(ids => ids).Order().SequenceEqual(cards.Keys.Order()),
            "each card counts toward exactly one group");
        Check(CollectionItemPolicy.IsAward(CollectionItemPolicy.BotanistId) && CollectionItemPolicy.IsAward("collection-hunter") &&
            !CollectionItemPolicy.IsAward(CollectionAchievementPolicy.PearlId), "awards");

        var eggs = cards["collection-hunter"][1];
        Check(eggs.Count == 5 && CollectionItemPolicy.Filled("collection-hunter", eggs.ToArray()) == 1 &&
            CollectionItemPolicy.Filled("collection-hunter", [eggs[3], "harvestable_trophy_1h_quasigrazertongue"]) == 2,
            "any one egg");

        // Spelled as the game log writes them.
        foreach (var written in new[]
        {
            "Harvestable_Trophy_1H_KopionHorn", "Harvestable_Trophy_1H_KopionHorn_Tundra", "Harvestable_Trophy_1H_vlkJuvenileFang",
            "Harvestable_Trophy_1H_vlkAdultFang_irradiated", "Harvestable_Trophy_1H_QuasigrazerEgg_Grassland",
            "Harvestable_Trophy_1H_QuasigrazerTongue", "Harvestable_SunsetBerry", "Harvestable_HeartoftheWoods", "Harvestable_Decari",
            "Harvestable_Armillaria_Lev", "Harvestable_Mineral_1H_Aphorite", "Harvestable_Mineral_1H_Hadanite",
            "Harvestable_Mineral_1H_Carinite", "Harvestable_Mineral_1H_Beradom", "Harvestable_Mineral_1H_Feynmaline",
            "Harvestable_Ore_1H_JacliumOre", "Harvestable_Ore_1H_SaldyniumOre",
        }) Check(CollectionItemPolicy.Listed(written) == written.ToLowerInvariant(), written);

        var parser = new RegexLogEventParser();
        static string Line(string item, string hand = "right") => "<2026-12-19T12:00:20Z> [Notice] <AttachmentReceived> Player[Pilot_A] " +
            $"Attachment[{item}_123, {item}, 42] Status[persistent] Port[weapon_attach_hand_{hand}] " +
            "Elapsed[0.05] [Team_CoreGameplayFeatures][Inventory]";
        static bool Holds(FleetEvent? found, params string[] items) =>
            found is { Type: FleetEventType.ItemCollected, Player: "Pilot_A", Harvested: { } seen } && seen.SequenceEqual(items);
        foreach (var hand in new[] { "right", "left" })
            Check(Holds(parser.TryParse(Line("Harvestable_Trophy_1H_vlkJuvenileFang", hand)), "harvestable_trophy_1h_vlkjuvenilefang"), hand);
        // Harvested but on no card: reported for the local name list, never credited.
        foreach (var other in new[] { "Harvestable_Mineral_1H_Janalite", "Harvestable_Trophy_1H_vlkApexFang", "Harvestable_Decari_2", "Harvestable_Trophy_1H" })
            Check(Holds(parser.TryParse(Line(other)), other.ToLowerInvariant()) && CollectionItemPolicy.Listed(other) is null, other);
        var fang = Line("Harvestable_Trophy_1H_vlkJuvenileFang");
        Check(parser.TryParse(fang[..^5]) is null && parser.TryParse(fang + "\n" + fang) is null &&
            parser.TryParse(fang.Replace("weapon_attach_hand_right", "inventory_pocket")) is null &&
            parser.TryParse(fang.Replace(", Harvestable_Trophy_1H_vlkJuvenileFang,", ", Harvestable_Decari,")) is null,
            "fragment, joined lines, pocket, mismatched instance");

        static string Move(string item, string type = "Move", string tag = "InventoryManagement") =>
            $"<2026-12-19T12:00:20Z> [Notice] <{tag}> New request[7] Player[Pilot_A] Type[{type}] SourceInventory[Backpack_1] " +
            $"TargetInventory[Location_2] ItemClass[{item}] StoredEntity[Item_3] LocallyDetached[No] LocalAttached[No] PendingMoves[1] " +
            "Caller[Player] [Team_CoreGameplayFeatures][Inventory]";
        foreach (var type in new[] { "Move", "Stack", "Split", "Store", "Swap", "Interaction" })
            Check(Holds(parser.TryParse(Move("Harvestable_SunsetBerry", type)), "harvestable_sunsetberry"), type);
        Check(Holds(parser.TryParse(Move("Harvestable_SunsetBerry", tag: "Add Inventory Management Move")), "harvestable_sunsetberry") &&
            Holds(parser.TryParse(Move("Harvestable_SunsetBerry").Replace("New request", "New Request")), "harvestable_sunsetberry") &&
            Holds(parser.TryParse(Move("Harvestable_SunsetBerry").Replace("Team_CoreGameplayFeatures", "Team_ActorFeatures")), "harvestable_sunsetberry"), "both move lines, either team tag");
        Check(Holds(parser.TryParse(Move("[Harvestable_Decari] [volt_rifle_energy_01] [Harvestable_Ore_1H_JacliumOre] [Harvestable_Decari] ")),
            "harvestable_decari", "harvestable_ore_1h_jacliumore"), "several items in one move");
        var many = Move("[Harvestable_Decari] [Harvestable_Prota] [volt_rifle_energy_01] ");
        Check(Holds(parser.TryParse(many[..(many.IndexOf("StoredEntity[") + 18)] + "..."), "harvestable_decari", "harvestable_prota") &&
            Holds(parser.TryParse(many[..(many.IndexOf("Harvestable_Prota") + 14)] + "..."), "harvestable_decari") &&
            Holds(parser.TryParse(many[..(many.IndexOf("StoredEntity[") + 9)] + "..."), "harvestable_decari", "harvestable_prota") &&
            Holds(parser.TryParse(Move("Harvestable_Prota")[..^90] + "..."), "harvestable_prota") &&
            parser.TryParse(many[..(many.IndexOf("Harvestable_Prota") + 14)]) is null, "a line the game cut short names its complete items only");
        var move = Move("Harvestable_SunsetBerry");
        Check(parser.TryParse(Move("Harvestable_SunsetBerry", "Drop")) is null && parser.TryParse(Move("volt_rifle_energy_01")) is null &&
            parser.TryParse(move[..^5]) is null && parser.TryParse(move + "\r" + move) is null &&
            parser.TryParse(move.Replace(" [Notice]", "")) is null, "drop, other items, fragment, joined lines");

        // Unconfirmed names: the likely spellings reach the listed class, neighbours do not.
        Check(CollectionItemPolicy.Aliases.All(alias => CollectionItemPolicy.Classes.Contains(alias.Value) &&
            !CollectionItemPolicy.Classes.Contains(alias.Key) && alias.Key == alias.Key.ToLowerInvariant()), "aliases lead to a listed class");
        foreach (var (written, listed) in new[]
        {
            ("Harvestable_Mineral_1H_Dolivine", "harvestable_mineral_1h_dolivine"), ("Harvestable_Ore_1H_DolivineOre", "harvestable_mineral_1h_dolivine"),
            ("Harvestable_Dolivine", "harvestable_mineral_1h_dolivine"), ("Harvestable_Ore_1H_Glacosite", "harvestable_mineral_1h_glacosite"),
            ("Harvestable_Trophy_1H_Quasigrazer_Tongue", "harvestable_trophy_1h_quasigrazertongue"),
            ("Harvestable_Trophy_1H_QuasigrazerTongue_Tundra", "harvestable_trophy_1h_quasigrazertongue"),
        }) Check(CollectionItemPolicy.Listed(written) == listed, written);
        foreach (var other in new[] { "Harvestable_Mineral_1H_Dolivine_2", "Dolivine", "Harvestable_Mineral_1H_Glaco", "Harvestable_Trophy_1H_QuasigrazerHorn" })
            Check(CollectionItemPolicy.Listed(other) is null, other);
        // The left hand still does not count toward the weapon master or the pearl.
        Check(parser.TryParse(Line("volt_rifle_energy_01", "left")) is null &&
            parser.TryParse(Line("volt_rifle_energy_01")) is { Type: FleetEventType.GunPickup }, "guns stay right-handed");
    }
}
