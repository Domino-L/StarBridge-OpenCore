using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal IReadOnlyList<string> PointsCapabilities =>
        [.. (PointsOwner("profile.read") is not null
            ? new[] { PointsReadSummary, PointsReadCatalog, PointsReadOwned, PointsReadEntries } : []),
         .. (PointsOwner("profile.write") is not null ? new[] { PointsRedeem, PointsSyncScm } : [])];

    internal bool IsPointsReadOwner(BridgeAccountContext context, long generation) =>
        PointsOwner("profile.read") == (context, generation);

    private (BridgeAccountContext Context, long Generation)? PointsOwner(string scope)
    {
        var generation = Generation;
        if (!SupportsConcurrentResourceReads || _legacySession is not null || _session is not { } session ||
            !_oauth.CurrentAuthorizationFor(session).Capabilities.Contains(scope, StringComparer.Ordinal))
            return null;
        var context = ToContext(session);
        return generation == Generation && CurrentContext == context ? (context, generation) : null;
    }

    internal async Task<JsonElement> ReadPointsOwnershipOnceAsync(BridgeAccountContext context, long generation,
        CancellationToken cancellationToken)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        var token = budget.Token;
        token.ThrowIfCancellationRequested();
        if (!IsPointsReadOwner(context, generation))
            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);

        // Session startup must be independent of the account mutation and OAuth refresh lanes.
        var oauth = _oauth;
        var session = oauth.CurrentAuthorizationFor(RequireSession(context));
        var owned = await oauth.ReadPointsOwnershipOnceAsync(session, token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        if (!IsPointsReadOwner(context, generation))
            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        return owned;
    }

    internal async Task<JsonElement> SendPointsAsync(BridgeAccountContext context, long generation,
        PointsRequest request, CancellationToken cancellationToken)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        var token = budget.Token;

        void RequireOwner()
        {
            token.ThrowIfCancellationRequested();
            if (PointsOwner(request.Scope) != (context, generation))
                throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        }

        try
        {
            RequireOwner();
            await using var admission = await _mutationGate.EnterSharedAsync(token).ConfigureAwait(false);
            RequireOwner();
            var session = RequireSession(context);
            var result = await _oauth.SendPointsAsync(session, request, token, active =>
            {
                token.ThrowIfCancellationRequested();
                if (Generation != generation || CurrentContext != context || ToContext(active) != context ||
                    _firstUseGameIdentityReady is not null && !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                    throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                CommitSharingSession(new(session), new(active));
            }).ConfigureAwait(false);
            RequireOwner();
            // Still inside the account mutation gate. Rejections and notLive have no balance.
            if (request.Name == PointsRedeem && result.Result.TryGetProperty("balance", out _))
                Interlocked.Increment(ref _profileUnlockRedemptionRevision);
            if (request.Name == PointsReadOwned && result.Result.TryGetProperty("items", out _))
            {
                // Use the SCM account's grants. The overlay surface can also be
                // available through local support policy, independent of ownership.
                return ProjectPointsOwned(result.Result,
                    RequireSession(context).ActiveOverlayEntitlements, RequireOwner);
            }
            return result.Result;
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (ScmApiForbiddenException)
        {
            throw new AccountBridgeHostException(request.IsWrite
                ? AccountBridgeStableErrors.ProfileWriteForbidden : AccountBridgeStableErrors.ProfileReadForbidden);
        }
        catch (Exception error) when (error is JsonException or ScmApiProtocolException)
        {
            throw new AccountBridgeHostException("points.invalid");
        }
        catch (Exception error) when (error is HttpRequestException or IOException or TimeoutException ||
            error is OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            throw new AccountBridgeHostException("points.unavailable", retryable: true);
        }
    }

    internal static JsonElement ProjectPointsOwned(JsonElement result,
        IEnumerable<string> activeEntitlements, Action requireOwner)
    {
        var active = activeEntitlements.ToHashSet(StringComparer.OrdinalIgnoreCase);
        string[] projectedKeys = ["overlay.skin.verdict", "overlay.skin.night-shadow"];
        var grants = projectedKeys.Where(active.Contains).ToArray();
        if (grants.Length != 0)
        {
            var fields = result.EnumerateObject().ToDictionary(
                field => field.Name, field => (object?)field.Value, StringComparer.Ordinal);
            fields["legacyEntitlements"] = grants;
            result = JsonSerializer.SerializeToElement(fields);
        }
        requireOwner();
        return result;
    }
}
