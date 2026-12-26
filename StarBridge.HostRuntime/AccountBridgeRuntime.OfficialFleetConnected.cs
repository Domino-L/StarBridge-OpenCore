using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

// r54 connected members (Host capability officialFleet.connectedMembers).
// No switch (contract "availability", user 11-24): every account business
// runtime has it. Before HK carries the routes, 404 keeps it quiet.
public sealed partial class AccountBridgeRuntime
{
    private Privacy.LocalPrivacyStore? _connectedPrivacyStore;
    private OfficialFleetConnectedReporter? _connectedReporter;
    private OfficialFleetConnectedWatcher? _connectedWatcher;
    private OfficialFleetConnectedActivity? _connectedActivity;
    private OfficialFleetConnectedSnapshot? _connectedSnapshot;
    internal OfficialFleetConnectedReporter? OfficialFleetConnectedReporter => _connectedReporter;
    internal OfficialFleetConnectedWatcher? OfficialFleetConnectedWatcher => _connectedWatcher;
    // Complete HK source for the main fleet activity cards (memberId stays in Host).
    internal OfficialFleetConnectedSnapshot? OfficialFleetConnectedSnapshot => Volatile.Read(ref _connectedSnapshot);

    // The long poll starts with the first consumer and stops with the last.
    internal IDisposable SubscribeOfficialFleetConnected(Action<OfficialFleetConnectedSnapshot?> consumer) =>
        _connectedWatcher?.Subscribe(consumer) ?? NoConnectedSubscription.Instance;

    private sealed class NoConnectedSubscription : IDisposable
    {
        internal static readonly NoConnectedSubscription Instance = new();
        public void Dispose() { }
    }

    private IReadOnlyList<string> OfficialFleetConnectedCapabilities =>
        !_disposed && _connectedReporter is not null ? [OfficialFleetConnectedContract.Capability] : [];

    // dataRoot keeps the last seq per account (contract rev3); without it the
    // seq is kept in memory only. desired/transport replace the production
    // sources in tests; every Bridge entry and exit path stays the real one.
    internal bool ConfigureOfficialFleetConnected(TimeProvider? clock = null, bool start = true,
        string? dataRoot = null, Func<OfficialFleetConnectedIntent?>? desired = null, IOfficialFleetConnectedTransport? transport = null)
    {
        if (_disposed || _firstUseCandidate || _connectedReporter is not null || _host is not ScmAccountBridgeHost scm ||
            _connectedPrivacyStore is null || _privacyPublication is null) return false;
        bool Enabled() => !_disposed;
        static void Journal(string value) => Support.IdentityGateJournal.Event("official-connected", value);
        var seq = OfficialFleetConnectedSeq.ForDataRoot(dataRoot, clock);
        _connectedReporter = new(Enabled, desired ?? DesiredOfficialFleetConnected, transport ?? scm, clock, start, ConnectedViewer, seq.Next)
        { Diagnostic = Journal };
        _connectedWatcher = new(Enabled, ConnectedViewer, viewer => scm.ObservedOfficialFleetSource(viewer.Owner, viewer.Generation),
            scm, snapshot => Volatile.Write(ref _connectedSnapshot, snapshot), clock, start)
        { Diagnostic = Journal, BeforePoll = () => _connectedActivity?.Refresh() };
        _connectedActivity = new(_connectedWatcher, SubscribeOfficialFleetConnected, ActivityTarget,
            scm.ReadConnectedFleetIdentitiesAsync, scm.PublishConnectedFleetActivity,
            clock ?? scm.SessionClockForConnectedActivity, scm.IdentityClockForConnectedActivity);
        scm.ConnectedFleetActivity = _connectedActivity;
        scm.FleetMembershipObserved += ObserveConnectedActivityMembership;
        _connectedWatcher.Wake();
        _host.AccountChanged += WithdrawOfficialFleetConnected;
        _privacyPublication.StatusChanged += RevalidateOfficialFleetConnected;
        _privacyPublication.VisibilityObserved += WithdrawOnObservedVisibility;
        scm.RealtimePresenceChanged += RevalidateOfficialFleetConnectedOnPresence;
        return true;

        (OfficialFleetConnectedTarget, string)? ActivityTarget()
        {
            if (_playerActivity?.ShouldObserveOfficialFleet() != true || !scm.ObservePlayerActivity() ||
                ConnectedViewer() is not { } viewer || scm.ObservedOfficialFleetSource(viewer.Owner, viewer.Generation) is not { } source)
                return null;
            return (viewer, source);
        }
    }

    private void ObserveConnectedActivityMembership(BridgeAccountContext owner, long generation, string? source) =>
        _connectedActivity?.MembershipObserved(new(owner, generation), source);

