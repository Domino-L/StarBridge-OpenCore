using System.Text.Json;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

internal static class OfficialFleetConnectedProjectionTests
{
    internal static Task CountsPrivacyAndScope()
    {
        var owner = new BridgeAccountContext("fixture", "scm", "viewer");
        const string source = "officialFleet:7";
        var snapshot = new OfficialFleetConnectedSnapshot(owner, 3, source, 8,
            [new(1, "online", null, null, null), new(2, "inGame", "shard", "Arrow", "Area18"),
             new(3, "away", null, null, null), new(4, "online", null, null, null),
             new(5, "online", null, null, null), new(6, "online", null, null, null),
             new(7, "online", null, null, null), new(8, "online", null, null, null)]);
        var now = DateTimeOffset.UtcNow;
        OfficialFleetMemberIdentity Visible(long id) => new(id, "visible", "scm-v1:" + new string('a', 64), "Pilot " + id);
        OfficialFleetMemberIdentity[] identities = [Visible(1), Visible(2), Visible(3), new(4, "restricted"),
            new(5, "unlinked"), new(6, "unavailable", ProfileEntryAllowed: false),
            new(7, "visible", null, "Blocked", ProfileEntryAllowed: false),
            new(8, "visible", "scm-v1:" + new string('b', 64), CallsignModerated: true)];
        var observations = identities.ToDictionary(row => row.MemberId,
            row => new OfficialFleetMemberIdentityObservation(row, now, now.AddSeconds(5)));
        var result = OfficialFleetConnectedProjection.Build(snapshot, observations, id => id.ToString("x64"));
        Check(result.GetProperty("onlineCount").GetInt32() == 4 && result.GetProperty("inGameCount").GetInt32() == 1 &&
            result.GetProperty("awayCount").GetInt32() == 1, "counts use only projectable connected identities");
        var rows = result.GetProperty("members").EnumerateArray().ToArray();
        Check(rows.Length == 4 && rows[1].GetProperty("location").GetProperty("value").GetString() == "Area18",
            "project current game fields");
        Check(rows[3].GetProperty("callsign").GetString() == "成员" &&
            rows[3].GetProperty("profileEntryAllowed").GetBoolean() == false,
            "moderated identity retains the existing generic member projection");
        Check(rows.All(row => !row.TryGetProperty("memberId", out _) && !row.TryGetProperty("businessSubjectId", out _)),
            "raw member and business IDs stay inside Host");
        Check(OfficialFleetConnectedProjection.Matches(snapshot, owner, 3, source), "same owner generation source accepted");
        Check(!OfficialFleetConnectedProjection.Matches(snapshot, owner with { Subject = "other" }, 3, source) &&
            !OfficialFleetConnectedProjection.Matches(snapshot, owner, 4, source) &&
            !OfficialFleetConnectedProjection.Matches(snapshot, owner, 3, "officialFleet:8") &&
            !OfficialFleetConnectedProjection.Matches(null, owner, 3, source), "stale and unavailable snapshots refused");
        var unavailable = OfficialFleetConnectedProjection.Unavailable(source);
        Check(unavailable.GetProperty("availability").GetString() == "unavailable" &&
            !unavailable.TryGetProperty("members", out _) && !unavailable.TryGetProperty("onlineCount", out _),
            "unsupported or unavailable is not an empty online list");
        return Task.CompletedTask;
    }

    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
}

internal static partial class OfficialFleetConnectedActivityTests
{
    internal static async Task FleetBeyondOnePageStillPresentsCard()
    {
        using var fixture = new Fixture();
        for (long id = 1; id <= 101; id++) fixture.Known[id] = Visible(id);
        using var cards = new Cards(fixture);
        await fixture.Snapshot(Enumerable.Range(1, 101).Select(id => Member(id)).ToArray());
        Check(cards.Seen.IsEmpty && fixture.Activity.Owns(fixture.Viewer, Fleet), "large fleet establishes r54 baseline");
        fixture.Clock.Advance(TimeSpan.FromHours(1));
        fixture.Known[102] = Visible(102);
        await fixture.Snapshot(Enumerable.Range(1, 102).Select(id => Member(id)).ToArray());
        await cards.Expect("Online", 102, "officialFleet");
    }
}
