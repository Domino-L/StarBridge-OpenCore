using System.Security.Cryptography;
using System.Text.Json;
using System.Text;
using System.Text.Json.Serialization;
using StarBridge.Core.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// Owns only hangar-local-v1 beneath the injected root; never reads or promotes legacy files.
/// Owner dimensions are exact, authenticated Host input. Titles/liners match by Unicode NFC,
/// collapsed whitespace and invariant case; opaque pledge keys never normalize. Full saves
/// replace, partial saves retain every previous instance. Latest-operation retries require
/// identical content and base revision; older base revisions conflict. Limits: Core's total
/// item bound, 16 MiB UTF-8 JSON, depth 16, 1024-character observed fields, 256-character
/// operation IDs and 2048-character owner dimensions. Checksums detect corruption, not a
/// malicious local writer. The caller owns authentication and scan completeness/confirmation.
/// </summary>
public sealed partial class LocalHangarStore
{
    private readonly string _directory;
    private const int MaximumBytes = 16 * 1024 * 1024;
    private const int MaximumShips = HangarScanSession.MaximumTotalItems;
    private static readonly JsonSerializerOptions Json = new()
    {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
        MaxDepth = 16
    };

    public LocalHangarStore(string root) => _directory = Path.Combine(Path.GetFullPath(root), "hangar-local-v1");
    internal Func<BridgeAccountContext, Action<LocalHangarSnapshot?, LocalHangarSnapshot>?>? CaptureRecordsSaved { get; set; }
    internal Action? BeforeReadExtensions { get; set; }

    private Action<LocalHangarSnapshot?, LocalHangarSnapshot>? CaptureRecords(BridgeAccountContext owner)
    {
        try { return CaptureRecordsSaved?.Invoke(owner); }
        catch { return null; }
    }

    /// <summary>The data root this store lives under; siblings such as hangar-cloud-v1 use it.</summary>
    internal string Root => Path.GetDirectoryName(_directory)!;

    private LocalHangarSnapshot ReadCore(BridgeAccountContext owner, bool lockHeld = false, Func<bool>? canCommit = null) => ReadFile(owner, lockHeld, canCommit)?.Snapshot ?? new(0, null, null, Array.Empty<LocalHangarShip>());

    private SavedFile? ReadFile(BridgeAccountContext owner, bool lockHeld = false, Func<bool>? canCommit = null)
    {
        var ownerHash = OwnerHash(owner);
        try
        {
            var path = GetPath(owner);
            if (!CheckDirectory() || !CheckFile(path)) return null;
            var bytes = ReadStorageBytes(path, MaximumBytes);
            const int maximumPairRetries = 3;
            for (var retry = 0; ; retry++)
            {
                var file = ReadPair(bytes, out var mismatched);
                if (lockHeld || !mismatched || retry == maximumPairRetries) return file;
                var latest = ReadStorageBytes(path, MaximumBytes);
                if (bytes.AsSpan().SequenceEqual(latest)) return file;
                bytes = latest;
            }

            SavedFile ReadPair(byte[] mainBytes, out bool mismatched)
            {
                mismatched = false;
                using var document = JsonDocument.Parse(mainBytes, new JsonDocumentOptions { MaxDepth = 16 });
                RejectDuplicateProperties(document.RootElement);
                var envelope = JsonSerializer.Deserialize<Envelope>(mainBytes, Json);
                if (envelope is null || envelope.SchemaVersion != 1 || envelope.OwnerHash != ownerHash ||
                    envelope.Data is null || envelope.Integrity != Integrity(ownerHash, envelope.Data))
                    throw new InvalidDataException("Invalid schema, ownership or integrity.");
                ValidateFile(envelope.Data);
                if (HasInlineExtensions(document.RootElement.GetProperty(nameof(Envelope.Data))))
                    return MigrateInlineExtensions(owner, path, envelope.Data, lockHeld, canCommit);
                if (!lockHeld) BeforeReadExtensions?.Invoke();
                return ReadExtensions(path, ownerHash, envelope.Integrity, envelope.Data, lockHeld, canCommit, out mismatched);
            }

        }
        catch (IOException error) when ((error.HResult & 0xffff) is 32 or 33)
        {
            // Windows sharing/lock contention alone is safe to retry. Invalid
            // data, redirected paths, access denial and other IO stay hard.
            throw new LocalHangarStoreException("hangar.storage_busy", "The local hangar is temporarily in use.", error);
        }
        catch (Exception error) when (IsStorageError(error))
        {
            throw new LocalHangarStoreException("hangar.storage_read_failed", "The local hangar could not be read safely.", error);
        }
    }

