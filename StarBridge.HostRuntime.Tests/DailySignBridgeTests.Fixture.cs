using System.Collections.Concurrent;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Hangar;
using StarBridge.Core.Ships;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

internal static partial class DailySignBridgeTests
{
    private static readonly ScmOAuthOptions Options = new("daily-sign-test",
        new Uri("https://web.example.invalid/"), new Uri("https://oauth.example.invalid/"), new Uri("https://resource.example.invalid/"),
        "daily-sign-test-client", "starbridge-api", "openid profile.read", "/callback");

    private static readonly DailySignShipCatalog Catalog = CreateCatalog();

    private static DailySignShipCatalog CreateCatalog()
    {
        var tsv = string.Join('\n',
            "英文飞船名\t中文飞船名\t规格\t定位\t隐藏标签\t官网状态",
            "890 Jump\t跃动\t旗舰级\tExploration / Luxury Touring\t\t可飞",
            "350r\t竞速型\t小型\tCompetition / Racing\t\t可飞",
            "100i\t旅行型\t小型\tMulti-role / Starter / Touring\t\t可飞",
            "San'tok.yāi\t桑托奇\t中型\tCombat / Medium Fighter\t\t可飞",
            "600i Explorer\t探索型\t大型\tExploration / Expedition\t\t可飞",
            "325a\t战斗型\t小型\tCombat / Interdiction / Light Fighter\t\t可飞");
        var presentation = new ShipPresentationCatalog(null, tsv);
        // Rows as the client generator writes ships-v1.json: [Java key, [zh-CN, zh-TW, English], role tag].
        var table = KeyTable(("catalog-890jump", "890 Jump", "exploration"), ("catalog-350r", "350r", "competition"),
            ("catalog-100i", "100i", null), ("catalog-santokyāi", "San'tok.yāi", "combat"),
            ("catalog-600iexplorer", "600i Explorer", "exploration"), ("catalog-325a", "325a", "combat"));
        return new(table, presentation.Find);
    }

    private static string KeyTable(params (string Key, string English, string? Tag)[] rows) =>
        new JsonObject
        {
            ["version"] = 1,
            ["ships"] = new JsonArray(rows.Select(row => (JsonNode)new JsonArray(row.Key,
                new JsonArray(row.English, row.English, row.English), row.Tag)).ToArray())
        }.ToJsonString();

    private static LocalHangarShip Owned(string title) =>
        new("synthetic-id", "synthetic-pledge", title, null, null, DateTimeOffset.UnixEpoch);

    private sealed record Call(string Route, JsonElement Body)
    {
        internal string? OperationId => Body.TryGetProperty("operationId", out var value) ? value.GetString() : null;

        internal void Fields(params string[] expected) =>
            Check(Body.EnumerateObject().Select(property => property.Name).ToHashSet(StringComparer.Ordinal).SetEquals(expected) &&
                Body.EnumerateObject().Count() == expected.Length, "exact fields sent to /" + Route);
    }

    private sealed class Fixture : IDisposable
    {
        private readonly DirectoryInfo _root = Directory.CreateTempSubdirectory("sb-daily-sign-");
        private readonly ConcurrentQueue<Func<Call, CancellationToken, Task<HttpResponseMessage>>> _answers = new();
        private readonly ConcurrentQueue<Call> _calls = new();
        private readonly Handler _handler;
        private readonly LocalHangarStore _store;
        private readonly CompositeBridgeDispatcher _router;

        internal ScmAccountBridgeHost Host { get; }
        internal Call[] Calls => _calls.ToArray();
        internal int Refreshes { get; private set; }

