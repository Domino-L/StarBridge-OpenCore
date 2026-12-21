using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Records;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class JournalReadTests
{
    private const string Monthly = "localRecords.journal.month";
    private const string History = "localRecords.journal.history";
    private const string Model = "ANVL_Arrow";
    private const string Place = "area04";
    private static readonly DateOnly LeapDay = new(2028, 2, 29);

    private sealed class Clock : TimeProvider
    {
        public override DateTimeOffset GetUtcNow() => new(2028, 2, 29, 18, 0, 0, TimeSpan.Zero);
        public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
    }

    private sealed class Fixture : IDisposable
    {
        private readonly DirectoryInfo _directory = Directory.CreateTempSubdirectory("starbridge-journal-");
        internal readonly LocalAccountTestHost Host = new();
        internal readonly AccountBridgeRuntime Runtime;
        internal string Root => _directory.FullName;
        internal BridgeAccountContext Owner => Host.CurrentContext!;

        internal Fixture() => Runtime = new(Host, achievementDataRoot: Root, backgroundTime: new Clock());

        internal void Seed(RecordsSnapshot data, LocalShipRecords? gameplay = null)
        {
            using var store = new LocalRecordsStore(Root, Owner);
            store.Acquire();
            store.WriteChoice(data);
            store.Write(data);
            // Deliberately leave projections absent. A journal read must not repair them.
            if (gameplay is not null) store.WriteShips(gameplay);
        }

        internal async Task<JsonElement> Read(string name, object? body = null)
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), Host.Generation,
                body ?? new { }, Owner);
            var response = (await Runtime.DispatchAsync(request)).Response;
            Check(response.Status == BridgeResponseStatuses.Ok && Host.NetworkCalls == 0, "local dispatch");
            return response.Payload;
        }

        internal Dictionary<string, byte[]> Files() => Directory.EnumerateFiles(Root, "*", SearchOption.AllDirectories)
            // The writer lease of the signed-in account stays open and holds no record data.
            .Where(path => !path.EndsWith(".lock", StringComparison.OrdinalIgnoreCase))
            .ToDictionary(path => Path.GetRelativePath(Root, path), File.ReadAllBytes);

        internal void Unchanged(Dictionary<string, byte[]> before)
        {
            var after = Files();
            Check(before.Count == after.Count && before.All(pair =>
                after.TryGetValue(pair.Key, out var bytes) && bytes.SequenceEqual(pair.Value)), "file set and bytes");
        }

        public void Dispose()
        {
            Runtime.Dispose();
            _directory.Delete(recursive: true);
        }
    }

    private static void Check(bool condition, string reason)
    {
        if (!condition) throw new InvalidOperationException(reason);
    }

    private static string? Text(JsonElement row, string field) => row.GetProperty(field).GetString();
    private static int Number(JsonElement row, string field) => row.GetProperty(field).GetInt32();
    private static bool Missing(JsonElement row, string field) => row.GetProperty(field).ValueKind == JsonValueKind.Null;
    private static JsonElement[] Rows(JsonElement row, string field) => row.GetProperty(field).EnumerateArray().ToArray();

    internal static async Task States()
    {
        using var f = new Fixture();
        foreach (var name in new[] { Monthly, History })
            Check(AccountBridgeRuntime.HandlesLocalRecords(name) &&
                AccountBridgeRuntime.AdvertisedCapabilities.Count(item => item == name) == 1, "routing and capability");
        await CompositeBridgeDispatcherTests.RoutesAccountRequests([Monthly, History]);
        var before = f.Files();
        var empty = await f.Read(Monthly);
        Check(Text(empty, "state") == "empty" && Text(empty, "month") == "2028-02" &&
            Text(empty, "today") == "2028-02-29" && Missing(empty, "firstRecordedDate") &&
            Missing(empty, "shipHoursSince") && Missing(empty.GetProperty("totals"), "playSeconds") &&
            Rows(empty, "days").Length == 0, "default month, no evidence");
        var history = await f.Read(History);
        Check(Text(history, "state") == "empty" && Rows(history, "months").Length == 0, "empty history");
        Check(!empty.GetProperty("shipCatalog").EnumerateObject().Any() &&
            !empty.GetProperty("placeCatalog").EnumerateObject().Any() &&
            !history.GetProperty("shipCatalog").EnumerateObject().Any(), "empty catalogs");
        foreach (var invalid in new object[] { new { month = "2028-02", extra = true }, new { month = 2 },
                     BridgePayload.KeepNulls(new { month = (string?)null }), new { month = "2028-2" }, new { month = "2028-13" },
                     new { month = "2028-02-01" }, new { month = "0000-01" } })
            Check(Text(await f.Read(Monthly, invalid), "state") == "unavailable", "invalid month body");
        Check(Text(await f.Read(History, new { month = "2028-02" }), "state") == "unavailable", "history fields");
        f.Unchanged(before);
        Check(!Directory.Exists(Path.Combine(f.Root, "gameplay-records-v1")), "no account directory");

        var setup = Path.Combine(f.Root, FirstUseLocalRecordsChoiceStore.FileName);
        File.WriteAllText(setup, "{");
        Check(Text(await f.Read(Monthly), "state") == "confirmationRequired", "unconfirmed device");
        var operation = Guid.NewGuid().ToString("N");
        new FirstUseLocalRecordsChoiceStore(f.Root).Write(false, operation, () => true);
        var completion = new FirstUseCompletionStore(f.Root);
        completion.Save(completion.Read(), operation, "local", null, null, () => true, logDeferred: true);
        before = f.Files();
        Check(Text(await f.Read(History), "state") == "off", "inherited opt out");
        f.Unchanged(before);
        f.Seed(new() { Choice = "off", Days = [new(LeapDay, new() { ["playtime"] = 17 })] });
        foreach (var name in new[] { Monthly, History })
        {
            var off = await f.Read(name);
            Check(Text(off, "state") == "off" && off.EnumerateObject().Count() == 1, "no disclosure while off");
        }
    }

    internal static async Task Month()
    {
        RestrictedSamples.RequireCityLocationCatalog();
        using var f = new Fixture();
        var day = new GameplayRecordDay(LeapDay)
        {
            Ships = [Model], Places = { [Place] = new(LeapDay, 2), ["entitymarker_123"] = new(LeapDay, 1) },
            Counts = { ["login"] = 1, ["quantumJumps"] = 3, ["destroy:collision"] = 1 },
            ShipBreakdown = new() { Complete = true }
        };
        day.ShipBreakdown.Models[Model] = new() { SecondsEstimate = 600, Boardings = 2, OwnDestroyed = 1 };
        day.ShipBreakdown.Models["passenger"] = new() { SecondsEstimate = 9999 };
        var gameplay = new LocalShipRecords { GameplayDays = { [LeapDay] = day } };
        gameplay.Instances["private-instance"] = new() { Model = Model, Label = 1 };
        f.Seed(new() { Days = [new(LeapDay, new() { ["playtime"] = 900, ["history"] = 300 })],
            Hangar = [new(LeapDay, 1, 1, null, "inferred", ["Arrow"], [])],
            Achievements = [new(null, "undated", "scm")] }, gameplay);
        await using var missions = new LocalMissionRecords(f.Root);
        using (var store = new LocalMissionRecordsStore(missions.DirectoryFor(f.Owner)!))
            store.Merge([new(Guid.NewGuid().ToString(), null, "private-contract", null,
                new Clock().GetUtcNow(), "live")], () => true);
        var before = f.Files();
        var month = await f.Read(Monthly, new { month = "2028-02" });
        var history = await f.Read(History);
        f.Unchanged(before);
        Check(Text(month, "state") == "ok" && Text(month, "firstRecordedDate") == "2028-02-29" &&
            Text(month, "shipHoursSince") == "2028-02-29", "known coverage");
        var totals = month.GetProperty("totals");
        Check(Number(totals, "playSeconds") == 1200 && Number(totals, "elapsedDays") == 29 &&
            Number(totals, "activeDays") == 1 && Number(totals, "missions") == 1 &&
            Number(totals, "shipsDestroyed") == 1 && Number(totals, "quantumJumps") == 3 &&
            Number(totals.GetProperty("longestDay"), "seconds") == 1200 &&
            Missing(totals, "downs") && Missing(totals, "achievements"), "leap month and unknown metrics");
        var ship = Rows(month, "ships").Single();
        Check(Text(ship, "modelId") == Model && Number(ship, "secondsEstimate") == 600 &&
            Number(ship, "boardings") == 2 && Number(ship, "destroyed") == 1 &&
            !ship.GetProperty("partial").GetBoolean(), "drive only, own destruction once");
        Check(Number(Rows(month, "places").Single(), "visits") == 2, "place visits");
        var arrow = month.GetProperty("shipCatalog").GetProperty(Model);
        var imageKey = HangarShipNames.Lookup(Model).ImageKey;
        Check(Text(arrow, "name") == "箭矢" && Text(arrow, "englishName") == "Arrow" &&
            Text(arrow, "image") == HangarShipNames.Image(imageKey) &&
            Text(arrow, "thumbnail") == HangarShipNames.Thumbnail(imageKey), "localized ship and verified media only");
        Check(history.GetProperty("shipCatalog").GetProperty(Model).GetRawText() == arrow.GetRawText() &&
            !history.TryGetProperty("placeCatalog", out _), "same top model presentation");
        var area = month.GetProperty("placeCatalog").GetProperty(Place);
        Check(Text(area, "name") == "04区" && Text(area, "englishName") == "Area04" &&
            Missing(area, "art"), "known location outside illustrated cities");
        var row = Rows(month, "days").Single();
        var moments = Rows(month, "moments");
        Check(row.EnumerateObject().Count(p => p.Name == "star") == 1 &&
            Text(row.GetProperty("star"), "kind") == "firstPlace" &&
            moments.Select(m => Text(m, "kind")).SequenceEqual(["firstPlace", "firstShip"]) &&
            Rows(row, "momentIds").Select(m => m.GetString()).SequenceEqual(moments.Select(m => Text(m, "id"))),
            "one star, no inferred addition or undated achievement");
        var summary = Rows(history, "months").Single();
        Check(Text(summary, "topModelId") == Model && Number(summary, "momentCount") == 2 &&
            Number(summary, "playSeconds") == 1200 && Number(summary, "activeDays") == 1, "same history");
        foreach (var forbidden in new[] { "private-instance", "private-contract", f.Owner.Subject,
                     f.Root, "passenger", "undated", "collision", "entitymarker_123" })
            Check(!month.GetRawText().Contains(forbidden) && !history.GetRawText().Contains(forbidden), "private data");
    }

    internal static async Task Highlights()
    {
        using var f = new Fixture();
        var feb = new DateOnly(2028, 2, 1);
        var old = feb.AddDays(-31);
        var data = new RecordsSnapshot
        {
            Hangar = [new(feb, 2, 2, null, "recorded", ["Arrow", "Gladius"], [])],
            Achievements = [new(feb, "explorer", "starbridge"), new(null, "unknown", "scm")]
        };
        var gameplay = new LocalShipRecords();
        gameplay.GameplayDays[old] = new(old) { Ships = [Model] };
        for (var n = -7; n <= 1; n++)
        {
            var date = feb.AddDays(n);
            data.Days.Add(new(date, new() { ["playtime"] = n < 0 ? 60 : 120 }));
            var day = gameplay.GameplayDays[date] = new(date);
            if (n >= -2) day.Places[Place] = new(feb.AddDays(-2), 1);
            if (n >= 0) day.Ships.Add(Model);
        }
        gameplay.GameplayDays[feb].Ships.Add("legacy");
        gameplay.GameplayDays[feb].Counts["shipSecondsEstimate"] = 90;
        gameplay.GameplayDays[feb].Counts["destroy:unknown"] = 2;
        gameplay.GameplayDays[feb.AddDays(1)].ShipBreakdown = new()
        {
            Complete = false, Models = { [Model] = new() { SecondsEstimate = 45, Boardings = 1 } }
        };
        f.Seed(data, gameplay);
        var month = await f.Read(Monthly);
        var catalog = month.GetProperty("shipCatalog");
        Check(catalog.EnumerateObject().Count() == 3 && Text(catalog.GetProperty("AEGS_Gladius"), "name") == "短剑",
            "include addition-only model, exclude achievement");
        var legacy = catalog.GetProperty("legacy");
        Check(Text(legacy, "name") == "legacy" && Text(legacy, "englishName") == "legacy" &&
            Missing(legacy, "image") && Missing(legacy, "thumbnail"), "retained model without name or assets");
        var days = Rows(month, "days");
        var ships = Rows(month, "ships");
        Check(Text(ships[0], "firstKnownDrive") == "2028-01-01" && Number(ships[0], "secondsEstimate") == 45 &&
            Number(ships[0], "activeDays") == 2 && ships[0].GetProperty("partial").GetBoolean() &&
            Missing(ships[1], "secondsEstimate") && Missing(ships[1], "boardings") && Missing(ships[1], "destroyed"),
            "no allocation of pre-upgrade time");
        Check(Text(month, "shipHoursSince") == "2028-02-02" && Number(days[0], "shipsDestroyed") == 2 &&
            Text(Rows(month, "places").Single(), "firstKnownVisit") == "2028-01-30", "older coverage");
        Check(Text(days[0].GetProperty("star"), "kind") == "firstShip", "first beats return");
        var moments = Rows(month, "moments");
        Check(moments.Count(m => Text(m, "kind") == "longestDay") == 1 &&
            moments.Count(m => Text(m, "kind") == "streakPlace") == 2 &&
            moments.Any(m => Text(m, "kind") == "achievement" && Text(m, "subjectId") == "explorer") &&
            moments.Any(m => Text(m, "kind") == "shipAdded" && Text(m, "subjectId") == LocalShipRecords.Model("Arrow")) &&
            moments.All(m => Text(m, "kind") != "streakOnline"), "prior records, streaks and known events");
        var january = await f.Read(Monthly, new { month = "2028-01" });
        Check(january.GetProperty("shipCatalog").EnumerateObject().Single().Name == Model, "only requested month");
        Check(Missing(Rows(january, "ships").Single(), "secondsEstimate") &&
            Rows(january, "moments").Count(m => Text(m, "kind") == "streakOnline" &&
                Text(m, "date") == "2028-01-31") == 1, "seventh day only");
        gameplay.GameplayDays[old].Ships.Add("legacy");
        // Move one timed day out of the streak, so the seventh day now crosses into February.
        data.Days[0] = new(old, new() { ["history"] = 30 });
        f.Seed(data, gameplay);
        var revised = await f.Read(Monthly);
        var star = Rows(revised, "days")[0].GetProperty("star");
        Check(Text(star, "kind") == "returnShip" && Number(star, "value") == 31, "return beats addition");
        Check(Text(Rows(revised, "moments").Single(m => Text(m, "kind") == "streakOnline"), "date") ==
            "2028-02-01", "cross-month day seven, no repeat on day eight");
        var history = Rows(await f.Read(History), "months");
        Check(Text(history[1], "topModelId") == Model && Number(history[0], "momentCount") ==
            Rows(revised, "moments").Length, "legacy tie by model, star-only return excluded");
    }

    internal static async Task Isolation()
    {
        using var f = new Fixture();
        f.Seed(new() { Days = [new(LeapDay, new() { ["history"] = 18 })] });
        var stale = BridgeEnvelope.Request(Monthly, "stale", f.Host.Generation, new { }, f.Owner);
        Check(Text(await f.Read(Monthly), "state") == "ok", "first account");
        f.Host.Switch();
        Check(Text((await f.Runtime.DispatchAsync(stale)).Response.Payload, "state") == "unavailable" &&
            Text(await f.Read(History), "state") == "empty", "switched owner");
        using var records = new LocalRecordsRuntime(f.Root, new Clock(), upgrade: false,
            withInventory: (_, _) => throw new InvalidOperationException("Unexpected inventory read"));
        var time = new Clock().GetUtcNow();
        records.Sample(f.Owner, time.AddSeconds(-10), time, 10, ended: false);
        var before = f.Files();
        var current = true;
        var live = JsonSerializer.SerializeToElement(records.Journal(f.Owner, false, null, () => null, () => current));
        Check(Number(live.GetProperty("totals"), "playSeconds") == 10, "include unflushed samples");
        var late = records.Journal(f.Owner, true, null, () => { current = false; return null; }, () => current);
        Check(Text(JsonSerializer.SerializeToElement(late), "state") == "unavailable", "drop late result");
        f.Unchanged(before);
    }

    internal static async Task Limits()
    {
        using var f = new Fixture();
        var data = new RecordsSnapshot();
        data.Hangar.Add(new(LeapDay, 1, 1, null, "recorded", ["Arrow"], []));
        for (var i = 0; i <= 120; i++)
            data.Days.Add(new(LeapDay.AddMonths(-i), new() { ["history"] = 1 }));
        var day = new GameplayRecordDay(LeapDay) { ShipBreakdown = new() { Complete = true } };
        for (var i = 0; i <= 200; i++)
        {
            var model = $"model-{i:D3}";
            day.Ships.Add(model);
            day.ShipBreakdown.Models[model] = new() { SecondsEstimate = i };
            day.Places[$"place-{i:D3}"] = new(LeapDay, i + 1);
        }
        f.Seed(data, new() { GameplayDays = { [LeapDay] = day } });
        var month = await f.Read(Monthly);
        var ships = Rows(month, "ships");
        var places = Rows(month, "places");
        var moments = Rows(month, "moments");
        Check(ships.Length == 200 && Text(ships[0], "modelId") == "model-200" &&
            places.Length == 200 && Text(places[0], "placeId") == "place-200", "rank before limiting");
        Check(moments.Length == 200 && Rows(Rows(month, "days").Single(), "momentIds")
            .Select(id => id.GetString()).SequenceEqual(moments.Select(m => Text(m, "id"))), "bounded references");
        var models = month.GetProperty("shipCatalog");
        var locations = month.GetProperty("placeCatalog");
        Check(models.EnumerateObject().Count() == 201 && models.TryGetProperty("model-000", out _) &&
            !models.TryGetProperty(Model, out _) && locations.EnumerateObject().Count() == 201,
            "include daily IDs beyond rankings, exclude truncated addition");
        var unknown = locations.GetProperty("place-000");
        Check(Text(unknown, "name") == "place-000" && Text(unknown, "englishName") == "place-000" &&
            Missing(unknown, "art"), "retained place without name or art");
        var result = await f.Read(History);
        Check(result.GetProperty("shipCatalog").EnumerateObject().Single().Name == "model-200", "top models only");
        var history = Rows(result, "months");
        Check(history.Length == 120 && Text(history[0], "month") == "2028-02" &&
            Text(history[^1], "month") == "2018-03" && Text(history[0], "topModelId") == "model-200",
            "newest 120 months");
    }

    internal static async Task PlaceArt()
    {
        RestrictedSamples.RequireCityLocationCatalog();
        using var f = new Fixture();
        var day = new GameplayRecordDay(LeapDay);
        var expected = new Dictionary<string, string?>
        {
            ["stanton3_area18"] = "area18", ["grimhex"] = "grimhex", ["nyx_levski"] = "levski",
            ["stanton1_lorville"] = "lorville", ["stanton4_newbabbage"] = "new-babbage",
            ["stanton2_orison"] = "orison", ["rr_p1_l2"] = null, ["unknown_stanton3_area18"] = null
        };
        foreach (var id in expected.Keys) day.Places[id] = new(LeapDay, 1);
        f.Seed(new(), new() { GameplayDays = { [LeapDay] = day } });
        var catalog = (await f.Read(Monthly)).GetProperty("placeCatalog");
        foreach (var (id, art) in expected)
            Check(Text(catalog.GetProperty(id), "art") == art, "exact supported place art: " + id);
    }
}
