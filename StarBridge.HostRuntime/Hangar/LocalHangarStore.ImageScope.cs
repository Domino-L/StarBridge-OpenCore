using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

public sealed partial class LocalHangarStore
{
    internal LocalHangarSnapshot SetImageScope(BridgeAccountContext owner, long expectedRevision, string operationId,
        string shipId, string scope, Func<bool> canCommit, Func<LocalHangarSnapshot, string?>? scopeKey = null)
    {
        if (scope is not ("own" or LocalHangarShip.CatalogImageScope))
            throw new LocalHangarStoreException("hangar.invalid_request", "Invalid ship image scope.");
        var imageScope = scope == "own" ? null : scope;
        var requestHash = Hash(JsonSerializer.SerializeToUtf8Bytes(new { kind = "image-scope-v1", shipId, imageScope }));
        return SaveInstanceSettings(owner, expectedRevision, operationId, shipId, requestHash,
            ship => ship with { ImageScope = imageScope }, canCommit, "hangar.invalid_request", scope, scopeKey);
    }

    /// <summary>Catalog-only instances among current and former ships.</summary>
    internal static string[] CatalogImageIds(LocalHangarSnapshot snapshot) => snapshot.Ships.Concat(snapshot.FormerShips ?? [])
        .Where(ship => ship.ImageScope == LocalHangarShip.CatalogImageScope).Select(ship => ship.Id).ToArray();

    /// <summary>
    /// One account's image scope work. The relay list is shared by every computer of the account, so this computer
    /// never sends its own list as the whole truth: it applies only the choices made here and not yet confirmed
    /// (<see cref="Intents"/>: instance -> "catalog" | "own"). Applying them again is harmless, so a merge the relay
    /// took but this computer could not confirm (lost reply, failed delete, a local write in between) is simply
    /// applied again next time, and a later choice for the same ship replaces the earlier one.
    /// </summary>
    /// <remarks>
    /// Local IDs throughout; the sync turns them into published stable keys (<see cref="ShipKeyMap"/>).
    /// <see cref="RelayRevision"/> is the relay list revision this computer last merged with (null: never in
    /// stable-key space).
    /// </remarks>
    internal sealed record ImageScopeWork(BridgeAccountContext Storage, long Revision, IReadOnlyDictionary<string, string> Intents,
        string[] DeleteIds, bool Dirty, LocalHangarSnapshot Snapshot, long? RelayRevision,
        IReadOnlyDictionary<string, string> MergedKeys)
    {
        internal IReadOnlyDictionary<string, string> IntentKeys { get; init; } = new Dictionary<string, string>(StringComparer.Ordinal);
        internal string[] ReviewIds { get; init; } = [];
    }

    /// <summary>
    /// <see cref="ImageScopeWork"/> in published-key space. The relay list gets this computer's unconfirmed choices.
    /// When this computer never merged in key space, or the relay list went back in revision (its data was lost, for
    /// example by a rollback), every ship marked here is offered again instead of taking the shorter list: a lost
    /// list never clears choices on this computer.
    /// </summary>
    internal sealed record ImageScopeKeyedWork(IReadOnlyDictionary<string, string> Intents, string[] CatalogKeys,
        string[] RemoveIds, string[] DeleteInstanceIds, long? RelayRevision, bool Dirty)
    {
        internal string[] DeferredIds { get; init; } = [];

        internal string[] Merge(IEnumerable<string> remote, long remoteRevision)
        {
            var reset = RelayRevision is null || remoteRevision < RelayRevision;
            var removes = Intents.Where(intent => intent.Value == "own").Select(intent => intent.Key).Concat(RemoveIds)
                .ToHashSet(StringComparer.Ordinal);
            var adds = Intents.Where(intent => intent.Value == LocalHangarShip.CatalogImageScope).Select(intent => intent.Key)
                .Concat(reset ? CatalogKeys : []).Where(id => !removes.Contains(id)).Order(StringComparer.Ordinal);
            return remote.Where(id => !removes.Contains(id)).Concat(adds).Distinct(StringComparer.Ordinal).ToArray();
        }
    }

