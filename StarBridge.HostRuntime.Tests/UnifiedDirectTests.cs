using System.Net;
using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

internal static class UnifiedDirectTests
{
    private const long Self = 9007199254740993;
    private const long Peer = 9007199254740995;
    private const string Social = "/app-api/starbridge/v1/social/";
    private const string Path = Social + "friends/dm/";
    private static readonly Uri ResourceOrigin = new("http://127.0.0.1:18081/");
    private const string Key = "0123456789abcdef0123456789abcdef";
    private const string Time = "2026-11-25T00:00:00Z";
    private static JsonElement Wire(object data) => JsonSerializer.SerializeToElement(data);
    // BridgePayload omits null fields; absent and JSON null both mean no target.
    private static string? OptionalText(JsonElement row, string name) =>
        row.TryGetProperty(name, out var value) ? value.GetString() : null;
    private static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }
    private static async Task Expect(Func<Task> run, string code)
    {
        try { await run(); }
        catch (AccountBridgeHostException error) when (error.Code == code) { return; }
        throw new Exception("Expected failure: " + code);
    }

    internal static Task UserSocialCoreTarget() => UserSocialTarget(mapped: true);
    internal static Task UserSocialMissingCoreTarget() => UserSocialTarget(mapped: false);

    internal static Task ForgottenTargetAcrossOwners() => RetiredTarget("owner-b:1", true, false, false);
    internal static Task ForgottenTargetAcrossGenerations() => RetiredTarget("owner-a:2", true, false, false);
    internal static async Task ReplacedOwnerTarget()
    {
        await RetiredTarget("owner-b:1", false, true, false);
        await RetiredTarget("owner-b:1", true, true, false);
    }
    internal static Task NewOwnerUnknownTarget() => RetiredTarget("owner-b:1", true, true, true);

    private static async Task RetiredTarget(string nextScope, bool forget, bool registerNext, bool unknown)
    {
        using var gateway = new GatewayFixture();
        var options = new ScmOAuthOptions("scm-local", new Uri("http://127.0.0.1:3000/"),
            new Uri("http://127.0.0.1:18080/"), ResourceOrigin, "starbridge-desktop", "starbridge-api",
            "profile.read", "/oauth/callback", new Uri("http://127.0.0.1:18082/")) with { CoreDirectChat = true };
        var client = new OAuthPkceClient(new ScmHttpClient(gateway), new Vault(), options);
        var session = new ScmOAuthSession("scm-local", "fixture-owner", "Tester", "fixture-token",
            DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "social.chat.read", "trade.read"]);
        var inbox = await client.ReadCoreConversationsAsync(session, "owner-a:1", () => { }, default);
        var reference = inbox.Conversations.First().TargetRef;
        if (forget) client.ForgetUnifiedDirect();
        if (registerNext)
            await client.ReadCoreConversationsAsync(session, nextScope, () => { }, default);
        var calls = gateway.Calls;
        await Expect(() => client.ReadCoreHistoryAsync(session, nextScope,
            unknown ? "never-issued-reference" : reference, 0, 0, () => { }, default),
            unknown ? "directMessages.not_migrated" : "directMessages.target_changed");
        Check(gateway.Calls == calls, "Retired and unknown targets must fail before transport");
    }

    internal static async Task UserSocialNonFriends()
    {
        foreach (var relationship in new[] { "none", "incoming", "outgoing" })
        {
            using var fixture = new SocialFixture(mapped: true);
            var response = await fixture.Social(relationship);
            Check(response.Error is null, relationship + ": users.social failed: " + response.Error?.Code);
            var row = response.Payload.GetProperty("results").EnumerateArray().Single();
            Check(row.GetProperty("relationship").GetString() == relationship &&
                OptionalText(row, "chatTargetRef") is null && OptionalText(row, "conversationKey") is null,
                relationship + ": a non-friend must never expose a Relay chat target or Core target");
            Check(fixture.Gateway.FriendReads == 0, "Non-friends must not acquire a Core friend mapping");
        }
    }

    private static async Task UserSocialTarget(bool mapped)
    {
        using var fixture = new SocialFixture(mapped);
        var response = await fixture.Social();
        Check(response.Error is null, "users.social must succeed: " + response.Error?.Code);
        var row = response.Payload.GetProperty("results").EnumerateArray().Single();
        var reference = OptionalText(row, "chatTargetRef");
        var key = OptionalText(row, "conversationKey");
        if (!mapped)
        {
            Check(reference is null && key is null, "An unmapped Core friend must have null chatTargetRef and conversationKey");
            return;
        }
        var inbox = (ConversationsView)await fixture.Host.ReadDirectMessagesAsync(fixture.Host.CurrentContext!,
            Wire(new { schemaVersion = 1 }), default);
        var peer = inbox.Conversations.Single(r => r.Callsign == "Seller");
        Check(reference == peer.TargetRef && key == peer.ConversationKey,
            "users.social must carry the same Core target and key as the inbox peer");
        var history = await fixture.Dispatch(AccountBridgeRequestNames.ReadDirectMessages,
            new { schemaVersion = 1, targetRef = reference });
        Check(history.Error is null && history.Payload.GetProperty("messages").GetArrayLength() == 1,
            "The profile target must read Core history: " + history.Error?.Code);
    }

    internal static async Task UnknownCoreTarget()
    {
        using var fixture = new SocialFixture(mapped: false);
        foreach (var (name, payload) in new (string, object)[]
        {
            (AccountBridgeRequestNames.ReadDirectMessages, new { schemaVersion = 1, targetRef = Key }),
            (AccountBridgeRequestNames.MarkDirectMessagesRead, new { schemaVersion = 1, targetRef = Key, throughSequence = 1 }),
            (AccountBridgeRequestNames.SendDirectMessage, new { schemaVersion = 1, targetRef = Key, clientMessageId = Key, text = "Desk message" })
        })
        {
            var response = await fixture.Dispatch(name, payload);
            Check(response.Error?.Code == "directMessages.not_migrated",
                name + ": expected directMessages.not_migrated, got " + (response.Error?.Code ?? "success"));
        }
        Check(fixture.Gateway.Calls == 0 && fixture.Directory.Calls == 0,
            "Unknown Core targets must fail before transport for history, read receipt and send");
    }

    private sealed class SocialFixture : IDisposable
    {
        internal readonly GatewayFixture Gateway;
        internal readonly SocialDirectory Directory = new();
        private readonly FriendsReader _friends;
        internal readonly ScmAccountBridgeHost Host;
        private readonly AccountBridgeDispatcher _dispatcher;
        internal SocialFixture(bool mapped)
        {
            Gateway = new GatewayFixture { MapFriendSubject = mapped };
            var options = new ScmOAuthOptions("scm-local", new Uri("http://127.0.0.1:3000/"),
                new Uri("http://127.0.0.1:18080/"), ResourceOrigin, "starbridge-desktop", "starbridge-api",
                "profile.read", "/oauth/callback", new Uri("http://127.0.0.1:18082/")) with { CoreDirectChat = true };
            _friends = new FriendsReader(new Uri("https://relay.example.test/"), Directory);
            Host = new ScmAccountBridgeHost(new OAuthPkceClient(new ScmHttpClient(Gateway), new Vault(), options),
                new ScmProfileCacheStore(), "local", () => null,
                new ScmOAuthSession("scm-local", "fixture-owner", "Tester", "fixture-token",
                    DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "social.chat.read", "social.chat.write", "trade.read"]),
                friends: _friends);
            _dispatcher = new AccountBridgeDispatcher(Host);
        }
        internal async Task<BridgeEnvelope> Social(string relationship = "friend")
        {
            var scope = JsonSerializer.Serialize(Host.CurrentContext!) + ":" + Host.Generation;
            var directory = await _friends.ReadAsync("fixture-token", null, default, scope);
            Directory.Relationship = relationship;
            return await Dispatch("users.social", new { schemaVersion = 1, source = "friend",
                reference = directory.Friends.Single().TargetRef, query = "SellerHandle" });
        }
        internal async Task<BridgeEnvelope> Dispatch(string name, object payload) =>
            (await _dispatcher.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"),
                Host.Generation, payload, Host.CurrentContext), default)).Response;
        public void Dispose() { _dispatcher.Dispose(); Host.Dispose(); _friends.Dispose(); Gateway.Dispose(); Directory.Dispose(); }
    }

    private sealed class SocialDirectory : HttpMessageHandler
    {
        internal int Calls;
        internal string Relationship = "friend";
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            if (request.Method == HttpMethod.Post && request.RequestUri!.AbsolutePath == "/api/friends/relationships")
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(
                    JsonSerializer.Serialize(new { schemaVersion = 1, rows = new[] {
                        new { id = "scm-v1:" + new string('a', 64), relationship = Relationship, addable = true, blockable = true }
                    }}), System.Text.Encoding.UTF8, "application/json") });
            Check(request.Method == HttpMethod.Get && request.RequestUri!.AbsolutePath == "/api/friends",
                "Only the mocked friend directory can be read");
            var entry = new { user = FriendsReaderTests.User("scm-v1:" + new string('a', 64), Relationship),
                relationshipUpdatedAt = FriendsReaderTests.Now };
            var rows = new[] { entry };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(
                JsonSerializer.SerializeToUtf8Bytes(new {
                    friends = Relationship == "friend" ? rows : [],
                    incomingRequests = Relationship == "incoming" ? rows : [],
                    outgoingRequests = Relationship == "outgoing" ? rows : [],
                    blockedUsers = Array.Empty<object>(), refreshedAt = FriendsReaderTests.Now
                })) });
        }
    }

    internal static async Task Verify()
    {
        using (var fixture = new SocialFixture(mapped: true))
        {
            var directory = (ConversationsView)await fixture.Host.ReadDirectMessagesAsync(
                fixture.Host.CurrentContext!, Wire(new { schemaVersion = 1 }), default);
            var targetRef = directory.Conversations.Single(r => r.Callsign == "Seller").TargetRef;
            await fixture.Gateway.Offsets.Verify(async () => (await fixture.Dispatch(
                AccountBridgeRequestNames.ReadDirectMessages, new { schemaVersion = 1, targetRef })).Payload,
                "text", "Web message");
            await fixture.Gateway.Offsets.VerifyRetracted(async () => (await fixture.Dispatch(
                AccountBridgeRequestNames.ReadDirectMessages, new { schemaVersion = 1, targetRef })).Payload,
                "text", "Web message", row => row.GetProperty("attachmentKind").GetString() == "trade_unavailable");
        }
        await TradeOpenScopes();
        using var shelf = new GatewayFixture();
        var core = new Uri("http://127.0.0.1:18080/");
        var options = new ScmOAuthOptions("scm-local", new Uri("http://127.0.0.1:3000/"), core,
            ResourceOrigin, "starbridge-desktop", "starbridge-api", "profile.read", "/oauth/callback",
            new Uri("http://127.0.0.1:18082/"));
        // Options built directly by tests keep the retired Relay paths; only
        // the production factory turns Core on (see ScmOAuthProductionCoreTests).
        Check(!options.UnifiedDirectEnabled && options.SignInScope == "profile.read",
            "Test-built options without Core request no new scopes");
        options = options with { CoreDirectChat = true };
        Check(options.UnifiedDirectEnabled && options.SignInScope == "profile.read social.chat.read social.chat.write",
            "Core direct chat requests social OAuth scopes");
        Check(options.AuthorizeEndpoint == new Uri(options.WebBaseUri, "/oauth/authorize") &&
            options.TokenEndpoint == new Uri(core, "/open-api/oauth2/token"), "Authorization and token origins stay unchanged");
        // 0.7.4 (D371 B): no loopback gate. Production origins use Core and
        // request the chat scopes; nothing falls back to Relay.
        foreach (var productionOptions in new[]
        {
            options with { WebBaseUri = new Uri("https://web.example.test/") },
            options with { ResourceServerBaseUri = new Uri("https://api.example.test/") },
            options with { WebSocketServerBaseUri = new Uri("https://push.example.test/") }
        })
        {
            Check(productionOptions.UnifiedDirectEnabled &&
                productionOptions.SignInScope == "profile.read social.chat.read social.chat.write",
                "Production origins use Core direct chat with its scopes");
        }
        Check(shelf.Calls == 0, "Checking options sends no request");
        var http = new ScmHttpClient(shelf);
        var session = new ScmOAuthSession("scm-local", "fixture-owner", "Tester", "fixture-token",
            DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "social.chat.read", "social.chat.write", "trade.read", "trade.write"]);
        using var relay = new FriendsReader(new Uri("https://relay.example.test/"), new RejectRelay());
        ScmAccountBridgeHost CreateHost(ScmOAuthSession current) => new(new OAuthPkceClient(http, new Vault(), options),
            new ScmProfileCacheStore(), "local", () => null, current, friends: relay);
        using var host = CreateHost(session);
        var context = host.CurrentContext!;
        var read = Wire(new { schemaVersion = 1 });
        var inbox = (ConversationsView)await host.ReadDirectMessagesAsync(context, read, default);
        var row = inbox.Conversations.First();
        Check(inbox.TotalUnread == 1 && inbox.Conversations.Length == 2 &&
            row.Callsign == "Seller" && row.Preview == "Web message" &&
            inbox.Conversations.Last().Preview == "", "Inbox + Core contact rows; same peer counted once");
        var page = (DirectHistoryView)await host.ReadDirectMessagesAsync(context, Wire(new
        { schemaVersion = 1, targetRef = row.TargetRef }), default);
        Check(page.Messages.Single() is { Incoming: true, Sequence: 1, AttachmentKind: "trade_order" } &&
            page.Messages[0].MessageId == "901" && page.Messages[0].TradeContext?.Reference == "ORDER-1" &&
            shelf.Marked == 0, "Imported Web order card is projected without advancing read state");
        using var selection = JsonDocument.Parse(JsonSerializer.Serialize(await host.MarketplaceChatAsync(context, Wire(new
        { schemaVersion = 1, operation = "openOrder", orderNumber = "ORDER-1" }), default)));
        Check(selection.RootElement.GetProperty("data").GetProperty("ref").GetString() == row.TargetRef,
            "Listing opens the same conversation as inbox");
        var receipt = (DirectReadReceiptView)await host.MarkDirectMessagesReadAsync(context, Wire(new
        { schemaVersion = 1, targetRef = row.TargetRef, throughSequence = 1 }), default);
        Check(receipt.UnreadCount == 0 && receipt.ReadThroughSequence == 1 && receipt.CoreReadThroughSequence == 0 &&
            (await host.ReadDirectMessagesAsync(context, read, default) as ConversationsView)?.TotalUnread == 0,
            "A visible trade receipt beyond a hidden gap clears authoritative unread without advancing the Core prefix");
        var body = Wire(new { schemaVersion = 1, targetRef = row.TargetRef, clientMessageId = Key, text = "Desk message", orderNumber = "ORDER-1" });
        var sent = (DirectSendView)await host.SendDirectMessageAsync(context, body, default);
        Check(sent is { Status: "sent", Message: { Incoming: false, ClientMessageId: Key, Sequence: 2, MessageId: "902" } } &&
            sent.Message.TradeContext?.Reference == "ORDER-1", "Text plus order receives canonical server ID and original client intent ID");
        var replay = (DirectSendView)await host.SendDirectMessageAsync(context, body, default);
        Check(replay.Message?.MessageId == "902", "Repeating the same client ID reconciles the same Core message");
        var delta = (DirectHistoryView)await host.ReadDirectMessagesAsync(context, Wire(new
        { schemaVersion = 1, targetRef = row.TargetRef, after = 1 }), default);
        Check(delta.Messages is [{ MessageId: "902", Sequence: 2, Incoming: false }], "Core sequence fetch sees the confirmed message once");
        var before = shelf.Calls;
        await Expect(() => host.MarkDirectMessagesReadAsync(context, Wire(new
            { schemaVersion = 1, targetRef = row.TargetRef, throughSequence = 2 }), default), "directMessages.target_changed");
        await Expect(() => host.ReadDirectMessagesAsync(context with { Subject = "different-owner" }, read, default),
            "account.reauthorization_required");
        using var noRead = CreateHost(session with { Capabilities = ["profile.read", "social.chat.write", "trade.read"] });
        await Expect(() => noRead.ReadDirectMessagesAsync(noRead.CurrentContext!, read, default), "directMessages.identity_unavailable");
        Check(shelf.Calls == before, "Invalid receipt or account never reaches transport");

        using var readOnly = CreateHost(session with { Capabilities = ["profile.read", "social.chat.read", "trade.read"] });
        var readOnlyContext = readOnly.CurrentContext!;
        var readOnlyInbox = (ConversationsView)await readOnly.ReadDirectMessagesAsync(readOnlyContext, read, default);
        var readOnlyTarget = readOnlyInbox.Conversations.First().TargetRef;
        await readOnly.ReadDirectMessagesAsync(readOnlyContext, Wire(new { schemaVersion = 1, targetRef = readOnlyTarget }), default);
        before = shelf.Calls;
        await Expect(() => readOnly.MarkDirectMessagesReadAsync(readOnlyContext,
            Wire(new { schemaVersion = 1, targetRef = readOnlyTarget, throughSequence = 1 }), default), "directMessages.identity_unavailable");
        var denied = (DirectSendView)await readOnly.SendDirectMessageAsync(readOnlyContext,
            Wire(new { schemaVersion = 1, targetRef = readOnlyTarget, clientMessageId = Key, text = "Denied" }), default);
        Check(denied is { Status: "rejected", Error: "identity_unavailable" } && shelf.Calls == before,
            "A read scope cannot mark read or send");

        using var noTrade = CreateHost(session with { Capabilities = ["profile.read", "social.chat.read", "social.chat.write"] });
        var noTradeContext = noTrade.CurrentContext!;
        var noTradeTarget = ((ConversationsView)await noTrade.ReadDirectMessagesAsync(noTradeContext, read, default)).Conversations.First().TargetRef;
        before = shelf.Calls;
        await Expect(() => noTrade.MarketplaceChatAsync(noTradeContext,
            Wire(new { schemaVersion = 1, operation = "openOrder", orderNumber = "ORDER-1" }), default), "marketplace.reauthorize_required");
        var tradeDenied = (DirectSendView)await noTrade.SendDirectMessageAsync(noTradeContext,
            Wire(new { schemaVersion = 1, targetRef = noTradeTarget, clientMessageId = Key, text = "Denied", orderNumber = "ORDER-1" }), default);
        Check(tradeDenied is { Status: "rejected", Error: "identity_unavailable" } && shelf.Calls == before,
            "Order lookup and card write require trade scopes");
        await Expect(() => noTrade.ReadDirectMessagesAsync(noTradeContext, Wire(new { schemaVersion = 1, targetRef = noTradeTarget }), default),
            "directMessages.identity_unavailable");
        Check(shelf.Calls == before + 1, "Actor fallback also requires trade.read, with no profile request sent");

        before = shelf.Calls;
        shelf.Down = true;
        await Expect(() => host.ReadDirectMessagesAsync(context, read, default), "directMessages.unavailable");
        var unknown = (DirectSendView)await host.SendDirectMessageAsync(context, body, default);
        Check(unknown is { Status: "unknown", Error: "outcome_unknown" } && shelf.Calls == before + 2,
            "Unreachable Java gateway fails closed without retry or fallback");
    }

    private static async Task TradeOpenScopes()
    {
        var failures = new List<string>();
        var passed = 0;
        string[][] grants =
        [
            ["profile.read", "trade.read", "trade.write"],
            ["profile.read", "trade.read", "trade.write", "social.chat.write"],
            ["profile.read", "trade.write", "social.chat.read", "social.chat.write"],
            ["profile.read", "trade.read", "trade.write", "social.chat.read", "social.chat.write"],
            ["profile.read", "trade.read", "social.chat.read"]
        ];
        foreach (var capabilities in grants)
        foreach (var operation in new[] { "openOrder", "open" })
        {
            using var shelf = new GatewayFixture();
            var options = new ScmOAuthOptions("scm-local", new Uri("http://127.0.0.1:3000/"),
                new Uri("http://127.0.0.1:18080/"), ResourceOrigin, "starbridge-desktop", "starbridge-api",
                "profile.read", "/oauth/callback", new Uri("http://127.0.0.1:18082/")) with { CoreDirectChat = true };
            var session = new ScmOAuthSession("scm-local", "fixture-owner", "Tester", "fixture-token",
                DateTimeOffset.UtcNow.AddHours(1), capabilities);
            var client = new OAuthPkceClient(new ScmHttpClient(shelf), new Vault(), options);
            // Seed the opaque listing reference locally; setup must send no HTTP.
            var reference = client.ChatPeerReference(OAuthPkceClient.ChatOwner(session), Peer);
            using var relay = new FriendsReader(new Uri("https://relay.example.test/"), new RejectRelay());
            using var host = new ScmAccountBridgeHost(client, new ScmProfileCacheStore(), "local", () => null,
                session, friends: relay);
            var allowed = capabilities.Contains("trade.read") && capabilities.Contains("social.chat.read");
            var name = $"Unified trade scopes/{operation}/{string.Join(',', capabilities)}";
            try
            {
                object? result = null;
                string? error = null;
                try
                {
                    result = await host.MarketplaceChatAsync(host.CurrentContext!, Wire(new
                    { schemaVersion = 1, operation, orderNumber = "ORDER-1", @ref = reference }), default);
                }
                catch (AccountBridgeHostException e) { error = e.Code; }
                Check(allowed ? error is null && shelf.Calls == (operation == "openOrder" ? 3 : 2)
                    : error == "marketplace.reauthorize_required" && shelf.Calls == 0,
                    $"{name}: error={error ?? "none"}, HTTP={shelf.Calls}");
                if (allowed)
                {
                    using var selection = JsonDocument.Parse(JsonSerializer.Serialize(result));
                    var data = selection.RootElement.GetProperty("data");
                    Check(data.GetProperty("state").GetString() == "accepted" &&
                        data.GetProperty("conversationKey").GetString()?.Length == 64 &&
                        data.GetProperty("orderNumber").GetString() == (operation == "openOrder" ? "ORDER-1" : ""),
                        name + ": original selection is preserved");
                }
                passed++;
            }
            catch (Exception e) { failures.Add(e.Message); }
        }
        Console.WriteLine($"Unified trade scope gates: passed={passed}, failed={failures.Count}");
        foreach (var failure in failures) Console.WriteLine(failure);
        Check(failures.Count == 0, "Unified trade scope regression failed");
    }

    private sealed class GatewayFixture : HttpMessageHandler
    {
        internal readonly MessageOffsetFixture Offsets = new();
        internal bool MapFriendSubject;
        internal int FriendReads;
        internal bool Down;
        internal long Marked;
        internal int Calls;
        private bool _sent;
        private static object Message(long id, int sequence, long senderId, string body, string key) =>
            new { id, sequence, senderId, body, clientMessageId = key, messageType = "TRADE_CARD", createdAt = Time,
                tradeContext = new { kind = "ORDER", @ref = "ORDER-1", snapshot = new { itemName = "Fixture" } } };
        private static HttpResponseMessage Ok(object data) => new(HttpStatusCode.OK)
        {
            Content = new StringContent(JsonSerializer.Serialize(new { code = 0, data }), System.Text.Encoding.UTF8, "application/json")
        };
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            Check(request.RequestUri!.GetLeftPart(UriPartial.Authority) == ResourceOrigin.GetLeftPart(UriPartial.Authority) &&
                request.Headers.Authorization is { Scheme: "Bearer", Parameter: "fixture-token" },
                "Only the local StarBridge Java resource server gets the signed-in OAuth bearer");
            if (Down) throw new HttpRequestException("Fixture gateway is unreachable");
            var endpoint = request.RequestUri.AbsolutePath;
            if (endpoint == "/app-api/starbridge/v1/participants/search" && request.Method == HttpMethod.Post)
                return new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(new {
                    schemaVersion = 1, users = new[] { new { businessSubjectId = "scm-v1:" + new string('a', 64),
                        callSign = "Seller", handle = "SellerHandle" } }
                }), System.Text.Encoding.UTF8, "application/json") };
            if (endpoint == Social + "member/get" && request.Method == HttpMethod.Get && request.RequestUri.Query == "")
                return Ok(new { id = Self });
            if (endpoint == Social + "orders/get" && request.Method == HttpMethod.Get && request.RequestUri.Query == "?orderNumber=ORDER-1")
                return Ok(new { orderNumber = "ORDER-1", creatorId = Peer });
            if (endpoint == Path + "conversations" && request.Method == HttpMethod.Get && request.RequestUri.Query == "?before=0&limit=100")
                return Ok(new { items = new[]
            {
                new { conversationId = 88L, targetId = Peer, targetName = "Seller", targetHandle = "SellerHandle",
                    lastMessageAt = Time, preview = _sent ? "Desk message" : "Web message", latestSequence = _sent ? 2 : 1,
                    unreadCount = Marked == 0 ? 1 : 0, conversationState = "accepted" }
            }, nextBefore = 0 });
            if (endpoint == Social + "friends" && request.Method == HttpMethod.Get && request.RequestUri.Query == "?before=0&limit=100")
            {
                FriendReads++;
                return Ok(new { items = new[]
            {
                new { targetId = Peer, targetName = "Seller", updatedAt = Time,
                    businessSubjectId = MapFriendSubject ? "scm-v1:" + new string('a', 64) : (string?)null },
                new { targetId = Peer + 2, targetName = "Friend with no history", updatedAt = Time, businessSubjectId = (string?)null },
            }, nextBefore = 0 });
            }
            if (endpoint == Path + Peer + "/messages")
            {
                var old = Offsets.Project(Message(901, 1, Peer, "Web message", "legacy-901"));
                var next = Message(902, 2, Self, "Desk message", Key);
                if (request.Method == HttpMethod.Get && request.RequestUri.Query is "?before=0&after=0&limit=51" or "?before=0&after=1&limit=51")
                    return Ok(new { conversationState = "accepted", canSend = true,
                        history = new
                        {
                            messages = !_sent ? Offsets.Page([Message(901, 1, Peer, "Web message", "legacy-901")]) :
                                request.RequestUri.Query.Contains("after=1") ? new[] { next } : new[] { old, next },
                            latestSequence = _sent ? 2 : Offsets.Latest(1)
                        }
                    });
                Check(request.Method == HttpMethod.Post && request.RequestUri.Query == "", "Send must POST only the message body");
                using var input = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var body = input.RootElement;
                Check(body.GetProperty("body").GetString() == "Desk message" &&
                    body.GetProperty("clientMessageId").GetString() == Key &&
                    body.GetProperty("tradeContext").GetProperty("ref").GetString() == "ORDER-1" &&
                    !body.GetProperty("tradeContext").TryGetProperty("snapshot", out _), "Core alone builds the card snapshot");
                _sent = true;
                return Ok(next);
            }
            if (endpoint == Path + Peer + "/read" && request.Method == HttpMethod.Post && request.RequestUri.Query == "")
            {
                using var input = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Marked = input.RootElement.GetProperty("throughSequence").GetInt64();
                return Ok(0); // Core persists a visible-message override past a hidden social gap.
            }
            throw new Exception("Unexpected local Java gateway route: " + endpoint);
        }
    }

    private sealed class RejectRelay : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new Exception("The switched Direct path called Relay");
    }

    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }
}
