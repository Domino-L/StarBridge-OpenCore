using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.HomeFeedHttp;

namespace StarBridge.HostRuntime;

public sealed class OfficialStatusBridgeDispatcher(Uri? apiBase, DeviceNetworkAdmission network, Func<long> generation,
    HttpMessageHandler? handler = null, TimeProvider? time = null, Func<bool>? connected = null) : IBridgeRequestDispatcher
{
    public const string Read = "home.officialStatus";
    private readonly HttpClient _http = Create(handler);
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly SemaphoreSlim _refresh = new(1, 1);
    private Summary? _last;
    private DateTimeOffset _expires;

    private sealed record Service(string Key, string Status);
    private sealed record Summary(string State, string? UpdatedAt, string? FetchedAt, Service[] Services);

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Reply(object body) => new(BridgeEnvelope.Response(request, body), []);
        BridgeDispatchBatch Error() => new(BridgeEnvelope.ErrorResponse(request with { AccountContext = null },
            new("home.invalid_request", "Invalid status request.", false)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.Name != Read || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || request.SessionGeneration != generation() ||
                request.Payload.ValueKind != JsonValueKind.Object || request.Payload.EnumerateObject().Any())
                return Error();

            if (apiBase is null) return Reply(new { state = "unavailable" });
            using var work = network.Enter(token);
            if (work is null || connected?.Invoke() == false) return Reply(new { state = "offline" });
            await _refresh.WaitAsync(work.Token).ConfigureAwait(false);
            try
            {
                work.RequireCurrent();
                if (request.SessionGeneration != generation()) return Error();
                if (_last != null && _time.GetUtcNow() < _expires) return Reply(_last);

                Summary? next;
                try
                {
                    using var document = await GetAsync(_http, apiBase, "official-status", work.Token).ConfigureAwait(false);
                    next = Parse(document.RootElement);
                }
                catch (Exception ex) when (ex is HttpRequestException or IOException or JsonException or OperationCanceledException)
                {
                    work.RequireCurrent();
                    if (request.SessionGeneration != generation()) return Error();
                    return _last == null ? Reply(new { state = "unavailable" }) : Reply(_last with { State = "stale" });
                }
                work.RequireCurrent();
                if (request.SessionGeneration != generation()) return Error();
                // Java's fetchedAt can already be old. Cache from local receipt instead.
                _last = next;
                _expires = _time.GetUtcNow().AddSeconds(120);
                return next is null ? Reply(new { state = "unavailable" }) : Reply(next);
            }
            finally { _refresh.Release(); }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (ObjectDisposedException) { return Reply(new { state = "offline" }); }
        catch (BridgeProtocolException) { return Error(); }
    }

    private static Summary? Parse(JsonElement root)
    {
        var state = Field(root, "state");
        if (state == "unavailable") return null;
        if (state is not ("ok" or "stale") || !root.TryGetProperty("services", out var services) ||
            services.ValueKind != JsonValueKind.Array) throw new JsonException();

        var rows = new Dictionary<string, Service>();
        foreach (var service in services.EnumerateArray())
        {
            var key = Field(service, "key");
            if (key is not ("platform" or "persistentUniverse" or "arenaCommander")) continue;
            var status = Field(service, "status");
            rows[key] = new(key, status switch
            {
                "operational" or "degraded" or "disrupted" or "down" or "maintenance" or "incident" => status,
                _ => "unknown"
            });
        }
        return new(state, Field(root, "updatedAt"), Field(root, "fetchedAt"), rows.Values.ToArray());
    }

    public void Dispose() => _http.Dispose();
}
