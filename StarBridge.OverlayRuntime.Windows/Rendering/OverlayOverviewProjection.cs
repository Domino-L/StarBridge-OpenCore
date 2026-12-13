namespace StarBridge.Desktop;

using System.Globalization;
using System.Windows.Media;
using StarBridge.Core.Presence;

public sealed record OverlayOverviewLocationCount(
    string Key,
    string DisplayName,
    int Count,
    int OnlineCount = 0,
    string MetricText = "")
{
    public string CountRatioText => OnlineCount > 0
        ? $"{Count.ToString(CultureInfo.InvariantCulture)} / {OnlineCount.ToString(CultureInfo.InvariantCulture)}"
        : Count.ToString(CultureInfo.InvariantCulture);
    public string DisplayMetricText => string.IsNullOrWhiteSpace(MetricText)
        ? CountRatioText
        : MetricText;
    internal string Text => $"{DisplayName} {CountRatioText}";
}

internal sealed record OverlayOverviewProjectionResult(
    string Title,
    string Primary,
    string Summary,
    string ServerSummary,
    string Focus,
    string Secondary,
    string LocationPlaceholder,
    string LocationPlaceholderMetric,
    Brush StatusBrush,
    IReadOnlyList<OverlayOverviewLocationCount> TopLocations,
    bool ShowsPlaceholder)
{
    // Organization sources only; rooms keep their sentence layout.
    public OverlayOverviewFacts? Facts { get; init; }
    public int? RoomSameServerCount { get; init; }
    /// <summary>Every member's realtime state is unknown (the source read went stale): "实时状态未知".</summary>
    public bool RealtimeStatusUnknown { get; init; }
}

/// <summary>
/// Projects an already-authorized, closed player set into the overview copy used by
/// every overlay renderer. Local presence is authoritative for the verified viewer;
/// shared-only scenes use authorized member fields for the region summary. It deliberately has no squad input:
/// fleet and party-room overviews are derived from presence plus the active scene context.
/// </summary>
internal static class OverlayOverviewProjection
{
    // User-facing shard wording lives only in this file; a Desktop test holds the rest of the client to it.
    /// <summary>
    /// Every member's realtime state is unknown: the source read went stale, not one member the source does not know.
    /// The source says so before the local self row is filled in from the game log (review CX-VISOR-UNKNOWN-073-R1);
    /// the rows themselves are the fallback for scenes built without it.
    /// </summary>
    internal static bool AllRealtimeUnknown(IReadOnlyCollection<PlayerRow> players, OverlaySceneContext context) =>
        players.Count > 0 && (context.RealtimeUnknown || players.All(player => player.RealtimeStateUnknown));

    internal static string ShardLabel(bool zh) => zh ? "分线" : "Shard";

    internal static string OtherShardsLabel(bool zh) => zh ? "其他分线" : "Other shards";

