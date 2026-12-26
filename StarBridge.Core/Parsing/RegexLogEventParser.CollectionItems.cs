using System.Text.RegularExpressions;
using StarBridge.Core.Events;

namespace StarBridge.Core.Parsing;

public sealed partial class RegexLogEventParser
{
    // Complete receipts for either hand: fangs have been logged in the left one.
    private static readonly Regex HandItem = new(Notice +
        @"<AttachmentReceived>\s+Player\[(?<player>[^\s\[\]]+)\]\s+" +
        @"Attachment\[(?<instance>[A-Za-z0-9_]+)_[0-9]+,\s*(?<item>[A-Za-z0-9_]+),\s*[0-9]+\]\s+" +
        @"Status\[(?:persistent|local)\]\s+Port\[weapon_attach_hand_(?:left|right)\]\s+" +
        @"Elapsed\[[0-9]+(?:\.[0-9]+)?\]\s+\[Team_CoreGameplayFeatures\]\[Inventory\]\s*$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    // The player's own inventory moves (D1898). Berries and most ores never reach a hand in the log. A drop does not
    // count. Several items moved together are listed as [[A] [B] ]. The game cuts a long line off with three dots; the
    // items named in full before the cut still count.
    private static readonly Regex ItemMove = new(Notice +
        @"<(?:InventoryManagement|Add Inventory Management Move)>\s+New [Rr]equest\[[0-9]+\]\s+Player\[(?<player>[^\s\[\]]+)\]\s+" +
        @"Type\[(?:Move|Stack|Split|Store|Swap|Interaction)\]\s+SourceInventory\[[^\[\]]*\]\s+TargetInventory\[[^\[\]]*\]\s+" +
        @"ItemClass\[(?:(?:(?<item>[A-Za-z0-9_]+)|(?:\[(?<item>[A-Za-z0-9_]+)\]\s*)+)\]" +
        @"(?:\s+StoredEntity\[[^\r\n]*\[Team_[A-Za-z]+\]\[Inventory\]|[^\r\n]*\.\.\.)|" +
        @"(?:\[(?<item>[A-Za-z0-9_]+)\]\s*)+\[?[A-Za-z0-9_]*\.\.\.)\s*$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private static FleetEvent? ParseHandItem(string line)
    {
        if (!MentionsHarvest(line, 4096)) return null;
        var match = HandItem.Match(line);
        return match.Success && match.Groups["instance"].Value == match.Groups["item"].Value ? Harvest(line, match) : null;
    }

    private static FleetEvent? ParseItemMove(string line)
    {
        if (!line.Contains("InventoryManagement>", StringComparison.Ordinal) &&
            !line.Contains("<Add Inventory Management Move>", StringComparison.Ordinal) || !MentionsHarvest(line, 16384)) return null;
        var match = ItemMove.Match(line);
        return match.Success ? Harvest(line, match) : null;
    }

    // Every attachment and inventory line passes here. Listed classes all carry this prefix, so the rest never reach an expression.
    private static bool MentionsHarvest(string line, int limit) => line.Length <= limit &&
        line.Contains("harvestable_", StringComparison.OrdinalIgnoreCase) && !line.Contains('\r') && !line.Contains('\n');

    private static FleetEvent? Harvest(string line, Match match)
    {
        if (ParseTimestamp(line) is not { } at) return null;
        var items = match.Groups["item"].Captures.Select(capture => capture.Value.ToLowerInvariant())
            .Where(item => item.StartsWith("harvestable_", StringComparison.Ordinal) && item.Length is > 12 and <= 64).Distinct().ToArray();
        return items.Length == 0 ? null
            : new(FleetEventType.ItemCollected, match.Groups["player"].Value, Timestamp: at) { Harvested = items };
    }
}
