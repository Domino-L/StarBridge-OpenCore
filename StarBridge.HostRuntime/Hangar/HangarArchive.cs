using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Hangar;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>
/// The account copy of the local hangar (user 11-05: "应该默认云端存吧"). Business fields only: saved ships,
/// their notes, nicknames and bookmarks. Never images, image paths or crops, RSI credentials, cookies, raw
/// pages, sharing choices or anyone else's data. The server treats it as opaque, bounded JSON.
/// </summary>
public static class HangarArchive
{
    public const int SchemaVersion = 1;
    /// <summary>Server bound: 2 MiB of UTF-8 JSON.</summary>
    public const int MaximumBytes = 2 * 1024 * 1024;

    public sealed record Ship(
        [property: JsonRequired] string Id, [property: JsonRequired] string PledgeKey,
        [property: JsonRequired] string Title, string? Liner, string? AcquiredText,
        [property: JsonRequired] DateTimeOffset AddedAt,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? RemovedAt = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsFavorite = false,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Nickname = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Notes = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? OfficialName = null);
    // No image scope here: 0.7.3 rejects the whole copy over an unknown field. The account's relay list
    // (/app-api/starbridge/v1/ship-image-scope) is the shared copy of that setting.

    public sealed record Document(
        [property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] bool Partial,
        [property: JsonRequired] IReadOnlyList<Ship> Ships,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] IReadOnlyList<Ship>? FormerShips = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? InventorySavedAt = null);

    // Unknown fields are skipped, not fatal: a copy written by a later version still restores here. (0.7.3
    // rejected the whole copy over one unknown field, so this version writes nothing 0.7.3 does not know.)
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Skip,
        MaxDepth = 8
    };

    public static Document FromSnapshot(LocalHangarSnapshot snapshot) => new(SchemaVersion, snapshot.Partial,
        snapshot.Ships.Select(ToShip).ToArray(), snapshot.FormerShips?.Select(ToShip).ToArray(),
        snapshot.InventorySavedAt ?? snapshot.SavedAt);

    // The official name is not written: 0.7.3 would reject the whole copy, and the next RSI read restores it.
    // Copies that already carry one (0.7.4 builds before this change) still restore it.
    private static Ship ToShip(LocalHangarShip ship) => new(ship.Id, ship.PledgeKey, ship.Title, ship.Liner,
        ship.AcquiredText, ship.AddedAt, ship.RemovedAt, ship.IsFavorite, ship.Nickname, ship.Notes);

    public static byte[] Serialize(Document document) => JsonSerializer.SerializeToUtf8Bytes(document, Json);

    /// <summary>
    /// Fixed diagnostic code written when a copy carries a credential-like field. Later versions must not name a
    /// backup field with any of these parts, or older 0.7.4 copies will reject their backups.
    /// </summary>
    internal const string ForbiddenFieldDiagnostic = "hangar.archive_forbidden_field";
    private static readonly string[] ForbiddenFieldParts = ["cookie", "token", "password", "session", "authorization"];

    /// <summary>Receives <see cref="ForbiddenFieldDiagnostic"/>; never the field name or any value.</summary>
    internal static Action<string> Diagnostic { get; set; } = WriteDiagnostic;

    /// <summary>
    /// Parses the server copy; invalid known fields reject it (no partial restore) and other unknown fields are skipped.
    /// A field whose name looks like sign-in material (cookie, token, password, session, authorization; any case, on
    /// the copy or on a ship) rejects the whole copy: the backup never carries RSI or SCM credentials.
    /// </summary>
    public static Document Parse(JsonElement archive)
    {
        if (archive.ValueKind != JsonValueKind.Object)
            throw new LocalHangarStoreException("hangar.archive_invalid", "The account hangar copy is not usable.");
        if (HasForbiddenField(archive))
        {
            try { Diagnostic(ForbiddenFieldDiagnostic); } catch { /* Diagnostics never change the result. */ }
            throw new LocalHangarStoreException("hangar.archive_invalid", "The account hangar copy is not usable.");
        }
        Document? document;
        try { document = archive.Deserialize<Document>(Json); }
        catch (JsonException error)
        { throw new LocalHangarStoreException("hangar.archive_invalid", "The account hangar copy is not usable.", error); }
        var latest = DateTimeOffset.UtcNow.AddMinutes(10);
        bool BadShip(Ship s) => !HangarScanSession.IsValidOfficialName(s.OfficialName) ||
            s.AddedAt > latest || s.RemovedAt is { } removed && (removed > latest || removed < s.AddedAt);
        if (document is null || document.SchemaVersion != SchemaVersion || document.Ships is null ||
            document.Ships.Any(s => s is null) || document.FormerShips?.Any(s => s is null) == true ||
            document.Ships.Concat(document.FormerShips ?? []).Any(BadShip) || document.InventorySavedAt > latest)
            throw new LocalHangarStoreException("hangar.archive_invalid", "The account hangar copy is not usable.");
        return document;
    }

    // Every field name at every depth: the reader matches names case-insensitively ("Ships" is read as ships),
    // so no list or nested object may carry sign-in material past this check.
    private static bool HasForbiddenField(JsonElement element, int depth = 0) => depth <= 16 && element.ValueKind switch
    {
        JsonValueKind.Object => element.EnumerateObject().Any(property =>
            ForbiddenFieldParts.Any(part => property.Name.Contains(part, StringComparison.OrdinalIgnoreCase)) ||
            HasForbiddenField(property.Value, depth + 1)),
        JsonValueKind.Array => element.EnumerateArray().Any(item => HasForbiddenField(item, depth + 1)),
        _ => false
    };

    private static void WriteDiagnostic(string code)
    {
        var path = Path.Combine(HostDataRoot.CurrentRoot, "hangar-cloud-diagnostics.log");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        if (File.Exists(path) && new FileInfo(path).Length > 64 * 1024) File.Delete(path);
        File.AppendAllText(path, $"{DateTimeOffset.UtcNow:O} {code}{Environment.NewLine}");
    }

    internal static LocalHangarShip ToLocal(Ship ship) => new(ship.Id, ship.PledgeKey, ship.Title, ship.Liner,
        ship.AcquiredText, ship.AddedAt.ToUniversalTime(), RemovedAt: ship.RemovedAt?.ToUniversalTime(), IsFavorite: ship.IsFavorite,
        Nickname: ship.Nickname, Notes: ship.Notes, OfficialName: ship.OfficialName);
}
