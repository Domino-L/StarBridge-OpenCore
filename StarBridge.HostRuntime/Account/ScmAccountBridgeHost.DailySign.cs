using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal bool HasDailySignSession => SupportsConcurrentResourceReads && _legacySession is null;

    internal bool DailySignReauthorizationAt(long generation) =>
        !_disposed && Generation == generation + 1 && CurrentContext is null && _reauthorizationRequired;

    internal async Task<DailySignReply> SendDailySignAsync(
        BridgeAccountContext owner, long generation, DailySignRequest call, CancellationToken token)
    {
        void RequireOwner()
        {
            token.ThrowIfCancellationRequested();
            if (!HasDailySignSession || Generation != generation || CurrentContext != owner)
                throw new AccountBridgeHostException("dailySign.account_changed");
        }

        RequireOwner();
        var session = RequireSession(owner);
        void Adopt(ScmOAuthSession active)
        {
            lock (_realtimeGate)
            {
                RequireOwner();
                RequireSameSession(session, active);
                if (_firstUseGameIdentityReady is not null && !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                    throw new AccountBridgeHostException("dailySign.account_changed");
                CommitSharingSession(new(session), new(active));
            }
        }

        // Keep the account-change path free to retire this request during resource I/O.
        var result = await _oauth.SendDailySignAsync(session, call, token, Adopt).ConfigureAwait(false);
        RequireOwner();
        return result.Result;
    }
}
