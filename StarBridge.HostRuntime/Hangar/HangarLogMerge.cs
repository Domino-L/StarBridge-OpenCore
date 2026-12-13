using System.Globalization;
using System.Text;
using System.Text.Json;
using StarBridge.Core.Ships;

namespace StarBridge.HostRuntime.Hangar;

internal static class HangarLogMerge
{
    internal static HangarLogData Incorporate(HangarLogData stored, LocalHangarSnapshot snapshot, HangarLogBatch batch,
        Func<string, ShipPresentation>? lookupUpgradeShip = null) =>
        Incorporate(stored, snapshot, batch, CatalogTitle, lookupUpgradeShip);

    internal static HangarLogData Incorporate(HangarLogData stored, LocalHangarSnapshot snapshot, HangarLogBatch batch,
        Func<string, string, string?> resolveTitle, Func<string, ShipPresentation>? lookupUpgradeShip = null)
    {
        lookupUpgradeShip ??= HangarShipNames.Lookup;
        var known = snapshot.Ships.Concat(snapshot.FormerShips ?? []).Select(s => s.PledgeKey).ToHashSet(StringComparer.Ordinal);
        var observed = new List<JournalRow>();
        var supplements = stored.Supplements.ToDictionary(s => s.Entry.Marker);
        var cursor = stored.Cursor;
        HangarLogMarker? newest = null;
        foreach (var row in batch.Entries.OrderBy(row => row.Entry.Page).ThenBy(row => row.Position))
        {
            var entry = row.Entry.NormalizeTitles(lookupUpgradeShip);
            if (known.Contains(entry.PledgeKey))
                observed.Add(new(entry.Action == "unknown" ? entry with { Page = 0 } : entry, false));
            else if (row.Category is ("ship" or "package") && row.ItemTitle is { } raw &&
                entry.Action is ("reclaimed" or "gifted") &&
                resolveTitle(row.Category, raw) is { } title && HangarLogBatch.SafeTitle(title))
            {
                supplements.TryAdd(entry.Marker, new(Guid.NewGuid().ToString("N"), entry, title));
                observed.Add(new(entry, true));
            }
            else
                continue;
            if (entry.Action != "unknown") newest ??= entry.Marker;
        }

        var saved = stored.Entries.Where(e => e.Action != "unknown" || known.Contains(e.PledgeKey))
            .Select(e => new JournalRow(e, false)).Concat(stored.Supplements.Select(s => new JournalRow(s.Entry, true)))
            .OrderBy(row => row.Entry.Seq);
        var observedByDay = observed.ToLookup(row => row.Entry.OccurredOn);
        var savedByDay = saved.ToLookup(row => row.Entry.OccurredOn);
        var head = cursor.NextPage == 1;
        // An identical departure on either side of a pagination boundary can
        // be two rows. Retain both observations when the pages disagree.
        var boundaryDepartures = head ? new HashSet<HangarLogMarker>() :
            observed.Where(row => row.Repeatable && row.Entry.Page == cursor.NextPage).Select(row => row.Entry.Marker)
                .Intersect(savedByDay.SelectMany(day => day)
                    .Where(row => row.Repeatable && row.Entry.Page == cursor.NextPage - 1)
                    .Select(row => row.Entry.Marker)).ToHashSet();
        bool BeforeBoundary(JournalRow row) =>
            row.Repeatable && row.Entry.Page < cursor.NextPage && boundaryDepartures.Contains(row.Entry.Marker);
        var rows = observedByDay.Select(day => day.Key).Union(savedByDay.Select(day => day.Key)).OrderDescending()
            .SelectMany(day => MergeDay(observedByDay[day], savedByDay[day], head, BeforeBoundary))
            .Select((row, seq) => row with { Entry = row.Entry with { Seq = seq } }).ToArray();
        var progress = batch.PagesRead > 0 || batch.Status == "complete";
        var nextPage = batch.Status == "complete" ? 1 : cursor.NextPage + batch.PagesRead;
        // Continuation walks older pages; retain the marker from the most
        // recent head read. A failed first page is eligible for the next read.
        var marker = cursor.NextPage == 1 && progress ? newest ?? cursor.Newest : cursor.Newest;
        return new(new(nextPage, marker), new(batch.Status, batch.PagesRead, batch.OldestOn),
            rows.Where(row => !row.Supplement).Select(row => row.Entry).ToArray(),
            rows.Where(row => row.Supplement)
                .Select(row => supplements[row.Entry.Marker] with { Entry = row.Entry }).ToArray());
    }

