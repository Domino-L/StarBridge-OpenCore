using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Ships;

public sealed class ShipSpecificationsBridgeDispatcher(Uri baseUri, Lifecycle.DeviceNetworkAdmission network,
    Func<long> generation, HttpMessageHandler? handler = null) : IBridgeRequestDispatcher
{
    public const string Capability = "ships.specifications";
    private readonly ScmShipSpecificationReader _reader = new(baseUri, handler);

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
    public void Dispose() => _reader.Dispose();

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request, CancellationToken token = default)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            if (request.Name != Capability || request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
                current < 0 || request.SessionGeneration != current)
                return ShipSpecificationError(request, "ships.context_changed");
            var body = request.Payload;
            if (body.ValueKind != JsonValueKind.Object || body.GetRawText().Length > 1024 ||
                body.GetProperty("schemaVersion").GetInt32() != 1 ||
                body.EnumerateObject().Select(p => p.Name).Distinct().Count() != body.EnumerateObject().Count() ||
                body.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "model" or "refresh")) ||
                body.GetProperty("model").GetString() is not { Length: > 0 and <= 240 } model || model.Any(char.IsControl))
                return ShipSpecificationError(request, "ships.invalid_request");
            using var work = network.Enter(token);
            if (work is null) return ShipSpecificationError(request, "ships.offline");
            var refresh = body.TryGetProperty("refresh", out var field) && field.GetBoolean();
            work.RequireCurrent();
            var result = await _reader.ReadAsync(model, refresh, work.Token).ConfigureAwait(false);
            work.RequireCurrent();
            if (generation() != current) return ShipSpecificationError(request, "ships.context_changed");
            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, specifications = result }), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (BridgeProtocolException error)
        { return new(BridgeEnvelope.ErrorResponse(request, new(error.Code, error.Message)), []); }
        catch (HttpRequestException) { return ShipSpecificationError(request, "ships.unavailable"); }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        { return ShipSpecificationError(request, "ships.invalid_request"); }
    }

    private static BridgeDispatchBatch ShipSpecificationError(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request, new(code, "Ship specifications could not be loaded.", code == "ships.unavailable")), []);
}
