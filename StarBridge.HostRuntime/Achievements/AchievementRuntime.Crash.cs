using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.CrashAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly CrashAchievementOutbox? _crashStore;
    private readonly object _crashSync = new();
    private CrashEvidence? _crashEvidence;
    // In-memory fallback only for storage failures. Reset on account change.
    private Retry? _crashRetry;
    internal void ObserveCrash(CrashEvidence evidence)
    {
        bool Current() => !_disposed && _current() == (evidence.Owner, evidence.Generation);
        if (_crashStore is null || !evidence.Observation.IsValid || !Current()) return;
        lock (_crashSync)
        {
            if (!Current()) return;
            _crashEvidence = evidence;
            CaptureCrashPending(evidence.Owner, evidence.Generation, Current);
        }
    }

    private void CaptureCrashPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_crashStore is null) return;
        lock (_crashSync)
        {
            if (_crashEvidence is not { } candidate || !current()) return;
            if (candidate.Owner != owner || candidate.Generation != generation)
            {
                _crashEvidence = null;
                return;
            }
            try
            {
                using var lease = _crashStore.Open(owner);
                if (lease.Read() is { Pending: null, Confirmed: false })
                {
                    lease.Save(new(candidate.Observation, false), current);
                    Interlocked.Exchange(ref _nextAttempt, 0);
                }
                _crashEvidence = null;
            }
            catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
            {
                // Retry storage on the next tick without invalidating log recognition.
            }
        }
    }

    private State? ReadCrashPending(BridgeAccountContext owner)
    {
        if (_crashStore is null) return null;
        lock (_crashSync)
        {
            using var lease = _crashStore.Open(owner);
            var state = lease.Read();
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            if (state.Pending is null) return null;
            return _crashRetry is { } fallback && fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextCrashAttempt(BridgeAccountContext owner)
    {
        try { return ReadCrashPending(owner) is { } state ? state.Backoff?.NextAttemptUtc.UtcTicks ?? 0 : null; }
        catch (Exception error) when (CityStorageError(error)) { return _crashRetry?.NextAttemptUtc.UtcTicks; }
    }

    private async Task<AchievementSnapshot> UpdateCrashAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish)
    {
        const string id = JourneyAchievementPolicy.FatalCollisionId;
        if (_crashStore is null || !current() || token.IsCancellationRequested) return snapshot;
        var cleaning = snapshot.EarnedAt.ContainsKey(id);
        State? state = null;
        try
        {
            state = ReadCrashPending(owner);
            if (state?.Pending is not { } pending || !current()) return snapshot;
            if (state.Backoff is { } retry && _time.GetUtcNow() < retry.NextAttemptUtc &&
                !Expedite("Crash", retry) && (retry.Kind == Rejection.Cleanup || !cleaning)) return snapshot;
            if (!cleaning)
            {
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveCrashAsync(owner, generation, pending, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                CrashObservation.ValidateReceipt(receipt);
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                publish(snapshot);
                cleaning = true;
                if (receipt.NewlyEarned && current())
                    _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
            }
            lock (_crashSync)
            {
                if (!current()) return snapshot;
                using var lease = _crashStore.Open(owner);
                lease.Save(new(null, true), current);
            }
            _crashRetry = null;
        }
        catch (Exception error) when (current())
        {
            // A missing endpoint or timeout must not discard other successful refreshes.
            var failures = Math.Min(int.MaxValue - 1, (state?.Backoff?.Failures ?? _crashRetry?.Failures ?? 0) + 1);
            var delay = AchievementObservationRetry.DelaySeconds(error, failures);
            var kind = cleaning ? Rejection.Cleanup : delay == 300 ? Rejection.Protocol : Rejection.Transient;
            if (!cleaning && error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.MethodNotAllowed })
            {
                kind = Rejection.MissingEndpoint;
                delay = AchievementObservationRetry.RouteDelaySeconds(failures);
            }
            _crashRetry = new(failures, _time.GetUtcNow().AddSeconds(delay), kind);
            TrackNetwork("Crash", _crashRetry, error, cleaning);
            if (state is null) return snapshot;
            try
            {
                lock (_crashSync)
                {
                    using var lease = _crashStore.Open(owner);
                    var saved = lease.Read();
                    if (saved.Pending == state.Pending &&
                        (saved.Backoff is null || saved.Backoff.Kind == Rejection.MissingEndpoint || saved.Backoff.NextAttemptUtc < _crashRetry.NextAttemptUtc))
                        lease.Save(saved with { Backoff = _crashRetry }, current);
                    _crashRetry = null;
                }
            }
            catch (Exception storage) when (CityStorageError(storage) || storage is OperationCanceledException)
            {
                // Keep the in-memory deadline and the original pending file on storage failure.
            }
        }
        return snapshot;
    }
}
