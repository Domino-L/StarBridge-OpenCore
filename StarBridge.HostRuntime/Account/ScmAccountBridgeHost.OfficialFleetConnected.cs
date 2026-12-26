using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

// r54 connected members: HK native transport for the reporter and the watcher (no switch).
internal sealed partial class ScmAccountBridgeHost : IOfficialFleetConnectedTransport
{
    internal TimeProvider SessionClockForConnectedActivity => _oauth.SessionClock;
    internal TimeProvider IdentityClockForConnectedActivity => _oauth.OfficialFleetIdentityObservationClock;
    // Withdrawal targets per account (R2): a new session's PUT never replaces
    // another account's target; each account is withdrawn with its own bearer.
    private sealed record ConnectedWithdrawal(string Subject, string Bearer);
    private readonly Dictionary<BridgeAccountContext, ConnectedWithdrawal> _connectedWithdrawals = new();
    private const int ConnectedWithdrawalCapacity = 8;

    // The main fleet this account was last observed in (bootstrap/notifications),
    // or null while unknown or not a member. No request is made here.
    internal string? ObservedOfficialFleetSource(BridgeAccountContext owner, long generation)
    {
        lock (_fleetNavigationGate)
            return !_disposed && CurrentContext == owner && Generation == generation && _fleetMembershipKnown ? _fleetObservedSource : null;
    }

    // True only when a current observation names another fleet (or no fleet).
    internal bool OfficialFleetMembershipDiffers(BridgeAccountContext owner, long generation, string sourceRef)
    {
        lock (_fleetNavigationGate)
            return CurrentContext == owner && Generation == generation && _fleetMembershipKnown && _fleetObservedSource != sourceRef;
    }

    private ScmOAuthSession RequireConnectedOwner(OfficialFleetConnectedTarget target)
    {
        RequireFleetReadOwner(target.Owner, target.Generation);
        return RequireSession(target.Owner);
    }

    private void AdoptConnectedSession(OfficialFleetConnectedTarget target, ScmOAuthSession session, ScmOAuthSession active)
    {
        RequireFleetReadOwner(target.Owner, target.Generation);
        RequireSameSession(session, active);
        _session = active;
    }

    async Task<OfficialFleetConnectedResult> IOfficialFleetConnectedTransport.ReportAsync(OfficialFleetConnectedTarget target,
        OfficialFleetConnectedReport report, Func<long?> admit, CancellationToken token)
    {
        var session = RequireConnectedOwner(target);
        long? Sending(string bearer)
        {
            // Same account and generation, then the reporter's own re-sample and seq.
            if (_disposed || CurrentContext != target.Owner || Generation != target.Generation)
                return null;
            var seq = admit();
            if (seq is null) return null;
            lock (_connectedWithdrawals)
            {
                if (!_connectedWithdrawals.ContainsKey(target.Owner) && _connectedWithdrawals.Count >= ConnectedWithdrawalCapacity)
                    _connectedWithdrawals.Remove(_connectedWithdrawals.Keys.First());
                _connectedWithdrawals[target.Owner] = new(session.Subject, bearer);
            }
            return seq;
        }
        var result = await _oauth.ReportOfficialFleetConnectedAsync(session, report, token, Sending).ConfigureAwait(false);
        if (result.Result.Status == OfficialFleetConnectedStatus.NotSent) return result.Result;
        AdoptConnectedSession(target, session, result.ActiveSession);
        return result.Result;
    }

    async Task IOfficialFleetConnectedTransport.WithdrawAsync(BridgeAccountContext owner, long seq, CancellationToken token)
    {
        // Kept (not cleared): the reporter may send one follow-up DELETE (same
        // seq) after a PUT that was still on the wire. Only a later PUT of the
        // same account replaces it.
        ConnectedWithdrawal? withdrawal;
        lock (_connectedWithdrawals) _connectedWithdrawals.TryGetValue(owner, out withdrawal);
        if (withdrawal is null) return;
        int status;
        var current = _session;
        if (current is not null && current.Subject == withdrawal.Subject && CurrentContext == owner)
        {
            // Still this account: freshest credential, one refresh-and-retry on 401.
            var sent = await _oauth.WithdrawOfficialFleetConnectedAsync(current, seq, token).ConfigureAwait(false);
            status = sent.Status;
            if (CurrentContext == owner && _session is { } now && now.Subject == sent.ActiveSession.Subject &&
                now.AuthorityId == sent.ActiveSession.AuthorityId) _session = sent.ActiveSession;
        }
        // Another account is current now: only that account's own last bearer.
        else status = await _oauth.WithdrawOfficialFleetConnectedAsync(withdrawal.Bearer, seq, token).ConfigureAwait(false);
        if (status != 204) Support.IdentityGateJournal.Event("official-connected", "code=withdraw-status status=" + status);
    }

    async Task<OfficialFleetConnectedResult> IOfficialFleetConnectedTransport.WaitActivityAsync(OfficialFleetConnectedTarget target,
        string sourceRef, long after, int waitSeconds, CancellationToken token, Action<string> reopening)
    {
        var session = RequireConnectedOwner(target);
        var result = await _oauth.WaitOfficialFleetConnectedActivityAsync(session, sourceRef, after, waitSeconds, token, reopening).ConfigureAwait(false);
        AdoptConnectedSession(target, session, result.ActiveSession);
        return result.Result;
    }

    async Task<OfficialFleetConnectedResult> IOfficialFleetConnectedTransport.ReadListAsync(OfficialFleetConnectedTarget target,
        string sourceRef, CancellationToken token)
    {
        var session = RequireConnectedOwner(target);
        var result = await _oauth.ReadOfficialFleetConnectedListAsync(session, sourceRef, token).ConfigureAwait(false);
        AdoptConnectedSession(target, session, result.ActiveSession);
        return result.Result;
    }
}
