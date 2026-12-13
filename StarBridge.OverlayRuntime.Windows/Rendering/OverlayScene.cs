namespace StarBridge.Desktop;

using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;

public enum OverlaySceneKind
{
    Fleet,
    PartyRoom,
    Community
}

public sealed record OverlaySceneContext(
    OverlayScenePreference Preference,
    OverlaySceneKind Kind,
    string DisplayName,
    bool IsFallback,
    string? RoomTitle = null,
    string? RoomGoal = null,
    string? RoomActivity = null,
    string? RoomHostDisplay = null,
    int RoomMemberCount = 0,
    int RoomCapacity = 0,
    string? RoomId = null,
    string? ChatChannelId = null,
    string? ChatChannelTitle = null,
    bool IsLocalOnly = false)
{
    // A complete privacy projection, including self; no local enrichment downstream.
    internal bool SharedFieldsOnly { get; init; }
    internal bool UsesRuntimePersonKeys { get; init; }
    internal string? ViewerPreferenceKey { get; init; }
    // The viewer's own place from the local game log, for the "you are here" line on
    // their own screen. Never counted into the organization's numbers or sent anywhere.
    internal string? LocalOwnPlace { get; init; }
    // The source's realtime went stale: every member it sent is unknown. Decided from the source rows, before the local
    // self row is filled in from the game log, which would otherwise hide it (review CX-VISOR-UNKNOWN-073-R1).
    internal bool RealtimeUnknown { get; init; }
    internal bool WaitingForAutomaticCandidate { get; init; }
    // Chat read only from the main fleet: its title says main fleet chat, not organization chat (user 11-27).
    internal bool IsMainFleetChat { get; init; }

    public static OverlaySceneContext Fleet(OverlayScenePreference preference, bool isFallback = false) =>
        new(preference, OverlaySceneKind.Fleet, "舰队", isFallback);

    public static OverlaySceneContext Local(OverlayScenePreference preference) =>
        Fleet(preference) with
        {
            DisplayName = "本地模式",
            ChatChannelId = null,
            ChatChannelTitle = null,
            IsLocalOnly = true
        };
}

public sealed record OverlaySceneSnapshot(
    IReadOnlyList<PlayerRow> Players,
    bool HasContent,
    OverlaySceneContext Context)
{
    public OverlayCommandState ApplySceneCommandState(OverlayCommandState commandState, bool zh)
    {
        if (Context.Kind != OverlaySceneKind.PartyRoom)
        {
            return commandState;
        }

        var title = zh ? "房间接入" : "ROOM LINK";
        var room = string.IsNullOrWhiteSpace(Context.RoomTitle)
            ? zh ? "当前房间" : "Current party"
            : Context.RoomTitle!;
        var capacity = Context.RoomCapacity > 0 ? Context.RoomCapacity : Context.RoomMemberCount;
        var text = zh
            ? $"已接入 {room} · {Context.RoomMemberCount}/{capacity} 人"
            : $"Linked to {room} · {Context.RoomMemberCount}/{capacity}";
        return commandState with { NoticeTitle = title, NoticeText = text };
    }
}

// Native presentation is independent for each module. A room member list must
// never become the input for an organization overview or announcement receipt.
internal readonly record struct OverlayChatRowSource(string? Label, System.Windows.Media.Color? Color);

internal sealed record OverlayModuleScene(OverlaySceneSnapshot Scene, OverlayCommandState Command,
    IReadOnlyList<OverlayChatMessage> Chat, string? SourceLabel, bool Available, string? Identity)
{
    internal string? ResourceKey { get; init; }
    internal OverlayModuleEmptyState? EmptyMessage { get; init; }
    internal IReadOnlyList<string>? ChatSourceKeys { get; init; }
    internal IReadOnlyDictionary<string, OverlayChatRowSource>? ChatRowSources { get; init; }
    // The module has its own source instead of following the shared choice.
    internal bool OwnSource { get; init; }
}

// Status is presentation metadata, never an announcement, event or chat row.
// In particular it cannot acquire a countdown, receipt or replay identity.
internal sealed record OverlayModuleEmptyStates(OverlayModuleEmptyState? Notice = null, OverlayModuleEmptyState? Overview = null,
    OverlayModuleEmptyState? Members = null, OverlayModuleEmptyState? Chat = null, OverlayModuleEmptyState? Events = null)
{
    internal static readonly OverlayModuleEmptyStates Empty = new();
    internal static OverlayModuleEmptyStates From(OverlayModulePresentation? modules) => modules is null ? Empty :
        new(modules.Notice.EmptyMessage, modules.Overview.EmptyMessage, modules.Members.EmptyMessage,
            modules.Chat.EmptyMessage, modules.Events.EmptyMessage);
}

