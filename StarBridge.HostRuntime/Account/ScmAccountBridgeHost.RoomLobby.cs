using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    /// <summary>
    /// D434: the Hong Kong rooms lobby, under the same session and generation fence as
    /// Core spaces. Reads use the shared 401 recovery; writes are never replayed.
    /// </summary>
    public async Task<object> RoomLobbyAsync(BridgeAccountContext context, string name, JsonElement payload,
        CancellationToken token)
    {
        if (!_oauth.CoreSpacesEnabled) throw OAuthPkceClient.LobbyError("unavailable");
        var call = OAuthPkceClient.ParseRoomLobbyRequest(name, payload);
        var generation = Generation;
        var result = await WithCoreSpacesAsync(context, (session, current, ct) =>
            _oauth.SendRoomLobbyAsync(session, call, current, ct,
                () => PrepareOptionalMarketTraderReferencesAsync(context, generation, ct)), token, write: call.Write,
            domain: "roomLobby").ConfigureAwait(false);
        return new { schemaVersion = AccountBridgeSchema.Version, data = result };
    }
}
