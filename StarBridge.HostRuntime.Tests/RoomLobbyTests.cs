using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.PartyRooms;
using StarBridge.NativeBridge;

/// <summary>D434: the Hong Kong rooms lobby bridge (ROOMS-ON-HK-JAVA-PLAN-074 §5.1).</summary>
internal static class RoomLobbyTests
{
    private const string Key = "0123456789abcdef0123456789abcdef";
    private const string Version = "a1b2c3d4e5f60718293a4b5c6d7e8f90";
    private static readonly string[] Scopes = ["profile.read", "social.space.read", "social.space.write"];

    private static ScmOAuthOptions Options(bool coreSpaces = true) => new(
        "scm-local", new Uri("http://127.0.0.1:3000"), new Uri("http://127.0.0.1:18080/"), new Uri("http://127.0.0.1:18081/"),
        "starbridge-desktop", "starbridge-api", "profile.read", "/oauth/callback") { CoreSpacesChat = coreSpaces };

    private static object Listing(string? closes = null, string[]? gameplay = null) => new
    {
        @public = true, admission = "direct", eligibility = "everyone",
        gameplayTagIds = gameplay ?? new[] { "combat.bounty" }, contextTagIds = new[] { "newbie" },
        tagCatalogVersion = 1, language = "zh-en", voice = "suggested", recruitmentClosesAt = closes
    };

    private static object Room(string? expiresAt, string? ownerAvatar = null) => new
    {
        spaceKey = Key, name = "Fixture room", ownerDisplayName = "", ownerAvatar, memberCount = 2,
        capacity = 8, admission = "approval", eligibility = "friends", gameplayTagIds = new[] { "combat.bounty" },
        contextTagIds = Array.Empty<string>(), tagCatalogVersion = 1, language = "any", voice = "none",
        recruitmentClosesAt = (string?)null, expiresAt, updatedAt = "2026-11-29T10:00:00Z"
    };

    internal static async Task Verify()
    {
        await Routes();
        await StrictPayloads();
        await Projections();
        await Errors();
        await Capability();
        Console.WriteLine("PASS Room lobby: routes, strict payloads, null expiry, string membership versions and error codes");
    }

    private static async Task Routes()
    {
        var java = new Java();
        using var client = new Client(java);

        java.Reply = _ => Json(200, new { items = new[] { Room(null) }, nextCursor = "c2" });
        var page = await client.Data(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 20, cursor = "a b" });
        Check(java.Last!.Method == "GET" && java.Last.Path == "/app-api/starbridge/v1/rooms:discover?limit=20&cursor=a%20b" &&
              java.Last.Origin == "http://127.0.0.1:18081" && java.Last.Bearer == "fixture-token",
            "Discover is a GET on the Hong Kong resource origin with the user bearer");
        Check(page.GetProperty("nextCursor").GetString() == "c2", "Discover passes its cursor through");

