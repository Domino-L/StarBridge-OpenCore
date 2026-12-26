namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    // The telemetry reader is not part of the public source, so there is nothing to drive through the overlay here.
    internal static void RunMembersTelemetry() =>
        Console.WriteLine("SKIP visor members telemetry: unavailable in Open Core");
}
