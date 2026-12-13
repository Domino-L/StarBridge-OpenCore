using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class AccountBridgeDispatcher
{
    private async Task<BridgeEnvelope> ReadProfileUnlocksAsync(BridgeEnvelope request, CancellationToken token)
    {
        if (request.Payload.EnumerateObject().Count() != 1)
            throw new AccountBridgeHostException(BridgeErrorCodes.InvalidEnvelope);
        if (_host is not ScmAccountBridgeHost scm)
            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        var unlocked = await scm.ReadProfileUnlocksAsync(RequireCurrentContext(request), request.SessionGeneration, token,
                unauthorizedAsEmpty: true)
            .ConfigureAwait(false);
        return BridgeEnvelope.Response(request, new { schemaVersion = 1, unlocked = unlocked ?? [] });
    }
}