    internal static OverlayOverviewProjectionResult Project(
        IReadOnlyCollection<PlayerRow> closedPlayers,
        OverlaySceneContext sceneContext,
        bool hasFleet,
        PlayerPresenceKind localPresence,
        string? localShard,
        string? language)
    {
        ArgumentNullException.ThrowIfNull(closedPlayers);
        ArgumentNullException.ThrowIfNull(sceneContext);

        var players = closedPlayers as PlayerRow[] ?? closedPlayers.ToArray();
        var zh = language?.StartsWith("zh", StringComparison.OrdinalIgnoreCase) == true;
        // 11-14 (agreed with the scheduler): only when every member is unknown (the read went stale) does the overview say
        // so; a member the room does not know is just that member's "未知", the overview counts the rest as usual
        if (hasFleet && AllRealtimeUnknown(players, sceneContext))
            return new(sceneContext.Kind == OverlaySceneKind.PartyRoom ? zh ? "房间概况" : "ROOM OVERVIEW"
                    : zh ? "组织概况" : "ORGANIZATION OVERVIEW",
                zh ? "实时状态未知" : "Realtime status unknown",
                zh ? $"成员 {players.Length}" : $"Members {players.Length}", "—",
                sceneContext.SharedFieldsOnly ? OfficialFleetOverlayRealtime.SameServerUnconfirmed(language) : "", "", "—", "",
                StatusPalette.DisabledBrush, [], ShowsPlaceholder: false) { RealtimeStatusUnknown = true, RoomSameServerCount = sceneContext.Kind == OverlaySceneKind.PartyRoom ? 0 : null };
        if (!hasFleet && sceneContext.Kind is OverlaySceneKind.Community or OverlaySceneKind.PartyRoom)
        {
            var organization = sceneContext.Kind == OverlaySceneKind.Community;
            var traditional = language is "zh-Hant" or "zh-TW";
            return new(organization ? zh ? "组织概况" : "ORGANIZATION OVERVIEW" : zh ? "房间概况" : "ROOM OVERVIEW",
                traditional ? organization ? "組織資訊暫不可用" : "房間資訊暫不可用"
                    : zh ? organization ? "组织信息暂不可用" : "房间信息暂不可用"
                    : organization ? "Organization information unavailable" : "Room information unavailable",
                "", "", "", "", "", "", StatusPalette.DisabledBrush, [], ShowsPlaceholder: true);
        }
        if (sceneContext.Kind == OverlaySceneKind.Community)
        {
            var organization = ProjectFleet(players, hasFleet, localPresence, localShard, language, zh, sceneContext);
            return organization with
            {
                Title = zh ? "组织概况" : "ORGANIZATION OVERVIEW",
                Focus = players.Length == 0
                    ? zh ? "暂无可见成员" : "No visible members"
                    : organization.Focus
            };
        }
        return sceneContext.Kind == OverlaySceneKind.PartyRoom
            ? ProjectPartyRoom(players, sceneContext, localPresence, localShard, language, zh)
            : ProjectFleet(players, hasFleet, localPresence, localShard, language, zh);
    }

