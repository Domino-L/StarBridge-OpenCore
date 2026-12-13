namespace StarBridge.Desktop;

using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Overlay;

// Source scope for one read pass (build128): account slot, mode and visibility generations are captured once,
// and every read checks them before drawing.
public sealed partial class NativeInformationOverlayRuntime
{
    private SourceFrame? CurrentSourceFrame => _dispatcher?.CheckAccess() == true ? _sourceFrame : null;

    private sealed record SourceFrame(NativeAccountRuntimeBinding.OverlayScope? Account,
        InformationOverlayLocalSourceFrame? Local)
    {
        internal bool IsCurrent => (Account?.IsCurrent ?? true) && (Local?.IsCurrent ?? true);
    }

    private T WithSourceFrame<T>(Func<SourceFrame, T> read, bool isolate = false)
    {
        var previous = _sourceFrame;
        var account = isolate ? null : _accountBinding?.CaptureOverlayScope();
        var local = isolate ? InformationOverlayLocalSourceFrame.Unavailable : CaptureLocalSource();
        if (account is { AllowsOnline: false } && local is null)
            local = InformationOverlayLocalSourceFrame.Unavailable;
        var frame = new SourceFrame(account, local);
        _sourceFrame = frame;
        try { return read(frame); }
        finally { _sourceFrame = previous; }
    }

    private T ReadFrameAccount<T>(Func<AccountBridgeRuntime, T> read, Func<T> fallback, T unavailable)
    {
        if (CurrentSourceFrame?.Account is not { } account) return fallback();
        return account.AllowsOnline ? account.Read(read, unavailable) : unavailable;
    }

    private void QueueOverlaySourceRefresh()
    {
        _dispatcher?.InvokeAsync(() =>
        {
            if (!_disposed) RefreshAppearanceOwnership();
        });
    }

    private IReadOnlySet<string>? ReadFramePoints() => CurrentSourceFrame switch
    {
        { Local: not null } => null,
        { Account: { } account } => account.ReadPointsOwnership(),
        _ => OverlayAppearanceOwnership.Source.OwnedItemIds,
    };
}
