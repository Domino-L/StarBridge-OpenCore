using System.Text.RegularExpressions;
using StarBridge.Core.Achievements;
using StarBridge.Core.Events;

namespace StarBridge.Core.Parsing;

public sealed partial class RegexLogEventParser
{
    // Only complete right-hand receipts. Field two is the language-independent class.
    private static readonly Regex HandPickup = new(Notice +
        @"<AttachmentReceived>\s+Player\[(?<player>[^\s\[\]]+)\]\s+" +
        @"Attachment\[(?<instance>[A-Za-z0-9_]+)_[0-9]+,\s*(?<item>[A-Za-z0-9_]+),\s*[0-9]+\]\s+" +
        @"Status\[(?:persistent|local)\]\s+Port\[weapon_attach_hand_right\]\s+" +
        @"Elapsed\[[0-9]+(?:\.[0-9]+)?\]\s+\[Team_CoreGameplayFeatures\]\[Inventory\]\s*$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private static FleetEvent? ParsePickup(string line)
    {
        if (line.Length > 4096 || line.Contains('\r') || line.Contains('\n')) return null;
        var match = HandPickup.Match(line);
        if (!match.Success || ParseTimestamp(line) is not { } at) return null;
        var item = match.Groups["item"].Value;
        if (match.Groups["instance"].Value != item) return null;
        var player = match.Groups["player"].Value;
        if (item.StartsWith("Carryable_2H_FL_Vlk_Pearl_Irradiated_", StringComparison.Ordinal))
            return new(FleetEventType.PearlPickup, player, Timestamp: at);
        if (LastDrinkPolicy.IsDrink(item))
            return new(FleetEventType.DrinkPickup, player, Timestamp: at) { ItemClass = item };
        return CollectionAchievementPolicy.GunBase(item) is { } gun
            ? new(FleetEventType.GunPickup, player, Timestamp: at) { GunClass = gun } : null;
    }
}