    private void RecheckConnectedActivityPreferences() => _connectedActivity?.RecheckPreferences();

    private OfficialFleetConnectedTarget? ConnectedViewer()
    {
        var owner = GameplayOwner();
        return _disposed || _localBusinessRetired || FirstUseBusinessUnavailable || owner.Context is null
            ? null : new(owner.Context, owner.Generation);
    }

    // The reporting conditions are those of the main fleet realtime lane sent to
    // the Japan relay (same consent, visibility, pause and saved main fleet choice),
    // plus the capability. Any other answer is null, which withdraws.
    internal OfficialFleetConnectedIntent? DesiredOfficialFleetConnected()
    {
        if (_disposed || _host is not ScmAccountBridgeHost scm) return null;
        var store = _connectedPrivacyStore; var publication = _privacyPublication;
        if (store is null || publication is null || _localBusinessRetired || FirstUseBusinessUnavailable) return null;
        var owner = GameplayOwner();
        if (owner.Context is null) return null;
        // Consent confirmed, publication enabled, visibility Online/InGame (never
        // Invisible/Offline), no pause and no observed invisible pause.
        if (!publication.IsPositivePublicationAllowed(owner.Context, owner.Generation)) return null;
        var input = PublicationInput();
        if (input is null || input.Owner != owner.Context || input.Generation != owner.Generation) return null;
        // A main fleet positive needs observed app presence or an observed game.
        var playing = input.IdentityConfirmed && input.GameVersion is not null;
        if (!input.AppPresenceConfirmed && !playing) return null;
        var settings = store.Read(owner.Context).Settings;
        if (settings is not { PublicationEnabled: true, OfficialFleet: { IsValid: true } choice }) return null;
        if (scm.OfficialFleetMembershipDiffers(owner.Context, owner.Generation,
            OfficialFleetConnectedContract.SourceRef(choice.Target.OrganizationId))) return null;
        var report = ReportForChoice(choice, playing, input.AppAway, input.Game, settings.HideLowConfidenceLocation ?? true);
        return report is null ? null : new(owner.Context, owner.Generation, report, choice.OperationId);
    }

    // The saved choice decides everything sent: no "presence" or no valid
    // membership epoch (rev2) means no report, which withdraws.
    internal static OfficialFleetConnectedReport? ReportForChoice(OfficialFleetRealtimeChoice choice, bool playing, bool away,
        GameLogSessionSnapshot game, bool hideLowConfidenceLocation)
    {
        // The relay shows a member offline unless "presence" is shared.
        if (!choice.Fields.HasFlag(PlayerSharedStateFields.Presence) ||
            !OfficialFleetConnectedContract.IsMembershipEpoch(choice.Target?.MembershipEpoch) ||
            choice.MaximumRankValue is not (null or >= 1 and <= 127)) return null;
        return OfficialFleetConnectedReport.Create(OfficialFleetConnectedContract.SourceRef(choice.Target!.OrganizationId),
            choice.Target.MembershipEpoch, choice.Fields, choice.MaximumRankValue, playing, away, game, hideLowConfidenceLocation);
    }

    private void WithdrawOfficialFleetConnected(long generation)
    {
        ReleaseConnectedClient();
        _connectedActivity?.AccountChanged();
        _connectedWatcher?.Interrupt();
        if (_connectedReporter is { } reporter) _ = reporter.WithdrawNowAsync();
    }

    private void WakeOfficialFleetConnected() => _connectedReporter?.Wake();
    private void RevalidateOfficialFleetConnected() { if (_connectedReporter is { } reporter) _ = reporter.RevalidateAsync(); }
    private void RevalidateOfficialFleetConnectedOnPresence(long generation) => RevalidateOfficialFleetConnected();

    // Direct entries for privacy inputs that can close the conditions. Stopping
    // sharing, a main fleet choice without "presence", closing sharing in the
    // local editor and switching to invisible/offline suspend PUT admission and
    // withdraw at once (not after the 5 s recheck, not behind a PUT in flight);
    // the scope ends with the request and re-samples. Other saves re-sample
    // afterwards: a field/audience change is a PUT at once, never a DELETE.
    private IDisposable? BeginOfficialFleetConnectedChange(BridgeEnvelope request)
    {
        if (_connectedReporter is not { } reporter) return null;
        return request.Name switch
        {
            "privacy.stopPublication" => reporter.Suspend(),
            "privacy.officialFleetSave" => ClosesOfficialFleetChoice(request) ? reporter.Suspend() : new RevalidateAfter(reporter),
            "presence.set" => ReducesVisibility(request) ? reporter.Suspend() : new RevalidateAfter(reporter),
            "privacy.localSave" => ClosesLocalSharing(request) ? reporter.Suspend() : new RevalidateAfter(reporter),
            "privacy.applyPublication" => new RevalidateAfter(reporter),
            _ => null,
        };
    }

