using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private LocalBlueprintRecords? _localBlueprints;
    private BlueprintRecordsRuntime? _blueprintRecords;

    private void ConfigureBlueprintRecords(string dataRoot)
    {
        _localBlueprints = new(dataRoot);
        _blueprintRecords = new(_localBlueprints, GameplayOwner, MissionImportUnavailableReason,
            GameplayHandle, () => _gameLog?.BoundLivePathForHistory);
        _gameLog?.ConfigureBlueprintRecords(_localBlueprints);
    }

    private Task<BridgeDispatchBatch> DispatchBlueprintRecordsAsync(BridgeEnvelope request, CancellationToken token)
    {
        if (_blueprintRecords is not null && !MissionRecordsLocalMode && !_disposed)
            return _blueprintRecords.DispatchAsync(request, token);
        try { token.ThrowIfCancellationRequested(); BlueprintRecordsRuntime.ValidateRequest(request); }
        catch (OperationCanceledException) { return Task.FromResult(new BridgeDispatchBatch(BridgeEnvelope.CancelledResponse(request), [])); }
        catch (Exception) { return Task.FromResult(BlueprintRecordsRuntime.Error(request, "invalidRequest")); }
        var owner = GameplayOwner();
        if (_disposed || request.SessionGeneration != owner.Generation || request.AccountContext != owner.Context)
            return Task.FromResult(BlueprintRecordsRuntime.Error(request, "accountChanged"));
        var reason = MissionImportUnavailableReason() ?? "unavailable";
        return Task.FromResult(request.Name == "blueprintRecords.read"
            ? BlueprintPage.Read(request, BlueprintSnapshot.Empty, reason)
            : BlueprintRecordsRuntime.Error(request, "unavailable", reason));
    }
}