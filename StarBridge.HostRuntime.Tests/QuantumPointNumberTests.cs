using StarBridge.Core.Events;
using StarBridge.Core.Locations;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.HostRuntime.Support;

/// <summary>5.0 target numbers (D970). Real line shapes; every number and name is invented.</summary>
internal static class QuantumPointNumberTests
{
    private static readonly DateTimeOffset Start = DateTimeOffset.Parse("2026-12-01T12:00:00Z");
    private const string Hub = "900000000011", Unnamed = "900000000022", PlanetId = "900000000033";
    private const string HubName = "Fixture Hub ABC-000";
    private const string HubPlace = "location_ht_a_fixture_xl_000_hub_core (" + HubName + ")";
    private const string PlanetLine = "[Notice] <Planet CPU Maps Loaded> Planet 'stanton1' (entity " + PlanetId +
        ") CPU maps: splat 1x1 CRC 0x1 [Team_PlanetTech][Planet]";
    private const string HubLine = "[Notice] <InitializeSlotMetadata_Success> Harvestable Slot Host [" + HubPlace + "][" +
        Hub + "] has sucessfully found metadata for [1] slots. [Team_CGP2][Harvestable]";
    private static void Check(bool yes, string reason) { if (!yes) throw new Exception(reason); }
    private static string Select(string target) =>
        $"<Player Selected Quantum Target - Local> | NOT AUTH | TEST_Voyager_10101[1]| Player has selected point {target} as their destination";
    private const string Arrived = "<Quantum Drive Arrived - Arrived at Final Destination> | NOT AUTH | TEST_Voyager_10101[1]|CSCItemNavigation::OnQuantumDriveArrived";

    private sealed class Fixture : IDisposable
    {
        private readonly string _root = Path.Combine(Path.GetTempPath(), "sb-quantum-number-" + Guid.NewGuid().ToString("N"));
        private readonly GameLogJournalBatch _batch;
        internal readonly LocalGameEventJournal Journal;
        internal readonly GameLogSessionTracker Tracker;
        internal Fixture()
        {
            Journal = new(Path.Combine(_root, "local-event-log.json"), () => Start);
            Journal.Load();
            _batch = new(Journal);
            Tracker = new(_batch);
            _batch.BeginRead();
            Line("nickname=\"FixturePilot\" playerGEID=12345");
            Line("<Join PU> connected shard[pub_sc_fixture_use1_111]");
            _batch.Complete(() => true);
        }
        private void Line(string body, double minutes = 0) =>
            Tracker.Observe($"<{Start.AddMinutes(minutes):O}> {body}", live: true, stamp: Start.AddMinutes(minutes));
        internal void Read(params string[] lines)
        {
            _batch.BeginRead();
            for (var i = 0; i < lines.Length; i++) Line(lines[i], i * 0.1);
            _batch.Complete(() => true);
        }
        internal string? Target => Tracker.Snapshot(Start.AddMinutes(1)).Location.ArrivalTargetCode;
        internal bool Shows(string text) => Journal.Entries.Any(e => e.Title.Contains(text, StringComparison.Ordinal));
        internal void NoNumbers() => Check(!Journal.Entries.Any(e => (e.Title + e.Detail).Contains("9000000000")),
            "a target number never reaches the local history");
        public void Dispose()
        {
            Journal.FlushAsync().GetAwaiter().GetResult();
            Journal.Dispose();
            if (Directory.Exists(_root)) Directory.Delete(_root, true);
        }
    }

    internal static Task Run()
    {
        Numbers();
        Unknown();
        HubNamedOnArrival();
        PlanetNamedBefore();
        NewLogForgets();
        WrittenNames();
        OldHistory();
        OldFileKeepsItsText();
        return Task.CompletedTask;
    }

    private static void Numbers()
    {
        foreach (var number in new[] { "900000000", Unnamed, " " + Unnamed + " ", "90000000000000000000" })
            Check(QuantumPointNumber.Is(number) && QuantumPointNumber.Named(number) is null, "bare number: " + number);
        foreach (var other in new[] { null, "", "12345678", "900000000000000000000", "Area04", "Stanton1", "LOC_900000000022", "MISSION_QT_Quantum_Beacon_926102885050" })
            Check(!QuantumPointNumber.Is(other) && QuantumPointNumber.Named(other) == other, "not a bare number: " + other);
        Check(GameLogSessionTracker.MightContainEvidence(PlanetLine) && GameLogSessionTracker.MightContainEvidence(HubLine),
            "naming lines pass the reader's cheap filter");
    }

    private static void Unknown()
    {
        using var f = new Fixture();
        f.Read(Select(Unnamed), Arrived);
        Check(f.Shows("设置导航目标：未知地点"), "unnamed target reads as an unknown place");
        Check(f.Shows("已结束量子航行，等待当前位置确认"), "unnamed arrival uses the existing wording");
        Check(f.Tracker.Snapshot(Start.AddMinutes(1)).Location.ArrivalPendingConfirmation && f.Target is null,
            "arrival stays pending and the number is not published");
        f.NoNumbers();
    }

