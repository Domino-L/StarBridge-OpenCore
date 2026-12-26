using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

internal sealed record ProfileUnlocksObservation(
    BridgeAccountContext Context, long Generation, long Refresh, long Archive, long Achievement, long Redemption = 0)
{
    internal (BridgeAccountContext Context, long Generation) Owner => (Context, Generation);
}

public sealed partial class AccountBridgeRuntime
{
    internal const string ProfileUnlocksCapability = "personalProfile.readUnlocks";
    internal const string ProfileUnlocksChangedEvent = "personalProfile.unlocksChanged";

    internal ProfileUnlocksObservation? ProfileUnlocksState =>
        !_disposed && !_firstUseCandidate && !_requestRetirement.IsClosed &&
        _host is ScmAccountBridgeHost scm && scm.ProfileUnlocksOwner is { } owner
            ? new(owner.Context, owner.Generation, owner.Refresh, owner.Archive,
                _dispatcher.ProfileUnlockAchievementRevision, owner.Redemption)
            : null;

    internal Task<ProfileUnlockedItem[]?> ReadProfileUnlocksAsync(ProfileUnlocksObservation observation, CancellationToken token)
    {
        if (_host is not ScmAccountBridgeHost scm || ProfileUnlocksState?.Owner != observation.Owner)
            throw new OperationCanceledException("Profile unlocks owner has changed.");
        return scm.ReadProfileUnlocksAsync(observation.Context, observation.Generation, token);
    }

    internal void PublishProfileUnlocksChanged(ProfileUnlocksObservation observation, string[] itemIds)
    {
        if (itemIds.Length > 0 && ProfileUnlocksState?.Owner == observation.Owner)
            _dispatcher.PublishDomainEvent(ProfileUnlocksChangedEvent, observation.Generation,
                new { schemaVersion = 1, itemIds });
    }
}