    private static OverlayOverviewProjectionResult ProjectFleet(
        IReadOnlyCollection<PlayerRow> players,
        bool hasFleet,
        PlayerPresenceKind localPresence,
        string? localShard,
        string? language,
        bool zh,
        OverlaySceneContext? context = null)
    {
        var sharedFieldsOnly = context?.SharedFieldsOnly == true;
        var viewerPreferenceKey = context?.ViewerPreferenceKey;
        var countRows = sharedFieldsOnly ? OfficialFleetOverlayRealtime.UniquePeople(players) : players;
        var usesRuntimeIdentity = context is { SharedFieldsOnly: true } &&
            OfficialFleetOverlayRealtime.UsesRuntimeIdentity(context, players);
        var comparableShard = sharedFieldsOnly
            ? OfficialFleetOverlayRealtime.ViewerShard(players, viewerPreferenceKey, localPresence, localShard, usesRuntimeIdentity)
            : localShard;
        int? sharedPeerCount = sharedFieldsOnly
            ? countRows.Count(player => OfficialFleetOverlayRealtime.IsSameServer(player, comparableShard,
                viewerPreferenceKey, usesRuntimeIdentity)) : null;
        var ownShardForDisplay = usesRuntimeIdentity ? comparableShard : localShard;
        var facts = ProjectFacts(countRows, localPresence, ownShardForDisplay, language, zh, sharedFieldsOnly,
            context?.LocalOwnPlace, viewerPreferenceKey, sharedPeerCount);
        // D487 B: directory rows all stay visible, so the total is the directory row
        // count; online / in-game / same-shard count each runtime person once.
        if (sharedFieldsOnly) facts = facts with { Total = players.Count };
        var online = facts.Online;
        var inGame = facts.InGame;
        var hasComparableLocalServer =
            localPresence == PlayerPresenceKind.InGame &&
            FleetServerRelationship.IsRecognizedShard(comparableShard);
        var sameServer = sharedPeerCount ?? facts.OwnShard?.Count ?? 0;
        // The legacy fleet can use a recognized server identifier such as US-1
        // that has no public-shard label. This still requires a verified viewer row.
        if (!sharedFieldsOnly && facts.OwnShard is null && hasComparableLocalServer && players.Any(player => OfficialFleetOverlayRealtime.IsViewer(player, viewerPreferenceKey)))
            sameServer = players.Count(player => FleetServerRelationship.Resolve(player.SharedPresence,
                OfficialFleetOverlayRealtime.IsViewer(player, viewerPreferenceKey), player.ServerShard, localPresence, localShard) == FleetServerRelationshipKind.SameServer);
        var sameShardSummary = hasComparableLocalServer
            ? zh ? $"与你同分线 {Number(sameServer)} 人" : $"Same shard as you {Number(sameServer)}"
            : sharedFieldsOnly ? OfficialFleetOverlayRealtime.SameServerUnconfirmed(language)
                : zh ? "你尚未进入服务器" : "You are not in a server";
        var busiestServerSummary = ProjectBusiestServerSummary(
            countRows,
            localPresence,
            comparableShard,
            inGame,
            zh,
            sharedFieldsOnly);
        var topLocations = ProjectTopLocations(
            countRows,
            localPresence,
            comparableShard,
            hasComparableLocalServer,
            language,
            online,
            zh);

        if (!hasFleet)
        {
            return new OverlayOverviewProjectionResult(
                zh ? "舰队总览" : "FLEET OVERVIEW",
                zh ? "无舰队" : "No fleet",
                zh ? $"在线 {Number(online)}" : $"Online {Number(online)}",
                busiestServerSummary,
                zh ? "请先加入或创建组织" : "Join or create an organization first",
                "",
                "",
                "",
                StatusPalette.DisabledBrush,
                [],
                ShowsPlaceholder: true);
        }

        if (players.Count == 0)
        {
            return new OverlayOverviewProjectionResult(
                zh ? "\u8230\u961f\u603b\u89c8" : "FLEET OVERVIEW",
                zh ? "\u5728\u7ebf \u2014" : "Online —",
                zh ? "\u6e38\u620f\u4e2d \u2014" : "In game —",
                zh ? "\u4eba\u6570\u6700\u591a\u670d\u52a1\u5668 \u2014" : "Busiest server —",
                zh
                    ? "\u540c\u6b65\u540e\u5c06\u5728\u8fd9\u91cc\u663e\u793a\u5728\u7ebf\u3001\u6e38\u620f\u4e2d\u4e0e\u540c\u670d\u4fe1\u606f"
                    : "Fleet status will appear after synchronization",
                "",
                "",
                "",
                StatusPalette.DisabledBrush,
                [],
                ShowsPlaceholder: true);
        }

        return new OverlayOverviewProjectionResult(
            zh ? "舰队总览" : "FLEET OVERVIEW",
            zh
                ? $"在线 {Number(online)} / {Number(facts.Total)}"
                : $"Online {Number(online)} / {Number(facts.Total)}",
            zh
                ? $"游戏中 {Number(inGame)} / {Number(online)}"
                : $"In game {Number(inGame)} / {Number(online)}",
            busiestServerSummary,
            sameShardSummary,
            FormatLocation(topLocations.ElementAtOrDefault(1)),
            topLocations.Count == 0
                ? zh ? "暂无可显示地点" : "No visible locations"
                : "",
            topLocations.Count == 0
                ? zh
                    ? $"该地点 - / {Number(online)}"
                    : $"At location - / {Number(online)}"
                : "",
            ResolveStatusBrush(countRows, online),
            topLocations,
            ShowsPlaceholder: false)
        { Facts = facts };
    }

