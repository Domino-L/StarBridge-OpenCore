using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;
using static HangarLockedScanTests;

internal static class HangarLogTests
{
    private const string One = "100000001", Two = "100000002", Three = "100000003",
        Four = "100000004", Five = "100000005";
    private const string A = "Example Ship A", B = "Example Ship B", C = "Example Ship C";
    private static readonly JsonSerializerOptions WebJson = new(JsonSerializerDefaults.Web);
    // Same null handling as HangarLogStore writes to disk.
    private static readonly JsonSerializerOptions StoreJson = new(JsonSerializerDefaults.Web)
        { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull };
    private static readonly DateTimeOffset Recorded = new(2026, 11, 19, 0, 0, 0, TimeSpan.Zero);

    private static readonly ShipPresentationCatalog FixtureCatalog = new(null,
        "英文飞船名\t中文飞船名\t规格\t定位\t隐藏标签\n" +
        "Example Ship A\t样例甲\t\t\t\nExample Ship B\t样例乙\t\t\t\nExample Ship C\t样例丙\t\t\t");

    public static Task Verify()
    {
        ProjectionAndConflicts();
        UpgradeNamesComeFromCatalog();
        FilteringAndResume();
        CategoriesAndUnknownStayLocal();
        SameDaySecondUpgradeUsesFullMarker();
        FormerShipIgnoresAfterRemoval();
        FormerShipUsesOwnTransferRound();
        SameDayResumeAnchorsDepartureBeforeClaim();
        SameDayPageBoundaryAndHeadUsePageOrder();
        DuplicateSameDayDepartureRemainsEstimatedAfterReload();
        DuplicateSameDayDepartureAtPageBoundaryIsEstimated();
        LegacyUpgradeTitlesAreSanitized();
        OptionalFailureAndPrivatePersistence();
        DispatcherLeavesLogFilesAlone();
        ArchiveAndPublicationAreByteStable();
        return Task.CompletedTask;
    }

    private static HangarLogEntry Entry(string key, string action, int month, string? from = null, string? to = null) =>
        new(key, action, new(2026, month, 9), 1, from, to);
    private static LocalHangarShip Ship(string key, string title, bool former = false) =>
        new(Guid.NewGuid().ToString("N"), key, title, null, "2026-05-09", Recorded.AddMonths(-6), RemovedAt: former ? Recorded : null);