    /// <summary>The relay list after a merge: its revision and instance IDs.</summary>
    internal sealed record ImageScopeRemote(long Revision, string[] Ids, bool MediaPending = false);

    /// <summary>Null when no hangar is saved. <see cref="ImageScopeWork.Dirty"/>: local choices still to merge.</summary>
    internal ImageScopeWork? ReadImageScopeWork(BridgeAccountContext owner, Func<bool> canCommit)
    {
        var storage = StorageOwner(owner);
        var file = ReadFile(storage, canCommit: () => canCommit() && StorageOwner(owner) == storage);
        CheckCanCommit(() => canCommit() && StorageOwner(owner) == storage);
        if (file is null) return null;
        return new ImageScopeWork(storage, file.Snapshot.Revision,
            file.ImageScopeIntents ?? new Dictionary<string, string>(StringComparer.Ordinal),
            file.PendingImageScopeDeletes ?? [], file.PendingImageScopeDeletes is not null ||
                file.ImageScopeIntents is { Count: > 0 },
            file.Snapshot, file.ImageScopeRelayRevision,
            file.ImageScopeKeys ?? new Dictionary<string, string>(StringComparer.Ordinal))
        {
            IntentKeys = file.ImageScopeIntentKeys ?? new Dictionary<string, string>(StringComparer.Ordinal),
            ReviewIds = file.ImageScopeReviewIds ?? []
        };
    }

    internal bool IsImageScopeWorkCurrent(BridgeAccountContext owner, ImageScopeWork work) =>
        StorageOwner(owner) == work.Storage &&
        MatchesImageScopeWork(ReadFile(work.Storage, canCommit: () => StorageOwner(owner) == work.Storage), work);

    private static bool MatchesImageScopeWork(SavedFile? file, ImageScopeWork work) =>
        file is not null && file.Snapshot.Revision == work.Revision && file.Snapshot.OperationId == work.Snapshot.OperationId &&
        file.ImageScopeRelayRevision == work.RelayRevision &&
        (file.PendingImageScopeDeletes ?? []).SequenceEqual(work.DeleteIds) &&
        SameKeys(file.ImageScopeIntents, work.Intents) && SameKeys(file.ImageScopeKeys, work.MergedKeys) &&
        SameKeys(file.ImageScopeIntentKeys, work.IntentKeys) && (file.ImageScopeReviewIds ?? []).SequenceEqual(work.ReviewIds);

