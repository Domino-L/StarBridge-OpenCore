using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;

internal static partial class CityAchievementTests
{
    // D503: a live arrival adding a sub-goal to an unfinished journey award shows one step card.
    internal static async Task JourneyProgressSteps()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-city-progress-" + Guid.NewGuid().ToString("N"));
        var remote = new Cloud();
        var steps = new List<(string Id, AchievementProgress Progress)>();
        try
        {
            using var runtime = new AchievementRuntime(new(root), remote, () => (Owner, 1), () => null, _ => { }, new Clock(), false,
                cityStore: new(root), progressObserved: (_, id, _, progress) => steps.Add((id, progress)));
            async Task Arrive(string token, long generation = 1)
            {
                runtime.ObserveCity(new(Owner, generation, new(1, FirstEntryObservation.HashHandle("Pilot_A"), token, "PLAYER_LOCATION")));
                await runtime.TickAsync(true);
            }
            await Arrive("lorville");
            Require(steps is [(JourneyAchievementPolicy.StantonId, { Done: 1, Total: 4, Place: "lorville" })], "first city step");
            await Arrive("lorville");
            Require(steps.Count == 1, "a city reached again shows nothing");
            await Arrive("area18", generation: 2);
            Require(steps.Count == 1, "stale generation evidence shows nothing");
            await Arrive("area18");
            Require(steps[^1] == (JourneyAchievementPolicy.StantonId, new AchievementProgress(2, 4, "area18")), "second city step");
            remote.IncludeStanton = true;
            await Arrive("orison");
            Require(steps.Count == 2, "the finishing city gets only the normal card");
            await Arrive("station-rr-p2-l4");
            Require(steps[^1] == (JourneyAchievementPolicy.PyroMajorsId, new AchievementProgress(1, 3, "station-rr-p2-l4")),
                "a major station counts for the majors first");
            await Arrive("station-rr-p1-l2");
            Require(steps.Count == 3, "a closed station counts for nothing");
            await Arrive("station-rr-p3-l1");
            Require(steps[^1] == (JourneyAchievementPolicy.PyroAllId, new AchievementProgress(2, 11, "station-rr-p3-l1")),
                "other stations count for the full set");
            Require(steps.Count == 4, "one step per new sub-goal");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }
}
