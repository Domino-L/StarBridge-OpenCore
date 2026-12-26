namespace StarBridge.Desktop;

using System.Windows.Threading;
using StarBridge.HostRuntime.Overlay;

// A new top-100 place borrows the top notice slot for a few seconds, on the window the rally uses: the open
// overlay, or the standalone banner without it. A rally underneath stays held and comes back in place.
// All state here belongs to the overlay control thread.
public sealed partial class NativeInformationOverlayRuntime : ILeaderboardPlaceSink
{
    internal static readonly TimeSpan RankShownFor = TimeSpan.FromSeconds(5);
    private LeaderboardPlaceBannerNotice? _rank;
    private OverlayCompositionHudWindow? _rankShownOn;
    private DispatcherTimer? _rankTimer;

    public async ValueTask<bool> TryPresentAsync(LeaderboardPlaceBannerNotice notice, CancellationToken cancellationToken)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return false;
        try
        {
            var operation = dispatcher.InvokeAsync(() =>
            {
                cancellationToken.ThrowIfCancellationRequested();
                return PresentRankOnControlThread(notice);
            }, DispatcherPriority.Send, cancellationToken);
            var drawn = await operation.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
            if (drawn is null) return false;
            await Task.WhenAny(drawn, Task.Delay(ReminderFrameTimeout, cancellationToken)).ConfigureAwait(false);
            // Settled where it is shown: either its frame was drawn and it stays, or it is taken back and may be offered again.
            return await dispatcher.InvokeAsync(() =>
            {
                if (drawn is { IsCompletedSuccessfully: true, Result: true }) return true;
                EndRank(atOnce: true, notice.Id);
                return false;
            }, DispatcherPriority.Send).Task.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (Exception)
        {
            PostEndRank(notice.Id);
            cancellationToken.ThrowIfCancellationRequested();
            return false;
        }
    }

    void ILeaderboardPlaceSink.Clear() => PostEndRank(null);

    private void PostEndRank(Guid? id)
    {
        var dispatcher = _dispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished) return;
        dispatcher.BeginInvoke(() => EndRank(atOnce: true, id), DispatcherPriority.Send);
    }

    private Task<bool>? PresentRankOnControlThread(LeaderboardPlaceBannerNotice notice)
    {
        if (_disposed || _rank is not null || !notice.IsCurrent() || _workspace is null || MenuActive || _livePreviewSurface is not null ||
            !(TestRallyGameForeground ?? StarCitizenProcessProbe.IsForeground())) return null;
        var target = _window is { IsVisible: true } open ? open : _rallyBanner;
        if (target is null)
        {
            DropFadingRallyBanner();
            target = OpenRallyBanner(out var openedFrame);
            if (openedFrame is { IsCurrent: false }) { CloseRallyBanner(); return null; }
        }
        // opening the window read the account's looks: the account may have changed meanwhile
        if (target is null || _disposed || !notice.IsCurrent() || _workspace is not { } workspace)
        {
            if (_rally is null) CloseRallyBanner();
            return null;
        }
        _rank = notice;
        _rankShownOn = target;
        if (!target.ShowRank(LeaderboardPlaceText.SlotFor(notice, workspace.Language)))
        {
            EndRank(atOnce: true);
            return null;
        }
        var drawn = target.LastPublishedFrameDrawn;
        // one shot, only while a place is up
        _rankTimer = new DispatcherTimer(RankShownFor, DispatcherPriority.Normal, (_, _) => EndRank(atOnce: false), Dispatcher.CurrentDispatcher);
        return drawn;
    }

    /// <summary>Keeps a shown place on the window that is up, and ends it where it must not show.</summary>
    private void SyncRank(bool gameForeground)
    {
        if (_rank is not { } rank) return;
        if (_disposed || !rank.IsCurrent() || !gameForeground || MenuActive || _livePreviewSurface is not null ||
            _workspace is not { } workspace || _rankShownOn is not { IsVisible: true } shownOn)
        {
            EndRank(atOnce: true);
            return;
        }
        if (_window is not { IsVisible: true } open || ReferenceEquals(open, shownOn)) return;
        // the overlay opened meanwhile: it carries the rest of the time, so the two windows never both show it
        shownOn.ClearRank(rank.Id);
        _rankShownOn = open;
        if (!open.ShowRank(LeaderboardPlaceText.SlotFor(rank, workspace.Language))) { EndRank(atOnce: true); return; }
        if (_rally is null) CloseRallyBanner();
    }

    private void EndRank(bool atOnce, Guid? id = null)
    {
        if (_rank is not { } rank || id is not null && rank.Id != id) return;
        DropRank();
        // the banner stays for a rally that is still held; otherwise it goes as it does after a rally
        if (_rally is null) CloseRallyBanner(rallyEnded: !atOnce);
    }

    private void DropRank()
    {
        _rankTimer?.Stop();
        _rankTimer = null;
        var (rank, shownOn) = (_rank, _rankShownOn);
        _rank = null;
        _rankShownOn = null;
        if (rank is not null) shownOn?.ClearRank(rank.Id);
    }
}
