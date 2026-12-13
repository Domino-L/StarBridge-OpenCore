using System.Globalization;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.NativeBridge;

internal static class UnifiedDirectRealTests
{
    private const string WebDirect = "/app-api/member/social/friends/dm/";
    private const string GatewaySocial = "/app-api/starbridge/v1/social/";

    internal static async Task Verify(string path)
    {
        using var fixture = JsonDocument.Parse(await File.ReadAllBytesAsync(path));
        var row = fixture.RootElement;
        var web = Origin(row, "webBaseUri");
        var core = Origin(row, "coreBaseUri");
        var gateway = Origin(row, "resourceBaseUri");
        var ws = row.TryGetProperty("webSocketBaseUri", out _) ? Origin(row, "webSocketBaseUri") : gateway;
        string[] scopes = ["profile.read", "social.chat.read", "social.chat.write", "trade.read", "trade.write"];
        var options = new ScmOAuthOptions("scm-local", web, core, gateway, "starbridge-desktop", "starbridge-api",
            "profile.read trade.read trade.write", "/oauth/callback", ws) { CoreDirectChat = true };
        Check(options.UnifiedDirectEnabled && core != gateway, "Fixture requires separate loopback Core and Java resource roots");
        var ownerToken = row.GetProperty("ownerToken").GetString();
        var peerToken = row.GetProperty("peerWebToken").GetString();
        var ownerId = Number(row, "ownerId");
        var order = row.GetProperty("orderNumber").GetString();
        Check(!string.IsNullOrWhiteSpace(ownerToken) && !string.IsNullOrWhiteSpace(peerToken) && ownerToken != peerToken &&
            ownerId > 0 && MarketplaceChat.ValidOrderNumber(order), "Fixture needs two separate TEST credentials and a seller order");

        var stamp = Guid.NewGuid().ToString("N");
        var session = new ScmOAuthSession("scm-local", "test-owner", "TEST member", ownerToken!,
            DateTimeOffset.UtcNow.AddMinutes(10), scopes);
        using var lane = new GatewayOnly(gateway);
        var oauth = new OAuthPkceClient(new ScmHttpClient(lane), new EmptyVault(), options);
        using var relay = new RelayTrap();
        var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "local", () => null, session,
            friends: new FriendsReader(new Uri("http://127.0.0.1:1/"), relay));
        using var runtime = new AccountBridgeRuntime(host);
        var webHttp = new ScmHttpClient();
        var webMessages = new Uri(core, WebDirect + ownerId.ToString(CultureInfo.InvariantCulture) + "/messages");

