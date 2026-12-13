using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

// Read-only projection of the same retained records used by the Game.log notifier.
internal sealed class ContractRecordsReader(ContractCollaborationNotices notices,
    Func<(BridgeAccountContext? Context, long Generation)> current)
{
    internal const string Read = "gameLog.contractRecords.read";

    internal BridgeDispatchBatch Dispatch(BridgeEnvelope request, CancellationToken token)
    {
        var owner = current();
        bool Current() => !token.IsCancellationRequested && current() == owner;
        BridgeDispatchBatch Reply(string state, ContractCollaborationNotice[]? rows = null) =>
            new(BridgeEnvelope.Response(request, new { schemaVersion = 1, state, items = rows ?? [] }), []);
        if (request.ProtocolVersion != BridgeProtocol.CurrentVersion ||
            request.MessageType != BridgeMessageTypes.Request || request.Name != Read ||
            request.Payload.ValueKind != JsonValueKind.Object ||
            !request.Payload.TryGetProperty("schemaVersion", out var version) ||
            version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var schema) || schema != 1 ||
            request.Payload.EnumerateObject().Count() != 1)
            return Reply("invalidRequest");
        if (!Current()) return Reply("accountChanged");
        if (owner.Context is null) return Reply("signedOut");
        if (!owner.Context.IsComplete) return Reply("incompleteAccount");
        if (request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
            return Reply("accountChanged");
        try
        {
            var rows = notices.Read(owner.Context);
            return Current() ? Reply("ready", rows) : Reply("accountChanged");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
        { return Reply("unavailable"); }
    }
}