    /// <summary>
    /// Presence totals use local state for the verified viewer and shared state for peers.
    /// Place counts use the source's authorized fields.
    /// </summary>
    private static OverlayOverviewFacts ProjectFacts(
        IReadOnlyCollection<PlayerRow> players,
        PlayerPresenceKind localPresence,
        string? localShard,
        string? language,
        bool zh,
        bool sharedFieldsOnly,
        string? localOwnPlace,
        string? viewerPreferenceKey,
        int? sharedPeerCount)
    {
        bool Viewer(PlayerRow player) => OfficialFleetOverlayRealtime.IsViewer(player, viewerPreferenceKey);
        PlayerPresenceKind Presence(PlayerRow player) => Viewer(player) ? localPresence : player.SharedPresence;
        var self = players.FirstOrDefault(Viewer);
        var inGame = players.Where(player => Presence(player) == PlayerPresenceKind.InGame).ToArray();
        var viewerInGame = localPresence == PlayerPresenceKind.InGame;
        var ownShardId = viewerInGame ? localShard : null;
        var shardRows = inGame
            .Where(player => !Viewer(player))
            .Select(player => (player.ServerShard, player.ServerRegion));
        var online = players.Count(player => PlayerPresence.IsOnline(Presence(player)));
        var onlineCount = Math.Min(online, players.Count);
        var inGameCount = Math.Min(inGame.Length, onlineCount);
        // Without a verified viewer row, a matching shard may belong to the viewer.
        var maxSameServer = sharedPeerCount ?? (self is null ? 0 : Math.Max(0, inGameCount - (viewerInGame ? 1 : 0)));
        var groups = OverlayShardPresentation.Group(shardRows, ownShardId, zh);
        var shards = groups.Select(shard => shard.IsOwn && shard.Count > maxSameServer
            ? shard with { Count = maxSameServer } : shard).ToArray();
        System.Diagnostics.Debug.Assert(inGameCount <= onlineCount && onlineCount <= players.Count &&
            (shards.FirstOrDefault(shard => shard.IsOwn)?.Count ?? 0) <= maxSameServer,
            "Overview counts must satisfy same-shard peers <= in-game peers <= online <= total.");
        var ownPlace = !viewerInGame ? null
            : localOwnPlace ?? (self is not null && !sharedFieldsOnly && inGame.Contains(self) ? FleetLocationProjection.Resolve(self, language)?.DisplayName : null);
        var placeNames = players.Where(player =>
                (Viewer(player) && !sharedFieldsOnly ? localPresence : player.SharedPresence) == PlayerPresenceKind.InGame)
            .Where(player => !player.IsSelf || localOwnPlace is null)
            .Select(player => FleetLocationProjection.Resolve(player, language))
            .Where(location => location.HasValue)
            .Select(location => location!.Value.DisplayName.Trim());
        if (localOwnPlace is not null) placeNames = placeNames.Append(localOwnPlace.Trim());
        var places = placeNames
            .GroupBy(name => name, StringComparer.OrdinalIgnoreCase)
            .Select(group => new OverlayOverviewPlace(group.Key, group.Count(),
                ownPlace is not null && group.Key.Equals(ownPlace.Trim(), StringComparison.OrdinalIgnoreCase)))
            .OrderByDescending(place => place.IsOwn)
            .ThenByDescending(place => place.Count)
            .ThenBy(place => place.Name, StringComparer.OrdinalIgnoreCase)
            .ToArray();
        return new OverlayOverviewFacts(
            onlineCount,
            players.Count,
            inGameCount,
            players.Count(player => Presence(player) == PlayerPresenceKind.AppOnline),
            players.Count(player => Presence(player) == PlayerPresenceKind.Away),
            players.Count(player => !PlayerPresence.IsOnline(Presence(player))),
            ownPlace,
            shards.FirstOrDefault(shard => shard.IsOwn),
            shards,
            places,
            viewerInGame);
    }

