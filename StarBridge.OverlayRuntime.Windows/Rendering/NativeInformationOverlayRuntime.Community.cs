using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Overlay;

namespace StarBridge.Desktop;

public sealed partial class NativeInformationOverlayRuntime
{
    internal static OverlayModulePresentation ProjectModules(InformationOverlayModuleFrame frame,
        string language, DateTimeOffset now,
        StarBridge.HostRuntime.Presence.GameLogSessionSnapshot? localSession = null,
        StarBridge.Core.Presence.PlayerPresenceKind? localPresence = null,
        InformationOverlayLocalObservation? localDisplay = null,
        OverlayChatSourceAssignments? chatAssignments = null)
    {
        var contents = frame.ReadModules(now);
        var projected = new Dictionary<(OverlayResolvedSource, InformationOverlaySourceSnapshot?),
            (OverlaySceneSnapshot Scene, OverlayCommandState Command, OverlayChatMessage[] Chat)>();
        OverlayModuleScene Project(OverlaySourceModule module, InformationOverlayModuleContent? selected = null)
        {
            var content = selected ?? contents[module];
            var key = (content.Source, content.Snapshot);
            if (!projected.TryGetValue(key, out var scene))
            {
                var preference = content.Source.Mode == OverlaySourceMode.Room
                    ? OverlayScenePreference.PartyRoom : content.Source.Mode is OverlaySourceMode.Community or OverlaySourceMode.Fleet
                    ? OverlayScenePreference.Auto : OverlayScenePreference.Fleet;
                // v2 identities come from Host authority, not WPF's historical
                // matching-handle fallback. In particular events cannot mistake
                // a peer with the same display identity for a local echo.
                var room = content.Snapshot?.Room;
                if (room is not null) room = room with
                { Members = room.Members.Select(member => member with { IsSelf = member.IsSelf == true }).ToArray() };
                scene = ProjectSource(room, content.Snapshot?.Community, preference,
                    language, content.Source.Mode is OverlaySourceMode.Community or OverlaySourceMode.Fleet, localSession, localPresence, explicitSelf: true);
                if (localDisplay is not null && content.Source.Mode == OverlaySourceMode.Local && content.Source.Available)
                    scene = ProjectLocalOwned(localDisplay, language);
                if (content.Source.WaitingForAutomaticCandidate)
                    scene.Scene = scene.Scene with { Context = scene.Scene.Context with { WaitingForAutomaticCandidate = true } };
                // In particular, a missing explicit module remains empty: it must
                // not fall through to a room, another organization or local self.
                if (!content.Source.Available)
                    scene = (scene.Scene with { Players = [], HasContent = false }, scene.Command, []);
                projected.Add(key, scene);
            }
            // Every visible module names its source, using only Host's per-read name.
            var label = content.Source.UnavailableReason == "module_hidden" ? null
                : OverlayModuleSourceCopy.Label(content.Source.Mode, content.Display.Name, language);
            var identity = content.Source.Available
                ? $"{frame.OwnerKey}:{frame.Generation}:{content.Source.ResourceKey}:{content.Snapshot?.Room?.ContinuityId ?? content.Snapshot?.Community?.ContinuityId}"
                : null;
            // The chat title stays semantic ("organization comms"); its trailing label names the source.
            return new(module == OverlaySourceModule.Chat
                    ? scene.Scene with { Players = [], Context = scene.Scene.Context with
                        { ChatChannelTitle = null, IsMainFleetChat = content.Source.Mode == OverlaySourceMode.Fleet } }
                    : module == OverlaySourceModule.Notice ? scene.Scene with { Players = [] } : scene.Scene,
                module == OverlaySourceModule.Notice ? scene.Command : BuildCommandState(language) with { NoticeTitle = "", NoticeText = "" },
                module == OverlaySourceModule.Chat ? scene.Chat.Select(message => message with
                    { SourceKey = identity, IsMainFleet = content.Source.Mode == OverlaySourceMode.Fleet }).ToArray() : [], label, content.Source.Available, identity)
            { ResourceKey = content.Source.ResourceKey, OwnSource = content.Display.OwnSource,
                EmptyMessage = OverlayModuleSourceCopy.Unavailable(module, content.Source, content.Display, language),
                ChatSourceKeys = module == OverlaySourceModule.Chat && identity is not null ? [identity] : [] };
        }
        var chat = Project(OverlaySourceModule.Chat);
        var chatContents = contents[OverlaySourceModule.Chat].ChatSources;
        var parts = chatContents?.Select(content => Project(OverlaySourceModule.Chat, content)).ToArray();
        var activeKeys = (parts ?? [chat]).Where(part => part.Available)
            .Select(part => part.ResourceKey).OfType<string>();
        var sourceColors = chatAssignments is not null
            ? chatAssignments.Update(frame.OwnerKey, frame.Generation, activeKeys)
            : OverlayChatSourcePalette.Assign(activeKeys);
        if (chatContents is not null && parts is not null)
        {
            var rowSources = new Dictionary<string, OverlayChatRowSource>(StringComparer.Ordinal);
            if (sourceColors.Count > 1)
                foreach (var (part, content) in parts.Zip(chatContents))
                    if (part.Identity is { } identity && content.Source.ResourceKey is { } key)
                        rowSources[identity] = new(ChatSourceName(content), sourceColors[key]);
            var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
            const string channel = OverlayViewModel.MultiChatChannel;
            // 11-13 user (请你定 1): rooms only read "room chat", organizations only "organization chat"; only a
            // mix of both keeps the plain "chat"
            var rooms = chatContents.Count(content => content.Source.Mode == OverlaySourceMode.Room);
            var mixed = rooms > 0 && rooms < chatContents.Count;
            chat = chat with
            {
                Scene = localDisplay is not null
                    ? new([], false, OverlaySceneContext.Local(OverlayScenePreference.Fleet))
                    : new([], parts.Any(p => p.Available), new(OverlayScenePreference.Auto,
                        rooms > 0 && !mixed ? OverlaySceneKind.PartyRoom : OverlaySceneKind.Community,
                        zh ? "聊天" : "CHAT", false, ChatChannelId: channel, ChatChannelTitle: mixed ? zh ? "聊天" : "CHAT" : null)
                    { IsMainFleetChat = chatContents.Count > 0 && chatContents.All(c => c.Source.Mode == OverlaySourceMode.Fleet) }),
                Chat = parts.SelectMany(p => p.Chat).Select(message =>
                {
                    var source = rowSources.GetValueOrDefault(message.SourceKey ?? "");
                    return message with { ChannelId = channel, SourceLabel = source.Label, SourceColor = source.Color };
                }).ToArray(),
                // Stable aggregate identity; individual membership incarnations
                // govern queued messages and watermarks, not the whole module.
                Identity = $"{frame.OwnerKey}:{frame.Generation}:multi-chat",
                Available = parts.Any(p => p.Available), ResourceKey = null, OwnSource = true,
                SourceLabel = parts.Any(p => p.SourceLabel is not null)
                    ? OverlayModuleSourceCopy.JoinLabels(parts.Select(p => p.SourceLabel).OfType<string>(), language) : null,
                ChatSourceKeys = parts.SelectMany(p => p.ChatSourceKeys ?? []).Distinct().Order(StringComparer.Ordinal).ToArray(),
                ChatRowSources = rowSources,
                EmptyMessage = parts.Any(p => p.Available) || chatContents.All(c => c.Source.UnavailableReason == "module_hidden")
                    ? null : OverlayModuleSourceCopy.MultiChatUnavailable(language)
            };
        }
        return new(Project(OverlaySourceModule.Notice), Project(OverlaySourceModule.Overview),
            Project(OverlaySourceModule.Members), chat, Project(OverlaySourceModule.Events),
            $"{frame.OwnerKey}:{frame.Generation}")
        {
            NextValidationAt = contents.Where(p => p.Value.Source.Available && p.Value.Snapshot is not null)
                .SelectMany(p => p.Key is OverlaySourceModule.Notice or OverlaySourceModule.Chat
                    ? new[] { p.Value.Snapshot!.CommunicationValidUntil }
                    : new[] { p.Value.Snapshot!.RealtimeValidUntil, p.Value.Snapshot!.Lease.ValidUntil })
                .Concat((chatContents ?? []).Where(c => c.Snapshot is not null && c.Source.Available)
                    .Select(c => c.Snapshot!.CommunicationValidUntil))
                .Where(deadline => deadline > now).Select(deadline => (DateTimeOffset?)deadline).Min()
        };
    }

