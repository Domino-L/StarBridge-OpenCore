
using System.Text;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static partial class LocalDetailedGameplayRecordsTests
{
    internal static Task RawReaderReplay() => InDirectory(root =>
    {
        var (log, backups) = MakeLogs(root);
        var start = At.AddDays(-30);
        var joined = $"<SHUDEvent_OnNotification> Added notification \"joined channel 'Arrow : {Pilot}'\"";
        var live = new List<GameplayRecordChange>();
        var reader = new GameLogIdentityReader(new GameLogSessionTracker()) { DetailedRecords = new(live.Add, TimeZoneInfo.Utc) };
        var process = new GameProcessSession("running", log, start.AddSeconds(-1), "local-records-fixture");
        using (var header = File.Create(log))
        {
            header.Write([0xef, 0xbb, 0xbf]);
            header.Write(Encoding.UTF8.GetBytes(Row(start, "boot ").TrimEnd('\r', '\n')));
            header.Write([0xff, (byte)'\r', (byte)'\n']);
            header.Write(Encoding.UTF8.GetBytes(IdentityRow(start.AddSeconds(1))));
        }
        Require(reader.ReadCurrent(log, process, At).State == "identified", "real live reader followed identity");
        File.AppendAllText(log, Row(start.AddSeconds(2), joined, "\r"));
        reader.ReadCurrent(log, process, At);
        File.AppendAllText(log, Row(start.AddSeconds(3), $"SetDriver: Local client node acquiring control token for '{Model}_{Instance}'"));
        Require(reader.ReadCurrent(log, process, At).State == "identified", "live read across CR and CRLF");
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false);
        using var store = new LocalRecordsStore(root, Owner);
        runtime.Gameplay(Owner, live.ToArray(), Hangar(First), () => true, ended: true);
        Require(live.Any(item => item.Kind == "drive"), "live drove");
        var originalDrive = live.Single(item => item.Kind == "drive");
        live.Clear();
        var partial = Path.Combine(backups, "snapshot.log");
        File.Copy(log, partial);
        void ImportAndCompare()
        {
            var matched = false;
            GameplayHistoryScanner.ScanIntervals(log, Pilot, At, CancellationToken.None, _ => { },
                (_, _, _) => { }, TimeZoneInfo.Utc, batch =>
                {
                    foreach (var change in batch.Where(change => change.Kind == "drive" && change.At == originalDrive.At))
                    {
                        Require(change.Position == originalDrive.Position, "raw fingerprint and offset survived replay");
                        matched = true;
                    }
                    runtime.Gameplay(Owner, batch, Hangar(First), () => true, ended: true);
                });
            Require(matched, "archive replays the original live drive");
        }
        ImportAndCompare();
        File.AppendAllText(log, Row(start.AddSeconds(4),
            $"ClearDriver: Local client node releasing control token for '{Model}_{Instance}'"));
        reader.ReadCurrent(log, process, At);
        Require(live.Single(row => row.Kind == "drive").At == start.AddSeconds(4), "release read live");
        File.Move(log, Path.Combine(backups, "rotated.log"));
        File.WriteAllText(log, IdentityRow(start.AddSeconds(5)));
        ImportAndCompare();
        runtime.Gameplay(Owner, live.ToArray(), Hangar(First), () => true, ended: true);
        Require(reader.ReadCurrent(log, process, At).State == "identified", "new physical source recognized");
        var records = store.ReadShips();
        Require(records.Instances.Values.Single().Boardings == 1 && records.GameplayDays.Values.Single().Counts["ownShipBoardings"] == 1,
            "live and rotated import counted one boarding");
        // One receipt each: login (per day), board, boarding link, acquisition, release and the
        // release's ship-time estimate. Replays through live, partial and rotated files add none.
        Require(records.GameplayReceipts.Count == 6, "only login, board, boarding link, acquisition, release and its time");
    });

    internal static Task InventoryCommit() => InDirectory(root =>
    {
        var hangar = new LocalHangarStore(root);
        var first = new StarBridge.Core.Hangar.CollectedHangarShip("fixture-a", 0, "Arrow", null, null);
        var second = first with { PledgeKey = "fixture-b" };
        using var runtime = new LocalRecordsRuntime(root, new RecordingClock(), upgrade: false,
            withInventory: hangar.WithRecordsInventory);
        using var store = new LocalRecordsStore(root, Owner);
        var model = LocalShipRecords.Model(First)!;
        var sole = hangar.Save(Owner, 0, "initial", [first], false, false);
        var key = store.Digest("ship", model + "\n" + Instance);
        runtime.Gameplay(Owner, [new(At, "file:1", "drive", new(model, Instance, true), Category: model)],
            sole, () => true, ended: false);
        var two = hangar.Save(Owner, 1, "second", [first, second], false, false);
        runtime.Flush();
        Require(!store.ReadShips().Assignments.ContainsKey(key), "stale singleton could not assign");
        var removedId = two.Ships.Single(ship => ship.PledgeKey == second.PledgeKey).Id;
        var restoredSole = hangar.Save(Owner, 2, "remove", [first], false, false);
        var stale = runtime.Ship(Owner, "localRecords.ship.assign", removedId, "u-" + key, () => two, () => true);
        Require(JsonSerializer.SerializeToElement(stale, Json).GetProperty("refused").GetString() == "readOnly",
            "manual assignment rechecked former ship at commit");
        Require(store.ReadShips().Assignments[key] == restoredSole.Ships.Single().Id, "new complete hangar attached pending record");

        runtime.Ship(Owner, "localRecords.ship.unassign", restoredSole.Ships.Single().Id, "a-" + key,
            () => restoredSole, () => true);
        runtime.HangarRead(Owner, restoredSole);
        Require(store.ReadShips().Assignments.TryGetValue(key, out var explicitNull) && explicitNull is null,
            "manual unassignment survives reconciliation");
        runtime.Gameplay(Owner, [new(At, "file:2", "drive", new(model, "42", true), Category: model)], null, () => true, ended: true);
        var confirmedEmpty = hangar.Save(Owner, 3, "empty", [], false, true);
        JsonElement Summary(LocalHangarSnapshot? snapshot) =>
            JsonSerializer.SerializeToElement(runtime.Summary(Owner, true, null, null, null, snapshot), Json);
        Require(Summary(new(0, null, null, [])).GetProperty("offShipsCount").ValueKind == JsonValueKind.Null,
            "unsaved empty snapshot remains unknown");
        Require(Summary(confirmedEmpty).GetProperty("offShipsCount").GetInt32() == 1, "removed binding excluded");
        Require(Summary(confirmedEmpty).GetProperty("offShipsTop").GetArrayLength() == 1, "off-hangar top excludes removed binding");
        Require(store.ReadShips().Assignments.Values.Contains(restoredSole.Ships.Single().Id), "historical binding preserved");
    });

    internal static Task FileIsolationAndRecovery() => InDirectory(root =>
    {
        foreach (var file in new[] { "ships.json", "gameplay.jsonl", "legs.jsonl", "corrupt-ships" })
        {
            var branch = Path.Combine(root, file);
            var (log, backups) = MakeLogs(branch);
            var start = At.AddDays(-10);
            File.WriteAllText(log, "");
            File.WriteAllText(Path.Combine(backups, "past.log"), IdentityRow(start) + Row(start.AddMinutes(1), "end"));
            using var store = new LocalRecordsStore(branch, Owner);
            var dir = RecordDirectory(branch, store);
            var model = LocalShipRecords.Model(First)!;
            var target = Path.Combine(dir, file);
            using (var records = new LocalRecordsRuntime(branch, new RecordingClock(), upgrade: false))
            {
                if (file == "corrupt-ships")
                {
                    Directory.CreateDirectory(dir);
                    File.WriteAllText(Path.Combine(dir, "ships.json"), "{");
                    File.WriteAllText(Path.Combine(dir, "ships.json.bak"), "{");
                }
                records.Gameplay(Owner, [new(At, "fixture:1", "drive", new(model, Instance, true), Category: model)],
                    Hangar(First), () => true, ended: false);
                if (file != "corrupt-ships") Directory.CreateDirectory(target);
                records.Sample(Owner, At, At.AddSeconds(10), 10, ended: true);
                Require(store.Read().Days.Sum(row => row.Counts.GetValueOrDefault("playtime")) == 10, file + " W1 save");
                var import = records.Import(Owner, "start", () => true, () => true, log, Pilot, commit =>
                {
                    commit();
                    return true;
                });
                Require(JsonSerializer.SerializeToElement(import).GetProperty("running").GetBoolean(), "import started");
                WaitImport(records);
                Require(store.Read().Days.Sum(row => row.Counts.GetValueOrDefault("history")) == 60, file + " W1 history");
            }
            if (file is not ("gameplay.jsonl" or "legs.jsonl")) continue;
            Directory.Delete(target);
            File.WriteAllText(target, "{\"partial\":");
            using var reopened = new LocalRecordsRuntime(branch, new RecordingClock(), upgrade: false);
            reopened.Summary(Owner, true, null, null, null);
            Require(!File.ReadAllText(target).Contains("partial", StringComparison.Ordinal), file + " repaired on reopen");
            Require(store.ReadShips().Instances.Values.Single().Driven, "repair reused durable aggregate");
        }
    });

    internal static Task NoChannelAndCanonicalPlaces() => InDirectory(root =>
    {
        RestrictedSamples.RequireCityLocationCatalog();
        using var store = new LocalRecordsStore(root, Owner);
        var records = store.ReadShips();
        foreach (var year in new[] { 2025, 2026 })
        {
            var start = new DateTimeOffset(year, 10, 5, 0, 0, 0, TimeSpan.Zero);
            var tracker = new GameLogSessionTracker { DetailedRecords = new(change =>
                records.Apply(store, change, Hangar(First), TimeZoneInfo.Utc, "live"), TimeZoneInfo.Utc) };
            var sequence = 0L;
            void Emit(string body)
            {
                var at = start.AddSeconds(++sequence);
                var line = Row(at, body).TrimEnd('\r', '\n');
                tracker.DetailedSourceLine(Encoding.UTF8.GetBytes(line));
                tracker.Observe(line, offset: sequence, stamp: at, record: true);
            }
            Emit($"[Notice] nickname=\"{Pilot}\" playerGEID=42");
            Emit($"<RequestLocationInventory> Player[{Pilot}] requested inventory for Location[Area04]");
            Emit($"PLAYER_LOCATION player={Pilot} location=PartyMemberMarker_1234");
            if (year == 2025) Emit($"SetDriver: Local client node acquiring control token for '{Model}_{Instance}'");
            Emit($"<Player Selected Quantum Target - Local> | AUTH | {Model}_{Instance}[1]| Player has selected point OOC_Stanton_2_Crusader as their destination");
            Emit($"<Quantum Drive Arrived - Arrived at Final Destination> | AUTH | {Model}_{Instance}[1]| CSCItemNavigation::OnQuantumDriveArrived");
            Emit($"ClearDriver: Local client node releasing control token for '{Model}_{Instance}'");
            if (year == 2026) Emit($"Local client node received control token for '{Model}_{Instance}'");
            Emit($"PLAYER_LOCATION player={Pilot} location=Stanton2");
            Emit($"PLAYER_LOCATION player={Pilot} location=EntityMarker_4567");
            var daily = records.GameplayDays[DateOnly.FromDateTime(start.UtcDateTime)];
            Require(daily.Counts["quantumJumps"] == 1 && !daily.Counts.ContainsKey("ownShipBoardings"), "no invented owner");
            Require(daily.Places.Keys.ToHashSet().SetEquals(["area04", "stanton2"]), "catalog aliases only");
        }
        var ship = records.Instances.Values.Single();
        Require(ship.Driven && ship.FirstDriven == new DateOnly(2025, 10, 5) && ship.LastDriven == new DateOnly(2026, 10, 5),
            "driver dates without channel");
        Require(!ship.IsOwn && records.Assignments.Count == 0, "driver evidence does not claim hangar ownership");
        Require(records.Legs.Count == 2 && records.Legs.All(leg => leg.From == "area04" && leg.To == "stanton2"),
            "accepted same-instance arrival completes both variants");
        var legacy = records.GameplayDays.Last().Value;
        legacy.Places["ooc_stanton_2_crusader"] = new(legacy.Date.AddDays(-1), 4);
        legacy.Places["entitymarker_4567"] = new(legacy.Date, 1);
        legacy.Counts["quantum:entitymarker_4567"] = 1;
        Require(records.NormalizeStoredPlaces(), "old location fields normalized");
        Require(legacy.Places.Keys.ToHashSet().SetEquals(["area04", "stanton2"]) &&
            legacy.Places["stanton2"].Visits == 5 && !legacy.Counts.ContainsKey("quantum:entitymarker_4567"),
            "legacy aliases merge and display-only locations are dropped");
    });

    internal static Task StableLabelsAndRetention() => InDirectory(root =>
    {
        var day = DateOnly.FromDateTime(At.UtcDateTime);
        var model = LocalShipRecords.Model(First)!;
        var records = new LocalShipRecords();
        records.ObserveOwn("later", model, Hangar(), day, deferAssignment: true);
        records.ObserveOwn("earlier", model, Hangar(), day.AddDays(-3), deferAssignment: true)!.Drive(day.AddDays(-3));
        records.IssueLabels();
        var label = records.Instances["earlier"].Label;
        Require(label < records.Instances["later"].Label, "first issuance by first observed day");
        records.ObserveOwn("later", model, Hangar(), day.AddDays(-5), deferAssignment: true);
        // Most recently driven, so the re-added "earlier" evicts a filler, not this one.
        records.Instances["later"].Drive(day.AddDays(1));
        for (var i = 0; i < LocalShipRecords.InstanceLimit - 1; i++)
            records.ObserveOwn("filler-" + i, model, Hangar(), day)!.Drive(day);
        Require(!records.Instances.ContainsKey("earlier"), "older record evicted");
        using var store = new LocalRecordsStore(root, Owner);
        store.Acquire();
        store.WriteShips(records);
        records = store.ReadShips();
        Require(records.ObserveOwn("earlier", model, Hangar(), day)!.Label == label, "evicted ref reuses label after reopen");
        Require(records.Instances["later"].Label == label + 1, "accepted older evidence cannot renumber");
        records.GameplayReceipts["old"] = day.AddYears(-11);
        records.GameplayReceipts["new"] = day;
        records.TrimGameplay(day);
        Require(records.GameplayReceipts.Keys.SequenceEqual(["new"]), "receipt compaction keeps retained dates");
        Require(!records.Apply(store, new(At.AddYears(-11), "file:date", "login"), null,
            TimeZoneInfo.Utc, "import", oldest: records.ReceiptBoundary(day)), "expired replay cannot restore counters");
    });

    private static (string Log, string Backups) MakeLogs(string root)
    {
        var live = Path.Combine(root, "LIVE");
        var archives = Path.Combine(live, "logbackups");
        Directory.CreateDirectory(archives);
        return (Path.Combine(live, "Game.log"), archives);
    }

    private static string IdentityRow(DateTimeOffset at) => Row(at, $"[Notice] nickname=\"{Pilot}\" playerGEID=42");
    private static string Row(DateTimeOffset at, string body, string ending = "\r\n") => $"<{at:yyyy-MM-ddTHH:mm:ss.fffZ}> {body}{ending}";
    private static string RecordDirectory(string root, LocalRecordsStore store) => Path.Combine(root, "gameplay-records-v1", store.OwnerHash);

    private sealed class RecordingClock : TimeProvider
    {
        public override DateTimeOffset GetUtcNow() => At.AddHours(1);
        public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
    }

    private static void WaitImport(LocalRecordsRuntime records)
    {
        Require(SpinWait.SpinUntil(() => !JsonSerializer.SerializeToElement(records.Import(
            Owner, "status", () => true, () => true, null, null, _ => false)).GetProperty("running").GetBoolean(),
            TimeSpan.FromSeconds(10)), "import finished");
    }


    internal static Task LateCommitAndBatchBoundaries() => InDirectory(root =>
    {
        foreach (var boundary in new[] { "stop", "switch", "off", "batches" })
        {
            var branch = Path.Combine(root, boundary);
            var (log, backups) = MakeLogs(branch);
            var archive = Path.Combine(backups, "older.log");
            var start = At.AddDays(-7);
            File.WriteAllText(log, "");
            var rows = Enumerable.Range(1, 1026).Select(i => Row(start.AddSeconds(i),
                $"ClearDriver: Local client node releasing control token for '{Model}_{Instance}'"));
            File.WriteAllText(archive, IdentityRow(start) + string.Concat(rows));
            using var entered = new ManualResetEventSlim();
            using var release = new ManualResetEventSlim();
            using var completed = new ManualResetEventSlim();
            var gate = new object();
            var owner = Owner;
            var generation = 1L;
            using var runtime = new LocalRecordsRuntime(branch, new RecordingClock(), upgrade: false,
                commitGate: gate, isCurrentOwner: candidate => candidate == owner);
            var commits = 0;
            var result = runtime.Import(Owner, "start", () => true, () => generation == 1, log, Pilot, apply =>
            {
                Interlocked.Increment(ref commits);
                if (boundary == "batches") { apply(); return true; }
                entered.Set();
                try
                {
                    if (!release.Wait(TimeSpan.FromSeconds(10))) return false;
                    apply();
                    return true;
                }
                finally { completed.Set(); }
            });
            Require(JsonSerializer.SerializeToElement(result).GetProperty("running").GetBoolean(), "historical job started");
            using var store = new LocalRecordsStore(branch, Owner);
            if (boundary == "batches")
            {
                WaitImport(runtime);
                Require(commits == 4 && store.ReadShips().GameplayReceipts.Count == 1027, "three W2 commits and one W1 commit");
                Require(store.Read().Days.Sum(row => row.Counts.GetValueOrDefault("history")) == 1026, "full archive duration");
                continue;
            }
            Require(entered.Wait(TimeSpan.FromSeconds(10)), boundary + " held delayed batch");
            try
            {
                lock (gate)
                {
                    if (boundary == "stop") runtime.Stop();
                    else if (boundary == "off") runtime.Settings(Owner, true, enabled: false);
                    else
                    {
                        owner = Owner with { Subject = "next-owner" };
                        runtime.OwnerChanged(owner, ++generation);
                    }
                }
            }
            finally { release.Set(); }
            Require(completed.Wait(TimeSpan.FromSeconds(10)), boundary + " attempted late commit");
            Require(SpinWait.SpinUntil(() =>
            {
                try { using var file = File.Open(archive, FileMode.Open, FileAccess.Read, FileShare.None); return true; }
                catch (IOException) { return false; }
            }, TimeSpan.FromSeconds(10)), "scanner released archive");
            Require(!store.HasShips && store.Read().Days.Count == 0, boundary + " discarded late W1 and W2 writes");
        }
    });

    internal static async Task SerializedBridgeFixture()
    {
        var root = Directory.CreateTempSubdirectory("starbridge-record-wire-");
        try
        {
            var host = new RecordingHost();
            var hangar = new LocalHangarStore(root.FullName);
            var inventory = hangar.Save(Owner, 0, "wire", [new("wire-fixture", 0, "Arrow", null, null)], false, false);
            var shipId = inventory.Ships.Single().Id;
            var model = LocalShipRecords.Model(First)!;
            using (var store = new LocalRecordsStore(root.FullName, Owner))
            {
                store.Acquire();
                var records = store.ReadShips();
                records.ObserveOwn(store.Digest("ship", model + "\n" + Instance), model, inventory)!.Drive(new(2026, 11, 24));
                store.WriteGameplay(records);
            }
            using var runtime = new AccountBridgeRuntime(host, localHangar: hangar, achievementDataRoot: root.FullName);
            var pair = InMemoryBridgeConnection.CreatePair();
            await using var client = pair.Left;
            await using var server = pair.Right;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            await using var requests = server.ReadAllAsync(timeout.Token).GetAsyncEnumerator();
            await using var responses = client.ReadAllAsync(timeout.Token).GetAsyncEnumerator();
            using var fixture = JsonDocument.Parse(File.ReadAllText(FindFixture()));
            async Task<JsonElement> Call(string name, object body)
            {
                var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), host.Generation, body, Owner);
                await client.SendAsync(request, timeout.Token);
                Require(await requests.MoveNextAsync() && !ReferenceEquals(request, requests.Current), "decoded wire request");
                await server.SendAsync((await runtime.DispatchAsync(requests.Current, timeout.Token)).Response, timeout.Token);
                Require(await responses.MoveNextAsync(), "wire response");
                var response = responses.Current;
                Require(response.Status == "ok" && response.CorrelationId == request.CorrelationId, name + " round trip");
                return response.Payload;
            }
            var ok = await Call("localRecords.ship.read", new { shipId });
            // The fixture includes a visited-place number in these views.
            Require(ok.GetProperty("record").GetProperty("flown").GetBoolean(), "real stored flight response");
            Require(ok.GetProperty("unassigned").GetArrayLength() == 0, "empty unassigned round trip");
            var assigned = ok.GetProperty("assignedRefs")[0].GetString();
            VerifyShape(fixture.RootElement.GetProperty("neverFlown"),
                await Call("localRecords.ship.unassign", new { shipId, @ref = assigned }));
            var unassigned = await Call("localRecords.ship.read", new { shipId });
            var reference = unassigned.GetProperty("unassigned")[0].GetProperty("ref").GetString();
            var again = await Call("localRecords.ship.assign", new { shipId, @ref = reference });
            Require(again.GetProperty("assignedRefs")[0].GetString() == assigned, "ship mutators preserve round-trip references");
            hangar.Save(Owner, 1, "wire-remove", [], false, true);
            var removed = await Call("localRecords.ship.read", new { shipId });
            Require(removed.GetProperty("state").GetString() == "ok" && removed.GetProperty("readOnly").GetBoolean(),
                "former ship response");
            VerifyShape(fixture.RootElement.GetProperty("off"), await AfterDisable());
            Require(host.RemoteCalls == 0, "local bridge made no remote calls");

            async Task<JsonElement> AfterDisable()
            {
                await Call("localRecords.setEnabled", new { enabled = false });
                return await Call("localRecords.ship.read", new { shipId });
            }
        }
        finally { root.Delete(recursive: true); }
    }

    private sealed class RecordingHost : IAccountBridgeHost
    {
        public long Generation => 1;
        public BridgeAccountContext? CurrentContext => Owner;
        public event Action<long>? AccountChanged { add { } remove { } }
        internal int RemoteCalls;
        private Task<T> Unexpected<T>()
        {
            RemoteCalls++;
            return Task.FromException<T>(new InvalidOperationException("Unexpected remote request in local records fixture."));
        }
        public Task<AccountBridgeSessionProjection> GetCurrentAsync(CancellationToken token) => Unexpected<AccountBridgeSessionProjection>();
        public Task<AccountBridgeSessionProjection> LoginAsync(CancellationToken token) => Unexpected<AccountBridgeSessionProjection>();
        public Task CancelLoginAsync() => Unexpected<bool>();
        public Task LogoutAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<bool>();
        public Task<AccountBridgeProfileProjection> GetProfileAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<AccountBridgeProfileProjection>();
        public Task<PersonalProfileDocumentContract> GetPersonalProfileAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<PersonalProfileDocumentContract>();
        public Task<PersonalProfileDocumentContract> UpdatePersonalProfileAsync(BridgeAccountContext context, PersonalProfilePresentationUpdateContract patch, CancellationToken token) => Unexpected<PersonalProfileDocumentContract>();
        public Task<AccountBridgeOfficialFleetProjection> GetOfficialFleetAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<AccountBridgeOfficialFleetProjection>();
        public Task<AccountBridgeCompatibilityProjection> GetCompatibilityStateAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeCompatibilityProjection> LinkLegacyAccountAsync(BridgeAccountContext context, AccountBridgeLegacyCredential? proof, CancellationToken token) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeProfileProjection> PatchPreferencesAsync(BridgeAccountContext context, AccountBridgePreferencePatch patch, CancellationToken token) => Unexpected<AccountBridgeProfileProjection>();
        public Task<bool> ClearProfileCacheAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<bool>();
        public Task<AccountBridgeIdentityProjection> GetGameIdentityPolicyAsync(BridgeAccountContext context, CancellationToken token) => Unexpected<AccountBridgeIdentityProjection>();
    }
}
