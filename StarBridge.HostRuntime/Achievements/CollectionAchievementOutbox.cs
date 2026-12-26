using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.EscapeAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

internal sealed class CollectionAchievementOutbox(string root)
{
    internal readonly AchievementUploadCopy<CollectionObservation> GunsUpload =
        new(root, "achievements-guns-upload-v1", item => item.IsValid && item.Evidence == CollectionObservation.Guns);
    internal sealed record Entry(CollectionObservation? Latest, bool Pending, Retry? Backoff = null)
    {
        internal bool Valid(string kind) => Latest is { IsValid: true } && Latest.Evidence == kind &&
            (Backoff is null || Pending && Backoff.Valid());
    }

    private static AchievementStateFile<Entry> Create(string root, string name, string kind) =>
        new(root, $"achievements-collection-{name}-v1", new(null, false), entry => entry.Valid(kind),
            recoverCorruption: true);

    private readonly AchievementStateFile<Entry> _pearl = Create(root, "pearl", CollectionObservation.Pearl);
    private readonly AchievementStateFile<Entry> _guns = Create(root, "guns", CollectionObservation.Guns);

    internal AchievementStateFile<Entry>.Lease Open(BridgeAccountContext owner, string kind) =>
        (kind == CollectionObservation.Pearl ? _pearl : _guns).Open(owner);
}
