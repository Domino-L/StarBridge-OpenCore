using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Updates;

// Device-local presentation receipts. Reads never consume a notice; only the
// renderer's acknowledgement after a rendered frame does so.
internal sealed class SilentUpdateNotices(string dataRoot, Func<string?> currentVersion)
{
    internal const string ReadRequest = "applicationUpdates.silentNotice.read";
    internal const string SeenRequest = "applicationUpdates.silentNotice.seen";
    internal static IReadOnlyList<string> Capabilities { get; } = [ReadRequest, SeenRequest];
    private readonly AutoUpdateStore _store = new(dataRoot);

    internal sealed record Notice(string Id, string Kind, string FromVersion, string ToVersion);

    internal Notice? Read() => Pending(_store.ReadState());

    private Notice? Pending(AutoUpdatePreferences state)
    {
        var rollback = Valid(state.LastSilentRollback) ? state.LastSilentRollback : null;
        var update = Valid(state.LastSilentUpdate) ? state.LastSilentUpdate : null;
        // A rollback supersedes the failed installation's success receipt.
        var isRollback = rollback is not null && (update is null || rollback.InstalledAt >= update.InstalledAt);
        var receipt = isRollback ? rollback : update;
        if (receipt is null || !SameVersion(currentVersion(), receipt.ToVersion)) return null;
        var kind = isRollback ? "rollback" : "updated";
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
            $"{kind}|{receipt.FromVersion}|{receipt.ToVersion}|{receipt.InstalledAt:O}"))).ToLowerInvariant();
        return state.SeenSilentUpdateNotice == id ? null : new(id, kind, receipt.FromVersion, receipt.ToVersion);
    }

    internal void Seen(string id) => _store.UpdateState(state =>
        Pending(state)?.Id == id ? state with { SeenSilentUpdateNotice = id } : state);

    internal BridgeDispatchBatch Dispatch(BridgeEnvelope request)
    {
        var payload = request.Payload;
        var writing = request.Name == SeenRequest;
        if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
            payload.ValueKind != JsonValueKind.Object || payload.EnumerateObject().Count() != (writing ? 2 : 1) ||
            !payload.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
            !schema.TryGetInt32(out var version) || version != 1 ||
            writing && (!payload.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String ||
                !FlutterUpdateChannelRelease.IsLowerHex(id.GetString(), 64)))
            return new(BridgeEnvelope.ErrorResponse(request, new(BridgeErrorCodes.InvalidEnvelope, "Invalid update notice request.")), []);
        if (writing) Seen(payload.GetProperty("id").GetString()!);
        return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, notice = writing ? null : Read() },
            preserveRequestAccountContext: false), []);
    }

    private static bool SameVersion(string? a, string? b)
    {
        try { return ApplicationUpdateVersion.ParseInstalled(a) == ApplicationUpdateVersion.Parse(b); }
        catch (InvalidDataException) { return false; }
    }

    private static bool Valid(SilentUpdateReceipt? receipt) => receipt is not null &&
        receipt.InstalledAt != default && IsVersion(receipt.FromVersion) && IsVersion(receipt.ToVersion);

    private static bool IsVersion(string? version)
    {
        try { return version is not null && ApplicationUpdateVersion.Parse(version) is not null; }
        catch (Exception error) when (error is ArgumentException or FormatException or InvalidDataException or OverflowException) { return false; }
    }
}
