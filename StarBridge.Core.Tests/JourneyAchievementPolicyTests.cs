using StarBridge.Core.Achievements;

namespace StarBridge.Core.Tests;

internal static class JourneyAchievementPolicyTests
{
    internal static void FirstDeath()
    {
        const string id = "journey-first-death";
        Require(JourneyAchievementPolicy.IsAward(id) && !JourneyAchievementPolicy.IsToken("first-death") &&
            !JourneyAchievementPolicy.IsStationMarker(id) && AchievementQualityPolicy.Own[id] == AchievementQuality.Steel &&
            AchievementQualityPolicy.PointsFor(AchievementQualityPolicy.Own[id]) == 250, "independent steel award");
        var parser = new StarBridge.Core.Parsing.RegexLogEventParser();
        parser.TryParse("<2026-10-28T12:00:20Z> [Notice] nickname=\"Pilot_A\" playerGEID=12345");
        Require(parser.TryParse(FirstDeathFixtures.OtherCorpse) is null, "another corpse alone cannot prove death");
        Require(parser.TryParse(FirstDeathFixtures.Downed)?.Type == StarBridge.Core.Events.FleetEventType.PlayerDowned,
            "downed is not dead");
        Require(parser.TryParse(FirstDeathFixtures.Confirm) is
            { Type: StarBridge.Core.Events.FleetEventType.PlayerDied, Player: "LocalPlayer" }, "local death confirmed");
    }

