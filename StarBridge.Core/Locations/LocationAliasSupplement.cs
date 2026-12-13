using System.IO;
using System.Text.Json;

namespace StarBridge.Core.Locations;

public sealed record LocationAliasSupplementEntry(string Code, string CanonicalCode, string Tier);

public static class LocationAliasSupplement
{
    public static IReadOnlyList<LocationAliasSupplementEntry> Entries { get; } = LoadEmbedded();

    private static IReadOnlyList<LocationAliasSupplementEntry> LoadEmbedded()
    {
        using var stream = typeof(LocationAliasSupplement).Assembly
            .GetManifestResourceStream("StarBridge.LocationAliasSupplement.json");
        return Load(stream);
    }

    internal static IReadOnlyList<LocationAliasSupplementEntry> Load(Stream? stream)
    {
        if (stream is null) return [];

        try
        {
            using var document = JsonDocument.Parse(stream);
            var root = document.RootElement;
            if (root.GetProperty("schemaVersion").GetInt32() != 1) return [];

            var aliases = root.GetProperty("aliases");
            if (aliases.GetArrayLength() > 2000) return [];

            var entries = new List<LocationAliasSupplementEntry>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var alias in aliases.EnumerateArray())
            {
                var code = alias.GetProperty("code").GetString();
                var canonical = alias.GetProperty("canonicalCode").GetString();
                var tier = alias.GetProperty("tier").GetString();
                if (!IsValid(code) || !IsValid(canonical) || tier is not ("A" or "B" or "C"))
                    return [];

                // Base codes only: no instance suffix, no bare prefix.
                var key = code!.StartsWith("LOC_", StringComparison.OrdinalIgnoreCase) ? code[4..] : code;
                if (key.Length == 0 || key.StartsWith("LOC_", StringComparison.OrdinalIgnoreCase) ||
                    code.Any(char.IsWhiteSpace) || code.Contains('[') || code.Contains(']'))
                    return [];
                if (seen.Add(key))
                    entries.Add(new(code, canonical!, tier));
            }

            return entries.AsReadOnly();
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or
                                      KeyNotFoundException or FormatException or IOException or ArgumentException
                                      or NotSupportedException)
        {
            return [];
        }
    }

    private static bool IsValid(string? value) =>
        value is { Length: > 0 and <= 256 } && !string.IsNullOrWhiteSpace(value) && !value.Any(char.IsControl);
}

