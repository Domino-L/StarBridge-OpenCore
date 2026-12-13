using StarBridge.Core.Events;
using StarBridge.Core.Friends;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;
using HangarResult = StarBridge.HostRuntime.Communities.CommunityClient.HangarDefaultResult;
using Baseline = StarBridge.HostRuntime.Communities.CommunityClient.PublishedHangarBaseline;

internal static class SharingDefaultsTests
{
    internal static async Task Run()
    {
        var root = Directory.CreateTempSubdirectory("starbridge-sharing-defaults-");
        try
        {
            await InitializeAndNotify(Path.Combine(root.FullName, "returning"), priorInstallation: true);
            await InitializeAndNotify(Path.Combine(root.FullName, "new"), priorInstallation: false);
            await PreserveExistingAndRetry(root.FullName);
            await HangarConsentReceiptAndNotice(root.FullName);
            await MembershipHangarIsInitializedByTheJoinFlow(root.FullName);
            await HangarNoticeSurvivesOfficialTimeout(root.FullName);
            await HangarDefaultsRespectPublishedList(root.FullName);
        }
        finally { root.Delete(recursive: true); }
    }

    private static async Task MembershipHangarIsInitializedByTheJoinFlow(string root)
    {
        var store = new SharingDefaultsStore(Path.Combine(root, "membership-hangar"));
        var defaults = Create(store, new Remote(), () => (Owner, 1));
        var officialWrites = 0;
        var applied = await defaults.InitializeHangarAsync(Owner, 1, () => true, community: null,
            (current, _, _, _) => {
                current();
                officialWrites++;
                return Task.FromResult<(string?, HangarResult)>(("test.org", HangarResult.Applied));
            }, () => { }, default);
        var receipt = store.Read(Owner);
        Check(!applied && !receipt.CommunityHangarComplete && !receipt.HangarCommunityApplied &&
            receipt.HangarOfficialApplied && officialWrites == 1,
            "Bootstrap leaves ordinary memberships for the join flow while preserving the official default.");
    }

