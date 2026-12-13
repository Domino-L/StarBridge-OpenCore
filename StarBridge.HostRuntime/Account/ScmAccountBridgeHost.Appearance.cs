using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal IReadOnlyList<string> AppearanceCapabilities =>
        [.. (PointsOwner("profile.read") is not null ? new[] { AppearanceReadEquipped, AppearanceReadChatBubbles } : []),
         .. (PointsOwner("profile.write") is not null ? new[] { AppearanceEquip } : [])];

    internal async Task<JsonElement> SendAppearanceAsync(BridgeAccountContext context, long generation,
        AppearanceRequest request, CancellationToken cancellationToken)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        var token = budget.Token;

        void RequireOwner(CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (PointsOwner(request.Scope) != (context, generation))
                throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        }

        try
        {
            RequireOwner(token);
            await using var admission = await _mutationGate.EnterSharedAsync(token).ConfigureAwait(false);
            RequireOwner(token);
            var session = RequireSession(context);
            var result = await _oauth.SendAppearanceAsync(session, request, token, active =>
            {
                token.ThrowIfCancellationRequested();
                if (Generation != generation || CurrentContext != context || ToContext(active) != context ||
                    _firstUseGameIdentityReady is not null && !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                    throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                CommitSharingSession(new(session), new(active));
            }).ConfigureAwait(false);
            RequireOwner(token);
            return result.Result;
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (AccountBridgeHostException)
        {
            RequireOwner(cancellationToken);
            throw;
        }
        catch (ScmApiForbiddenException)
        {
            RequireOwner(cancellationToken);
            throw new AccountBridgeHostException(request.IsWrite
                ? AccountBridgeStableErrors.ProfileWriteForbidden : AccountBridgeStableErrors.ProfileReadForbidden);
        }
        catch (Exception error) when (error is JsonException or ScmApiProtocolException)
        {
            RequireOwner(cancellationToken);
            throw new AccountBridgeHostException("appearance.invalid");
        }
        catch (Exception error) when (error is HttpRequestException or IOException or TimeoutException ||
            error is OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            RequireOwner(cancellationToken);
            throw new AccountBridgeHostException("appearance.unavailable", retryable: true);
        }
    }
}
