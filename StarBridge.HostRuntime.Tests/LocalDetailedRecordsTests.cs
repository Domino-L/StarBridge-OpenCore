using System.Text.Json;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static class LocalDetailedRecordsTests
{
    private static readonly BridgeAccountContext Owner = new("test", "synthetic", "owner-a");
    private static readonly BridgeAccountContext Other = new("test", "synthetic", "owner-b");
    private static readonly DateTimeOffset Midnight = new(2027, 1, 1, 0, 0, 0, TimeSpan.Zero);

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Utc = Midnight;
        internal TimeZoneInfo Zone = TimeZoneInfo.Utc;
        public override DateTimeOffset GetUtcNow() => Utc;
        public override TimeZoneInfo LocalTimeZone => Zone;
    }

    internal static async Task Run()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-records-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            DailyBuckets();
            Retention();
            Store(root);
            await History(Path.Combine(root, "synthetic-history"));
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, recursive: true); }
    }

    private static void DailyBuckets()
    {
        var previous = new DateOnly(2026, 12, 31);
        var next = new DateOnly(2027, 1, 1);
        var utc = LocalRecordsRuntime.Split(Midnight.AddSeconds(-3), Midnight.AddSeconds(5), 8, TimeZoneInfo.Utc);
        Equal(true, utc.SequenceEqual([(previous, 3L), (next, 5L)]), "midnight, month and year");
        var west = TimeZoneInfo.CreateCustomTimeZone("west", TimeSpan.FromHours(-6), "west", "west");
        Equal((previous, 8L), LocalRecordsRuntime.Split(Midnight.AddSeconds(-3), Midnight.AddSeconds(5), 8, west).Single(),
            "same sample in a different machine time zone");
    }

    private static void Retention()
    {
        var old = new DateOnly(2024, 12, 1);
        var keep = new DateOnly(2026, 12, 1);
        var rows = new RecordsSnapshot();
        rows.OrganizationHistory.Add(new(old, "old", "existing"));
        rows.OrganizationHistory.AddRange(Enumerable.Range(0, 500).Select(i => new OrganizationRecord(keep, $"org-{i}", "existing")));
        rows.Trim(new(2027, 12, 31));
        Equal(500, rows.OrganizationHistory.Count, "organization retention at limit");
        Equal(true, rows.OrganizationHistory.All(row => row.Date == keep), "retain December 2026");
    }

    private static void Store(string root)
    {
        var time = new Clock();
        using (var records = new LocalRecordsRuntime(root, time, upgrade: true))
        {
            var initial = JsonSerializer.SerializeToElement(records.Settings(Owner, false));
            Equal("defaultOn", initial.GetProperty("choice").GetString(), "upgrade default");
            Equal(true, initial.GetProperty("noticePending").GetBoolean(), "upgrade notice");
            records.Settings(Owner, true, shown: true);
            records.Sample(Owner, Midnight.AddSeconds(-3), Midnight.AddSeconds(5), 8, ended: true);
            records.Count(Owner, "tradesBuy", receipt: "Synthetic-Trade-ABC");
            records.Count(Owner, "tradesBuy", receipt: "Synthetic-Trade-ABC");
            records.Room(Owner, 1, "Synthetic-Room-ABC", "org-1", "roomsJoined");
            time.Utc = time.Utc.AddSeconds(30);
            records.Room(Owner, 1, "Synthetic-Room-ABC", "org-1", heartbeat: true);
            var duringRoom = new LocalRecordsStore(root, Owner).Read();
            Equal(30L, duringRoom.Days.Single(row => row.Date == new DateOnly(2027, 1, 1))
                .Counts["roomSecondsEstimate"], "crash checkpoint");
            records.Room(Owner, 1, null, null, end: true);
            records.Overlay(Owner, 12);
            records.Organizations(Owner, ["org-1"]);
            records.Organizations(Owner, ["org-2"]);
            records.Achievements(Owner, [new(new(2026, 12, 3), "a-1", "starbridge"),
                new(new(2026, 12, 4), "scm-1", "scm")]);
            records.Achievements(Owner, [new(new(2027, 1, 2), "a-1", "starbridge"),
                new(new(2027, 1, 2), "a-2", "starbridge")]);
            var ship = new LocalHangarShip("instance", "Synthetic-Pledge-ABC", "Aurora MR", null, "2026-12-15", Midnight,
                Nickname: "Synthetic-Pilot-ABC", Notes: "198.51.100.42 shard-ABC price-paid-ABC");
            var before = new LocalHangarSnapshot(1, Midnight, "operation", [ship]);
            records.HangarRead(Owner, before);
            records.HangarSaved(Owner, before, before with { Revision = 2, Ships = [], FormerShips = [ship] });
            records.Count(Other, "tradesSell", receipt: "Synthetic-Trade-ABC");
            records.Flush();
            using var own = new LocalRecordsStore(root, Owner);
            var saved = own.Read();
            Equal(1L, saved.Days.Sum(row => row.Counts.GetValueOrDefault("tradesBuy")), "trade deduplication");
            Equal(8L, saved.Days.Sum(row => row.Counts.GetValueOrDefault("playtime")), "same whole seconds after splitting");
            Equal(12L, saved.Days.Sum(row => row.Counts.GetValueOrDefault("overlaySeconds")), "overlay sample");
            Equal(true, saved.OrganizationHistory.Select(row => row.Change).SequenceEqual(["existing", "joined", "left"]), "organization history");
            Equal(3, saved.Achievements.Count, "achievement snapshots only add new IDs");
            Equal(true, saved.Hangar.Select(row => row.Basis).SequenceEqual(["inferred", "recorded"]), "inferred and observed hangar");
            Equal(true, saved.Hangar[0].Ships == 1 && saved.Hangar[1].Ships == 0, "hangar additions and removals");
            using var other = new LocalRecordsStore(root, Other);
            Equal(0L, other.Read().Days.Sum(row => row.Counts.GetValueOrDefault("tradesBuy")), "account isolation");
            var path = Path.Combine(root, "gameplay-records-v1", own.OwnerHash, "records.jsonl");
            var bytes = File.ReadAllText(path);
            foreach (var forbidden in new[] { "Synthetic-Trade-ABC", "Synthetic-Room-ABC", "Synthetic-Pledge-ABC",
                "Synthetic-Pilot-ABC", "198.51.100.42", "shard-ABC", "price-paid-ABC" })
                Equal(false, bytes.Contains(forbidden, StringComparison.Ordinal), "private fields stay out of records");
            records.Settings(Owner, true, enabled: false);
            var off = File.ReadAllText(path);
            records.Count(Owner, "tradesSell");
            records.Overlay(Owner, 5);
            records.Sample(Owner, time.Utc, time.Utc.AddSeconds(5), 5, ended: true);
            records.Flush();
            Equal(off, File.ReadAllText(path), "off leaves existing record file byte for byte");
        }
        using (var reopened = new LocalRecordsRuntime(root, time, upgrade: true))
            Equal(false, JsonSerializer.SerializeToElement(reopened.Settings(Owner, false)).GetProperty("noticePending").GetBoolean(),
                "notice remains acknowledged after restart");
        using var fresh = new LocalRecordsRuntime(Path.Combine(root, "fresh"), time, upgrade: false);
        Equal(false, JsonSerializer.SerializeToElement(fresh.Settings(Owner, false)).GetProperty("noticePending").GetBoolean(),
            "fresh install does not show upgrade notice");
        Equal("off", JsonSerializer.SerializeToElement(fresh.Settings(Owner, false, enabled: false, firstUse: true))
            .GetProperty("choice").GetString(), "setup opt-out");
    }

    private static async Task History(string root)
    {
        if (!OperatingSystem.IsWindows()) return;
        var time = new Clock { Utc = new(2025, 1, 2, 0, 0, 10, TimeSpan.Zero) };
        var live = Path.Combine(root, "LIVE");
        var archives = Directory.CreateDirectory(Path.Combine(live, "logbackups")).FullName;
        var path = Path.Combine(live, "Game.log");
        File.WriteAllText(path, "");
        File.WriteAllText(Path.Combine(archives, "private-archive.log"),
            "<2025-01-01T23:59:50Z> nickname=\"Pilot_A\" playerGEID=123\n<2025-01-02T00:00:20Z> <SystemQuit> CSystem::Quit");
        using var records = new LocalRecordsRuntime(root, time, upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        var allowed = false;
        bool Apply(Action action) { if (!allowed) return false; action(); return true; }
        JsonElement Import(string action) => JsonSerializer.SerializeToElement(records.Import(
            Owner, action, () => allowed, () => true, path, "Pilot_A", Apply));
        Equal("consentMissing", Import("start").GetProperty("refused").GetString(), "import requires both choices");
        var accumulator = new GameplayTimeSampleCounter();
        accumulator.Observe(true, time.Utc.AddSeconds(-10));
        accumulator.Observe(false, time.Utc);
        records.Sample(Owner, time.Utc.AddSeconds(-10), time.Utc, accumulator.Seconds, ended: true);
        allowed = true;
        for (var repetition = 0; repetition < 3; repetition++)
        {
            if (repetition == 2)
            {
                File.Delete(Path.Combine(archives, "private-archive.log"));
                File.WriteAllText(Path.Combine(archives, "rotated.log"),
                    "<2025-01-01T23:59:45Z> nickname=\"Pilot_A\" playerGEID=123\n<2025-01-02T00:00:21Z> <SystemQuit> CSystem::Quit");
            }
            Import("start");
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            while (Import("status").GetProperty("running").GetBoolean())
                await Task.Delay(10, timeout.Token);
            var snapshot = store.Read();
            Equal(10L, snapshot.Days.Sum(row => row.Counts.GetValueOrDefault("history")), "archive clipped before first live interval");
            Equal(10L, snapshot.Days.Sum(row => row.Counts.GetValueOrDefault("playtime")), "live total remains independent of import");
            Equal(1, snapshot.Receipts.Count, "UTC coverage counted once after a partially overlapping rotation");
            Equal(10L, accumulator.Seconds, "recording and importing never rebase existing time");
        }
    }

    private static void Equal<T>(T expected, T actual, string message)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"Local detailed records: {message}, expected {expected}, got {actual}.");
    }
}
