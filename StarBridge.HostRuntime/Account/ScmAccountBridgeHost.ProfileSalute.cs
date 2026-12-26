using System.Net;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private readonly ProfileSaluteTargets _saluteTargets = new();

    public async Task<bool> SaluteAsync(BridgeAccountContext context, string businessSubjectId, CancellationToken token)
    {
        var generation = Generation;
        var owner = await ReadDirectRelaySessionAsync(context, token);
        void Current()
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation)
                throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(owner, RequireRelaySession(context));
            if (_reauthorizationRequired || owner.Scm is null)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
            if (_credentialTemporarilyUnavailable)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable);
        }

        Current();
        if (ProfileSaluteTargets.IsReference(businessSubjectId))
            businessSubjectId = _saluteTargets.Resolve(context, businessSubjectId)
                ?? throw new AccountBridgeHostException("profile.visitor_unavailable");
        bool alreadyToday;
        try
        {
            alreadyToday = await _oauth.SaluteAsync(owner.Scm!, businessSubjectId, token);
        }
        catch (ArgumentException error) when (error.ParamName == nameof(businessSubjectId))
        {
            throw new AccountBridgeHostException(BridgeErrorCodes.InvalidEnvelope);
        }
        catch (Exception error) when (error is HttpRequestException or IOException or TimeoutException or
            OperationCanceledException or JsonException)
        {
            // Recheck ownership on failures too, and preserve explicit caller cancellation.
            Current();
            throw new AccountBridgeHostException((error as HttpRequestException)?.StatusCode switch
            {
                HttpStatusCode.BadRequest => "profile.salute_self",
                HttpStatusCode.Forbidden => "profile.salute_denied",
                HttpStatusCode.Unauthorized => AccountBridgeStableErrors.ReauthorizationRequired,
                _ => "profile.visitor_unavailable"
            });
        }
        Current();
        return alreadyToday;
    }
}
