using System.Net;
using System.Net.Http.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Friends;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class LocalPrivacyPublicationGuardTests
{
    internal static Task HangarSplitAfterWithdrawal() => HangarSplitWhenBlocked(ConsentRequired);
    internal static Task HangarImagesAfterWithdrawal() => HangarSplitWhenBlocked(ConsentRequired, images: true);
    internal static Task HangarSplitWhilePaused() => HangarSplitWhenBlocked(SharingPaused);
    internal static Task HangarSplitWhileInvisible() => HangarSplitWhenBlocked(Invisible);

    internal static Task HangarMixedKeepsConcurrentWithdrawal() => HangarMixedKeepsConcurrentWithdrawal(images: false, withdrawAll: false);
    internal static Task HangarMixedKeepsCompletedWithdrawal() => HangarMixedKeepsConcurrentWithdrawal(images: false, withdrawAll: true);
    internal static Task HangarMixedImagesKeepConcurrentWithdrawal() => HangarMixedKeepsConcurrentWithdrawal(images: true, withdrawAll: false);
    internal static Task HangarMixedImagesKeepCompletedWithdrawal() => HangarMixedKeepsConcurrentWithdrawal(images: true, withdrawAll: true);

    private static async Task HangarMixedKeepsConcurrentWithdrawal(bool images, bool withdrawAll)
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.ConfigureHangarSplitFixture(images: true);
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var editor = await fixture.ReadHangar();
        fixture.HangarConsentRace = withdrawAll ? [] : ["A"];
        var result = await fixture.SaveHangar(editor, ["B", "C"], includeImages: images);
        Check(result.Status == "accepted" && fixture.SelectedHangarCodes.SequenceEqual(new[] { "B" }) &&
            fixture.HangarPutAttempts == (withdrawAll ? 2 : 3) &&
            fixture.HangarWrites == (withdrawAll ? 1 : 2) && fixture.MediaWrites == (images ? 1 : 0) &&
            fixture.HangarAttemptedCodes.Skip(1).All(codes => !codes.Contains("C")),
            $"Concurrent withdrawal {(withdrawAll ? "A,C" : "C")}, images={images}: expected final [B] without C; " +
            $"result={result}, final=[{string.Join(",", fixture.SelectedHangarCodes)}], " +
            $"attempts={fixture.HangarPutAttempts}, writes={fixture.HangarWrites}, uploads={fixture.MediaWrites}.");
    }

    internal static async Task HangarWithdrawalRebasesMembershipConflict()
    {
        foreach (var mode in new[] { "conflict", "pruned", "already withdrawn", "conflict twice" })
        {
            using var fixture = new SharingSaveFixture();
            fixture.ConfigureHangarSplitFixture(images: true);
            var editor = await fixture.ReadHangar();
            fixture.HangarMembershipRace = mode;
            if (mode == "pruned") fixture.ChangeHangarMembership();
            var result = await fixture.SaveHangar(editor, ["C"]);
            var already = mode == "already withdrawn";
            var twice = mode == "conflict twice";
            Check(result.Status == (twice ? "rejected" : "accepted") &&
                fixture.HangarPutAttempts == (already || mode == "pruned" ? 1 : 2) &&
                fixture.HangarWrites == (already || twice ? 0 : 1) &&
                !fixture.SelectedHangarCodes.Contains("A") == !twice &&
                fixture.HangarAttemptedCodes.All(codes => !codes.Contains("B")) &&
                fixture.HangarAttemptedCodes.Skip(mode == "pruned" ? 0 : 1).All(codes => codes.Length == 0),
                $"{mode}: A withdrawal must rebase without B/C expansion; result={result}, attempts={fixture.HangarPutAttempts}, writes={fixture.HangarWrites}.");
            Console.WriteLine($"PASS CONSENT-STATE #26 {mode}: attempts={fixture.HangarPutAttempts} writes={fixture.HangarWrites} selected=[{string.Join(",", fixture.SelectedHangarCodes)}]");
        }
    }

    internal static async Task HangarSplitWithExpiredRetainedMembership()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.ConfigureHangarSplitFixture(images: true);
        var editor = await fixture.ReadHangar();
        fixture.CJoinedAt = fixture.JoinedAt.AddDays(1);
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var result = await fixture.SaveHangar(editor, ["B", "C"]);
        Check(fixture.HangarWrites == 2 && fixture.SelectedHangarCodes.SequenceEqual(new[] { "B" }) && fixture.MediaWrites == 0,
            $"A must be withdrawn before sharing only B without C; PUTs={fixture.HangarWrites}, selected={string.Join(",", fixture.SelectedHangarCodes)}.");
        Check(result.Status == "accepted",
            $"Expansion must only check retained current memberships and explicitly added B; result={result}.");
    }

    internal static async Task EventReductionWithExpiredRetainedMembership()
    {
        var failures = new List<string>();
        foreach (var mode in new[] { "pure", "mixed", "live mixed" })
        {
            try { await Verify(mode); }
            catch (Exception error) { failures.Add($"{mode}: {error.Message}"); }
        }
        Check(failures.Count == 0, string.Join("; ", failures));

        static async Task Verify(string mode)
        {
            using var policy = new PublicationFixture();
            await policy.ApplyAsync();
            using var fixture = new SharingSaveFixture();
            fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
                policy.Publisher.IsPublicationSuspended, policy.Store);
            var enabled = new SharedEventChoice(true, SharedActivityEventTypes.Ship);
            var previous = new SharedEventPreferences(enabled,
                [new("A", fixture.JoinedAt, enabled), new("C", fixture.JoinedAt, enabled)]);
            fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true, previous);
            using var journal = new LocalGameEventJournal(Path.Combine(policy.Root, "local-event-log.json"));
            var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var feed = new EventConsentFeed();
            using var runtime = new EventSharingRuntime(fixture.Host, feed, journal, () => input, () => true, false);
            if (mode == "live mixed")
            {
                await runtime.TickAsync();
                Check(runtime.State == "active" && feed.Calls.Contains("start"), "The mixed save must have an active feed.");
            }
            fixture.CJoinedAt = fixture.JoinedAt.AddDays(1);
            var desired = previous with { Room = mode == "pure" ? SharedEventChoice.Unconfirmed :
                new(true, SharedActivityEventTypes.Presence) };
            Task<EventSharingRemoteSnapshot> Save() => mode == "live mixed"
                ? runtime.SaveAsync(Owner, 1, 1, Guid.NewGuid().ToString("N"), true, desired, default)
                : fixture.Host.SaveEventsAsync(Owner, 1, 1, Guid.NewGuid().ToString("N"), true, desired, default);
            if (mode == "pure") await Save();
            else await ExpectSharingBlock("membershipChanged", Save);
            var saved = fixture.SavedEvents!;
            Check(fixture.EventWrites == 1 && saved.Revision == 2 && saved.PublicationEnabled &&
                saved.Settings?.Room.EffectiveTypes == SharedActivityEventTypes.None &&
                saved.Settings.Communities is [{ Code: "A" } retained] && retained.Choice == enabled,
                $"{mode}: room closure must commit, retain valid A and omit expired C without widening.");
            Console.WriteLine($"PASS Event {mode}: room=0 retained=[A] expired C omitted writes=1");
            await runtime.RetireAsync();
        }
    }

    internal static async Task EventLastScopeClosesWithDepartedMembership()
    {
        foreach (var publicationEnabled in new[] { false, true })
        {
            using var fixture = new SharingSaveFixture();
            var enabled = new SharedEventChoice(true, SharedActivityEventTypes.Ship);
            var previous = new SharedEventPreferences(enabled,
                [new("B", fixture.JoinedAt, SharedEventChoice.Unconfirmed)]);
            fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true, previous);
            // The editor saw B before it left; the host now sees only current memberships.
            fixture.BDeparted = true;
            var desired = previous with { Room = SharedEventChoice.Unconfirmed };
            var saved = await fixture.Host.SaveEventsAsync(Owner, 1, 1, Guid.NewGuid().ToString("N"),
                publicationEnabled, desired, default);
            Check(fixture.EventWrites == 1 && saved.Revision == 2 &&
                !saved.PublicationEnabled && saved.Settings is { } settings &&
                settings.Room.EffectiveTypes == SharedActivityEventTypes.None && settings.Communities.Length == 0 &&
                fixture.SavedEvents is { Revision: 2, Settings: { } written } &&
                !fixture.SavedEvents.PublicationEnabled &&
                written.Room.EffectiveTypes == SharedActivityEventTypes.None && written.Communities.Length == 0,
                $"Last room closure must persist without departed B or any expansion; publicationEnabled={publicationEnabled}.");
            Console.WriteLine($"PASS Event last scope: publicationEnabled={publicationEnabled} room=0 departed B omitted writes=1");
        }
    }

    internal static async Task EventPrunedLastGrantClosesPublication()
    {
        foreach (var mixed in new[] { false, true })
        {
            using var policy = new PublicationFixture();
            await policy.ApplyAsync();
            using var fixture = new SharingSaveFixture();
            fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
                policy.Publisher.IsPublicationSuspended, policy.Store);
            var on = new SharedEventChoice(true, SharedActivityEventTypes.Ship);
            var previous = new SharedEventPreferences(on, [new("B", fixture.JoinedAt, on)]);
            fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true, previous);
            // The editor read B while current. Departing does not advance event revision.
            await fixture.Host.ReadCommunitySharingTargetsAsync(Owner, 1, default);
            fixture.BDeparted = true;
            Task<EventSharingRemoteSnapshot> Save() => fixture.Host.SaveEventsAsync(Owner, 1, 1,
                Guid.NewGuid().ToString("N"), true, previous with
                { Room = mixed ? new(true, SharedActivityEventTypes.Presence) : SharedEventChoice.Unconfirmed }, default);
            if (mixed) await ExpectSharingBlock("membershipChanged", Save);
            else await Save();
            var saved = fixture.SavedEvents!;
            Check(fixture.EventWrites == 1 && saved.Revision == 2 && !saved.PublicationEnabled &&
                saved.Settings is { Communities.Length: 0 } settings && settings.Room.EffectiveTypes == SharedActivityEventTypes.None &&
                fixture.SavedEvents is { PublicationEnabled: false },
                "Pruning the last grant must close publication in the same CAS write.");
            // The next background admission uses its authoritative snapshot, including the switch.
            var current = await fixture.Host.ReadEventsAsync(Owner, 1, default);
            await ExpectSharingBlock("events.publication_changed", () => fixture.Host.SaveEventsAsync(Owner, 1,
                current.Revision, Guid.NewGuid().ToString("N"), true,
                new(SharedEventChoice.Unconfirmed, [new("A", fixture.JoinedAt, on)]), default,
                canDefault: () => current.Revision == 0 || current.PublicationEnabled));
            Check(fixture.EventWrites == 1, "A later membership default must not reopen publication or write a row.");
        }
    }

    private sealed class EventConsentFeed : IEventFeedRemote
    {
        internal List<string> Calls { get; } = [];
        public Task<EventFeedReceipt> WriteEventFeedAsync(BridgeAccountContext owner, long generation, string action,
            long revision, string? session, long sequence, SharedActivityEvent[] events, CancellationToken token)
        {
            Calls.Add(action);
            return Task.FromResult(new EventFeedReceipt(session ?? Guid.NewGuid().ToString("N"), sequence));
        }
    }

    private static Task HangarSplitWhenBlocked(string expected, bool images = false) => WithBlockedSharing(async (fixture, _, reason) =>
    {
        fixture.ConfigureHangarSplitFixture(images);
        var result = await fixture.SaveHangar(await fixture.ReadHangar(), [images ? "C" : "B"], includeImages: images);
        var selected = (await fixture.ReadHangar()).GetProperty("options").EnumerateArray()
            .Where(row => row.GetProperty("selected").GetBoolean())
            .Select(row => row.GetProperty("communityCode").GetString()).ToArray();
        Check(result.Status == "rejected" && result.Error == reason &&
            fixture.HangarWrites == 1 && fixture.MediaWrites == 0 &&
            selected.SequenceEqual(images ? new[] { "C" } : []),
            $"Expected only the closing PUT with {reason}; result={result}, PUTs={fixture.HangarWrites}, uploads={fixture.MediaWrites}, selected={string.Join(",", selected)}.");
    }, expected);

    internal static async Task HangarPutChecksMembershipAfterAdmission()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        var editor = await fixture.ReadHangar();
        var checkedAdmission = false;
        fixture.Host.ConfigureSharedPublicationAuthorization((owner, generation) =>
        {
            checkedAdmission = true;
            fixture.JoinedAt = fixture.JoinedAt.AddDays(1);
            return policy.Publisher.IsPositivePublicationAllowed(owner, generation);
        }, policy.Publisher.IsPublicationSuspended, policy.Store);
        Task<CommunityCommand> save;
        using (await policy.Store.PositiveAdmission.EnterAsync(default))
        {
            save = fixture.SaveHangar(editor, ["A", "B"]);
            Check(!save.IsCompleted && !checkedAdmission, "The requested PUT must wait for admission.");
        }
        var result = await save.WaitAsync(TimeSpan.FromSeconds(5));
        Check(checkedAdmission && result is { Status: "rejected", Error: "membershipChanged" } &&
            fixture.HangarWrites == 0, $"The old membership must never reach PUT; result={result}, PUTs={fixture.HangarWrites}.");
    }

    internal static Task MixedEventSaveAfterWithdrawal() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        var enabled = new SharedEventChoice(true, SharedActivityEventTypes.Presence);
        fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
            new(enabled, [new("A", fixture.JoinedAt, enabled)]));
        var desired = new SharedEventPreferences(new(true, SharedActivityEventTypes.Ship),
            [new("A", fixture.JoinedAt, enabled)]);
        await ExpectSharingBlock(reason, () => fixture.Host.SaveEventsAsync(Owner, 1, 1,
            Guid.NewGuid().ToString("N"), true, desired, default));
        var saved = await fixture.Host.ReadEventsAsync(Owner, 1, default);
        Check(fixture.EventWrites == 1 && saved.Settings?.Room.EffectiveTypes == SharedActivityEventTypes.None &&
            saved.Settings.Communities.Single().Choice == enabled, "Only the removed room field may be written.");
    });

    internal static Task MixedFriendSaveAfterWithdrawal() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        await ExpectSharingBlock(reason, () => fixture.Host.SaveFriendSharingAsync(Owner, 1, 1,
            Guid.NewGuid().ToString("N"), FriendSharedFields.Presence | FriendSharedFields.LastOnline, default));
        var saved = await fixture.Host.ReadFriendSharingAsync(Owner, 1, default);
        Check(fixture.FriendWrites == 1 && saved.Fields == FriendSharedFields.Presence,
            "Ship must be removed without adding LastOnline.");
    });

    internal static Task BlockedFriendDefaultLeavesNoPendingWrite() => WithBlockedSharing(async (fixture, policy, _) =>
    {
        fixture.ResetFriendSettings();
        fixture.SavedEvents = new(1, 0, null, null, false, null);
        var store = new SharingDefaultsStore(policy.Root);
        var defaults = new SharingDefaultsInitializer(store, fixture.Host, fixture.Host, () => (Owner, 1));
        await defaults.InitializeAsync(default);
        var saved = await fixture.Host.ReadFriendSharingAsync(Owner, 1, default);
        var now = DateTimeOffset.UtcNow;
        var source = new FriendSharingSource(now, "AppOnline", null, null, null, null, false, false, false, now.AddMinutes(-1));
        var view = FriendSharingPolicy.Project(saved.Fields is { } fields ? new(fields) : null,
            source, true, false, true, null, now);
        Check(fixture.FriendWrites == 0 && view.LastOnlineAt is null && store.Read(Owner).Friend is null,
            "The automatic default must leave neither history visibility nor a pending write.");
    });

    internal static async Task HangarImageChecksMembershipAfterAdmission()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var snapshot = new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture",
            [new("fixture", "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow)]);
        fixture.Host.ConfigureHangarSharingSource(_ => snapshot);
        var imagePrepared = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Host.ConfigureHangarSharingImages((_, _, _) =>
        {
            imagePrepared.SetResult();
            return "data:image/png;base64,AA==";
        });
        var editor = await fixture.ReadHangar();
        Task<CommunityCommand> save;
        using (await policy.Store.PositiveAdmission.EnterAsync(default))
        {
            save = fixture.SaveHangar(editor, ["A"], includeImages: true);
            await imagePrepared.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Check(!save.IsCompleted && fixture.MediaWrites == 0, "The prepared upload must wait for admission.");
            fixture.JoinedAt = fixture.JoinedAt.AddDays(1);
        }
        var result = await save.WaitAsync(TimeSpan.FromSeconds(5));
        Check(result is { Status: "rejected", Error: "membershipChanged" } &&
            fixture.MediaWrites == 0 && fixture.HangarWrites == 0, "The old membership must never upload.");
    }

    internal static Task EventLiveInvisibleAfterRecheck() => LiveInvisibleAfterRecheck(friend: false);
    internal static Task FriendLiveInvisibleAfterRecheck() => LiveInvisibleAfterRecheck(friend: true);

    private static async Task LiveInvisibleAfterRecheck(bool friend)
    {
        using var fixture = new SharingSaveFixture();
        using var policy = new PublicationFixture();
        using var visibility = BindRealtimeConsent(fixture, policy);
        var status = GetRealtimeStatusCallback(fixture.Host);
        status(0, 1);
        visibility.ConfirmObservedModeForExplicitSharing(Owner, 1);
        await policy.ApplyAsync();
        var checkedOnline = false;
        fixture.Host.ConfigureSharedPublicationAuthorization((owner, generation) =>
        {
            if (!checkedOnline && policy.Publisher.IsPositivePublicationAllowed(owner, generation))
            {
                checkedOnline = true;
                status(0, 3);
            }
            // Return the successful decision that the send boundary just observed.
            return checkedOnline;
        }, policy.Publisher.IsPublicationSuspended, policy.Store);
        await ExpectSharingBlock(Invisible, () => friend
            ? fixture.Host.WriteFriendLiveAsync(new(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty),
                "start", 1, null, 0, null, default)
            : fixture.Host.WriteEventFeedAsync(Owner, 1, "start", 1, null, 0, [], default));
        Check(checkedOnline && visibility.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false).Observation == 3 &&
            fixture.LiveWrites == 0,
            "A real invisible observation after the positive check must prevent live HTTP.");
    }

    internal static async Task OfficialDefaultInvisibleAfterRecheck()
    {
        using var fixture = new SharingSaveFixture();
        fixture.PrepareUnselectedOfficialDefault();
        using var policy = new PublicationFixture();
        using var visibility = BindRealtimeConsent(fixture, policy);
        var status = GetRealtimeStatusCallback(fixture.Host);
        status(0, 1);
        visibility.ConfirmObservedModeForExplicitSharing(Owner, 1);
        await policy.ApplyAsync();
        var snapshot = new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture",
            [new("fixture", "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow)]);
        var readAfterBaseline = false;
        var checkedOnline = false;
        fixture.Host.ConfigureHangarSharingSource(_ =>
        {
            readAfterBaseline |= fixture.OfficialBaselineRead;
            return snapshot;
        });
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var defaults = new SharingDefaultsInitializer(new(policy.Root), fixture.Host, fixture.Host, () => (Owner, 1));
        fixture.Host.ConfigureHangarSharingDefaults(defaults, policy.Store, (owner, generation) =>
        {
            var allowed = policy.Publisher.IsPositivePublicationAllowed(owner, generation);
            if (readAfterBaseline && allowed && !checkedOnline)
            {
                checkedOnline = true;
                status(0, 3);
            }
            return allowed;
        }, _ => { });
        await fixture.Host.UpdateSharedHangarAfterSaveAsync(Owner, 1, 1, default);
        var observation = visibility.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false).Observation;
        Check(checkedOnline && observation == 3 && fixture.OfficialWrites == 0,
            $"Expected the final eligibility check and status 3 with zero writes; baseline={fixture.OfficialBaselineRead}, " +
            $"eligible={checkedOnline}, observation={observation}, writes={fixture.OfficialWrites}.");
    }

    private static PresenceVisibilityBridge BindRealtimeConsent(SharingSaveFixture fixture, PublicationFixture policy)
    {
        var host = fixture.Host;
        return host.ConfigurePublicationVisibility(read => new(new(policy.Root),
            () => (host.GameplayTimeContext, host.Generation), policy.Publisher.ChangeVisibilityAsync,
            host.SetPresenceVisibilityAuthorityAsync, () => host.PresenceRequiresSessionConfirmation, read,
            policy.Publisher.ObserveVisibility), policy.Publisher.RecordRealtimeInvisible);
    }

    private sealed partial class SharingSaveFixture
    {
        internal string? HangarMembershipRace { get; set; }
        internal string[]? HangarConsentRace { get; set; }
        internal int HangarPutAttempts { get; private set; }
        internal List<string[]> HangarAttemptedCodes { get; } = [];
        internal void ChangeHangarMembership()
        {
            CJoinedAt = JoinedAt.AddDays(1);
            _version = new('b', 64);
            _selected = HangarMembershipRace == "already withdrawn" ? ["B"] : ["A", "B"];
        }

        internal string[] SelectedHangarCodes => _selected;
        internal void ConfigureHangarSplitFixture(bool images)
        {
            if (!images) return;
            _selected = ["A", "C"];
            var snapshot = new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture",
                [new("fixture", "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow)]);
            Host.ConfigureHangarSharingSource(_ => snapshot);
            Host.ConfigureHangarSharingImages((_, _, _) => "data:image/png;base64,AA==");
        }

        internal void ResetFriendSettings() => _friendSettings = new(1, 0, null, null, null);
        internal int LiveWrites { get; private set; }
        internal bool OfficialBaselineRead { get; private set; }
        private bool _missingOfficialDefault;

        internal void PrepareUnselectedOfficialDefault()
        {
            _selected = [];
            _missingOfficialDefault = true;
        }

        private HttpResponseMessage LiveReply(string path)
        {
            LiveWrites++;
            var session = Guid.NewGuid().ToString("N");
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(path == "/api/friends/live"
                ? (object)new { schemaVersion = 1, session, sequence = 0 }
                : new { schemaVersion = 1, sessionId = session, sequence = 0, expiresAt = DateTimeOffset.UtcNow.AddSeconds(30) }) };
        }
    }
}
