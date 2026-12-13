// Frozen 0.7.3 main-file reader and record types (ad795097).
using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar.Rollback073;

internal sealed class Rollback073LocalHangarStore
{
    private readonly string _directory;
    private const int MaximumBytes = 16 * 1024 * 1024;
    private const int MaximumShips = HangarScanSession.MaximumTotalItems;
    private static readonly JsonSerializerOptions Json = new()
    {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
        MaxDepth = 16
    };

    internal Rollback073LocalHangarStore(string root) => _directory = Path.Combine(Path.GetFullPath(root), "hangar-local-v1");

    /// <summary>The data root this store lives under; siblings such as hangar-cloud-v1 use it.</summary>
    internal string Root => Path.GetDirectoryName(_directory)!;


    private SavedFile? ReadFile(BridgeAccountContext owner)
    {
        var ownerHash = OwnerHash(owner);
        try
        {
            if (!CheckDirectory() || !CheckFile(GetPath(owner))) return null;
            using var stream = new FileStream(GetPath(owner), FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (stream.Length is <= 0 or > MaximumBytes) throw new InvalidDataException("Invalid file size.");
            var bytes = new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            if (stream.ReadByte() != -1) throw new InvalidDataException("File length changed.");
            using var document = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 16 });
            RejectDuplicateProperties(document.RootElement);
            var envelope = JsonSerializer.Deserialize<Envelope>(bytes, Json);
            if (envelope is null || envelope.SchemaVersion != 1 || envelope.OwnerHash != ownerHash ||
                envelope.Data is null || envelope.Integrity != Integrity(ownerHash, envelope.Data))
                throw new InvalidDataException("Invalid schema, ownership or integrity.");
            ValidateFile(envelope.Data);
            return envelope.Data;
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


    internal LocalHangarSnapshot Read(BridgeAccountContext owner) =>
        ReadFile(owner)?.Snapshot ?? throw new InvalidOperationException("Expected an existing 0.7.3 hangar.");

    // Test driver: updates inventory using the original serialization and integrity routines.
    internal void ReplaceInventory(BridgeAccountContext owner, IReadOnlyList<LocalHangarShip> ships)
    {
        var path = GetPath(owner);
        using var lease = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        var current = Read(owner);
        var now = DateTimeOffset.UtcNow;
        var snapshot = current with { Ships = ships, Revision = current.Revision + 1, SavedAt = now,
            OperationId = "rollback-inventory", InventorySavedAt = now };
        var data = new SavedFile(snapshot, current.Revision, Hash(JsonSerializer.SerializeToUtf8Bytes(ships, Json)));
        ValidateFile(data);
        var ownerHash = OwnerHash(owner);
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new Envelope(1, ownerHash, data, Integrity(ownerHash, data)), Json);
        var temporary = path + ".rollback.tmp";
        File.WriteAllBytes(temporary, bytes);
        File.Replace(temporary, path, null);
    }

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
            snapshot.FormerShips?.Count > MaximumShips || snapshot.Partial && snapshot.Ships.Count == 0)
            throw new InvalidDataException("Invalid saved snapshot.");
        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (var ship in snapshot.Ships.Concat(snapshot.FormerShips ?? []))
        {
            if (ship is null || !Guid.TryParseExact(ship.Id, "N", out var id) || ship.Id != id.ToString("N") ||
                !ids.Add(ship.Id) || !ValidText(ship.PledgeKey) || !ValidText(ship.Title) ||
                !ValidOptionalText(ship.Liner) || !ValidOptionalText(ship.AcquiredText) ||
                !ValidPersonalData(ship.Nickname, ship.Notes) ||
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
        [property: JsonRequired] long ExpectedRevision, [property: JsonRequired] string RequestHash);
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
    private static string OwnerHash(BridgeAccountContext owner)
    {
        if (owner is null || !ValidText(owner.Environment, 2048) || !ValidText(owner.Authority, 2048) || !ValidText(owner.Subject, 2048))
            throw new LocalHangarStoreException("hangar.invalid_request", "A complete authenticated owner is required.");
        // JSON dimensions avoid delimiter collisions. Identity casing is never normalized.
        return Hash(JsonSerializer.SerializeToUtf8Bytes(new[] { owner.Environment, owner.Authority, owner.Subject }));
    }
    private string GetPath(BridgeAccountContext owner) => Path.Combine(_directory, OwnerHash(owner) + ".json");

    private static bool ValidPersonalData(string? nickname, string? notes) =>
        (nickname is null || nickname.Length <= 2048 && !string.IsNullOrWhiteSpace(nickname) &&
            ValidCharacters(nickname) && StringInfo.ParseCombiningCharacters(nickname).Length <= 64) &&
        (notes is null || notes.Length <= 16000 && !string.IsNullOrWhiteSpace(notes) &&
            ValidCharacters(notes.Replace("\n", "").Replace("\r", "").Replace("\t", "")) &&
            StringInfo.ParseCombiningCharacters(notes).Length <= 2000);
}
public sealed record LocalHangarShip(
    [property: JsonRequired] string Id, [property: JsonRequired] string PledgeKey,
    [property: JsonRequired] string Title, [property: JsonRequired] string? Liner,
    [property: JsonRequired] string? AcquiredText, [property: JsonRequired] DateTimeOffset AddedAt,
    string? CustomImagePath = null, LocalHangarImageCrop? CustomImageCrop = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? RemovedAt = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsFavorite = false,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Nickname = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Notes = null);

/// <summary>Normalized image rectangle; preserved metadata only, never loaded by this store.</summary>
public sealed record LocalHangarImageCrop(
    [property: JsonRequired] double X, [property: JsonRequired] double Y,
    [property: JsonRequired] double Width, [property: JsonRequired] double Height);

public sealed record LocalHangarSnapshot(
    [property: JsonRequired] long Revision, [property: JsonRequired] DateTimeOffset? SavedAt,
    [property: JsonRequired] string? OperationId, [property: JsonRequired] IReadOnlyList<LocalHangarShip> Ships,
    [property: JsonRequired] bool Partial = false,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] IReadOnlyList<LocalHangarShip>? FormerShips = null,
    // Optional and omitted when absent so legacy envelope checksums remain valid.
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? InventorySavedAt = null);

public sealed class LocalHangarStoreException : Exception
{
    public string Code { get; }
    public LocalHangarStoreException(string code, string message, Exception? innerException = null)
        : base(message, innerException) => Code = code;
}
