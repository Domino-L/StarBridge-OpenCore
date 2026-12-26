using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class AccountSessionRestoreTests
{
    /// D393/D400: other people's equipped chat bubbles. Flutter sends only the
    /// references it holds; the Host asks Hong Kong by Core user id, answers by
    /// reference, keeps answers five minutes per account scope and never keeps
    /// a failure.
    internal static class OthersChatBubblesTests
    {
        private const string Path = "/app-api/starbridge/v1/appearance/chat-bubbles:batch";
        private static readonly string SpaceKey = new('a', 32);
        private static readonly string SpacePath = "/app-api/member/social/spaces/GROUP/" + SpaceKey;
        private static readonly string MembershipVersion = new('b', 32);
        private const int Viewer = 1;

        private sealed class Clock : TimeProvider
        {
            internal long Seconds;
            public override long TimestampFrequency => 1;
            public override long GetTimestamp() => Seconds;
        }

        private sealed class Server
        {
            internal readonly List<long[]> Calls = [];
            internal readonly Dictionary<long, (string Item, long Version)> Equipped = [];
            internal HttpStatusCode Status = HttpStatusCode.OK;
            internal bool Envelope = true;

            internal HttpResponseMessage Answer(HttpRequestMessage request)
            {
                const string stamp = "2026-11-25T12:00:00Z";
                if (request.RequestUri!.AbsolutePath == SpacePath)
                    return Result(new { kind = "GROUP", spaceKey = SpaceKey, ownerId = Viewer,
                        actorId = Viewer, name = "Bubble fixture", joinMode = "INVITE_ONLY", capacity = 100, createdAt = stamp });
                if (request.RequestUri.AbsolutePath == SpacePath + "/members")
                    return Result(new[] { Viewer, 11, 12, 13, 14, 15, 44, 55 }.Concat(Enumerable.Range(100, 60))
                        .Select(id => new { userId = id, owner = id == Viewer, joinedAt = stamp,
                            membershipVersion = MembershipVersion, targetName = $"member-{id}" }).ToArray());
                if (request.Method == HttpMethod.Get &&
                    request.RequestUri.AbsolutePath.StartsWith("/app-api/member/social/friends/dm/", StringComparison.Ordinal) &&
                    request.RequestUri.AbsolutePath.EndsWith("/messages", StringComparison.Ordinal))
                    return Result(new { });
                if (request.RequestUri!.AbsolutePath != Path) return JsonResponse(HttpStatusCode.NotFound, "{}");
                AssertEqual(HttpMethod.Post, request.Method, "batch method");
                AssertEqual(true, request.Headers.CacheControl?.NoStore == true, "batch no-store");
                using var body = JsonDocument.Parse(request.Content!.ReadAsStringAsync().GetAwaiter().GetResult());
                var fields = body.RootElement.EnumerateObject().Select(field => field.Name).ToArray();
                AssertEqual("coreUserIds", string.Join(",", fields), "only coreUserIds is sent");
                var ids = body.RootElement.GetProperty("coreUserIds").EnumerateArray().Select(id => id.GetInt64()).ToArray();
                AssertEqual(true, ids.Length is >= 1 and <= 50, "1-50 ids per call");
                AssertEqual(ids.Length, ids.Distinct().Count(), "ids are distinct");
                Calls.Add(ids);
                if (Status != HttpStatusCode.OK) return JsonResponse(Status, "{}");
                var items = ids.Where(Equipped.ContainsKey)
                    .Select(id => new { id, itemId = Equipped[id].Item, version = Equipped[id].Version }).ToArray();
                object data = new { items };
                return JsonResponse(HttpStatusCode.OK, JsonSerializer.Serialize(
                    Envelope ? new { code = 0, data, msg = "" } : data));
            }

            private static HttpResponseMessage Result(object data) =>
                JsonResponse(HttpStatusCode.OK, JsonSerializer.Serialize(new { code = 0, data }));
        }

        private static ScmAccountBridgeHost CreateHost(Server server, Clock clock, out ScriptedHandler handler,
            Action<OAuthPkceClient>? register = null)
        {
            var origin = new Uri("http://127.0.0.1:18080/");
            var options = new ScmOAuthOptions("scm-local", origin, origin, origin,
                "starbridge-desktop", "starbridge-api", "profile.read", "/oauth/callback") { CoreSpacesChat = true };
            handler = new ScriptedHandler(server.Answer);
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            register?.Invoke(oauth);
            return new(oauth, new ScmProfileCacheStore(System.IO.Path.Combine(System.IO.Path.GetTempPath(),
                    "StarBridge-others-bubbles-" + Guid.NewGuid())), "development", () => null,
                initialSession: new(options.AuthorityId, "subject-1", "Fixture", "fixture-access",
                    DateTimeOffset.MaxValue, ["profile.read", "social.space.read", "social.chat.read"]))
            { OthersChatBubbleTime = clock };
        }

        private static async Task<BridgeEnvelope> Read(AccountBridgeRuntime runtime, ScmAccountBridgeHost host,
            params string[] refs) =>
            (await runtime.DispatchAsync(BridgeEnvelope.Request(AppearanceReadChatBubbles, Guid.NewGuid().ToString(),
                host.Generation, new { schemaVersion = 1, refs }, host.CurrentContext))).Response;

        private static async Task<Dictionary<string, string>> MemberRefs(AccountBridgeRuntime runtime, ScmAccountBridgeHost host)
        {
            var response = (await runtime.DispatchAsync(BridgeEnvelope.Request(AccountBridgeRequestNames.ReadCoreSpaces, Guid.NewGuid().ToString(),
                host.Generation, new { schemaVersion = 1, operation = "members", kind = "GROUP", spaceKey = SpaceKey },
                host.CurrentContext))).Response;
            AssertEqual(BridgeResponseStatuses.Ok, response.Status, "fixture roster is available");
            return response.Payload.GetProperty("data").EnumerateArray()
                .Where(member => !member.GetProperty("isSelf").GetBoolean())
                .ToDictionary(member => member.GetProperty("name").GetString()!,
                    member => member.GetProperty("memberRef").GetString()!);
        }

        private static Dictionary<string, (string Item, long Version)> Items(BridgeEnvelope response)
        {
            AssertEqual(BridgeResponseStatuses.Ok, response.Status, $"read succeeds ({response.Error?.Code})");
            AssertEqual(1, response.Payload.GetProperty("schemaVersion").GetInt32(), "schema");
            AssertEqual(2, response.Payload.EnumerateObject().Count(), "response fields");
            return response.Payload.GetProperty("items").EnumerateArray().ToDictionary(
                item =>
                {
                    AssertEqual(3, item.EnumerateObject().Count(), "item carries only ref, itemId and version");
                    return item.GetProperty("ref").GetString()!;
                },
                item => (item.GetProperty("itemId").GetString()!, item.GetProperty("version").GetInt64()));
        }

        internal static async Task Run()
        {
            await IgnoresUnknownTradePeers();
            await ResolvesTradePeer();
            await ResolvesRefsAndAnswersByRef();
            await CachesFiveMinutesAndNeverFailures();
            await RejectsInvalidRequestsLocally();
            await LogoutRefusesAndCacheClears();
            CacheScopeAndLateAnswers();
        }

        private static async Task ResolvesTradePeer()
        {
            var server = new Server();
            server.Equipped[22] = ("bubble.verdict", 7);
            string trade = "";
            using var host = CreateHost(server, new Clock(), out _, client =>
                trade = client.ChatPeerReference("scm-local\nsubject-1", 22, 909));
            using var runtime = new AccountBridgeRuntime(host);
            var items = Items(await Read(runtime, host, trade));
            AssertEqual(1, items.Count, "trade peer has an equipped bubble");
            AssertEqual(("bubble.verdict", 7L), items[trade], "trade result keyed by opaque ref");
            AssertEqual(22L, server.Calls.Single().Single(), "peer, not conversation id");
            var direct = host.RememberDirectPeerForTests(22);
            AssertEqual(items[trade], Items(await Read(runtime, host, direct))[direct], "shared cache");
            AssertEqual(1, server.Calls.Count, "same author needs only one batch");
        }

        private static async Task IgnoresUnknownTradePeers()
        {
            var server = new Server();
            server.Equipped[22] = ("bubble.verdict", 7);
            string foreign = "", invalid = "";
            using var host = CreateHost(server, new Clock(), out _, client =>
            {
                foreign = client.ChatPeerReference("scm-local\nother", 22);
                invalid = client.ChatPeerReference("scm-local\nsubject-1", 0, 22);
            });
            using var runtime = new AccountBridgeRuntime(host);
            var items = Items(await Read(runtime, host, foreign, invalid, new string('d', 32)));
            AssertEqual(0, items.Count, "foreign, invalid and unknown references stay standard");
            AssertEqual(0, server.Calls.Count, "no batch for unresolved trade peers");
        }

        private static async Task ResolvesRefsAndAnswersByRef()
        {
            var server = new Server();
            server.Equipped[11] = ("bubble.verdict", 3);
            server.Equipped[22] = ("bubble.nightshade", 7);
            server.Equipped[33] = ("bubble.aurora", 1);
            var clock = new Clock();
            using var host = CreateHost(server, clock, out var handler);
            using var runtime = new AccountBridgeRuntime(host);
            AssertEqual(true, runtime.AdditionalHostCapabilities.Contains(AppearanceReadChatBubbles), "advertised with profile.read");
            var members = await MemberRefs(runtime, host);
            var author = members["member-11"];

            var friend = host.RememberDirectPeerForTests(22);
            // A stranger's conversation sits in the same peer map; relationship never matters.
            var stranger = host.RememberDirectPeerForTests(33);
            var unknownPeer = new string('a', 32);
            var items = Items(await Read(runtime, host, author, friend, stranger, unknownPeer,
                members["member-44"], "core-space:x", "relay-ref-1"));
            AssertEqual(1, server.Calls.Count, "one Hong Kong call");
            AssertEqual("11,22,33,44", string.Join(",", server.Calls[0].Order()), "only resolvable authors are asked");
            AssertEqual(3, items.Count, "only equipped authors are listed");
            AssertEqual(("bubble.verdict", 3L), items[author], "core-space author");
            AssertEqual(("bubble.nightshade", 7L), items[friend], "direct peer");
            AssertEqual(("bubble.aurora", 1L), items[stranger], "stranger peer");
            var text = (await Read(runtime, host, author, friend)).Payload.GetRawText();
            AssertEqual(false, text.Contains("\"22\"") || text.Contains(":22") || text.Contains("coreUserId"),
                "Core ids never reach Flutter");

            // The bare data object (no envelope) is accepted too.
            server.Envelope = false;
            clock.Seconds += 300;
            AssertEqual(("bubble.verdict", 3L), Items(await Read(runtime, host, author, members["member-55"]))[author],
                "bare data object");

            // Sixty authors take two calls of at most fifty ids.
            server.Calls.Clear();
            var many = Enumerable.Range(100, 50).Select(id => members[$"member-{id}"]).ToArray();
            Items(await Read(runtime, host, many));
            Items(await Read(runtime, host, Enumerable.Range(140, 20).Select(id => members[$"member-{id}"]).ToArray()));
            AssertEqual("50,10", string.Join(",", server.Calls.Select(call => call.Length)), "cached ids are not asked again");
            AssertEqual(true, handler.RequestCount > 0, "handler used");
        }

        private static async Task CachesFiveMinutesAndNeverFailures()
        {
            var server = new Server();
            server.Equipped[11] = ("bubble.verdict", 3);
            var clock = new Clock();
            using var host = CreateHost(server, clock, out _);
            using var runtime = new AccountBridgeRuntime(host);
            var members = await MemberRefs(runtime, host);
            var first = members["member-11"];
            var second = members["member-12"];
            var retry = members["member-13"];

            Items(await Read(runtime, host, first, second));
            server.Equipped[11] = ("bubble.nightshade", 4);
            server.Equipped[12] = ("bubble.aurora", 1);
            clock.Seconds += 299;
            var cached = Items(await Read(runtime, host, first, second));
            AssertEqual(1, server.Calls.Count, "answers, including no bubble, are kept five minutes");
            AssertEqual(("bubble.verdict", 3L), cached[first], "cached answer");
            AssertEqual(false, cached.ContainsKey(second), "cached no-bubble answer");
            clock.Seconds += 1;
            var fresh = Items(await Read(runtime, host, first, second));
            AssertEqual(2, server.Calls.Count, "expired answers are asked again");
            AssertEqual(("bubble.nightshade", 4L), fresh[first], "fresh answer");
            AssertEqual(("bubble.aurora", 1L), fresh[second], "fresh bubble");

            foreach (var status in new[] { HttpStatusCode.TooManyRequests, HttpStatusCode.BadGateway, HttpStatusCode.BadRequest })
            {
                server.Status = status;
                var failure = await Read(runtime, host, retry);
                AssertEqual(BridgeResponseStatuses.Error, failure.Status, "failure: " + status);
                AssertEqual("appearance.unavailable", failure.Error?.Code, "failure code");
                AssertEqual<bool?>(true, failure.Error?.Retryable, "failure is retryable");
            }
            server.Status = HttpStatusCode.OK;
            server.Equipped[13] = ("bubble.verdict", 9);
            var calls = server.Calls.Count;
            AssertEqual(("bubble.verdict", 9L), Items(await Read(runtime, host, retry))[retry],
                "a failure is not kept");
            AssertEqual(calls + 1, server.Calls.Count, "the next read asks again");

            server.Status = HttpStatusCode.Forbidden;
            var forbidden = await Read(runtime, host, members["member-14"]);
            AssertEqual(AccountBridgeStableErrors.ProfileReadForbidden, forbidden.Error?.Code, "403");
            server.Status = HttpStatusCode.OK;
            server.Equipped[15] = ("visor.verdict", 1);
            var invalid = await Read(runtime, host, members["member-15"]);
            AssertEqual("appearance.unavailable", invalid.Error?.Code, "an invalid reply is a failure");
        }

        private static async Task RejectsInvalidRequestsLocally()
        {
            var server = new Server();
            using var host = CreateHost(server, new Clock(), out _);
            using var runtime = new AccountBridgeRuntime(host);
            foreach (var bad in new object[]
            {
                new { schemaVersion = 1 },
                new { schemaVersion = 1, refs = Array.Empty<string>() },
                new { schemaVersion = 1, refs = Enumerable.Range(0, 51).Select(i => "core-space:" + (i + 1)).ToArray() },
                new { schemaVersion = 1, refs = new[] { "core-space:1", "core-space:1" } },
                new { schemaVersion = 1, refs = new[] { "" } },
                new { schemaVersion = 1, refs = new[] { new string('a', 65) } },
                new { schemaVersion = 1, refs = new object[] { 7 } },
                new { schemaVersion = 1, refs = new[] { "core-space:1" }, coreUserIds = new[] { 1 } }
            })
            {
                var response = (await runtime.DispatchAsync(BridgeEnvelope.Request(AppearanceReadChatBubbles,
                    Guid.NewGuid().ToString(), host.Generation, bad, host.CurrentContext))).Response;
                AssertEqual("appearance.invalid", response.Error?.Code, "invalid: " + JsonSerializer.Serialize(bad));
            }
            AssertEqual(0, server.Calls.Count, "invalid requests send nothing");
        }

        private static async Task LogoutRefusesAndCacheClears()
        {
            var server = new Server();
            server.Equipped[11] = ("bubble.verdict", 3);
            using var host = CreateHost(server, new Clock(), out _);
            using var runtime = new AccountBridgeRuntime(host);
            var context = host.CurrentContext!;
            var author = (await MemberRefs(runtime, host))["member-11"];
            var peer = host.RememberDirectPeerForTests(11);
            Items(await Read(runtime, host, author, peer));
            await host.LogoutAsync(context, default);
            AssertEqual(false, runtime.AdditionalHostCapabilities.Contains(AppearanceReadChatBubbles), "signed out: not advertised");
            var refused = (await runtime.DispatchAsync(BridgeEnvelope.Request(AppearanceReadChatBubbles,
                Guid.NewGuid().ToString(), host.Generation, new { schemaVersion = 1, refs = new[] { author } },
                context))).Response;
            AssertEqual(BridgeResponseStatuses.Error, refused.Status, "signed out: refused");
            AssertEqual(1, server.Calls.Count, "signed out: nothing sent");
        }

        private static void CacheScopeAndLateAnswers()
        {
            var clock = new Clock();
            var cache = new OthersChatBubbleCache(clock);
            var answer = new Dictionary<long, (string ItemId, long Version)> { [1] = ("bubble.verdict", 3) };
            var found = new Dictionary<long, (string ItemId, long Version)?>();
            var (epoch, missing) = cache.Read("owner-1:3", [1, 2], found);
            AssertEqual(2, missing.Count, "empty cache asks everything");
            cache.Store("owner-1:3", epoch, missing, answer);
            found.Clear();
            AssertEqual(0, cache.Read("owner-1:3", [1, 2], found).Missing.Count, "answers and no-bubble are kept");
            AssertEqual(true, found[1] == ("bubble.verdict", 3L) && found[2] is null, "kept values");

            found.Clear();
            AssertEqual(2, cache.Read("owner-2:4", [1, 2], found).Missing.Count, "another account scope starts empty");
            found.Clear();
            AssertEqual(2, cache.Read("owner-1:3", [1, 2], found).Missing.Count, "switching back does not restore");

            (epoch, missing) = cache.Read("owner-1:3", [1], found);
            cache.Clear();
            cache.Store("owner-1:3", epoch, missing, answer);
            found.Clear();
            AssertEqual(1, cache.Read("owner-1:3", [1], found).Missing.Count, "an answer that lands after a clear is dropped");

            (epoch, missing) = cache.Read("owner-1:3", [1], found);
            cache.Store("owner-1:3", epoch, missing, answer);
            cache.Clear();
            found.Clear();
            AssertEqual(1, cache.Read("owner-1:3", [1], found).Missing.Count, "sign-out or account change empties it");
        }
    }
}