    private static string? ChatSourceName(InformationOverlayModuleContent content)
    {
        var label = content.Source.Mode == OverlaySourceMode.Room
            ? content.Snapshot?.Room?.Title : content.Snapshot?.Community?.Name;
        return string.IsNullOrWhiteSpace(label) ? null : label;
    }

    private bool SafeReadAutomaticCandidatesPending()
    { try { return ReadLocalSource() is null && ReadFrameAccount(owner => owner.AutomaticOverlayCandidatesPending,
            () => _automaticCandidatesPending?.Invoke() == true, false); } catch { return false; } }

    private string? SafeReadSourceMode()
    { if (ReadLocalSource() is not null) return "local"; try { return ReadFrameAccount(owner => owner.CurrentOverlaySceneMode, _sceneModeProvider, null); } catch { return "unavailable"; } }
    private static OverlayScenePreference SourcePreference(string? mode, OverlayScenePreference legacy) => mode switch
    {
        null => legacy, "auto" or "community" => OverlayScenePreference.Auto,
        "room" => OverlayScenePreference.PartyRoom, _ => OverlayScenePreference.Fleet
    };
    private static Guid? SourceContinuity(OverlaySceneKind kind,
        InformationOverlayRoomContent? room, InformationOverlayCommunityContent? community) => kind switch
    {
        OverlaySceneKind.PartyRoom => room?.ContinuityId,
        OverlaySceneKind.Community => community?.ContinuityId,
        _ => null
    };
    private InformationOverlayCommunityContent? SafeReadCommunity()
    {
        if (ReadLocalSource() is not null) return null;
        try { return ReadFrameAccount(owner => owner.CurrentCommunityOverlay, _communityProvider, null); }
        catch { return null; }
    }