// Every visible module names its source; Own marks modules that do not follow
// the shared choice, which the renderer accents and which keep row prefixes.
internal sealed record OverlayModuleSourceLabels(string? Notice = null, string? Overview = null,
    string? Members = null, string? Chat = null, string? Events = null)
{
    internal OverlayModuleFlags Own { get; init; }
    internal static readonly OverlayModuleSourceLabels Empty = new();
    internal static OverlayModuleSourceLabels From(OverlayModulePresentation? modules) => modules is null ? Empty :
        new(modules.Notice.SourceLabel, modules.Overview.SourceLabel, modules.Members.SourceLabel,
            modules.Chat.SourceLabel, modules.Events.SourceLabel)
        {
            Own = (modules.Notice.OwnSource ? OverlayModuleFlags.Notice : 0) |
                (modules.Overview.OwnSource ? OverlayModuleFlags.Overview : 0) |
                (modules.Members.OwnSource ? OverlayModuleFlags.Members : 0) |
                (modules.Chat.OwnSource ? OverlayModuleFlags.Chat : 0) |
                (modules.Events.OwnSource ? OverlayModuleFlags.Events : 0)
        };
    internal bool IsOwn(OverlayModuleFlags module) => (Own & module) != 0;
    // Event cards and barrage rows have no title, so only an own source is
    // repeated on each row; a shared source is already named by the header.
    internal string? RowPrefix(OverlayModuleFlags module, string? label) => IsOwn(module) ? label : null;
    internal static string Prefix(string title, string? label, bool deviceLocal) =>
        deviceLocal || string.IsNullOrWhiteSpace(label) ? title : title.Length == 0 ? $"[{label}]" : $"[{label}] {title}";
}

internal sealed record OverlayModulePresentation(OverlayModuleScene Notice, OverlayModuleScene Overview,
    OverlayModuleScene Members, OverlayModuleScene Chat, OverlayModuleScene Events, string ScopeKey)
{
    // Lease renewal alone is not a visual change. The runtime still reschedules
    // expiry even when it can avoid rebuilding the ViewModel and render state.
    internal DateTimeOffset? NextValidationAt { get; init; }
    internal bool HasSameContent(OverlayModulePresentation? other) => other is not null &&
        SameExceptChat(other) && Same(Chat, other.Chat);

    internal bool OnlyChatSourceColorsChanged(OverlayModulePresentation? previous) =>
        previous is not null && (Chat.ChatRowSources?.Count ?? 0) > 1 &&
        SameExceptChat(previous) && Same(Chat, previous.Chat, compareSourceColors: false) &&
        !Same(Chat, previous.Chat);

    private bool SameExceptChat(OverlayModulePresentation other) =>
        ScopeKey == other.ScopeKey && Same(Notice, other.Notice) && Same(Overview, other.Overview) &&
        Same(Members, other.Members) && Same(Events, other.Events);

    private static bool Same(OverlayModuleScene left, OverlayModuleScene right, bool compareSourceColors = true) =>
        left.Available == right.Available && left.Identity == right.Identity && left.ResourceKey == right.ResourceKey && left.SourceLabel == right.SourceLabel && left.EmptyMessage == right.EmptyMessage &&
        left.OwnSource == right.OwnSource &&
        (left.ChatSourceKeys ?? []).SequenceEqual(right.ChatSourceKeys ?? []) &&
        SameChatRowSources(left.ChatRowSources, right.ChatRowSources, compareSourceColors) &&
        left.Scene.HasContent == right.Scene.HasContent && left.Scene.Context == right.Scene.Context &&
        left.Scene.Players.SequenceEqual(right.Scene.Players) && left.Command == right.Command &&
        (compareSourceColors ? left.Chat.SequenceEqual(right.Chat) :
            left.Chat.Count == right.Chat.Count && left.Chat.Zip(right.Chat).All(pair =>
                pair.First == (pair.Second with { SourceColor = pair.First.SourceColor })));

    private static bool SameChatRowSources(IReadOnlyDictionary<string, OverlayChatRowSource>? left,
        IReadOnlyDictionary<string, OverlayChatRowSource>? right, bool compareSourceColors) =>
        (left?.Count ?? 0) == (right?.Count ?? 0) &&
        (left is null || left.All(pair => right is not null && right.TryGetValue(pair.Key, out var source) &&
            pair.Value.Label == source.Label && (!compareSourceColors || pair.Value.Color == source.Color)));
}

