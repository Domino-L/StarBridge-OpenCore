using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

/// <summary>Public organization metadata addressed by an explicit RSI SID.</summary>
public sealed class PublicOrganizationBridgeDispatcher(Uri apiBase, DeviceNetworkAdmission network,
    Func<long> generation, HttpMessageHandler? handler = null) : IBridgeRequestDispatcher
{
    public const string Capability = "officialFleet.publicOrganization";
    private readonly HttpClient _client = new(handler ?? new HttpClientHandler
    {
        UseCookies = false,
        UseDefaultCredentials = false,
        AllowAutoRedirect = false
    }) { Timeout = TimeSpan.FromSeconds(12) };

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request,
            new(code, "Public organization unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            var body = request.Payload;
            if (request.Name != Capability || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || body.ValueKind != JsonValueKind.Object ||
                body.EnumerateObject().Count() != 2 ||
                !body.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                !version.TryGetInt32(out var schema) || schema != 1 ||
                !body.TryGetProperty("sid", out var key) || key.ValueKind != JsonValueKind.String ||
                key.GetString() is not { Length: >= 1 and <= 10 } sid ||
                !sid.All(character => char.IsAsciiLetterUpper(character) || char.IsAsciiDigit(character)))
                return Error("officialFleet.invalid_request");
            if (current < 0 || current != request.SessionGeneration)
                return Error("officialFleet.context_changed");
            using var work = network.Enter(token);
            if (work is null) return Error("officialFleet.offline");
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
            deadline.CancelAfter(TimeSpan.FromSeconds(12));
            var url = new Uri(apiBase, "app-api/member/organization/get?sid=" + Uri.EscapeDataString(sid));
            work.RequireCurrent();
            using var response = await _client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, deadline.Token, 1024 * 1024);
            var envelope = json.RootElement;
            if (envelope.GetProperty("code").GetInt32() != 0 || envelope.GetProperty("data") is not { ValueKind: JsonValueKind.Object } data)
                return Error("officialFleet.unavailable");
            var id = OfficialFleetPublicId.Read(data.GetProperty("id"));
            if (id <= 0) return Error("officialFleet.unavailable");
            var sourceRef = $"officialFleet:{id}";
            var profile = OfficialFleetReadModel.Profile(data, sourceRef, sid);
            work.RequireCurrent();
            return generation() == current
                ? new(BridgeEnvelope.Response(request, new { schemaVersion = 1, sid, sourceRef, profile,
                    name = OrganizationName(data),
                    profileRead = new AccountBridgeOfficialFleetProfileRead("available", DateTimeOffset.UtcNow) }), [])
                : Error("officialFleet.context_changed");
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is HttpRequestException or JsonException or IOException or
            BridgeProtocolException or AccountBridgeHostException or InvalidOperationException or KeyNotFoundException or
            FormatException or OverflowException or System.Text.RegularExpressions.RegexMatchTimeoutException)
        { return Error("officialFleet.unavailable"); }
    }

    private static string? OrganizationName(JsonElement data) =>
        data.TryGetProperty("name", out var value) && value.ValueKind == JsonValueKind.String &&
        value.GetString() is { Length: > 0 and <= 128 } name ? name : null;

    public void Dispose() => _client.Dispose();
}
