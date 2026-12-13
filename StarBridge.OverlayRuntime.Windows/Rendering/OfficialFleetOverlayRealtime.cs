using StarBridge.Core.Presence;

namespace StarBridge.Desktop;

internal static class OfficialFleetOverlayRealtime
{
    internal static string? ViewerShard(string? viewerPreferenceKey, PlayerPresenceKind presence, string? shard) =>
        !string.IsNullOrWhiteSpace(viewerPreferenceKey) && presence == PlayerPresenceKind.InGame &&
        PublicShardId.IsValid(shard) ? shard : null;

    internal static bool UsesRuntimeIdentity(OverlaySceneContext context, IEnumerable<PlayerRow> members) =>
        context.UsesRuntimePersonKeys || members.Any(member => member.OfficialFleetRuntimePersonKey is not null);

    internal static bool IsViewer(PlayerRow member, string? viewerPreferenceKey) =>
        member.IsSelf || (!string.IsNullOrWhiteSpace(viewerPreferenceKey) &&
            string.Equals(member.AccountId, viewerPreferenceKey, StringComparison.Ordinal));

    internal static string? ViewerShard(IReadOnlyCollection<PlayerRow> members, string? viewerPreferenceKey,
        PlayerPresenceKind presence, string? shard, bool usesRuntimeIdentity) =>
        usesRuntimeIdentity
            ? ViewerShard(viewerPreferenceKey, presence, shard)
            : presence == PlayerPresenceKind.InGame && FleetServerRelationship.IsRecognizedShard(shard) &&
                members.Any(member => IsViewer(member, viewerPreferenceKey)) ? shard : null;

    internal static bool IsSameServer(PlayerRow member, string? viewerShard, string? viewerPreferenceKey = null,
        bool requiresRuntimeIdentity = true) =>
        !member.RealtimeStateUnknown && (!requiresRuntimeIdentity || member.OfficialFleetRuntimePersonKey is not null) &&
        FleetServerRelationship.Resolve(member.SharedPresence, IsViewer(member, viewerPreferenceKey), member.ServerShard,
            PlayerPresenceKind.InGame, viewerShard) == FleetServerRelationshipKind.SameServer;

    internal static IReadOnlyCollection<PlayerRow> UniquePeople(IEnumerable<PlayerRow> members) =>
        members.Select((member, index) => (Member: member, Index: index))
            .GroupBy(row => row.Member.OfficialFleetRuntimePersonKey is { } key
                ? (Key: (string?)key, Index: -1) : (Key: (string?)null, row.Index))
            .Select(group => group.Any(row => row.Member.IsSelf)
                ? group.Last().Member with { IsSelf = true } : group.Last().Member).ToArray();

    internal static string SameServerUnconfirmed(string? language) => language switch
    {
        "zh-Hant" or "zh-TW" => "同服人數暫不可確認",
        _ when language?.StartsWith("zh", StringComparison.OrdinalIgnoreCase) == true => "同服人数暂不可确认",
        _ => "Same-server count unavailable"
    };
}
