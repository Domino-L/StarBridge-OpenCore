using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private long _profileUnlockArchiveRevision;
    private long _profileUnlockRedemptionRevision;

    internal (BridgeAccountContext Context, long Generation, long Refresh, long Archive, long Redemption)? ProfileUnlocksOwner
    {
        get
        {
            var generation = Generation;
            if (!SupportsConcurrentResourceReads || _legacySession is not null || _session is not { } session ||
                !_oauth.CurrentAuthorizationFor(session).Capabilities.Contains("profile.read", StringComparer.Ordinal))
                return null;
            var context = ToContext(session);
            return generation == Generation && CurrentContext == context
                ? (context, generation, _oauth.ProfileUnlockRefreshRevision, Interlocked.Read(ref _profileUnlockArchiveRevision),
                    Interlocked.Read(ref _profileUnlockRedemptionRevision))
                : null;
        }
    }

    internal async Task<ProfileUnlockedItem[]?> ReadProfileUnlocksAsync(
        BridgeAccountContext context, long generation, CancellationToken cancellationToken,
        bool unauthorizedAsEmpty = false)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        var token = budget.Token;

        void RequireOwner()
        {
            token.ThrowIfCancellationRequested();
            if (ProfileUnlocksOwner is not { } owner || owner.Context != context || owner.Generation != generation)
                throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        }

        RequireOwner();
        try
        {
            await using var admission = await _mutationGate.EnterSharedAsync(token).ConfigureAwait(false);
            RequireOwner();
            var session = RequireSession(context);
            var result = await _oauth.ReadProfileUnlocksAsync(session, token, active =>
            {
                RequireOwner();
                if (ToContext(active) != context || _firstUseGameIdentityReady is not null &&
                    !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                    throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                CommitSharingSession(new(session), new(active));
            }).ConfigureAwait(false);
            RequireOwner();
            return result.Result;
        }
        catch (HttpRequestException error) when (unauthorizedAsEmpty && error.StatusCode == HttpStatusCode.Unauthorized)
        {
            RequireOwner();
            return null;
        }
        catch (Exception error) when (error is JsonException or ScmApiProtocolException)
        {
            throw new AccountBridgeHostException("personal_profile.unlocks_invalid");
        }
        catch (Exception error) when (error is HttpRequestException or IOException or TimeoutException ||
            error is OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            throw new AccountBridgeHostException("personal_profile.unlocks_unavailable", retryable: true);
        }
    }
}
