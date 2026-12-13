using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    private static readonly TimeSpan MaximumOverlayGap = TimeSpan.FromSeconds(5);
    private readonly record struct OverlayOwner(BridgeAccountContext Account, long Generation, Entry Entry, long Epoch);
    private readonly record struct OverlaySegment(OverlayOwner Owner, long StartedAt);
    private OverlaySegment? _overlaySegment;
    private long _lastOverlaySample;
    private bool _overlayOpen;

    internal void SampleOverlay(bool open)
    {
        lock (_gate)
        {
            if (!_active || _disposed) return;
            var owner = open || _overlaySegment.HasValue ? ReadOverlayOwner() : null;
            var at = _time.GetTimestamp();
            var end = _time.GetUtcNow();
            SettleOverlay(owner, at, end);
            _lastOverlaySample = at;
            _overlayOpen = open;
            _overlaySegment = open && owner is { } next && ReadOverlayOwner() == next ? new(next, at) : null;
        }
    }

    // Transition callers hold the same commit gate as the meter. Close before
    // publishing the change, then begin a new segment under its new ownership.
    private void CloseOverlaySegment()
    {
        if (_overlaySegment.HasValue)
            SettleOverlay(ReadOverlayOwner(), _time.GetTimestamp(), _time.GetUtcNow());
    }

    internal void StartOverlaySegment()
    {
        var owner = _overlayOpen && WithinOverlayGap(_time.GetTimestamp()) ? ReadOverlayOwner() : null;
        var at = _time.GetTimestamp();
        _overlaySegment = owner is { } next && WithinOverlayGap(at) && ReadOverlayOwner() == next
            ? new(next, at) : null;
    }

    private OverlayOwner? ReadOverlayOwner()
    {
        OverlayOwner? result = null;
        Ignore(() =>
        {
            if (!_active || _disposed || _overlayOwner?.Invoke() is not { Context: { } account } owner ||
                !CanUse(account)) return;
            var entry = Get(account);
            if (entry.Data is { Enabled: true, ReadOnly: false, DetailsUnavailable: false })
                result = new(account, owner.Generation, entry, entry.OverlayEpoch);
        });
        return result;
    }

    private bool WithinOverlayGap(long at)
    {
        var gap = _time.GetElapsedTime(_lastOverlaySample, at);
        return gap >= TimeSpan.Zero && gap <= MaximumOverlayGap;
    }

    private void SettleOverlay(OverlayOwner? owner, long at, DateTimeOffset end)
    {
        var segment = _overlaySegment;
        _overlaySegment = null;
        if (segment is not { } previous || owner is not { } current || previous.Owner != current ||
            !WithinOverlayGap(at)) return;
        var elapsed = _time.GetElapsedTime(previous.StartedAt, at);
        if (elapsed <= TimeSpan.Zero) return;
        Observe(current.Account, entry => AddOverlayTime(entry, end, elapsed),
            () => ReadOverlayOwner() == current);
    }

    internal void Overlay(BridgeAccountContext owner, long seconds) =>
        Observe(owner, entry => AddOverlayTime(entry, _time.GetUtcNow(), TimeSpan.FromSeconds(seconds)));

    private void AddOverlayTime(Entry target, DateTimeOffset end, TimeSpan elapsed)
    {
        if (elapsed <= TimeSpan.Zero) return;
        var zone = _time.LocalTimeZone;
        var day = Date(end.AddTicks(-1), zone);
        foreach (var stale in target.OverlayRemainder.Keys.Where(date => date < day.AddDays(-1)).ToArray())
            target.OverlayRemainder.Remove(stale);
        foreach (var part in Split(end - elapsed, end, elapsed.Ticks, zone))
        {
            var ticks = target.OverlayRemainder.GetValueOrDefault(part.Date) + part.Seconds;
            target.OverlayRemainder[part.Date] = ticks % TimeSpan.TicksPerSecond;
            var seconds = ticks / TimeSpan.TicksPerSecond;
            if (seconds == 0) continue;
            Add(target.Data, part.Date, "overlaySeconds", seconds);
            Changed(target);
        }
    }
}
