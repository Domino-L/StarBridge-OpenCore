using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    internal void HangarSaved(BridgeAccountContext owner, LocalHangarSnapshot? before, LocalHangarSnapshot after,
        Func<bool>? current = null) =>
        Observe(owner, entry =>
        {
            if (before is not null) InferHangar(entry, before);
            var old = (before?.Ships ?? []).ToDictionary(ship => ship.Id, StringComparer.Ordinal);
            var next = after.Ships.ToDictionary(ship => ship.Id, StringComparer.Ordinal);
            entry.Data.Hangar.Add(HangarRow(Today, after.Ships, "recorded",
                next.Values.Where(ship => !old.ContainsKey(ship.Id)),
                old.Values.Where(ship => !next.ContainsKey(ship.Id))));
            Changed(entry);
            if (_withInventory is not null) Ignore(() => RefreshGameplay(entry, after));
        }, current);

    internal void HangarRead(BridgeAccountContext owner, LocalHangarSnapshot snapshot, Func<bool>? current = null) =>
        Observe(owner, entry =>
        {
            InferHangar(entry, snapshot);
            if (_withInventory is not null) Ignore(() => RefreshGameplay(entry));
        }, current);

    private void InferHangar(Entry entry, LocalHangarSnapshot snapshot)
    {
        if (entry.Data.Hangar.Count != 0 || snapshot.Revision == 0) return;
        var zone = _time.LocalTimeZone;
        DateOnly Added(LocalHangarShip ship) => HangarAcquiredDate.Parse(ship.AcquiredText) ?? Date(ship.AddedAt, zone);
        var changes = snapshot.Ships.Concat(snapshot.FormerShips ?? []).SelectMany(ship =>
            ship.RemovedAt is { } removed
                ? new[] { (Date: Added(ship), Ship: ship, Added: true), (Date: Date(removed, zone), Ship: ship, Added: false) }
                : [(Date: Added(ship), Ship: ship, Added: true)]);
        var inventory = new Dictionary<string, LocalHangarShip>(StringComparer.Ordinal);
        foreach (var day in changes.OrderBy(change => change.Date).GroupBy(change => change.Date))
        {
            var added = day.Where(change => change.Added).Select(change => change.Ship).ToArray();
            var removed = day.Where(change => !change.Added).Select(change => change.Ship).ToArray();
            foreach (var ship in added) inventory[ship.Id] = ship;
            foreach (var ship in removed) inventory.Remove(ship.Id);
            entry.Data.Hangar.Add(HangarRow(day.Key, inventory.Values, "inferred", added, removed));
        }
        if (entry.Data.Hangar.Count == 0) entry.Data.Hangar.Add(HangarRow(Today, [], "inferred", [], []));
        Changed(entry);
    }

    private static HangarRecord HangarRow(DateOnly date, IEnumerable<LocalHangarShip> inventory, string basis,
        IEnumerable<LocalHangarShip> added, IEnumerable<LocalHangarShip> removed, bool currentValuation = false)
    {
        string[] Models(IEnumerable<LocalHangarShip> ships) => ships.Select(ship => HangarShipNames.Lookup(ship.Title))
            .Where(model => model.CatalogId is not null).Select(model => model.EnglishName)
            .OfType<string>().ToArray();
        var ships = inventory.ToArray();
        var catalog = ships.Select(ship => HangarShipNames.Lookup(ship.Title)).ToArray();
        var prices = catalog.Select(model => model.PriceUsd).OfType<decimal>().Where(price => price is >= 0 and <= 1_000_000_000)
            .Select(price => Math.Round(price * 100, MidpointRounding.AwayFromZero)).ToArray();
        return new(date, ships.Length, catalog.Select(model => model.CatalogId).OfType<string>().Distinct().Count(),
            (!currentValuation && basis == "inferred") || prices.Length == 0 ? null : prices.Sum() / 100, basis, Models(added), Models(removed));
    }
}
