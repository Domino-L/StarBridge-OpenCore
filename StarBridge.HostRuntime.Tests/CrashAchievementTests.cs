using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;

internal static partial class CityAchievementTests
{
    internal static async Task CrashRun()
    {
        const string line = Stamp + "[Notice] <FatalCollision> Fatal Collision occured for vehicle TEST_Voyager_10101 " +
            "[Part: body, Pos: x: 0, y: 0, z: 0, Zone: Fixture, PlayerPilot: 1] after hitting entity: Test [Zone: Fixture]. " +
            "Hit Pos: ..., Distance: 1, Relative Vel: ..., Collider [Id: 2, Name: Test, PhysType: 1, Entity: Test, " +
            "LocalExtents: ...], LastFrameTime (ms): 1 [Team_LiveExperience]\n" +
            Stamp + "<Vehicle Control Flow> ClearDriver: Local client node releasing control token for 'TEST_Voyager_10101'\n";
        // Exercise the catalog join even when the build omits restricted data.
        const string names = """
            {"schemaVersion":1,"entries":[
              {"runtimeId":"TMBL_Cyclone","englishName":"Cyclone","chineseName":"测试车","aliases":[]},
              {"runtimeId":"AEGS_Avenger_Titan","englishName":"Avenger Titan","chineseName":"测试船","aliases":[]}
            ]}
            """;
        const string header = "英文飞船名\t中文飞船名\t规格\t定位\t隐藏标签\n";
        var catalog = new StarBridge.Core.Ships.ShipPresentationCatalog(names, header +
            "Cyclone\t测试车\t小型\tGround / Exploration\t\nAvenger Titan\t测试船\t小型\tTransport\t\n");
        var tagged = new StarBridge.Core.Ships.ShipPresentationCatalog(names, header +
            "Cyclone\t测试车\t小型\tIndustrial / Mining\tvehicle\n");
        Require(tagged.IsKnownNonShip("TMBL_Cyclone") &&
            !new StarBridge.Core.Ships.ShipPresentationCatalog(names, null).IsKnownNonShip("TMBL_Cyclone"),
            "explicit vehicle tag required when role is inconclusive");
        foreach (var sample in FatalCollisionFixture.Cases)
        {
            var tracker = new StarBridge.HostRuntime.Presence.GameLogSessionTracker
                { IsKnownNonShip = catalog.IsKnownNonShip };
            var count = 0;
            tracker.FatalCollision += _ => count++;
            tracker.Observe(Identity.TrimEnd(), live: true);
            tracker.Observe(Join.TrimEnd(), live: true);
            if (sample.LocalVehicle is { } local)
                tracker.Observe(Stamp + $"<Calculate Route> | AUTH | {local}[1]|CSCItemNavigation::CalculateRoute", live: true);
            tracker.Observe(sample.Line, live: true);
            tracker.Observe(sample.Release, live: true);
            Require(count == (sample.Accepted ? 1 : 0), "tracked collision " + sample.Instance);
        }
        const string modelA = "AEGS_Avenger_Titan";
        const string modelB = "ANVL_Lightning_F8C";
        const string channelB = "Lightning F8C";
        Require(StarBridge.HostRuntime.Presence.GameShipNames.FindRuntimeIdentity(channelB)?.RuntimeId == modelB,
            "channel B must resolve through the bundled ship name pack");
        const string driveA = Stamp + $"SetDriver: Local client node accepted '{modelA}_91001'";
        const string driveB = Stamp + $"SetDriver: Local client node accepted '{modelB}_91002'";
        const string joinB = Stamp + $"<SHUDEvent_OnNotification> Added notification \"You joined channel '{channelB} : Pilot_A'\"";
        const string weakB = Stamp + $"<Calculate Route> | AUTH | {modelB}_91001[1]|CSCItemNavigation::CalculateRoute";
        var crashA = new FatalCollisionFixture(modelA, "91001", null, true);
        var crashB = new FatalCollisionFixture(modelB, "91002", null, true);
        var wrongModel = new FatalCollisionFixture(modelB, "91001", null, false);
        foreach (var scenario in new (string Name, string[] Signals, (FatalCollisionFixture Fixture, int Count)[] Crashes)[]
        {
            ("driver B replaces stale A after channel join", [joinB, driveB], [(crashB, 1), (crashA, 1)]),
            ("channel B invalidates A before driver B", [joinB], [(crashA, 0)]),
            ("weak B with A's instance preserves A", [weakB], [(crashA, 1), (wrongModel, 1)])
        })
        {
            var tracker = new StarBridge.HostRuntime.Presence.GameLogSessionTracker
                { IsKnownNonShip = catalog.IsKnownNonShip };
            var count = 0;
            tracker.FatalCollision += _ => count++;
            tracker.Observe(Identity.TrimEnd(), live: true);
            tracker.Observe(Join.TrimEnd(), live: true);
            tracker.Observe(driveA, live: true);
            foreach (var signal in scenario.Signals)
                tracker.Observe(signal, live: true);
            foreach (var collision in scenario.Crashes)
            {
                tracker.Observe(collision.Fixture.Line, live: true);
                tracker.Observe(collision.Fixture.Release, live: true);
                Require(count == collision.Count, $"{scenario.Name}: expected {collision.Count}, got {count} after {collision.Fixture.Line}");
            }
        }
        using (var known = new Harness())
        {
            var accepted = 0;
            known.Game.FatalCollision += _ => accepted++;
            known.Select();
            known.Game.Sample();
            known.Append(Stamp + "<Calculate Route> | AUTH | TEST_Voyager_10101[1]|CSCItemNavigation::CalculateRoute\n");
            known.Append(line.Replace("10101", "20202") + line.Replace("Voyager", "Rover") +
                line.Replace("Voyager", "voyager") + line.Replace("TEST_Voyager_10101", "") +
                line.Replace("10101", "BAD") + line.Replace("[Part", "Part") + line.Replace("1] after", "1 after") +
                line.Replace("Pilot: 1", "Pilot: 0") + line.Replace("Pilot: 1", "Pilot: 2") +
                line.Replace("Pilot: 1", "Pilot: 1, PlayerPilot: 1"));
            Require(accepted == 0, "reject other instances, models and malformed collisions");
            known.Append(line);
            Require(accepted == 1, "matching local control signal");
        }
        const string id = "journey-fatal-collision";
        try
        {
            new CityAchievementReceipt(1, new() { [id] = Now }, [id]).Validate();
            throw new Exception("city endpoint admitted collision grant");
        }
        catch (InvalidDataException) { }
        try
        {
            CrashObservation.ValidateReceipt(new(1, new() { ["first-entry"] = Now }, true));
            throw new Exception("missing collision confirmation admitted");
        }
        catch (InvalidDataException) { }
        using var h = new Harness(history: line);
        var store = new CrashAchievementOutbox(h.Root);
        var clock = new Clock();
        var other = Owner with { Subject = "synthetic-other" };
        CrashAchievementOutbox.State Read(BridgeAccountContext owner)
        {
            using var lease = store.Open(owner);
            return lease.Read();
        }
        var publications = 0;
        AchievementRuntime Create() => new(new(h.Root), h.Remote, () => h.Current, () => null,
            _ => { }, clock, false, crashStore: store, confirmed: (_, _, _) => publications++,
            seriesEarned: (_, id, rank, _) => { Require(rank == 0, "single award"); h.Celebrated.Add(id); });
        using (var first = Create())
        {
            h.Game.FatalCollision += first.ObserveCrash;
            h.Select();
            h.Game.Sample();
            Require(Read(Owner).Pending is null, "history ignored");
            h.Append(line.Replace("Pilot: 1", "Pilot: 10"));
            Require(Read(Owner).Pending is null, "passenger ignored");
            h.Append(line + line);
            Require(Read(Owner).Pending?.IsValid == true && Read(other).Pending is null, "durable independent evidence");
            h.Game.FatalCollision -= first.ObserveCrash;
        }

        // Recreate the legacy v1 wire shape and checksum independently of State.
        var legacyPath = Directory.GetFiles(Path.Combine(h.Root, "achievements-crash-pending-v1"), "*.json").Single();
        var legacyPending = Read(Owner).Pending!;
        var json = new System.Text.Json.JsonSerializerOptions(System.Text.Json.JsonSerializerDefaults.Web);
        string Hash(object value) => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(value, json)));
        var ownerHash = Hash(new[] { Owner.Environment, Owner.Authority, Owner.Subject });
        var crash = new { pending = legacyPending, confirmed = false };
        var integrity = Hash(new { schemaVersion = 1, owner = ownerHash, crash });
        File.WriteAllBytes(legacyPath, System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(
            new { schemaVersion = 1, ownerHash, crash, integrity }, json));
        Require(Read(Owner) is { Pending: not null, Backoff: null }, "v1 pending without backoff");

        using (var initial = Create())
        {
            h.Current = (other, 2);
            initial.ObserveCrash(new(Owner, 1, Read(Owner).Pending!));
            await initial.TickAsync();
            Require(h.Remote.CrashReports == 0 && Read(other).Pending is null, "account isolation");
            h.Current = (Owner, 3);
            h.Remote.CrashFailure = new HttpRequestException("synthetic", null, System.Net.HttpStatusCode.NotFound);
            await initial.TickAsync();
            await initial.TickAsync(force: true);
            Require(h.Remote.CrashReports == 1 && h.Remote.Reads == 3 && publications == 3 && h.Celebrated.Count == 0 &&
                Read(Owner).Pending is not null, "404 retains evidence without blocking reads");
        }
        using var retry = Create();
        await retry.TickAsync(force: true);
        Require(h.Remote.CrashReports == 1, "restart honors persisted deadline");
        h.Current = (other, 4);
        retry.ObserveCrash(new(other, 4, Read(Owner).Pending!));
        h.Remote.CrashFailure = new InvalidDataException("invalid receipt");
        await retry.TickAsync();
        Require(Read(other).Backoff is { Failures: 1, Kind: CrashAchievementOutbox.Rejection.Protocol } protocol &&
            protocol.NextAttemptUtc == clock.UtcNow.AddSeconds(300), "independent protocol rejection");
        h.Current = (Owner, 5);
        int[] delays = [4, 8, 16, 30, 60, 120, 240, 300, 300];
        for (int i = 0; i < delays.Length; i++)
        {
            Require(Read(Owner) is { Pending: not null, Backoff: { Kind: CrashAchievementOutbox.Rejection.MissingEndpoint } backoff } &&
                backoff.Failures == i + 1 && backoff.NextAttemptUtc == clock.UtcNow.AddSeconds(delays[i]), "endpoint deadline");
            clock.Advance(delays[i] - 1);
            await retry.TickAsync(force: true);
            Require(h.Remote.CrashReports == i + 2, "force respects deadline after account switch");
            clock.Advance(1);
            if (i == delays.Length - 1) break;
            h.Remote.CrashFailure = new HttpRequestException("synthetic", null, i % 2 == 0 ?
                System.Net.HttpStatusCode.MethodNotAllowed : System.Net.HttpStatusCode.NotFound);
            await retry.TickAsync();
        }
        var reports = h.Remote.CrashReports;
        h.Remote.CrashFailure = new IOException("synthetic outage");
        await retry.TickAsync();
        h.Remote.CrashFailure = null;
        clock.Advance(29);
        await retry.TickAsync(force: true);
        Require(h.Remote.CrashReports == reports + 1, "transient backoff");
        clock.Advance(1);
        await retry.TickAsync();
        Require(Read(Owner) is { Confirmed: true, Pending: null, Backoff: null } &&
            h.Celebrated.SequenceEqual(new[] { "journey-fatal-collision" }), "confirmed once");
        var observation = new CrashObservation(1, FirstEntryObservation.HashHandle("Pilot_A"), "player-pilot");
        retry.ObserveCrash(new(Owner, 5, observation));
        await retry.TickAsync(force: true);
        Require(h.Remote.CrashReports == reports + 2 && Read(Owner).Pending is null, "confirmed deduplication");
        h.Current = (other, 6);
        h.Remote.AlreadyEarned = true;
        retry.ObserveCrash(new(other, 6, observation));
        await retry.TickAsync();
        Require(Read(other).Confirmed && h.Celebrated.Count == 1, "duplicate receipt is silent");

        using var mismatch = new Harness { Expected = "Other_Pilot" };
        var seen = false;
        mismatch.Game.FatalCollision += _ => seen = true;
        mismatch.Select();
        mismatch.Game.Sample();
        mismatch.Append(line);
        Require(!seen, "unverified pilot ignored");
    }
}
