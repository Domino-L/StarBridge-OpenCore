using System.Text.Json;

namespace StarBridge.HostRuntime.Ships;

/// <summary>One vehicle key in either SCM spelling: "ANVL_Carrack" or "Ship.anvl-carrack".</summary>
internal static class ScmShipKey
{
    private const string Family = "Ship.";

    // Only the known family prefix is dropped; every other word of the key still counts,
    // so an edition or an unknown family never becomes the plain model.
    internal static string? Bare(string? key) =>
        key?.StartsWith(Family, StringComparison.OrdinalIgnoreCase) == true ? key[Family.Length..] : key;

    internal static bool Same(string? left, string? right) =>
        Letters(left) is { Length: > 0 } key && key == Letters(right);

    /// <summary>The key a detail reply names. The old reply used keyWord, the new one pgSourceKey.</summary>
    internal static string? OfDetail(JsonElement item)
    {
        var old = Identity(item, "keyWord");
        var current = Identity(item, "pgSourceKey");
        if (old is not null && current is not null && !Same(old, current))
            throw new JsonException("The detail names two vehicles.");
        return old ?? current;
    }

    /// <summary>A fact that says which ship this is: absent is null, unreadable is refused, never taken as absent.</summary>
    internal static string? Identity(JsonElement item, string path) => ShipSpecificationProjection.At(item, path) switch
    {
        { ValueKind: JsonValueKind.Undefined or JsonValueKind.Null } => null,
        { ValueKind: JsonValueKind.String } value when value.GetString() is { } text &&
            (text.Length > 240 || text.Any(char.IsControl)) =>
            throw new JsonException("Unreadable vehicle identity."),
        _ => ShipSpecificationProjection.Text(item, path) ?? throw new JsonException("Unreadable vehicle identity.")
    };

    private static string Letters(string? key) =>
        string.Concat((Bare(key) ?? "").Where(char.IsLetterOrDigit)).ToUpperInvariant();
}
