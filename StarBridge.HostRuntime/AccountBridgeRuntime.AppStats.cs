namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    internal Uri? SupportResourceBaseUri => !_disposed && _host is Account.ScmAccountBridgeHost scm
        ? scm.SupportResourceBaseUri : null;
    internal string? SupportFeedbackBearer => !_disposed && HasSignedInAccount && _host is Account.ScmAccountBridgeHost scm
        ? scm.SupportFeedbackBearer : null;

    // The existing sharing authority checks consent, PublicationEnabled,
    // visibility and pauses. A public-network lease is never account consent.
    internal long? AppStatsHeartbeatScope
    {
        get
        {
            var owner = GameplayOwner();
            if (_disposed || _localBusinessRetired || owner.Context is null || !HasSignedInAccount ||
                (_host is Account.ScmAccountBridgeHost scm && !scm.AllowsAppStatsHeartbeat(owner.Generation)) ||
                _privacyPublication?.IsPositivePublicationAllowed(owner.Context, owner.Generation) != true)
                return null;
            return !_disposed && !_localBusinessRetired && HasSignedInAccount && GameplayOwner() == owner &&
                (_host is not Account.ScmAccountBridgeHost current || current.AllowsAppStatsHeartbeat(owner.Generation))
                ? owner.Generation : null;
        }
    }

    internal CancellationToken AppStatsHeartbeatCancellation(long generation)
    {
        // Token first: if sharing is switched off during the check, this one is
        // already cancelled. The replacement must not be taken for a current one.
        var token = _host is Account.ScmAccountBridgeHost scm
            ? scm.AppStatsHeartbeatCancellation(generation) : new CancellationToken(true);
        return AppStatsHeartbeatScope == generation ? token : new CancellationToken(true);
    }
}