    private static void ProjectionAndConflicts()
    {
        var upgrades = new[] { Entry(One, "upgraded", 10, B, C), Entry(One, "upgraded", 9, A, B),
            Entry(One, "created", 5) };
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(Ship(One, C), upgrades));
        Require(facts.GetProperty("origin").GetString() == "upgraded");
        Require(facts.GetProperty("currentSince").GetString() == "2026-10-09");
        Require(facts.GetProperty("earliestPurchase").GetString() == "2026-05-09");
        Require(facts.GetProperty("upgradeChain").GetArrayLength() == 2);
        Require(facts.GetProperty("upgradeChain")[0].GetProperty("toTitle").GetString() == B);
        var history = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(Ship(One, A, true), upgrades));
        Require(history.GetProperty("removal").GetProperty("upgradedTo").GetString() == B);
        Require(history.GetProperty("removal").GetProperty("source").GetString() == "log");
        Require(history.GetProperty("removal").GetProperty("on").GetString() == "2026-09-09");

        var gift = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(Ship(Two, B),
            [Entry(Two, "giftClaimed", 8)]));
        Require(gift.GetProperty("currentSince").GetString() == "2026-08-09");
        Require(gift.GetProperty("origin").GetString() == "giftClaimed");
        Require(gift.GetProperty("earliestPurchase").GetString() == "2026-05-09");
        var purchased = HangarLogMerge.Facts(Ship(Two, B), [Entry(Two, "created", 5)]);
        Require(purchased is not null && !purchased.ContainsKey("earliestPurchase"));

        foreach (var action in new[] { "reclaimed", "gifted" })
        {
            var departed = HangarLogMerge.Facts(Ship(Two, B, true), [Entry(Two, action, 8)]);
            var removal = JsonSerializer.SerializeToElement(departed!["removal"]);
            Require(removal.GetProperty("reason").GetString() == action);
        }

        foreach (var ambiguous in new[] {
            new[] { Entry(Two, "gifted", 8), Entry(Two, "reclaimed", 10) },
            new[] { Entry(Two, "gifted", 12) },
            new[] { Entry(Two, "gifted", 4) }
        })
        {
            var estimate = HangarLogMerge.Facts(Ship(Two, B, true), ambiguous);
            var removal = JsonSerializer.SerializeToElement(estimate!["removal"]);
            Require(removal.GetProperty("reason").GetString() == "unknown");
            Require(removal.GetProperty("source").GetString() == "estimate");
            Require(removal.GetProperty("on").GetDateTimeOffset() == Recorded);
        }
    }

    private static void UpgradeNamesComeFromCatalog()
    {
        var catalog = new ShipPresentationCatalog("""
            {"schemaVersion":1,"entries":[
              {"runtimeId":"fixture-a","englishName":"Example Ship A","chineseName":"样例甲","traditionalChineseName":"樣例甲","aliases":[]},
              {"runtimeId":"fixture-b","englishName":"Example Ship B","chineseName":"样例乙","traditionalChineseName":"樣例乙","aliases":[]}
            ]}
            """, null);
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(Ship(One, A, former: true),
            [Entry(One, "upgraded", 9, C, A), Entry(One, "upgraded", 10, A, B)], catalog.Find));
        var chain = facts.GetProperty("upgradeChain");
        Require(chain.GetArrayLength() == 2);
        Require(chain[0].GetProperty("fromTitle").GetString() == C && chain[0].GetProperty("on").GetString() == "2026-09-09");
        Require(!chain[0].TryGetProperty("fromCn", out _) && !chain[0].TryGetProperty("fromTw", out _));
        Require(chain[1].GetProperty("fromCn").GetString() == "样例甲" && chain[1].GetProperty("fromTw").GetString() == "樣例甲");
        Require(chain[1].GetProperty("toCn").GetString() == "样例乙" && chain[1].GetProperty("toTw").GetString() == "樣例乙");
        var removal = facts.GetProperty("removal");
        Require(removal.GetProperty("upgradedTo").GetString() == B);
        Require(removal.GetProperty("upgradedToCn").GetString() == "样例乙" && removal.GetProperty("upgradedToTw").GetString() == "樣例乙");
        var uncatalogued = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(Ship(One, A, former: true),
            [Entry(One, "upgraded", 10, A, C)], catalog.Find));
        var unknownStep = uncatalogued.GetProperty("upgradeChain")[0];
        Require(!unknownStep.TryGetProperty("toCn", out _) && !unknownStep.TryGetProperty("toTw", out _));
        var unknownRemoval = uncatalogued.GetProperty("removal");
        Require(unknownRemoval.GetProperty("upgradedTo").GetString() == C);
        Require(!unknownRemoval.TryGetProperty("upgradedToCn", out _) && !unknownRemoval.TryGetProperty("upgradedToTw", out _));
    }

    private static void FilteringAndResume()
    {
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [Ship(One, C)]);
        var good = Entry(One, "upgraded", 10, B, C);
        var batch = new HangarLogBatch("incomplete", 20, 22, good.OccurredOn, [
            new(good, null, "ship"), new(good with { Page = 2 }, null, "ship"),
            new(Entry(One, "upgraded", 9, A, B), null, "ship"),
            new(Entry(Three, "reclaimed", 8), "Example Known Package - Test Label", "package"),
            new(Entry(Four, "gifted", 7), null, "other"),
            new(Entry(Five, "unknown", 6), null, "none")
        ]);
        var log = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot, batch,
            (category, raw) => category == "package" && raw == "Example Known Package - Test Label" ? A : null, FixtureCatalog.Find);
        Require(log.Cursor.NextPage == 21 && log.Cursor.Newest == good.Marker);
        Require(log.Entries.Select(e => e.Marker).Distinct().Count() == 2 && log.Supplements.Length == 1);
        var former = HangarLogMerge.Supplements(snapshot, log);
        Require(former.Length == 1 && former[0].CatalogTitle == A && former[0].Entry.PledgeKey == Three);
        var wire = JsonSerializer.SerializeToElement(HangarLogMerge.Present(former[0]), WebJson);
        Require(wire.GetProperty("fromLog").GetBoolean() && !wire.TryGetProperty("addedAt", out _));
        Require(wire.GetProperty("logFacts").GetProperty("removal").GetProperty("reason").GetString() == "reclaimed");
        Require(!JsonSerializer.Serialize(log, WebJson).Contains("Test Label", StringComparison.Ordinal));
        Require(!JsonSerializer.Serialize(log, WebJson).Contains("Unrelated Paint", StringComparison.Ordinal));
        var resumed = HangarLogMerge.Incorporate(log, snapshot, new("complete", 2, 22, null, []));
        Require(resumed.Cursor.NextPage == 1 && resumed.Cursor.Newest == good.Marker &&
            resumed.Entries.Length == log.Entries.Length);
    }

    private static void OptionalFailureAndPrivatePersistence()
    {
        foreach (var status in new[] { "unsupported", "incomplete" })
        {
            var root = Directory.CreateTempSubdirectory("sb-hangar-log-fixture-");
            try
            {
                var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
                using var test = new Harness(store);
                var log = JsonNode.Parse("""
                    {
                      "unrecognized": 1, "pagesRead": 1, "pageCount": 2, "oldestOn": "2026-06-09",
                      "entries": [
                        {"pledgeKey":"100000001","action":"upgraded","occurredOn":"2026-11-09","page":1,"position":0,
                         "fromTitle":"Example Ship A","toTitle":"ExampleHandle","category":"ship"},
                        {"pledgeKey":"100000001","action":"upgraded","occurredOn":"2026-10-09","page":1,"position":1,
                         "fromTitle":"样例甲","toTitle":"样例乙","category":"ship"},
                        {"pledgeKey":"100000005","action":"reclaimed","occurredOn":"2026-06-09","page":1,"position":2,
                         "category":"other"}
                      ]
                    }
                    """)!;
                log["status"] = status;
                var original = store.Save(test.Owner.Account, 0, "fixture",
                    [new(One, 0, B, null, null), new("876543210", 0, C, null, null)], false, false);
                var batch = HangarLogBatch.Parse(JsonSerializer.SerializeToElement(log), 1, "ExampleHandle");
                var stored = store.SaveLog(test.Owner.Account, original, new(), batch, () => true);
                Require(stored.Entries.Length == 2 && stored.Supplements.Length == 0 && stored.Cursor.NextPage == 2);
                Require(stored.Entries.Single(e => e.Action == "unknown") is { Page: 0, FromTitle: null, ToTitle: null });
                Require(stored.Entries.Single(e => e.Action == "upgraded") is { FromTitle: A, ToTitle: B });
                var sidecar = Directory.GetFiles(root.FullName, "*.hangar-log-v1.json", SearchOption.AllDirectories).Single();
                var journalText = File.ReadAllText(sidecar);
                PrivateFieldsAbsent(journalText);
                using var journal = JsonDocument.Parse(journalText);
                Require(journal.RootElement.GetProperty("data").GetProperty("entries").EnumerateArray()
                    .Select(row => row.GetProperty("seq").GetInt32()).SequenceEqual(new[] { 0, 1 }));
                Require(!journalText.Contains("\"position\"", StringComparison.Ordinal));
                Require(!journalText.Contains("\\u6837\\u4f8b", StringComparison.OrdinalIgnoreCase));
                var resume = Directory.GetFiles(root.FullName, "*.hangar-log-resume-v1.json", SearchOption.AllDirectories).Single();
                var cursorText = File.ReadAllText(resume);
                PrivateFieldsAbsent(cursorText);
                Require(!cursorText.Contains("\\u6837\\u4f8b", StringComparison.OrdinalIgnoreCase));
                Require(stored.Cursor.Newest is { FromTitle: A, ToTitle: B });
                foreach (var payload in new[] { cursorText })
                    Require(!payload.Contains("\"seq\"", StringComparison.Ordinal) && !payload.Contains("\"position\"", StringComparison.Ordinal));
                Require(store.ReadLog(test.Owner.Account with { Subject = "other-fixture" }) == HangarLogData.Empty);
            }
            finally { root.Delete(true); }
        }
    }

    private static void CategoriesAndUnknownStayLocal()
    {
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [Ship(One, C)]);
        var log = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot, new("complete", 1, 1, null, [
            new(Entry(One, "unknown", 10), null, "none"),
            new(Entry(Two, "reclaimed", 9), A, "other"),
            new(Entry(Three, "reclaimed", 9), A, "none"),
            new(Entry(Four, "reclaimed", 9), A, "ship"),
            new(Entry(Five, "unknown", 9), null, "none")
        ]), (_, _) => A);
        Require(log.Supplements.Single().Entry.PledgeKey == Four);
        Require(log.Cursor.Newest?.PledgeKey == Four);
        var row = log.Entries.Single();
        Require(row.PledgeKey == One && row.Action == "unknown");
        Require(JsonSerializer.SerializeToElement(row, StoreJson).EnumerateObject()
            .Select(property => property.Name).Order().SequenceEqual(new[] { "action", "occurredOn", "pledgeKey", "seq" }));
        Require(HangarLogMerge.Facts(snapshot.Ships[0], log.Entries) is null);
        using var invalid = JsonDocument.Parse("""
            {"status":"complete","pagesRead":1,"pageCount":1,"oldestOn":"2026-09-09","entries":[
                {"pledgeKey":"100000004","action":"reclaimed","occurredOn":"2026-09-09","page":1,"position":0,"category":"Paints"}]}
            """);
        Require(HangarLogBatch.Parse(invalid.RootElement, 1, "") == HangarLogBatch.Incomplete);
    }

    private static void SameDaySecondUpgradeUsesFullMarker()
    {
        var first = Entry(One, "upgraded", 10, A, B);
        var second = Entry(One, "upgraded", 10, B, C);
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [Ship(One, C)]);
        var initial = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot,
            new("complete", 1, 1, first.OccurredOn, [new(first, null, "ship")]), FixtureCatalog.Find);
        var updated = HangarLogMerge.Incorporate(initial, snapshot,
            new("complete", 1, 1, first.OccurredOn, [new(second with { FromTitle = "样例乙" }, null, "ship"),
                new(first with { ToTitle = "样例乙" }, null, "ship")]), FixtureCatalog.Find);
        Require(initial.Cursor.Newest == first.Marker && updated.Cursor.Newest == second.Marker);
        Require(updated.Entries.Length == 2);
        var facts = HangarLogMerge.Facts(snapshot.Ships[0], updated.Entries.Reverse().ToArray());
        Require(facts is not null && Equals(facts["currentSince"], second.OccurredOn));
        var legacy = JsonSerializer.Deserialize<HangarLogCursor>(
            """{"nextPage":2,"newest":{"pledgeKey":"100000001","action":"upgraded","occurredOn":"2026-10-09"}}""", WebJson);
        Require(legacy is { NextPage: 2, Newest: { FromTitle: null, ToTitle: null } });
    }

    private static void FormerShipIgnoresAfterRemoval()
    {
        var ship = Ship(One, B, true) with { RemovedAt = Recorded.AddMonths(-2) };
        var journal = new[] { Entry(One, "giftClaimed", 10), Entry(One, "upgraded", 10, A, B),
            Entry(One, "created", 10), Entry(One, "gifted", 9), Entry(One, "created", 5) };
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship, journal));
        Require(facts.GetProperty("currentSince").GetString() == "2026-05-09");
        Require(facts.GetProperty("origin").GetString() == "purchased");
        Require(!facts.TryGetProperty("upgradeChain", out _));
        Require(facts.GetProperty("removal").GetProperty("reason").GetString() == "gifted");
        var noLower = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship with { AcquiredText = null }, journal[..4]));
        Require(noLower.GetProperty("removal").GetProperty("source").GetString() == "log");
        Require(noLower.GetProperty("origin").GetString() == "unknown");
        Require(!noLower.TryGetProperty("currentSince", out _));
    }

    private static void FormerShipUsesOwnTransferRound()
    {
        var added = new DateTimeOffset(2026, 8, 1, 0, 0, 0, TimeSpan.Zero);
        var ship = Ship(One, B, true) with { AddedAt = added, RemovedAt = added.AddMonths(1).AddDays(18),
            AcquiredText = "2026-08-01" };
        var departure = Entry(One, "gifted", 9);
        var claim = Entry(One, "giftClaimed", 9) with { OccurredOn = new(2026, 9, 3) };
        var oldRound = new[] { Entry(One, "gifted", 6), Entry(One, "giftClaimed", 5),
            Entry(One, "upgraded", 4, A, B), Entry(One, "created", 3) };
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship, [departure, claim, .. oldRound]));
        Require(facts.GetProperty("currentSince").GetString() == "2026-09-03");
        Require(facts.GetProperty("origin").GetString() == "giftClaimed");
        Require(facts.GetProperty("earliestPurchase").GetString() == "2026-08-01");
        Require(!facts.TryGetProperty("upgradeChain", out _));
        var removal = facts.GetProperty("removal");
        Require(removal.GetProperty("source").GetString() == "log" && removal.GetProperty("reason").GetString() == "gifted");
        Require(removal.GetProperty("on").GetString() == "2026-09-09");

        var noStart = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship,
            [claim with { OccurredOn = departure.OccurredOn, Seq = 0 }, departure with { Seq = 1 }, .. oldRound]));
        Require(noStart.GetProperty("currentSince").GetString() == "2026-08-01");
        RequireEstimatedDeparture(noStart, departure.OccurredOn);

        var ambiguous = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship,
            [departure, departure with { Action = "reclaimed" }, claim, .. oldRound]));
        Require(ambiguous.GetProperty("currentSince").GetString() == "2026-08-01");
        Require(ambiguous.GetProperty("removal").GetProperty("reason").GetString() == "unknown");
        Require(ambiguous.GetProperty("removal").GetProperty("source").GetString() == "estimate");
    }

    private static void SameDayResumeAnchorsDepartureBeforeClaim()
    {
        var ship = Ship(One, B, true) with { AcquiredText = "2026-08-01" };
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [], FormerShips: [ship]);
        var claim = Entry(One, "giftClaimed", 9);
        var gift = Entry(One, "gifted", 9) with { Page = 21 };
        var initial = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot,
            new("incomplete", 20, 21, claim.OccurredOn, [new(claim, null, "ship")]));
        var resumed = HangarLogMerge.Incorporate(initial, snapshot,
            new("complete", 1, 21, claim.OccurredOn,
                [new(claim with { Page = 21 }, null, "ship", 1), new(gift, null, "ship", 0)]));

        Require(resumed.Entries.Single(e => e.Action == "gifted").Seq == 0);
        Require(resumed.Entries.Single(e => e.Action == "giftClaimed").Seq == 1);
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship, resumed.Entries.Reverse().ToArray()));
        // Estimated departure keeps the listed date (D51).
        Require(facts.GetProperty("currentSince").GetString() == "2026-08-01");
        RequireEstimatedDeparture(facts, gift.OccurredOn);
    }

    private static void SameDayPageBoundaryAndHeadUsePageOrder()
    {
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [Ship(One, B), Ship(Two, B)]);
        var page20 = Entry(One, "giftClaimed", 9) with { Page = 20 };
        var page21 = Entry(One, "created", 9) with { Page = 21 };
        var head = Entry(Two, "created", 9);
        var initial = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot,
            new("incomplete", 20, 21, page20.OccurredOn, [new(page20, null, "ship", 499)]));
        var resumed = HangarLogMerge.Incorporate(initial, snapshot,
            new("complete", 1, 21, page21.OccurredOn, [new(page21, null, "ship", 0)]));
        var refreshed = HangarLogMerge.Incorporate(resumed, snapshot,
            new("complete", 1, 21, head.OccurredOn, [new(head, null, "ship")]));
        Require(resumed.Entries.Select(e => e.Marker).SequenceEqual(new[] { page20.Marker, page21.Marker }));
        Require(refreshed.Entries.Select(e => e.Marker).SequenceEqual(new[] { head.Marker, page20.Marker, page21.Marker }));
        Require(refreshed.Entries.Select(e => e.Seq).SequenceEqual(new int?[] { 0, 1, 2 }));
    }

    private static void DuplicateSameDayDepartureRemainsEstimatedAfterReload()
    {
        var root = Directory.CreateTempSubdirectory("sb-hangar-log-duplicate-");
        try
        {
            using var test = new Harness();
            var owner = test.Owner.Account;
            var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
            var snapshot = store.Save(owner, 0, "fixture", [new(One, 0, B, null, null)], false, false);
            var ship = Ship(One, B, true);
            var gift = Entry(One, "gifted", 9);
            var earlierClaim = Entry(One, "giftClaimed", 9) with { OccurredOn = new(2026, 9, 3) };
            var batch = new HangarLogBatch("complete", 1, 1, earlierClaim.OccurredOn,
                [new(gift, null, "ship", 0), new(gift, null, "ship", 1), new(earlierClaim, null, "ship", 2)]);
            store.SaveLog(owner, snapshot, new(), batch, () => true);
            var first = store.ReadLog(owner);
            store.SaveLog(owner, snapshot, first.Cursor, batch, () => true);
            var replayed = store.ReadLog(owner);
            Require(replayed.Entries.Where(e => e.Marker == gift.Marker).Select(e => e.Seq)
                .SequenceEqual(new int?[] { 0, 1 }));
            var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship, replayed.Entries));
            // Estimated departure keeps the listed date (D51).
            Require(facts.GetProperty("currentSince").GetString() == "2026-05-09");
            RequireEstimatedDeparture(facts, gift.OccurredOn);
        }
        finally { root.Delete(true); }
    }

    private static void DuplicateSameDayDepartureAtPageBoundaryIsEstimated()
    {
        var ship = Ship(One, B, true);
        var snapshot = new LocalHangarSnapshot(1, Recorded, "fixture", [], FormerShips: [ship]);
        var gift = Entry(One, "gifted", 9) with { Page = 20 };
        var initial = HangarLogMerge.Incorporate(HangarLogData.Empty, snapshot,
            new("incomplete", 20, 21, gift.OccurredOn, [new(gift, null, "ship", 499)]));
        var resumed = HangarLogMerge.Incorporate(initial, snapshot,
            new("complete", 1, 21, gift.OccurredOn, [new(gift with { Page = 21 }, null, "ship")]));
        Require(resumed.Entries.Select(e => e.Page).SequenceEqual(new[] { 20, 21 }));
        var facts = JsonSerializer.SerializeToElement(HangarLogMerge.Facts(ship, resumed.Entries));
        Require(facts.GetProperty("currentSince").GetString() == "2026-05-09");
        RequireEstimatedDeparture(facts, gift.OccurredOn);
    }

    private static void RequireEstimatedDeparture(JsonElement facts, DateOnly day)
    {
        var removal = facts.GetProperty("removal");
        Require(removal.GetProperty("reason").GetString() == "unknown");
        Require(removal.GetProperty("source").GetString() == "estimate");
        Require(removal.GetProperty("on").Deserialize<DateOnly>() == day);
        Require(!facts.TryGetProperty("origin", out _) && !facts.TryGetProperty("earliestPurchase", out _) &&
            !facts.TryGetProperty("upgradeChain", out _));
    }

    private static void LegacyUpgradeTitlesAreSanitized()
    {
        var root = Directory.CreateTempSubdirectory("sb-hangar-log-legacy-");
        try
        {
            var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
            using var test = new Harness(store);
            var owner = test.Owner.Account;
            var snapshot = store.Save(owner, 0, "fixture", [new(One, 0, B, null, null)], false, false);
            var canonical = Entry(One, "upgraded", 9, A, B);
            var safe = store.SaveLog(owner, snapshot, new(), new("complete", 1, 1, canonical.OccurredOn,
                [new(canonical, null, "ship")]), () => true);
            Require(safe.Cursor.Newest == canonical.Marker);
            var journal = Directory.GetFiles(root.FullName, "*.hangar-log-v1.json", SearchOption.AllDirectories).Single();
            var resume = Directory.GetFiles(root.FullName, "*.hangar-log-resume-v1.json", SearchOption.AllDirectories).Single();
            var alias = canonical with { FromTitle = "样例甲", ToTitle = "样例乙" };
            var unsafeUpgrade = Entry(One, "upgraded", 10, B, "ExampleHandle");
            WriteLogFixture(journal, new { reading = safe.Reading, entries = new[] { unsafeUpgrade, alias }, supplements = safe.Supplements });
            WriteLogFixture(resume, new HangarLogCursor(1, alias.Marker));
            var read = store.ReadLog(owner);
            Require(read.Cursor.Newest == canonical.Marker && read.Entries[1] == (canonical with { Seq = 1 }));
            Require(read.Entries[0] is { Action: "unknown", FromTitle: null, ToTitle: null, Seq: 0 });

            WriteLogFixture(resume, new HangarLogCursor(1, unsafeUpgrade.Marker));
            read = store.ReadLog(owner);
            Require(read.Cursor.Newest is null);
            var inventory = test.Send("inventory", new());
            Require(inventory.Error is null);
            PrivateFieldsAbsent(inventory.Payload.GetRawText());
            var saved = store.SaveLog(owner, snapshot, read.Cursor,
                new("complete", 1, 1, canonical.OccurredOn, [new(canonical, null, "ship")]), () => true);
            Require(saved.Cursor.Newest == canonical.Marker && saved.Entries.Length == 2);
            PrivateFieldsAbsent(File.ReadAllText(journal));
            PrivateFieldsAbsent(File.ReadAllText(resume));
        }
        finally { root.Delete(true); }
    }

    private static void WriteLogFixture<T>(string path, T data)
    {
        var ownerHash = JsonNode.Parse(File.ReadAllText(path))!["ownerHash"]!.GetValue<string>();
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new { ownerHash, data }, StoreJson);
        var integrity = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes));
        File.WriteAllText(path, JsonSerializer.Serialize(new { schemaVersion = 1, ownerHash, data, integrity }, StoreJson));
    }

    private static void DispatcherLeavesLogFilesAlone()
    {
        foreach (var seedLog in new[] { false, true })
        {
            var root = Directory.CreateTempSubdirectory("sb-hangar-log-paused-");
            try
            {
                var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
                using var test = new Harness(store);
                string[] LogFiles() => Directory.GetFiles(root.FullName, "*.hangar-log*-v1.json", SearchOption.AllDirectories);
                if (seedLog)
                {
                    var old = store.Save(test.Owner.Account, 0, "fixture-before-scan",
                        [new(One, 0, B, null, null)], false, false);
                    var owner = test.Owner.Account;
                    var upgrade = Entry(One, "upgraded", 10, A, B);
                    var seeded = store.SaveLog(owner, old, new(),
                        new("incomplete", 1, 2, upgrade.OccurredOn, [new(upgrade, null, "ship")]), () => true);
                    Require(seeded.Entries.Length == 1 && seeded.Cursor.NextPage == 2);
                    var journal = Directory.GetFiles(root.FullName, "*.hangar-log-v1.json", SearchOption.AllDirectories).Single();
                    // Seed a previously persisted supplement without depending on the optional ship catalog.
                    var departure = Entry(Five, "reclaimed", 8) with { Seq = 1 };
                    WriteLogFixture(journal, new
                    {
                        reading = seeded.Reading,
                        entries = seeded.Entries,
                        supplements = new[] { new HangarLogFormer("fixture-former", departure, C) }
                    });
                    var supplements = HangarLogMerge.Supplements(old, store.ReadLog(owner));
                    Require(supplements.Length == 1 && supplements[0].Entry == departure);
                }
                var before = LogFiles().ToDictionary(path => path, File.ReadAllBytes);
                Require(seedLog ? before.Count == 2 : before.Count == 0);

                Expect(test.Send("verify", test.Initial()), "reading", "Fixture identity");
                BridgeEnvelope? completed = null;
                foreach (var (page, document) in new[] { (1, 1), (1, 1), (2, 2), (2, 2), (1, 3), (1, 3) })
                    completed = test.Send("observe", test.Page(page, document));
                Require(completed?.Payload.GetProperty("phase").GetString() == "complete");
                CheckLogFields(completed!.Payload);

                Require(test.Send("logPlan", new()).Error?.Code == BridgeErrorCodes.CapabilityUnavailable);
                Require(test.Send("logResult", new()).Error?.Code == BridgeErrorCodes.CapabilityUnavailable);

                var saved = test.Send("save", new() { ["expectedRevision"] = seedLog ? 1 : 0 });
                var inventory = test.Send("inventory", new());
                var former = test.Send("inventory", new() { ["former"] = true });
                foreach (var response in new[] { saved, inventory, former })
                {
                    Require(response.Error is null);
                    CheckLogFields(response.Payload);
                    Require(response.Payload.GetProperty("formerTotal").GetInt32() == (seedLog ? 1 : 0));
                    foreach (var ship in response.Payload.GetProperty("ships").EnumerateArray())
                    {
                        Require(!ship.TryGetProperty("logFacts", out _));
                        Require(!ship.TryGetProperty("fromLog", out _));
                    }
                }
                Require(inventory.Payload.GetProperty("ships").GetArrayLength() == 2);
                Require(former.Payload.GetProperty("ships").GetArrayLength() == (seedLog ? 1 : 0));
                test.Operation = "expired-fixture";
                Require(test.Send("logPlan", new()).Error?.Code == BridgeErrorCodes.CapabilityUnavailable);
                Require(test.Send("logResult", new()).Error?.Code == BridgeErrorCodes.CapabilityUnavailable);
                Require(before.Keys.ToHashSet().SetEquals(LogFiles()));
                foreach (var (path, bytes) in before)
                    Require(bytes.SequenceEqual(File.ReadAllBytes(path)));
            }
            finally { root.Delete(true); }
        }

        static void CheckLogFields(JsonElement payload)
        {
            Require(!payload.TryGetProperty("logStatus", out _));
            Require(!payload.TryGetProperty("logPagesRead", out _));
            Require(!payload.TryGetProperty("logOldestOn", out _));
        }
    }

    private static void ArchiveAndPublicationAreByteStable()
    {
        var root = Directory.CreateTempSubdirectory("sb-hangar-log-isolation-");
        try
        {
            using var test = new Harness();
            var owner = test.Owner.Account;
            var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
            var snapshot = store.Save(owner, 0, "fixture", [new(One, 0, B, null, null)], false, false);
            var archive = HangarArchive.Serialize(HangarArchive.FromSnapshot(snapshot));
            var publication = JsonSerializer.SerializeToUtf8Bytes(CommunityHangarPublication.Build(snapshot), WebJson);
            var entry = Entry(One, "upgraded", 10, A, B);
            var log = store.SaveLog(owner, snapshot, new(), new("complete", 1, 1, entry.OccurredOn, [new(entry, null, "ship")]),
                () => true);
            Require(log.Entries.Length == 1);
            var after = store.Read(owner);
            Require(archive.SequenceEqual(HangarArchive.Serialize(HangarArchive.FromSnapshot(after))));
            Require(publication.SequenceEqual(JsonSerializer.SerializeToUtf8Bytes(CommunityHangarPublication.Build(after), WebJson)));
        }
        finally { root.Delete(true); }
    }

    public static void VerifyNative(JsonElement result)
    {
        var parsed = result.GetProperty("parsed");
        var rows = parsed.GetProperty("entries").EnumerateArray().ToArray();
        Require(parsed.GetProperty("status").GetString() == "complete" && rows.Length == 6);
        Require(rows.Select(row => row.GetProperty("action").GetString()).SequenceEqual(
            new[] { "upgraded", "gifted", "reclaimed", "giftClaimed", "created", "unknown" }));
        Require(rows.Select(row => row.GetProperty("position").GetInt32())
            .SequenceEqual(new[] { 0, 2, 3, 4, 5, 6 }));
        Require(rows[0].GetProperty("pledgeKey").GetString() == One);
        Require(rows[0].GetProperty("fromTitle").GetString() == A && rows[0].GetProperty("toTitle").GetString() == B);
        Require(rows[1].GetProperty("itemTitle").GetString() == "Example Gifted Item - Test Label");
        Require(rows[2].GetProperty("itemTitle").GetString() == "Example Reclaimed Item - Test Label");
        Require(result.GetProperty("clearedAfterFinal").GetBoolean());
        var malformed = result.GetProperty("malformed");
        Require(malformed.GetProperty("status").GetString() == "unsupported");
        Require(malformed.GetProperty("entries").GetArrayLength() == 0);
        var malformedUpgrade = result.GetProperty("malformedUpgrade");
        Require(malformedUpgrade.GetProperty("status").GetString() == "unsupported");
        Require(malformedUpgrade.GetProperty("unrecognized").GetInt32() == 1);
        Require(malformedUpgrade.GetProperty("entries").GetArrayLength() == 0);
        var mixed = result.GetProperty("mixed");
        Require(mixed.GetProperty("status").GetString() == "complete");
        Require(mixed.GetProperty("unrecognized").GetInt32() == 1);
        Require(mixed.GetProperty("entries").EnumerateArray().Select(row => row.GetProperty("position").GetInt32())
            .SequenceEqual(new[] { 0, 2, 3, 4, 5, 6 }));
        MalformedHeadNeverPersists(mixed);
        var consumed = result.GetProperty("consumedOnly");
        Require(consumed.GetProperty("status").GetString() == "complete" &&
            consumed.GetProperty("entries").GetArrayLength() == 0);
        var categories = result.GetProperty("categories").GetProperty("entries").EnumerateArray().ToArray();
        Require(categories.Select(row => row.GetProperty("category").GetString())
            .SequenceEqual(new[] { "other", "none", "ship", "package" }));
        Require(categories.Select(row => row.TryGetProperty("itemTitle", out _))
            .SequenceEqual(new[] { false, false, true, true }));
        var sameDay = result.GetProperty("sameDay").GetProperty("entries").EnumerateArray().ToArray();
        Require(sameDay.Select(row => row.GetProperty("toTitle").GetString())
            .SequenceEqual(new[] { C, B, "Example Ship D" }));
        Require(sameDay.Select(row => row.GetProperty("position").GetInt32()).SequenceEqual(new[] { 0, 1, 0 }));
        Require(result.GetProperty("sameDayPages").EnumerateArray().Select(p => p.GetInt32()).SequenceEqual(new[] { 1, 2 }));
        var ambiguous = result.GetProperty("ambiguous").GetProperty("entries")[0];
        Require(ambiguous.GetProperty("action").GetString() == "unknown" &&
            ambiguous.GetProperty("pledgeKey").GetString() == One &&
            !ambiguous.TryGetProperty("toTitle", out _));
        PrivateFieldsAbsent(result.GetRawText());
        Require(!result.GetProperty("executedScript").GetBoolean());
        Require(result.GetProperty("incremental").GetProperty("entries").GetArrayLength() == 2);
        Require(result.GetProperty("incrementalPages").GetArrayLength() == 1);
        Require(result.GetProperty("capped").GetProperty("status").GetString() == "incomplete");
        Require(result.GetProperty("cappedPages").EnumerateArray().Select(p => p.GetInt32()).SequenceEqual(Enumerable.Range(1, 20)));
        Require(result.GetProperty("resumedPages").EnumerateArray().Select(p => p.GetInt32()).SequenceEqual(new[] { 21, 22 }));
        Require(result.GetProperty("resumed").GetProperty("status").GetString() == "complete");
        Require(result.GetProperty("unsupported").GetProperty("status").GetString() == "unsupported");
        Require(result.GetProperty("blocked").GetProperty("status").GetString() == "incomplete");
        Require(result.GetProperty("blocked").GetProperty("entries").GetArrayLength() == rows.Length);
        Require(result.GetProperty("blockedPages").GetArrayLength() == 1);
    }

    private static void MalformedHeadNeverPersists(JsonElement wire)
    {
        var root = Directory.CreateTempSubdirectory("sb-hangar-log-private-head-");
        try
        {
            using var test = new Harness();
            var owner = test.Owner.Account;
            var store = new LocalHangarStore(root.FullName, FixtureCatalog.Find);
            var snapshot = store.Save(owner, 0, "fixture",
                [new("876543210", 0, B, null, null), new(One, 0, B, null, null)], false, false);
            var batch = HangarLogBatch.Parse(wire, 1, "");
            Require(batch.Status == "complete");
            var log = store.SaveLog(owner, snapshot, new(), batch, () => true);
            Require(log.Cursor.Newest?.PledgeKey == One);
            foreach (var path in Directory.EnumerateFiles(root.FullName, "*.hangar-log*-v1.json", SearchOption.AllDirectories))
                PrivateFieldsAbsent(File.ReadAllText(path));
        }
        finally { root.Delete(true); }
    }

    private static void PrivateFieldsAbsent(string json)
    {
        // 时间戳是当前时钟，"1:27" 这类整点分钟会撞上禁用词，先去掉再查。
        json = System.Text.RegularExpressions.Regex.Replace(json,
            @"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})?", "");
        foreach (var forbidden in new[] { "ExampleHandle", "someone@example.invalid", "@", "EXAMPLEORDER1",
            "$", "order", "value", "900000001", "876543210", "receipt", "Example Flair", "Example Purchase Label", "Example Gift Item",
            "Example Unrelated Paint", "1:27", "2:28", "3:29", "4:30", "5:31", "6:32" })
            Require(!json.Contains(forbidden, StringComparison.OrdinalIgnoreCase));
    }

    private static void Require(bool condition, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!condition) throw new InvalidOperationException($"Unexpected hangar log fixture result (HangarLogTests.cs:{line}).");
    }
}
