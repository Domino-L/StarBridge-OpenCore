using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

internal sealed class MissionRecordsRuntime(LocalMissionRecords store,
    Func<(BridgeAccountContext? Context, long Generation)> current,
    Func<string?> unavailableReason, Func<string?> verifiedHandle, Func<string?> boundLiveLog)
    : RecordsImportRuntime<MissionArchiveResult, MissionRecordsImportResult>(store, current, unavailableReason,
        verifiedHandle, boundLiveLog, Prefix, ReadName, ValidateRequest, GameplayHistoryScanner.ScanMissions)
{
    private const string Prefix = "missionRecords", ReadName = "missionRecords.summary";
    internal static bool Handles(string name) => Matches(name, Prefix, ReadName);
    internal static string? ValidateRequest(BridgeEnvelope request) => Validate(request, Prefix, ReadName);
    internal static BridgeDispatchBatch Error(BridgeEnvelope request, string code, string? reason = null) =>
        Failure(Prefix, request, code, reason);

    protected override async Task<BridgeDispatchBatch> ReadAsync(BridgeEnvelope request, BridgeAccountContext? owner, CancellationToken token)
    {
        var snapshot = owner is null ? new MissionRecordsSnapshot([]) :
            await store.ReadAsync(owner, token).ConfigureAwait(false);
        var reason = UnavailableReason();
        var payload = new Dictionary<string, object?> {
            ["schemaVersion"] = 1, ["groups"] = LocalMissionRecords.Summarize(snapshot.Records),
            ["recordsVersion"] = snapshot.Version,
            ["total"] = snapshot.Records.Length, ["importAvailable"] = reason is null,
            // Records from before the role split; a reimport classifies them.
            ["unclassified"] = snapshot.Records.Count(r => r.Joined is null)
        };
        if (reason is not null) payload["importUnavailableReason"] = reason;
        return Reply(request, payload);
    }

    protected override async Task<MissionRecordsImportResult> CommitAsync(BridgeAccountContext owner,
        MissionArchiveResult archives, Func<bool> guard, CancellationToken token)
    {
        var merged = await store.MergeAsync(owner, archives.Records, guard, token).ConfigureAwait(false);
        return new(archives.FilesScanned, archives.FilesSkipped, archives.Records.Length, merged.Added, merged.AlreadyKnown);
    }
}
