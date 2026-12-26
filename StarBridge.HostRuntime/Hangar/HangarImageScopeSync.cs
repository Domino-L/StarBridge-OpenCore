using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// Keeps this computer's "只用图鉴图" choices and the account's Hong Kong list in step. Local choices are merged into
/// the Hong Kong list, never sent as a replacement for it, and the merged list is applied back to this computer's
/// ships, so a choice made on another computer shows here too. Runs after local writes and once per account
/// session on the first hangar read; when the list cannot be read the local hangar stays as it is. The relay list
/// holds stable keys (<see cref="ShipKeyMap"/>), so the same ship matches on every computer of the account;
/// without the account's ship key nothing is merged and the choices stay pending.
/// </summary>
internal sealed class HangarImageScopeSync(LocalHangarStore store,
    Func<HangarAccountIdentity?> currentIdentity,
    Func<BridgeAccountContext, CancellationToken, Task<ShipKeySecret>> shipKey,
    Func<BridgeAccountContext, LocalHangarStore.ImageScopeKeyedWork, Action, CancellationToken, Task<LocalHangarStore.ImageScopeRemote>> merge,
    Action<HangarAccountIdentity>? changed = null, Func<BridgeAccountContext, bool>? supported = null)
{
    private readonly SemaphoreSlim _gate = new(1);
    private HangarAccountIdentity? _merged;

    /// <summary>True when nothing is left to merge for <paramref name="account"/>.</summary>
    internal async Task<bool> TrySyncAsync(HangarAccountIdentity account, CancellationToken token)
    {
        bool Current() => currentIdentity() == account && !token.IsCancellationRequested;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        var localChanged = false;
        var wasSupported = supported?.Invoke(account.Account);
        try
        {
            await _gate.WaitAsync(deadline.Token).ConfigureAwait(false);
            try
            {
                var work = store.ReadImageScopeWork(account.Account, Current);
                if (work is null) return true;
                // Local choices pending, never merged under stable keys, or not yet merged in this session.
                if (!work.Dirty && work.RelayRevision is not null && _merged == account) return true;
                void CheckCurrent()
                {
                    deadline.Token.ThrowIfCancellationRequested();
                    if (!Current() || !store.IsImageScopeWorkCurrent(account.Account, work))
                        throw new LocalHangarStoreException("hangar.revision_conflict", "Image scope sync lost its local snapshot.");
                }
                CheckCurrent();
                var secret = await shipKey(account.Account, deadline.Token).ConfigureAwait(false);
                CheckCurrent();
                var map = secret.Map(work.Snapshot);
                var keyed = Keyed(work, map);
                var remote = await merge(account.Account, keyed, CheckCurrent, deadline.Token).ConfigureAwait(false);
                CheckCurrent();
                var mergedLocal = remote.Ids.Select(map.LocalId).OfType<string>().ToArray();
                localChanged = store.ConfirmImageScopeWork(account.Account, work, mergedLocal, remote.Revision,
                    map.LocalToKey, Current, remote.MediaPending
                        ? keyed.DeferredIds.Concat(work.DeleteIds).Distinct(StringComparer.Ordinal).ToArray()
                        : keyed.DeferredIds);
                _merged = account;
                return !remote.MediaPending && keyed.DeferredIds.Length == 0;
            }
            finally { _gate.Release(); }
        }
        // Best effort: any failure (protocol, auth, JSON, network, timeout, a local write in between) leaves the
        // local hangar and its pending work as they are for the next attempt and never fails the local write.
        catch (Exception error) when (error is not (OutOfMemoryException or StackOverflowException))
        { return false; }
        finally
        {
            if (localChanged || (supported is not null && Current() && supported(account.Account) != wasSupported))
                changed?.Invoke(account);
        }
    }

    /// <summary>
    /// Local work in stable-key space. A retired ship's catalog choice still requires media deletion,
    /// and its last published key leaves the relay list. Former ships are never published.
    /// </summary>
    internal static LocalHangarStore.ImageScopeKeyedWork Keyed(LocalHangarStore.ImageScopeWork work, ShipKeyMap map)
    {
        var intents = new Dictionary<string, string>(StringComparer.Ordinal);
        var removes = new List<string>();
        var pendingDeletes = new List<string>(work.DeleteIds);
        var deferred = work.ReviewIds.ToHashSet(StringComparer.Ordinal);

        bool OwnedOrUnclaimed(string id, string local) =>
            (id == local || !map.TryKey(id, out _)) && (map.LocalId(id) is not { } active || active == local);
        bool HasKnownKey(string local) => work.MergedKeys.ContainsKey(local) || work.IntentKeys.ContainsKey(local);
        void AddHistoricalKeys(ICollection<string> ids, string local)
        {
            if (work.MergedKeys.TryGetValue(local, out var merged) && OwnedOrUnclaimed(merged, local)) ids.Add(merged);
            if (work.IntentKeys.TryGetValue(local, out var queued) && OwnedOrUnclaimed(queued, local)) ids.Add(queued);
        }

        foreach (var local in work.DeleteIds)
            if (!map.TryKey(local, out _) && !HasKnownKey(local)) deferred.Add(local);
        foreach (var (local, scope) in work.Intents)
        {
            if (deferred.Contains(local)) continue;
            if (map.TryKey(local, out var key))
            {
                intents[key] = scope;
                if (scope == "own") AddHistoricalKeys(removes, local);
            }
            else
            {
                if (scope == LocalHangarShip.CatalogImageScope)
                {
                    if (!HasKnownKey(local))
                    {
                        deferred.Add(local);
                        continue;
                    }
                    pendingDeletes.Add(local);
                }
                if (OwnedOrUnclaimed(local, local)) removes.Add(local);
                AddHistoricalKeys(removes, local);
            }
        }
        var catalogShips = work.Snapshot.Ships.Where(ship => ship.ImageScope == LocalHangarShip.CatalogImageScope &&
            !deferred.Contains(ship.Id) && map.TryKey(ship.Id, out _)).ToArray();
        var catalog = catalogShips.Select(ship => map.LocalToKey[ship.Id]).ToArray();
        if (work.RelayRevision is null)
            removes.AddRange(work.Snapshot.Ships.Concat(work.Snapshot.FormerShips ?? []).Select(ship => ship.Id)
                .Where(id => !deferred.Contains(id) && OwnedOrUnclaimed(id, id)));
        // A catalog-only ship whose key changed since the last merge (a new secret, a pledge that gained or lost
        // ships) is offered again under its new key and its old key leaves the list: the setting is never lost.
        foreach (var ship in catalogShips)
        {
            var key = map.LocalToKey[ship.Id];
            if (work.MergedKeys.TryGetValue(ship.Id, out var merged) && merged == key) continue;
            if (!intents.ContainsKey(key)) intents[key] = LocalHangarShip.CatalogImageScope;
            if (merged is not null && OwnedOrUnclaimed(merged, ship.Id)) removes.Add(merged);
        }
        var localIds = removes.Distinct(StringComparer.Ordinal).ToArray();
        var deletes = new HashSet<string>(StringComparer.Ordinal);
        foreach (var local in pendingDeletes)
        {
            if (deferred.Contains(local)) continue;
            if (OwnedOrUnclaimed(local, local)) deletes.Add(local);
            if (map.TryKey(local, out var key)) deletes.Add(key);
            AddHistoricalKeys(deletes, local);
        }
        return new(intents, catalog, localIds, deletes.ToArray(), work.RelayRevision, work.Dirty || work.RelayRevision is null)
        {
            DeferredIds = deferred.ToArray()
        };
    }
}