    private readonly record struct JournalRow(HangarLogEntry Entry, bool Supplement)
    {
        internal bool Repeatable => !Supplement && Entry.Action is ("gifted" or "reclaimed" or "upgraded");
    }

    private static IEnumerable<JournalRow> MergeDay(IEnumerable<JournalRow> observed, IEnumerable<JournalRow> saved,
        bool head, Func<JournalRow, bool> beforeBoundary)
    {
        var current = WithOccurrences(observed, beforeBoundary).ToArray();
        var previous = WithOccurrences(saved, beforeBoundary).ToArray();
        var currentIndices = current.Select((item, index) => (item.Anchor, index)).ToDictionary(x => x.Anchor, x => x.index);
        var previousRows = previous.ToDictionary(item => item.Anchor, item => item.Row);
        var gaps = Enumerable.Range(0, current.Length + 1).Select(_ => new List<JournalRow>()).ToArray();
        var nextAnchor = current.Length;
        // Put saved-only rows before their next shared row. A reread repairs
        // conflicting anchor order from an older journal using the page order.
        for (var i = previous.Length - 1; i >= 0; i--)
        {
            var (anchor, row) = previous[i];
            if (currentIndices.TryGetValue(anchor, out var index)) nextAnchor = index;
            else gaps[nextAnchor].Add(row);
        }

        var gapStart = 0;
        for (var i = 0; i <= current.Length; i++)
        {
            var atEnd = i == current.Length;
            JournalRow savedAnchor = default;
            if (!atEnd && !previousRows.TryGetValue(current[i].Anchor, out savedAnchor)) continue;

            if (!head)
                foreach (var row in gaps[i].AsEnumerable().Reverse()) yield return row;
            for (var j = gapStart; j < i; j++) yield return current[j].Row;
            if (head)
                foreach (var row in gaps[i].AsEnumerable().Reverse()) yield return row;
            if (!atEnd) yield return head ? current[i].Row : savedAnchor;
            gapStart = i + 1;
        }
    }

    private readonly record struct Anchor(HangarLogMarker Marker, bool Supplement, bool BeforeBoundary, int Occurrence = 0);

    private static IEnumerable<(Anchor Anchor, JournalRow Row)> WithOccurrences(
        IEnumerable<JournalRow> rows, Func<JournalRow, bool> beforeBoundary)
    {
        var counts = new Dictionary<Anchor, int>();
        foreach (var row in rows)
        {
            var key = new Anchor(row.Entry.Marker, row.Supplement, beforeBoundary(row));
            var occurrence = counts.GetValueOrDefault(key);
            // Match repeated departure evidence by occurrence, so a reread
            // cannot inflate the number of observations.
            if (occurrence != 0 && !row.Repeatable) continue;
            counts[key] = occurrence + 1;
            yield return (key with { Occurrence = occurrence }, row);
        }
    }

