using System.Text.Json;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime.Telemetry;
using StarBridge.NativeBridge;

internal static class GameTelemetryTests
{
    internal static readonly (string, Func<Task>)[] Cases =
        [("CX0751 telemetry unavailable in Open Core", Unavailable)];

    private static async Task Unavailable()
    {
        await using var runtime = GameTelemetryRuntime.Start();
        using var preferences = new ApplicationPreferencesBridgeDispatcher(
            new ApplicationPreferencesStore(Path.Combine(AppContext.BaseDirectory, Guid.NewGuid().ToString("N"))));
        using var dispatcher = new TelemetryBridgeDispatcher(runtime, preferences, () => 0,
            (_, _) => throw new InvalidOperationException(), _ => throw new InvalidOperationException());
        if (TelemetryBridgeDispatcher.Requests.Distinct().Count() != 5)
            throw new InvalidOperationException("Expected all five telemetry routes.");
        foreach (var name in TelemetryBridgeDispatcher.Requests)
        {
            object data = name == "gameTelemetry.getStatus" ? new { schemaVersion = 1 } : new { schemaVersion = 1, value = true };
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 0, data);
            var result = (await dispatcher.DispatchAsync(request)).Response.Payload;
            if (result.EnumerateObject().Count() != 7 || result.GetProperty("schemaVersion").GetInt32() != 1 ||
                result.GetProperty("status").GetString() != "gameNotRunning" ||
                result.GetProperty("unreadableSince").ValueKind != JsonValueKind.Null ||
                result.GetProperty("achievementsByTelemetry").GetBoolean() ||
                result.GetProperty("inGameHint").GetBoolean() || result.GetProperty("showHomeNotice").GetBoolean() ||
                result.GetProperty("gameTelemetryKnownOn").GetBoolean())
                throw new InvalidOperationException(name);
        }
    }
}
