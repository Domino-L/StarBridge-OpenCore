using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly ContractAchievementStore? _contractStore;
    private readonly LeaderboardPlaceNotifier? _places;
    private readonly ContractRecordStore? _contractRecords;
    private Dictionary<string, ContractRecordLines>? ReadContractRecords(BridgeAccountContext owner, AchievementSnapshot? snapshot)
    {
        if (_contractRecords is null || snapshot is null) return null;
        try { return _contractRecords.ReadLines(owner, snapshot); }
        catch (Exception error) when (ContractRecordStore.IsStorageError(error)) { return null; }
    }
    private sealed record ContractRetry(int Failures, long NextAttempt, ContractAchievementReceipt? Receipt, bool Network);
    private readonly Dictionary<string, ContractRetry> _contractRetries = [];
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

    private static SwiftTrack? SwiftTrackOf(string contract) =>
        ContractAchievementPolicy.TsgContracts.Contains(contract) ? SwiftTrack.Tsg
        : ContractAchievementPolicy.IsHyperion(contract) ? SwiftTrack.Hyperion
        : contract == ContractAchievementPolicy.Orison ? SwiftTrack.Orison : null;

    private async Task<AchievementSnapshot> UpdateContractsAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish)
    {
        if (_contractStore is null) return snapshot;
        var pending = ReadContractPending(owner, current);
        var blockers = PendingGauntletStages(pending);
        foreach (var run in pending)
        {
            var observation = run.Pending!;
            token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
            var retry = _contractRetries.GetValueOrDefault(observation.MissionId);
            if (retry is not null && _time.GetUtcNow().UtcTicks < retry.NextAttempt && !(_recovering && retry.Network)) continue;
            if (WaitingForPrerequisite(run, blockers, snapshot)) continue;
            var stage = ContractAchievementPolicy.GauntletAward(observation.Contract);
            var failures = retry?.Failures ?? 0;
            ContractAchievementReceipt? acknowledged = retry?.Receipt;
            try
            {
                // Every mission requires an acknowledgement even when contract-first is already earned.
                var receipt = acknowledged ?? await AwaitTransportAsync(
                    _remote.ObserveContractAsync(owner, generation, observation, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                receipt.Validate();
                if (!receipt.EarnedAt.ContainsKey("contract-first")) throw new InvalidDataException("Contract acknowledgement is missing.");
                var confirmed = snapshot.MergeConfirmed(receipt.Snapshot);
                if (acknowledged is null)
                {
                    IdentityGateJournal.Changed("contract-upload", "code=ok");
                    // ArrivedAt already is each family's own swift start (ContractRunTracker), as the server measures it.
                    if (observation.CompleteRun && observation.ArrivedAt is { } arrived &&
                        SwiftTrackOf(observation.Contract) is { } track)
                    {
                        var ms = (observation.CompletedAt - arrived).Ticks / TimeSpan.TicksPerMillisecond;
                        if (TsgSwiftLeaderboard.ValidMs(track, ms) && current())
                            _places?.Observe(owner, generation, track, ms, observation.CompletedAt);
                    }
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
                publish(snapshot);
                using var lease = _contractStore.Open(owner); var state = lease.Read();
                lease.Save(new(state.Runs.Select(r => r.MissionId == observation.MissionId && r.Pending == observation
                    ? r with { Pending = null, Confirmed = true } : r).ToArray()), current);
                _contractRetries.Remove(observation.MissionId);
            }
            catch (Exception error) when (current())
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
                _contractRetries[observation.MissionId] = new(failures, now.AddSeconds(delay).UtcTicks, acknowledged, acknowledged is null && NetworkFailure(error));
                if (stage != null && !run.BusinessRejected && acknowledged == null &&
                    error is HttpRequestException { StatusCode: { } statusCode } &&
                    (int)statusCode is >= 400 and < 500 and not (401 or 408 or 429))
                {
                    // Keep retrying the mission for totals, but a definitive rejection
                    // must not hold later stages across another Host session.
                    using var lease = _contractStore.Open(owner);
                    var state = lease.Read();
                    lease.Save(new(state.Runs.Select(r => r.Pending == observation
                        ? r with { BusinessRejected = true } : r).ToArray()), current);
                    blockers[stage]--;
                }
            }
            if (stage != null && !run.BusinessRejected && retry?.Receipt == null && acknowledged != null)
                blockers[stage]--;
        }
        return snapshot;
    }

    private Dictionary<string, int> PendingGauntletStages(ContractAchievementStore.Run[] pending)
    {
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var run in pending)
            if (!run.BusinessRejected && _contractRetries.GetValueOrDefault(run.MissionId)?.Receipt == null &&
                ContractAchievementPolicy.GauntletAward(run.Pending!.Contract) is { } stage)
                counts[stage] = counts.GetValueOrDefault(stage) + 1;
        return counts;
    }

    private bool WaitingForPrerequisite(ContractAchievementStore.Run run, Dictionary<string, int> blockers,
        AchievementSnapshot snapshot) =>
        run.WaitingFor is { } required && !snapshot.EarnedAt.ContainsKey(required) &&
        _contractRetries.GetValueOrDefault(run.MissionId)?.Receipt == null && blockers.GetValueOrDefault(required) > 0;

    private long? NextContractAttempt(BridgeAccountContext owner, AchievementSnapshot snapshot, Func<bool> current)
    {
        if (_contractStore is null) return null;
        var pending = ReadContractPending(owner, current);
        if (_contractStoreRetryAt > _time.GetUtcNow().UtcTicks) return _contractStoreRetryAt;
        var blockers = PendingGauntletStages(pending);
        return pending.Where(r => !WaitingForPrerequisite(r, blockers, snapshot))
            .Select(r => (long?)(_contractRetries.GetValueOrDefault(r.MissionId)?.NextAttempt ?? 0)).Min();
    }
    private ContractAchievementStore.Run[] ReadContractPending(BridgeAccountContext owner, Func<bool> current)
    {
        if (_contractStore is null || _contractStoreRetryAt > _time.GetUtcNow().UtcTicks) return [];
        try
        {
            using var lease = _contractStore.Open(owner);
            var saved = lease.Read();
            var state = saved.WithDependencies();
            if (state != saved) lease.Save(state, current);
            var pending = state.Runs.Where(r => r.Pending is not null)
                .OrderBy(r => r.Pending!.CompletedAt).ToArray();
            _contractStoreRetryAt = 0; return pending;
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException)
        {
            _contractStoreRetryAt = _time.GetUtcNow().AddSeconds(error is InvalidDataException or System.Text.Json.JsonException ? 300 : 30).UtcTicks;
            return []; // Contract storage cannot suppress independently confirmed journey/hangar snapshots.
        }
    }
}
