using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.EscapeAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private readonly CollectionAchievementOutbox? _collectionStore;
    private readonly HashSet<CollectionEvidence> _pickups = [];
    private readonly Dictionary<string, Retry> _collectionRetries = [];
    private static readonly string[] CollectionKinds = [CollectionObservation.Pearl, CollectionObservation.Guns];

    internal bool ObserveCollection(CollectionEvidence item)
    {
        bool Current() => !_disposed && _current() == (item.Owner, item.Generation);
        if (_collectionStore is null || !Current()) return false;
        lock (_pickups)
        {
            if (!Current()) return false;
            _pickups.Add(item);
            return CaptureCollectionPending(item.Owner, item.Generation, Current);
        }
    }

    private bool CaptureCollectionPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_collectionStore is null) return false;
        var changed = false;
        lock (_pickups)
        {
            if (!current()) return false;
            _pickups.RemoveWhere(e => e.Owner != owner || e.Generation != generation);
            foreach (var item in _pickups.ToArray())
            {
                try
                {
                    var kind = item.Gun is null ? CollectionObservation.Pearl : CollectionObservation.Guns;
                    using var lease = _collectionStore.Open(owner, kind);
                    var state = lease.Read();
                    var classes = state.Latest?.Classes ?? [];
                    if (state.Latest is null || item.Gun is not null && !classes.Contains(item.Gun))
                    {
                        var observation = new CollectionObservation(1, item.HandleHash, kind,
                            item.Gun is null ? null : classes.Append(item.Gun).Order(StringComparer.Ordinal).ToArray());
                        if (observation.IsValid)
                        {
                            lease.Save(new(observation, true, state.Backoff), current);
                            Interlocked.Exchange(ref _nextAttempt, 0);
                            changed = true;
                        }
                    }
                    _pickups.Remove(item);
                }
                catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
                {
                    // Retain this pickup for the next tick of this account generation.
                }
            }
        }
        return changed;
    }

    private CollectionAchievementOutbox.Entry ReadCollection(BridgeAccountContext owner, string kind)
    {
        lock (_pickups)
        {
            using var lease = _collectionStore!.Open(owner, kind);
            var state = lease.Read();
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            return _collectionRetries.TryGetValue(kind, out var fallback) &&
                fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextCollectionAttempt(BridgeAccountContext owner)
    {
        if (_collectionStore is null) return null;
        long? next = null;
        foreach (var kind in CollectionKinds)
        {
            try
            {
                if (ReadCollection(owner, kind) is { Pending: true } state)
                    next = Math.Min(next ?? long.MaxValue, state.Backoff?.NextAttemptUtc.UtcTicks ?? 0);
            }
            catch (Exception error) when (CityStorageError(error)) { }
        }
        return next;
    }

    private async Task<AchievementSnapshot> UpdateCollectionAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token,
        Action<AchievementSnapshot> publish, string kind)
    {
        if (_collectionStore is null) return snapshot;
        token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
        CollectionAchievementOutbox.Entry state;
        try { state = ReadCollection(owner, kind); }
        catch (Exception error) when (CityStorageError(error)) { return snapshot; }
        if (!state.Pending || state.Latest is not { } observation ||
            state.Backoff?.NextAttemptUtc > _time.GetUtcNow() && !Expedite(kind, state.Backoff)) return snapshot;
        Retry? retry = null;
        var cleaning = observation.Classes is null && snapshot.EarnedAt.ContainsKey(observation.Id);
        try
        {
            if (!cleaning)
            {
                if (!current()) return snapshot;
                if (observation.Classes is { } classes)
                    observation = _collectionStore.GunsUpload.Pin(owner, observation,
                        old => old.Classes!.All(classes.Contains), current);
                var receipt = await AwaitTransportAsync(
                    _remote.ObserveCollectionAsync(owner, generation, observation, token), token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
                observation.ValidateReceipt(receipt);
                snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
                publish(snapshot);
                cleaning = true;
                if (receipt.NewlyEarned && current())
                    _seriesEarned?.Invoke(generation, observation.Id, 0, receipt.EarnedAt[observation.Id]);
            }
        }
        catch (Exception error) when (current())
        {
            retry = ObservationRetry(error, Math.Min(int.MaxValue - 1, (state.Backoff?.Failures ?? 0) + 1), cleaning);
            TrackNetwork(kind, retry, error, cleaning);
        }
        try
        {
            lock (_pickups)
            {
                if (!current()) return snapshot;
                using var lease = _collectionStore.Open(owner, kind);
                var saved = lease.Read();
                if (!saved.Pending || saved.Latest is not { } latest) return snapshot;
                // New pickups during HTTP must survive acknowledgement of the older set.
                var advanced = latest.Classes is { } guns && !guns.SequenceEqual(observation.Classes ?? []);
                lease.Save(saved with { Pending = advanced || retry is not null, Backoff = retry }, current);
                // An explicit route rejection did not accept the set. The next probe may
                // include new pickups. Ambiguous failures always replay the pinned request.
                if (observation.Classes is not null && (retry is null || retry.Kind == Rejection.MissingEndpoint))
                    _collectionStore.GunsUpload.Clear(owner, current);
                _collectionRetries.Remove(kind);
            }
        }
        catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
        {
            _collectionRetries[kind] = retry ?? ObservationRetry(error, 1, true);
        }
        return snapshot;
    }
}
