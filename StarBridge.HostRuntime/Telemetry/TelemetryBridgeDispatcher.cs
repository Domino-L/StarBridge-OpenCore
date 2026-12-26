using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Telemetry;

public sealed class GameTelemetryRuntime : IAsyncDisposable
{
    public static GameTelemetryRuntime Start() => new();
    public ValueTask DisposeAsync() => ValueTask.CompletedTask;
}

public enum QuantumTravelPhase { None, Spooling, Aligning, Traveling }
public sealed record QuantumTravelState(QuantumTravelPhase Phase, string? Destination,
    double? RemainingSeconds, double? Progress, double? RemainingKm, DateTimeOffset ObservedAt);
public sealed record OverlayTelemetryFacts(QuantumTravelState QuantumTravelState, bool TelemetryHintAllowed);

// Open Core only acknowledges the bridge contract. No subscriptions or preference writes.
public sealed class TelemetryBridgeDispatcher : IBridgeRequestDispatcher
{
    public const string Changed = "gameTelemetry.changed";
    public const string Readings = "gameTelemetry.readings";
    private const string Get = "gameTelemetry.getStatus";
    public static IReadOnlyList<string> Requests { get; } =
    [
        Get, "gameTelemetry.setAchievementsByTelemetry", "gameTelemetry.setInGameHint",
        "gameTelemetry.setHomeTelemetryNoticeDismissed", "gameTelemetry.setReadingsVisible"
    ];

    private readonly Func<long> _generation;
    private volatile bool _disposed;
    public TelemetryBridgeDispatcher(GameTelemetryRuntime? runtime, ApplicationPreferencesBridgeDispatcher preferences,
        Func<long> generation, Func<long, object, BridgeEnvelope> createEvent, Action<OverlayTelemetryFacts> overlay,
        TimeProvider? time = null) => _generation = generation;

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
    internal void Disconnect() { }
    internal bool AchievementsEnabled => false;
    internal event Action? AchievementsSwitched { add { } remove { } }
    public void Dispose() => _disposed = true;

    private sealed record StatusPayload(int SchemaVersion, string Status,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] string? UnreadableSince,
        bool AchievementsByTelemetry, bool InGameHint, bool ShowHomeNotice, bool GameTelemetryKnownOn);

    public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        static ValueTask<BridgeDispatchBatch> Reply(BridgeEnvelope response) =>
            ValueTask.FromResult(new BridgeDispatchBatch(response, []));
        ValueTask<BridgeDispatchBatch> Error(string code) => Reply(BridgeEnvelope.ErrorResponse(request,
            new BridgeError(code, "Telemetry status unavailable.")));

        if (cancellationToken.IsCancellationRequested) return Reply(BridgeEnvelope.CancelledResponse(request));
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var payload = request.Payload;
            var read = request.Name == Get;
            if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext != null ||
                !Requests.Contains(request.Name) || payload.ValueKind != JsonValueKind.Object ||
                payload.EnumerateObject().Count() != (read ? 1 : 2) ||
                !payload.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                !version.TryGetInt32(out var schema) || schema != 1 ||
                !read && (!payload.TryGetProperty("value", out var flag) ||
                    flag.ValueKind is not (JsonValueKind.True or JsonValueKind.False)))
                return Error(BridgeErrorCodes.InvalidEnvelope);
            if (_disposed || request.SessionGeneration != _generation()) return Error("gameTelemetry.unavailable");
            return Reply(BridgeEnvelope.Response(request, new StatusPayload(1, "gameNotRunning", null, false, false, false, false),
                preserveRequestAccountContext: false));
        }
        catch (BridgeProtocolException e) { return Error(e.Code); }
    }
}
