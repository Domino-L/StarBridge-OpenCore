using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.Core.FleetChat;
using StarBridge.Core.Overlay;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static class OverlayFleetReaderTests
{
    private static JsonElement Json(object value) => JsonSerializer.SerializeToElement(value);
    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
    internal static Task Run() => Run(false, false);
    internal static Task RunModeratedWithoutSharing() => Run(false, false, sharingDisabled: true);
    internal static Task RunBlockedRuntimeIdentity() => Run(false, false, blocked: true);
    internal static Task RunRallyPrivacy() => Run(false, false, rallyPrivacy: "offline");
    internal static Task RunRallyConsentRevoked() => Run(false, false, rallyPrivacy: "revoked");
    internal static Task RunRallyVisibilityBeforeSend() => Run(false, false, rallyPrivacy: "beforeSend");
    internal static Task RunRallyVisibilityDuringRead() => Run(false, false, rallyPrivacy: "inFlight");
    internal static Task RunRallyOnlineResumes() => Run(false, false, rallyPrivacy: "resume");
    internal static Task RunExpiredEarlierPage() => Run(false, false, rosterTiming: "expiredPage");
    internal static Task RunCrossPagePresenceRevoked() => Run(false, false, rosterTiming: "duplicateOffline");
    internal static Task RunRosterDeadlineTolerance() => Run(false, false, rosterTiming: "withinTolerance");
    internal static Task RunExpiredViewerPageClearsSameServerProof() => Run(false, false, rosterTiming: "expiredViewer");
    internal static Task RunRosterExpiresDuringChatMerge() => Run(true, false, rosterTiming: "expiresInChat");
    internal static Task RunDuplicateAccount() => Run(false, false, duplicateAccount: true);
    internal static Task RunViewerTimeout() => Run(false, false, viewerTimeout: true);
    internal static Task RunCommunicationWake(string kind) => Run(true, true, activityChange: kind);
    internal static Task RunAuthors() => Run(true, true);
    internal static Task RunNeutralAuthors() => Run(true, false);
    internal static Task RunAuthorTransition(string state) => Run(true, true, state);

    private static async Task Run(bool chat, bool authors, string? transition = null, string? activityChange = null,
        bool duplicateAccount = false, bool viewerTimeout = false, bool sharingDisabled = false, bool blocked = false, string? rallyPrivacy = null,
        string? rosterTiming = null)
    {
        var root = Path.Combine(Path.GetTempPath(), "overlay-fleet-reader-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            using var handler = new Handler { Chat = chat, Authors = authors, DuplicateAccount = duplicateAccount, ViewerTimeout = viewerTimeout, SharingDisabled = sharingDisabled, Blocked = blocked, RosterTiming = rosterTiming };
            var options = new ScmOAuthOptions("fixture", new("https://fixture.invalid/"), new("https://fixture.invalid/"),
                new("https://fixture.invalid/"), "fixture", "fixture", "profile.read organizations.read", "/callback");
            using var communication = new CommunityClient(new("https://fixture.invalid/"), handler);
            var scm = new ScmHttpClient(handler);
            var vault = new Vault();
            var oauth = rosterTiming is not null
                ? new OAuthPkceClient(scm, vault, options) { OfficialFleetIdentityObservationClock = handler.Clock }
                : new OAuthPkceClient(scm, vault, options);
            using var host = new ScmAccountBridgeHost(oauth,
                new ScmProfileCacheStore(root), "fixture", () => null,
                initialSession: new ScmOAuthSession("fixture", "fixture-owner", "Pilot", "synthetic-access", DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "organizations.read"]),
                initialGeneration: 1, communities: communication);
            using var writer = new PrivacyRelayWriter(new("https://fixture.invalid/"), handler);
            host.ConfigurePrivacyWriter(writer);
            // This in-memory fixture has no configuration files, real account or
            // network transport. Product feature switches are never changed.
            host.ConfigureOfficialRealtime(true);
            var owner = host.CurrentContext!;
            if (rallyPrivacy is not null)
            {
                await CheckRallyPrivacy(host, handler, owner, root, rallyPrivacy);
                return;
            }
            var reader = (IOverlayFleetReader)host;
            var target = await reader.ReadFleetTargetAsync(owner, default) ?? throw new Exception("Fixture fleet missing.");
            if (rosterTiming is not null)
            {
                await CheckRosterTiming(reader, owner, target, handler, rosterTiming);
                return;
            }
            var page = Json(await host.GetOfficialFleetRuntimeMembersAsync(owner, Json(new
                { schemaVersion = 2, sourceRef = target.Reference, search = "", filter = "all", pageNumber = 1, pageSize = 100 }), default));
            InformationOverlayCommunityContent? progressive = null;
            var content = await reader.ReadFleetContentAsync(owner, target, roster => progressive = roster, true, default);
            if (duplicateAccount)
            {
                Check(page.GetProperty("members").GetArrayLength() == 3 && handler.RealtimeReads == 2,
                    "Both page reads reach the relay despite two roster refs for one owner.");
                // D487 B: directory rows stay distinct; the main page and overlay use the same identity groups.
                var pageKeys = page.GetProperty("members").EnumerateArray()
                    .Select(row => row.GetProperty("runtimePersonKey").GetString()).ToArray();
                var overlayKeys = content.Members.Select(row => row.RuntimePersonKey).ToArray();
                Check(content.Members.Count == 3 && content.Members.Count(row => row.IsSelf) == 2 &&
                    content.ViewerPreferenceKey == content.Members[0].PreferenceKey &&
                    pageKeys.SequenceEqual(overlayKeys) && pageKeys[0] == pageKeys[2] &&
                    pageKeys.Distinct().Count() == 2 && content.Members.Select(row => row.PreferenceKey).Distinct().Count() == 3,
                    "Both workspace and overlay retain every row and use the same verified people for counts.");
                return;
            }
            if (viewerTimeout)
            {
                Check(content.Members.Count == 3 && content.Members.All(row => !row.IsSelf) &&
                    content.ViewerPreferenceKey is null &&
                    content.Members[0] is { Presence: "InGame", ServerShard: "pub_euw1b_12881860_040" },
                    "A viewer identity timeout keeps the authorized realtime roster and leaves viewer identity unresolved.");
                return;
            }
            Check(content.ViewerPreferenceKey == content.Members[0].PreferenceKey, "Host provides the verified viewer preference key.");
            var expected = page.GetProperty("members").EnumerateArray().Select(row => ScmAccountBridgeHost.ProjectOverlayFleetMember(row,
                OverlaySceneChoiceStore.Hash(owner) + "\n" + target.Reference)).ToArray();
            // BUILD128: the runtime page now marks the verified viewer itself; the overlay agrees.
            Check(expected[0].IsSelf && expected.Skip(1).All(row => !row.IsSelf) &&
                content.Members[0].IsSelf && content.Members.Skip(1).All(row => !row.IsSelf),
                "The runtime page and overlay mark the same verified viewer row.");
            Check(content.SharedFieldsOnly && content.Members.Select(row => row with { IsSelf = false })
                    .SequenceEqual(expected.Select(row => row with { IsSelf = false })) &&
                progressive?.Members.SequenceEqual(content.Members) == true,
                "The real getRuntimeMembers privacy fields reach both progressive and final roster.");
            // D487: a single member's failure or moderated callsign never hides the whole member or page
            var moderated = content.Members[1];
            Check(content.Members.Count == 3 && moderated.Callsign == "成员" &&
                moderated.Presence == (sharingDisabled ? "Offline" : "InGame") &&
                moderated.Ship == (sharingDisabled ? "" : "Moderated ship") &&
                moderated.Location == (sharingDisabled ? "" : "Moderated location") &&
                content.Members[0] is { Location: "", LocationHiddenReason: "lowConfidence", Ship: "Fixture ship" } &&
                !Json(content).GetRawText().Contains("RAW PRIVATE"), "Only independently shared realtime fields reach the overlay.");
            var rows = page.GetProperty("members");
            Check(rows[1].GetProperty("callsign").GetString() == "成员" &&
                !rows[1].GetRawText().Contains("PRIVATE NAME", StringComparison.Ordinal) &&
                rows[1].GetProperty("profileTargetRef").ValueKind == JsonValueKind.Null &&
                rows[2].GetProperty("profileTargetRef").ValueKind == JsonValueKind.Null,
                "Neither moderation nor an unavailable or blocked row grants profile access.");
            Check(rows[2].GetProperty("identityState").GetString() == (blocked ? "starBridge" : "unavailable") &&
                content.Members[2].Ship == "" && content.Members[2].Location == "" &&
                (blocked || content.Members[2] is { Callsign: "Public name", Presence: "Unknown" } &&
                    rows[2].GetProperty("avatarUrl").GetString() == "https://robertsspaceindustries.com/scm.png"),
                "The third member remains listed without realtime facts.");
            if (chat)
            {
                Check(content.Messages.Count == 3 && content.LatestChatSequence == 3, "The official chat page is projected.");
                Check(content.Messages[0].SenderCallsign == (authors ? "Projected chat author" : "") &&
                    content.Messages.Skip(1).All(message => message.SenderCallsign == "") &&
                    content.Messages.All(message => message.SenderGameId == ""),
                    "Only the page's visible author is named; hidden/unavailable authors stay anonymous, without roster or raw-name fallback.");
                Check(handler.AuthorReads == (authors ? 1 : 0) && handler.LegacyChatReads == (authors ? 0 : 1),
                    "The reader opts into the authorized page projection only when the context supports it.");
                var fields = new[] { "Sequence", "SenderCallsign", "SenderGameId", "Text", "CreatedAt", "IsSystem", "IsSelf", "AttachmentKind" };
                Check(content.Messages.All(message => Json(message).EnumerateObject().Select(field => field.Name).ToHashSet().SetEquals(fields)),
                    "The HUD message contract adds no author IDs, refs, avatars, roles or other fields.");
                Check(content.Messages.All(message => message.AttachmentKind == "attachment") && !Json(content.Messages).GetRawText().Contains("RAW PRIVATE"),
                    "Only attachment metadata and projected names cross into the HUD.");
            }
            Check(content.AnnouncementText == "" && (chat || content.Messages.Count == 0) && handler.Paths.All(path =>
                !path.Contains("rally", StringComparison.OrdinalIgnoreCase) && !path.Contains("attachment", StringComparison.OrdinalIgnoreCase)), "No rally or attachment reads occur.");
            if (transition is not null) await AuthorTransition(host, owner, handler, root, transition);
            if (activityChange is not null)
            {
                await CommunicationWake(host, owner, handler, root, activityChange);
                return;
            }
            var cursor = await reader.WaitFleetChangesAsync(owner, 1, new(), default);
            Check(cursor.PresenceEvents && cursor.Version > 0 && handler.ActivityReads == 1, "Reader uses the actual official runtime held activity path.");
            handler.NoFleet = true;
            Check(await reader.ReadFleetTargetAsync(owner, default) is null, "Actual bootstrap absence produces notMember.");
        }
        finally { Directory.Delete(root, true); }
    }

    private static async Task CheckRallyPrivacy(ScmAccountBridgeHost host, Handler handler, BridgeAccountContext owner, string root,
        string scenario)
    {
        const string source = "officialFleet:7";
        var visibility = new PresenceVisibilityStore(root);
        var privacy = new LocalPrivacyStore(root);
        var input = new PrivacyPublicationInput(owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        PresenceVisibilityBridge? visibilityBridge = null;
        using var publication = new PrivacyPublicationPair(privacy, () => input, (_, _, _) => Task.CompletedTask, startTimer: false,
            visibilitySnapshot: () => visibilityBridge!.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false));
        using var bridge = host.ConfigurePublicationVisibility(_ => new(visibility, () => (owner, 1),
            (_, _, _, _) => throw new NotSupportedException(), (_, _, _, _) => throw new NotSupportedException(),
            observeVisibility: publication.ObserveVisibility));
        visibilityBridge = bridge;
        bridge.SnapshotCaptured = () => throw new Exception("Rally reads must not capture publication snapshots.");
        TaskCompletionSource? positiveCheck = null;
        host.ConfigureRallyPrivacy(privacy, (account, generation, snapshot) =>
        {
            var allowed = publication.IsPositivePublicationAllowed(account, generation, snapshot);
            if (allowed) positiveCheck?.TrySetResult();
            return allowed;
        });
        var target = new OfficialFleetRealtimeTarget("fixture", 7, "FLEET", "scm-observed-membership-row-v1:1");
        async Task Share(long revision, PlayerSharedStateFields fields)
        {
            var operation = Guid.NewGuid().ToString("N");
            await privacy.SaveMergedAsync(owner, revision, operation, _ => LocalPrivacySettings.EditorDefaults with
                { OfficialFleet = new(target, fields, "initial", operation) }, () => true, default);
        }
        async Task<JsonElement> Read(bool online = true) => (JsonElement)await host.OfficialFleetRallyAsync(owner, Json(new
            { schemaVersion = 1, action = "read", sourceRef = source, online, include = new[] { "starter" } }), default);
        Task<object> Respond() => host.OfficialFleetRallyAsync(owner, Json(new
            { schemaVersion = 1, action = "respond", sourceRef = source, rallyId = new string('a', 32), response = "coming" }), default);
        async Task Reject(Task<object> response)
        {
            try { await response; }
            catch (AccountBridgeHostException error) when (error.Code == "communities.notAllowed")
            {
                Check(handler.RallyWrites == 0, "An offline answer never reaches the relay.");
                return;
            }
            throw new Exception("An offline viewer must not be an answer target.");
        }
        Task ChangeVisibility(PlayerPresenceVisibilityMode mode) => publication.ChangeVisibilityAsync(owner, 1, _ =>
        {
            visibility.Save(mode, visibility.Read().Revision, () => { });
            return Task.CompletedTask;
        }, default);

        await Share(0, PlayerSharedStateFields.Presence);
        await privacy.SetPublicationConsentAsync(owner, privacy.Read(owner).Revision, true, () => true);
        if (scenario == "beforeSend")
        {
            foreach (var respond in new[] { false, true })
            {
                await ChangeVisibility(PlayerPresenceVisibilityMode.Online);
                positiveCheck = new(TaskCreationOptions.RunContinuationsAsynchronously);
                Task<JsonElement>? read = null;
                Task<object>? answer = null;
                using (await privacy.PositiveAdmission.EnterAsync(default))
                {
                    if (respond) answer = Respond();
                    else read = Read();
                    await positiveCheck.Task.WaitAsync(TimeSpan.FromSeconds(5));
                    visibility.Save(PlayerPresenceVisibilityMode.Invisible, visibility.Read().Revision, () => { });
                }
                if (answer is not null) await Reject(answer);
                else Check(!(await read!).GetProperty("viewerOnline").GetBoolean() && handler.RallyReadsPassive == 1,
                    "A read that passed the initial check is downgraded at submission.");
                Check(handler.RallyReadsOnline == 0, "No positive read crosses the privacy change.");
            }
            return;
        }
        if (scenario == "inFlight")
        {
            handler.HoldRallyRead = true;
            var inFlight = Read();
            await handler.RallyReadSubmitted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            try { await ChangeVisibility(PlayerPresenceVisibilityMode.Invisible).WaitAsync(TimeSpan.FromSeconds(5)); }
            finally { handler.ReleaseRallyRead.TrySetResult(); }
            var released = await inFlight;
            Check(handler.RallyReadsOnline == 1 && !released.GetProperty("viewerOnline").GetBoolean() &&
                released.GetProperty("rally").GetProperty("pending").GetInt32() == 1,
                "A reply released after invisibility cannot restore online status or count the confirmed viewer.");
            return;
        }
        var passive = await Read(online: false);
        Check(handler.RallyReadsPassive == 1 && !passive.GetProperty("viewerOnline").GetBoolean() &&
            passive.GetProperty("rally").GetProperty("pending").ValueKind == JsonValueKind.Null,
            "An unconfirmed passive viewer gets an unknown pending count.");
        var online = await Read();
        Check(handler.RallyReadsOnline == 1 && online.GetProperty("viewerOnline").GetBoolean() &&
            online.GetProperty("rally").GetProperty("pending").GetInt32() == 2, "Online read registers a rally target.");

        async Task CheckOffline()
        {
            var result = await Read();
            Check(handler.RallyReadsOnline == 1 && !result.GetProperty("viewerOnline").GetBoolean() &&
                result.GetProperty("onlineCount").GetInt32() == 5 &&
                result.GetProperty("rally").GetProperty("pending").GetInt32() == 1,
                "A stale online request stays passive and the local view excludes its confirmed target.");
            await Reject(Respond());
        }
        if (scenario == "revoked")
        {
            Check(await publication.StopAsync(default, explicitRequest: true) && privacy.IsPublicationRevoked(owner) &&
                privacy.Read(owner).Settings?.OfficialFleet?.Fields == PlayerSharedStateFields.Presence,
                "An explicit stop revokes consent and retains the saved audience.");
            await CheckOffline();
            return;
        }
        await ChangeVisibility(PlayerPresenceVisibilityMode.Invisible);
        await CheckOffline();
        await ChangeVisibility(PlayerPresenceVisibilityMode.Online);
        if (scenario == "resume")
        {
            Check((await Read()).GetProperty("viewerOnline").GetBoolean() && handler.RallyReadsOnline == 2,
                "The next read resumes online reporting after the explicit return to online.");
            return;
        }
        await Share(privacy.Read(owner).Revision, PlayerSharedStateFields.Ship);
        await CheckOffline();
    }

    private static async Task CommunicationWake(ScmAccountBridgeHost host, BridgeAccountContext owner, Handler handler, string root, string kind)
    {
        handler.HoldRuntime = true;
        using var source = new OverlayCommunitySource(() => (owner, 1), host, true, choiceStore: new(root));
        await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, Guid.NewGuid().ToString(), 1,
            new { schemaVersion = 1, revision = 0L, mode = "fleet", code = (string?)null }, owner), default);
        source.ReadForDisplay();
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        async Task Until(Func<bool> predicate)
        {
            try { while (!predicate()) await Task.Delay(10, deadline.Token); }
            catch (OperationCanceledException) { throw new Exception("Communication-only activity must refresh before the 15s reconcile: " + kind); }
        }
        try
        {
            await Until(() => source.Read()?.LatestChatSequence == 3 && handler.CommunicationWaiting.Task.IsCompleted);
            var cancelledBefore = handler.RuntimeCancelled;
            // Both member data and its held runtime wait remain unchanged.
            if (kind == "chat") handler.ChatSequence = 4;
            else handler.Notice = "Updated announcement";
            handler.CommunicationChanged.TrySetResult();
            await Until(() => kind == "chat" ? source.Read()?.Messages.Any(m => m.Sequence == 4) == true
                : source.Read()?.AnnouncementText == "Updated announcement");
            Check(handler.RuntimeCancelled > cancelledBefore, "The losing member runtime wait must be cancelled for this communication change.");
            Check(handler.CommunicationReads <= 4, "Communication waits use revisions, not a short poll.");
        }
        finally { await source.RetireAsync(); }
    }

    private static async Task AuthorTransition(ScmAccountBridgeHost host, BridgeAccountContext owner, Handler handler, string root, string state)
    {
        var now = DateTimeOffset.UtcNow;
        using var source = new OverlayCommunitySource(() => (owner, 1), host, false, now: () => now, choiceStore: new(root));
        var selected = await source.DispatchAsync(BridgeEnvelope.Request(OverlayCommunitySource.SelectRequest, Guid.NewGuid().ToString(), 1,
            new { schemaVersion = 1, revision = 0L, mode = "fleet", code = (string?)null }, owner), default);
        Check(selected.Response.Error is null, "Fixture selects the main fleet.");
        await source.RefreshAsync(); // Establish the existing sequence baseline; old messages never enter the HUD.
        handler.ChatSequence = 4;
        await source.RefreshAsync();
        var cached = source.Read()!;
        Check(cached.Messages.Count == 1 && cached.Messages[0] is { Sequence: 4, SenderCallsign: "Projected chat author" },
            "A new message initially has a visible author.");
        var receipt = source.ReadFleetSource(owner, 1)!;
        var frame = InformationOverlayModuleFrame.Capture(new(new(OverlaySourceMode.Fleet)), source.CaptureResolutionContext(owner, 1, null)!,
            _ => source.ReadFleetSource(owner, 1), () => true, snapshot => source.IsFleetSourceCurrent(owner, 1, snapshot));
        if (state is "expired" or "hidden" or "unavailable")
        {
            // D289 丙：主舰队消息给浮层的到期时间改为 null……浮层不再 5 秒清名。
            now = handler.AuthorUntil; // Exactly the author expiry, while the communication lease is still valid.
            Check(receipt.At(now).Community!.Messages.Single() is { SenderCallsign: "Projected chat author", AuthorValidUntil: null },
                "A retained HUD receipt keeps the confirmed author at identity expiry without a network read.");
        }
        if (state != "expired")
        {
            handler.AuthorState = state;
            await source.RefreshAsync(); // Same sequence: a later anonymous projection must replace the old author.
        }
        var expected = state is "visible" or "expired" ? "Projected chat author" : "";
        var current = source.Read()!;
        Check(current.Messages.Count == 1 && current.Messages[0].SenderCallsign == expected && current.Messages[0].SenderGameId == "",
            "Cached content must reflect the current author projection: " + state);
        Check(source.ReadForDisplay()!.Messages.Single().SenderCallsign == expected &&
            frame.ReadModules(now)[OverlaySourceModule.Chat].Snapshot!.Community!.Messages.Single().SenderCallsign == expected,
            "HUD display must reflect the current author projection: " + state);
        Check(current.Messages[0].Text == cached.Messages[0].Text && current.Messages[0].AttachmentKind == "attachment",
            "Anonymization preserves the message and attachment metadata.");
    }

    private sealed class Vault : ITokenVault
    {
        public void SaveRefreshToken(string account, string value) => throw new Exception("Unexpected credential write");
        public string? LoadRefreshToken(string account) => throw new Exception("Unexpected credential read");
        public string? LoadActiveAccountKey() => throw new Exception("Unexpected account read");
        public void DeleteRefreshToken(string account) => throw new Exception("Unexpected credential delete");
    }

    private static async Task CheckRosterTiming(IOverlayFleetReader reader, BridgeAccountContext owner,
        OverlayCommunityTarget target, Handler handler, string scenario)
    {
        InformationOverlayCommunityContent? published = null;
        var final = await reader.ReadFleetContentAsync(owner, target, roster => published = roster, true, default);
        var first = published ?? throw new Exception("The progressive roster was not published.");
        static bool SharedFieldsCleared(InformationOverlayCommunityMember row) =>
            row is { Ship: "", Location: "", ServerRegion: "", ServerShard: null, LocationHiddenReason: null,
                ArrivalPendingConfirmation: false, ArrivalTargetCode: null };
        switch (scenario)
        {
            case "duplicateOffline":
                foreach (var roster in new[] { first, final })
                {
                    var older = roster.Members[1];
                    var newer = roster.Members[100];
                    Check(roster.Members.Count == 101 && older.RuntimePersonKey is not null &&
                        older.RuntimePersonKey == newer.RuntimePersonKey && older.PreferenceKey != newer.PreferenceKey &&
                        older.Presence == "Offline" && newer.Presence == "Offline" &&
                        SharedFieldsCleared(older) && SharedFieldsCleared(newer),
                        "Both directory rows must reflect the later cross-page privacy withdrawal.");
                }
                break;
            case "withinTolerance":
                foreach (var roster in new[] { first, final })
                    Check(roster.Members[1] is { Presence: "InGame", Ship: "Moderated ship",
                        Location: "Moderated location", ServerShard: "pub_euw1b_12881860_041" } &&
                        roster.ViewerPreferenceKey == roster.Members[0].PreferenceKey,
                        "Crossing the wire deadline inside the host clock tolerance keeps the projection and viewer proof.");
                break;
            case "expiredViewer":
                foreach (var roster in new[] { first, final })
                    Check(roster.Members[0].IsSelf && roster.ViewerPreferenceKey is null &&
                        roster.Members[100] is { Presence: "InGame", ServerShard: "pub_euw1b_12881860_041" },
                        "A fresh remote shard cannot confirm same server after the viewer proof expires.");
                break;
            case "expiresInChat":
                Check(first.Members[1] is { Presence: "InGame", Ship: "Moderated ship",
                    Location: "Moderated location", ServerShard: "pub_euw1b_12881860_041" } &&
                    first.ViewerPreferenceKey == first.Members[0].PreferenceKey && handler.LegacyChatReads == 1 &&
                    first.Members[1].PreferenceKey == final.Members[1].PreferenceKey &&
                    final.Members[1].Presence == "Unknown" && SharedFieldsCleared(final.Members[1]) &&
                    final.ViewerPreferenceKey is null && final.LatestChatSequence == handler.ChatSequence,
                    "The chat read crosses the deadline after the first callback and the final roster clears expired data.");
                break;
            default:
                // D487 B: The fixture now advances through the shared host clock tolerance.
                Check(handler.RealtimeReads == 2 && first.Members.Count == 101 &&
                    first.Members[1] is { Callsign: "成员", Presence: "Unknown", Ship: "", Location: "", ServerShard: null } &&
                    first.Members[100] is { Presence: "InGame", Ship: "Later ship", Location: "Later location", ServerShard: "pub_euw1b_12881860_041" } &&
                    first.Members.SequenceEqual(final.Members),
                    "An expired earlier page keeps its directory rows and only current pages publish realtime fields.");
                break;
        }
    }

    private sealed class TestClock : TimeProvider
    {
        private DateTimeOffset _now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => _now;
        internal void Advance(TimeSpan duration) => _now += duration;
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal int RallyReadsOnline, RallyReadsPassive, RallyWrites;
        internal bool HoldRallyRead;
        internal readonly TaskCompletionSource RallyReadSubmitted = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource ReleaseRallyRead = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal bool NoFleet, DuplicateAccount, ViewerTimeout, SharingDisabled, Blocked;
        internal int RealtimeReads;
        internal string? RosterTiming;
        private bool MultiplePages => RosterTiming is "expiredPage" or "expiredViewer" or "withinTolerance" or "duplicateOffline";
        internal readonly TestClock Clock = new();
        internal bool Chat, Authors;
        internal int ChatSequence = 3;
        internal string AuthorState = "visible";
        internal DateTimeOffset AuthorUntil;
        internal int ActivityReads, AuthorReads, LegacyChatReads;
        internal bool HoldRuntime;
        internal int RuntimeCancelled, CommunicationReads;
        internal string Notice = "";
        internal readonly TaskCompletionSource CommunicationWaiting = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource CommunicationChanged = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly List<string> Paths = [];
        private static string Subject(int id) => "scm-v1:" + new string((char)('a' + id - 1), 64);
        private object AnnouncementPage()
        {
            var person = new { accountId = "fixture-author", callsign = "Fixture author", gameId = "", roleTitle = "", roleColor = "#FFFFFF", avatarImageData = (string?)null };
            return new { schemaVersion = 1, membershipModelVersion = 2, fleetCode = "OFFICIALFLEET:7", revision = Notice == "" ? 0L : 1L,
                canManage = false, refreshedAt = DateTimeOffset.UtcNow, offset = 0, next = (int?)null, totalHistoryCount = 0,
                current = Notice == "" ? null : new { authorHasAvatar = false, lastEditorHasAvatar = false, announcement = new
                {
                    id = "fixture-notice", fleetCode = "OFFICIALFLEET:7", title = "Notice", content = Notice, state = "published", revision = 1,
                    publishedAt = DateTimeOffset.UtcNow, updatedAt = DateTimeOffset.UtcNow, archivedAt = (string?)null, withdrawnAt = (string?)null,
                    author = person, lastEditor = person
                } }, history = Array.Empty<object>() };
        }
        private object ChatPage()
        {
            var channel = FleetChatIdentity.FleetChannelId("OFFICIALFLEET:7");
            return new { schemaVersion = 1, channelId = channel, latestSequence = (long)ChatSequence, oldestSequence = 1L, hasOlder = false,
                canSend = false, serverTime = DateTimeOffset.UtcNow, messages = Enumerable.Range(1, ChatSequence).Select(id => new
                {
                    sequence = (long)id, messageId = "fixture-message-" + id, senderAccountId = Subject(id == 4 ? 1 : id),
                    senderCallsign = "RAW PRIVATE NAME", senderGameId = "RAW PRIVATE GAME ID", senderRoleTitle = "RAW PRIVATE ROLE",
                    senderRoleColor = "#123456", text = "Fixture chat " + id, createdAt = DateTimeOffset.UtcNow,
                    isSelf = false, hasAvatar = false, avatarVersion = (string?)null, hasAttachment = true
                }).ToArray() };
        }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath; Paths.Add(path);
            object value;
            if (path == "/app-api/starbridge/v1/bootstrap")
            {
                var fleet = new ScmBootstrapFleet(7, "FIXTURE", "Fixture fleet", null, true, "Member", 1, []);
                value = new ScmBootstrapSnapshot(new("fixture-owner", "Pilot", null, false), new(false, null),
                    NoFleet ? [] : [fleet], NoFleet ? null : fleet, 0, 1, new() { ["fleets"] = 1 }, DateTimeOffset.UtcNow, ["profile.read", "organizations.read"]);
            }
            else if (path == "/app-api/starbridge/v1/business-identity")
            {
                if (ViewerTimeout) await Task.Delay(Timeout.Infinite, token);
                value = new { schemaVersion = 1, subject = "fixture-owner", issuer = "fixture",
                    businessSubjectId = Subject(1), scopes = new[] { "profile.read" } };
            }
            else if (path == "/app-api/member/organization/member/page")
            {
                var ids = !MultiplePages ? Enumerable.Range(1, 3)
                    : request.RequestUri.Query.Contains("pageNo=2&", StringComparison.Ordinal) ? Enumerable.Range(101, 1)
                    : Enumerable.Range(1, 100);
                value = new { code = 0, data = new { total = MultiplePages ? 101 : 3, list = ids.Select(id => new
                    { userId = id, nickname = id == 2 ? "PRIVATE NAME" : "Public name", avatar = id == 3 ? "https://robertsspaceindustries.com/scm.png" : null, organizationRank = "Member" }).ToArray() } };
            }
            else if (path == "/app-api/starbridge/v1/official-fleet/member-identities")
            {
                using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var ids = document.RootElement.GetProperty("memberIds");
                if (MultiplePages && ids[0].GetInt64() == 101)
                    Clock.Advance(TimeSpan.FromSeconds(RosterTiming is "expiredPage" or "expiredViewer" ? 15 : 6));
                var now = RosterTiming is not null ? Clock.GetUtcNow() : DateTimeOffset.UtcNow;
                value = new { schemaVersion = 2, sourceRef = "officialFleet:7", members = ids.EnumerateArray().Select(raw =>
                {
                    var id = raw.GetInt64();
                    if (id is > 3 and < 101 || id == 3 && !DuplicateAccount && !Blocked)
                        return new { memberId = id, state = "unavailable" };
                    var row = new Dictionary<string, object>
                    {
                        ["memberId"] = id, ["state"] = "visible",
                        ["identityObservedAtUtc"] = now.ToString("O"), ["identityValidUntilUtc"] = now.AddSeconds(5).ToString("O")
                    };
                    if (id == 3 && Blocked) row["profileEntryAllowed"] = false;
                    else row["businessSubjectId"] = Subject(id == 101 ? (RosterTiming == "duplicateOffline" ? 2 : 3) : id == 2 ? 2 : 1);
                    if (id != 2) row["callsign"] = "Visible pilot";
                    return (object)row;
                }).ToArray() };
            }
            else if (path == "/api/official-fleets/realtime/read")
            {
                Interlocked.Increment(ref RealtimeReads);
                using var requestBody = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var requested = requestBody.RootElement.GetProperty("ownerBusinessSubjectIds").EnumerateArray()
                    .Select(id => id.GetString()).ToHashSet();
                var laterPage = MultiplePages && requested.SetEquals(new[] { Subject(RosterTiming == "duplicateOffline" ? 2 : 3) });
                Check(laterPage || requested.SetEquals(new[] { Subject(1), Subject(2) }),
                    "Only rows with a business subject participate in the relay read.");
                var empty = new OfficialRealtimeCellWire("notInGame", null, null);
                var moderated = SharingDisabled ? new OfficialRealtimeMemberWire(Subject(2), "offline", empty, empty, empty, false, null) :
                    new OfficialRealtimeMemberWire(Subject(2), "inGame", new("value", "pub_euw1b_12881860_041", null),
                        new("value", "Moderated ship", null), new("value", "Moderated location", null), false, null);
                value = new { schemaVersion = 4, sourceRef = "officialFleet:7", coverage = "requestedOwners", requestedOwnerCount = requested.Count,
                    supportedFilters = new[] { "all" }, runtimeCapabilities = new { presence = true, server = true, ship = true, location = true, onlineCount = false, inGameCount = false },
                    members = laterPage && RosterTiming == "duplicateOffline"
                        ? new[] { new OfficialRealtimeMemberWire(Subject(2), "offline", empty, empty, empty, false, null) }
                        : laterPage
                        ? new[] { new OfficialRealtimeMemberWire(Subject(3), "inGame", new("value", "pub_euw1b_12881860_041", null),
                            new("value", "Later ship", null), new("value", "Later location", null), false, null) }
                        : new[] { new OfficialRealtimeMemberWire(Subject(1), "inGame",
                        ViewerTimeout ? new("value", "pub_euw1b_12881860_040", null) : new("notShared", null, null),
                        new("value", "Fixture ship", null), new("unknown", null, null), false, null, null, null, "lowConfidence"), moderated } };
            }
            else if (path == "/api/official-fleets/rally")
            {
                if (request.RequestUri!.Query.EndsWith("&online=1", StringComparison.Ordinal)) RallyReadsOnline++;
                else RallyReadsPassive++;
                if (HoldRallyRead)
                {
                    RallyReadSubmitted.TrySetResult();
                    await ReleaseRallyRead.Task.WaitAsync(token);
                }
                var now = DateTimeOffset.UtcNow;
                value = new { schemaVersion = 1, sourceRef = "officialFleet:7", state = (string?)null, onlineCount = 5, rally = new
                    { rallyId = new string('a', 32), text = "Fixture rally", minutes = 15, startedAt = now, expiresAt = now.AddMinutes(15),
                        state = "active", coming = 0, cannot = 0, pending = 2, response = (string?)null,
                        starter = new { displayName = "Fixture leader", isSelf = false } } };
            }
            else if (path == "/api/official-fleets/rally/respond")
            {
                RallyWrites++;
                throw new Exception("The offline response must never be sent.");
            }
            else if (path == "/api/official-fleets/realtime/activity")
            {
                Interlocked.Increment(ref ActivityReads);
                if (HoldRuntime)
                {
                    try { await Task.Delay(Timeout.Infinite, token); }
                    catch (OperationCanceledException) { Interlocked.Increment(ref RuntimeCancelled); throw; }
                }
                value = new { schemaVersion = 4, sourceRef = "officialFleet:7", changed = true };
            }
            else if (path == "/api/official-fleets/activity")
            {
                Interlocked.Increment(ref CommunicationReads);
                var query = request.RequestUri!.Query;
                var version = query.Contains("after=1&", StringComparison.Ordinal) ? 1 : 0;
                if (query.Contains("after=-1&", StringComparison.Ordinal)) { }
                else if (version == 0)
                {
                    CommunicationWaiting.TrySetResult();
                    await CommunicationChanged.Task.WaitAsync(token);
                    version = 1;
                }
                else await Task.Delay(Timeout.Infinite, token);
                value = new { sourceRef = "officialFleet:7", instanceId = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", version, serverTime = DateTimeOffset.UtcNow };
            }
            else if (path == "/api/official-fleets/announcements")
                value = AnnouncementPage();
            else if (path == "/api/official-fleets/context")
                value = new { schemaVersion = 1, sourceRef = "officialFleet:7", fleetCode = "OFFICIALFLEET:7", name = "Fixture fleet",
                    announcementsAvailable = HoldRuntime, chatAvailable = Chat, canManageAnnouncements = false, canSend = false,
                    readReceiptsAvailable = false, authorIdentitySchemaVersion = Authors ? 1 : 0 };
            else if (Chat && path == "/api/official-fleets/chat/channels")
                value = new { totalUnread = 0, channels = new[] { new { type = "fleet", channelId = FleetChatIdentity.FleetChannelId("OFFICIALFLEET:7"),
                    unreadCount = 0, canSend = false } } };
            else if (Chat && path == "/api/official-fleets/chat/messages")
            {
                LegacyChatReads++;
                if (RosterTiming == "expiresInChat") Clock.Advance(TimeSpan.FromSeconds(15));
                value = ChatPage();
            }
            else if (Chat && Authors && path == "/api/official-fleets/chat/messages/read")
            {
                AuthorReads++;
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var payload = body.RootElement;
                Check(request.Method == HttpMethod.Post && payload.EnumerateObject().Select(field => field.Name).ToHashSet().SetEquals(
                    ["schemaVersion", "sourceRef", "fleetCode", "mode", "after", "before", "limit", "observedMessages"]) &&
                    payload.GetProperty("schemaVersion").GetInt32() == 2 && payload.GetProperty("sourceRef").GetString() == "officialFleet:7" &&
                    payload.GetProperty("fleetCode").GetString() == "OFFICIALFLEET:7" && payload.GetProperty("mode").GetString() == "page" &&
                    payload.GetProperty("after").GetInt64() == 0 && payload.GetProperty("before").GetInt64() == 0 &&
                    payload.GetProperty("limit").GetInt32() == 50 && payload.GetProperty("observedMessages").GetArrayLength() == 0,
                    "The HUD uses exactly the existing page author read, with no direct identity lookup or extra request fields.");
                var now = DateTimeOffset.UtcNow;
                AuthorUntil = now.AddSeconds(5);
                var version = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes("StarBridge.OfficialFleet.CommunicationAuthor.v1\n" +
                    JsonSerializer.Serialize(new string?[] { "Projected chat author", null })))).ToLowerInvariant();
                value = new { schemaVersion = 2, sourceRef = "officialFleet:7", page = ChatPage(), observedMessages = Array.Empty<object>(),
                    identities = new object[] {
                        AuthorState == "visible" ? (object)new { businessSubjectId = Subject(1), state = "visible", callsign = "Projected chat author", hasAvatar = false,
                            identityVersion = version, identityObservedAtUtc = now.ToString("O"), identityValidUntilUtc = AuthorUntil.ToString("O") }
                            : new { businessSubjectId = Subject(1), state = AuthorState },
                        new { businessSubjectId = Subject(2), state = "hidden" }, new { businessSubjectId = Subject(3), state = "unavailable" }
                    }, authorRefreshRequired = false };
            }
            else throw new Exception("Unexpected synthetic HTTP path: " + path);
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(value, options: new(JsonSerializerDefaults.Web)) };
        }
    }
}
