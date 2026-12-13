using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Notifications;

public sealed class NotificationDndBridgeDispatcher : IBridgeRequestDispatcher
{
    public const string ChangedEvent = "notificationDnd.changed";
    public static IReadOnlyList<string> AdvertisedCapabilities { get; } =
        ["notificationDnd.read", "notificationDnd.turnOn", "notificationDnd.turnOff", "notificationDnd.save"];

    private readonly GlobalQuietRuntime _runtime;
    private readonly Func<long> _generation;
    private bool _disposed;

    public NotificationDndBridgeDispatcher(GlobalQuietRuntime runtime, Func<long> generation)
    {
        _runtime = runtime;
        _generation = generation;
        _runtime.Changed += Publish;
    }

    public event Action<BridgeEnvelope>? EventReady;

    internal void ResetSummaryForSession() => _runtime.ResetSummaryForSession();

    public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        try
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.SessionGeneration != _generation())
                throw new BridgeStaleGenerationException(request.SessionGeneration, _generation());
            if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
                !AdvertisedCapabilities.Contains(request.Name))
                return Error(request, "invalid_request");

            var root = request.Payload;
            var fields = request.Name switch
            {
                "notificationDnd.save" => new[] { "schemaVersion", "expectedRevision", "defaultDuration", "schedules", "rallyException" },
                "notificationDnd.turnOn" when root.ValueKind == JsonValueKind.Object && root.TryGetProperty("duration", out _) =>
                    new[] { "schemaVersion", "duration" },
                _ => new[] { "schemaVersion" }
            };
            RequireFields(root, fields);
            if (root.GetProperty("schemaVersion").GetInt32() != 1)
                return Error(request, "invalid_request");

            var snapshot = request.Name switch
            {
                "notificationDnd.read" => _runtime.Refresh(),
                "notificationDnd.turnOn" => _runtime.TurnOn(root.TryGetProperty("duration", out var duration) ? ReadDuration(duration) : null),
                "notificationDnd.turnOff" => _runtime.TurnOff(),
                _ => _runtime.SaveSettings(ReadDuration(root.GetProperty("defaultDuration")), ReadSchedules(root.GetProperty("schedules")),
                    root.GetProperty("rallyException").GetBoolean(), root.GetProperty("expectedRevision").GetInt64())
            };
            if (snapshot is null)
                return Error(request, "write_conflict");

            var state = snapshot.State;
            return Batch(BridgeEnvelope.Response(request, BridgePayload.KeepNulls(new
            {
                state.SchemaVersion, state.Revision, state.Manual, state.Schedules, state.SkippedOccurrences,
                state.DefaultDuration, state.RallyException, snapshot.Current
            }), preserveRequestAccountContext: false));
        }
        catch (OperationCanceledException)
        {
            return Batch(BridgeEnvelope.CancelledResponse(request));
        }
        catch (BridgeProtocolException error)
        {
            return Error(request, error.Code);
        }
        catch (Exception error) when (error is InvalidOperationException or ArgumentException or FormatException
            or OverflowException or KeyNotFoundException or JsonException)
        {
            return Error(request, "invalid_request");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return Error(request, request.Name == "notificationDnd.read" ? "read_failed" : "write_failed");
        }
    }

    private static GlobalQuietDuration ReadDuration(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object || !value.TryGetProperty("kind", out var kind))
            throw new JsonException("A duration kind is required.");
        var fields = kind.GetString() switch
        {
            "minutes" => new[] { "kind", "minutes" },
            "until" => new[] { "kind", "time", "day" },
            _ => new[] { "kind" }
        };
        RequireFields(value, fields);
        var duration = value.Deserialize<GlobalQuietDuration>(GlobalQuietStore.Json);
        return duration?.IsValid == true ? duration : throw new JsonException("Invalid quiet duration.");
    }

    private static IReadOnlyList<GlobalQuietSchedule> ReadSchedules(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > 8)
            throw new JsonException("Invalid quiet schedules.");
        foreach (var schedule in value.EnumerateArray())
            RequireFields(schedule, ["id", "start", "end", "days"]);
        return value.Deserialize<GlobalQuietSchedule[]>(GlobalQuietStore.Json)!;
    }

    private static void RequireFields(JsonElement value, string[] fields)
    {
        if (value.ValueKind != JsonValueKind.Object)
            throw new JsonException("Expected a request object.");
        var remaining = new HashSet<string>(fields, StringComparer.Ordinal);
        foreach (var property in value.EnumerateObject())
            if (!remaining.Remove(property.Name))
                throw new JsonException("Unknown or duplicate quiet field.");
        if (remaining.Count != 0)
            throw new JsonException("Missing quiet field.");
    }

    private void Publish(GlobalQuietSnapshot snapshot)
    {
        if (_disposed)
            return;
        EventReady?.Invoke(BridgeEnvelope.Event(ChangedEvent, _generation(), 0, BridgePayload.KeepNulls(new
        {
            snapshot.State.SchemaVersion, snapshot.Current.Active, snapshot.Current.Reason, snapshot.Current.UntilUtc,
            snapshot.State.RallyException, snapshot.State.Revision
        })));
    }

    private static ValueTask<BridgeDispatchBatch> Batch(BridgeEnvelope response) =>
        ValueTask.FromResult(new BridgeDispatchBatch(response, []));

    private static ValueTask<BridgeDispatchBatch> Error(BridgeEnvelope request, string code) =>
        Batch(BridgeEnvelope.ErrorResponse(request, new BridgeError("notificationDnd." + code, "Global quiet action could not be completed.")));

    public void Dispose()
    {
        _disposed = true;
        _runtime.Changed -= Publish;
    }
}
