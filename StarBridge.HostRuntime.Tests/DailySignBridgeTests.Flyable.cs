using System.Text.Json;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;

// 12-11: today's ride may only be a ship that is already flyable in the game. The user drew a Kraken, a
// concept ship. The ship catalog's 官网状态 column (可飞 / 概念) decides; a row without a status stays out.
internal static partial class DailySignBridgeTests
{
    private static Task FlyableOnly()
    {
        var tsv = string.Join('\n',
            "英文飞船名\t中文飞船名\t规格\t定位\t隐藏标签\t官网状态",
            "100i\t起源 100i\t小型\tMulti-role / Starter / Touring\t\t可飞",
            "Kraken\t德雷克 海妖\t旗舰级\tIndustrial / Multi-role / Light Carrier\t\t概念",
            "Mystery\t未知\t小型\tCombat / Light Fighter\t\t");
        var presentation = new ShipPresentationCatalog(null, tsv);
        var catalog = new DailySignShipCatalog(KeyTable(("catalog-100i", "100i", null),
            ("catalog-kraken", "Kraken", "industrial"), ("catalog-mystery", "Mystery", "combat")), presentation.Find);
        Check(catalog.All.Select(ship => ship.Key).SequenceEqual(["catalog-100i"]),
            "only flyable ships enter the catalog; concept and unknown-status rows stay out");
        Check(catalog.ForHangarShip(Owned("Kraken")) is null && catalog.ForHangarShip(Owned("Mystery")) is null,
            "an owned concept pledge does not match a daily-sign ship");

        // Owning a Kraken never makes it today's ride: the owned pool only holds flyable ships.
        var hangar = new DailySignHangar(catalog, [Owned("Kraken"), Owned("100i")]);
        var onlyConcept = new DailySignHangar(catalog, [Owned("Kraken")]);
        for (var seed = 0UL; seed < 2000; seed++)
        {
            var tags = new HashSet<string>(["industrial", "combat"], StringComparer.Ordinal);
            Check(hangar.Select(seed, tags) == "catalog-100i" && onlyConcept.Select(seed, tags) == "catalog-100i",
                "seed " + seed + " never selects a concept or unknown-status ship");
        }
        Check(!onlyConcept.HasLocalHangar, "a hangar of concept pledges counts as no usable local hangar");
        return Task.CompletedTask;
    }

    // The real data: every ship in the generated key table (Java's ships-v1 keys) is in the pool exactly when
    // ship-catalog.tsv marks it 可飞. Marking a ship 概念 in the catalog, or a lookup that stops resolving a
    // flyable ship, turns this red.
    private static Task FlyableRealData()
    {
        var root = HostTestSource.Root;
        string tsv;
        string table;
        try
        {
            tsv = RestrictedSamples.ReadFile(Path.Combine(root, "StarBridge.Desktop", "Data", "ship-catalog.tsv"),
                "ship-catalog.tsv");
            var asset = Path.Combine(root, "StarBridge.Flutter", "assets", "daily-sign", "ships-v1.json");
            table = File.Exists(asset) ? File.ReadAllText(asset) : RestrictedSamples.ReadFile(
                Path.Combine(root, "private-media", "extras", "StarBridge.Flutter", "assets", "daily-sign", "ships-v1.json"),
                "daily-sign ships-v1.json");
        }
        catch (RestrictedSampleAbsentException error)
        {
            error.Report("daily sign flyable ship pool");
            return Task.CompletedTask;
        }

        // Read the status straight from the TSV, independent of the presentation lookup under test.
        var lines = tsv.Split('\n').Select(line => line.TrimEnd('\r')).ToArray();
        var header = lines[0].TrimStart('﻿').Split('\t');
        int english = Array.IndexOf(header, "英文飞船名"), status = Array.IndexOf(header, "官网状态");
        Check(english >= 0 && status >= 0, "ship-catalog.tsv has 英文飞船名 and 官网状态");
        var statusByName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var cells in lines.Skip(1).Where(line => line.Length > 0).Select(line => line.Split('\t')))
            if (cells.Length > Math.Max(english, status)) statusByName.TryAdd(cells[english].Trim(), cells[status].Trim());

        var catalog = new DailySignShipCatalog(table, new ShipPresentationCatalog(null, tsv).Find);
        var pool = catalog.All.Select(ship => ship.Key).ToHashSet(StringComparer.Ordinal);
        using var document = JsonDocument.Parse(table);
        var concept = new List<string>();
        foreach (var row in document.RootElement.GetProperty("ships").EnumerateArray())
        {
            var key = row[0].GetString()!;
            var name = row[1][2].GetString()!;
            Check(statusByName.TryGetValue(name, out var state), key + " has a row in ship-catalog.tsv");
            if (state == "可飞") Check(pool.Contains(key), key + " is flyable and must be in the pool");
            else
            {
                Check(!pool.Contains(key), key + " is " + (state is { Length: > 0 } ? state : "without status") +
                    " and must stay out of the pool");
                concept.Add(key);
            }
        }
        Check(!pool.Contains("catalog-kraken") && !pool.Contains("catalog-krakenprivateer") && concept.Count > 0,
            "the reported Kraken and Kraken Privateer are not in the pool");
        Check(pool.Count > 100, "the flyable pool is not accidentally empty");

        // Production resolves names through the embedded name pack and display catalog: same pool.
        var resources = typeof(DailySignShipCatalog).Assembly.GetManifestResourceNames();
        if (resources.Contains("StarBridge.ShipDisplayCatalog.tsv"))
        {
            var production = new DailySignShipCatalog(table, HangarShipNames.Lookup).All.Select(ship => ship.Key);
            Check(production.ToHashSet(StringComparer.Ordinal).SetEquals(pool),
                "the production name lookup gives the same flyable pool");
        }
        else Console.WriteLine("SKIP daily sign production ship lookup: restricted ship catalog not embedded");
        return Task.CompletedTask;
    }
}