    private static OverlayOverviewProjectionResult ProjectPartyRoom(
        IReadOnlyCollection<PlayerRow> players,
        OverlaySceneContext sceneContext,
        PlayerPresenceKind localPresence,
        string? localShard,
        string? language,
        bool zh)
    {
        var memberCount = sceneContext.RoomMemberCount > 0
            ? sceneContext.RoomMemberCount
            : players.Count;
        var online = players.Count(player =>
            PlayerPresence.IsOnline(ResolveFleetPresence(player, localPresence)));
        var inGame = players.Count(player =>
            ResolveFleetPresence(player, localPresence) == PlayerPresenceKind.InGame);
        var hasComparableLocalServer =
            localPresence == PlayerPresenceKind.InGame &&
            FleetServerRelationship.IsRecognizedShard(localShard);
        var sameServer = !hasComparableLocalServer
            ? 0
            : players.Count(player =>
                FleetServerRelationship.Resolve(
                    player.SharedPresence,
                    player.IsSelf,
                    player.ServerShard,
                    localPresence,
                    localShard) == FleetServerRelationshipKind.SameServer);
        var peers = players.Where(player => !player.IsSelf && player.SharedPresence == PlayerPresenceKind.InGame).ToArray();
        var hasCompleteServerEvidence = StarBridge.Core.Overlay.InformationOverlayServerEvidence.CanReportPeerCount(
            localPresence == PlayerPresenceKind.InGame, hasComparableLocalServer,
            peers.Length, peers.Count(player => FleetServerRelationship.IsRecognizedShard(player.ServerShard)));
        var sameShardSummary = !hasComparableLocalServer
            ? zh ? "你尚未进入服务器" : "You are not in a server"
            : !hasCompleteServerEvidence
                ? zh ? "同服务器人数待确认" : "Same-server count unavailable"
                : zh ? $"房间内与你同服务器 {Number(sameServer)} 人" : $"Room peers on your server {Number(sameServer)}";
        var busiestServerSummary = ProjectBusiestServerSummary(
            players,
            localPresence,
            localShard,
            inGame,
            zh);
        var topLocations = ProjectTopLocations(
            players,
            localPresence,
            localShard,
            hasComparableLocalServer,
            language,
            online,
            zh);

        return new OverlayOverviewProjectionResult(
            zh ? "房间概况" : "ROOM OVERVIEW",
            zh
                ? $"成员 {Number(memberCount)} / {(sceneContext.RoomCapacity > 0 ? Number(sceneContext.RoomCapacity) : "—")}"
                : $"Members {Number(memberCount)} / {(sceneContext.RoomCapacity > 0 ? Number(sceneContext.RoomCapacity) : "—")}",
            zh
                ? $"游戏中 {Number(inGame)} / {Number(memberCount)}"
                : $"In game {Number(inGame)} / {Number(memberCount)}",
            busiestServerSummary,
            string.Join("\n", new[] {
                string.Join(" · ", new[] { sceneContext.RoomTitle,
                    string.IsNullOrWhiteSpace(sceneContext.RoomHostDisplay) ? null : (zh ? "房主 " : "Host ") + sceneContext.RoomHostDisplay }
                    .Where(value => !string.IsNullOrWhiteSpace(value))),
                sceneContext.RoomGoal, sameShardSummary }.Where(value => !string.IsNullOrWhiteSpace(value))),
            FormatLocation(topLocations.ElementAtOrDefault(1)),
            topLocations.Count == 0
                ? zh ? "暂无可显示地点" : "No visible locations"
                : "",
            topLocations.Count == 0
                ? zh
                    ? $"该地点 - / {Number(online)}"
                    : $"At location - / {Number(online)}"
                : "",
            ResolveStatusBrush(players, online),
            topLocations,
            ShowsPlaceholder: false)
        { RoomSameServerCount = hasCompleteServerEvidence ? sameServer : 0 };
    }

