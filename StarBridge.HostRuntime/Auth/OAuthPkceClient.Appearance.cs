using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal Task<(JsonElement Result, ScmOAuthSession ActiveSession)> SendAppearanceAsync(
        ScmOAuthSession session, AppearanceRequest call, CancellationToken token, Action<ScmOAuthSession> sessionReady)
    {
        var putAttempts = 0;
        return SendResourceRequestAsync(session, async (active, ct) =>
        {
            if (!active.Capabilities.Contains(call.Scope, StringComparer.Ordinal))
                throw new ScmApiForbiddenException("Appearance authorization scope is missing.");

            // Shared recovery can retry a superseded session. Preserve the client's idempotency key.
            if (call.Equipment is not null && ++putAttempts > 2)
                throw new AccountBridgeHostException("appearance.unavailable", retryable: true);

            using var request = new HttpRequestMessage(call.IsWrite ? HttpMethod.Put : HttpMethod.Get,
                new Uri(options.ResourceServerBaseUri, call.RelativePath));
            request.Headers.CacheControl = new CacheControlHeaderValue { NoStore = true };
            if (call.Equipment is { } equipment)
                request.Content = JsonContent.Create(equipment);
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            return await ReadAppearanceResponseAsync(response, call.IsWrite, ct).ConfigureAwait(false);
        }, token, sessionReady);
    }

    private static async Task<JsonElement> ReadAppearanceResponseAsync(
        HttpResponseMessage response, bool isWrite, CancellationToken token)
    {
        var status = response.StatusCode;
        switch (status)
        {
            case HttpStatusCode.Unauthorized:
                throw new ScmApiAuthenticationException("Appearance authorization rejected.");
            case HttpStatusCode.Forbidden:
                throw new ScmApiForbiddenException("Appearance authorization forbidden.");
            case HttpStatusCode.NotFound:
                return JsonSerializer.SerializeToElement(new { schemaVersion = 1, state = "notLive" });
            case HttpStatusCode.TooManyRequests or >= HttpStatusCode.InternalServerError and <= (HttpStatusCode)599:
                throw new AccountBridgeHostException("appearance.unavailable", retryable: true);
            case HttpStatusCode.OK:
            case HttpStatusCode.Conflict when isWrite:
                break;
            default:
                throw new AccountBridgeHostException("appearance.invalid");
        }

        using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
            response.Content, token, 128 * 1024).ConfigureAwait(false);
        var root = document.RootElement;
        if (status == HttpStatusCode.Conflict)
        {
            var code = AppearanceField(root, "code", JsonValueKind.String).GetString();
            if (code is not ("not_owned" or "unknown_item"))
                throw new JsonException("Unknown appearance rejection.");
            return JsonSerializer.SerializeToElement(new { schemaVersion = 1, rejected = code });
        }
        if (isWrite)
        {
            var slot = ProjectAppearanceSlot(root);
            if (slot.Slot != AppearanceRequest.ChatBubble)
                throw new JsonException("Unexpected equipped slot.");
            return JsonSerializer.SerializeToElement(new { schemaVersion = 1, slot = slot.Slot,
                itemId = slot.ItemId, version = slot.Version });
        }

        if (!AppearanceField(root, "schemaVersion", JsonValueKind.Number).TryGetInt64(out var schema) || schema != 1)
            throw new JsonException("Unknown appearance schema.");
        var slots = AppearanceField(root, "slots", JsonValueKind.Array).EnumerateArray().Select(entry =>
        {
            var slot = ProjectAppearanceSlot(entry);
            return new { slot = slot.Slot, itemId = slot.ItemId, version = slot.Version };
        }).ToArray();
        return JsonSerializer.SerializeToElement(new { schemaVersion = 1, slots });
    }

    private static (string Slot, string? ItemId, long Version) ProjectAppearanceSlot(JsonElement entry)
    {
        var slot = AppearanceField(entry, "slot", JsonValueKind.String).GetString()!;
        if (!entry.TryGetProperty("itemId", out var item) || item.ValueKind is not (JsonValueKind.Null or JsonValueKind.String) ||
            !AppearanceField(entry, "version", JsonValueKind.Number).TryGetInt64(out var version) || version < 0)
            throw new JsonException("Invalid appearance slot.");
        return (slot, item.GetString(), version);
    }

    private static JsonElement AppearanceField(JsonElement root, string name, JsonValueKind kind)
    {
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty(name, out var value) || value.ValueKind != kind)
            throw new JsonException("Invalid appearance field.");
        return value;
    }
}