    private static async Task HangarConsentReceiptAndNotice(string root)
    {
        var path = Path.Combine(root, "hangar");
        Directory.CreateDirectory(path);
        File.WriteAllText(Path.Combine(path, "onboarding.complete"), "");
        var store = new SharingDefaultsStore(path);
        long generation = 1;
        var remote = new Remote();
        var defaults = Create(store, remote, () => (Owner, generation));
        var consent = false;
        var completeScan = false;
        var paused = false;
        var communityWrites = 0;
        var officialWrites = 0;
        var notices = 0;
        string? organization = "test.org";
        Task<bool> Scan() => defaults.InitializeHangarAsync(Owner, generation, () => consent && completeScan && !paused,
            (current, _, _) => { current(); communityWrites++; return Task.FromResult(HangarResult.Applied); },
            (current, complete, _, _) =>
            {
                current();
                if (organization is null || complete(organization)) return Task.FromResult<(string?, HangarResult)>((null, HangarResult.Retry));
                officialWrites++;
                return Task.FromResult<(string?, HangarResult)>((organization, HangarResult.Applied));
            }, () => notices++, default);
        async Task<BridgeEnvelope> Notice(string name, object payload) => (await defaults.DispatchNoticeAsync(
            BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), generation, payload, accountContext: Owner), default)).Response;

        await Scan();
        consent = true;
        await Scan();
        var pending = await Notice("privacy.readSharingDefaultsNotice", new { schemaVersion = 1 });
        Check(communityWrites == 0 && officialWrites == 0 && notices == 0 && !pending.Payload.GetProperty("hangar").GetBoolean(),
            "missing consent or complete scan does not write or cause a notice");
        completeScan = true;
        paused = true;
        await Scan();
        Check(communityWrites == 0 && officialWrites == 0, "Paused publication blocks automatic hangar writes despite consent and a complete scan.");
        paused = false;
        await Scan();
        pending = await Notice("privacy.readSharingDefaultsNotice", new { schemaVersion = 1 });
        Check(pending.Payload.GetProperty("friend").GetBoolean() && pending.Payload.GetProperty("events").GetBoolean() &&
            pending.Payload.GetProperty("hangar").GetBoolean(), "hangar can combine with the unseen base notice");
        Check(pending.Payload.GetProperty("hangarScope").GetString() == "both", "both written scopes keep the combined notice");
        // The base notice may already have rendered by the time the scan finishes.
        await Notice("privacy.markSharingDefaultsNoticeSeen", new { schemaVersion = 1 });
        pending = await Notice("privacy.readSharingDefaultsNotice", new { schemaVersion = 1 });
        Check(!pending.Payload.GetProperty("friend").GetBoolean() && !pending.Payload.GetProperty("events").GetBoolean() &&
            pending.Payload.GetProperty("hangar").GetBoolean(), "base mark preserves the late hangar notice");
        await Notice("privacy.markSharingDefaultsNoticeSeen", new { schemaVersion = 1, baseSeen = false, hangarSeen = true });
        generation++;
        store = new SharingDefaultsStore(path);
        defaults = Create(store, remote, () => (Owner, generation));
        await Scan();
        pending = await Notice("privacy.readSharingDefaultsNotice", new { schemaVersion = 1 });
        Check(communityWrites == 1 && officialWrites == 1 && notices == 1 && !pending.Payload.GetProperty("hangar").GetBoolean(),
            "the completion and seen markers survive relogin");
        Check(store.Read(Owner).OfficialHangarComplete is [{ Length: 64 }], "organization marker stores only a digest");
    }

    // R1 P2: community applied, then the shared budget runs out during the official step. The persisted
    // notice must still be announced; otherwise the next scan sees it pending and never announces it.
    private static async Task HangarNoticeSurvivesOfficialTimeout(string root)
    {
        var path = Path.Combine(root, "hangar-timeout");
        Directory.CreateDirectory(path);
        File.WriteAllText(Path.Combine(path, "onboarding.complete"), "");
        var store = new SharingDefaultsStore(path);
        var defaults = Create(store, new Remote(), () => (Owner, 1));
        using var budget = new CancellationTokenSource();
        var notices = 0;
        await defaults.InitializeHangarAsync(Owner, 1, () => true,
            (current, _, _) => { current(); return Task.FromResult(HangarResult.Applied); },
            (_, _, _, _) => { budget.Cancel(); throw new OperationCanceledException(budget.Token); },
            () => notices++, budget.Token);
        Check(notices == 1 && store.Read(Owner).NoticeHangar && store.Read(Owner).CommunityHangarComplete &&
            store.Read(Owner).OfficialHangarComplete is null or [], "a persisted hangar notice is announced after an official timeout");
        // R1 P2-2: only the community scope was written, so the notice names only organization members.
        var notice = (await defaults.DispatchNoticeAsync(BridgeEnvelope.Request("privacy.readSharingDefaultsNotice",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, accountContext: Owner), default)).Response;
        Check(notice.Payload.GetProperty("hangar").GetBoolean() && notice.Payload.GetProperty("hangarScope").GetString() == "community",
            "a community-only write names only the community scope");
        Check(new SharingDefaultsStore.Receipt(false, HangarApplied: true, HangarOfficialApplied: true).HangarNoticeScope == "official" &&
            new SharingDefaultsStore.Receipt(false, HangarApplied: true).HangarNoticeScope == "both",
            "an official-only write names the main fleet; an unknown scope keeps the combined notice");
    }

    // D98 R1 P1: both routes share one published list per account and a default write replaces it.
    // A list published elsewhere (any custom image, or a plain list this computer did not write) blocks
    // the default; only an empty list, or this computer's own plain default, lets the other route follow.
    private static async Task HangarDefaultsRespectPublishedList(string root)
    {
        async Task<(SharingDefaultsStore Store, int Writes, int Notices)> Scan(string name, Baseline community, Baseline official)
        {
            var path = Path.Combine(root, "published-" + name);
            Directory.CreateDirectory(path);
            File.WriteAllText(Path.Combine(path, "onboarding.complete"), "");
            var store = new SharingDefaultsStore(path);
            var defaults = Create(store, new Remote(), () => (Owner, 1));
            var writes = 0;
            var notices = 0;
            await defaults.InitializeHangarAsync(Owner, 1, () => true,
                (current, guard, _) =>
                {
                    current();
                    if (guard(community) is { } stop) return Task.FromResult(stop);
                    writes++;
                    return Task.FromResult(HangarResult.Applied);
                },
                (current, complete, guard, _) =>
                {
                    current();
                    if (complete("test.org")) return Task.FromResult<(string?, HangarResult)>((null, HangarResult.Retry));
                    if (guard(official) is { } stop) return Task.FromResult<(string?, HangarResult)>(("test.org", stop));
                    writes++;
                    return Task.FromResult<(string?, HangarResult)>(("test.org", HangarResult.Applied));
                }, () => notices++, default);
            return (store, writes, notices);
        }

        var (store, writes, notices) = await Scan("images", Baseline.WithImages, Baseline.WithImages);
        var receipt = store.Read(Owner);
        Check(writes == 0 && notices == 0 && !receipt.NoticeHangar && receipt.CommunityHangarComplete &&
            receipt.OfficialHangarComplete is [{ Length: 64 }], "a list with custom images blocks both defaults and is recorded as a choice");
        (store, writes, notices) = await Scan("plain-elsewhere", Baseline.Plain, Baseline.Plain);
        Check(writes == 0 && notices == 0 && store.Read(Owner).CommunityHangarComplete,
            "a plain list this computer did not write blocks both defaults");
        (store, writes, notices) = await Scan("unknown", Baseline.Unknown, Baseline.Unknown);
        receipt = store.Read(Owner);
        Check(writes == 0 && notices == 0 && !receipt.CommunityHangarComplete && receipt.OfficialHangarComplete is null or [],
            "an unreadable list writes nothing and retries later");
        (store, writes, notices) = await Scan("own-ships", Baseline.OwnPlain, Baseline.OwnPlain);
        Check(writes == 2 && notices == 1 && store.Read(Owner).HangarNoticeScope == "both",
            "a plain list made only of this computer's ships takes the default on both routes");
        (store, writes, notices) = await Scan("own-default", Baseline.Empty, Baseline.OwnPlain);
        receipt = store.Read(Owner);
        Check(writes == 2 && notices == 1 && receipt.HangarCommunityApplied && receipt.HangarOfficialApplied,
            "the other route follows this computer's own default (the relay list holds only this computer's ships)");
        // R2 P1: this computer's earlier default is no licence. If the relay list now holds another device's
        // ship (a plain list saved elsewhere after the community default), the official default does not run.
        (store, writes, notices) = await Scan("own-default-then-foreign", Baseline.Empty, Baseline.Plain);
        receipt = store.Read(Owner);
        Check(writes == 1 && receipt.HangarCommunityApplied && !receipt.HangarOfficialApplied &&
            receipt.OfficialHangarComplete is [{ Length: 64 }],
            "a plain list holding another device's ship blocks the other route even after this computer's own default");
        (store, writes, notices) = await Scan("own-default-then-images", Baseline.Empty, Baseline.WithImages);
        receipt = store.Read(Owner);
        Check(writes == 1 && receipt.HangarCommunityApplied && !receipt.HangarOfficialApplied &&
            receipt.OfficialHangarComplete is [{ Length: 64 }], "custom images added after the own default block the other route");
    }

    private static readonly BridgeAccountContext Owner = new("test", "relay.invalid", "sharing-defaults");
    private static readonly DateTimeOffset JoinedAt = DateTimeOffset.UnixEpoch.AddDays(1);

    private static SharingDefaultsInitializer Create(SharingDefaultsStore store, Remote remote,
        Func<(BridgeAccountContext?, long)> current) =>
        new(store, remote, remote, current);

    private static async Task InitializeAndNotify(string path, bool priorInstallation)
    {
        Directory.CreateDirectory(path);
        if (priorInstallation) File.WriteAllText(Path.Combine(path, "onboarding.complete"), "");
        var receipt = new SharingDefaultsStore(path);
        var remote = new Remote();
        var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        var local = new LocalPrivacyStore(path);
        using var publication = new PrivacyPublication(local, () => input,
            (_, _, _) => throw new Exception("No consent to publish."), startTimer: false);
        bool Allowed() => publication.IsPositivePublicationAllowed(input.Owner, input.Generation);
        var defaults = Create(receipt, remote, () => (input.Owner, input.Generation));
        using var journal = new LocalGameEventJournal(Path.Combine(path, "local-event-log.json"));
        using var friends = new FriendSharingRuntime(remote, () => input, Allowed, () => PlayerPresenceVisibilityMode.Online,
            startTimer: false, initializeDefaults: defaults.InitializeAsync);
        using var events = new EventSharingRuntime(remote, remote, journal, () => input, Allowed,
            startTimer: false, initializeDefaults: defaults.InitializeAsync);
        await Task.WhenAll(friends.TickAsync(), events.TickAsync());
        await defaults.InitializeAsync(default);
        Check(remote.FriendSaves == 1 && remote.EventSaves == 1 && remote.Friend.Fields == FriendSharedFields.All,
            "Both absent policies use one compare-and-save and enable all six friend fields.");
        var settings = remote.Events.Settings!;
        Check(remote.Events.PublicationEnabled && settings.Room.EffectiveTypes == SharedActivityEventTypes.All &&
            settings.Communities.Length == 0,
            "First account defaults enable every room type and leave existing organizations awaiting confirmation.");
        Check(remote.LiveWrites == 0 && !local.HasPublicationConsent(Owner) && local.Read(Owner).Revision == 0,
            "Default records neither grant status consent nor publish.");
        Check(receipt.Read(Owner with { Subject = "other" }).Friend is null, "The receipt is scoped to the account.");
        async Task<BridgeEnvelope> Notice(string name) => (await defaults.DispatchNoticeAsync(
            BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), input.Generation,
                new { schemaVersion = 1 }, accountContext: input.Owner), default)).Response;

        var pending = await Notice("privacy.readSharingDefaultsNotice");
        Check(pending.Payload.GetProperty("friend").GetBoolean() == priorInstallation &&
            pending.Payload.GetProperty("events").GetBoolean() == priorInstallation, "Only prior installations have a notice.");
        await Notice("privacy.markSharingDefaultsNoticeSeen");
        var next = new SharingDefaultsStore(path);
        Check(next.Read(Owner).Seen == priorInstallation && !next.Read(Owner).NoticeFriend && !next.Read(Owner).NoticeEvents,
            "A shown notice is remembered across Host restarts.");

        var reads = (remote.FriendReads, remote.EventReads);
        input = input with { Generation = 2 };
        await Create(next, remote, () => (input.Owner, input.Generation)).InitializeAsync(default);
        Check((remote.FriendReads, remote.EventReads) == reads, "Completed receipts skip the next login's reads and saves.");
    }

    private static async Task PreserveExistingAndRetry(string root)
    {
        var path = Path.Combine(root, "existing");
        var store = new SharingDefaultsStore(path);
        var remote = new Remote();
        remote.Friend = new(1, 2, Guid.NewGuid().ToString("N"), JoinedAt, FriendSharedFields.None);
        remote.Events = new(1, 1, Guid.NewGuid().ToString("N"), JoinedAt, false, SharedEventPreferences.Unconfirmed);
        await Create(store, remote, () => (Owner, 1)).InitializeAsync(default);
        Check(remote.FriendSaves == 0 && remote.EventSaves == 0, "Previously saved all-off policies are preserved.");

        path = Path.Combine(root, "race");
        Directory.CreateDirectory(path);
        File.WriteAllText(Path.Combine(path, "onboarding-introduction.read"), "");
        store = new(path);
        remote = new() { ConflictFriend = true, LoseEventResponse = true };
        long generation = 1;
        var defaults = Create(store, remote, () => (Owner, generation));
        await defaults.InitializeAsync(default);
        await defaults.InitializeAsync(default);
        Check(remote.FriendSaves == 1 && remote.Friend.Fields == FriendSharedFields.None && store.Read(Owner).Friend is { Complete: true, Applied: false },
            "The competing user save wins the CAS and no friend upgrade notice is recorded.");
        Check(remote.EventSaves == 1 && store.Read(Owner).Events?.Complete == false,
            "An uncertain save is deferred to another login.");
        generation++;
        await defaults.InitializeAsync(default);
        Check(remote.EventSaves == 1 && store.Read(Owner).NoticeEvents && !store.Read(Owner).NoticeFriend,
            "Read-back recognizes the lost receipt without repeating the write or misreporting the conflict.");

        store = new(Path.Combine(root, "retry"));
        remote = new() { FailEvents = true };
        defaults = Create(store, remote, () => (Owner, generation));
        await defaults.InitializeAsync(default);
        remote.FailEvents = false;
        await defaults.InitializeAsync(default);
        Check(remote.EventSaves == 1, "An offline save is not retried during the current login.");
        generation++;
        await defaults.InitializeAsync(default);
        Check(remote.EventSaves == 2 && remote.Events.Revision == 1 && remote.FriendSaves == 1,
            "Only the failed lane retries at the next login.");

        // R1 P1-1: a 409 that leaves the record absent (events.membership_changed)
        // must not end the lane; only a saved record does.
        store = new(Path.Combine(root, "membership"));
        remote = new() { MembershipChanged = true };
        defaults = Create(store, remote, () => (Owner, generation));
        await defaults.InitializeAsync(default);
        Check(remote.EventSaves == 1 && remote.Events.Revision == 0 && store.Read(Owner).Events?.Complete == false,
            "A conflict without a saved record leaves the event lane open.");
        remote.MembershipChanged = false;
        generation++;
        await defaults.InitializeAsync(default);
        Check(remote.EventSaves == 2 && remote.Events.Revision == 1 && store.Read(Owner).Events is { Complete: true, Applied: true },
            "The next login writes the absent event record once.");
    }

    private static void Check(bool condition, string description)
    {
        if (!condition) throw new InvalidOperationException(description);
    }

    private sealed class Remote : IFriendSharingRemote, IEventSharingRemote, IEventFeedRemote
    {
        internal FriendSharingRemoteSnapshot Friend = new(1, 0, null, null, null);
        internal EventSharingRemoteSnapshot Events = new(1, 0, null, null, false, null);
        internal int FriendSaves, EventSaves, FriendReads, EventReads, LiveWrites;
        internal bool ConflictFriend, LoseEventResponse, FailEvents, MembershipChanged;

        public Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        { FriendReads++; return Task.FromResult(Friend); }

        public Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext owner, long generation,
            long revision, string operation, FriendSharedFields fields, CancellationToken token)
        {
            FriendSaves++;
            Check(revision == 0 && Friend.Revision == 0, "Friend save must compare with the absent revision.");
            if (ConflictFriend)
            {
                Friend = new(1, 1, Guid.NewGuid().ToString("N"), JoinedAt, FriendSharedFields.None);
                throw new AccountBridgeHostException("events.conflict");
            }
            return Task.FromResult(Friend = new(1, 1, operation, JoinedAt, fields));
        }

        public Task<EventSharingRemoteSnapshot> ReadEventsAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        { EventReads++; return Task.FromResult(Events); }

        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext owner, long generation, long revision,
            string operation, bool enabled, SharedEventPreferences settings, CancellationToken token, Func<bool>? canDefault = null)
        {
            EventSaves++;
            Check(revision == 0 && Events.Revision == 0, "Event save must compare with the absent revision.");
            if (FailEvents) throw new HttpRequestException();
            if (MembershipChanged) throw new AccountBridgeHostException("events.conflict");
            Events = new(1, 1, operation, JoinedAt, enabled, settings);
            if (LoseEventResponse) throw new HttpRequestException();
            return Task.FromResult(Events);
        }

        public Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision, string? session,
            long sequence, FriendSharingSource? source, CancellationToken token)
        { LiveWrites++; return Task.FromResult("fixture"); }

        public Task<EventFeedReceipt> WriteEventFeedAsync(BridgeAccountContext owner, long generation, string action, long revision,
            string? session, long sequence, SharedActivityEvent[] events, CancellationToken token)
        { LiveWrites++; return Task.FromResult(new EventFeedReceipt("fixture", sequence)); }
    }
}
