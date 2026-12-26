namespace StarBridge.Desktop;

/// <summary>
/// D1506 「可以·排法一」: a top-100 notice cuts in front of a rally that is showing. The rally steps aside (the band takes the
/// rank's content), and when the same rally comes back after it, it is back in place: its entrance, content change and
/// minutes change are not played again. Any other notice in between, or the rally ending, forgets it.
/// </summary>
internal sealed partial class OverlayVisorRenderer
{
    private sealed record RankCutIn(string Key, double NoticeAt, double ShownAt, double ContentAt, double TimerAt);

    private RankCutIn? _rankCutIn;
    private RankCutIn? _rankCutInBack;
    private bool _noticeWasRally;

    /// <summary>Before the notice key moves on: a rank taking a rally's place keeps the rally's times.</summary>
    private void NoteRankCutIn(OverlayVisorScene s, string noticeKey)
    {
        _rankCutInBack = null;
        if (noticeKey != _noticeKey)
        {
            if (s.RankPlace > 0 && _noticeWasRally && _noticeKey.Length > 0)
            {
                var top = _groupTimes?.GetValueOrDefault("top");
                _rankCutIn = new(_noticeKey, _noticeAt, top?.ShownAt ?? double.NaN, top?.ContentAt ?? double.NaN, top?.TimerAt ?? double.NaN);
            }
            else if (_rankCutIn is { } held && noticeKey == held.Key && s.RankPlace <= 0) { _rankCutInBack = held; _rankCutIn = null; }
            else if (s.RankPlace <= 0) _rankCutIn = null;
        }
        _noticeWasRally = s.ShowNotice && s.NoticeIsRally && s.RankPlace <= 0;
    }

    /// <summary>After the notice key moved on: the rally that came back takes its old start time (no entrance again).</summary>
    private void RestoreRankCutInNotice()
    {
        if (_rankCutInBack is { } back) _noticeAt = back.NoticeAt;
    }

    /// <summary>After the band's times were noted: the content change back to the rally is not a change to play.</summary>
    private void RestoreRankCutInTimes()
    {
        if (_rankCutInBack is not { } back || _groupTimes?.GetValueOrDefault("top") is not { } top) return;
        top.ShownAt = back.ShownAt;
        top.ContentAt = back.ContentAt;
        top.TimerAt = back.TimerAt;
        _rankCutInBack = null;
    }
}