    internal static (OverlaySceneSnapshot Scene, OverlayCommandState Command, OverlayChatMessage[] Chat)
        ProjectSource(InformationOverlayRoomContent? room, InformationOverlayCommunityContent? community,
            OverlayScenePreference preference, string language, bool explicitCommunity = false,
            StarBridge.HostRuntime.Presence.GameLogSessionSnapshot? localSession = null,
            StarBridge.Core.Presence.PlayerPresenceKind? localPresence = null, bool explicitSelf = false)
    {
        var source = InformationOverlaySourcePolicy.Resolve(preference, room is not null,
            hasFleet: false, community is not null, explicitCommunity);
        if (source.Kind == InformationOverlaySourceKind.PartyRoom && source.IsAvailable)
        {
            var projected = ProjectRoom(room, preference, language, explicitSelf);
            return (ProjectLocalSelf(projected.Scene, localSession, localPresence, language), projected.Command, projected.Chat);
        }
        if (source.Kind != InformationOverlaySourceKind.Community || community is null)
        {
            if (source.Kind is InformationOverlaySourceKind.Community or InformationOverlaySourceKind.PartyRoom)
            {
                var kind = source.Kind == InformationOverlaySourceKind.Community ? OverlaySceneKind.Community : OverlaySceneKind.PartyRoom;
                var zhSource = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
                var sourceTitle = kind == OverlaySceneKind.Community ? zhSource ? "组织概况" : "ORGANIZATION OVERVIEW" : zhSource ? "房间概况" : "ROOM OVERVIEW";
                var unavailable = kind == OverlaySceneKind.Community ? zhSource ? "组织信息暂不可用" : "Organization information unavailable" : zhSource ? "房间信息暂不可用" : "Room information unavailable";
                return (new([], false, new(preference, kind, "", true)), BuildCommandState(language) with { NoticeTitle = sourceTitle, NoticeText = unavailable }, []);
            }
            return ProjectRoom(null, preference, language);
        }
        // Match only trusted source keys. Callsigns and display names can collide.
        var usesRuntimePersonKeys = community.UsesRuntimePersonKeys ||
            community.Members.Any(member => member.RuntimePersonKey is not null);
        var viewerPersonKeys = community.Members
            .Where(member => member.RuntimePersonKey is not null && (member.IsSelf ||
                (!string.IsNullOrWhiteSpace(community.ViewerPreferenceKey) && community.ViewerPreferenceKey == member.PreferenceKey)))
            .Select(member => member.RuntimePersonKey).ToHashSet(StringComparer.Ordinal);
        var members = community.Members.Select(member => viewerPersonKeys.Contains(member.RuntimePersonKey)
                ? member with { IsSelf = true } : member)
            .Select((member, index) => (Member: member, Index: index))
            .GroupBy(row => string.IsNullOrWhiteSpace(row.Member.PreferenceKey)
                ? (Key: (string?)null, row.Index) : (Key: row.Member.PreferenceKey, Index: -1))
            .Select(group =>
            {
                var member = group.Last().Member;
                return member with { IsSelf = group.Any(row => row.Member.IsSelf) };
            })
            .Select((member, index) => (Member: member, Index: member.IsSelf && !usesRuntimePersonKeys ? -1 : index))
            .GroupBy(row => row.Index)
            .Select(group => group.Last().Member);
        var players = members.Select(member =>
        {
            var inGame = PlayerPresencePresentation.ResolveShared(member.Presence, "Online") == StarBridge.Core.Presence.PlayerPresenceKind.InGame;
            var player = OverlaySceneResolver.CreateRoomPlayer(new(member.Callsign, member.GameId)
            {
                PresenceText = member.Presence,
                ShipText = inGame ? member.Ship : "",
                LocationText = inGame ? member.Location : "",
                ShardText = inGame ? member.ServerShard ?? (community.SharedFieldsOnly ? "" : member.ServerRegion) : "",
                LocationHiddenReason = inGame ? member.LocationHiddenReason : null
            }, null, null);
            return player with
            {
                Role = member.Role,
                RawShip = inGame ? member.Ship : "",
                SharedShip = inGame ? member.Ship : "",
                AccountId = member.PreferenceKey,
                OfficialFleetRuntimePersonKey = member.RuntimePersonKey,
                ServerRegion = inGame && community.SharedFieldsOnly && !string.IsNullOrWhiteSpace(member.ServerRegion)
                    ? member.ServerRegion : player.ServerRegion,
                IsSelf = member.IsSelf,
                ShipConfidence = "Community",
                LocationConfidence = "Community",
                ArrivalPendingConfirmation = inGame && member.ArrivalPendingConfirmation,
                ArrivalTargetCode = inGame ? member.ArrivalTargetCode : null,
                ShowMemberActions = false,
                SharedEventTypes = 0,
                RealtimeStateUnknown = member.Presence == "Unknown"
            };
        }).ToArray();
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var traditional = language is "zh-Hant" or "zh-TW";
        var scene = new OverlaySceneSnapshot(players, true,
            new(preference, OverlaySceneKind.Community, community.Name, false,
                ChatChannelId: "organization:" + community.Code, ChatChannelTitle: community.Name)
            {
                SharedFieldsOnly = community.SharedFieldsOnly,
                UsesRuntimePersonKeys = usesRuntimePersonKeys,
                ViewerPreferenceKey = community.ViewerPreferenceKey,
                RealtimeUnknown = players.Length > 0 && players.All(player => player.RealtimeStateUnknown),
                LocalOwnPlace = community.SharedFieldsOnly && localPresence == StarBridge.Core.Presence.PlayerPresenceKind.InGame &&
                    localSession?.Location.State is "confirmed" or "likely" or "possible"
                    ? (zh ? localSession.Location.ChineseName : localSession.Location.EnglishName) ?? localSession.Location.EnglishName
                    : null
            });
        var command = BuildCommandState(language) with
        {
            NoticeTitle = community.AnnouncementTitle,
            NoticeText = community.AnnouncementText
        };
        var chat = community.Messages.Select(message => new OverlayChatMessage(message.Sequence,
            "organization:" + community.Code, message.SenderCallsign, message.SenderGameId,
            OverlayMessageText(message, language), message.CreatedAt, message.IsSystem,
            message.IsSelf == true, "") { AuthorValidUntil = message.AuthorValidUntil }).ToArray();
        return (community.SharedFieldsOnly ? scene : ProjectLocalSelf(scene, localSession, localPresence, language), command, chat);
    }
}
