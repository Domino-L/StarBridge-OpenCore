using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

internal sealed class BlueprintRecordsRuntime(LocalBlueprintRecords store,
    Func<(BridgeAccountContext? Context, long Generation)> current,
    Func<string?> unavailableReason, Func<string?> verifiedHandle, Func<string?> boundLiveLog)
    : RecordsImportRuntime<BlueprintArchiveResult, BlueprintRecordsImportResult>(store, current, unavailableReason,
        verifiedHandle, boundLiveLog, Prefix, ReadName, ValidateRequest, GameplayHistoryScanner.ScanBlueprints)
{
    private const string Prefix = "blueprintRecords", ReadName = "blueprintRecords.read";
    internal static bool Handles(string name) => Matches(name, Prefix, ReadName);
    internal static string? ValidateRequest(BridgeEnvelope request)
    {
        var id = Validate(request, Prefix, ReadName, "cursor", "limit");
        if (request.Name == ReadName) BlueprintPage.ValidateLimit(request.Payload);
        return id;
    }
    internal static BridgeDispatchBatch Error(BridgeEnvelope request, string code, string? reason = null) =>
        Failure(Prefix, request, code, reason);

    protected override async Task<BridgeDispatchBatch> ReadAsync(BridgeEnvelope request, BridgeAccountContext? owner, CancellationToken token)
    {
        var snapshot = owner is null ? BlueprintSnapshot.Empty :
            await store.ReadAsync(owner, token).ConfigureAwait(false);
        return BlueprintPage.Read(request, snapshot, UnavailableReason());
    }

    protected override async Task<BlueprintRecordsImportResult> CommitAsync(BridgeAccountContext owner,
        BlueprintArchiveResult archives, Func<bool> guard, CancellationToken token)
    {
        var merged = await store.MergeAsync(owner, archives.Records, guard, token).ConfigureAwait(false);
        return new(archives.FilesScanned, archives.FilesSkipped, archives.Records.Length, merged.Added, merged.AlreadyKnown);
    }
}

internal sealed record BlueprintRecordsImportResult(int FilesScanned, int FilesSkipped, int ReceiptsFound,
    int Added, int AlreadyKnown);