    /// <summary>
    /// Records a finished merge: this computer's ships take the merged list (so a choice made on another computer
    /// shows here too) and the confirmed choices and deletes are cleared. Returns true when a ship's setting
    /// changed here; that write is a new local revision. Fails with a revision conflict when the hangar changed
    /// since <paramref name="work"/> was read; the choices stay and the next attempt applies them again.
    /// </summary>
    internal bool ConfirmImageScopeWork(BridgeAccountContext owner, ImageScopeWork work, IReadOnlyCollection<string> merged,
        long relayRevision, IReadOnlyDictionary<string, string> keyOf, Func<bool> canCommit,
        IReadOnlyCollection<string>? deferredIds = null)
    {
        bool Current() => canCommit() && StorageOwner(owner) == work.Storage;
        try
        {
            CheckDirectory();
            var path = GetPath(work.Storage);
            CheckFile(path + ".lock");
            using var writeLock = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            var file = ReadFile(work.Storage, lockHeld: true, Current);
            if (file is null || !MatchesImageScopeWork(file, work))
                throw new LocalHangarStoreException("hangar.revision_conflict", "Local hangar changed.");
            CheckCanCommit(Current);
            var wanted = merged.ToHashSet(StringComparer.Ordinal);
            var deferred = deferredIds is null ? new HashSet<string>(StringComparer.Ordinal) : deferredIds.ToHashSet(StringComparer.Ordinal);
            var changed = false;
            LocalHangarShip Apply(LocalHangarShip ship)
            {
                if (deferred.Contains(ship.Id)) return ship;
                var scope = wanted.Contains(ship.Id) ? LocalHangarShip.CatalogImageScope : null;
                if (ship.ImageScope == scope) return ship;
                changed = true;
                return ship with { ImageScope = scope };
            }
            // Former ships are never published and have no stable key: they keep their last setting.
            var snapshot = file.Snapshot;
            var ships = snapshot.Ships.Select(Apply).ToArray();
            var former = snapshot.FormerShips?.ToArray();
            var mergedKeys = ships.Where(ship => ship.ImageScope == LocalHangarShip.CatalogImageScope && keyOf.ContainsKey(ship.Id))
                .ToDictionary(ship => ship.Id, ship => keyOf[ship.Id], StringComparer.Ordinal);
            // A read-only merge for an unused setting needs no disk write.
            var untouched = !changed && file.PendingImageScopeDeletes is null && file.ImageScopeIntents is null &&
                file.ImageScopeRelayRevision is null && file.ImageScopeKeys is null && merged.Count == 0 && mergedKeys.Count == 0;
            if (untouched) return false;
            foreach (var id in deferred)
            {
                if (work.MergedKeys.TryGetValue(id, out var key)) mergedKeys[id] = key;
                else mergedKeys.Remove(id);
            }
            var pending = work.DeleteIds.Where(deferred.Contains).ToArray();
            var intents = work.Intents.Where(pair => deferred.Contains(pair.Key))
                .ToDictionary(pair => pair.Key, pair => pair.Value, StringComparer.Ordinal);
            var intentKeys = work.IntentKeys.Where(pair => deferred.Contains(pair.Key))
                .ToDictionary(pair => pair.Key, pair => pair.Value, StringComparer.Ordinal);
            var next = file with {
                PendingImageScopeDeletes = pending.Length == 0 ? null : pending,
                ImageScopeIntents = intents.Count == 0 ? null : intents,
                ImageScopeIntentKeys = intentKeys.Count == 0 ? null : intentKeys,
                ImageScopeRelayRevision = relayRevision,
                ImageScopeKeys = mergedKeys.Count == 0 ? null : mergedKeys
            };
            if (changed)
            {
                var now = DateTimeOffset.UtcNow;
                if (snapshot.SavedAt > now) now = snapshot.SavedAt.Value;
                var operationId = Guid.NewGuid().ToString("N");
                next = next with {
                    Snapshot = snapshot with { Revision = snapshot.Revision + 1, OperationId = operationId, SavedAt = now,
                        InventorySavedAt = snapshot.InventorySavedAt ?? snapshot.SavedAt, Ships = ships, FormerShips = former },
                    ExpectedRevision = snapshot.Revision,
                    RequestHash = Hash(JsonSerializer.SerializeToUtf8Bytes(new { kind = "image-scope-merge-v1", operationId }))
                };
            }
            else if (file.ImageScopeRelayRevision == relayRevision &&
                     (file.PendingImageScopeDeletes is null ? next.PendingImageScopeDeletes is null :
                         next.PendingImageScopeDeletes is not null && file.PendingImageScopeDeletes.SequenceEqual(next.PendingImageScopeDeletes)) &&
                     SameKeys(file.ImageScopeIntents, next.ImageScopeIntents) &&
                     SameKeys(file.ImageScopeIntentKeys, next.ImageScopeIntentKeys) && SameKeys(file.ImageScopeKeys, next.ImageScopeKeys))
                return false;
            ValidateFile(next);
            WriteFile(path, OwnerHash(work.Storage), next, file, Current);
            return changed;
        }
        catch (Exception error) when (IsStorageError(error))
        { throw new LocalHangarStoreException("hangar.storage_write_failed", "The image scope sync could not be recorded.", error); }
    }

    private static bool SameKeys(Dictionary<string, string>? a, IReadOnlyDictionary<string, string>? b) =>
        (a?.Count ?? 0) == (b?.Count ?? 0) && (a ?? []).All(pair => b is not null && b.TryGetValue(pair.Key, out var key) && key == pair.Value);
}
