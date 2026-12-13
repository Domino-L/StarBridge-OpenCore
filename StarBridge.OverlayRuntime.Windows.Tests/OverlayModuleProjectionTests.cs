using System.Reflection;
using System.Windows.Media;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Overlay;

namespace StarBridge.Desktop.Tests;

internal static class OverlayModuleProjectionTests
{
    internal static void RunAll()
    {
        LiveUpdateDoesNotRebaseChat();
        ChatSourceColorsResolveCollisionsInKeyOrder();
        LiveChatSourceColorsSurviveMembershipChanges();
        MultiChatKeepsIndependentSequences();
        RealtimeExpiryRemainsUnknown();
        var now = DateTimeOffset.UtcNow;
        const string owner = "fixture-owner";
        var orgLease = new OverlaySourceLease(OverlaySourceMode.Community, "org", owner, 1, now.AddSeconds(40));
        var roomLease = new OverlaySourceLease(OverlaySourceMode.Room, "room", owner, 1, now.AddSeconds(30));
        var room = new InformationOverlayRoomContent("room", "Room fixture", "Goal", 6, "RoomHandle",
            [new("Room member", "RoomHandle", true, "InGame", "", "", "US") { PreferenceKey = "fixture-peer" }],
            [new(1, "Room member", "RoomHandle", "Room message", now, false)]);
        var community = new InformationOverlayCommunityContent("org", "Organization fixture",
            [new("OrgHandle", "Organization member", "Member", "AppOnline", "", "", "", false),
             new("OrgHandle2", "Other organization member", "Member", "AppOnline", "", "", "", false)])
        {
            AnnouncementTitle = "Organization notice", AnnouncementText = "Approved notice",
            Messages = [new(1, "Organization member", "OrgHandle", "Organization message", now, false)]
        };
        var roomSnapshot = new InformationOverlaySourceSnapshot(roomLease, roomLease.ValidUntil, room: room);
        var orgSnapshot = new InformationOverlaySourceSnapshot(orgLease, orgLease.ValidUntil, community: community);
        var policy = new OverlayPresetSources(new(OverlaySourceMode.Community, "org", owner), modules:
            new Dictionary<OverlaySourceModule, OverlaySourceBinding>
            { [OverlaySourceModule.Members] = new(OverlaySourceMode.Room), [OverlaySourceModule.Events] = new(OverlaySourceMode.Room) });
        var context = new OverlaySourceResolutionContext(owner, 1, now, OverlaySourceBinding.Automatic,
            roomLease, "org", new Dictionary<string, OverlaySourceLease> { ["org"] = orgLease });
        var current = true;
        var roomAuthorized = true;
        var orgAuthorized = true;
        var frame = InformationOverlayModuleFrame.Capture(policy, context,
            source => source.Mode == OverlaySourceMode.Room ? roomSnapshot : orgSnapshot, () => current,
            snapshot => snapshot.Room is null ? orgAuthorized : roomAuthorized);
        var projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
        Check(projection.Members.Scene.Context.Kind == OverlaySceneKind.PartyRoom && projection.Members.Scene.Players.Count == 1 &&
            projection.Overview.Scene.Context.Kind == OverlaySceneKind.Community && projection.Overview.Scene.Players.Count == 2,
            "Native projection keeps room roster and organization overview independent.");
        Check(projection.Chat.Chat.Single().Text == "Organization message" && projection.Notice.Command.NoticeText == "Approved notice" &&
            projection.Events.Scene.Context.Kind == OverlaySceneKind.PartyRoom,
            "Communication and event inputs carry their own source.");
        // 11-22 user ("名字是不是太长了？现在是单来源"): one chat source → rows carry no source name, the title says it
        Check(projection.Chat.Chat.All(m => m.SourceLabel is null && m.SourceColor is null) &&
            projection.Chat.SourceLabel == "Organization fixture",
            "A single chat source leaves each row to the sender's name and color; the module still names its source.");
        Check(OverlayViewModel.ShortChatSource("星海舰桥") == "星海舰桥" && OverlayViewModel.ShortChatSource("远航者联合工业") == "远航者联…" &&
            OverlayViewModel.ShortChatSource("Room fixture") == "Room fix…" && OverlayViewModel.ShortChatSource("  ") is null,
            "A mixed chat shortens each row's source to about four Chinese characters or eight Latin ones.");
        Check(projection.Members.SourceLabel == "Room fixture" && projection.Members.OwnSource &&
            projection.Overview.SourceLabel == "Organization fixture" && !projection.Overview.OwnSource,
            "Every module names its source; only modules with their own binding are marked own.");
        Check(!NativeInformationOverlayRuntime.IsModuleSelfPublisher("fixture-peer", projection.Events.Scene.Players),
            "A matching local handle without explicit self proof cannot suppress a mixed-source peer event.");
        var activity = new StarBridge.HostRuntime.Privacy.SharedActivityNotice("Fixture",
            new("fixture-event", "PlayerDied", now), () => true) { SourceKey = "Community:org" };
        Check(!NativeInformationOverlayRuntime.ActivityMatchesModule(activity, projection.Events) &&
            NativeInformationOverlayRuntime.ActivityMatchesModule(activity with { SourceKey = "Room:room" }, projection.Events) &&
            !NativeInformationOverlayRuntime.ActivityMatchesModule(activity with { SourceKey = null }, projection.Events),
            "Mixed events reject the other module's source and unscoped legacy events.");
        var settings = OverlayDisplaySettings.Default with { ShowNotice = true, ShowChat = true,
            ChatDisplayMode = OverlayChatDisplayMode.MessageList, ShowEventNotifications = false,
            AnimationFrameRate = OverlayAnimationFrameRate.Off };
        var model = new OverlayViewModel(new([]), settings, OverlayRosterSelectionSettings.Default,
            "en", false, projection.Notice.Command, PlayerPresenceKind.AppOnline, "");
        try
        {
            model.RefreshModules(projection, settings, OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
            var labels = model.ModuleSourceLabels;
            Check(labels.Members == "Room fixture" && labels.Events == "Room fixture" &&
                labels.Overview == "Organization fixture" && labels.Chat == "Organization fixture" &&
                labels.Own == (OverlayModuleFlags.Members | OverlayModuleFlags.Events),
                "Native render headers carry every module's source and mark only the overridden ones.");
            var eventPrefix = labels.RowPrefix(OverlayModuleFlags.Events, labels.Events);
            Check(OverlayModuleSourceLabels.Prefix("Fixture event", eventPrefix, false) == "[Room fixture] Fixture event" &&
                OverlayModuleSourceLabels.Prefix("Device event", eventPrefix, true) == "Device event" &&
                OverlayModuleSourceLabels.Prefix("", "Main fleet", false) == "[Main fleet]" &&
                labels.RowPrefix(OverlayModuleFlags.Chat, labels.Chat) is null,
                "Rows repeat only an own source and never misattribute device-local events to a remote source.");
            Check(model.ChatTitle == "ORGANIZATION CHAT", "organization chat never shows the organization's own name (11-13)");
            Check(model.SquadsTitle == "ORGANIZATION OVERVIEW" && model.MembersTitle == "ROOM: Room fixture" && model.Members.Any(m => m.DisplayName.Contains("Room")) &&
                !model.Members.Any(m => m.DisplayName.Contains("Organization")), "Real native ViewModel no longer shares a single roster across modules.");
            Check(model.ChatMessages.Any(m => m.Detail.Contains("Organization message")) && model.FleetNotice == "Approved notice",
                "Real native chat and announcement use the organization, not room context.");
            roomAuthorized = false;
            projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            model.RefreshModules(projection, settings, OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
            Check(!projection.Members.Available && projection.Members.Scene.Players.Count == 0 &&
                model.SquadsTitle == "ORGANIZATION OVERVIEW" && model.ChatMessages.Any(m => m.Detail.Contains("Organization message")) &&
                model.FleetNotice == "Approved notice", "Room withdrawal must not clear or replay the organization's notice/chat.");
            orgAuthorized = false;
            projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            model.RefreshModules(projection, settings, OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
            Check(model.ChatMessages.Count == 0 && model.FleetNotice.Length == 0 && !projection.Overview.Available,
                "Organization withdrawal clears its visible communication immediately.");
            Check(model.NotificationVisibility == System.Windows.Visibility.Visible && model.ChatVisibility == System.Windows.Visibility.Visible,
                "Unavailable enabled modules keep their fixed empty-state panels visible, without queued content.");
            Check(model.ModuleEmptyStates.Notice?.Headline == "This organization can't be reached right now" &&
                model.ModuleEmptyStates.Chat?.Headline == "This organization can't be reached right now" &&
                model.ModuleEmptyStates.Members?.Headline == "The current room can't be reached right now" &&
                model.ModuleSourceLabels.Overview == "Organization" && model.ModuleSourceLabels.Members == "Current room",
                "Empty states are specific to each source without exposing revoked names or old messages.");
            var hidden = InformationOverlayRuntimeProjection.ResolveVisibility(settings with { ShowNotice = false, ShowChat = false },
                new(true, true, true));
            Check(!hidden.ShowNotice && !hidden.ShowChat && !hidden.ShowEventNotifications,
                "An unavailable source never forces a user-disabled module on.");
            Check(OverlayModuleSourceCopy.Unavailable(OverlaySourceModule.Members,
                new(OverlaySourceMode.Room, null, false, "module_hidden"), InformationOverlayModuleSourceDisplay.None, "en") is null,
                "Inactive modules do not acquire unavailable-source messages.");
            current = false;
            projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            Check(!projection.Notice.Available && !projection.Chat.Available && !projection.Members.Available,
                "Account change invalidates every projected module.");
        }
        finally { model.ClearAuthorizedContent(); }
        Check(model.ModuleSourceLabels == OverlayModuleSourceLabels.Empty, "Clearing authority removes source labels with the content.");
        Check(model.ModuleEmptyStates == OverlayModuleEmptyStates.Empty, "Clearing the window removes its presentation metadata as well.");
        Console.WriteLine("PASS mixed module projection and native ViewModel authorization isolation");
    }

    private static void RealtimeExpiryRemainsUnknown()
    {
        var now = DateTimeOffset.UtcNow;
        var lease = new OverlaySourceLease(OverlaySourceMode.Community, "org", "fixture", 1, now.AddSeconds(40));
        var snapshot = new InformationOverlaySourceSnapshot(lease, lease.ValidUntil,
            community: new("org", "Fixture", [new("Peer", "Peer", "Member", "InGame", "Ship", "Location", "US", false)]),
            clock: () => now, realtimeValidUntil: now.AddSeconds(30));
        var context = new OverlaySourceResolutionContext("fixture", 1, now, OverlaySourceBinding.Automatic, null,
            "org", new Dictionary<string, OverlaySourceLease> { ["org"] = lease });
        var frame = InformationOverlayModuleFrame.Capture(OverlayPresetSources.Default, context, _ => snapshot, () => true, _ => true);
        var projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
        Check(projection.NextValidationAt == now.AddSeconds(30), "Native deadline includes realtime freshness, not only the membership lease.");
        projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now.AddSeconds(30));
        var member = projection.Members.Scene.Players.Single();
        Check(projection.Members.Available && member.RealtimeStateUnknown && member.SharedShipDisplayText == "—" &&
            OverlayViewModel.LocalizeMemberLocation(member, "en") == "—",
            "Expired realtime fields are unknown, not offline or retained ship/location.");
        var overview = OverlayOverviewProjection.Project(projection.Overview.Scene.Players, projection.Overview.Scene.Context,
            true, PlayerPresenceKind.AppOnline, "", "en");
        Check(overview.Primary == "Realtime status unknown" && overview.Summary == "Members 1" && overview.TopLocations.Count == 0,
            "Stale realtime values never become an invented zero-online total or location grouping.");
        Check(projection.NextValidationAt == lease.ValidUntil, "After freshness expiry the native timer still schedules membership removal.");
        var room = new InformationOverlayRoomContent("room", "Fixture", "", 4, "SameHandle", [],
            [new(1, "Peer", "SameHandle", "Message", now, false)]);
        Check(!NativeInformationOverlayRuntime.ProjectRoom(room, OverlayScenePreference.PartyRoom, "en", explicitSelf: true).Chat.Single().IsSelf,
            "V2 room chat does not infer self from matching handles.");
    }

    private static void LiveUpdateDoesNotRebaseChat()
    {
        var now = DateTimeOffset.UtcNow;
        var lease = new OverlaySourceLease(OverlaySourceMode.Community, "org", "fixture", 1, now.AddSeconds(40));
        var authority = new object();
        var content = new InformationOverlayCommunityContent("org", "Fixture", [])
        { Messages = [new(1, "Member", "Member", "Old history", now, false)] };
        InformationOverlaySourceSnapshot Current() => new(lease, lease.ValidUntil, community: content, authorityStamp: authority);
        var context = new OverlaySourceResolutionContext("fixture", 1, now, OverlaySourceBinding.Automatic, null,
            "org", new Dictionary<string, OverlaySourceLease> { ["org"] = lease });
        var frame = InformationOverlayModuleFrame.Capture(OverlayPresetSources.Default, context, _ => Current(), () => true, _ => true);
        var settings = OverlayDisplaySettings.Default with { ShowChat = true, ChatDisplayMode = OverlayChatDisplayMode.FullScreenBarrage,
            ShowEventNotifications = false, AnimationFrameRate = OverlayAnimationFrameRate.Off };
        var first = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
        var model = new OverlayViewModel(new([]), settings, OverlayRosterSelectionSettings.Default, "en", false,
            first.Notice.Command, PlayerPresenceKind.AppOnline, "");
        try
        {
            model.RefreshModules(first, settings, OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
            Check(model.ChatMessages.Count == 0, "Initial history is not replayed as barrage.");
            content = content with { Messages = [.. content.Messages, new(2, "Member", "Member", "Live message", now, false)] };
            var next = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            Check(next.Chat.Identity == first.Chat.Identity && next.Chat.Available, "Payload updates preserve source identity and availability.");
            model.RefreshModules(next, settings, OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
            Check(model.ChatMessages.Any(m => m.Detail.Contains("Live message")), "New payload neither flashes empty nor rebases away the new barrage message.");
        }
        finally { model.ClearAuthorizedContent(); }
    }

    private static void ChatSourceColorsResolveCollisionsInKeyOrder()
    {
        // These three resource keys all prefer purple (slot 3).
        string[] collisions = ["Community:i", "Community:e", "Community:a"];
        var colors = OverlayChatSourcePalette.Assign(collisions);
        var reversed = OverlayChatSourcePalette.Assign(collisions.Reverse());
        Check(colors["Community:a"] == OverlayChatSourcePalette.Purple &&
            colors["Community:e"] == OverlayChatSourcePalette.Blue &&
            colors["Community:i"] == OverlayChatSourcePalette.Green &&
            colors.All(pair => reversed[pair.Key] == pair.Value),
            "Three colliding sources probe in ordinal key order, wrapping to the first free slot.");
        string[] distinct = ["Community:org", "Room:room"];
        var preferred = OverlayChatSourcePalette.Assign(distinct);
        var reordered = OverlayChatSourcePalette.Assign(distinct.Reverse());
        Check(preferred["Community:org"] == OverlayChatSourcePalette.Amber &&
            preferred["Room:room"] == OverlayChatSourcePalette.Purple &&
            preferred.All(pair => reordered[pair.Key] == pair.Value),
            "Noncolliding sources keep their preferred colors after reordering.");
    }

    private static void LiveChatSourceColorsSurviveMembershipChanges()
    {
        const string owner = "color-fixture";
        var now = DateTimeOffset.UtcNow;
        var assignments = new OverlayChatSourceAssignments();
        var allowed = new HashSet<string>(StringComparer.Ordinal) { "e", "i" };
        InformationOverlayModuleFrame Capture(long generation)
        {
            string[] ids = ["a", "e", "i"];
            var leases = ids.ToDictionary(id => id,
                id => new OverlaySourceLease(OverlaySourceMode.Community, id, owner, generation, now.AddMinutes(1)));
            var sources = new OverlayPresetSources(new(OverlaySourceMode.Community, "e", owner),
                chatSources: ids.Select(id => new OverlaySourceBinding(OverlaySourceMode.Community, id, owner)).ToArray());
            var context = new OverlaySourceResolutionContext(owner, generation, now, OverlaySourceBinding.Automatic, null, "e", leases);
            return InformationOverlayModuleFrame.Capture(sources, context, source =>
                new(leases[source.Id!], now.AddMinutes(1), community: new(source.Id!, source.Id!, [])
                { Messages = [new(1, "Peer", "peer", source.Id!, now, false)] }),
                () => true, snapshot => allowed.Contains(snapshot.Lease.Id!));
        }
        Dictionary<string, Color?> Colors(InformationOverlayModuleFrame frame, OverlayChatSourceAssignments? memory) =>
            NativeInformationOverlayRuntime.ProjectModules(frame, "en", now, chatAssignments: memory)
                .Chat.Chat.ToDictionary(message => message.Text, message => message.SourceColor);

        var first = Capture(1);
        var two = Colors(first, assignments);
        Check(two.Count == 2 && two["e"] == OverlayChatSourcePalette.Purple && two["i"] == OverlayChatSourcePalette.Blue,
            "The initial Community:e and Community:i allocations use the deterministic order.");
        allowed.Add("a");
        var three = Colors(first, assignments);
        Check(three.Count == 3 && three.Values.Distinct().Count() == 3 && three["a"] == OverlayChatSourcePalette.Green &&
            two.All(pair => three[pair.Key] == pair.Value), "Community:a probes around both retained colors.");
        allowed.Remove("a");
        var remaining = Colors(first, assignments);
        Check(remaining.Count == 2 && two.All(pair => remaining[pair.Key] == pair.Value),
            "Withdrawing Community:a releases its slot without recoloring the remaining sources.");
        // R2: five sources that all prefer purple share a colour; back at four they must not
        string[] five = ["Community:a", "Community:e", "Community:i", "Community:m", "Community:q"];
        var fiveColors = OverlayChatSourcePalette.Assign(five);
        var four = OverlayChatSourcePalette.Assign(five.Where(key => key != "Community:m"), fiveColors);
        Check(fiveColors["Community:q"] == fiveColors["Community:a"] && four.Count == 4 && four.Values.Distinct().Count() == 4 &&
            four["Community:a"] == fiveColors["Community:a"] && four["Community:e"] == fiveColors["Community:e"] &&
            four["Community:i"] == fiveColors["Community:i"] && four["Community:q"] == fiveColors["Community:m"],
            "Going from five sources back to four keeps the first holder of a shared colour and gives the other the freed one.");
        allowed.Add("a");
        var next = Capture(2);
        var fresh = Colors(next, null);
        Check(fresh.Count == 3 && Colors(next, assignments).All(pair => fresh[pair.Key] == pair.Value),
            "Changing generation starts a fresh deterministic allocation.");
        allowed.Remove("a");
        Colors(first, assignments);
        allowed.Add("a");
        var beforeClear = Colors(first, assignments);
        Check(beforeClear["e"] != fresh["e"], "The membership history differs from a fresh three-source allocation.");
        assignments.Clear();
        var afterClear = Colors(first, assignments);
        Check(afterClear.Count == fresh.Count && afterClear.All(pair => fresh[pair.Key] == pair.Value),
            "Explicit clearing starts a fresh deterministic allocation.");

        var projected = NativeInformationOverlayRuntime.ProjectModules(next, "en", now);
        var reordered = projected.Chat.ChatRowSources!.Reverse().ToDictionary(pair => pair.Key, pair => pair.Value);
        Check(projected.HasSameContent(projected with { Chat = projected.Chat with { ChatRowSources = reordered } }),
            "Equivalent source maps compare equal regardless of insertion order.");
        var key = reordered.Keys.First();
        reordered[key] = reordered[key] with { Label = "Renamed" };
        Check(!projected.HasSameContent(projected with { Chat = projected.Chat with { ChatRowSources = reordered } }),
            "Renaming a cached row source changes content even when the module title and messages are equal.");
        Check(projected.HasSameContent(projected with { Notice = projected.Notice with
            { ChatRowSources = new Dictionary<string, OverlayChatRowSource>() } }),
            "An empty source map is equivalent to an absent source map.");
    }

    private static void MultiChatKeepsIndependentSequences()
    {
        var now = DateTimeOffset.UtcNow;
        const string owner = "multi-fixture";
        var org = new OverlaySourceLease(OverlaySourceMode.Community, "org", owner, 1, now.AddSeconds(40));
        var room = new OverlaySourceLease(OverlaySourceMode.Room, "room", owner, 1, now.AddSeconds(40));
        long orgSequence = 100, roomSequence = 1;
        var orgContinuity = Guid.NewGuid();
        var roomContinuity = Guid.NewGuid();
        var orgAllowed = true;
        var accountAllowed = true;
        var includeRoomMessage = true;
        InformationOverlaySourceSnapshot Read(OverlayResolvedSource source) => source.Mode == OverlaySourceMode.Room
            ? new(room, room.ValidUntil, room: new("room", "Room fixture", "", 6, "", [],
                includeRoomMessage ? [new(roomSequence, "Peer", "peer", $"room-{roomSequence}", now, false)] : [])
                { ContinuityId = roomContinuity })
            : new(org, org.ValidUntil, community: new("org", "Organization fixture", [])
                {
                    ContinuityId = orgContinuity,
                    Messages = [new(orgSequence, "Peer", "peer", $"org-{orgSequence}", now, false)
                        { AuthorValidUntil = now.AddSeconds(20) }]
                });
        var policy = new OverlayPresetSources(new(OverlaySourceMode.Community, "org", owner),
            chatSources: [new(OverlaySourceMode.Room), new(OverlaySourceMode.Community, "org", owner)]);
        var context = new OverlaySourceResolutionContext(owner, 1, now, OverlaySourceBinding.Automatic, room, "org",
            new Dictionary<string, OverlaySourceLease> { ["org"] = org });
        var frame = InformationOverlayModuleFrame.Capture(policy, context, Read, () => accountAllowed,
            snapshot => snapshot.Lease.Mode == OverlaySourceMode.Room || orgAllowed);
        var settings = OverlayDisplaySettings.Default with { ShowChat = true, ChatShowSender = false,
            ChatDisplayMode = OverlayChatDisplayMode.FullScreenBarrage, ShowEventNotifications = false,
            AnimationFrameRate = OverlayAnimationFrameRate.Off };
        var initial = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
        var model = new OverlayViewModel(new([]), settings, OverlayRosterSelectionSettings.Default, "en", false,
            initial.Notice.Command, PlayerPresenceKind.AppOnline, "");
        var senderColor = Colors.OrangeRed;
        void Refresh()
        {
            var projected = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            var chat = projected.Chat.Chat.Select(message => message.Text.StartsWith("room-", StringComparison.Ordinal)
                ? message with { SenderColor = "#FF4500" } : message).ToArray();
            model.RefreshModules(projected with { Chat = projected.Chat with { Chat = chat } }, settings,
                OverlayRosterSelectionSettings.Default, "en", PlayerPresenceKind.AppOnline, "");
        }
        try
        {
            Refresh();
            Check(model.ChatMessages.Count == 0, "Multi-source barrage establishes separate silent history baselines.");
            Check(model.ChatTitle == "CHAT", "chat from a room and an organization together keeps the plain title (11-13)");
            var roomOnly = InformationOverlayModuleFrame.Capture(new OverlayPresetSources(new(OverlaySourceMode.Community, "org", owner),
                chatSources: [new(OverlaySourceMode.Room)]), context, Read, () => true, _ => true);
            var roomOnlyModel = new OverlayViewModel(new([]), settings, OverlayRosterSelectionSettings.Default, "zh", false,
                initial.Notice.Command, PlayerPresenceKind.AppOnline, "");
            try
            {
                var roomOnlyProjection = NativeInformationOverlayRuntime.ProjectModules(roomOnly, "zh", now);
                roomOnlyModel.RefreshModules(roomOnlyProjection, settings,
                    OverlayRosterSelectionSettings.Default, "zh", PlayerPresenceKind.AppOnline, "");
                Check(roomOnlyModel.ChatTitle == "房间聊天", "chat picked from rooms only reads room chat (11-13 请你定 1)");
                Check(roomOnlyProjection.Chat.Chat.Single() is { SourceLabel: null, SourceColor: null },
                    "An aggregate with only one available source has no row source label or color.");
            }
            finally { roomOnlyModel.ClearAuthorizedContent(); }
            roomSequence = 2;
            Refresh();
            Check(model.ChatMessages.Any(m => m.Detail.Contains("room-2")), "A lower room sequence is not swallowed by the organization's high watermark.");
            settings = settings with { ChatDisplayMode = OverlayChatDisplayMode.MessageList };
            roomSequence = orgSequence = 3;
            Refresh();
            Check(model.ChatMessages.Count == 2 && model.ChatMessages.Any(m => m.Detail.Contains("room-3")) &&
                model.ChatMessages.Any(m => m.Detail.Contains("org-3")), "Equal sequences from different sources are distinct messages.");
            var projection = NativeInformationOverlayRuntime.ProjectModules(frame, "en", now);
            var projectedColors = projection.Chat.Chat.ToDictionary(m => m.SourceKey!, m => m.SourceColor);
            Check(projectedColors.Values.All(color => color.HasValue) && projectedColors.Values.Distinct().Count() == 2 &&
                initial.Chat.Chat.All(m => m.SourceColor == projectedColors[m.SourceKey!]),
                "Two projected sources have distinct colors, stable across projection and message changes.");
            Check(projection.Chat.Chat.All(m => m.SourceLabel?.Contains("fixture") == true) &&
                model.ChatMessages.All(m => m.Title.Contains("Room fix…") || m.Title.Contains("Organiza…")) &&
                model.ChatMessages.All(m => !m.Title.Contains("Room ·") && !m.Title.Contains("Organization ·")),
                "Mixed sources keep a short source name on each row (no room/organization word), even when senders are hidden.");
            Check(model.CommunicationAppearanceActivities.Count == 0, "Mode switching establishes a silent companion baseline.");
            settings = settings with { ChatShowSender = true };
            Refresh();
            var orgRow = model.ChatMessages.Single(row => row.Detail == "org-3");
            var orgColor = projection.Chat.Chat.Single(m => m.Text == orgRow.Detail).SourceColor;
            Check(orgRow.Title.StartsWith("Organiza… · Peer", StringComparison.Ordinal) &&
                ((SolidColorBrush)orgRow.AccentBrush).Color == orgColor,
                "The whole mixed header gets the source color when its visible card is created.");
            typeof(OverlayViewModel).GetMethod("TickChatMessages", BindingFlags.Instance | BindingFlags.NonPublic)!
                .Invoke(model, [now.AddSeconds(20)]);
            Check(model.ChatMessages.Contains(orgRow) && orgRow.Title == "Organiza… · 未知成员" &&
                ((SolidColorBrush)orgRow.AccentBrush).Color == orgColor && orgRow.ChatSource.Color == orgColor,
                "Author expiry anonymizes the same card while keeping its source color.");
            roomSequence = orgSequence = 4;
            Refresh();
            Check(model.CommunicationAppearanceActivities.Count == 2, "Independent live sources each publish one content-free appearance activity.");
            orgAllowed = false;
            Refresh();
            Check(model.ChatMessages.Count == 1 && model.ChatMessages[0].Detail.Contains("room-4"), "Partial revocation preserves only the still-authorized room.");
            Check(model.ChatMessages[0].ChatSource.Color is null && !model.ChatMessages[0].Title.Contains("Room fix…"),
                "After a source leaves, the retained room row returns to single-source presentation.");
            Check(model.CommunicationAppearanceActivities.Count == 1, "Partial revocation removes withdrawn optional appearance activity before rendering.");
            settings = settings with { ChatDisplayMode = OverlayChatDisplayMode.FullScreenBarrage };
            Refresh();
            orgAllowed = true;
            Refresh();
            Check(model.ChatMessages.Count == 0, "Readmission does not replay old organization history as live barrage.");
            roomSequence = orgSequence = 5;
            Refresh();
            var retainedRoom = model.ChatMessages.Single(row => row.Detail == "room-5");
            var sourceColor = retainedRoom.ChatSource.Color;
            Check(sourceColor.HasValue && sourceColor != senderColor &&
                ((SolidColorBrush)retainedRoom.AccentBrush).Color == sourceColor,
                "The retained room row starts out using its source color instead of the sender color.");
            includeRoomMessage = false;
            Refresh();
            Check(model.ChatMessages.Contains(retainedRoom) && retainedRoom.ChatSource.Color == sourceColor,
                "The same barrage row outlives the message in the bounded snapshot.");
            orgAllowed = false;
            Refresh();
            Check(model.ChatMessages.Count == 1 && ReferenceEquals(model.ChatMessages[0], retainedRoom) &&
                retainedRoom.ChatSource.Color is null && !retainedRoom.Title.Contains("Room fix…") &&
                ((SolidColorBrush)retainedRoom.AccentBrush).Color == senderColor,
                "The cached room row restores its sender brush when the other source leaves.");
            accountAllowed = false;
            Refresh();
            Check(model.ChatMessages.Count == 0, "Account invalidation clears the whole aggregate.");
        }
        finally { model.ClearAuthorizedContent(); }
        Console.WriteLine("PASS multi-chat independent sequences, labels, mode switching and partial revocation");
    }

    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
}