        internal Fixture(bool signedIn = true, bool refresh = false, bool legacy = false, bool withLocalHangar = false,
            DailySignShipCatalog? catalog = null)
        {
            _handler = new(HandleRequest);
            _store = new LocalHangarStore(_root.FullName);
            var oauth = new OAuthPkceClient(new ScmHttpClient(_handler), new Vault(refresh), Options);
            var legacyLogin = legacy
                ? new LegacyPasswordLoginClient(new Uri("https://legacy.example.invalid/"), new LegacyStore(), _handler) : null;
            Host = new(oauth, new ScmProfileCacheStore(Path.Combine(_root.FullName, "profile")),
                "development", () => null, signedIn ? Session() : null, 7, legacyPasswordLogin: legacyLogin);
            if (legacy)
                typeof(ScmAccountBridgeHost).GetMethod("PublishLegacySession", BindingFlags.Instance | BindingFlags.NonPublic)!
                    .Invoke(Host, [new LegacyMigrationCredential("synthetic-legacy-subject", null, "synthetic-legacy-access",
                        DateTimeOffset.UtcNow), false, null, null, null, null]);
            Runtime = new AccountBridgeRuntime(Host, localHangar: withLocalHangar ? _store : null) { DailySignCatalog = catalog ?? Catalog };
            var lifecycle = new HostBridgeDispatcher("synthetic-daily-sign-host");
            _router = new(lifecycle, Runtime, new HostBridgeDispatcher("synthetic-unused-preferences"));
        }

        internal void Answer(Func<Call, HttpResponseMessage> response) =>
            Answer((call, _) => Task.FromResult(response(call)));

        internal void Answer(Func<Call, CancellationToken, Task<HttpResponseMessage>> response) => _answers.Enqueue(response);

        internal void Save(params (string Title, string? Acquired)[] ships) =>
            _store.Save(Host.CurrentContext!, 0, "synthetic-inventory",
                ships.Select((ship, index) => new CollectedHangarShip(
                    "synthetic-pledge-" + index, 0, ship.Title, null, ship.Acquired)).ToArray(), false, false);

        internal void SwitchAccount() => Publish(Session("synthetic-replacement"));
        internal void CorruptHangar()
        {
            Save(("100i", null));
            var path = Directory.GetFiles(Path.Combine(_root.FullName, "hangar-local-v1"), "*.json")
                .Single(path => !path.EndsWith(".extensions.json", StringComparison.Ordinal));
            File.WriteAllText(path, "{", Encoding.UTF8);
            try { _store.Read(Host.CurrentContext!); }
            catch (LocalHangarStoreException) { return; }
            throw new InvalidOperationException("Expected a local hangar read failure.");
        }

        internal void Logout() => Publish(null);
        internal void Reconnect() => Publish(Session());
        internal AccountBridgeRuntime Runtime { get; }

        private void Publish(ScmOAuthSession? session) =>
            typeof(ScmAccountBridgeHost).GetMethod("PublishSession", BindingFlags.Instance | BindingFlags.NonPublic)!
                .Invoke(Host, [session, false, null, false, null, null, null, null]);

        internal async Task<BridgeEnvelope> Dispatch(string route, object body) =>
            (await _router.DispatchAsync(BridgeEnvelope.Request("dailySign." + route, Guid.NewGuid().ToString("N"),
                Host.Generation, body, Host.CurrentContext))).Response;

        internal async Task<JsonElement> Send(string route, object body)
        {
            var response = await Dispatch(route, body);
            Check(response.Status == BridgeResponseStatuses.Ok, "expected an envelope with a daily sign payload");
            return response.Payload;
        }

        internal void Routes(params string[] expected) =>
            Check(_calls.Select(call => call.Route).SequenceEqual(expected), "unexpected HK route sequence");

        private async Task<HttpResponseMessage> HandleRequest(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri == Options.TokenEndpoint)
            {
                Refreshes++;
                return Response(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
            }
            const string prefix = "/app-api/starbridge/v1/daily-sign/";
            var url = request.RequestUri!;
            Check(url.GetLeftPart(UriPartial.Authority) == Options.ResourceServerBaseUri.GetLeftPart(UriPartial.Authority) &&
                url.Query.Length == 0 && url.AbsolutePath.StartsWith(prefix, StringComparison.Ordinal) &&
                request.Method == HttpMethod.Post && request.Content?.Headers.ContentType?.MediaType == "application/json" &&
                request.Headers.Authorization is { Scheme: "Bearer", Parameter: Access } &&
                request.Headers.CacheControl is { NoCache: true, NoStore: true }, "HK route, JSON, bearer and cache headers");
            using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var call = new Call(url.AbsolutePath[prefix.Length..], json.RootElement.Clone());
            _calls.Enqueue(call);
            Check(call.Body.GetProperty("schemaVersion").GetInt32() == 1, "HK schema version");
            if (!_answers.TryDequeue(out var reply)) throw new InvalidOperationException("Unexpected daily sign HTTP request.");
            return await reply(call, token);
        }

