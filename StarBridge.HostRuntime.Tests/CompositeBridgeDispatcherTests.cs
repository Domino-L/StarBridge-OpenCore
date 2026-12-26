using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static class CompositeBridgeDispatcherTests
{
    internal static Task MapsProfileZone()
    {
        Require(HostBridgeDispatcher.ProfileTimeZoneId("China Standard Time") == "Asia/Shanghai",
            "A Windows time zone must map to its IANA name.");
        Require(HostBridgeDispatcher.ProfileTimeZoneId("Unmapped Standard Time") == "Unmapped Standard Time",
            "An unmapped Windows name must survive intact.");
        return Task.CompletedTask;
    }

    internal static async Task ReadsLocalZone()
    {
        const string name = "host.getLocalTimeZone";
        Require(FlutterRequestRoutingTests.Owner(name) == "_host", "The local zone belongs to the Host.");
        using var dispatcher = new CompositeBridgeDispatcher(
            new HostBridgeDispatcher("zone-test", () => 7), new RecordingDispatcher(), new RecordingDispatcher());
        var request = BridgeEnvelope.Request(name, "read-zone", 7, new { });
        var response = (await dispatcher.DispatchAsync(request)).Response;
        Require(response.Status == BridgeResponseStatuses.Ok && response.AccountContext is null &&
            response.Payload.EnumerateObject().Single().Name == "timeZoneId" &&
            response.Payload.GetProperty("timeZoneId").GetString() == HostBridgeDispatcher.ProfileTimeZoneId(TimeZoneInfo.Local.Id),
            "The Host must return just the mapped local zone.");
        var stale = BridgeEnvelope.Request(name, "stale-zone", 6, new { });
        Require((await dispatcher.DispatchAsync(stale)).Response.Error != null, "Reject stale generations.");
    }

    internal static Task RoutesLocalRecordsRequests() => RoutesAccountRequests([
        "localRecords.settings", "localRecords.setEnabled", "localRecords.noticeShown", "localRecords.summary",
        "localRecords.import", "localRecords.ship.read", "localRecords.ship.assign", "localRecords.ship.unassign"]);

    internal static Task RoutesHangarImageRequests() => RoutesAccountRequests(
        StarBridge.HostRuntime.Hangar.HangarImageDraftBridge.Requests);

    internal static async Task LocalRecordsReachesAccountRuntime()
    {
        using var runtime = new AccountBridgeRuntime(new StarBridge.HostRuntime.Account.EnvironmentLockedAccountBridgeHost("test"));
        using var dispatcher = new CompositeBridgeDispatcher(new RecordingDispatcher(), runtime, new RecordingDispatcher());
        var request = BridgeEnvelope.Request("localRecords.settings", "composed-local-records", runtime.Generation, new { });
        var response = (await dispatcher.DispatchAsync(request)).Response;
        Require(response.Status == BridgeResponseStatuses.Ok && response.Payload.GetProperty("state").GetString() == "unavailable",
            "An unconfigured account runtime returns its local-records state, not the composite unavailable error.");
        runtime.BlockFirstUseAccountRequests();
        response = (await dispatcher.DispatchAsync(request)).Response;
        Require(response.Error?.Code == "account.local_mode", "Forwarding preserves the account retirement gate.");
    }

    internal static async Task RoutesAccountRequests(IEnumerable<string> names)
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        foreach (var name in names)
        {
            using var cancellation = new CancellationTokenSource();
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 7,
                new { schemaVersion = 1 }, new BridgeAccountContext("test", "fixture", "owner"));
            var response = await dispatcher.DispatchAsync(request, cancellation.Token);
            Require(response.Response.Status == BridgeResponseStatuses.Ok && account.Requests.LastOrDefault() == request,
                $"{name} must reach account; got {response.Response.Error?.Code}.");
            Require(account.LastToken == cancellation.Token, "Account forwarding preserves cancellation.");
        }
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0, "Account requests keep their owner.");
    }

    internal static async Task RoutesOverlayFleetRequests()
    {
        using var host = new RecordingDispatcher(); using var account = new RecordingDispatcher(); using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        foreach (var name in new[] { "overlayScenes.read", "overlayScenes.select", "overlayScenes.focusCommunity", "overlayScenes.focusFleet" })
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 7, new { schemaVersion = 1 },
                new BridgeAccountContext("fixture", "scm", "overlay-fleet-owner"));
            var response = await dispatcher.DispatchAsync(request);
            Require(response.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(account.Requests.Last(), request),
                "Both transient page focuses reach the account owner through the same existing overlayScenes route.");
        }
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0, "Page focus is never dispatched as persisted application preferences.");
    }

    internal static async Task RoutesAchievementRequests()
    {
        using var host = new RecordingDispatcher(); using var account = new RecordingDispatcher(); using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        var request = BridgeEnvelope.Request("achievements.read", Guid.NewGuid().ToString("N"), 7,
            new { schemaVersion = 1 }, new BridgeAccountContext("test", "scm", "synthetic-achievement"));
        var response = await dispatcher.DispatchAsync(request);
        Require(response.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(account.Requests.Single(), request), "Achievement collection reaches account dispatch with its original generation and owner.");
        // Account commands keep the caller's cancellation through the production router.
        using (var cancellation = new CancellationTokenSource())
        {
            var claim = BridgeEnvelope.Request("account.supportClaim", Guid.NewGuid().ToString("N"), 7,
                new { schemaVersion = 1 }, request.AccountContext);
            var result = await dispatcher.DispatchAsync(claim, cancellation.Token);
            Require(result.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(account.Requests.Last(), claim) &&
                account.LastToken == cancellation.Token, "Account commands retain cancellation.");
        }
        // An older client may still ask for the removed picker: refused like any unknown request.
        var picker = await dispatcher.DispatchAsync(BridgeEnvelope.Request("achievementIdeas.pickImage", Guid.NewGuid().ToString("N"), 7,
            new { schemaVersion = 1 }, request.AccountContext));
        Require(picker.Response.Error?.Code == BridgeErrorCodes.CapabilityUnavailable && account.Requests.Count == 2,
            "The removed achievement idea picker stays closed.");
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0, "Achievements cannot become accountless host or settings operations.");
    }
    internal static async Task ObservesDirectMessages()
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        using var notifications = new StarBridge.HostRuntime.Notifications.NotificationSettingsBridgeDispatcher(
            Path.Combine(Path.GetTempPath(), "notice-routing-" + Guid.NewGuid().ToString("N")), () => 7);
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences, notifications: notifications);
        var time = DateTimeOffset.UtcNow;
        var key = new string('a', 64);
        for (var index = 0; index < 3; index++) {
            account.ResponsePayload = new { schemaVersion = 1, serverTime = time.AddSeconds(index), conversations = new[] {
                new { conversationKey = key, latestSequence = index == 0 ? 1 : 2, lastMessageIncoming = true,
                    unreadCount = 1, lastMessageAt = time.AddSeconds(index == 0 ? 0 : 1) }
            } };
            var request = BridgeEnvelope.Request("directMessages.read", Guid.NewGuid().ToString("N"), 7,
                new { schemaVersion = 1 }, new BridgeAccountContext("fixture", "fixture", "fixture"));
            var result = await dispatcher.DispatchAsync(request);
            Require(result.Response.Status == "ok", "Inbox response remains usable after observation.");
            Require(notifications.DirectMessageCandidates.Count == (index == 1 ? 1 : 0),
                "Composed inbox reads establish a quiet baseline, observe new messages once and suppress duplicates.");
        }
        Require(account.Requests.All(request => request.Name == "directMessages.read") && account.Requests.Count == 3,
            "Observation never submits read receipts or adds network commands.");
    }
    internal static async Task RoutesCommunityRequests()
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        var context = new BridgeAccountContext("test", "test", "owner");
        foreach (var name in new[] { "communities.read", "communities.execute", "communities.creationOptions", "communities.create", "communities.pickLogo", "communities.cropLogo", "communities.clearLogo", "communities.pickWideImage", "communities.cropWideImage", "communities.clearWideImage", "communities.workspace", "communities.logs", "communities.deleteLog", "communities.disbandPreview", "communities.disband", "communities.chat", "communities.chatDetail", "communities.markChatRead", "communities.sendChat", "communities.media", "communities.memberAvatars", "communities.profile", "communities.saveProfile", "communities.previewInvite", "communities.acceptInvite", "communities.admissions", "communities.manageAdmissions", "communities.roles", "communities.saveRoles", "communities.memberRole", "communities.saveMemberRole", "communities.memberRemoval", "communities.removeMember", "communities.ownershipTransfer", "communities.transferOwnership", "communities.ownershipExit", "communities.leaveWithSuccessor" })
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 2, new { schemaVersion = 1 }, context);
            var response = await dispatcher.DispatchAsync(request);
            Require(response.Response.Status == BridgeResponseStatuses.Ok, $"{name} must reach the account owner");
            Require(ReferenceEquals(account.Requests.Last(), request), "Organization payload and identity preserved.");
        }
        foreach (var name in new[] { "communities.announcements", "communities.announcementDetail", "communities.manageAnnouncements", "communities.ships", "communities.shipImage", "communities.reportShipImage", "communities.hangarSharing", "communities.saveHangarSharing" })
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 2, new { schemaVersion = 1 }, context);
            var response = await dispatcher.DispatchAsync(request);
            Require(response.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(account.Requests.Last(), request),
                "Announcement request and scoped identity reach the account owner.");
        }
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0, "Organization request never becomes a local preference write.");
    }
    // Use the exact names emitted by the Flutter profile adapter. Direct OAuth
    // tests cannot detect a missing route in NativeHost/Program's composition.
    internal static async Task RoutesPersonalProfileRequests()
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        using var cancellation = new CancellationTokenSource();
        var context = new BridgeAccountContext("development", "scm-development", "synthetic");
        foreach (var name in new[] { "personalProfile.getSelf", "personalProfile.updateSelf",
                     "personalProfile.migrationStatus", "personalProfile.migrationPreview", "personalProfile.migrationConfirm",
                     "gameplayTime.read", "gameplayTime.setConsent", "gameplayTime.retry", "gameplayTime.setVisibility",
                     "gameplayTime.historyStatus", "gameplayTime.historyPreview", "gameplayTime.historyConfirm",
                     "privacy.localRead", "privacy.localSave", "personalProfile.localRead", "personalProfile.localSave",
                     "eventSharing.read", "eventSharing.save", "friendSharing.read", "friendSharing.save",
                     "gameIdVisibility.read", "gameIdVisibility.save", "gameIdVisibility.saveCallsign", "gameIdVisibility.retrySync", "friendRequests.privacyRead", "friendRequests.privacyWrite",
                     "recentlyPlayed.privacyRead", "recentlyPlayed.privacyWrite",
                     "presence.read", "presence.set", "overlayRoster.read", "overlayRoster.update",
                     "accountSafety.read", "accountSafety.appeal", "friends.read", "friends.execute", "directMessages.read", "directMessages.send", "directMessages.markRead" })
        {
            var request = BridgeEnvelope.Request(
                name, Guid.NewGuid().ToString("N"), 7,
                new { schemaVersion = 1 }, context);
            var response = await dispatcher.DispatchAsync(request, cancellation.Token);
            Require(response.Response.Status == BridgeResponseStatuses.Ok,
                $"{name} must reach the account owner, got {response.Response.Error?.Code}");
            Require(ReferenceEquals(request, account.Requests.Last()),
                "Routing must preserve account context, generation and payload.");
            Require(account.LastToken == cancellation.Token, "Cancellation must be forwarded.");
        }
        Require(account.Requests.Count == 39, "All profile, social, gameplay, presence, overlay roster and privacy requests must reach account dispatch.");
        foreach (var name in new[] { "notificationInbox.read", "notificationInbox.markRead" }) {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 7, new { schemaVersion = 1 }, context);
            var response = await dispatcher.DispatchAsync(request, cancellation.Token);
            Require(response.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(request, account.Requests.Last()),
                "Inbox request must preserve the authenticated account context.");
        }
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0,
            "Profile requests must not reach lifecycle or settings dispatch.");
    }

    internal static async Task RoutesMarketplaceRequests()
    {
        using var host = new RecordingDispatcher(); using var account = new RecordingDispatcher(); using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        var owner = new BridgeAccountContext("test", "scm", "synthetic-market");
        // Every marketplace capability the account runtime advertises must be reachable through the production router.
        foreach (var name in new[] { "marketplace.read", "marketplace.preferences", "marketplace.trade", "marketplace.records", "marketplace.chat", "marketplace.notices", "marketplace.warehouse", "marketplace.contracts",
                     "marketplace.listings", "tradeProfile.read", "tradeProfile.write" })
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 7, new { schemaVersion = 1 }, owner);
            var result = await dispatcher.DispatchAsync(request);
            Require(result.Response.Status == BridgeResponseStatuses.Ok && ReferenceEquals(account.Requests.Last(), request),
                $"{name} must reach the account owner through the production router; got {result.Response.Error?.Code}.");
        }
        Require(host.Requests.Count == 0 && preferences.Requests.Count == 0, "Marketplace requests stay account-owned.");
    }
    internal static async Task RoutesHomeNews()
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        Uri? opened = null;
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences,
            homeNews: new HomeNewsBridgeDispatcher(null, new(() => true), () => 1, openPublicPage: uri => opened = uri));
        var read = await dispatcher.DispatchAsync(BridgeEnvelope.Request("home.news", "read", 1, new { lang = "zh" }));
        Require(read.Response.Payload.GetProperty("state").GetString() == "unavailable", "Missing public base.");
        var story = await dispatcher.DispatchAsync(BridgeEnvelope.Request("home.openNews", "open", 1, new { id = "unknown" }));
        Require(!story.Response.Payload.GetProperty("opened").GetBoolean() && opened is null, "Unknown news ID.");
        var source = await dispatcher.DispatchAsync(BridgeEnvelope.Request("home.openNewsSource", "source", 1, new { lang = "en" }));
        Require(source.Response.Payload.GetProperty("opened").GetBoolean() &&
            opened?.AbsoluteUri == "https://robertsspaceindustries.com/comm-link", "Fixed public source.");
        Require(host.Requests.Count + account.Requests.Count + preferences.Requests.Count == 0, "News stays public.");
    }

    internal static async Task PreservesOtherRoutes()
    {
        using var host = new RecordingDispatcher();
        using var account = new RecordingDispatcher();
        using var preferences = new RecordingDispatcher();
        using var dispatcher = new CompositeBridgeDispatcher(host, account, preferences);
        foreach (var name in new[] {
                     "host.hello", "account.getCurrent", "profile.getSelf",
                     "officialFleet.getCurrent", "gameIdentity.getPolicy",
                     "applicationPreferences.get", "applicationPreferences.update" })
        {
            var result = await dispatcher.DispatchAsync(
                BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 0));
            Require(result.Response.Status == BridgeResponseStatuses.Ok, $"Known route {name}");
        }
        var unknown = await dispatcher.DispatchAsync(
            BridgeEnvelope.Request("unregistered.get", "unknown-route", 0));
        Require(unknown.Response.Error?.Code == BridgeErrorCodes.CapabilityUnavailable,
            "Unknown capabilities must remain fail-closed.");
        Require(host.Requests.Count == 1, "Lifecycle route preserved.");
        Require(account.Requests.Count == 4, "Account routes preserved.");
        Require(preferences.Requests.Count == 2, "Settings routes preserved.");
    }

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class RecordingDispatcher : IBridgeRequestDispatcher
    {
        internal object? ResponsePayload;
        internal List<BridgeEnvelope> Requests { get; } = [];
        internal CancellationToken LastToken { get; private set; }
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

        public ValueTask<BridgeDispatchBatch> DispatchAsync(
            BridgeEnvelope request, CancellationToken cancellationToken = default)
        {
            Requests.Add(request);
            LastToken = cancellationToken;
            return ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request, ResponsePayload), []));
        }

        public void Dispose() { }
    }
}
