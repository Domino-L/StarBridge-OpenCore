using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.FirstDeathAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly FirstDeathAchievementOutbox? _firstDeathStore;
    private readonly object _firstDeathSync = new();
    private FirstDeathEvidence? _firstDeathEvidence;
    // In-memory fallback only for storage failures. Reset on account change.
    private Retry? _firstDeathRetry;
    internal void ObserveFirstDeath(FirstDeathEvidence evidence)
    {
        bool Current() => !_disposed && _current() == (evidence.Owner, evidence.Generation);
        if (_firstDeathStore is null || !evidence.Observation.IsValid || !Current()) return;
        lock (_firstDeathSync)
        {
            if (!Current()) return;
            _firstDeathEvidence = evidence;
            CaptureFirstDeathPending(evidence.Owner, evidence.Generation, Current);
        }
    }

    private void CaptureFirstDeathPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_firstDeathStore is null) return;
        lock (_firstDeathSync)
        {
            if (_firstDeathEvidence is not { } candidate || !current()) return;
            if (candidate.Owner != owner || candidate.Generation != generation)
            {
                _firstDeathEvidence = null;
                return;
            }
            try
            {
                using var lease = _firstDeathStore.Open(owner);
                if (lease.Read() is { Pending: null, Confirmed: false })
                {
                    lease.Save(new(candidate.Observation, false), current);
                    Interlocked.Exchange(ref _nextAttempt, 0);
                }
                _firstDeathEvidence = null;
            }
            catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
            {
                // Retry storage on the next tick without invalidating log recognition.
            }
        }
    }

    private State? ReadFirstDeathPending(BridgeAccountContext owner)
    {
        if (_firstDeathStore is null) return null;
        lock (_firstDeathSync)
        {
            using var lease = _firstDeathStore.Open(owner);
            var state = lease.Read();
            if (state.Pending is null) return null;
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            return _firstDeathRetry is { } fallback && fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextFirstDeathAttempt(BridgeAccountContext owner)
    {
        try { return ReadFirstDeathPending(owner) is { } state ? state.Backoff?.NextAttemptUtc.UtcTicks ?? 0 : null; }
        catch (Exception error) when (CityStorageError(error)) { return _firstDeathRetry?.NextAttemptUtc.UtcTicks; }
    }

    private async Task<AchievementSnapshot> UpdateFirstDeathAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish)
    {
        const string id = JourneyAchievementPolicy.FirstDeathId;
        if (_firstDeathStore is null || !current() || token.IsCancellationRequested) return snapshot;
        var cleaning = snapshot.EarnedAt.ContainsKey(id);
        State? state = null;
        try
        {
            state = ReadFirstDeathPending(owner);
            if (state?.Pending is not { } pending || !current()) return snapshot;
            if (state.Backoff is { } retry && _time.GetUtcNow() < retry.NextAttemptUtc &&
                !Expedite("FirstDeath", retry) && (retry.Kind == Rejection.Cleanup || !cleaning)) return snapshot;
            if (!cleaning)
            {
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveFirstDeathAsync(owner, generation, pending, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                FirstDeathObservation.ValidateReceipt(receipt);
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                publish(snapshot);
                cleaning = true;
                if (receipt.NewlyEarned && current())
                    _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
            }
            lock (_firstDeathSync)
            {
                if (!current()) return snapshot;
                using var lease = _firstDeathStore.Open(owner);
                lease.Save(new(null, true), current);
            }
            _firstDeathRetry = null;
        }
        catch (Exception error) when (current())
        {
            // A missing endpoint or timeout must not discard other successful refreshes.
            var failures = Math.Min(int.MaxValue - 1, (state?.Backoff?.Failures ?? _firstDeathRetry?.Failures ?? 0) + 1);
            var delay = AchievementObservationRetry.DelaySeconds(error, failures);
            var kind = cleaning ? Rejection.Cleanup : delay == 300 ? Rejection.Protocol : Rejection.Transient;
            if (!cleaning && error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.MethodNotAllowed })
            {
                kind = Rejection.MissingEndpoint;
                delay = AchievementObservationRetry.RouteDelaySeconds(failures);
            }
            _firstDeathRetry = new(failures, _time.GetUtcNow().AddSeconds(delay), kind);
            TrackNetwork("FirstDeath", _firstDeathRetry, error, cleaning);
            if (state is null) return snapshot;
            try
            {
                lock (_firstDeathSync)
                {
                    using var lease = _firstDeathStore.Open(owner);
                    var saved = lease.Read();
                    if (saved.Pending == state.Pending &&
                        (saved.Backoff is null || saved.Backoff.Kind == Rejection.MissingEndpoint || saved.Backoff.NextAttemptUtc < _firstDeathRetry.NextAttemptUtc))
                        lease.Save(saved with { Backoff = _firstDeathRetry }, current);
                    _firstDeathRetry = null;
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
