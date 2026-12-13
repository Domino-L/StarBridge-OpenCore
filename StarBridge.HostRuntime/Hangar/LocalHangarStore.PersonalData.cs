using System.Globalization;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

public sealed partial class LocalHangarStore
{
    // These fields belong only to this local instance. Catalog matching and
    // community publication must continue to use Title, never Nickname/Notes.
    public LocalHangarSnapshot SavePersonalData(BridgeAccountContext owner, long expectedRevision,
        string operationId, string shipId, string? nickname, string? notes, Func<bool>? canCommit = null)
    {
        nickname = string.IsNullOrWhiteSpace(nickname) ? null : nickname.Trim();
        notes = string.IsNullOrWhiteSpace(notes) ? null : notes.Replace("\r\n", "\n").Replace('\r', '\n').Trim();
        if (!ValidPersonalData(nickname, notes))
            throw new LocalHangarStoreException("hangar.invalid_personal_data", "Invalid local ship details.");
        var requestHash = Hash(JsonSerializer.SerializeToUtf8Bytes(new { kind = "personal-data-v1", shipId, nickname, notes }));
        return SaveInstanceSettings(owner, expectedRevision, operationId, shipId, requestHash,
            ship => ship with { Nickname = nickname, Notes = notes }, canCommit, "hangar.invalid_personal_data");
    }

    private LocalHangarSnapshot SaveInstanceSettings(BridgeAccountContext owner, long expectedRevision,
        string operationId, string shipId, string requestHash, Func<LocalHangarShip, LocalHangarShip> update,
        Func<bool>? canCommit, string invalidRequestCode, string? scopeChange = null, Func<LocalHangarSnapshot, string?>? scopeKey = null)
    {
        var storage = StorageOwner(owner);
        bool Current() => (canCommit?.Invoke() ?? true) && StorageOwner(owner) == storage;
        if (expectedRevision < 0 || expectedRevision == long.MaxValue || !ValidText(operationId, 256) || !ValidText(shipId, 128))
            throw new LocalHangarStoreException(invalidRequestCode, "Invalid local ship details.");
        _ = Prepare(ReadFile(storage, canCommit: Current));
        try
        {
            CheckDirectory();
            var path = GetPath(storage);
            CheckFile(path + ".lock");
            using var writeLock = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            var current = ReadFile(storage, lockHeld: true, Current);
            var next = Prepare(current, captureKey: true);
            CheckCanCommit(Current);
            if (ReferenceEquals(current, next)) return next.Snapshot;
            WriteFile(path, OwnerHash(storage), next, current, Current);
            return next.Snapshot;
        }
        catch (Exception error) when (IsStorageError(error))
        { throw new LocalHangarStoreException("hangar.storage_write_failed", "The local ship details could not be saved safely.", error); }

        SavedFile Prepare(SavedFile? current, bool captureKey = false)
        {
            if (current is null) throw new LocalHangarStoreException("hangar.ship_unavailable", "Ship unavailable.");
            if (current.Snapshot.OperationId == operationId)
            {
                if (current.ExpectedRevision == expectedRevision && current.RequestHash == requestHash) return current;
                throw new LocalHangarStoreException("hangar.revision_conflict", "Operation already used.");
            }
            if (current.Snapshot.Revision != expectedRevision)
                throw new LocalHangarStoreException("hangar.revision_conflict", "Inventory changed.");
            var matches = current.Snapshot.Ships.Concat(current.Snapshot.FormerShips ?? []).Where(s => s.Id == shipId).Take(2).ToArray();
            if (matches.Length != 1)
                throw new LocalHangarStoreException("hangar.ship_unavailable", "Ship unavailable.");
            var now = DateTimeOffset.UtcNow;
            if (current.Snapshot.SavedAt > now) now = current.Snapshot.SavedAt.Value;
            var pending = current.PendingImageScopeDeletes;
            var intents = current.ImageScopeIntents;
            var intentKeys = current.ImageScopeIntentKeys;
            var review = current.ImageScopeReviewIds;
            if (scopeChange is "own" or LocalHangarShip.CatalogImageScope)
            {
                // The latest choice for this ship wins; it is merged into the relay list until confirmed.
                pending = scopeChange == "own"
                    ? (pending ?? []).Where(id => id != shipId).ToArray()
                    : [.. (pending ?? []).Where(id => id != shipId), shipId];
                intents = new Dictionary<string, string>(intents ?? [], StringComparer.Ordinal) { [shipId] = scopeChange };
                if (captureKey && scopeKey?.Invoke(current.Snapshot) is { } key)
                    intentKeys = new Dictionary<string, string>(intentKeys ?? [], StringComparer.Ordinal) { [shipId] = key };
                review = review?.Where(id => id != shipId).ToArray();
            }
            return new(current.Snapshot with {
                Revision = expectedRevision + 1, OperationId = operationId, SavedAt = now,
                InventorySavedAt = current.Snapshot.InventorySavedAt ?? current.Snapshot.SavedAt,
                Ships = current.Snapshot.Ships.Select(Update).ToArray(),
                FormerShips = current.Snapshot.FormerShips?.Select(Update).ToArray()
            }, expectedRevision, requestHash, pending, intents, current.ImageScopeRelayRevision, current.ImageScopeKeys) {
                ImageScopeIntentKeys = intentKeys, ImageScopeReviewIds = review is { Length: > 0 } ? review : null };
        }
        LocalHangarShip Update(LocalHangarShip ship) => ship.Id == shipId ? update(ship) : ship;
    }

    private static bool ValidPersonalData(string? nickname, string? notes) =>
        (nickname is null || nickname.Length <= 2048 && !string.IsNullOrWhiteSpace(nickname) &&
            ValidCharacters(nickname) && StringInfo.ParseCombiningCharacters(nickname).Length <= 64) &&
        (notes is null || notes.Length <= 16000 && !string.IsNullOrWhiteSpace(notes) &&
            ValidCharacters(notes.Replace("\n", "").Replace("\r", "").Replace("\t", "")) &&
            StringInfo.ParseCombiningCharacters(notes).Length <= 2000);
}
