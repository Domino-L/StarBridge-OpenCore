using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using StarBridge.Core.Parsing;

namespace StarBridge.Core.Tests;

internal static class CollectionPickupTests
{
    internal static void Run()
    {
        static void Check(bool ok, string message)
        {
            if (!ok) throw new InvalidOperationException(message);
        }
        var guns = CollectionAchievementPolicy.Guns;
        Check(guns.Count == 48 && guns.Distinct().Count() == 48, "D1293");
        var parser = new RegexLogEventParser();
        static string Line(string item) => "<2026-10-28T12:00:20Z> [Notice] <AttachmentReceived> Player[Pilot_A] " +
            $"Attachment[{item}_123, {item}, 42] Status[local] Port[weapon_attach_hand_right] " +
            "Elapsed[0.05] [Team_CoreGameplayFeatures][Inventory]";
        foreach (var gun in guns)
        {
            foreach (var variant in new[] { "", "_black_gold01", "_tint03", "_store01", "_civilian_blue01", "_shin01" })
                Check(parser.TryParse(Line(gun + variant)) is { Type: FleetEventType.GunPickup, GunClass: var id } &&
                    id == gun, "normalize " + gun);
            foreach (var suffix in new[] { "_mag", "_magazine", "_shot_rocket01", "_ammo", "_battery", "_CLIP", "2", "_" })
                Check(parser.TryParse(Line(gun + suffix)) is null, "exclude " + suffix);
        }
        var pearl = Line("Carryable_2H_FL_Vlk_Pearl_Irradiated_High_02");
        Check(parser.TryParse(pearl) is { Type: FleetEventType.PearlPickup, Player: "Pilot_A" }, "pearl");
        foreach (var drink in new[] { "Drink_bottle_llb_01_a", "Drink_bottle_llb_01_gen_a", "Drink_bottle_llb_01_pike_a", "Drink_bottle_rust_1_a",
            "Drink_bottle_beer_01_smoltz_a", "Drink_bottle_hoffdor_01_a", "Drink_mug_stella_fortuna_1_a", "DRINK_MUG_STELLA_FORTUNA_1_B" })
            Check(parser.TryParse(Line(drink)) is { Type: FleetEventType.DrinkPickup, Player: "Pilot_A", ItemClass: var cls } &&
                cls == drink, "drink " + drink);
        Check(parser.TryParse(Line("Drink_bottle_llb_01_a_extra")) is null && parser.TryParse(Line("Drink_bottle_llb_01")) is null &&
            parser.TryParse(Line("Drink_bottle_water_01_a")) is null, "drink: full class only, no prefix, no water");
        Check(parser.TryParse(Line("Drink_bottle_llb_01_a").Replace("weapon_attach_hand_right", "inventory_pocket")) is null, "drink in pocket is no pickup");
        Check(parser.TryParse(pearl[..^5]) is null && parser.TryParse(pearl.Replace("weapon_attach_hand_right",
            "inventory_pocket")) is null && parser.TryParse(Line("unknown")) is null, "partial, pocket, unknown");
    }
}
