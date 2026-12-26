using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.EscapeAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private const string ItemsKind = "collection-items";
    private readonly CollectionItemsOutbox? _itemsStore;
    private readonly HashSet<CollectionItemEvidence> _items = [];
    // In-memory fallback for storage failures only. Reset on account change.
    private Retry? _itemsRetry;
    // The names kept earlier are checked against the table once per account generation.
    private (BridgeAccountContext Owner, long Generation)? _itemsChecked;

    /// <summary>True when this item is new for the account and an upload is due.</summary>
    internal bool ObserveCollectionItem(CollectionItemEvidence item)
    {
        bool Current() => !_disposed && _current() == (item.Owner, item.Generation);
        if (_itemsStore is null || !Current()) return false;
        lock (_items)
        {
            if (!Current()) return false;
            _items.Add(item);
            return CaptureItemsPending(item.Owner, item.Generation, Current);
        }
    }

    private bool CaptureItemsPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_itemsStore is null) return false;
        lock (_items)
        {
            if (!current()) return false;
            // Items another account could not store yet wait for that account. They never enter this one.
            var mine = _items.Where(e => e.Owner == owner).ToArray();
            if (mine.Length == 0 && _itemsChecked == (owner, generation)) return false;
            try
            {
                using var names = _itemsStore.OpenNames(owner);
                var kept = names.Read();
                var hash = mine.FirstOrDefault()?.HandleHash ?? kept.HandleHash;
                var seen = kept.Classes.Union(mine.Select(e => e.Item)).ToArray();
                var grown = false;
                if (hash is not null && seen.Length > 0)
                {
                    using var lease = _itemsStore.Open(owner);
                    var state = lease.Read();
                    var held = state.Latest?.Classes ?? [];
                    var classes = held.Union(seen.Select(CollectionItemPolicy.Listed).OfType<string>()).Order(StringComparer.Ordinal).ToArray();
                    grown = classes.Length > held.Length;
                    if (grown)
                    {
                        var live = mine.Select(e => CollectionItemPolicy.Listed(e.Item)).OfType<string>();
                        var caughtUp = state.CaughtUp || classes.Except(held).Except(live).Any();
                        lease.Save(new(new(1, hash, CollectionItemsObservation.Collected, classes), true, state.Backoff, caughtUp), current);
                        Interlocked.Exchange(ref _nextAttempt, 0);
                    }
                    // Saved after the upload set, so a failure in between only repeats the check.
                    var unlisted = new List<string>();
                    var size = 0;
                    foreach (var name in seen.Where(name => CollectionItemPolicy.Listed(name) is null))
                        if ((size += name.Length + 3) <= CollectionItemsOutbox.Names.Capacity) unlisted.Add(name);
                        else break;
                    if (!unlisted.SequenceEqual(kept.Classes)) names.Save(new(hash, [.. unlisted]), current);
                }
                _itemsChecked = (owner, generation);
                _items.RemoveWhere(e => e.Owner == owner);
                return grown;
            }
            catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
            {
                // Keep these pickups for the next tick, also across a new sign-in of the same account.
                return false;
            }
        }
    }

    private CollectionItemsOutbox.Entry ReadItems(BridgeAccountContext owner)
    {
        lock (_items)
        {
            using var lease = _itemsStore!.Open(owner);
            var state = lease.Read();
            // A clock set back must not hold a missing route for longer than the usual five minutes.
            if (state.Backoff is { Kind: Rejection.MissingEndpoint } old && old.NextAttemptUtc > _time.GetUtcNow().AddMinutes(5))
                state = state with { Backoff = null };
            return _itemsRetry is { } fallback &&
                fallback.NextAttemptUtc > (state.Backoff?.NextAttemptUtc ?? DateTimeOffset.MinValue)
                ? state with { Backoff = fallback } : state;
        }
    }

    private long? NextItemsAttempt(BridgeAccountContext owner)
    {
        if (_itemsStore is null) return null;
        try { return ReadItems(owner) is { Pending: true } state ? state.Backoff?.NextAttemptUtc.UtcTicks ?? 0 : null; }
        catch (Exception error) when (CityStorageError(error)) { return null; }
    }

    private async Task<AchievementSnapshot> UpdateItemsAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token, Action<AchievementSnapshot> publish)
    {
        if (_itemsStore is null) return snapshot;
        token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
        CollectionItemsOutbox.Entry state;
        try { state = ReadItems(owner); }
        catch (Exception error) when (CityStorageError(error)) { return snapshot; }
        if (!state.Pending || state.Latest is not { } observation ||
            state.Backoff?.NextAttemptUtc > _time.GetUtcNow() && !Expedite(ItemsKind, state.Backoff)) return snapshot;
        Retry? retry = null;
        try
        {
            // The server keeps a union, so an ambiguous failure may be replayed with a larger set.
            var receipt = await AwaitTransportAsync(
                _remote.ObserveCollectionItemsAsync(owner, generation, observation, token), token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested(); if (!current()) return snapshot;
            receipt.Validate(observation);
            snapshot = snapshot.MergeConfirmed(receipt.Snapshot);
            publish(snapshot);
            // Awards from a corrected table are not live: the next full read queues them as backlog, one at a time and spaced out.
            if (!state.CaughtUp) foreach (var id in receipt.NewlyEarned)
                if (current()) _seriesEarned?.Invoke(generation, id, 0, receipt.EarnedAt[id]);
        }
        catch (Exception error) when (current())
        {
            retry = ObservationRetry(error, Math.Min(int.MaxValue - 1, (state.Backoff?.Failures ?? 0) + 1), false);
            TrackNetwork(ItemsKind, retry, error, false);
        }
        try
        {
            lock (_items)
            {
                if (!current()) return snapshot;
                using var lease = _itemsStore.Open(owner);
                var saved = lease.Read();
                if (!saved.Pending || saved.Latest is not { } latest) return snapshot;
                // An item picked up during the request still has to be sent.
                var advanced = latest.Classes.Length > observation.Classes.Length;
                lease.Save(saved with { Pending = advanced || retry is not null, Backoff = retry, CaughtUp = saved.CaughtUp && (advanced || retry is not null) }, current);
                _itemsRetry = null;
            }
        }
        catch (Exception error) when (CityStorageError(error) || error is OperationCanceledException)
        {
            _itemsRetry = retry ?? ObservationRetry(error, 1, false);
        }
        return snapshot;
    }
}
