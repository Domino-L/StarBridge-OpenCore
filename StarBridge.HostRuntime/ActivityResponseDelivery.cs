using StarBridge.NativeBridge;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Runtime.CompilerServices;

namespace StarBridge.HostRuntime;

internal sealed class ActivityResponseDelivery(object gate, long connectionGeneration, Func<bool> current,
    ActivityFrameDrain? drain = null,
    Func<BridgeEnvelope, BridgeEnvelope>? fallback = null, Func<bool>? fallbackCurrent = null)
{
    private static readonly ConditionalWeakTable<BridgeEnvelope, ActivityResponseDelivery> Deliveries = new();

    internal static BridgeEnvelope Bind(BridgeEnvelope response, ActivityResponseDelivery delivery)
    {
        Deliveries.AddOrUpdate(response, delivery);
        return response;
    }

    internal static ActivityResponseDelivery? For(BridgeEnvelope response) => Deliveries.TryGetValue(response, out var delivery) ? delivery : null;

    internal bool IsCurrent() => drain?.IsRetired != true && current();

    internal ActivityResponseDelivery WithCurrent(Func<bool> additional) =>
        new(gate, connectionGeneration, () => current() && additional(), drain,
            fallback, fallbackCurrent is null ? null : () => fallbackCurrent() && additional());

    internal BridgeEnvelope Stamp(BridgeEnvelope response)
    {
        var payload = response.Payload.ValueKind == JsonValueKind.Object
            ? JsonNode.Parse(response.Payload.GetRawText())!.AsObject() : new JsonObject();
        payload["connectionGeneration"] = connectionGeneration;
        return response with { Payload = JsonSerializer.SerializeToElement(payload) };
    }

    internal BridgeEnvelope? Select(BridgeEnvelope response, out TaskCompletionSource? completion)
    {
        completion = null;
        lock (gate)
        {
            // The fallback is for responses only; an event with a stale delivery is always dropped.
            if (fallback is not null && response.MessageType == BridgeMessageTypes.Response &&
                response.Status != BridgeResponseStatuses.Ok) return response;
            if (IsCurrent())
            {
                completion = drain?.BeginWrite();
                return response;
            }
            if (fallback is not null && response.MessageType == BridgeMessageTypes.Response &&
                fallbackCurrent?.Invoke() == true) return fallback(response);
            return response.MessageType == BridgeMessageTypes.Response
                ? BridgeEnvelope.ErrorResponse(response, new("activities.staleScope", "Activity scope changed."))
                : null;
        }
    }
}