    private LocalHangarSnapshot SaveCore(BridgeAccountContext owner, long expectedRevision, string operationId,
        IReadOnlyList<CollectedHangarShip> observations, bool partial, bool confirmEmpty, Func<bool>? canCommit,
        IReadOnlyList<string>? removedShipIds, Action<LocalHangarSnapshot?, LocalHangarSnapshot>? recordSaved)
    {
        _ = OwnerHash(owner);
        if (expectedRevision < 0 || expectedRevision == long.MaxValue || !ValidText(operationId, 256) || observations is null ||
            observations.Count > MaximumShips || observations.Any(s => s is null || !ValidText(s.PledgeKey) ||
                !ValidText(s.Title) || !ValidOptionalText(s.Liner) || !ValidOptionalText(s.AcquiredText) ||
                !HangarScanSession.IsValidOfficialName(s.OfficialName)))
            throw new LocalHangarStoreException("hangar.invalid_request", "Invalid or oversized local hangar save request.");
        observations = observations.ToArray();
        var removals = (removedShipIds ?? []).ToArray();
        if (removals.Length > MaximumShips || removals.Any(id => !Guid.TryParseExact(id, "N", out var guid) || id != guid.ToString("N")) ||
            removals.Distinct(StringComparer.Ordinal).Count() != removals.Length)
            throw new LocalHangarStoreException("hangar.invalid_removal_selection", "Invalid local instance selection.");
        var inventoryHash = Hash(JsonSerializer.SerializeToUtf8Bytes(new { partial, confirmEmpty,
            observations = observations.Select(s => !partial && s.OfficialName is not null
                ? JsonSerializer.Serialize(new { s.PledgeKey, s.Title, s.Liner, s.AcquiredText, s.OfficialName })
                : JsonSerializer.Serialize(new { s.PledgeKey, s.Title, s.Liner, s.AcquiredText }))
                .OrderBy(s => s, StringComparer.Ordinal).ToArray() }));
        // Preserve historical fingerprints when no choice was needed. Choices
        // are a set, independent of UI order, and are part of operation identity.
        var requestHash = removals.Length == 0 ? inventoryHash : Hash(JsonSerializer.SerializeToUtf8Bytes(new {
            inventoryHash, removedShipIds = removals.OrderBy(id => id, StringComparer.Ordinal).ToArray() }));
        // Preflight errors must not even create a new storage directory. Repeat under
        // the OS file lock: another process may have committed since this read.
        _ = Prepare(ReadFile(owner, canCommit: canCommit), expectedRevision, operationId, observations, partial, confirmEmpty, requestHash, removals);
        try
        {
            CheckDirectory();
            Directory.CreateDirectory(_directory);
            var path = GetPath(owner);
            CheckFile(path + ".lock");
            // Keep this file permanently: unlinking a lock can create two lock owners.
            using var writeLock = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            var current = ReadFile(owner, lockHeld: true, canCommit);
            var next = Prepare(current, expectedRevision, operationId, observations, partial, confirmEmpty, requestHash, removals);
            if (ReferenceEquals(next, current))
            {
                CheckCanCommit(canCommit);
                return next.Snapshot;
            }
            WriteFile(path, OwnerHash(owner), next, current, canCommit);
            try { if (recordSaved is not null && canCommit?.Invoke() != false) recordSaved(current?.Snapshot, next.Snapshot); } catch { }
            return next.Snapshot;
        }
        catch (Exception error) when (IsStorageError(error))
        {
            throw new LocalHangarStoreException("hangar.storage_write_failed", "The local hangar could not be saved safely.", error);
        }
    }

