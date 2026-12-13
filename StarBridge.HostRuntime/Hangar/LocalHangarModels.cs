using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Hangar;

public sealed record LocalHangarShip(
    [property: JsonRequired] string Id, [property: JsonRequired] string PledgeKey,
    [property: JsonRequired] string Title, [property: JsonRequired] string? Liner,
    [property: JsonRequired] string? AcquiredText, [property: JsonRequired] DateTimeOffset AddedAt,
    string? CustomImagePath = null, LocalHangarImageCrop? CustomImageCrop = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? RemovedAt = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsFavorite = false,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Nickname = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Notes = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? OfficialName = null,
    [property: JsonPropertyName("imageScope"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ImageScope = null)
{
    internal const string CatalogImageScope = "catalog";
}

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
