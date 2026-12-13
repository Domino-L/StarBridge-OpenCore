using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private Uri ShipKeyEndpoint => new(options.ResourceServerBaseUri, "app-api/starbridge/v1/ship-key");
    private Uri ShipImageScopeEndpoint => new(options.ResourceServerBaseUri, "app-api/starbridge/v1/ship-image-scope");
    internal const string ShipImageScopeUnsupported = "hangar.image_scope_unavailable";

    internal Task<(ShipKeySecret Result, ScmOAuthSession ActiveSession)> ReadShipKeyAsync(
        ScmOAuthSession session, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null) =>
        SendResourceRequestAsync(session, async (active, ct) =>
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, ShipKeyEndpoint);
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                completionOption: HttpCompletionOption.ResponseHeadersRead);
            if (IsShipResourceUnsupported(response.StatusCode))
                throw new AccountBridgeHostException(ShipKeyGate.UnsupportedCode);
            await ScmHttpClient.EnsureSuccessAsync(response, "Hangar ship key read", ct);
            return await ParseShipKey(response, ct);
        }, token, sessionReady, optionalResource: true);

    internal Task<(LocalHangarStore.ImageScopeRemote Result, ScmOAuthSession ActiveSession)> SyncShipImageScopeAsync(
        ScmOAuthSession session, LocalHangarStore.ImageScopeKeyedWork work, Action current,
        CancellationToken token, Action<ScmOAuthSession>? sessionReady = null) =>
        SendResourceRequestAsync(session, async (active, ct) =>
        {
            async Task<HttpResponseMessage> Send(HttpRequestMessage request)
            {
                current();
                ct.ThrowIfCancellationRequested();
                return await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                    completionOption: HttpCompletionOption.ResponseHeadersRead);
            }

            async Task<LocalHangarStore.ImageScopeRemote> Read()
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, ShipImageScopeEndpoint);
                using var response = await Send(request);
                await EnsureShipImageScopeSuccessAsync(response, ct);
                return await ReadScope(response, ct);
            }

            var remote = await Read();
            for (var attempt = 0; ; attempt++)
            {
                var merged = work.Merge(remote.Ids, remote.Revision);
                if (merged.ToHashSet(StringComparer.Ordinal).SetEquals(remote.Ids)) return remote;

                using var request = new HttpRequestMessage(HttpMethod.Put, ShipImageScopeEndpoint)
                {
                    Content = JsonContent.Create(new
                    {
                        schemaVersion = 1,
                        revision = remote.Revision,
                        catalogImageOnlyInstanceIds = merged
                    })
                };
                using var response = await Send(request);
                if (response.StatusCode != HttpStatusCode.Conflict)
                {
                    await EnsureShipImageScopeSuccessAsync(response, ct);
                    return new LocalHangarStore.ImageScopeRemote((await ReadScope(response, ct)).Revision, merged);
                }
                if (attempt == 1) throw new AccountBridgeHostException("hangar.image_scope_conflict");
                response.Dispose();
                remote = await Read();
            }
        }, token, sessionReady, optionalResource: true);

    private static bool IsShipResourceUnsupported(HttpStatusCode status) =>
        status is HttpStatusCode.NotFound or HttpStatusCode.Forbidden;

    private static Task EnsureShipImageScopeSuccessAsync(HttpResponseMessage response, CancellationToken token)
    {
        if (IsShipResourceUnsupported(response.StatusCode))
            throw new AccountBridgeHostException(ShipImageScopeUnsupported);
        return ScmHttpClient.EnsureSuccessAsync(response, "Hangar image scope", token);
    }

    private static async Task<LocalHangarStore.ImageScopeRemote> ReadScope(HttpResponseMessage response, CancellationToken token)
    {
        using var json = await Account.LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, token, 2 * 1024 * 1024);
        var root = json.RootElement;
        if (root.ValueKind != JsonValueKind.Object ||
            !root.TryGetProperty("revision", out var value) || value.ValueKind != JsonValueKind.Number ||
            !value.TryGetInt64(out var revision) || revision < 0 ||
            !root.TryGetProperty("catalogImageOnlyInstanceIds", out var list) || list.ValueKind != JsonValueKind.Array ||
            list.GetArrayLength() > 10000)
            throw new JsonException("Invalid image scope.");
        var ids = new List<string>();
        foreach (var id in list.EnumerateArray())
        {
            if (id.ValueKind != JsonValueKind.String || id.GetString() is not { Length: > 0 and <= 128 } text)
                throw new JsonException("Invalid image scope instance.");
            ids.Add(text);
        }
        return new(revision, ids.Distinct(StringComparer.Ordinal).ToArray());
    }

    private static async Task<ShipKeySecret> ParseShipKey(HttpResponseMessage response, CancellationToken deadline)
    {
        using var json = await Account.LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, deadline, 4096);
        var root = json.RootElement;
        if (root.ValueKind != JsonValueKind.Object || root.EnumerateObject().Count() != 2 ||
            !root.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
            !version.TryGetInt32(out var schema) || schema != 1 ||
            !root.TryGetProperty("key", out var key) || key.ValueKind != JsonValueKind.String)
            throw new JsonException("Invalid ship key.");
        byte[] bytes;
        try { bytes = Convert.FromBase64String(key.GetString()!); }
        catch (FormatException error) { throw new JsonException("Invalid ship key.", error); }
        if (bytes.Length != 32) throw new JsonException("Invalid ship key.");
        return new ShipKeySecret(bytes);
    }
}
