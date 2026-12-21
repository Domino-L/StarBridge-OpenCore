using System.Globalization;
using System.Text;
using System.Text.Json;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime.Hangar;

namespace StarBridge.HostRuntime.Account;

internal sealed class DailySignShipCatalog
{
    internal sealed record Ship(string Key, string? GameplayTag, int Size);

    // The key table is the client asset the JavaScript generator wrote against Java's ships-vN.json, so the host
    // takes Java's keys as they are instead of re-deriving them with a second case-mapping rule.
    internal static readonly Lazy<DailySignShipCatalog> Bundled = new(() =>
        new(HangarShipNames.Resource("StarBridge.DailySignShips.json"), HangarShipNames.Lookup));

    private readonly Func<string, ShipPresentation> _lookup;
    private readonly Dictionary<string, Ship> _ships = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _byName = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string?> _byLoose = new(StringComparer.Ordinal);
    internal IReadOnlyList<Ship> All { get; }

    internal DailySignShipCatalog(string? keyTable, Func<string, ShipPresentation> lookup)
    {
        _lookup = lookup;
        if (keyTable is not null) Load(keyTable);
        All = _ships.Values.OrderBy(ship => ship.Key, StringComparer.Ordinal).ToArray();
    }

    private void Load(string keyTable)
    {
        using var document = JsonDocument.Parse(keyTable);
        if (!document.RootElement.TryGetProperty("ships", out var rows) || rows.ValueKind != JsonValueKind.Array) return;
        foreach (var row in rows.EnumerateArray())
        {
            if (row.ValueKind != JsonValueKind.Array || row.GetArrayLength() < 3) continue;
            var key = row[0].ValueKind == JsonValueKind.String ? row[0].GetString() : null;
            var names = row[1];
            var english = names.ValueKind == JsonValueKind.Array && names.GetArrayLength() == 3 &&
                names[2].ValueKind == JsonValueKind.String ? names[2].GetString() : null;
            var tag = row[2].ValueKind == JsonValueKind.String ? row[2].GetString() : null;
            if (string.IsNullOrEmpty(key) || string.IsNullOrWhiteSpace(english)) continue;
            // 12-11: only ships already flyable in the game may be today's ride. The ship catalog's 官网状态
            // column decides (可飞 → "flyable"); concept ships and rows without a status stay out of every
            // pool, so an owned concept pledge is never picked from the hangar either.
            var presentation = _lookup(english);
            if (presentation.DeliveryStatus != "flyable") continue;
            if (!_ships.TryAdd(key, new Ship(key, tag, SizeRank(presentation.SizeClass)))) continue;
            _byName.TryAdd(english.Trim(), key);
            // Loose spelling only helps find the row; the key itself always comes from the table.
            if (Loose(english) is { } loose && !_byLoose.TryAdd(loose, key)) _byLoose[loose] = null;
        }
    }

    internal Ship? ForHangarShip(LocalHangarShip ship)
    {
        foreach (var name in new[] { _lookup(ship.Title).EnglishName, ship.Title })
        {
            if (string.IsNullOrWhiteSpace(name)) continue;
            if (_byName.TryGetValue(name.Trim(), out var key) ||
                (Loose(name) is { } loose && _byLoose.TryGetValue(loose, out key) && key is not null))
                return _ships[key!];
        }
        return null;
    }

    // Letters and digits only, lower-cased per character: spacing and punctuation variants of one name.
    private static string? Loose(string name)
    {
        if (name.Length > 256 || name.Any(char.IsControl)) return null;
        var clean = new StringBuilder(name.Length);
        foreach (var rune in name.EnumerateRunes())
            if (Rune.IsLetterOrDigit(rune)) clean.Append(Rune.ToLowerInvariant(rune));
        return clean.Length == 0 ? null : clean.ToString();
    }

    private static string? GameplayTag(string role)
    {
        var parts = role.ToLowerInvariant().Split('/', StringSplitOptions.TrimEntries);
        return parts[0] switch
        {
            "combat" or "transport" or "industrial" or "exploration" or "support" => parts[0],
            "competition" or "ground" when parts.Length > 1 && parts[1] == "racing" => "competition",
            _ => null
        };
    }

    private static int SizeRank(string? size) => size switch
    {
        "small" => 1, "medium" => 2, "large" => 3, "capital" => 4, _ => 0
    };
}

internal sealed class DailySignHangar(DailySignShipCatalog catalog, IReadOnlyList<LocalHangarShip> ships)
{
    private sealed record OwnedShip(DailySignShipCatalog.Ship Ship, string? AcquiredText);
    private readonly OwnedShip[] _owned = ships.Where(ship => ship.RemovedAt is null)
        .Select(ship => (Ship: catalog.ForHangarShip(ship), ship.AcquiredText))
        .Where(row => row.Ship is not null).Select(row => new OwnedShip(row.Ship!, row.AcquiredText)).ToArray();

    internal bool HasLocalHangar => _owned.Length > 0;

    internal string? Select(ulong seed, HashSet<string> gameplayTags)
    {
        var owned = _owned.Select(row => row.Ship).DistinctBy(ship => ship.Key, StringComparer.Ordinal)
            .OrderBy(ship => ship.Key, StringComparer.Ordinal).ToArray();
        IReadOnlyList<DailySignShipCatalog.Ship> pool =
            NextUnit(ref seed) < 0.70 && owned.Length > 0 ? owned : catalog.All;
        if (pool.Count == 0) return null;
        if (NextUnit(ref seed) < 0.40)
        {
            var matching = pool.Where(ship => ship.GameplayTag is { } tag && gameplayTags.Contains(tag)).ToArray();
            if (matching.Length > 0) pool = matching;
        }
        return pool[(int)(NextUnit(ref seed) * pool.Count)].Key;
    }

    internal object Facts(string key, DateOnly beijingDate, DateTimeOffset serverTime)
    {
        var dated = _owned.Select(row => (row.Ship, Date: HangarAcquiredDate.Parse(row.AcquiredText, serverTime)))
            .Where(row => row.Date <= beijingDate).ToArray();
        var acquired = dated.Where(row => row.Ship.Key == key).Select(row => row.Date).Max();
        var owned = _owned.FirstOrDefault(row => row.Ship.Key == key);
        return new
        {
            owned = owned is not null,
            acquiredDate = acquired?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
            daysOwned = acquired is { } date ? beijingDate.DayNumber - date.DayNumber : (int?)null,
            newestOwned = acquired is not null && acquired == dated.Max(row => row.Date),
            largestOwned = owned is { Ship.Size: > 0 } && owned.Ship.Size == _owned.Max(row => row.Ship.Size)
        };
    }

    private static double NextUnit(ref ulong state)
    {
        // SplitMix64, with fixed draw order and an ordinally sorted pool.
        unchecked
        {
            var mixed = state += 0x9E3779B97F4A7C15UL;
            mixed = (mixed ^ (mixed >> 30)) * 0xBF58476D1CE4E5B9UL;
            mixed = (mixed ^ (mixed >> 27)) * 0x94D049BB133111EBUL;
            return ((mixed ^ (mixed >> 31)) >> 11) / 9007199254740992.0;
        }
    }
}
