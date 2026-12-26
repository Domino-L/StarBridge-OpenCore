using System.Text.Json.Serialization;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed class EscapeAchievementOutbox(string root)
{
    internal enum Rejection { Transient, Protocol, MissingEndpoint, Cleanup }
    internal sealed record Retry(int Failures, DateTimeOffset NextAttemptUtc, Rejection Kind)
    {
        internal bool Valid() => Failures is > 0 and < int.MaxValue && NextAttemptUtc.Offset == TimeSpan.Zero &&
            NextAttemptUtc > DateTimeOffset.MinValue && Enum.IsDefined(Kind);
    }
    // Keep the original v1 integrity input byte-identical when retry data is absent.
    internal sealed record State(EscapeObservation? Pending, bool Confirmed,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] Retry? Backoff = null)
    {
        internal bool Valid() => Confirmed ? Pending is null && Backoff is null :
            Pending?.IsValid == true && (Backoff is null || Backoff.Valid());
    }
    private readonly AchievementStateFile<State> _file = new(root, "achievements-escape-pending-v1",
        new(null, false), state => state.Valid());
    internal AchievementStateFile<State>.Lease Open(BridgeAccountContext owner) => _file.Open(owner);
}