    private static IReadOnlyList<OverlayOverviewLocationCount> ProjectTopLocations(
        IReadOnlyCollection<PlayerRow> players,
        PlayerPresenceKind localPresence,
        string? localShard,
        bool hasComparableLocalServer,
        string? language,
        int onlineCount,
        bool zh)
    {
        var locations = players
            .Where(player =>
                player.SharedPresence == PlayerPresenceKind.InGame &&
                (!hasComparableLocalServer ||
                 player.IsSelf ||
                 FleetServerRelationship.Resolve(
                     player.SharedPresence,
                     player.IsSelf,
                     player.ServerShard,
                     localPresence,
                     localShard) == FleetServerRelationshipKind.SameServer))
            .Select(player => FleetLocationProjection.Resolve(player, language))
            .Where(location => location.HasValue)
            .Select(location => location!.Value)
            // Runtime aliases can carry different source keys while resolving to
            // the same user-visible place (for example inventory and quantum
            // identifiers for New Babbage). The overview must not render those
            // aliases as two locations.
            .GroupBy(location => location.DisplayName.Trim(), StringComparer.OrdinalIgnoreCase)
            .Select(group => new OverlayOverviewLocationCount(
                group
                    .Select(location => location.Key)
                    .OrderBy(key => key, StringComparer.OrdinalIgnoreCase)
                    .First(),
                group.Key,
                group.Count(),
                onlineCount,
                zh
                    ? $"该地点 {Number(group.Count())} / {Number(onlineCount)}"
                    : $"At location {Number(group.Count())} / {Number(onlineCount)}"))
            .OrderByDescending(location => location.Count)
            .ThenBy(location => location.DisplayName, StringComparer.OrdinalIgnoreCase)
            .Take(2)
            .ToArray();
        return locations;
    }

    private static string ProjectBusiestServerSummary(
        IReadOnlyCollection<PlayerRow> players,
        PlayerPresenceKind localPresence,
        string? localShard,
        int inGame,
        bool zh,
        bool sharedFieldsOnly = false)
    {
        var busiest = players
            .Where(player => ResolveFleetPresence(player, localPresence, sharedFieldsOnly) == PlayerPresenceKind.InGame)
            .Select(player => ResolveServerRegionCode(player, localShard, sharedFieldsOnly))
            .Where(region => !string.IsNullOrWhiteSpace(region))
            .Select(region => region!)
            .GroupBy(region => region, StringComparer.OrdinalIgnoreCase)
            .Select(group => new
            {
                Code = group.Key,
                Count = group.Count()
            })
            .OrderByDescending(server => server.Count)
            .ThenBy(server => server.Code, StringComparer.OrdinalIgnoreCase)
            .FirstOrDefault();

        if (busiest is not null)
        {
            var displayName = FormatOverviewRegionCode(busiest.Code, zh);
            return zh
                ? $"{displayName} · {Number(busiest.Count)} 人"
                : $"{displayName} · {Number(busiest.Count)}";
        }

        return inGame == 0
            ? zh ? "无人处于游戏中" : "No one is in game"
            : zh ? "暂无服务器区域" : "No server region data";
    }

    private static string? ResolveServerRegionCode(PlayerRow player, string? localShard, bool sharedFieldsOnly)
    {
        if (player.IsSelf && !sharedFieldsOnly)
        {
            return GameServerRegionPresentation.ResolvePreferredCode(localShard, player.ServerRegion);
        }

        return GameServerRegionPresentation.ResolvePreferredCode(
            player.ServerShard,
            player.ServerRegion);
    }

    private static string FormatOverviewRegionCode(string code, bool zh) => code switch
    {
        "US" => zh ? "美服" : "US",
        "EU" => zh ? "欧服" : "EU",
        "AU" => zh ? "澳服" : "Australia",
        "ASIA" => zh ? "亚服" : "Asia",
        _ => code
    };

    private static Brush ResolveStatusBrush(IReadOnlyCollection<PlayerRow> players, int online)
    {
        if (players.Count == 0 || online == 0)
        {
            return StatusPalette.DisabledBrush;
        }

        return online == players.Count
            ? StatusPalette.SuccessBrush
            : StatusPalette.InfoBrush;
    }

    private static PlayerPresenceKind ResolveFleetPresence(
        PlayerRow player,
        PlayerPresenceKind localPresence,
        bool sharedFieldsOnly = false) =>
        player.IsSelf && !sharedFieldsOnly
            ? localPresence
            : player.SharedPresence;

    private static string FormatLocation(OverlayOverviewLocationCount? location) =>
        location is null
            ? ""
            : location.Text;

    private static string Number(int value) =>
        value.ToString(CultureInfo.InvariantCulture);
}
