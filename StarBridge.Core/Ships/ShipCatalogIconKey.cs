namespace StarBridge.Core.Ships;

/// <summary>Exact local catalog presentation, not server classification or scheduling policy.</summary>
public static class ShipCatalogIconKey
{
    internal static bool IsVehicle(string role, string tags) =>
        tags.Split(',', ';', '|', ' ').Any(p => p.Trim().ToLowerInvariant() is "vehicle" or "ground") ||
        role.Split('/', 2)[0].Trim().ToLowerInvariant() is "ground" or "vehicle";

    public static string? Resolve(string role, string tags, string? size)
    {
        if (size is not ("small" or "medium" or "large" or "capital")) return null;
        // A ground vehicle must never acquire a spacecraft silhouette.
        if (IsVehicle(role, tags) || role.Contains("ground", StringComparison.OrdinalIgnoreCase) ||
            role.Contains("vehicle", StringComparison.OrdinalIgnoreCase)) return null;
        var parts = role.Split('/').Select(p => p.Trim().ToLowerInvariant()).ToArray();
        var category = parts[0] switch
        {
            "combat" => "combat",
            "exploration" => "exploration",
            "industrial" => "industrial",
            "support" => "support",
            "competition" when size != "capital" => "competition",
            "transport" when parts.Skip(1).Any(p => p.Contains("cargo", StringComparison.Ordinal) ||
                                                     p.Contains("freight", StringComparison.Ordinal)) => "logistics",
            _ => null
        };
        return category is null ? null : $"{category}-{size}";
    }
}