    internal static void RunAll()
    {
        const string crash = "journey-fatal-collision";
        Require(JourneyAchievementPolicy.IsAward(crash) && !JourneyAchievementPolicy.IsCity("fatal-collision") &&
            !JourneyAchievementPolicy.IsToken("fatal-collision") && !JourneyAchievementPolicy.IsStationMarker(crash) &&
            AchievementQualityPolicy.Own[crash] == AchievementQuality.Steel, "independent collision award");
        var parser = new StarBridge.Core.Parsing.RegexLogEventParser();
        const string escape = "journey-narrow-escape";
        Require(JourneyAchievementPolicy.IsAward(escape) && !JourneyAchievementPolicy.IsToken("narrow-escape") &&
            AchievementQualityPolicy.Own[escape] == AchievementQuality.Red, "independent escape award");
        const string added = "<2026-10-28T12:00:20Z> [Notice] <SHUDEvent_OnNotification> Added notification " +
            "\"Severe Injury Detected - Left leg - Tier 1 Treatment Required : \" [0000] to queue. New queue size: 1";
        Require(parser.TryParse(added) is { Type: StarBridge.Core.Events.FleetEventType.TierOneInjury,
            NotificationId: "0000", Parts: StarBridge.Core.Events.InjuryPart.LeftLeg, SourceLine: null }, "local injury");
        Require(parser.TryParse(added.Replace("Tier 1", "Tier 2")) is null &&
            parser.TryParse(added.Replace("Added", "UpdateNotificationItem")) is null, "reject unrelated HUD");
        foreach (var sample in FatalCollisionFixture.Cases)
        {
            var parsed = parser.TryParse(sample.Line);
            Require(parser.LastCollisionRejection == sample.Rejection, "collision reason " + sample.Instance);
            Require(sample.Rejection is null
                ? parsed is { Type: StarBridge.Core.Events.FleetEventType.FatalCollision, SourceLine: null } &&
                  parsed.Ship == sample.Model && parsed.ShipInstanceId == sample.Instance &&
                  parsed.Vehicle == $"{sample.Model}_{sample.Instance}"
                : parsed is null, "collision structure " + sample.Instance);
        }
        const string prefix = "<2026-12-17T12:00:00Z> [Notice] <FatalCollision> Fatal Collision occured for vehicle ";
        const string vehicle = "TEST_Voyager_F8C_10101";
        const string fields = " [Part: body, Pos: x: 0, y: 0, z: 0, Zone: Fixture, ";
        const string tail = "] after hitting entity: Test [Zone: Fixture]. Hit Pos: ..., Distance: 1, Relative Vel: ..., " +
            "Collider [Id: 2, Name: Test, PhysType: 1, Entity: Test, LocalExtents: ...], LastFrameTime (ms): 1 [Team_LiveExperience]";
        const string line = prefix + vehicle + fields + "PlayerPilot: 1" + tail;
        Require(parser.TryParse(line) is { Type: StarBridge.Core.Events.FleetEventType.FatalCollision,
            SourceLine: null, Vehicle: vehicle, Ship: "TEST_Voyager_F8C", ShipInstanceId: "10101" }, "local pilot");
        foreach (var bad in new[] { "", "PlayerPilot: 0", "PlayerPilot: 2", "PlayerPilot: 10", "PlayerPilot: 1.0",
            "PlayerPilot: 1x", "OtherPlayerPilot: 1", "PlayerPilot: 0 PlayerPilot: 1", "PlayerPilot: 1, PlayerPilot: 1",
            "playerPilot: 1", "] PlayerPilot: 1", "\nPlayerPilot: 1" })
            Require(parser.TryParse(prefix + vehicle + fields + bad + tail) is null, "invalid pilot " + bad);
        foreach (var bad in new[] { "", "TEST_Voyager", "TEST_1x", "TEST-A_1", "_123", "TEST_１２" })
            Require(parser.TryParse(line.Replace(vehicle, bad)) is null &&
                parser.LastCollisionRejection == "invalid-vehicle-or-brackets", "invalid vehicle " + bad);
        foreach (var bad in new[] { line.Replace("[Part", "Part"), line.Replace("1] after", "1 after"),
            line.Replace("for vehicle ", ""), line + ", PlayerPilot: 1", line.Replace("FatalCollision", "fatalcollision") })
            Require(parser.TryParse(bad) is null, "malformed collision");
        Require(parser.TryParse("<Collision> PlayerPilot: 1") is null, "wrong tag");
        foreach (var (root, city) in JourneyAchievementPolicy.Roots)
        {
            Require(JourneyAchievementPolicy.ResolveCity([root.ToUpperInvariant()]) == city, root);
            Require(JourneyAchievementPolicy.ResolveCity(["Synthetic_Hospital", root, "Stanton"]) == city, "ancestor " + root);
            Require(JourneyAchievementPolicy.IsKnown(JourneyAchievementPolicy.Id(city)), "known city");
        }
        Require(JourneyAchievementPolicy.IsKnown("journey-stanton") && JourneyAchievementPolicy.AwardIds.Count == 13, "server-owned aggregate");
        foreach (var code in new[] { "Everus Harbor", "Port Tressler", "Kareah", "Stanton1", "Stanton3", "Stanton1_Lorville_fake" })
            Require(JourneyAchievementPolicy.ResolveCity([code]) is null, "unrelated " + code);
        Require(!JourneyAchievementPolicy.IsKnown("journey-lorville-1") && !JourneyAchievementPolicy.IsKnown(null) &&
            !JourneyAchievementPolicy.IsKnown("JOURNEY-ORISON") && !JourneyAchievementPolicy.IsCity("stanton"), "finite wire identifiers");
        Require(JourneyAchievementPolicy.Tokens.Count == 29 && JourneyAchievementPolicy.Tokens.Distinct().Count() == 29 &&
            JourneyAchievementPolicy.Tokens.Last() == "grimhex", "finite observations");
        Require(JourneyAchievementPolicy.AwardIds.SequenceEqual(JourneyAchievementPolicy.Cities.Select(JourneyAchievementPolicy.Id)
            .Concat(["journey-stanton", "journey-levski", "journey-pyro-majors", "journey-pyro-all", "journey-grimhex", "journey-fatal-collision", "journey-narrow-escape", "journey-first-death", "journey-last-drink"])), "award order");
        Require(JourneyAchievementPolicy.PyroStations.Count == 11 &&
            JourneyAchievementPolicy.PyroStations.All(JourneyAchievementPolicy.IsToken) &&
            JourneyAchievementPolicy.PyroMajorStations.All(JourneyAchievementPolicy.PyroStations.Contains) &&
            !JourneyAchievementPolicy.PyroStations.Contains("station-rr-p1-l2"), "operating Pyro stations");
        foreach (var token in JourneyAchievementPolicy.Tokens)
        {
            var id = JourneyAchievementPolicy.Id(token);
            Require(JourneyAchievementPolicy.IsToken(token) && JourneyAchievementPolicy.IsKnown(id), "known token " + token);
            Require(JourneyAchievementPolicy.IsStationMarker(id) == token.StartsWith("station-", StringComparison.Ordinal), "hidden marker " + id);
            Require(JourneyAchievementPolicy.IsAward(id) != JourneyAchievementPolicy.IsStationMarker(id), "award/marker separation");
        }
        foreach (var (leaf, root, token) in new[] {
            ("RR_P2_L4_CLINIC", "RR_P2_L4", "station-rr-p2-l4"),
            ("Hospital_Pyro_Pyro6_L1", "RR_P6_L1", "station-rr-p6-l1"),
            ("Pyro6_L1_Habs", "RR_P6_L1", "station-rr-p6-l1"),
            ("ContestedZone_RR_P3_LEO", "RR_P3_LEO", "station-rr-p3-leo"),
            ("Hospital_Nyx_Levski", "Nyx_Levski", "levski"),
            ("Stanton2_housing_grimhex_clinic", "GrimHEX", "grimhex") })
        {
            Require(JourneyAchievementPolicy.ResolveCity([leaf, root]) == token, "catalog ancestor " + leaf);
            Require(JourneyAchievementPolicy.ResolveCity([leaf]) is null, "no substring inference " + leaf);
        }
        foreach (var invalid in new[] { "RR_JP_PyroStanton", "RR_P1_L1", "RR_P4_LEO", "RR_P2_L4_FAKE" })
            Require(JourneyAchievementPolicy.ResolveCity([invalid]) is null, "unlisted station " + invalid);
        Require(!JourneyAchievementPolicy.IsKnown("journey-station-rr-p1-l1") &&
            !JourneyAchievementPolicy.IsToken("pyro-all") && !JourneyAchievementPolicy.IsToken("pyro-majors") &&
            !JourneyAchievementPolicy.IsCity("levski") && !JourneyAchievementPolicy.IsCity("grimhex"), "collections are not observation tokens; cities remain four");
        Console.WriteLine("PASS CITYHOST policy: 1 group, 0 failed");
    }
    private static void Require(bool value, string reason) { if (!value) throw new Exception(reason); }
}