    private static void HubNamedOnArrival()
    {
        using var f = new Fixture();
        f.Read(Select(Hub), HubLine, Arrived);
        Check(f.Shows("设置导航目标：未知地点") && f.Shows("已抵达导航目标：" + HubName), "the hub is named once the log names it");
        Check(f.Target == HubName, "published target is the name, never the internal code or number");
        f.NoNumbers();
        using var late = new Fixture();
        late.Read(Select(Hub), Arrived, HubLine);
        Check(late.Target == HubName, "a name written after arrival still reaches the current state");
    }

    private static void PlanetNamedBefore()
    {
        using var f = new Fixture();
        f.Read(PlanetLine, Select(PlanetId), Arrived);
        f.NoNumbers();
        if (!GameLogLocationCatalogTests.HasPack) { Check(f.Target is null, "a code the catalog lacks is not shown"); return; }
        Check(f.Target?.Equals("stanton1", StringComparison.OrdinalIgnoreCase) == true, "planet number resolves to the catalog code");
        Check(GameplayLogObservation.Place(f.Target) is { System: "Stanton" }, "records accept the planet code");
        Check(!f.Shows("设置导航目标：未知地点") && f.Shows("已抵达导航目标："), "planet shows its catalog name");
    }

    private static void NewLogForgets()
    {
        using var f = new Fixture();
        f.Read(HubLine);
        f.Tracker.Reset();
        f.Read("nickname=\"FixturePilot\" playerGEID=12345", "<Join PU> connected shard[pub_sc_fixture_use1_111]", Select(Hub), Arrived);
        Check(f.Target is null && !f.Shows(HubName), "numbers from an earlier log never name a new one");
    }

    private static void WrittenNames()
    {
        var index = GameLogLocationNameIndex.Load(null);
        Check(index.Find(HubPlace) is { EnglishName: HubName, ChineseName: null }, "an unlisted hub shows the log's own name");
        Check(index.Find("测试站 (Fixture Station)") is { EnglishName: "Fixture Station", ChineseName: "测试站" }, "written bilingual name");
        foreach (var other in new[] { "Fixture Station (Old)", "location_a_b", "location_a_b ()", "a_b (c (d))" })
            Check(index.Find(other) is null, "not a written place name: " + other);
        Check(index.FindCanonicalCode(HubPlace) is null && GameplayLogObservation.Place(HubPlace) is null,
            "a written name is display only, not a catalog identity");
    }

    private static void OldFileKeepsItsText()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-quantum-old-" + Guid.NewGuid().ToString("N"));
        try
        {
            var path = Path.Combine(root, "local-event-log.json");
            var old = "甲 设置导航目标：" + Unnamed;
            using (var journal = new LocalGameEventJournal(path, () => Start))
            {
                journal.Load();
                journal.Append("location", "PlayerNavigationTargetChanged", old, "原始导航目标：" + Unnamed, occurredAt: Start.AddMinutes(-5));
                journal.FlushAsync().GetAwaiter().GetResult();
            }
            using (var journal = new LocalGameEventJournal(path, () => Start))
            {
                journal.Load();
                journal.Append("server", "ServerJoined", "已连接游戏服务器", occurredAt: Start);
                journal.FlushAsync().GetAwaiter().GetResult();
                Check(!LocalGameEventJournal.FormatExport(journal.Entries).Contains(Unnamed), "export leaves the number out");
            }
            foreach (var file in new[] { path, path + ".bak" })
            {
                using var stored = System.Text.Json.JsonDocument.Parse(File.ReadAllText(file));
                Check(Strings(stored.RootElement).Contains(old), "a later write keeps the stored text: " + Path.GetFileName(file));
            }
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        static IEnumerable<string> Strings(System.Text.Json.JsonElement value) => value.ValueKind switch
        {
            System.Text.Json.JsonValueKind.String => [value.GetString()!],
            System.Text.Json.JsonValueKind.Array => value.EnumerateArray().SelectMany(Strings),
            System.Text.Json.JsonValueKind.Object => value.EnumerateObject().SelectMany(p => Strings(p.Value)),
            _ => []
        };
    }

    private static void OldHistory()
    {
        LocalEventEntry Entry(string title, string detail, string category = "location") =>
            new("fixture", Start, category, "PlayerNavigationTargetChanged", title, detail);
        var target = LocalGameEventPresentation.WithoutPointNumbers(Entry("甲 设置导航目标：" + Unnamed, "原始导航目标：" + Unnamed));
        Check(target.Title == "甲 设置导航目标：未知地点" && target.Detail == "", "old target entry");
        var route = LocalGameEventPresentation.WithoutPointNumbers(Entry("甲 设置导航：微科星 → " + Unnamed, "原始地点标识：A · 原始导航目标：" + Unnamed));
        Check(route.Title == "甲 设置导航：微科星 → 未知地点" && route.Detail == "原始地点标识：A", "old route entry");
        var arrival = LocalGameEventPresentation.WithoutPointNumbers(Entry("甲 已抵达导航目标：" + Unnamed + "，等待当前位置确认", ""));
        Check(arrival.Title == "甲 已结束量子航行，等待当前位置确认", "old arrival entry");
        foreach (var kept in new[] { Entry("甲 设置导航目标：量子信标", "原始导航目标：MISSION_QT_Quantum_Beacon_926102885050"),
            Entry("甲 设置导航目标：" + Unnamed, "", "contract") })
            Check(LocalGameEventPresentation.WithoutPointNumbers(kept) == kept, "other entries stay as written");
    }
}
