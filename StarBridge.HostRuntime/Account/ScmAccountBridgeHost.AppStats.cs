namespace StarBridge.HostRuntime.Account;

using StarBridge.NativeBridge;

internal sealed partial class ScmAccountBridgeHost
{
    internal Uri SupportResourceBaseUri => _oauth.SupportResourceBaseUri;
    internal string? SupportFeedbackBearer
    {
        get
        {
            lock (_heartbeatGate)
            {
                var session = _session;
                return !_disposed && !_heartbeatSigningOut && session is not null && session.ExpiresAt > _oauth.SessionNow
                    ? session.AccessToken : null;
            }
        }
    }

    private readonly object _heartbeatGate = new();
    private CancellationTokenSource _heartbeatAccount = new();
    private long _heartbeatGeneration;
    private bool _heartbeatSigningOut;

    internal bool AllowsAppStatsHeartbeat(long generation)
    {
        lock (_heartbeatGate)
            return !_disposed && !_heartbeatSigningOut && generation == _heartbeatGeneration && generation == Generation;
    }

    internal CancellationToken AppStatsHeartbeatCancellation(long generation)
    {
        lock (_heartbeatGate)
            return !_disposed && !_heartbeatSigningOut && generation == _heartbeatGeneration && generation == Generation
                ? _heartbeatAccount.Token : new CancellationToken(true);
    }

    private void BeginHeartbeatSignOut(BridgeAccountContext context)
    {
        CancellationTokenSource retired;
        lock (_heartbeatGate)
        {
            if (_disposed || CurrentContext != context) return;
            _heartbeatSigningOut = true;
            retired = _heartbeatAccount;
        }
        retired.Cancel();
        // Do not reopen on an arbitrary revoke failure: the local credential
        // may already be gone. Only a newly published session grants a lease.
    }

    private void ReplaceHeartbeatGeneration(long generation)
    {
        CancellationTokenSource retired;
        lock (_heartbeatGate)
        {
            retired = _heartbeatAccount;
            _heartbeatAccount = new();
            _heartbeatGeneration = generation;
            _heartbeatSigningOut = false;
        }
        retired.Cancel();
        // Old sources remain safe for concurrent token capture/registration;
        // they own no timer or unmanaged wait handle and are collected normally.
    }

    // Sharing was switched off. The same session continues with a new token, so
    // the heartbeat also notices when sharing is on again before its next tick.
    internal void WithdrawHeartbeatSharing()
    {
        CancellationTokenSource retired;
        lock (_heartbeatGate)
        {
            if (_disposed || _heartbeatSigningOut) return;
            retired = _heartbeatAccount;
            _heartbeatAccount = new();
        }
        retired.Cancel();
    }

    private void StopHeartbeatAccount()
    {
        CancellationTokenSource retired;
        lock (_heartbeatGate)
        {
            _heartbeatSigningOut = true;
            retired = _heartbeatAccount;
        }
        retired.Cancel();
    }
}
