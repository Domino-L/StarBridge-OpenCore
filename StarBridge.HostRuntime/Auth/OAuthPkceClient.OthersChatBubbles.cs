using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private const string ChatBubblesBatchPath = "app-api/starbridge/v1/appearance/chat-bubbles:batch";

    /// The Core user id behind a direct-message peer reference this account
    /// scope already holds; null when unknown or held for another scope.
    internal long? TryCorePeerId(string scope, string reference)
    {
        lock (_directGate)
            return _directOwner == scope && _directPeers.TryGetValue(reference, out var value) ? value.Id : null;
    }

    // Trade references are stable per owner. Retire only their appearance
    // eligibility on a generation change, preserving trade conversation state.
    private object _tradeBubbleEpoch = new();

    internal void RetireTradeBubblePeers()
    {
        lock (_chatGate) _tradeBubbleEpoch = new();
    }

    internal long? TryTradeBubblePeerId(string owner, string reference)
    {
        lock (_chatGate)
            return _chatPeers.TryGetValue(owner + "\n" + reference, out var target) &&
                target.BubbleEpoch == _tradeBubbleEpoch && target.Peer > 0 ? target.Peer : null;
    }

    /// Tests register a peer the way a conversation read does.
    internal string RememberDirectPeerForTests(long id, string scope) =>
        RegisterDirectPeer(id, "", scope, () => { }).Reference;

    /// Hong Kong answers only people who have a bubble equipped; the rest are absent.
    internal Task<(IReadOnlyDictionary<long, (string ItemId, long Version)> Result, ScmOAuthSession ActiveSession)>
        ReadChatBubblesAsync(ScmOAuthSession session, IReadOnlyList<long> coreUserIds, CancellationToken token,
            Action<ScmOAuthSession> sessionReady)
    {
        if (coreUserIds.Count is < 1 or > OthersChatBubbles.MaxIdsPerCall)
            throw new ArgumentOutOfRangeException(nameof(coreUserIds));
        return SendResourceRequestAsync(session, async (active, ct) =>
        {
            if (!active.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                throw new ScmApiForbiddenException("Appearance authorization scope is missing.");
            using var request = new HttpRequestMessage(HttpMethod.Post,
                new Uri(options.ResourceServerBaseUri, ChatBubblesBatchPath))
            {
                Content = JsonContent.Create(new { coreUserIds })
            };
            request.Headers.CacheControl = new CacheControlHeaderValue { NoStore = true };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            return await ReadChatBubblesResponseAsync(response, coreUserIds, ct).ConfigureAwait(false);
        }, token, sessionReady);
    }

    private static async Task<IReadOnlyDictionary<long, (string ItemId, long Version)>> ReadChatBubblesResponseAsync(
        HttpResponseMessage response, IReadOnlyList<long> asked, CancellationToken token)
    {
        switch (response.StatusCode)
        {
            case HttpStatusCode.Unauthorized:
                throw new ScmApiAuthenticationException("Appearance authorization rejected.");
            case HttpStatusCode.Forbidden:
                throw new ScmApiForbiddenException("Appearance authorization forbidden.");
            // Before the route is deployed everyone keeps the standard bubble.
            case HttpStatusCode.NotFound:
                return new Dictionary<long, (string, long)>();
            case HttpStatusCode.OK:
                break;
            default:
                throw new AccountBridgeHostException("appearance.unavailable", retryable: true);
        }

        using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
            response.Content, token, 64 * 1024).ConfigureAwait(false);
        var root = document.RootElement;
        // The StarBridge Java envelope ({code, data}) or the bare data object.
        if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty("code", out var code))
        {
            if (code.ValueKind != JsonValueKind.Number || !code.TryGetInt64(out var value) || value != 0)
                throw new AccountBridgeHostException("appearance.unavailable", retryable: true);
            root = AppearanceField(root, "data", JsonValueKind.Object);
        }
        var wanted = asked.ToHashSet();
        var result = new Dictionary<long, (string, long)>();
        foreach (var entry in AppearanceField(root, "items", JsonValueKind.Array).EnumerateArray())
        {
            // Sent as numbers; a Long-as-string serializer is accepted too.
            if (entry.ValueKind != JsonValueKind.Object || !entry.TryGetProperty("id", out var raw))
                throw new JsonException("Invalid chat bubble entry.");
            var id = DirectNumber(raw);
            var item = AppearanceField(entry, "itemId", JsonValueKind.String).GetString()!;
            if (!wanted.Contains(id) || item.Length is <= 7 or > 100 ||
                !item.StartsWith("bubble.", StringComparison.Ordinal) ||
                !AppearanceField(entry, "version", JsonValueKind.Number).TryGetInt64(out var version) || version < 0 ||
                !result.TryAdd(id, (item, version)))
                throw new JsonException("Invalid chat bubble entry.");
        }
        return result;
    }
}
