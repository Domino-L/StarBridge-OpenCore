using StarBridge.HostRuntime.Overlay;

namespace StarBridge.Desktop.Tests;

internal static class OverlayTestGraphics
{
    // Show wraps render-thread startup failures. Never hide an unrelated failure
    // reported alongside an unsupported device.
    internal static bool IsSoftwareOnly(Exception error) => error switch
    {
        OverlayGraphicsUnsupportedException => true,
        AggregateException aggregate => aggregate.InnerExceptions.Count > 0 &&
            aggregate.InnerExceptions.All(IsSoftwareOnly),
        { InnerException: { } inner } => IsSoftwareOnly(inner),
        _ => false
    };

    // NativeInformationOverlayRuntime turns the same exception into a sticky failure.
    internal static bool IsSoftwareOnly(InformationOverlayRuntimeSnapshot? state) => state is
        { WindowState: "failed", FailureCode: "overlay.graphics_unsupported", Retryable: false, IsVisible: false };

    internal static bool SkipIfUnsupported(string name, InformationOverlayRuntimeSnapshot? state)
    {
        if (!IsSoftwareOnly(state)) return false;
        Skip(name);
        return true;
    }

    internal static void Skip(string name) =>
        Console.WriteLine($"SKIP {name}: overlay needs a hardware GPU (software adapter only)");
}