        public void Dispose()
        {
            _router.Dispose();
            _handler.Dispose();
            _root.Delete(recursive: true);
        }
    }

    private static ScmOAuthSession Session(string subject = Subject) =>
        new(Options.AuthorityId, subject, "Synthetic pilot", Access, DateTimeOffset.UtcNow.AddHours(1), ["profile.read"]);

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            send(request, cancellationToken);
    }

    private sealed class Vault(bool refresh) : ITokenVault
    {
        private string? _refresh = refresh ? "synthetic-daily-sign-refresh" : null;
        public string? LoadActiveAccountKey() => _refresh is null ? null : Options.AuthorityId + ":" + Subject;
        public string? LoadRefreshToken(string key) => _refresh;
        public void SaveRefreshToken(string key, string value) => _refresh = value;
        public void DeleteRefreshToken(string key) => _refresh = null;
    }

    private sealed class LegacyStore : ILegacyMigrationCredentialStore
    {
        public void Save(LegacyMigrationCredential credential) => throw new InvalidOperationException("Unexpected legacy write.");
        public LegacyMigrationCredential? Load() => throw new InvalidOperationException("Unexpected legacy read.");
        public void Delete() => throw new InvalidOperationException("Unexpected legacy deletion.");
    }

    private static HttpResponseMessage Response(HttpStatusCode status, string payload) =>
        new(status) { Content = new StringContent(payload, Encoding.UTF8, "application/json") };

    private static HttpResponseMessage Error(HttpStatusCode status, string code) =>
        Response(status, JsonSerializer.Serialize(new { code, error = code }));

    private static HttpResponseMessage Success(JsonObject? sign = null, string? operationId = null)
    {
        var body = new JsonObject
        {
            ["schemaVersion"] = 1,
            ["time"] = new JsonObject
            {
                ["serverTime"] = ServerTime, ["beijingDate"] = Day, ["nextResetAt"] = "2030-01-02T16:00:00Z"
            },
            ["sign"] = sign
        };
        if (operationId is not null) body["operationId"] = operationId;
        return Response(HttpStatusCode.OK, body.ToJsonString());
    }

    private static JsonObject Sign(string key = "catalog-100i", ulong? seed = null, string tag = "combat",
        string expires = "2030-01-01T16:10:00Z", bool blank = false) =>
        (JsonObject)JsonSerializer.SerializeToNode(new
        {
            signId = SignId, signDate = Day, createdAt = "2030-01-01T16:00:00Z",
            algorithmVersion = 1, wordbookVersion = 59, shipVersion = 1,
            outcome = new
            {
                rarityKey = "gold", fortuneKey = blank ? "blank" : "blessing", descriptionKey = blank ? null : "desc.gold.good.001",
                nickname = new { prefixKey = "nickname.prefix.gold.good.001", identityKey = "nickname.identity.001", quantumKey = (string?)null },
                good = new[] { new { key = "action.001", roomTag = "pve_bounty" } }, bad = Array.Empty<object>(),
                gameplayTags = new[] { tag }, luckyHour = blank ? null : new { eventKey = (string?)null, startMinute = 540, endMinute = 600 },
                luckyNumber = blank ? null : "4.0", itemKeys = new[] { "item.placeholder.1" },
                performanceKey = (string?)null, presentationSeed = "0123456789abcdef"
            },
            vehicle = new
            {
                state = seed.HasValue ? "PENDING_LOCAL" : "SELECTED", shipKey = seed.HasValue ? null : key,
                localSeed = seed?.ToString("x16"), expiresAt = seed.HasValue ? expires : null,
                gameplayTags = seed.HasValue ? new[] { tag } : Array.Empty<string>()
            }
        })!;
}