        java.Reply = _ => Json(200, new { spaceKey = Key, membershipVersion = Version });
        var joined = await client.Data(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key });
        Check(java.Last!.Method == "POST" && java.Last.Path == $"/app-api/starbridge/v1/rooms/{Key}:join" && java.Last.Body == "{}",
            "Join posts an empty object to the room");
        Check(joined.GetProperty("membershipVersion").ValueKind == JsonValueKind.String &&
              joined.GetProperty("membershipVersion").GetString() == Version,
            "Join passes the 32-hex membership version through as a string");

        var closes = DateTimeOffset.UtcNow.AddHours(1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'");
        java.Reply = request => Json(200, Echo(request.Body!));
        var put = await client.Data(AccountBridgeRequestNames.WriteRoomLobbyListing,
            new { operation = "put", spaceKey = Key, listing = Listing(closes) });
        using (var body = JsonDocument.Parse(java.Last!.Body!))
            Check(java.Last.Method == "PUT" && java.Last.Path == $"/app-api/starbridge/v1/rooms/{Key}/listing" &&
                  body.RootElement.EnumerateObject().Count() == 9 && body.RootElement.GetProperty("public").GetBoolean(),
                "Listing put sends exactly the nine §5.1 A fields");
        Check(put.GetProperty("spaceKey").GetString() == Key, "Listing put returns Java's listing");

        java.Reply = _ => new HttpResponseMessage(HttpStatusCode.NoContent);
        var deleted = await client.Data(AccountBridgeRequestNames.WriteRoomLobbyListing, new { operation = "delete", spaceKey = Key });
        Check(java.Last!.Method == "DELETE" && deleted.GetBoolean(), "Listing delete accepts 204");

        // §5.1 A2: the owner reads the stored listing; a past recruitment time still comes back.
        java.Reply = _ => Json(200, Echo(JsonSerializer.Serialize(Listing("2020-01-01T00:00:00Z"))));
        var read = await client.Data(AccountBridgeRequestNames.ReadRoomLobbyListing, new { spaceKey = Key });
        Check(java.Last!.Method == "GET" && java.Last.Path == $"/app-api/starbridge/v1/rooms/{Key}/listing" &&
              read.GetProperty("recruitmentClosesAt").GetString() == "2020-01-01T00:00:00.000Z",
            "Listing read is a GET and keeps a recruitment time that has passed");
    }

    private static async Task StrictPayloads()
    {
        var java = new Java { Reply = _ => throw new InvalidOperationException("No HTTP expected") };
        using var client = new Client(java);
        var past = DateTimeOffset.UtcNow.AddHours(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'");
        (string Name, object Payload, string Why)[] rejected =
        [
            (AccountBridgeRequestNames.DiscoverRoomLobby, new { }, "missing limit"),
            (AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 0 }, "limit below 1"),
            (AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 51 }, "limit above 50"),
            (AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5, extra = 1 }, "extra field"),
            (AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5, cursor = "" }, "empty cursor"),
            (AccountBridgeRequestNames.JoinRoomLobby, new { }, "missing key"),
            (AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = "" }, "empty key"),
            (AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key + "00" }, "long key"),
            (AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = "../../" + Key[6..] }, "traversal key"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing, new { operation = "put", spaceKey = Key }, "put without listing"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing, new { operation = "patch", spaceKey = Key }, "unknown operation"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing, new { operation = "delete", spaceKey = Key, listing = Listing() }, "delete with listing"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing,
                new { operation = "put", spaceKey = Key, listing = Listing(gameplay: []) }, "no gameplay tag"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing,
                new { operation = "put", spaceKey = Key, listing = Listing(gameplay: ["a", "b", "c", "d"]) }, "four gameplay tags"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing,
                new { operation = "put", spaceKey = Key, listing = Listing(gameplay: ["Bad Tag"]) }, "invalid tag id"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing,
                new { operation = "put", spaceKey = Key, listing = Listing(past) }, "recruitment in the past"),
            (AccountBridgeRequestNames.WriteRoomLobbyListing,
                new { operation = "put", spaceKey = Key, listing = new { @public = true } }, "partial listing"),
            (AccountBridgeRequestNames.ReadRoomLobbyListing, new { spaceKey = Key, operation = "put" }, "read with extra field"),
        ];
        foreach (var (name, payload, why) in rejected)
            await client.Expect(name, payload, "roomLobby.invalid_request", why);
        // The envelope validator already refuses a payload of another schema version.
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "bridge.invalid_envelope",
            "schema version 2", schemaVersion: 2);
        Check(java.Calls == 0, "Invalid payloads fail before any HTTP");
    }

    internal static async Task OwnerAvatars()
    {
        const string rsi = "https://cdn.robertsspaceindustries.com/avatar.png";
        var java = new Java();
        using var client = new Client(java);
        java.Reply = _ => Json(200, new
        {
            items = new[] { Room(null, "https://avatar.example.test/pilot.png"), Room(null, rsi) },
            nextCursor = (string?)null
        });
        var items = (await client.Data(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 20 })).GetProperty("items");
        Check(items[0].GetProperty("ownerAvatar").ValueKind == JsonValueKind.Null &&
            items[1].GetProperty("ownerAvatar").GetString() == rsi, "Only an RSI owner avatar is projected");
    }

    private static async Task Projections()
    {
        var java = new Java();
        using var client = new Client(java);
        java.Reply = _ => Json(200, new { items = new[] { Room(null), Room("2026-12-01T00:00:00Z") }, nextCursor = (string?)null });
        var items = (await client.Data(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 20 })).GetProperty("items");
        Check(items.GetArrayLength() == 2 && items[0].GetProperty("expiresAt").ValueKind == JsonValueKind.Null &&
              items[0].GetProperty("recruitmentClosesAt").ValueKind == JsonValueKind.Null &&
              items[0].GetProperty("ownerAvatar").ValueKind == JsonValueKind.Null,
            "A room that never expires is listed with a null expiry, not dropped");
        Check(items[1].GetProperty("expiresAt").GetString() == "2026-12-01T00:00:00.000Z", "Expiry times are passed through in UTC");

        java.Reply = _ => Json(200, new { items = new object[] { Room(null), new { spaceKey = Key } }, nextCursor = (string?)null });
        await client.Expect(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 20 }, "roomLobby.data_invalid", "a bad item");

        java.Reply = _ => Json(200, new { spaceKey = Key, membershipVersion = 12345 });
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.outcome_unknown",
            "a numeric membership version");
        java.Reply = _ => Json(200, new { spaceKey = "fedcba9876543210fedcba9876543210", membershipVersion = Version });
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.outcome_unknown",
            "a join reply about another room");
        java.Reply = _ => Json(200, Echo(JsonSerializer.Serialize(Listing())) is Dictionary<string, object?> other
            ? new Dictionary<string, object?>(other) { ["spaceKey"] = "fedcba9876543210fedcba9876543210" } : null!);
        await client.Expect(AccountBridgeRequestNames.ReadRoomLobbyListing, new { spaceKey = Key }, "roomLobby.data_invalid",
            "a listing reply about another room");
        java.Reply = _ => Json(200, new { spaceKey = Key, membershipVersion = "12345" });
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.outcome_unknown",
            "a short membership version");
    }

    internal static async Task OwnerProfileReferences()
    {
        const long ownerId = 987654321123;
        const string ownerName = "Fixture owner";
        var room = JsonSerializer.SerializeToNode(Room(null))!.AsObject();
        room["ownerDisplayName"] = ownerName;
        var expected = (JsonObject)room.DeepClone();
        expected["updatedAt"] = "2026-11-29T10:00:00.000Z";

        JsonObject WithOwnerId(object? id)
        {
            var item = (JsonObject)room.DeepClone();
            item["ownerScmUserId"] = JsonSerializer.SerializeToNode(id);
            return item;
        }

        JsonObject[] rooms = [room, WithOwnerId(0), WithOwnerId(-1), WithOwnerId("987654321123"),
            WithOwnerId(null), WithOwnerId(1.5), WithOwnerId(9223372036854775808UL)];
        var java = new Java
        {
            Reply = request => request.Path switch
            {
                "/app-api/starbridge/v1/rooms:discover?limit=20" => Json(200, new { items = rooms, nextCursor = "c2" }),
                "/app-api/member/user/get" => Json(200, new { code = 0, data = new { id = 876543219123L } }),
                "/app-api/starbridge/v1/personal-profile/visitor/scm-member" => Visitor(request),
                _ => throw new InvalidOperationException("Unexpected owner profile fixture route")
            }
        };
        using var client = new Client(java, scopes: [.. Scopes, "trade.read"]);
        var request = new { limit = 20 };
        var page = await client.Data(AccountBridgeRequestNames.DiscoverRoomLobby, request);
        var items = page.GetProperty("items");
        Check(items.GetArrayLength() == rooms.Length && page.GetProperty("nextCursor").GetString() == "c2",
            "Discovery preserves rows and the cursor for old and invalid IDs");
        foreach (var item in items.EnumerateArray())
            Check(JsonNode.DeepEquals(JsonNode.Parse(item.GetRawText()), expected),
                "An absent or invalid ID preserves every existing field and exposes neither owner field");
        Check(java.Calls == 1, "Discovery without a valid owner ID does not look up the market viewer");

        rooms = [WithOwnerId(ownerId), room];
        page = await client.Data(AccountBridgeRequestNames.DiscoverRoomLobby, request);
        items = page.GetProperty("items");
        Check(items.GetArrayLength() == 2 && !page.GetRawText().Contains("ownerScmUserId", StringComparison.Ordinal),
            "The raw owner ID never appears in the client JSON");
        var projected = JsonNode.Parse(items[0].GetRawText())!.AsObject();
        var reference = projected["ownerRef"]?.GetValue<string>();
        Check(reference is { Length: 32 } && Guid.TryParseExact(reference, "N", out _),
            "Discovery exposes an opaque market profile reference for a valid long ID");
        projected.Remove("ownerRef");
        Check(JsonNode.DeepEquals(projected, expected) &&
              JsonNode.DeepEquals(JsonNode.Parse(items[1].GetRawText()), expected),
            "Only the row with a valid ID gains a reference, and every existing field is preserved");

        var profile = await client.Send("users.profile", new { source = "market", reference });
        Check(profile.Status == BridgeResponseStatuses.Ok && !profile.Payload.GetProperty("editable").GetBoolean() &&
              profile.Payload.GetProperty("publicHeader").GetProperty("callSign").GetString() == ownerName,
            "The market profile reader accepts the room owner's reference and applies visitor visibility");

        HttpResponseMessage Visitor(Seen seen)
        {
            using var body = JsonDocument.Parse(seen.Body!);
            Check(seen.Method == "POST" && body.RootElement.GetProperty("scmUserId").GetInt64() == ownerId,
                "The host resolves the reference to the correct visitor ID");
            var response = Json(200, new
            {
                schemaVersion = 1, restricted = true, visibility = "friendsOnly", publicHeader = new { callsign = ownerName }
            });
            response.Headers.TryAddWithoutValidation("X-StarBridge-Profile-Subject", "scm-v1:" + new string('a', 64));
            return response;
        }
    }

    private static async Task Errors()
    {
        var java = new Java();
        using var client = new Client(java);
        (int Status, string Code, string Name)[] mapped =
        [
            (503, "room_service_unavailable", AccountBridgeRequestNames.DiscoverRoomLobby),
            (503, "room_service_unavailable", AccountBridgeRequestNames.JoinRoomLobby),
            (404, "room_not_found", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "approval_required", AccountBridgeRequestNames.JoinRoomLobby),
            (403, "friends_only", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "room_full", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "recruitment_closed", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "already_in_room", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "already_member", AccountBridgeRequestNames.JoinRoomLobby),
            (409, "listing_limit", AccountBridgeRequestNames.WriteRoomLobbyListing),
            (403, "not_owner", AccountBridgeRequestNames.WriteRoomLobbyListing),
            (404, "listing_not_found", AccountBridgeRequestNames.ReadRoomLobbyListing),
            (404, "room_not_found", AccountBridgeRequestNames.ReadRoomLobbyListing),
            (403, "insufficient_scope", AccountBridgeRequestNames.DiscoverRoomLobby),
            (400, "invalid_request", AccountBridgeRequestNames.JoinRoomLobby),
        ];
        foreach (var (status, code, name) in mapped)
        {
            java.Reply = _ => Json(status, new { code, error = code });
            var response = await client.Send(name, PayloadFor(name));
            Check(response.Error?.Code == "roomLobby." + code, $"{status} {code} reaches the client as roomLobby.{code}");
            Check(response.Error!.Retryable == (code == "room_service_unavailable"), $"{code} retryable flag");
        }

        java.Reply = _ =>
        {
            var limited = Json(429, new { code = "rate_limited", error = "rate_limited" });
            limited.Headers.RetryAfter = new System.Net.Http.Headers.RetryConditionHeaderValue(TimeSpan.FromSeconds(17));
            return limited;
        };
        var rate = await client.Send(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5 });
        Check(rate.Error?.Code == "roomLobby.rate_limited" && rate.Error.Retryable &&
              rate.Payload.GetProperty("retryAfterSeconds").GetInt32() == 17, "429 carries retryAfterSeconds to the client");

        java.Reply = _ =>
        {
            var limited = Json(429, new { code = "rate_limited", error = "rate_limited" });
            limited.Headers.RetryAfter = new System.Net.Http.Headers.RetryConditionHeaderValue(DateTimeOffset.UtcNow.AddSeconds(30));
            return limited;
        };
        var dated = await client.Send(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5 });
        Check(dated.Payload.GetProperty("retryAfterSeconds").GetInt32() is >= 25 and <= 30,
            "A dated Retry-After becomes the seconds left");

        java.Reply = _ => new HttpResponseMessage(HttpStatusCode.BadGateway) { Content = new StringContent("<html>", Encoding.UTF8) };
        await client.Expect(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5 }, "roomLobby.room_service_unavailable",
            "a 5xx read without a code");
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.outcome_unknown",
            "a 5xx write without a code");
        java.Reply = _ => Json(418, new { code = "teapot" });
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.rejected", "an unknown 4xx code");

        java.Reply = _ => throw new HttpRequestException("connection reset");
        var before = java.Calls;
        await client.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.outcome_unknown",
            "a dropped join");
        Check(java.Calls == before + 1, "A join whose outcome is unknown is sent once, never replayed");
        await client.Expect(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5 }, "roomLobby.room_service_unavailable",
            "a dropped read");

        using var readOnly = new Client(java, scopes: ["social.space.read"]);
        var calls = java.Calls;
        await readOnly.Expect(AccountBridgeRequestNames.JoinRoomLobby, new { spaceKey = Key }, "roomLobby.insufficient_scope",
            "a session without social.space.write");
        Check(java.Calls == calls, "A missing write scope fails before any HTTP");
        // R1 P1: a 401 is an HttpRequestException too; it goes to the shared session
        // recovery (its own client: the failure may retire that session).
        using var expired = new Client(java);
        java.Reply = _ => Json(401, new { code = "unauthorized" });
        foreach (var name in new[] { AccountBridgeRequestNames.DiscoverRoomLobby, AccountBridgeRequestNames.JoinRoomLobby })
        {
            var denied = await expired.Send(name, PayloadFor(name));
            Check(denied.Error?.Code is { } code && code.StartsWith("account.", StringComparison.Ordinal),
                $"A 401 on {name} goes to session recovery, received {denied.Error?.Code}");
        }
    }

    private static async Task Capability()
    {
        var java = new Java { Reply = _ => throw new InvalidOperationException("No HTTP expected") };
        using var off = new Client(java, Options(coreSpaces: false));
        await off.Expect(AccountBridgeRequestNames.DiscoverRoomLobby, new { limit = 5 }, "roomLobby.unavailable",
            "the Core spaces switch is off");
        Check(java.Calls == 0, "Without the Core spaces switch nothing reaches Java");
        // Both switch states, not only the one this process happens to run with.
        Check(AccountBridgeRuntime.RoomCapabilities(true).SequenceEqual(["socialSpaces.core", "roomLobby.core"]) &&
              AccountBridgeRuntime.RoomCapabilities(false).SequenceEqual(["partyRooms.read"]),
            "roomLobby.core is advertised exactly when socialSpaces.core is");
        var advertised = AccountBridgeRuntime.AdvertisedCapabilities;
        Check(advertised.Contains("roomLobby.core") == advertised.Contains("socialSpaces.core"),
            "The advertised list uses the same rule");
    }

    private static object PayloadFor(string name) => name switch
    {
        AccountBridgeRequestNames.DiscoverRoomLobby => new { limit = 5 },
        AccountBridgeRequestNames.WriteRoomLobbyListing => new { operation = "delete", spaceKey = Key },
        _ => new { spaceKey = Key }
    };

    private static object Echo(string listingJson)
    {
        var fields = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(listingJson)!;
        var result = fields.ToDictionary(pair => pair.Key, pair => (object?)pair.Value);
        result["spaceKey"] = Key;
        result["updatedAt"] = "2026-11-29T10:00:00Z";
        return result;
    }

    private static HttpResponseMessage Json(int status, object body) => new((HttpStatusCode)status)
    {
        Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json")
    };

    private sealed record Seen(string Method, string Origin, string Path, string? Bearer, string? Body);

    private sealed class Java : HttpMessageHandler
    {
        internal Func<Seen, HttpResponseMessage> Reply = _ => throw new InvalidOperationException("No reply set");
        internal Seen? Last;
        internal int Calls;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Interlocked.Increment(ref Calls);
            var uri = request.RequestUri!;
            var body = request.Content is null ? null : await request.Content.ReadAsStringAsync(token);
            Last = new(request.Method.Method, uri.GetLeftPart(UriPartial.Authority), uri.PathAndQuery,
                request.Headers.Authorization?.Parameter, body);
            return Reply(Last);
        }
    }

    private sealed class Client : IDisposable
    {
        private readonly CompositeBridgeDispatcher _dispatch;
        private readonly ScmAccountBridgeHost _host;

        internal Client(Java java, ScmOAuthOptions? options = null, string[]? scopes = null)
        {
            var oauth = new OAuthPkceClient(new ScmHttpClient(java), new Vault(), options ?? Options());
            var session = new ScmOAuthSession("scm-local", "owner", "Fixture", "fixture-token",
                DateTimeOffset.UtcNow.AddHours(1), scopes ?? Scopes);
            _host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "local", () => null, session,
                partyRooms: new PartyRoomReader(new Uri("http://127.0.0.1:1/"), new Java()));
            _dispatch = new CompositeBridgeDispatcher(new RejectDispatch(), new AccountBridgeRuntime(_host), new RejectDispatch());
        }

        internal async Task<JsonElement> Data(string name, object payload)
        {
            var response = await Send(name, payload);
            Check(response.Status == BridgeResponseStatuses.Ok, $"Expected lobby success ({name}, {response.Error?.Code})");
            Check(response.Payload.GetProperty("schemaVersion").GetInt32() == 1, "Lobby replies are versioned");
            return response.Payload.GetProperty("data");
        }

        internal async Task Expect(string name, object payload, string code, string why, int schemaVersion = 1)
        {
            var response = await Send(name, payload, schemaVersion);
            Check(response.Error?.Code == code, $"{why}: expected {code}, received {response.Error?.Code}");
        }

        internal async Task<BridgeEnvelope> Send(string name, object payload, int schemaVersion = 1)
        {
            var wire = new Dictionary<string, object> { ["schemaVersion"] = schemaVersion };
            foreach (var field in JsonSerializer.SerializeToElement(payload).EnumerateObject()) wire[field.Name] = field.Value;
            return (await _dispatch.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), _host.Generation,
                wire, _host.CurrentContext))).Response;
        }

        public void Dispose() => _dispatch.Dispose();
    }

    private sealed class RejectDispatch : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) =>
            throw new InvalidOperationException("Incorrect composite bridge route");
        public void Dispose() { }
    }

    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }

    private static void Check(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
}
