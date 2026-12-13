using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Onboarding;

/// <summary>
/// D415: remembers the points shop's last tab per profile across restarts.
/// Same profile scope and availability as guide state; its own file and requests.
/// </summary>
public sealed class PointsShopTabBridgeDispatcher : IBridgeRequestDispatcher
{
    public const string Capability = "points.shopTab.v1";
    public const string ReadRequest = "points.shopTab.read";
    public const string WriteRequest = "points.shopTab.write";
    public static bool Handles(string name) => name is ReadRequest or WriteRequest;

    /// <summary>Advertised only where guide state is advertised.</summary>
    public static IReadOnlyList<string> AdvertisedCapabilities(IBridgeRequestDispatcher? guideState, IBridgeRequestDispatcher? shopTab) =>
        guideState is not null && shopTab is not null ? [Capability] : [];

    private readonly PointsShopTabStore _store;
    private readonly Func<FirstUseModeRuntime.GuideScope?> _scope;
    private readonly Func<long> _generation;
    private readonly object _gate = new();
    private volatile bool _disposed;
    internal PointsShopTabBridgeDispatcher(string root, Func<FirstUseModeRuntime.GuideScope?> scope, Func<long> generation)
    { _store = new(root); _scope = scope; _generation = generation; }
    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        lock (_gate)
        {
            try
            {
                token.ThrowIfCancellationRequested();
                BridgeEnvelopeValidator.ValidateWireShape(request); BridgeEnvelopeValidator.RequireCurrentVersion(request);
                if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null || !Handles(request.Name))
                    PointsShopTabStore.Invalid();
                var write = request.Name == WriteRequest;
                var tab = Validate(request.Payload, write);
                bool SessionCurrent() => !_disposed && request.SessionGeneration >= 0 && request.SessionGeneration == _generation() && !token.IsCancellationRequested;
                if (!SessionCurrent()) return ValueTask.FromResult(Error(request, "points.shopTab.context_changed"));
                var scope = _scope();
                if (scope is null) return ValueTask.FromResult(Ok(request, false, null));
                bool Current() => SessionCurrent() && scope == _scope();
                var value = write ? _store.Write(scope.ProfileId, tab, Current) : _store.Read(scope.ProfileId);
                if (!Current()) return ValueTask.FromResult(Error(request, "points.shopTab.context_changed"));
                return ValueTask.FromResult(Ok(request, true, value));
            }
            catch (LocalFirstUseException e) { return ValueTask.FromResult(Error(request, e.Code)); }
            catch (OperationCanceledException) { return ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.CancelledResponse(request with { AccountContext = null }), [])); }
            catch (Exception e) when (e is JsonException or InvalidOperationException or ArgumentException or KeyNotFoundException)
            { return ValueTask.FromResult(Error(request, "points.shopTab.invalid_request")); }
            catch { return ValueTask.FromResult(Error(request, "points.shopTab.storage_failed")); }
        }
    }

    private static string? Validate(JsonElement payload, bool write)
    {
        if (payload.ValueKind != JsonValueKind.Object) PointsShopTabStore.Invalid();
        var names = payload.EnumerateObject().Select(p => p.Name).ToArray();
        if (!write) { if (names.Length != 0) PointsShopTabStore.Invalid(); return null; }
        if (names is not ["tab"]) PointsShopTabStore.Invalid();
        var tab = payload.GetProperty("tab");
        if (tab.ValueKind == JsonValueKind.Null) return null;
        if (tab.ValueKind != JsonValueKind.String) PointsShopTabStore.Invalid();
        var value = tab.GetString();
        if (value is null || !PointsShopTabStore.ValidTab(value)) PointsShopTabStore.Invalid();
        return value;
    }

    private static BridgeDispatchBatch Ok(BridgeEnvelope request, bool available, string? tab) =>
        new(BridgeEnvelope.Response(request, new PointsShopTabResponse(1, available, tab), preserveRequestAccountContext: false), []);
    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request with { AccountContext = null }, new(code, "Points shop tab could not be saved or read.", true)), []);
    public void Dispose() => _disposed = true;

    private sealed record PointsShopTabResponse(
        [property: System.Text.Json.Serialization.JsonPropertyName("schemaVersion")] int SchemaVersion,
        [property: System.Text.Json.Serialization.JsonPropertyName("available")] bool Available,
        [property: System.Text.Json.Serialization.JsonPropertyName("tab"),
            System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)] string? Tab);
}
