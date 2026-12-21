using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed class OfficialStatusBridgeDispatcher(DeviceNetworkAdmission network, Func<long> generation,
    HttpMessageHandler? handler = null, TimeProvider? time = null, Func<bool>? connected = null) : IBridgeRequestDispatcher
{
    public const string Read = "home.officialStatus";
    private const string Source = "https://status.robertsspaceindustries.com/index.json";
    private readonly HttpClient _http = new(handler ?? new HttpClientHandler
    {
        AllowAutoRedirect = false, UseCookies = false
    })
    {
        Timeout = TimeSpan.FromSeconds(8),
        MaxResponseContentBufferSize = 1024 * 1024
    };
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly SemaphoreSlim _refresh = new(1, 1);
    private Summary? _last;

    private sealed record Service(string Key, string Status);
    private sealed record Summary(Service[] Services,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] DateTime? UpdatedAt,
        DateTimeOffset FetchedAt, string State = "ok");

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

            using var work = network.Enter(token);
            if (work is null || connected?.Invoke() == false) return Reply(new { state = "offline" });
            await _refresh.WaitAsync(work.Token).ConfigureAwait(false);
            try
            {
                work.RequireCurrent();
                if (request.SessionGeneration != generation()) return Error();
                if (_last != null && _time.GetUtcNow() < _last.FetchedAt.AddSeconds(120))
                    return Reply(_last);

                Summary next;
                try
                {
                    using var message = new HttpRequestMessage(HttpMethod.Get, Source);
                    message.Headers.UserAgent.ParseAdd("StarBridge-Status/1.0");
                    using var response = await _http.SendAsync(message, work.Token).ConfigureAwait(false);
                    response.EnsureSuccessStatusCode();
                    using var document = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(work.Token)
                        .ConfigureAwait(false));
                    next = Parse(document.RootElement, _time.GetUtcNow());
                }
                catch (Exception ex) when (ex is HttpRequestException or IOException or JsonException or OperationCanceledException)
                {
                    work.RequireCurrent();
                    if (request.SessionGeneration != generation()) return Error();
                    return _last == null ? Reply(new { state = "unavailable" }) : Reply(_last with { State = "stale" });
                }
                work.RequireCurrent();
                if (request.SessionGeneration != generation()) return Error();
                _last = next;
                return Reply(next);
            }
            finally { _refresh.Release(); }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (ObjectDisposedException) { return Reply(new { state = "offline" }); }
        catch (BridgeProtocolException) { return Error(); }
    }

    private static Summary Parse(JsonElement root, DateTimeOffset fetchedAt)
    {
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("systems", out var systems) ||
            systems.ValueKind != JsonValueKind.Array) throw new JsonException();

        static string? Field(JsonElement item, string key) =>
            item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var value) &&
            value.ValueKind == JsonValueKind.String ? value.GetString()?.Trim() : null;

        Service[] rows = [new("platform", "unknown"), new("persistentUniverse", "unknown"), new("arenaCommander", "unknown")];
        foreach (var system in systems.EnumerateArray())
        {
            var index = Field(system, "name")?.ToLowerInvariant() switch
            {
                "platform" => 0, "persistent universe" => 1, "arena commander" => 2, _ => -1
            };
            if (index < 0) continue;
            var status = Field(system, "status")?.ToLowerInvariant();
            rows[index] = rows[index] with { Status = status switch
            {
                "operational" or "degraded" or "disrupted" or "down" => status,
                "maintenance" or "notice" => "maintenance",
                _ => "unknown"
            }};
        }

        DateTime? updated = null;
        var stamp = $"{Field(root, "buildDate")}T{Field(root, "buildTime")}";
        var zone = Field(root, "buildTimezone");
        if (DateTime.TryParseExact(stamp, ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"],
            CultureInfo.InvariantCulture, DateTimeStyles.None, out var wall))
        {
            if (string.Equals(zone, "UTC", StringComparison.OrdinalIgnoreCase))
                updated = DateTime.SpecifyKind(wall, DateTimeKind.Utc);
            else
                updated = wall;
        }
        return new(rows, updated, fetchedAt);
    }

    public void Dispose() => _http.Dispose();
}
