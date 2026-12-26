namespace StarBridge.HostRuntime.Account;

using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.LegacyRelay;
using System.Net.Http;

// Reuses the S2 identity-link projection and SCM-bearer Relay lease. Reading
// compatibility never provisions an account or consumes migration credentials.
internal sealed class S2CompatibilityReader(
    Lazy<IAccountCompatibilityCoordinator> coordinator,
    ILegacyRelayAccountPort relay,
    IDisposable? transport, ScmRouteState? route) : IDisposable
{
    internal S2CompatibilityReader(IAccountCompatibilityCoordinator coordinator, ILegacyRelayAccountPort relay,
        IDisposable? transport = null) : this(new(() => coordinator), relay, transport, null) { }

    internal static S2CompatibilityReader Create(
        ScmHttpClient http, OAuthPkceClient oauth, ScmRuntimeConfiguration configuration)
    {
        var legacyHttp = Support.RelayClientVersion.NewClient(TimeSpan.FromSeconds(8));
        return new(new(() =>
        {
            var links = new IdentityLinkClient(http, legacyHttp, configuration.OAuthOptions,
                () => configuration.LegacyRelayBaseUri);
            var credentials = new WindowsLegacyMigrationCredentialStore(configuration.LegacyMigrationCredentialPath);
            return new ScmAccountCompatibilityCoordinator(new IdentityLinkCoordinator(oauth, links, credentials), links, credentials);
        }), new LegacyRelayAccountClient(legacyHttp, configuration.LegacyRelayBaseUri), legacyHttp, configuration.RouteState);
    }

    internal async Task<AccountBridgeCompatibilityProjection> ReadAsync(
        ScmOAuthSession session, CancellationToken token, Action? enteringRelay = null)
    {
        if (route is not null) await route.WaitAsync(token).ConfigureAwait(false);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(10));
        var projection = await coordinator.Value.ReadAsync(session, deadline.Token).ConfigureAwait(false);
        // Only the existing-account proof flow is exposed. Provisioning stays retired.
        projection = projection with
        {
            AvailableActions = projection.IdentityState == "unlinked" ? ["linkExistingAccount"] : [],
            LegacyFeaturesAvailable = false
        };
        if (projection.IdentityState != "linked" || string.IsNullOrWhiteSpace(projection.LegacyAccountId))
        {
            relay.Reset();
            return projection;
        }
        // Keep the SCM link proof, but never infer a legacy lease from it.
        if (RelayServicePolicy.Current.PathBlocked("/api/auth/session"))
        {
            relay.Reset();
            return projection with { RelayState = "notEstablished", AvailableActions = [] };
        }
        enteringRelay?.Invoke();
        var state = await relay.EstablishAsync(session, projection.LegacyAccountId, deadline.Token)
            .ConfigureAwait(false);
        return projection with
        {
            RelayState = state switch
            {
                LegacyRelayAccessState.Ready => "ready",
                LegacyRelayAccessState.AccountMismatch => "accountMismatch",
                LegacyRelayAccessState.AuthorizationRequired => "authorizationRequired",
                // Both sources agree on the same legacy ID: SCM's link and the relay's
                // migration answer. Local files keep that owner through the alias.
                LegacyRelayAccessState.Migrated => "migrated",
                _ => "unavailable"
            },
            LegacyFeaturesAvailable = state == LegacyRelayAccessState.Ready,
            AvailableActions = (state is LegacyRelayAccessState.Ready or LegacyRelayAccessState.Migrated) ? [] : ["retry"]
        };
    }

    internal async Task<AccountBridgeCompatibilityProjection> LinkAsync(
        ScmOAuthSession session, LegacyIdentityLinkPasswordCredential credential, CancellationToken token)
    {
        try
        {
            if (route is not null) await route.WaitAsync(token).ConfigureAwait(false);
            await coordinator.Value.LinkExistingAsync(session, credential, token).ConfigureAwait(false);
        }
        catch (OAuthAuthorizationExpiredException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.AuthorizationExpired, true);
        }
        catch (OAuthAuthorizationDeniedException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginCancelled);
        }
        token.ThrowIfCancellationRequested();
        var confirmed = await ReadAsync(session, token).ConfigureAwait(false);
        if (confirmed.IdentityState != "linked")
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityWriteUnavailable, true);
        return confirmed;
    }

    internal void Reset() => relay.Reset();
    public void Dispose() { relay.Reset(); (relay as IDisposable)?.Dispose(); transport?.Dispose(); }
}
