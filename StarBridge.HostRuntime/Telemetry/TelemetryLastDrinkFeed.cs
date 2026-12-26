using StarBridge.HostRuntime.Achievements;

namespace StarBridge.HostRuntime.Telemetry;

// Open Core has no telemetry source; the feed never raises.
internal sealed class TelemetryLastDrinkFeed : IDisposable
{
    internal TelemetryLastDrinkFeed(GameTelemetryRuntime? runtime, LastDrinkDetector detector, Func<bool> enabled, TimeProvider? time = null) { }
    internal event Action<DateTimeOffset, DateTimeOffset>? Qualified { add { } remove { } }
    internal void SwitchChanged() { }
    public void Dispose() { }
}
