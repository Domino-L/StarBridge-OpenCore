using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Wallpapers;

// One observer owns the baseline and pending pack lookups.
internal sealed class WallpaperUnlocks(WallpaperDownloads downloads)
{
    private (BridgeAccountContext Context, long Generation)? _owner;
    private readonly HashSet<string> _seen = new(StringComparer.Ordinal);
    private bool _hasBaseline;

    internal void SelectOwner((BridgeAccountContext Context, long Generation)? owner)
    {
        if (_owner == owner) return;
        _owner = owner;
        _seen.Clear();
        downloads.SelectGeneration(owner?.Generation);
        _hasBaseline = false;
    }

    internal string[] Observe(ProfileUnlockedItem[]? items)
    {
        // A failed read keeps the last trusted list; it is not "owns nothing".
        if (_owner is null || items is null) return [];
        var ids = items.Select(item => item.ItemId).ToHashSet(StringComparer.Ordinal);
        downloads.ObserveOwned(_owner.Value.Generation, ids);
        var added = ids.Where(_seen.Add).ToArray();
        if (_hasBaseline) return added;
        _hasBaseline = true;
        return [];
    }

    internal void QueuePending() => downloads.QueueUnlockedPacks();
}

internal sealed class WallpaperUnlockReadSchedule(TimeProvider clock)
{
    private static readonly TimeSpan[] RetryDelays =
        [TimeSpan.FromMinutes(1), TimeSpan.FromMinutes(5), TimeSpan.FromMinutes(30)];
    private ProfileUnlocksObservation? _version;
    private bool _observed;
    private int _failures;
    private long _lastFailure;

    internal bool ShouldRead(ProfileUnlocksObservation? version)
    {
        if (version != _version)
        {
            _version = version;
            _observed = false;
            _failures = 0;
        }
        return version is not null && !_observed && _failures <= RetryDelays.Length &&
            (_failures == 0 || clock.GetElapsedTime(_lastFailure) >= RetryDelays[_failures - 1]);
    }

    internal void MarkObserved() => _observed = true;

    internal void DelayRetry()
    {
        _failures++;
        _lastFailure = clock.GetTimestamp();
    }
}