    internal static bool ReducesVisibility(BridgeEnvelope request)
    {
        try { return request.Payload.GetProperty("mode").GetString() is not ("online" or "inGame"); }
        catch { return true; } // Unreadable: treat as closing.
    }

    internal static bool ClosesOfficialFleetChoice(BridgeEnvelope request)
    {
        try { return ((PlayerSharedStateFields)request.Payload.GetProperty("fields").GetInt32() & PlayerSharedStateFields.Presence) == 0; }
        catch { return true; } // Unreadable: treat as closing.
    }

    // The generic editor never carries officialFleet (LocalPrivacyDispatcher keeps
    // the saved choice): a missing field means unchanged. Only an explicit
    // publicationEnabled=false, or an explicit choice without presence, closes.
    internal static bool ClosesLocalSharing(BridgeEnvelope request)
    {
        try
        {
            var settings = request.Payload.GetProperty("settings");
            if (settings.TryGetProperty("publicationEnabled", out var enabled) && enabled.ValueKind == System.Text.Json.JsonValueKind.False) return true;
            return settings.TryGetProperty("officialFleet", out var official) && official.ValueKind == System.Text.Json.JsonValueKind.Object &&
                official.TryGetProperty("fields", out var fields) && fields.TryGetInt32(out var value) &&
                ((PlayerSharedStateFields)value & PlayerSharedStateFields.Presence) == 0;
        }
        catch (Exception error) when (error is InvalidOperationException or KeyNotFoundException or System.Text.Json.JsonException)
        { return false; } // Unreadable: the dispatcher rejects it and nothing is saved.
    }

    private sealed class RevalidateAfter(OfficialFleetConnectedReporter reporter) : IDisposable
    {
        public void Dispose() => _ = reporter.RevalidateAsync();
    }

    // Observed invisible/offline or an invisible pause (also from the relay
    // presence authority) closes the conditions without sampling them again.
    // The bridge stays wired straight to the durable publication observer (architecture gate M04f); r54
    // listens to the pair's VisibilityObserved, raised after both lanes recorded the snapshot.
    private void WithdrawOnObservedVisibility(Settings.PublicationVisibilitySnapshot snapshot)
    {
        if (_connectedReporter is not { } reporter) return;
        if ((snapshot.Observation == 3 || snapshot.Mode is not (PlayerPresenceVisibilityMode.Online or PlayerPresenceVisibilityMode.InGame)) &&
            snapshot.Owner is not null && GameplayOwner() == (snapshot.Owner, snapshot.Generation))
            _ = reporter.WithdrawNowAsync(observed: true);
    }

    // Every StopPrivacyPublicationAsync caller is an exit (sign-out, local mode,
    // root offline, first-use exit, shutdown): close r54 admission and start the
    // withdrawal first, hold this account session withdrawn, and wait for the
    // withdrawal (bounded) on every exit branch.
    internal static readonly TimeSpan OfficialFleetConnectedExitBudget = TimeSpan.FromSeconds(3);

    private Task BeginOfficialFleetConnectedExit()
    {
        try { return _connectedReporter?.WithdrawNowAsync(hold: true) ?? Task.CompletedTask; }
        catch { return Task.CompletedTask; }
    }

    internal static async Task<T> WithOfficialFleetConnectedExitAsync<T>(Task exit, Func<Task<T>> body)
    {
        try { return await body().ConfigureAwait(false); }
        finally
        {
            try { await exit.WaitAsync(OfficialFleetConnectedExitBudget).ConfigureAwait(false); }
            catch { /* Lease expiry is the backstop. */ }
        }
    }

    private void DisposeOfficialFleetConnected()
    {
        ReleaseConnectedClient();
        if (_connectedReporter is null && _connectedWatcher is null) return;
        _host.AccountChanged -= WithdrawOfficialFleetConnected;
        if (_privacyPublication is not null)
        {
            _privacyPublication.StatusChanged -= RevalidateOfficialFleetConnected;
            _privacyPublication.VisibilityObserved -= WithdrawOnObservedVisibility;
        }
        if (_host is ScmAccountBridgeHost scm)
        {
            scm.FleetMembershipObserved -= ObserveConnectedActivityMembership;
            scm.RealtimePresenceChanged -= RevalidateOfficialFleetConnectedOnPresence;
            scm.ConnectedFleetActivity = null;
        }
        _connectedActivity?.Dispose();
        _connectedWatcher?.Dispose();
        _connectedReporter?.Dispose();
        Volatile.Write(ref _connectedSnapshot, null);
    }
}
