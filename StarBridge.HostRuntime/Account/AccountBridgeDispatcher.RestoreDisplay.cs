using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class AccountBridgeDispatcher
{
    private static void ValidateRestoreDisplayOption(BridgeEnvelope request)
    {
        var hasDisplay = request.Payload.TryGetProperty("restoreDisplayProgress", out var display);
        var hasRestoring = request.Payload.TryGetProperty("acceptsRestoring", out var restoring);
        if (!hasDisplay && !hasRestoring) return;
        RejectUnknownProperties(request.Payload, "schemaVersion", "restoreDisplayProgress", "acceptsRestoring");
        var fields = request.Payload.EnumerateObject().Select(p => p.Name).ToArray();
        if (hasRestoring && restoring.ValueKind is not (JsonValueKind.True or JsonValueKind.False) ||
            hasDisplay && display.ValueKind is not (JsonValueKind.True or JsonValueKind.False) || request.AccountContext is not null ||
            fields.Length != fields.Distinct(StringComparer.Ordinal).Count())
            throw new BridgeProtocolException(BridgeErrorCodes.InvalidEnvelope, "Account display option is invalid.");
    }
}
