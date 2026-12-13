using StarBridge.Core.Events;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class LocalPrivacyPublicationGuardTests
{
    internal static async Task EventDefaultRechecksLocalRefusalAfterAdmission()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
            SharedEventPreferences.Unconfirmed);
        fixture.EventReadEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.EventReadRelease = new(TaskCreationOptions.RunContinuationsAsynchronously);
        using var journal = new LocalGameEventJournal(Path.Combine(policy.Root, "local-event-log.json"));
        var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new EventSharingRuntime(fixture.Host, fixture.Host, journal, () => input, () => true, false);
        var dispatcher = new EventSharingDispatcher(runtime, () => (Owner, 1), policy.Publisher.ReadStatusForLocalSave);
        var revision = policy.PublicationGuard.Revision;
        var pending = dispatcher.DispatchAsync(EventDefaultRequest(fixture, revision, 1), default);
        try
        {
            await fixture.EventReadEntered.Task.WaitAsync(TimeSpan.FromSeconds(8));
            Check(!pending.IsCompleted, "The runtime admitted the default and the host is awaiting settings preflight.");
            var saved = policy.Store.Read(Owner);
            await policy.Store.SaveAsync(Owner, saved.Revision, Guid.NewGuid().ToString("N"), saved.Settings! with
            {
                Communities = [new("A", fixture.JoinedAt, PlayerSharedStateFields.None, false, false, [])]
            }, () => true);
            Check(policy.Store.Read(Owner).Revision == revision + 1 && policy.Publisher.Status.AppliedRevision == revision,
                "Only the local revision must advance during preflight.");
        }
        finally { fixture.EventReadRelease.TrySetResult(); }
        var response = (await pending.WaitAsync(TimeSpan.FromSeconds(8))).Response;
        Check(response.Error?.Code == "events.publication_changed" && fixture.EventWrites == 0,
            $"Expected events.publication_changed and 0 sends; got {response.Error?.Code ?? "success"} and {fixture.EventWrites} sends.");
    }

    internal static async Task OfficialBackgroundCommitSharesObservationGate()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        var timeout = TimeSpan.FromSeconds(8);
        var checkedCommit = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var observationEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var observationCompleted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var gate = policy.Store.PublicationObservationGate;
        using var visibility = fixture.Host.ConfigurePublicationVisibility(read => new(new(policy.Root),
            () => (Owner, 1L), policy.Publisher.ChangeVisibilityAsync,
            fixture.Host.SetPresenceVisibilityAuthorityAsync, () => fixture.Host.PresenceRequiresSessionConfirmation, read,
            policy.Publisher.ObserveVisibility), (owner, generation, write) =>
            {
                observationEntered.TrySetResult();
                return policy.Publisher.RecordRealtimeInvisible(owner, generation, write);
            });
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var statusUpdated = GetRealtimeStatusCallback(fixture.Host);
        var path = policy.PolicyPath;
        var before = File.ReadAllBytes(path);
        FileStream? blocker = new(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        void ReleaseFile() => Interlocked.Exchange(ref blocker, null)?.Dispose();
        var bridge = new OfficialFleetRealtimePrivacyBridge(policy.Store, () => (Owner, 1L),
            (_, _, _) => Task.FromResult(new OfficialRealtimeContextWire(4, "officialFleet:7",
                new("fixture", 7, "TEST", "scm-observed-membership-row-v1:1"), null, "initial", true)),
            () => true, canDefault: (owner, generation) =>
            {
                var allowed = fixture.Host.CanStartSharingDefaults(owner, generation);
                // A flushed temporary file marks the final commit check in both
                // guarded and unguarded implementations. The open reader prevents
                // replacement until the real realtime callback records status 3.
                if (allowed && Directory.GetFiles(policy.PolicyDirectory, "*.tmp").Length != 0 &&
                    checkedCommit.TrySetResult())
                {
                    observationEntered.Task.WaitAsync(timeout).GetAwaiter().GetResult();
                    if (!Monitor.IsEntered(gate))
                        observationCompleted.Task.WaitAsync(timeout).GetAwaiter().GetResult();
                }
                return allowed;
            });
        try
        {
            var observe = Task.Run(async () =>
            {
                await checkedCommit.Task.WaitAsync(timeout);
                statusUpdated(0, 3);
                ReleaseFile();
                observationCompleted.TrySetResult();
            });
            var save = Task.Run(() => bridge.InitializeDefaultAsync((_, _) => "officialFleet:7", default));
            await Task.WhenAll(save, observe).WaitAsync(timeout + timeout);
            Check(before.AsSpan().SequenceEqual(File.ReadAllBytes(path)) && policy.Store.Read(Owner).Settings!.OfficialFleet is null,
                "The background default must leave the file unchanged after realtime status 3 at final commit.");
        }
        finally { ReleaseFile(); }
    }

    internal static async Task EventDefaultRejectsNewLocalRefusal()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        var revision = policy.PublicationGuard.Revision;
        var saved = policy.Store.Read(Owner);
        policy.Store.Save(Owner, saved.Revision, Guid.NewGuid().ToString("N"), saved.Settings! with
        {
            Communities = [new("A", DateTimeOffset.UnixEpoch.AddDays(1), PlayerSharedStateFields.None, false, false, [])]
        }, () => true);
        Check(policy.Publisher.Status.AppliedRevision == revision && policy.Store.Read(Owner).Revision == revision + 1,
            "The refusal advances only the local revision, leaving the applied revision unchanged.");
        using var fixture = new SharingSaveFixture();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        using var journal = new LocalGameEventJournal(Path.Combine(policy.Root, "local-event-log.json"));
        var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new EventSharingRuntime(fixture.Host, fixture.Host, journal, () => input, () => true, false);
        var dispatcher = new EventSharingDispatcher(runtime, () => (Owner, 1), policy.Publisher.ReadStatusForLocalSave);
        var response = (await dispatcher.DispatchAsync(EventDefaultRequest(fixture, revision, 0), default)).Response;
        Check(response.Error?.Code == "events.publication_changed" && fixture.EventWrites == 0,
            "An unapplied local organization refusal must invalidate the queued missing-row default.");
    }

    internal static async Task EventDefaultRechecksConsentAtSend()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
            SharedEventPreferences.Unconfirmed);
        fixture.EventReadEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.EventReadRelease = new(TaskCreationOptions.RunContinuationsAsynchronously);
        using var journal = new LocalGameEventJournal(Path.Combine(policy.Root, "local-event-log.json"));
        var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new EventSharingRuntime(fixture.Host, fixture.Host, journal, () => input, () => true, false);
        var dispatcher = new EventSharingDispatcher(runtime, () => (Owner, 1), policy.Publisher.ReadStatusForLocalSave);
        var pending = dispatcher.DispatchAsync(EventDefaultRequest(fixture, policy.PublicationGuard.Revision, 1), default);
        try
        {
            await fixture.EventReadEntered.Task.WaitAsync(TimeSpan.FromSeconds(8));
            Check(!pending.IsCompleted, "Runtime default rechecks passed and the real host request is awaiting preflight.");
            await policy.Store.SetPublicationConsentAsync(Owner, policy.Store.Read(Owner).Revision, false, () => true, default);
        }
        finally { fixture.EventReadRelease.TrySetResult(); }
        var response = (await pending.WaitAsync(TimeSpan.FromSeconds(8))).Response;
        Check(response.Error?.Code == ConsentRequired && fixture.EventWrites == 0,
            "The shared send admission must reject consent revoked after the default preflight checks.");
    }

    private static BridgeEnvelope EventDefaultRequest(SharingSaveFixture fixture, long revision, long eventRevision) =>
        BridgeEnvelope.Request("eventSharing.save", Guid.NewGuid().ToString("N"), 1, new
        {
            schemaVersion = 1, expectedRevision = eventRevision, operationId = Guid.NewGuid().ToString("N"),
            publicationEnabled = true, expectedPublicationRevision = revision,
            settings = new SharedEventPreferences(SharedEventChoice.Unconfirmed,
                [new("A", fixture.JoinedAt, new(true, SharedActivityEventTypes.Presence))])
        }, Owner);

    internal static async Task OfficialBackgroundRechecksSharedConsent()
    {
        foreach (var block in new[] { "revoked", "paused", "invisible" })
        {
            using var policy = new PublicationFixture();
            await policy.ApplyAsync();
            using var fixture = new SharingSaveFixture();
            using var visibility = BindRealtimeConsent(fixture, policy);
            fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
                policy.Publisher.IsPublicationSuspended, policy.Store);
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<OfficialRealtimeContextWire>(TaskCreationOptions.RunContinuationsAsynchronously);
            var reads = 0;
            var bridge = new OfficialFleetRealtimePrivacyBridge(policy.Store, () => (Owner, 1L), (_, _, _) =>
            {
                reads++;
                entered.TrySetResult();
                return release.Task;
            }, () => true, canDefault: fixture.Host.CanStartSharingDefaults);
            var before = policy.Store.Read(Owner);
            var pending = bridge.InitializeDefaultAsync((_, _) => "officialFleet:7", default);
            try
            {
                await entered.Task.WaitAsync(TimeSpan.FromSeconds(8));
                if (block == "revoked")
                    await policy.Store.SetPublicationConsentAsync(Owner, before.Revision, false, () => true, default);
                else if (block == "paused")
                    await policy.Store.SetPublicationPausedAsync(Owner, before.Revision, true, () => true);
                else GetRealtimeStatusCallback(fixture.Host)(0, 3);
            }
            finally
            {
                release.TrySetResult(new(4, "officialFleet:7", new("fixture", 7, "TEST",
                    "scm-observed-membership-row-v1:1"), null, "initial", true));
            }
            await pending.WaitAsync(TimeSpan.FromSeconds(8));
            Check(policy.Store.Read(Owner).Revision == before.Revision && policy.Store.Read(Owner).Settings!.OfficialFleet is null,
                block + " must block the background default after context read");
            var blocked = new OfficialFleetRealtimePrivacyBridge(policy.Store, () => (Owner, 1L),
                (_, _, _) => { reads++; throw new InvalidOperationException("Blocked defaults cannot read context."); },
                () => true, canDefault: fixture.Host.CanStartSharingDefaults);
            await blocked.InitializeDefaultAsync((_, _) => "officialFleet:7", default);
            Check(reads == 1, block + " must also block before the initial context read");
        }
    }

    private sealed partial class SharingSaveFixture
    {
        internal TaskCompletionSource? EventReadEntered, EventReadRelease;
    }
}