        async Task<JsonElement> Native(string name, object payload)
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), host.Generation, payload, host.CurrentContext);
            var result = (await runtime.DispatchAsync(request)).Response;
            Check(result.Status == BridgeResponseStatuses.Ok, $"Native {name} must succeed");
            Check(result.Payload.GetProperty("schemaVersion").GetInt32() == 1, "Native response must carry its schema version");
            return result.Payload;
        }

        async Task<JsonElement> Web(HttpMethod method, long after = 0, string? body = null)
        {
            using var request = new HttpRequestMessage(method, method == HttpMethod.Post ? webMessages :
                new UriBuilder(webMessages) { Query = FormattableString.Invariant($"after={after}&limit=50") }.Uri);
            if (body is not null) request.Content = JsonContent.Create(new { clientMessageId = Guid.NewGuid().ToString("N"), body });
            using var response = await webHttp.SendAsync(request, peerToken);
            Check(response.IsSuccessStatusCode, "Core Web DM request must succeed");
            using var payload = await response.Content.ReadFromJsonAsync<JsonDocument>();
            Check(payload is not null && Number(payload.RootElement, "code") == 0, "Core Web DM business result must succeed");
            return payload!.RootElement.GetProperty("data").Clone();
        }

        async Task<JsonElement> Send(string targetRef, string text, string? orderNumber = null)
        {
            var clientMessageId = Guid.NewGuid().ToString("N");
            var result = await Native(AccountBridgeRequestNames.SendDirectMessage,
                new { schemaVersion = 1, targetRef, clientMessageId, text, orderNumber });
            Check(result.GetProperty("status").GetString() == "sent", "Native DM send must be confirmed");
            var message = result.GetProperty("message");
            Check(!message.GetProperty("incoming").GetBoolean() && message.GetProperty("text").GetString() == text &&
                message.GetProperty("clientMessageId").GetString() == clientMessageId && Number(message, "messageId") > 0,
                "Native send must return the canonical message and client intent");
            return message;
        }

        Task<JsonElement> Inbox() => Native(AccountBridgeRequestNames.ReadDirectMessages, new { schemaVersion = 1 });
        Task<JsonElement> History(string targetRef, long after = 0) => Native(AccountBridgeRequestNames.ReadDirectMessages,
            new { schemaVersion = 1, targetRef, after });

        string targetRef;
        long cursor;
        var ready = Signal();
        var hint = Signal();
        await using (var socket = Connect(oauth, options, session, stamp, ready, hint))
        {
            await Await(ready, "Native Java WebSocket did not acknowledge its heartbeat");
            var incomingText = "TEST Web online " + stamp;
            var incoming = await Web(HttpMethod.Post, body: incomingText);
            await Await(hint, "Native Java WebSocket did not deliver social.chat.changed");
            var selection = await Native("marketplace.chat", new { schemaVersion = 1, operation = "openOrder", orderNumber = order });
            targetRef = selection.GetProperty("data").GetProperty("ref").GetString()!;
            var inbox = InboxRow(await Inbox(), targetRef);
            Check(inbox.GetProperty("preview").GetString() == incomingText && inbox.GetProperty("unreadCount").GetInt32() > 0,
                "Native inbox must show the Web message in the same conversation as the trade contact");
            var history = await History(targetRef);
            var received = history.GetProperty("messages").EnumerateArray().Single(message => Number(message, "messageId") == Number(incoming, "id"));
            var sequence = Number(incoming, "sequence");
            Check(received.GetProperty("incoming").GetBoolean() && received.GetProperty("text").GetString() == incomingText &&
                Number(received, "sequence") == sequence && InboxRow(await Inbox(), targetRef).GetProperty("unreadCount").GetInt32() > 0,
                "Native history must show the canonical Web message without marking it read");
            var receipt = await Native(AccountBridgeRequestNames.MarkDirectMessagesRead,
                new { schemaVersion = 1, targetRef, throughSequence = sequence });
            Check(Number(receipt, "readThroughSequence") == sequence && receipt.GetProperty("unreadCount").GetInt32() == 0 &&
                InboxRow(await Inbox(), targetRef).GetProperty("unreadCount").GetInt32() == 0,
                "Explicit native read must clear the authoritative unread count");

            var text = await Send(targetRef, "TEST Native text " + stamp);
            var card = await Send(targetRef, "TEST Native order card " + stamp, order);
            cursor = Number(card, "sequence");
            Check(text.GetProperty("messageType").GetString() == "TEXT" && card.GetProperty("attachmentKind").GetString() == "trade_order" &&
                card.GetProperty("tradeContext").GetProperty("reference").GetString() == order,
                "Native must confirm both text and the server-built trade card");
            var webHistory = (await Web(HttpMethod.Get, after: sequence)).GetProperty("history").GetProperty("messages").EnumerateArray().ToArray();
            Check(webHistory.Length == 2 && SameMessage(webHistory[0], text) && SameMessage(webHistory[1], card) &&
                webHistory[1].GetProperty("tradeContext").GetProperty("ref").GetString() == order &&
                webHistory[1].GetProperty("tradeContext").GetProperty("snapshot").ValueKind == JsonValueKind.Object,
                "Core Web history must contain the same native text and trade card, including Core's snapshot");
            await History(targetRef);
        }

        var missed = new[]
        {
            await Web(HttpMethod.Post, body: "TEST Web offline first " + stamp),
            await Web(HttpMethod.Post, body: "TEST Web offline second " + stamp)
        };
        var reconnected = Signal();
        await using (var socket = Connect(oauth, options, session, stamp, reconnected, Signal()))
        {
            await Await(reconnected, "Native Java WebSocket did not reconnect after offline Web writes");
            var delta = (await History(targetRef, cursor)).GetProperty("messages").EnumerateArray().ToArray();
            Check(delta.Length == missed.Length && missed.Zip(delta).All(pair => SameMessage(pair.First, pair.Second) &&
                pair.Second.GetProperty("incoming").GetBoolean()), "Native cursor catch-up must return both missed Web messages exactly once");
        }
        Check(relay.Calls == 0, "The native unified DM workflow must make zero Relay attempts");
    }

    private static Uri Origin(JsonElement row, string key) => new(row.GetProperty(key).GetString()!, UriKind.Absolute);
    private static long Number(JsonElement row, string key)
    {
        var value = row.GetProperty(key);
        return value.ValueKind == JsonValueKind.Number ? value.GetInt64() : long.Parse(value.GetString()!, CultureInfo.InvariantCulture);
    }
    private static JsonElement InboxRow(JsonElement payload, string targetRef) => payload.GetProperty("conversations")
        .EnumerateArray().Single(row => row.GetProperty("targetRef").GetString() == targetRef);
    private static bool SameMessage(JsonElement web, JsonElement native) => Number(web, "id") == Number(native, "messageId") &&
        Number(web, "sequence") == Number(native, "sequence") && web.GetProperty("body").GetString() == native.GetProperty("text").GetString();
    private static TaskCompletionSource Signal() => new(TaskCreationOptions.RunContinuationsAsynchronously);
    private static async Task Await(TaskCompletionSource signal, string message)
    {
        try { await signal.Task.WaitAsync(TimeSpan.FromSeconds(20)); }
        catch (TimeoutException) { throw new AcceptanceException(message); }
    }
    private static ScmRealtimeClient Connect(OAuthPkceClient oauth, ScmOAuthOptions options, ScmOAuthSession session,
        string device, TaskCompletionSource ready, TaskCompletionSource hint)
    {
        // Exercise the existing account ticket, socket, heartbeat and invalidation code.
        var socket = new ScmRealtimeClient(oauth, options, "unified-direct-test-" + device, (_, _) => { },
            (_, _) => ready.TrySetResult(), (_, _) => { }, (_, _, _, _) => { }, directInvalidated: _ => hint.TrySetResult());
        socket.Start(session);
        return socket;
    }

    internal sealed class AcceptanceException(string message) : Exception(message);
    private static void Check(bool test, string message) { if (!test) throw new AcceptanceException(message); }

    private sealed class GatewayOnly(Uri origin) : DelegatingHandler(new HttpClientHandler { UseCookies = false, AllowAutoRedirect = false, UseProxy = false })
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var uri = request.RequestUri!;
            Check(uri.GetLeftPart(UriPartial.Authority) == origin.GetLeftPart(UriPartial.Authority) &&
                (uri.AbsolutePath.StartsWith(GatewaySocial, StringComparison.Ordinal) || uri.AbsolutePath == "/app-api/starbridge/v1/ws-ticket"),
                "Native OAuth bearer escaped the Java resource routes");
            return base.SendAsync(request, token);
        }
    }
    private sealed class RelayTrap : HttpMessageHandler
    {
        internal int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Interlocked.Increment(ref Calls);
            throw new AcceptanceException("Native unified DM tried C# Relay");
        }
    }
    private sealed class EmptyVault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }
}
