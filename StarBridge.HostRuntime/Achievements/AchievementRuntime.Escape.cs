using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.EscapeAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private Retry ObservationRetry(Exception error, int failures, bool cleaning)
    {
        var delay = AchievementObservationRetry.DelaySeconds(error, failures);
        var kind = cleaning ? Rejection.Cleanup : delay == 300 ? Rejection.Protocol : Rejection.Transient;
        if (!cleaning && error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.MethodNotAllowed })
        {
            kind = Rejection.MissingEndpoint;
            delay = AchievementObservationRetry.RouteDelaySeconds(failures);
        }
        return new(failures, _time.GetUtcNow().AddSeconds(delay), kind);
    }

    private readonly EscapeAchievementOutbox? _escapeStore;
    private readonly object _escapeSync = new();
    private EscapeEvidence? _escapeEvidence;
    // In-memory fallback only for storage failures. Reset on account change.
    private Retry? _escapeRetry;
    internal void ObserveEscape(EscapeEvidence evidence)
    {
        bool Current() => !_disposed && _current() == (evidence.Owner, evidence.Generation);
        if (_escapeStore is null || !evidence.Observation.IsValid || !Current()) return;
        lock (_escapeSync)
        {
            if (!Current()) return;
            _escapeEvidence = evidence;
            CaptureEscapePending(evidence.Owner, evidence.Generation, Current);
        }
    }

    private void CaptureEscapePending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_escapeStore is null) return;
        lock (_escapeSync)
        {
            if (_escapeEvidence is not { } candidate || !current()) return;
            if (candidate.Owner != owner || candidate.Generation != generation)
            {
                _escapeEvidence = null;
                return;
            }
            try
            {
                using var lease = _escapeStore.Open(owner);
                if (lease.Read() is { Pending: null, Confirmed: false })
                {
                    lease.Save(new(candidate.Observation, false), current);
                    Interlocked.Exchange(ref _nextAttempt, 0);
                }
                _escapeEvidence = null;
            }
            catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
            {
                // Retry storage on the next tick without invalidating log recognition.
            }
        }
    }

    private State? ReadEscapePending(BridgeAccountContext owner)
    {
        if (_escapeStore is null) return null;
        lock (_escapeSync)
        {
            using var lease = _escapeStore.Open(owner);
            var state = lease.Read();
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            if (state.Pending is null) return null;
            return _escapeRetry is { } fallback && fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextEscapeAttempt(BridgeAccountContext owner)
    {
        try { return ReadEscapePending(owner) is { } state ? state.Backoff?.NextAttemptUtc.UtcTicks ?? 0 : null; }
        catch (Exception error) when (CityStorageError(error)) { return _escapeRetry?.NextAttemptUtc.UtcTicks; }
    }

    private async Task<AchievementSnapshot> UpdateEscapeAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish)
    {
        const string id = JourneyAchievementPolicy.NarrowEscapeId;
        if (_escapeStore is null || !current() || token.IsCancellationRequested) return snapshot;
        var cleaning = snapshot.EarnedAt.ContainsKey(id);
        State? state = null;
        try
        {
            state = ReadEscapePending(owner);
            if (state?.Pending is not { } pending || !current()) return snapshot;
            if (state.Backoff is { } retry && _time.GetUtcNow() < retry.NextAttemptUtc &&
                !Expedite("Escape", retry) && (retry.Kind == Rejection.Cleanup || !cleaning)) return snapshot;
            if (!cleaning)
            {
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveEscapeAsync(owner, generation, pending, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                EscapeObservation.ValidateReceipt(receipt);
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                publish(snapshot);
                cleaning = true;
                if (receipt.NewlyEarned && current())
                    _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
            }
            lock (_escapeSync)
            {
                if (!current()) return snapshot;
                using var lease = _escapeStore.Open(owner);
                lease.Save(new(null, true), current);
            }
            _escapeRetry = null;
        }
        catch (Exception error) when (current())
        {
            // A missing endpoint or timeout must not discard other successful refreshes.
            var failures = Math.Min(int.MaxValue - 1, (state?.Backoff?.Failures ?? _escapeRetry?.Failures ?? 0) + 1);
            _escapeRetry = ObservationRetry(error, failures, cleaning);
            TrackNetwork("Escape", _escapeRetry, error, cleaning);
            if (state is null) return snapshot;
            try
            {
                lock (_escapeSync)
                {
                    using var lease = _escapeStore.Open(owner);
                    var saved = lease.Read();
                    if (saved.Pending == state.Pending &&
                        (saved.Backoff is null || saved.Backoff.Kind == Rejection.MissingEndpoint || saved.Backoff.NextAttemptUtc < _escapeRetry.NextAttemptUtc))
                        lease.Save(saved with { Backoff = _escapeRetry }, current);
                    _escapeRetry = null;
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
