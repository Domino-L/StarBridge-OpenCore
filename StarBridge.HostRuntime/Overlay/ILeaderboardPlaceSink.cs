namespace StarBridge.HostRuntime.Overlay;

using StarBridge.HostRuntime.Achievements;

/// <summary>A new top-100 leaderboard place for the overlay's top notice slot.</summary>
public sealed record LeaderboardPlaceBannerNotice(Guid Id, SwiftTrack Track, int Place, long BestMs, Func<bool> IsCurrent);

public interface ILeaderboardPlaceSink
{
    // True means its frame was drawn: over the open overlay or, without it, on the standalone banner.
    // False means nothing was shown and the same notice may be offered again.
    ValueTask<bool> TryPresentAsync(LeaderboardPlaceBannerNotice notice, CancellationToken cancellationToken);
    void Clear();
}
