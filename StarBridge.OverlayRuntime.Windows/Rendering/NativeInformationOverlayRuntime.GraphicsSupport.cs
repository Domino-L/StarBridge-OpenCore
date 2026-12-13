using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Overlay;

namespace StarBridge.Desktop;

public sealed partial class NativeInformationOverlayRuntime
{
    private bool _graphicsUnsupported;
    internal int TestRallyWindowCreationAttempts { get; private set; }

    private static OverlayGraphicsUnsupportedException? FindGraphicsUnsupported(Exception? exception)
    {
        if (exception is OverlayGraphicsUnsupportedException unsupported) return unsupported;
        if (exception is AggregateException aggregate)
            foreach (var inner in aggregate.InnerExceptions)
                if (FindGraphicsUnsupported(inner) is { } found) return found;
        return exception?.InnerException is { } nested ? FindGraphicsUnsupported(nested) : null;
    }

    private bool RememberGraphicsUnsupported(Exception? exception)
    {
        if (FindGraphicsUnsupported(exception) is null) return false;
        _graphicsUnsupported = true;
        TryCloseWindow();
        PublishGraphicsUnsupported();
        return true;
    }

    private bool PublishGraphicsUnsupported()
    {
        if (!_graphicsUnsupported || _workspace is not { } workspace) return false;
        _snapshot = FailedSnapshot(workspace, "overlay.graphics_unsupported", retryable: false);
        PublishStateIfChanged();
        return true;
    }

    // Unsupported graphics stay blocked for this runtime's lifetime, including explicit Retry.
    private InformationOverlayRuntimeSnapshot OpenCore(bool retry, bool prepared = false)
    {
        if (PublishGraphicsUnsupported()) return _snapshot;
        try { return OpenGraphicsCore(retry, prepared); }
        catch (Exception exception) when (FindGraphicsUnsupported(exception) is not null)
        {
            RememberGraphicsUnsupported(exception);
            return _snapshot;
        }
    }

    private InformationOverlayRuntimeSnapshot OpenGraphicsCore(bool retry, bool prepared)
    {
        if (_livePreviewSurface is not null) return SetHealthySnapshot("closed", false);
        RefreshPresentationLanguage();
        var workspace = _workspace ?? throw new InvalidOperationException("Overlay workspace is unavailable.");
        if (workspace.HasInvalidConfiguration)
        {
            TryCloseWindow();
            return _snapshot = FailedSnapshot(workspace, "overlay.workspace_invalid_preset", retryable: false);
        }
        if (retry)
        {
            TryCloseWindow();
        }
        else if (_window is { IsVisible: true })
        {
            OverlayVisorRefreshCounts.Forced();
            RefreshWindow(force: true);
            return SetHealthySnapshot("open", isVisible: true);
        }

        if (_openingCancellation is not null) return _snapshot;
        for (var attempt = 0; attempt < 3; attempt++)
            if (WithSourceFrame(frame => OpenWithSourceFrame(workspace, prepared, frame)) is { } result) return result;
        return _snapshot = FailedSnapshot(workspace, "overlay.source_unavailable", retryable: true);
    }

}