public static partial class OverlaySceneResolver
{

    internal static PlayerRow CreateRoomPlayer(
        PartyLobbyMemberPreview member,
        string? localPlayer,
        string? localCallsign)
    {
        var name = FirstNonEmpty(member.GameId, member.Callsign, "未知成员");
        var callsign = FirstNonEmpty(member.Callsign, member.GameId, name);
        var presence = ResolveRoomPresence(member.PresenceText);
        var online = PlayerPresence.IsOnline(presence);
        // Preserve the paused wire fact for comparison without changing the
        // public/shared offline presentation policy.
        var liveStatus = PlayerPresence.ToWireValue(
            PlayerPresencePresentation.Resolve(member.PresenceText, "Online") == PlayerPresenceKind.Paused
                ? PlayerPresenceKind.Paused : presence);
        var rawLocation = NormalizeRoomValue(member.LocationText, "等待位置同步");
        var location = FormatRoomLocation(rawLocation);
        var ship = ShipDisplayNamePresentation.ResolveChinese(
            member.ShipText,
            "等待舰船同步");
        var isSelf = MatchesIdentity(member.GameId, localPlayer, localCallsign) ||
                     MatchesIdentity(member.Callsign, localPlayer, localCallsign);
        return new PlayerRow(
            Name: name,
            Status: online ? "Online" : "Offline",
            Ship: ship,
            ShipInfo: PlayerSessionStatePresentation.IsSessionStateText(ship)
                ? ship
                : $"飞船：{ship}",
            Location: location,
            Callsign: callsign,
            AvatarPath: member.AvatarImageData,
            Initials: BuildInitials(callsign),
            Role: member.IsHost ? "房主" : "成员",
            RawShip: ship,
            ShipConfidence: "PartyRoom",
            LocationConfidence: "PartyRoom",
            RawLocation: rawLocation,
            IsSelf: isSelf,
            ShowMemberActions: false,
            ServerShard: member.ShardText,
            ServerRegion: ResolveRoomRegion(member.ShardText),
            LiveStatus: liveStatus,
            AccountId: member.AccountId,
            SharedOnlineStatus: online ? "Online" : "Offline",
            SharedLiveStatus: liveStatus,
            SharedShip: ship,
            SharedLocation: rawLocation) { LocationHiddenReason = member.LocationHiddenReason };
    }

    private static string FormatRoomLocation(string location)
    {
        if (PlayerSessionStatePresentation.IsSessionStateText(location) ||
            location.StartsWith("地点：", StringComparison.OrdinalIgnoreCase) ||
            location.StartsWith("可能在：", StringComparison.OrdinalIgnoreCase) ||
            location.StartsWith("可能离开：", StringComparison.OrdinalIgnoreCase) ||
            location.StartsWith("等待", StringComparison.OrdinalIgnoreCase))
        {
            return location;
        }

        return $"地点：{location}";
    }

    private static PlayerPresenceKind ResolveRoomPresence(string? value) =>
        string.IsNullOrWhiteSpace(value)
            ? PlayerPresenceKind.Offline
            : PlayerPresencePresentation.ResolveShared(value, "Online");

    private static bool MatchesIdentity(string? candidate, params string?[] identities) =>
        !string.IsNullOrWhiteSpace(candidate) &&
        identities.Any(identity => !string.IsNullOrWhiteSpace(identity) &&
                                   candidate.Equals(identity.Trim(), StringComparison.OrdinalIgnoreCase));

    private static string NormalizeRoomValue(string? value, string fallback)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return fallback;
        }

        return value.Trim()
            .Replace("飞船：", "", StringComparison.OrdinalIgnoreCase)
            .Replace("地点：", "", StringComparison.OrdinalIgnoreCase);
    }

    private static string? ResolveRoomRegion(string? value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Contains("等待", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        var resolved = GameServerRegionPresentation.ResolveRegion(value);
        if (!string.IsNullOrWhiteSpace(resolved))
        {
            return resolved;
        }

        var parts = value.Split('·', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        return parts.Length == 0 ? value.Trim() : parts[0];
    }

    private static string FirstNonEmpty(params string?[] values) =>
        values.FirstOrDefault(value => !string.IsNullOrWhiteSpace(value))?.Trim() ?? "?";

    private static string BuildInitials(string value)
    {
        var parts = value.Split([' ', '_', '-'], StringSplitOptions.RemoveEmptyEntries);
        return parts.Length == 0
            ? "?"
            : string.Concat(parts.Take(2).Select(part => char.ToUpperInvariant(part[0])));
    }
}
