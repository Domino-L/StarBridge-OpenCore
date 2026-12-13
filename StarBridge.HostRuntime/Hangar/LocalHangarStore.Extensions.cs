using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

public sealed partial class LocalHangarStore
{
    private const int MaximumExtensionBytes = 2 * MaximumBytes;
    private static readonly JsonSerializerOptions ExtensionJson = new(JsonSerializerDefaults.Web)
    {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
        PropertyNameCaseInsensitive = false,
        NumberHandling = JsonNumberHandling.Strict,
        MaxDepth = 16
    };

    private sealed record ShipExtension(string? OfficialName, string? ImageScope);
    private sealed record ExtensionVersion([property: JsonRequired] string MainIntegrity,
        Dictionary<string, ShipExtension>? Ships, string[]? PendingImageScopeDeletes,
        Dictionary<string, string>? ImageScopeIntents, long? ImageScopeRelayRevision,
        Dictionary<string, string>? ImageScopeKeys,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] Dictionary<string, string>? ImageScopeIntentKeys = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? ImageScopeReviewIds = null)
    {
        internal bool HasExtensions => Ships is not null || PendingImageScopeDeletes is not null ||
            ImageScopeIntents is not null || ImageScopeRelayRevision is not null || ImageScopeKeys is not null ||
            ImageScopeIntentKeys is not null || ImageScopeReviewIds is not null;
    }

    private sealed record ExtensionData([property: JsonRequired] ExtensionVersion Latest,
        ExtensionVersion? Previous, [property: JsonRequired] bool Committed);
    private sealed record ExtensionEnvelope([property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] string OwnerHash, [property: JsonRequired] ExtensionData Data,
        [property: JsonRequired] string Integrity);

    private static string ExtensionPath(string path) => Path.ChangeExtension(path, ".ext-v1.json");

    // Keep the original serializer, field order and integrity algorithm. The six
    // optional properties are omitted by their existing null-write rules.
    private static SavedFile MainData(SavedFile file)
    {
        static LocalHangarShip Strip(LocalHangarShip ship) => ship with { OfficialName = null, ImageScope = null };
        return new(file.Snapshot with {
            Ships = file.Snapshot.Ships.Select(Strip).ToArray(),
            FormerShips = file.Snapshot.FormerShips?.Select(Strip).ToArray()
        }, file.ExpectedRevision, file.RequestHash);
    }

    private static ExtensionVersion ExtractExtensions(SavedFile file, string mainIntegrity)
    {
        var ships = file.Snapshot.Ships.Concat(file.Snapshot.FormerShips ?? [])
            .Where(ship => ship.OfficialName is not null || ship.ImageScope is not null)
            .ToDictionary(ship => ship.Id, ship => new ShipExtension(ship.OfficialName, ship.ImageScope), StringComparer.Ordinal);
        return new(mainIntegrity, ships.Count == 0 ? null : ships, file.PendingImageScopeDeletes,
            file.ImageScopeIntents, file.ImageScopeRelayRevision, file.ImageScopeKeys,
            file.ImageScopeIntentKeys, file.ImageScopeReviewIds);
    }

    private static bool HasInlineExtensions(JsonElement data)
    {
        if (data.TryGetProperty(nameof(SavedFile.PendingImageScopeDeletes), out _) ||
            data.TryGetProperty(nameof(SavedFile.ImageScopeIntents), out _) ||
            data.TryGetProperty(nameof(SavedFile.ImageScopeRelayRevision), out _) ||
            data.TryGetProperty(nameof(SavedFile.ImageScopeKeys), out _)) return true;

        var snapshot = data.GetProperty(nameof(SavedFile.Snapshot));
        bool HasShipExtensions(string name) => snapshot.TryGetProperty(name, out var ships) &&
            ships.ValueKind == JsonValueKind.Array && ships.EnumerateArray().Any(ship =>
                ship.TryGetProperty(nameof(LocalHangarShip.OfficialName), out _) || ship.TryGetProperty("imageScope", out _));
        return HasShipExtensions(nameof(LocalHangarSnapshot.Ships)) || HasShipExtensions(nameof(LocalHangarSnapshot.FormerShips));
    }

    private SavedFile MigrateInlineExtensions(BridgeAccountContext owner, string path, SavedFile file,
        bool lockHeld, Func<bool>? canCommit)
    {
        try
        {
            if (lockHeld)
            {
                WriteFile(path, OwnerHash(owner), file, file, canCommit, migrating: true);
                return file;
            }

            CheckFile(path + ".lock");
            using var writeLock = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            // A writer could have replaced the file while we were acquiring the lock.
            return ReadFile(owner, lockHeld: true, canCommit) ?? file with { InlineExtensions = true };
        }
        catch (Exception error) when (IsStorageError(error) || error is LocalHangarStoreException)
        {
            // The original inline payload is still readable. Try again on the next read or write.
            return file with { InlineExtensions = true };
        }
    }

    private SavedFile ReadExtensions(string path, string ownerHash, string mainIntegrity, SavedFile main, bool lockHeld,
        Func<bool>? canCommit, out bool mismatched)
    {
        mismatched = false;
        try
        {
            var extensionPath = ExtensionPath(path);
            if (!CheckFile(extensionPath)) return main;
            var bytes = ReadStorageBytes(extensionPath, MaximumExtensionBytes);
            using var document = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 16 });
            RejectDuplicateProperties(document.RootElement);
            var envelope = JsonSerializer.Deserialize<ExtensionEnvelope>(bytes, ExtensionJson);
            if (envelope is not { SchemaVersion: 1, Data.Latest: not null } || envelope.OwnerHash != ownerHash ||
                envelope.Integrity != ExtensionIntegrity(ownerHash, envelope.Data) ||
                !ValidExtensionVersion(envelope.Data.Latest) ||
                envelope.Data.Previous is { } previous && !ValidExtensionVersion(previous)) return main;

            var data = envelope.Data;
            var latestMatches = data.Latest.MainIntegrity == mainIntegrity;
            var previousMatches = data.Previous?.MainIntegrity == mainIntegrity;
            mismatched = !latestMatches && !previousMatches;
            var version = latestMatches || mismatched && data.Committed ? data.Latest : data.Previous;
            var work = version ?? data.Latest;
            var review = work.ImageScopeReviewIds;
            if (mismatched && !data.Committed)
            {
                // The old writer hid which primary version won. Preserve pending work for review
                // without acting on it until a new explicit scope choice for the same ship.
                var deletes = (work.PendingImageScopeDeletes ?? []).Concat(data.Latest.PendingImageScopeDeletes ?? [])
                    .Distinct(StringComparer.Ordinal).ToArray();
                var intents = CombineImageScopeMaps(work.ImageScopeIntents, data.Latest.ImageScopeIntents);
                work = work with {
                    PendingImageScopeDeletes = deletes.Length == 0 ? null : deletes,
                    ImageScopeIntents = intents,
                    ImageScopeIntentKeys = CombineImageScopeMaps(work.ImageScopeIntentKeys, data.Latest.ImageScopeIntentKeys)
                };
                review = (review ?? []).Concat(data.Latest.ImageScopeReviewIds ?? []).Concat(deletes)
                    .Concat(intents?.Keys.AsEnumerable() ?? []).Distinct(StringComparer.Ordinal).ToArray();
            }

            LocalHangarShip Apply(LocalHangarShip ship) =>
                version?.Ships is { } ships && ships.TryGetValue(ship.Id, out var extension)
                    ? ship with { OfficialName = extension.OfficialName, ImageScope = extension.ImageScope }
                    : ship;
            var merged = main with {
                Snapshot = main.Snapshot with {
                    Ships = Array.AsReadOnly(main.Snapshot.Ships.Select(Apply).ToArray()),
                    FormerShips = main.Snapshot.FormerShips is { } former ? Array.AsReadOnly(former.Select(Apply).ToArray()) : null
                },
                PendingImageScopeDeletes = work.PendingImageScopeDeletes,
                ImageScopeIntents = work.ImageScopeIntents,
                ImageScopeRelayRevision = work.ImageScopeRelayRevision,
                ImageScopeKeys = work.ImageScopeKeys,
                ImageScopeIntentKeys = work.ImageScopeIntentKeys,
                ImageScopeReviewIds = review is { Length: > 0 } ? review : null
            };
            ValidateFile(merged);
            if (lockHeld && latestMatches && !data.Committed)
                MarkExtensionsCommitted(extensionPath, ownerHash, data, canCommit);
            return merged;
        }
        catch (Exception error) when (IsStorageError(error) &&
            (!lockHeld || error is InvalidDataException or JsonException or FileNotFoundException))
        {
            // Corrupt extensions cannot make an otherwise valid primary inventory unreadable.
            // A writer must not replace work that it could not read due to a storage failure.
            return main;
        }
    }

    private static Dictionary<string, string>? CombineImageScopeMaps(Dictionary<string, string>? previous, Dictionary<string, string>? latest)
    {
        if (previous is null) return latest;
        if (latest is null || ReferenceEquals(previous, latest)) return previous;
        var kept = new Dictionary<string, string>(previous, StringComparer.Ordinal);
        foreach (var (id, value) in latest) kept.TryAdd(id, value);
        return kept;
    }

    private static byte[] ReadStorageBytes(string path, int limit)
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        if (stream.Length <= 0 || stream.Length > limit) throw new InvalidDataException("Invalid file size.");
        var bytes = new byte[(int)stream.Length];
        stream.ReadExactly(bytes);
        if (stream.ReadByte() != -1) throw new InvalidDataException("File length changed.");
        return bytes;
    }

    private static bool ValidExtensionVersion(ExtensionVersion version) =>
        IsHash(version.MainIntegrity) && (version.PendingImageScopeDeletes?.All(id => ValidText(id, 128)) ?? true) &&
        (version.ImageScopeReviewIds?.All(id => ValidText(id, 128)) ?? true) &&
        (version.ImageScopeIntentKeys is null || version.ImageScopeIntentKeys.Count <= 2 * MaximumShips &&
            version.ImageScopeIntentKeys.All(pair => ValidText(pair.Key, 128) && ValidText(pair.Value, 128))) &&
        (version.Ships is null || version.Ships.Count <= 2 * MaximumShips &&
            version.Ships.All(pair => Guid.TryParseExact(pair.Key, "N", out var id) && pair.Key == id.ToString("N") &&
                pair.Value is not null && HangarScanSession.IsValidOfficialName(pair.Value.OfficialName) &&
                pair.Value.ImageScope is null or LocalHangarShip.CatalogImageScope));

    private static string ExtensionIntegrity(string ownerHash, ExtensionData data) =>
        Hash(JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion = 1, OwnerHash = ownerHash, Data = data }, ExtensionJson));

    // The caller holds the same lock used by 0.7.3. Stage both versions before
    // replacing the primary file so a failure leaves the old version usable.
    private void WriteFile(string path, string ownerHash, SavedFile next, SavedFile? current,
        Func<bool>? canCommit, bool migrating = false)
    {
        var main = MainData(next);
        var integrity = Integrity(ownerHash, main);
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new Envelope(1, ownerHash, main, integrity), Json);
        if (bytes.Length > MaximumBytes) throw new InvalidDataException("Inventory limit exceeded.");

        var latest = ExtractExtensions(next, integrity);
        var previousIntegrity = current is null ? null : Integrity(ownerHash, MainData(current));
        var replaceMain = migrating || current?.InlineExtensions == true || previousIntegrity != integrity;
        var extensionPath = ExtensionPath(path);
        var hasSidecar = CheckFile(extensionPath);
        if (latest.HasExtensions || hasSidecar)
        {
            var previous = replaceMain && !migrating && current is not null
                ? ExtractExtensions(current, previousIntegrity!)
                : null;
            var staged = new ExtensionData(latest, previous, Committed: !replaceMain || migrating);
            WriteExtensions(extensionPath, ownerHash, staged, hasSidecar, canCommit);
            if (!replaceMain) return;
            Commit(path, bytes, current is not null, canCommit);
            if (!staged.Committed) MarkExtensionsCommitted(extensionPath, ownerHash, staged, null);
        }
        else if (replaceMain)
        {
            Commit(path, bytes, current is not null, canCommit);
        }
    }

    private void MarkExtensionsCommitted(string path, string ownerHash, ExtensionData data, Func<bool>? canCommit)
    {
        try { WriteExtensions(path, ownerHash, data with { Committed = true }, true, canCommit); }
        catch (Exception error) when (IsStorageError(error) || error is LocalHangarStoreException)
        {
            System.Diagnostics.Trace.TraceWarning("Could not mark the hangar extension commit; a later locked write can retry.");
        }
    }

    private void WriteExtensions(string path, string ownerHash, ExtensionData data, bool replacing, Func<bool>? canCommit)
    {
        var document = new ExtensionEnvelope(1, ownerHash, data, ExtensionIntegrity(ownerHash, data));
        var bytes = JsonSerializer.SerializeToUtf8Bytes(document, ExtensionJson);
        if (bytes.Length > MaximumExtensionBytes) throw new InvalidDataException("Inventory extension limit exceeded.");
        Commit(path, bytes, replacing, canCommit);
    }
}