    private static SavedFile Prepare(SavedFile? file, long expectedRevision, string operationId,
        IReadOnlyList<CollectedHangarShip> observations, bool partial, bool confirmEmpty, string requestHash, IReadOnlyList<string> removals)
    {
        var current = file?.Snapshot ?? new(0, null, null, Array.Empty<LocalHangarShip>());
        if (current.OperationId == operationId)
        {
            if (file!.ExpectedRevision == expectedRevision && file.RequestHash == requestHash) return file;
            throw new LocalHangarStoreException("hangar.revision_conflict", "The operation ID was already used with a different request.");
        }
        if (current.Revision != expectedRevision)
            throw new LocalHangarStoreException("hangar.revision_conflict", "The hangar changed; read the current snapshot before saving.");
        if (observations.Count == 0 && (partial || !confirmEmpty))
            throw new LocalHangarStoreException("hangar.empty_confirmation_required", "A complete empty hangar requires explicit confirmation.");
        var now = DateTimeOffset.UtcNow;
        if (current.SavedAt > now) now = current.SavedAt.Value;
        var groups = RemovalGroups(current, observations, partial, out _);
        var selected = removals.ToHashSet(StringComparer.Ordinal);
        var candidates = groups.SelectMany(g => g.ShipIds).ToHashSet(StringComparer.Ordinal);
        if (!selected.IsSubsetOf(candidates))
            throw new LocalHangarStoreException("hangar.invalid_removal_selection", "Selection is not part of a reduced duplicate group.");
        if (groups.Any(g => g.ShipIds.Count(selected.Contains) != g.RequiredCount))
            throw new LocalHangarStoreException("hangar.removal_selection_required", "Choose exactly which local instances left each reduced group.");
        var duplicateGroups = current.Ships.GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner))
            .Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet();
        var known = current.Ships.Where(s => !selected.Contains(s.Id)).GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner))
            .ToDictionary(g => g.Key, g => new Queue<LocalHangarShip>(g));
        // An exact, unique pledge instance can return. A same-model purchase
        // under a different pledge remains a different ship.
        var observationCounts = observations.GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner)).ToDictionary(g => g.Key, g => g.Count());
        foreach (var group in (current.FormerShips ?? []).GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner)))
            if (group.Count() == 1 && !known.ContainsKey(group.Key) &&
                observationCounts.GetValueOrDefault(group.Key) == 1)
                known.Add(group.Key, new Queue<LocalHangarShip>(group));
        // Counts establish a local multiset, NOT verified RSI child identities.
        // Keep per-instance metadata attached to its ID; add only excess rows.
        // ItemIndex is intentionally absent from matching and request fingerprints.
        var ships = observations.Select(ship =>
        {
            var key = MatchKey(ship.PledgeKey, ship.Title, ship.Liner);
            if (!known.TryGetValue(key, out var group) || group.Count == 0)
                return new LocalHangarShip(Guid.NewGuid().ToString("N"), ship.PledgeKey, ship.Title, ship.Liner,
                    ship.AcquiredText, now, OfficialName: partial ? null : ship.OfficialName);

            var savedShip = group.Dequeue();
            if (!duplicateGroups.Contains(key))
                savedShip = savedShip with { Title = ship.Title, Liner = ship.Liner, AcquiredText = ship.AcquiredText, RemovedAt = null };
            // A name the page left out for its payload budget is unknown, not removed: keep the saved one.
            return partial ? savedShip : savedShip with {
                OfficialName = ship.OfficialNameOmitted ? savedShip.OfficialName : ship.OfficialName };
        }).ToArray();
        if (partial)
        {
            var observedIds = ships.Select(s => s.Id).ToHashSet(StringComparer.Ordinal);
            ships = ships.Concat(current.Ships.Where(s => !observedIds.Contains(s.Id))).ToArray();
        }
        // History commits atomically with the confirmed inventory. Partial scans
        // retain current instances and cannot establish a removal. Never merge by model.
        var retained = ships.Select(s => s.Id).ToHashSet(StringComparer.Ordinal);
        var former = (current.FormerShips ?? []).Where(s => !retained.Contains(s.Id))
            .Concat(current.Ships.Where(s => !retained.Contains(s.Id)).Select(s => s with { RemovedAt = now })).ToArray();
        var saved = new LocalHangarSnapshot(current.Revision + 1, now, operationId, Array.AsReadOnly(ships), partial,
            former.Length == 0 ? null : Array.AsReadOnly(former), InventorySavedAt: now);
        var pending = file?.PendingImageScopeDeletes;
        if (file is not null && !CatalogImageIds(current).ToHashSet(StringComparer.Ordinal).SetEquals(CatalogImageIds(saved)))
            pending ??= [];
        var data = new SavedFile(saved, expectedRevision, requestHash, pending, file?.ImageScopeIntents, file?.ImageScopeRelayRevision,
            file?.ImageScopeKeys) { ImageScopeIntentKeys = file?.ImageScopeIntentKeys,
                ImageScopeReviewIds = file?.ImageScopeReviewIds };
        if (ships.Length > MaximumShips || former.Length > MaximumShips)
            throw new LocalHangarStoreException("hangar.storage_write_failed", "The merged hangar exceeds the storage limit.");
        return data;
    }

    private void Commit(string path, byte[] bytes, bool replacing, Func<bool>? canCommit)
    {
        var temporary = Path.Combine(_directory, $"{Path.GetFileName(path)}.{Guid.NewGuid():N}.tmp");
        var temporaryCreated = false;
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            {
                temporaryCreated = true;
                stream.Write(bytes);
                stream.Flush(flushToDisk: true);
            }
            CheckDirectory();
            CheckFile(path);
            // The caller supplies a synchronous session/cancellation check. It owns
            // serialization of account transitions; this callback does not authenticate.
            CheckCanCommit(canCommit);
            if (replacing) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        finally
        {
            try { if (temporaryCreated) File.Delete(temporary); }
            catch (Exception error) when (IsStorageError(error)) { /* Never mask the commit result. */ }
        }
    }

    private static void CheckCanCommit(Func<bool>? canCommit)
    {
        if (canCommit is null) return;
        bool allowed;
        try { allowed = canCommit(); }
        catch (Exception error)
        {
            throw new LocalHangarStoreException("hangar.account_changed", "The bound account or operation is no longer current.", error);
        }
        if (!allowed) throw new LocalHangarStoreException("hangar.account_changed", "The bound account or operation is no longer current.");
    }

    private static (string Pledge, string Title, string Liner) MatchKey(string pledge, string title, string? liner) =>
        (pledge, Normalize(title), Normalize(liner ?? ""));

    private static string Normalize(string value) =>
        string.Join(" ", value.Normalize(NormalizationForm.FormC).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)).ToUpperInvariant();

    private static void ValidateFile(SavedFile file)
    {
        var snapshot = file.Snapshot;
        if (snapshot is null || file.ExpectedRevision < 0 || file.ExpectedRevision == long.MaxValue ||
            snapshot.Revision != file.ExpectedRevision + 1 || !IsHash(file.RequestHash) ||
            !ValidText(snapshot.OperationId, 256) || snapshot.SavedAt is null ||
            snapshot.SavedAt < DateTimeOffset.UnixEpoch || snapshot.SavedAt.Value.Offset != TimeSpan.Zero ||
            snapshot.InventorySavedAt is { } inventoryTime && (inventoryTime < DateTimeOffset.UnixEpoch ||
                inventoryTime > snapshot.SavedAt || inventoryTime.Offset != TimeSpan.Zero) ||
            snapshot.Ships is null || snapshot.Ships.Count > MaximumShips ||
            snapshot.FormerShips?.Count > MaximumShips || snapshot.Partial && snapshot.Ships.Count == 0 ||
            file.ImageScopeRelayRevision < 0 ||
            file.ImageScopeKeys is { } keys && (keys.Count > 2 * MaximumShips ||
                keys.Any(pair => !ValidText(pair.Key, 128) || !ValidText(pair.Value, 128))) ||
            file.ImageScopeIntents is { } intents && (intents.Count > 2 * MaximumShips ||
                intents.Any(intent => !ValidText(intent.Key, 128) || intent.Value is not ("own" or LocalHangarShip.CatalogImageScope))))
            throw new InvalidDataException("Invalid saved snapshot.");
        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (var ship in snapshot.Ships.Concat(snapshot.FormerShips ?? []))
        {
            if (ship is null || !Guid.TryParseExact(ship.Id, "N", out var id) || ship.Id != id.ToString("N") ||
                !ids.Add(ship.Id) || !ValidText(ship.PledgeKey) || !ValidText(ship.Title) ||
                !ValidOptionalText(ship.Liner) || !ValidOptionalText(ship.AcquiredText) ||
                ship.ImageScope is not (null or LocalHangarShip.CatalogImageScope) ||
                !ValidPersonalData(ship.Nickname, ship.Notes) || !HangarScanSession.IsValidOfficialName(ship.OfficialName) ||
                ship.CustomImagePath is not null && !ValidText(ship.CustomImagePath, 2048) || !ValidCrop(ship.CustomImageCrop) ||
                ship.RemovedAt is { } removed && (removed < ship.AddedAt || removed > snapshot.SavedAt || removed.Offset != TimeSpan.Zero) ||
                ship.AddedAt < DateTimeOffset.UnixEpoch || ship.AddedAt > snapshot.SavedAt || ship.AddedAt.Offset != TimeSpan.Zero)
                throw new InvalidDataException("Invalid saved ship.");
        }
    }

    private static bool ValidCrop(LocalHangarImageCrop? crop) => crop is null ||
        double.IsFinite(crop.X) && double.IsFinite(crop.Y) && double.IsFinite(crop.Width) && double.IsFinite(crop.Height) &&
        crop.X >= 0 && crop.Y >= 0 && crop.Width > 0 && crop.Height > 0 && crop.X + crop.Width <= 1 && crop.Y + crop.Height <= 1;

    private bool CheckDirectory()
    {
        var chain = new Stack<string>();
        for (var item = new DirectoryInfo(_directory); item is not null; item = item.Parent) chain.Push(item.FullName);
        foreach (var path in chain)
        {
            var attributes = Attributes(path);
            if (attributes is null) return false;
            if ((attributes & FileAttributes.ReparsePoint) != 0 || (attributes & FileAttributes.Directory) == 0)
                throw new IOException("Storage directory must not redirect to another location.");
        }
        return true;
    }

    private static bool CheckFile(string path)
    {
        var attributes = Attributes(path);
        if (attributes is null) return false;
        if ((attributes & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0)
            throw new IOException("Storage file must be a regular file.");
        return true;
    }

    private static FileAttributes? Attributes(string path)
    {
        try { return File.GetAttributes(path); }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
    }

    private static void RejectDuplicateProperties(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw new InvalidDataException("Duplicate JSON property.");
                RejectDuplicateProperties(property.Value);
            }
        }
        else if (value.ValueKind == JsonValueKind.Array)
            foreach (var item in value.EnumerateArray()) RejectDuplicateProperties(item);
    }

    private static bool ValidText(string? text, int maximum = 1024) =>
        !string.IsNullOrWhiteSpace(text) && text.Length <= maximum && ValidCharacters(text);
    private static bool ValidOptionalText(string? text) => text is null || text.Length <= 1024 && ValidCharacters(text);
    private static bool ValidCharacters(string value)
    {
        for (var i = 0; i < value.Length; i++)
        {
            if (char.IsControl(value[i])) return false;
            if (char.IsHighSurrogate(value[i]))
            {
                if (++i == value.Length || !char.IsLowSurrogate(value[i])) return false;
            }
            else if (char.IsLowSurrogate(value[i])) return false;
        }
        return true;
    }
    private static bool IsHash(string? hash) => hash is { Length: 64 } && hash.All(c => c is >= '0' and <= '9' or >= 'A' and <= 'F');
    private static bool IsStorageError(Exception error) => error is IOException or InvalidDataException or UnauthorizedAccessException or
        System.Security.SecurityException or JsonException or ArgumentException or NotSupportedException;
    private static string Integrity(string ownerHash, SavedFile data) =>
        Hash(JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion = 1, OwnerHash = ownerHash, Data = data }, Json));
    private sealed record Envelope([property: JsonRequired] int SchemaVersion, [property: JsonRequired] string OwnerHash,
        [property: JsonRequired] SavedFile Data, [property: JsonRequired] string Integrity);
    private sealed record SavedFile([property: JsonRequired] LocalHangarSnapshot Snapshot,
        [property: JsonRequired] long ExpectedRevision, [property: JsonRequired] string RequestHash,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? PendingImageScopeDeletes = null,
        // Choices made here and not yet confirmed merged into the account's relay list: instance -> "catalog" | "own".
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] Dictionary<string, string>? ImageScopeIntents = null,
        // The relay list revision this computer last merged with in stable-key space (see ImageScopeKeyedWork).
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] long? ImageScopeRelayRevision = null,
        // Catalog-only ships: the stable key each was last merged under. A ship whose key changed since (a new secret,
        // a pledge that gained or lost ships) is offered again under the new key instead of losing its setting.
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] Dictionary<string, string>? ImageScopeKeys = null)
    {
        internal bool InlineExtensions { get; init; }
        internal Dictionary<string, string>? ImageScopeIntentKeys { get; init; }
        internal string[]? ImageScopeReviewIds { get; init; }
    }
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
    private static string OwnerHash(BridgeAccountContext owner)
    {
        if (owner is null || !ValidText(owner.Environment, 2048) || !ValidText(owner.Authority, 2048) || !ValidText(owner.Subject, 2048))
            throw new LocalHangarStoreException("hangar.invalid_request", "A complete authenticated owner is required.");
        // JSON dimensions avoid delimiter collisions. Identity casing is never normalized.
        return Hash(JsonSerializer.SerializeToUtf8Bytes(new[] { owner.Environment, owner.Authority, owner.Subject }));
    }
    private string GetPath(BridgeAccountContext owner) => Path.Combine(_directory, OwnerHash(owner) + ".json");
}