    private static string? CatalogTitle(string category, string raw)
    {
        if (category == "package")
        {
            var namedShip = HangarShipNames.Lookup(raw);
            if (namedShip.CatalogId is not null && string.Equals(raw, namedShip.EnglishName, StringComparison.OrdinalIgnoreCase))
                return namedShip.EnglishName;
            // Infer a single ship only from an explicit package model label.
            const string prefix = "Package - ";
            const string suffix = " Starter Pack";
            if (raw.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) raw = raw[prefix.Length..].Trim();
            else if (!raw.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)) return null;
            if (raw.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)) raw = raw[..^suffix.Length].Trim();
        }
        var name = HangarShipNames.Lookup(raw);
        return name.CatalogId is null ? null : name.EnglishName;
    }

    private static bool SameModel(string left, string right)
    {
        var first = HangarShipNames.Lookup(left);
        var second = HangarShipNames.Lookup(right);
        if (first.CatalogId is not null && second.CatalogId is not null)
            return first.CatalogId == second.CatalogId;
        static string Normalize(string s) => string.Join(' ', s.Normalize(NormalizationForm.FormKC)
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return string.Equals(Normalize(first.EnglishName ?? left), Normalize(second.EnglishName ?? right),
            StringComparison.OrdinalIgnoreCase);
    }

    internal static Dictionary<string, object?>? Facts(LocalHangarShip ship, IReadOnlyList<HangarLogEntry> journal,
        Func<string, ShipPresentation>? lookupShipNames = null)
    {
        if (!journal.Any(e => e.Action != "unknown")) return null;
        lookupShipNames ??= HangarShipNames.Lookup;
        var listed = HangarAcquiredDate.Parse(ship.AcquiredText);
        if (ship.RemovedAt is { } removed) return FormerFacts(ship, journal, listed, removed, lookupShipNames);
        var purchased = journal.Where(e => e.Action == "created").Select(e => (DateOnly?)e.OccurredOn).Min();
        var claimed = journal.Where(e => e.Action == "giftClaimed").Select(e => (DateOnly?)e.OccurredOn).Max();
        var upgrades = NewestFirst(journal.Where(e => e.Action == "upgraded")).DistinctBy(e => e.Marker).ToArray();
        var latest = upgrades.FirstOrDefault();
        var upgraded = latest is not null && SameModel(latest.ToTitle!, ship.Title) ? (DateOnly?)latest.OccurredOn : null;
        var since = upgraded ?? claimed ?? listed;
        var earliest = purchased ?? listed;
        var facts = new Dictionary<string, object?>
        {
            ["origin"] = upgraded.HasValue ? "upgraded" : claimed.HasValue ? "giftClaimed" :
                purchased.HasValue ? "purchased" : "unknown"
        };
        if (since is not null) facts["currentSince"] = since;
        if (earliest is not null && since is not null && earliest != since) facts["earliestPurchase"] = earliest;
        AddUpgradeChain(facts, upgrades, lookupShipNames);
        return facts;
    }

    private static Dictionary<string, object?> FormerFacts(LocalHangarShip ship, IReadOnlyList<HangarLogEntry> journal,
        DateOnly? listed, DateTimeOffset removed, Func<string, ShipPresentation> lookupShipNames)
    {
        var addedOn = DateOnly.FromDateTime(ship.AddedAt.Date);
        var removedOn = DateOnly.FromDateTime(removed.Date);
        var timeline = NewestFirst(journal.Where(e => e.PledgeKey == ship.PledgeKey && e.Action != "unknown")).ToArray();
        bool IntoModel(HangarLogEntry e) => e.Action == "upgraded" && SameModel(e.ToTitle!, ship.Title);
        bool Leaves(HangarLogEntry e) => e.Action is "reclaimed" or "gifted" ||
            e.Action == "upgraded" && SameModel(e.FromTitle!, ship.Title) && !IntoModel(e);
        var candidates = Enumerable.Range(0, timeline.Length).Where(i =>
            timeline[i].OccurredOn >= addedOn && timeline[i].OccurredOn <= removedOn && Leaves(timeline[i]))
            .DistinctBy(i => timeline[i].Marker).Take(2).ToArray();
        var facts = new Dictionary<string, object?> { ["origin"] = "unknown" };
        if (listed is not null) facts["currentSince"] = listed;
        if (candidates.Length != 1)
        {
            facts["removal"] = new Dictionary<string, object?>
                { ["reason"] = "unknown", ["source"] = "estimate", ["on"] = removed };
            return facts;
        }

        var departure = timeline[candidates[0]];
        if (timeline.Where((_, i) => i != candidates[0]).Any(e => e.OccurredOn == departure.OccurredOn))
        {
            // D51 / FIX3 brief: an estimated departure keeps the listed acquisition date;
            // nothing is derived from the log for this round.
            facts.Remove("origin");
            facts["removal"] = new Dictionary<string, object?>
                { ["reason"] = "unknown", ["source"] = "estimate", ["on"] = departure.OccurredOn };
            return facts;
        }

        var beforeDeparture = timeline.Skip(candidates[0] + 1).TakeWhile(e => !Leaves(e)).ToArray();
        var start = beforeDeparture.FirstOrDefault(e => e.Action is "giftClaimed" or "created" || IntoModel(e));
        var since = start?.OccurredOn ?? listed;
        if (since is not null) facts["currentSince"] = since;
        var earliest = beforeDeparture.Where(e => e.Action == "created").Select(e => (DateOnly?)e.OccurredOn).Min() ?? listed;
        facts["origin"] = start?.Action switch { "created" => "purchased", "giftClaimed" => "giftClaimed",
            "upgraded" => "upgraded", _ => "unknown" };
        if (earliest is not null && since is not null && earliest != since) facts["earliestPurchase"] = earliest;
        AddUpgradeChain(facts, beforeDeparture.Prepend(departure).Where(e => e.Action == "upgraded")
            .DistinctBy(e => e.Marker).ToArray(), lookupShipNames);
        facts["removal"] = Removal(departure, lookupShipNames);
        return facts;
    }

    private static IOrderedEnumerable<HangarLogEntry> NewestFirst(IEnumerable<HangarLogEntry> entries) =>
        entries.OrderByDescending(e => e.OccurredOn).ThenBy(e => e.Seq);

    private static void AddUpgradeChain(Dictionary<string, object?> facts, HangarLogEntry[] upgrades,
        Func<string, ShipPresentation> lookupShipNames)
    {
        if (upgrades.Length == 0) return;
        facts["upgradeChain"] = upgrades.Reverse().Select(entry =>
        {
            var step = new Dictionary<string, object?>
            {
                ["fromTitle"] = entry.FromTitle, ["toTitle"] = entry.ToTitle, ["on"] = entry.OccurredOn
            };
            AddLocalizedNames(step, "from", lookupShipNames(entry.FromTitle!));
            AddLocalizedNames(step, "to", lookupShipNames(entry.ToTitle!));
            return step;
        }).ToArray();
    }

    private static void AddLocalizedNames(Dictionary<string, object?> row, string prefix, ShipPresentation name)
    {
        if (!string.IsNullOrWhiteSpace(name.ChineseName)) row[prefix + "Cn"] = name.ChineseName;
        if (!string.IsNullOrWhiteSpace(name.TraditionalChineseName)) row[prefix + "Tw"] = name.TraditionalChineseName;
    }

    internal static HangarLogFormer[] Supplements(LocalHangarSnapshot snapshot, HangarLogData log)
    {
        var known = snapshot.Ships.Concat(snapshot.FormerShips ?? []).Select(s => s.PledgeKey).ToHashSet(StringComparer.Ordinal);
        var available = Math.Max(0, 20000 - (snapshot.FormerShips?.Count ?? 0));
        return log.Supplements.Where(s => !known.Contains(s.Entry.PledgeKey)).GroupBy(s => s.Entry.PledgeKey)
            .Where(g => g.Count() == 1).Select(g => g.First()).OrderByDescending(s => s.Entry.OccurredOn)
            .ThenBy(s => s.Entry.PledgeKey, StringComparer.Ordinal).Take(available).ToArray();
    }

    internal static object Present(LocalHangarShip ship, IReadOnlyList<HangarLogEntry> entries)
    {
        var row = HangarShipNames.PresentSaved(ship);
        var facts = Facts(ship, entries);
        if (facts is null) return row;
        var result = Fields(row);
        result["logFacts"] = facts;
        return result;
    }

    internal static object Present(HangarLogFormer former)
    {
        var entry = former.Entry;
        var removed = new DateTimeOffset(entry.OccurredOn.ToDateTime(TimeOnly.MinValue), TimeSpan.Zero);
        var row = Fields(HangarShipNames.PresentSaved(new(former.Id, entry.PledgeKey, former.CatalogTitle, null, null,
            removed, RemovedAt: removed)));
        row.Remove("addedAt");
        row["fromLog"] = true;
        row["logFacts"] = new { origin = "unknown", removal = Removal(entry, HangarShipNames.Lookup) };
        return row;
    }

    private static Dictionary<string, object?> Fields(object row) => JsonSerializer.SerializeToElement(row,
        new JsonSerializerOptions(JsonSerializerDefaults.Web)).EnumerateObject()
        .ToDictionary(p => p.Name, p => (object?)p.Value, StringComparer.Ordinal);

    private static Dictionary<string, object?> Removal(HangarLogEntry entry, Func<string, ShipPresentation> lookupShipNames)
    {
        var removal = new Dictionary<string, object?> {
            ["reason"] = entry.Action == "upgraded" ? "upgradedTo" : entry.Action,
            ["on"] = entry.OccurredOn.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
            ["source"] = "log"
        };
        if (entry.Action == "upgraded")
        {
            removal["upgradedTo"] = entry.ToTitle;
            AddLocalizedNames(removal, "upgradedTo", lookupShipNames(entry.ToTitle!));
        }
        return removal;
    }
}
