using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

// The main v1 queues continue to accumulate peaks/sets. Pin the exact request separately
// before I/O so growth cannot change an ambiguous replay, even across a process exit.
// A copy never schedules work by itself and cannot recreate a cleared pending item.
internal sealed class AchievementUploadCopy<T>(string root, string directory, Func<T, bool> valid) where T : class
{
    internal sealed record State(T? Observation);
    private readonly AchievementStateFile<State> _file = new(root, directory, new(null),
        state => state.Observation is null || valid(state.Observation), recoverCorruption: true);

    internal T Pin(BridgeAccountContext owner, T latest, Func<T, bool> included, Func<bool> current)
    {
        using var lease = _file.Open(owner);
        if (lease.Read().Observation is { } saved && included(saved)) return saved;
        lease.Save(new(latest), current);
        return latest;
    }

    internal void Clear(BridgeAccountContext owner, Func<bool> current)
    {
        using var lease = _file.Open(owner);
        if (lease.Read().Observation is not null) lease.Save(new(null), current);
    }
}
