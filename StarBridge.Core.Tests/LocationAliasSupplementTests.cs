using System.IO;
using System.Text;
using System.Text.Json;
using StarBridge.Core.Locations;

internal static class LocationAliasSupplementTests
{
    internal static void Run()
    {
        var root = FindRepositoryRoot();
        var aliases = LocationAliasSupplement.Entries;
        var dataDirectory = Path.Combine(root, "data", "location-names");
        using var supplement = JsonDocument.Parse(File.ReadAllText(Path.Combine(dataDirectory, "location-aliases-unpacked.json")));
        Require(aliases.Count == supplement.RootElement.GetProperty("aliases").GetArrayLength() && aliases.Count > 0,
            "Embedded supplement count differs from the repository file.");

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var alias in aliases)
        {
            Require(alias.Tier is "A" or "B" or "C", $"Invalid tier for {alias.Code}.");
            Require(seen.Add(Normalize(alias.Code)), $"Duplicate supplement code {alias.Code}.");
        }

        // Public source exports can omit the display pack.
        var packPath = Path.Combine(dataDirectory, "location-name-pack.json");
        if (File.Exists(packPath))
            CheckCatalog(packPath, aliases);
        else
            Console.WriteLine("SKIP supplement cross-check against absent location name pack");
        CheckOptionalDesktopCatalog(root, aliases);

        var temporaryRoot = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, $"location-alias-{Guid.NewGuid():N}"));
        try
        {
            Require(!CheckOptionalDesktopCatalog(temporaryRoot.FullName, aliases), "Missing Desktop catalog must be skipped.");
            var path = DesktopCatalogPath(temporaryRoot.FullName);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, """{"entries":[{"canonicalCode":"Synthetic"}],"aliases":[]}""");
            Require(CheckOptionalDesktopCatalog(temporaryRoot.FullName, [new("SyntheticAlias", "Synthetic", "A")]),
                "Present Desktop catalog must be checked.");
        }
        finally
        {
            temporaryRoot.Delete(recursive: true);
        }

        Reject("{invalid", "invalid JSON");
        Reject("""{"schemaVersion":2,"aliases":[]}""", "unsupported schema");
        Reject(Document(Row(new string('x', 257), "Port", "A")), "overlong code");
        Reject(Document(Row("Raw", "Port\n", "A")), "control character");
        Reject(Document(Row("Raw", "Port", "D")), "invalid tier");
        Reject(Document(Row("", "Port", "A")), "empty code");
        Reject(Document(Row("LOC_", "Port", "A")), "bare prefix");
        Reject(Document(Row("LOC_LOC_Raw", "Port", "A")), "doubled prefix");
        Reject(Document(Row("Raw [1]", "Port", "A")), "instance suffix");
        Reject(Document(Row("Raw Code", "Port", "A")), "whitespace in code");
        Reject(Document(Enumerable.Repeat(Row("Raw", "Port", "A"), 2001).ToArray()), "more than 2000 rows");
        Reject(Document(Row("Raw", "Port", "A"), Row("LOC_raw", "Port", "D")), "malformed duplicate");

        var deduplicated = Read(Document(Row("LOC_Raw", "First", "A"), Row("raw", "Second", "B")));
        Require(deduplicated.Count == 1 && deduplicated[0] == new LocationAliasSupplementEntry("LOC_Raw", "First", "A"),
            "Equivalent codes must keep the first row.");
        Require(LocationAliasSupplement.Load(null).Count == 0, "A missing stream must produce an empty supplement.");
    }

    private static string FindRepositoryRoot()
    {
        for (DirectoryInfo? directory = new(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            if (Directory.Exists(Path.Combine(directory.FullName, "data", "location-names")))
                return directory.FullName;
        }

        throw new DirectoryNotFoundException("Repository data/location-names directory was not found.");
    }

    private static string DesktopCatalogPath(string root) =>
        Path.Combine(root, "StarBridge.Desktop", "Data", "starbridge_location_catalog.json");

    private static bool CheckOptionalDesktopCatalog(string root, IReadOnlyList<LocationAliasSupplementEntry> aliases)
    {
        var path = DesktopCatalogPath(root);
        if (!File.Exists(path)) return false;
        CheckCatalog(path, aliases);
        return true;
    }

    private static void CheckCatalog(string path, IReadOnlyList<LocationAliasSupplementEntry> aliases)
    {
        using var catalog = JsonDocument.Parse(File.ReadAllText(path));
        var root = catalog.RootElement;
        var canonical = root.GetProperty("entries").EnumerateArray()
            .Select(entry => entry.GetProperty("canonicalCode").GetString()!)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        var occupied = canonical.Select(Normalize).ToHashSet(StringComparer.OrdinalIgnoreCase);
        if (root.TryGetProperty("aliases", out var catalogAliases))
        {
            foreach (var alias in catalogAliases.EnumerateArray())
            {
                foreach (var field in new[] { "code", "normalizedCode" })
                {
                    if (alias.TryGetProperty(field, out var value) && value.GetString() is { Length: > 0 } code)
                        occupied.Add(Normalize(code));
                }
            }
        }

        foreach (var alias in aliases)
        {
            Require(canonical.Contains(alias.CanonicalCode), $"{Path.GetFileName(path)}: missing canonical target {alias.CanonicalCode} for {alias.Code}.");
            Require(!occupied.Contains(Normalize(alias.Code)), $"{Path.GetFileName(path)}: supplement collision for {alias.Code}.");
        }
    }

    private static string Normalize(string code) =>
        code.StartsWith("LOC_", StringComparison.OrdinalIgnoreCase) ? code[4..] : code;

    private static string Row(string code, string canonicalCode, string tier) =>
        JsonSerializer.Serialize(new { code, canonicalCode, tier });

    private static string Document(params string[] rows) =>
        "{\"schemaVersion\":1,\"aliases\":[" + string.Join(",", rows) + "]}";

    private static IReadOnlyList<LocationAliasSupplementEntry> Read(string json)
    {
        using var stream = new MemoryStream(Encoding.UTF8.GetBytes(json));
        return LocationAliasSupplement.Load(stream);
    }

    private static void Reject(string json, string scenario) =>
        Require(Read(json).Count == 0, $"Expected an empty supplement for {scenario}.");

    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}

