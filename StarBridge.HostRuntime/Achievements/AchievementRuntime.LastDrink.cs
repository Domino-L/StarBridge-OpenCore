using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.LastDrinkAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly LastDrinkAchievementOutbox? _lastDrinkStore;
    private readonly object _lastDrinkSync = new();
    private LastDrinkEvidence? _lastDrinkEvidence;
    // In-memory fallback only for storage failures. Reset on account change.
    private Retry? _lastDrinkRetry;
    // The only telemetry achievement. While its switch is off the queued drink stays on
    // this PC; an upload that already left is not recalled.
    private readonly Func<bool>? _lastDrinkAllowed;
    private int _lastDrinkSwitched;
    private bool LastDrinkAllowed() => _lastDrinkAllowed?.Invoke() != false;
    internal void LastDrinkSwitched()
    {
        Volatile.Write(ref _lastDrinkSwitched, 1);
        Wake();
    }
    // A flag, so a switch turned on during a round survives that round's final deadline.
    private void ResumeLastDrink(BridgeAccountContext owner)
    {
        if (!LastDrinkAllowed() || Interlocked.Exchange(ref _lastDrinkSwitched, 0) == 0) return;
        if (NextLastDrinkAttempt(owner) is { } at && at < Interlocked.Read(ref _nextAttempt))
            Interlocked.Exchange(ref _nextAttempt, at);
    }
    internal void ObserveLastDrink(LastDrinkEvidence evidence)
    {
        bool Current() => !_disposed && _current() == (evidence.Owner, evidence.Generation);
        if (_lastDrinkStore is null || !evidence.Observation.IsValid || !Current()) return;
        lock (_lastDrinkSync)
        {
            if (!Current()) return;
            _lastDrinkEvidence = evidence;
            CaptureLastDrinkPending(evidence.Owner, evidence.Generation, Current);
        }
    }

    private void CaptureLastDrinkPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_lastDrinkStore is null) return;
        lock (_lastDrinkSync)
        {
            if (_lastDrinkEvidence is not { } candidate || !current()) return;
            if (candidate.Owner != owner || candidate.Generation != generation)
            {
                _lastDrinkEvidence = null;
                return;
            }
            try
            {
                using var lease = _lastDrinkStore.Open(owner);
                if (lease.Read() is { Pending: null, Confirmed: false })
                {
                    lease.Save(new(candidate.Observation, false), current);
                    if (LastDrinkAllowed()) Interlocked.Exchange(ref _nextAttempt, 0);
                }
                _lastDrinkEvidence = null;
            }
            catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
            {
                // Retry storage on the next tick without invalidating log recognition.
            }
        }
    }

    private State? ReadLastDrinkPending(BridgeAccountContext owner)
    {
        if (_lastDrinkStore is null) return null;
        lock (_lastDrinkSync)
        {
            using var lease = _lastDrinkStore.Open(owner);
            var state = lease.Read();
            if (state.Pending is null) return null;
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            return _lastDrinkRetry is { } fallback && fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextLastDrinkAttempt(BridgeAccountContext owner)
    {
        if (!LastDrinkAllowed()) return null;
        try { return ReadLastDrinkPending(owner) is { } state ? state.Backoff?.NextAttemptUtc.UtcTicks ?? 0 : null; }
        catch (Exception error) when (CityStorageError(error)) { return _lastDrinkRetry?.NextAttemptUtc.UtcTicks; }
    }

    private async Task<AchievementSnapshot> UpdateLastDrinkAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish)
    {
        const string id = JourneyAchievementPolicy.LastDrinkId;
        if (_lastDrinkStore is null || !LastDrinkAllowed() || !current() || token.IsCancellationRequested) return snapshot;
        var cleaning = snapshot.EarnedAt.ContainsKey(id);
        State? state = null;
        try
        {
            state = ReadLastDrinkPending(owner);
            if (state?.Pending is not { } pending || !current()) return snapshot;
            if (state.Backoff is { } retry && _time.GetUtcNow() < retry.NextAttemptUtc &&
                !Expedite("LastDrink", retry) && (retry.Kind == Rejection.Cleanup || !cleaning)) return snapshot;
            if (!cleaning)
            {
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveLastDrinkAsync(owner, generation, pending, token, LastDrinkAllowed), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                LastDrinkObservation.ValidateReceipt(receipt);
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                publish(snapshot);
                cleaning = true;
                if (receipt.NewlyEarned && current())
                    _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
            }
            lock (_lastDrinkSync)
            {
                if (!current()) return snapshot;
                using var lease = _lastDrinkStore.Open(owner);
                lease.Save(new(null, true), current);
            }
            _lastDrinkRetry = null;
        }
        catch (Exception) when (!cleaning && !LastDrinkAllowed()) { return snapshot; }
        catch (Exception error) when (current())
        {
            // A missing endpoint or timeout must not discard other successful refreshes.
            var failures = Math.Min(int.MaxValue - 1, (state?.Backoff?.Failures ?? _lastDrinkRetry?.Failures ?? 0) + 1);
            var delay = AchievementObservationRetry.DelaySeconds(error, failures);
            var kind = cleaning ? Rejection.Cleanup : delay == 300 ? Rejection.Protocol : Rejection.Transient;
            if (!cleaning && error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.MethodNotAllowed })
            {
                kind = Rejection.MissingEndpoint;
                delay = AchievementObservationRetry.RouteDelaySeconds(failures);
            }
            _lastDrinkRetry = new(failures, _time.GetUtcNow().AddSeconds(delay), kind);
            TrackNetwork("LastDrink", _lastDrinkRetry, error, cleaning);
            if (state is null) return snapshot;
            try
            {
                lock (_lastDrinkSync)
                {
                    using var lease = _lastDrinkStore.Open(owner);
                    var saved = lease.Read();
                    if (saved.Pending == state.Pending &&
                        (saved.Backoff is null || saved.Backoff.Kind == Rejection.MissingEndpoint || saved.Backoff.NextAttemptUtc < _lastDrinkRetry.NextAttemptUtc))
                        lease.Save(saved with { Backoff = _lastDrinkRetry }, current);
                    _lastDrinkRetry = null;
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
