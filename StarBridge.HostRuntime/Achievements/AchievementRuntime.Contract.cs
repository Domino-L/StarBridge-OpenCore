using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly ContractAchievementStore? _contractStore;
    private readonly ContractRecordStore? _contractRecords;
    private Dictionary<string, ContractRecordLines>? ReadContractRecords(BridgeAccountContext owner, AchievementSnapshot? snapshot)
    {
        if (_contractRecords is null || snapshot is null) return null;
        try { return _contractRecords.ReadLines(owner, snapshot); }
        catch (Exception error) when (ContractRecordStore.IsStorageError(error)) { return null; }
    }
    private sealed record ContractRetry(int Failures, long NextAttempt, ContractAchievementReceipt? Receipt);
    private readonly Dictionary<string, ContractRetry> _contractRetries = [];
    private const int GauntletBlockingFailures = 6;
    private long _contractStoreRetryAt;

    // Sampling already atomically persisted the completed run and pending observation.
    internal void ContractQueued() { Interlocked.Exchange(ref _nextAttempt, 0); Wake(); }

    internal string? MissingGauntletPrerequisite(ContractObservation observation)
    {
        if (!observation.IsValid || ContractAchievementPolicy.GauntletAward(observation.Contract) is not { } id ||
            !AchievementPrerequisitePolicy.Rules.TryGetValue(id, out var rule) ||
            rule.Prerequisites.Count != 1 || ReadPublished(_current()) is not { } local)
            return null;
        var earned = local.Snapshot.EarnedAt;
        return !earned.ContainsKey(id) && observation.PredictGauntletAward(earned) is null
            ? rule.Prerequisites[0] : null;
    }

    private async Task<AchievementSnapshot> UpdateContractsAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token)
    {
        if (_contractStore is null) return snapshot;
        var pending = ReadContractPending(owner);
        var blockers = PendingGauntletStages(pending);
        foreach (var observation in pending)
        {
            token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
            var retry = _contractRetries.GetValueOrDefault(observation.MissionId);
            if (retry is not null && _time.GetUtcNow().UtcTicks < retry.NextAttempt) continue;
            if (WaitingForPrerequisite(observation, blockers)) continue;
            var stage = ContractAchievementPolicy.GauntletAward(observation.Contract);
            var failures = retry?.Failures ?? 0;
            ContractAchievementReceipt? acknowledged = retry?.Receipt;
            try
            {
                // Every mission requires an acknowledgement even when contract-first is already earned.
                var receipt = acknowledged ?? await _remote.ObserveContractAsync(owner, generation, observation, token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                receipt.Validate();
                if (!receipt.EarnedAt.ContainsKey("contract-first")) throw new InvalidDataException("Contract acknowledgement is missing.");
                var confirmed = snapshot.MergeConfirmed(receipt.Snapshot);
                if (acknowledged is null)
                {
                    IdentityGateJournal.Changed("contract-upload", "code=ok");
                    try { _contractRecords?.Confirm(owner, observation, receipt, current); }
                    catch (Exception error) when (ContractRecordStore.IsStorageError(error)) { }
                    // A blocked Gauntlet stage can still cross an independent contract total.
                    var blocked = stage is not null && observation.PredictGauntletAward(confirmed.EarnedAt) is null;
                    foreach (var id in receipt.NewlyEarned)
                    {
                        if (blocked && !id.StartsWith("contract-total-", StringComparison.Ordinal)) continue;
                        if (current() && AchievementPrerequisitePolicy.IsSatisfied(id, confirmed.EarnedAt,
                            id == ContractAchievementPolicy.GauntletGraduate ? receipt.EarnedAt[id] : observation.CompletedAt))
                            _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
                    }
                    // D503: x/5 step of an unfinished veteran award, counted by the server for this run's family only.
                    var veteran = observation.CompleteRun && ContractAchievementPolicy.TsgContracts.Contains(observation.Contract) ? "contract-tsg-veteran"
                        : observation.CompleteRun && ContractAchievementPolicy.IsHyperion(observation.Contract) ? "contract-hyperion-veteran"
                        : observation.CompleteRun && observation.Contract == ContractAchievementPolicy.Orison ? "contract-orison-veteran" : null;
                    if (veteran is not null && current() && !confirmed.EarnedAt.ContainsKey(veteran) &&
                        receipt.Snapshot.Progress?.GetValueOrDefault(veteran) is int done and >= 1 and < 5 &&
                        done > (snapshot.Progress?.GetValueOrDefault(veteran) ?? 0))
                        _progressObserved?.Invoke(generation, veteran, observation.CompletedAt, new(done, 5));
                }
                acknowledged = receipt;
                snapshot = confirmed;
                using var lease = _contractStore.Open(owner); var state = lease.Read();
                lease.Save(new(state.Runs.Select(r => r.MissionId == observation.MissionId && r.Pending == observation
                    ? r with { Pending = null, Confirmed = true } : r).ToArray()), current);
                _contractRetries.Remove(observation.MissionId);
            }
            catch (Exception error) when (error is not OperationCanceledException and not Account.AccountBridgeHostException && !token.IsCancellationRequested && current())
            {
                failures++;
                if (acknowledged is null)
                {
                    var code = error is HttpRequestException { StatusCode: { } status }
                        ? ((int)status).ToString(System.Globalization.CultureInfo.InvariantCulture) : IdentityGateJournal.Type(error);
                    IdentityGateJournal.Changed("contract-upload", $"code={code} attempt={failures}");
                }
                var now = _time.GetUtcNow();
                var delay = AchievementObservationRetry.ContractDelaySeconds(error, failures, observation.CompletedAt, now);
                _contractRetries[observation.MissionId] = new(failures, now.AddSeconds(delay).UtcTicks, acknowledged);
            }
            // Release this run immediately, even if only local acknowledgement cleanup remains.
            if (stage is not null && BlocksStage(retry) && (acknowledged is not null || failures >= GauntletBlockingFailures))
                blockers[stage]--;
        }
        return snapshot;
    }

    private static bool BlocksStage(ContractRetry? retry) =>
        retry is null or { Receipt: null, Failures: < GauntletBlockingFailures };

    private Dictionary<string, int> PendingGauntletStages(ContractObservation[] pending)
    {
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var item in pending)
            if (ContractAchievementPolicy.GauntletAward(item.Contract) is { } stage &&
                BlocksStage(_contractRetries.GetValueOrDefault(item.MissionId)))
                counts[stage] = counts.GetValueOrDefault(stage) + 1;
        return counts;
    }

    private bool WaitingForPrerequisite(ContractObservation item, Dictionary<string, int> blockers) =>
        ContractAchievementPolicy.GauntletAward(item.Contract) is { } stage &&
        AchievementPrerequisitePolicy.Rules.TryGetValue(stage, out var rule) &&
        _contractRetries.GetValueOrDefault(item.MissionId)?.Receipt is null &&
        rule.Prerequisites.Any(id => blockers.GetValueOrDefault(id) > 0);

    private long? NextContractAttempt(BridgeAccountContext owner)
    {
        if (_contractStore is null) return null;
        var pending = ReadContractPending(owner);
        if (_contractStoreRetryAt > _time.GetUtcNow().UtcTicks) return _contractStoreRetryAt;
        var blockers = PendingGauntletStages(pending);
        return pending.Where(r => !WaitingForPrerequisite(r, blockers))
            .Select(r => (long?)(_contractRetries.GetValueOrDefault(r.MissionId)?.NextAttempt ?? 0)).Min();
    }
    private ContractObservation[] ReadContractPending(BridgeAccountContext owner)
    {
        if (_contractStore is null || _contractStoreRetryAt > _time.GetUtcNow().UtcTicks) return [];
        try
        {
            using var lease = _contractStore.Open(owner);
            var pending = lease.Read().Runs.Where(r => r.Pending is not null).Select(r => r.Pending!)
                .OrderBy(r => r.CompletedAt).ToArray();
            _contractStoreRetryAt = 0; return pending;
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException)
        {
            _contractStoreRetryAt = _time.GetUtcNow().AddSeconds(error is InvalidDataException or System.Text.Json.JsonException ? 300 : 30).UtcTicks;
            return []; // Contract storage cannot suppress independently confirmed journey/hangar snapshots.
        }
    }
}
