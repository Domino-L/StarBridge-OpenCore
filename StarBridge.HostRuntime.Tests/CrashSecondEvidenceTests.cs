// 0.7.5.1: a FatalCollision (PlayerPilot: 1) alone is not enough for the crash achievement.
// The same ship's control-token release (ClearDriver) at the same moment is the second evidence
// (live test 12-17: own-drive crash has both; a passenger log has only the collision line).
internal static partial class CityAchievementTests
{
    internal static void CrashSecondEvidence()
    {
        const string model = "AEGS_Avenger_Titan";
        const string drive = Stamp + $"SetDriver: Local client node accepted '{model}_91001'";
        string Collision(string at, string id = "91001") =>
            new FatalCollisionFixture(model, id, null, true).Line.Replace(FatalCollisionFixture.Timestamp, at);
        string Release(string at, string id = "91001") =>
            at + $" <Vehicle Control Flow> ClearDriver: Local client node releasing control token for '{model}_{id}'";
        const string t0 = "<2026-10-28T12:00:30.000Z>";
        const string t1 = "<2026-10-28T12:00:30.400Z>";
        const string late = "<2026-10-28T12:00:40.000Z>";

        (StarBridge.HostRuntime.Presence.GameLogSessionTracker Tracker, Func<int> Count) Start()
        {
            var tracker = new StarBridge.HostRuntime.Presence.GameLogSessionTracker();
            var count = 0;
            tracker.FatalCollision += _ => count++;
            tracker.Observe(Identity.TrimEnd(), live: true);
            tracker.Observe(Join.TrimEnd(), live: true);
            tracker.Observe(drive, live: true);
            return (tracker, () => count);
        }

        var (a, countA) = Start();
        a.Observe(Collision(t0), live: true);
        Require(countA() == 0, "collision alone (passenger log shape) must not award");
        a.Observe(Release(t1), live: true);
        Require(countA() == 1, "release within the window after the collision awards once");
        a.Observe(Release(t1), live: true);
        Require(countA() == 1, "a repeated release must not award twice");

        var (b, countB) = Start();
        b.Observe(Release(t0), live: true);
        b.Observe(Collision(t1), live: true);
        Require(countB() == 1, "release just before the collision (same moment, either order) awards");

        var (c, countC) = Start();
        c.Observe(Collision(t0), live: true);
        c.Observe(Release(late), live: true);
        Require(countC() == 0, "release long after the collision is not evidence");

        var (d, countD) = Start();
        d.Observe(Collision(t0), live: true);
        d.Observe(Release(t1, "99999"), live: true);
        Require(countD() == 0, "release of another ship instance is not evidence");

        var (edge, countEdge) = Start();
        edge.Observe(Collision(t0), live: true);
        edge.Observe(Release("<2026-10-28T12:00:33.000Z>"), live: true);
        Require(countEdge() == 1, "three seconds is inclusive");

        var (outside, countOutside) = Start();
        outside.Observe(Release(t0), live: true);
        outside.Observe(Collision("<2026-10-28T12:00:33.001Z>"), live: true);
        Require(countOutside() == 0, "release more than three seconds earlier is stale");

        // Local account switch: a pending collision must not survive into the next account.
        var (f, countF) = Start();
        f.Observe(Release(t0), live: true);
        f.Observe(Identity.Replace("Pilot_A", "Pilot_B").Replace("12345", "67890").TrimEnd(), live: true);
        f.Observe(Collision(t1), live: true);
        Require(countF() == 0, "release is dropped when the local identity switches");

        var (e, countE) = Start();
        e.Observe(Collision(t0), live: true);
        e.Observe(Stamp.Replace("12:00:20", "12:00:30") + "[Notice] nickname=\"Pilot_B\" playerGEID=67890", live: true);
        e.Observe(Release(t1), live: true);
        Require(countE() == 0, "pending collision is dropped when the local identity switches");
    }
}
