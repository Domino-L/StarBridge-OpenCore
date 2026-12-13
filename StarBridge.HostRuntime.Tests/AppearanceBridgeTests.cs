using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class AccountSessionRestoreTests
{
    internal static class AppearanceBridgeTests
    {
        private const string Path = "/app-api/starbridge/v1/appearance/equipped";
        private const string Slot = "chat_bubble";
        private const string Item = "bubble.verdict";
        private const string Id = "3F0C539A-DC23-4CAC-8F07-9226A4AC7A55";
        private const string UnequipId = "5B23BB4D-D4B8-4D47-B6A8-ABED28435DE9";
        private const string Equipped = """{"slot":"chat_bubble","itemId":"bubble.verdict","version":3,"extra":true}""";
        private const string ReadReply = """{"schemaVersion":1,"extra":true,"slots":[""" + Equipped + "]}";
        private const string Identity = """{"subject":"subject-1","capabilities":["profile.read","profile.write"]}""";

        private static JsonElement EquipBody(string? item = Item, string requestId = Id) =>
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, slot = Slot, itemId = item, requestId });

        internal static async Task ReadProjectsSlotsAndDefault()
        {
            var body = ReadReply;
            using var handler = new ScriptedHandler(request =>
            {
                AssertEqual(HttpMethod.Get, request.Method, "read method");
                AssertEqual(Path, request.RequestUri!.PathAndQuery, "read route");
                AssertEqual(true, request.Headers.CacheControl?.NoStore == true, "read no-store");
                AssertEqual<HttpContent?>(null, request.Content, "read has no body");
                return JsonResponse(HttpStatusCode.OK, body);
            });
            using var host = CreateHost(handler, "profile.read");
            using var runtime = new AccountBridgeRuntime(host);
            var response = (await Send(runtime, host, AppearanceReadEquipped)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, response.Status, "read succeeds");
            AssertEqual(1, response.Payload.GetProperty("schemaVersion").GetInt32(), "read schema");
            AssertEqual(2, response.Payload.EnumerateObject().Count(), "read fields");
            CheckSlot(response.Payload.GetProperty("slots").EnumerateArray().Single(), Item, 3, 3);

            body = """{"schemaVersion":1,"slots":[{"slot":"chat_bubble","itemId":null,"version":0}]}""";
            response = (await Send(runtime, host, AppearanceReadEquipped)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, response.Status, "default read succeeds");
            CheckSlot(response.Payload.GetProperty("slots").EnumerateArray().Single(), null, 0, 3);
        }

        internal static async Task ReadClassifiesStatusAndInvalidReplies()
        {
            var status = HttpStatusCode.NotFound;
            var body = "older deployment";
            using var handler = new ScriptedHandler(_ => JsonResponse(status, body));
            using var host = CreateHost(handler, "profile.read");
            using var runtime = new AccountBridgeRuntime(host);

            var reply = (await Send(runtime, host, AppearanceReadEquipped)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "404 is successful");
            AssertEqual(1, reply.Payload.GetProperty("schemaVersion").GetInt32(), "404 schema");
            AssertEqual("notLive", reply.Payload.GetProperty("state").GetString(), "404 state");
            AssertEqual(2, reply.Payload.EnumerateObject().Count(), "404 fields");

            foreach (var (failure, code, retryable) in new[]
            {
                (HttpStatusCode.Forbidden, AccountBridgeStableErrors.ProfileReadForbidden, false),
                (HttpStatusCode.TooManyRequests, "appearance.unavailable", true),
                (HttpStatusCode.BadGateway, "appearance.unavailable", true)
            })
            {
                status = failure;
                CheckError((await Send(runtime, host, AppearanceReadEquipped)).Response, code, retryable);
            }

            status = HttpStatusCode.OK;
            foreach (var invalid in new[]
            {
                "{}", ReadReply.Replace("\"schemaVersion\":1", "\"schemaVersion\":2"),
                """{"schemaVersion":1,"slots":{}}""", ReadReply.Replace("\"slot\":\"chat_bubble\"", "\"slot\":1"),
                ReadReply.Replace("\"itemId\":\"bubble.verdict\",", ""),
                ReadReply.Replace("\"bubble.verdict\"", "17"),
                ReadReply.Replace("\"version\":3,", ""),
                ReadReply.Replace("\"version\":3", "\"version\":-1"),
                ReadReply.Replace("\"version\":3", "\"version\":3.5"),
                ReadReply + new string(' ', 128 * 1024)
            })
            {
                body = invalid;
                CheckError((await Send(runtime, host, AppearanceReadEquipped)).Response, "appearance.invalid");
            }
        }

        internal static async Task EquipProjectsAndPublishesChange()
        {
            var bodies = new List<string>();
            using var handler = new RaceHandler(async (request, token) =>
            {
                AssertEqual(HttpMethod.Put, request.Method, "equip method");
                AssertEqual(Path + "/chat_bubble", request.RequestUri!.PathAndQuery, "equip route");
                AssertEqual(true, request.Headers.CacheControl?.NoStore == true, "equip no-store");
                var body = await request.Content!.ReadAsStringAsync(token);
                using var document = JsonDocument.Parse(body);
                var payload = document.RootElement;
                AssertEqual(2, payload.EnumerateObject().Count(), "forwarded fields");
                var equip = bodies.Count == 0;
                AssertEqual(equip ? Id : UnequipId, payload.GetProperty("requestId").GetString(), "request ID");
                AssertEqual(equip ? Item : null, payload.GetProperty("itemId").GetString(), "explicit item");
                bodies.Add(body);
                return JsonResponse(HttpStatusCode.OK, equip ? Equipped :
                    """{"slot":"chat_bubble","itemId":null,"version":4}""");
            });
            using var host = CreateHost(handler, "profile.write");
            using var runtime = new AccountBridgeRuntime(host);
            foreach (var (item, version, requestId) in new (string?, long, string)[] { (Item, 3, Id), (null, 4, UnequipId) })
            {
                var batch = await Send(runtime, host, AppearanceEquip, EquipBody(item, requestId));
                AssertEqual(BridgeResponseStatuses.Ok, batch.Response.Status, $"equip succeeds (version {version}, error {batch.Response.Error?.Code})");
                AssertEqual(1, batch.Response.Payload.GetProperty("schemaVersion").GetInt32(), "equip schema added");
                CheckSlot(batch.Response.Payload, item, version, 4);
                var change = batch.Events.Single(envelope => envelope.Name == AppearanceChangedEvent);
                AssertEqual(host.Generation, change.SessionGeneration, "event generation");
                AssertEqual(batch.Response.Payload.GetRawText(), change.Payload.GetRawText(), "event matches projection");
            }
            AssertEqual(2, bodies.Count, "one PUT per equip");
        }

        internal static async Task EquipClassifiesRejectionsAndInvalidReplies()
        {
            var status = HttpStatusCode.Conflict;
            var body = "{}";
            using var handler = new ScriptedHandler(_ => JsonResponse(status, body));
            using var host = CreateHost(handler, "profile.write");
            using var runtime = new AccountBridgeRuntime(host);
            foreach (var code in new[] { "not_owned", "unknown_item" })
            {
                body = JsonSerializer.Serialize(new { code, extra = true });
                var batch = await Send(runtime, host, AppearanceEquip, EquipBody());
                AssertEqual(BridgeResponseStatuses.Ok, batch.Response.Status, code);
                AssertEqual(code, batch.Response.Payload.GetProperty("rejected").GetString(), "rejection code");
                AssertEqual(1, batch.Response.Payload.GetProperty("schemaVersion").GetInt32(), "rejection schema");
                AssertEqual(2, batch.Response.Payload.EnumerateObject().Count(), "rejection fields");
                AssertEqual(false, batch.Events.Any(ev => ev.Name == AppearanceChangedEvent), "no event on rejection");
            }

            body = """{"code":"different_conflict"}""";
            CheckError((await Send(runtime, host, AppearanceEquip, EquipBody())).Response, "appearance.invalid");
            status = HttpStatusCode.BadRequest;
            body = """{"code":"invalid_request"}""";
            CheckError((await Send(runtime, host, AppearanceEquip, EquipBody())).Response, "appearance.invalid");
            status = HttpStatusCode.Forbidden;
            CheckError((await Send(runtime, host, AppearanceEquip, EquipBody())).Response,
                AccountBridgeStableErrors.ProfileWriteForbidden);
            status = HttpStatusCode.OK;
            body = """{"slot":"chat_bubble","version":3}""";
            CheckError((await Send(runtime, host, AppearanceEquip, EquipBody())).Response, "appearance.invalid");

            status = HttpStatusCode.NotFound;
            var missing = await Send(runtime, host, AppearanceEquip, EquipBody());
            AssertEqual(BridgeResponseStatuses.Ok, missing.Response.Status, "404 is successful");
            AssertEqual("notLive", missing.Response.Payload.GetProperty("state").GetString(), "404 state");
            AssertEqual(false, missing.Events.Any(ev => ev.Name == AppearanceChangedEvent), "no event on 404");
        }

        internal static async Task InvalidEquipNeverSendsHttp()
        {
            using var handler = new ScriptedHandler(_ => throw new InvalidOperationException("Invalid call sent HTTP."));
            using var host = CreateHost(handler, "profile.write");
            using var runtime = new AccountBridgeRuntime(host);
            foreach (var bad in new object[]
            {
                new { schemaVersion = 1, slot = "visor", itemId = Item, requestId = Id },
                new { schemaVersion = 1, slot = Slot, requestId = Id },
                new { schemaVersion = 1, slot = Slot, itemId = 1, requestId = Id },
                EquipBody("visor.verdict"), EquipBody("bubble."), EquipBody("bubble." + new string('x', 94)),
                new { schemaVersion = 1, slot = Slot, itemId = Item },
                new { schemaVersion = 1, slot = Slot, itemId = Item, requestId = "" },
                new { schemaVersion = 1, slot = Slot, itemId = Item, requestId = Id + "x" },
                new { schemaVersion = 1, slot = Slot, itemId = Item, requestId = Id, extra = true }
            })
                CheckError((await Send(runtime, host, AppearanceEquip, bad)).Response, "appearance.invalid");
            AssertEqual(0, handler.RequestCount, "invalid inputs are rejected locally");
        }

        internal static async Task ScopedCapabilitiesAndDispatcherHandshake()
        {
            foreach (var scopes in new string[][] { [], ["profile.read"], ["profile.write"], ["profile.read", "profile.write"] })
            {
                // Count only appearance traffic: the host may also read points
                // ownership on its own when the session becomes ready.
                var appearanceRequests = 0;
                using var handler = new ScriptedHandler(request =>
                {
                    if (request.RequestUri!.AbsolutePath.Contains("/appearance/", StringComparison.Ordinal))
                        Interlocked.Increment(ref appearanceRequests);
                    return JsonResponse(HttpStatusCode.OK, request.Method == HttpMethod.Put ? Equipped : ReadReply);
                });
                using var host = CreateHost(handler, scopes);
                using var runtime = new AccountBridgeRuntime(host);
                using var lifecycle = new HostBridgeDispatcher("appearance-fixture", () => host.Generation,
                    additionalCapabilities: () => runtime.AdditionalHostCapabilities);
                var hello = (await lifecycle.DispatchAsync(BridgeEnvelope.Request("host.hello", "appearance-hello",
                    host.Generation, new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
                var advertised = hello.Payload.GetProperty("hostCapabilities").EnumerateArray().Select(item => item.GetString()).ToArray();
                foreach (var (name, scope, payload) in new (string, string, object?)[]
                {
                    (AppearanceReadEquipped, "profile.read", null), (AppearanceEquip, "profile.write", EquipBody())
                })
                {
                    var expected = scopes.Contains(scope);
                    AssertEqual(false, AdvertisedCapabilities.Contains(name), "not statically advertised");
                    AssertEqual(expected, runtime.AdditionalHostCapabilities.Contains(name), name);
                    AssertEqual(expected, advertised.Contains(name), "hello: " + name);
                    if (!expected)
                        CheckError((await Send(runtime, host, name, payload)).Response, BridgeErrorCodes.CapabilityUnavailable);
                }
                AssertEqual(0, Volatile.Read(ref appearanceRequests), "scope checks are local");

                using var preferences = new HostBridgeDispatcher("appearance-fixture", () => host.Generation);
                using var composite = new CompositeBridgeDispatcher(lifecycle, runtime, preferences);
                var reads = scopes.Contains("profile.read");
                var writes = scopes.Contains("profile.write");
                if (reads)
                {
                    var read = (await composite.DispatchAsync(BridgeEnvelope.Request(AppearanceReadEquipped,
                        "appearance-composite-read", host.Generation, new { schemaVersion = 1 }, host.CurrentContext))).Response;
                    AssertEqual(BridgeResponseStatuses.Ok, read.Status, "composite routes appearance read");
                }
                if (writes)
                {
                    var write = await composite.DispatchAsync(BridgeEnvelope.Request(AppearanceEquip,
                        "appearance-composite-write", host.Generation, EquipBody(), host.CurrentContext));
                    AssertEqual(BridgeResponseStatuses.Ok, write.Response.Status, "composite routes appearance write");
                    AssertEqual(true, write.Events.Any(ev => ev.Name == AppearanceChangedEvent), "composite forwards appearance event");
                }
                AssertEqual(scopes.Length, Volatile.Read(ref appearanceRequests), "each authorized composite request sends HTTP");
            }
        }

        internal static async Task EquipRetryLimitPreservesRefreshedSession()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var putBodies = new List<string>();
            var secondPutEntered = Signal();
            var releaseSecondPut = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, RefreshReply(++refreshes));
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                if (request.RequestUri!.AbsolutePath == Path)
                    return JsonResponse(refreshes == 2 ? HttpStatusCode.Unauthorized : HttpStatusCode.OK, ReadReply);

                AssertEqual(Path + "/chat_bubble", request.RequestUri.AbsolutePath, "retry route");
                AssertEqual(HttpMethod.Put, request.Method, "retry method");
                putBodies.Add(await request.Content!.ReadAsStringAsync(token));
                if (putBodies.Count == 2)
                {
                    secondPutEntered.TrySetResult();
                    await releaseSecondPut.Task.WaitAsync(token);
                }
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = CreateHost(oauth, initial);
            using var runtime = new AccountBridgeRuntime(host);
            var owner = host.CurrentContext!;
            var generation = host.Generation;
            var equip = Send(runtime, host, AppearanceEquip, EquipBody());
            var limit = TimeSpan.FromSeconds(5);
            try
            {
                await secondPutEntered.Task.WaitAsync(limit);
                AssertEqual(2, refreshes, "401 prompted one refresh after restore");
                AssertEqual(owner, host.CurrentContext, "first 401 preserved the account");
                var read = await host.SendAppearanceAsync(owner, generation, new(), default).WaitAsync(limit);
                AssertEqual(1, read.GetProperty("slots").GetArrayLength(), "shared read installed a newer session");
                AssertEqual(3, refreshes, "read refreshed while second PUT was pending");
                var superseding = await oauth.TryRestoreSessionAsync(default).WaitAsync(limit);
                releaseSecondPut.TrySetResult();

                var batch = await equip.WaitAsync(limit);
                CheckError(batch.Response, "appearance.unavailable", true);
                AssertEqual(2, putBodies.Count, "no third PUT");
                AssertEqual(putBodies[0], putBodies[1], "retry preserves body and request ID");
                AssertEqual(owner, host.CurrentContext, "retry limit preserves account");
                AssertEqual(generation, host.Generation, "retry limit preserves generation");
                AssertEqual(true, ReferenceEquals(superseding, await oauth.TryRestoreSessionAsync(default).WaitAsync(limit)),
                    "newer authorization remains installed");
                AssertEqual(3, refreshes, "no additional refresh");
            }
            finally { releaseSecondPut.TrySetResult(); }
        }

        internal static async Task EquipSecondUnauthorizedKeepsAccount()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            var key = options.AuthorityId + ":subject-1";
            vault.SaveRefreshToken(key, "fixture-refresh");
            var refreshes = 0;
            var putBodies = new List<string>();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, RefreshReply(++refreshes));
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                AssertEqual(HttpMethod.Put, request.Method, "mutation method");
                AssertEqual(Path + "/chat_bubble", request.RequestUri!.AbsolutePath, "mutation route");
                putBodies.Add(await request.Content!.ReadAsStringAsync(token));
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = CreateHost(oauth, initial);
            using var runtime = new AccountBridgeRuntime(host);
            var owner = host.CurrentContext!;
            var generation = host.Generation;

            var batch = await Send(runtime, host, AppearanceEquip, EquipBody());

            CheckError(batch.Response, "appearance.unavailable", true);
            AssertEqual(2, putBodies.Count, "no third PUT");
            AssertEqual(putBodies[0], putBodies[1], "retry preserves body and request ID");
            AssertEqual(2, refreshes, "one refresh after restore");
            AssertEqual(owner, host.CurrentContext, "account stays signed in");
            AssertEqual(generation, host.Generation, "generation stays current");
            AssertEqual(key, vault.LoadActiveAccountKey(), "active account is retained");
            AssertEqual(true, vault.LoadRefreshToken(key) == "fixture-next-2", "rotated refresh credential is retained");
            AssertEqual(false, batch.Events.Any(ev => ev.Name is "account.changed" or AppearanceChangedEvent),
                "no logout or equipment event");
        }

        internal static Task ReadRejectsReplyAfterGenerationRetires() =>
            ReadRejectsRetiredReply(HttpStatusCode.OK, ReadReply);

        internal static async Task ReadRejectsErrorsAfterGenerationRetires()
        {
            await ReadRejectsRetiredReply(HttpStatusCode.Forbidden, "{}");
            await ReadRejectsRetiredReply(HttpStatusCode.TooManyRequests, "{}");
            await ReadRejectsRetiredReply(HttpStatusCode.BadGateway, "{}");
            await ReadRejectsRetiredReply(HttpStatusCode.OK, "{");
            // A 401 received after refresh has already retired the session cannot join that flight.
            await ReadRejectsRetiredReply(HttpStatusCode.Unauthorized, "{}");
        }

        internal static async Task ReadsReturnReauthorizationAfterSharedRefreshRejection()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var refreshPending = Signal();
            var rejectRefresh = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                {
                    if (Interlocked.Increment(ref refreshes) == 1)
                        return JsonResponse(HttpStatusCode.OK, RefreshReply(1));
                    refreshPending.TrySetResult();
                    await rejectRefresh.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                }
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                AssertEqual(Path, request.RequestUri!.AbsolutePath, "appearance read route");
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = CreateHost(oauth, initial);
            using var runtime = new AccountBridgeRuntime(host);
            var generation = host.Generation;
            var limit = TimeSpan.FromSeconds(5);
            var first = Send(runtime, host, AppearanceReadEquipped);
            Task<BridgeDispatchBatch> second;
            try
            {
                await refreshPending.Task.WaitAsync(limit);
                // The 401 has expired the first access session. The second dispatch joins its pending refresh.
                second = Send(runtime, host, AppearanceReadEquipped);
                AssertEqual(false, second.IsCompleted, "second read waits for the same refresh");
            }
            finally { rejectRefresh.TrySetResult(); }

            var replies = await Task.WhenAll(first, second).WaitAsync(limit);
            foreach (var reply in replies) CheckError(reply.Response, AccountBridgeStableErrors.ReauthorizationRequired);
            AssertEqual(2, refreshes, "one shared refresh after restore");
            AssertEqual(true, host.Generation > generation, "session generation retired");
            var change = replies.SelectMany(reply => reply.Events).Single(ev => ev.Name == "account.changed");
            AssertEqual(host.Generation, change.SessionGeneration, "one account change at the retired generation");
        }

        private static async Task ReadRejectsRetiredReply(HttpStatusCode delayedStatus, string delayedBody)
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var entered = Signal();
            var release = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return ++refreshes == 1 ? JsonResponse(HttpStatusCode.OK, RefreshReply(refreshes)) :
                        JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                if (request.RequestUri!.AbsolutePath == "/app-api/starbridge/v1/points")
                    return JsonResponse(HttpStatusCode.Unauthorized, "{}");
                AssertEqual(Path, request.RequestUri.AbsolutePath, "delayed appearance route");
                entered.TrySetResult();
                await release.Task.WaitAsync(token);
                return JsonResponse(delayedStatus, delayedBody);
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = CreateHost(oauth, initial);
            using var runtime = new AccountBridgeRuntime(host);
            var oldGeneration = host.Generation;
            var delayed = Send(runtime, host, AppearanceReadEquipped);
            var limit = TimeSpan.FromSeconds(5);
            try
            {
                await entered.Task.WaitAsync(limit);
                var transition = await Send(runtime, host, PointsReadSummary).WaitAsync(limit);
                CheckError(transition.Response, AccountBridgeStableErrors.ReauthorizationRequired);
                AssertEqual(true, host.Generation > oldGeneration, "account generation retired");
            }
            finally { release.TrySetResult(); }
            var reply = await delayed.WaitAsync(limit);
            CheckError(reply.Response, BridgeErrorCodes.CapabilityUnavailable);
            AssertEqual(false, reply.Response.Payload.TryGetProperty("slots", out _), "retired projection discarded");
        }

        internal static async Task QueuedEquipUsesDispatcherStaleGeneration()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var putAttempts = 0;
            var entered = Signal();
            var release = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return ++refreshes == 1 ? JsonResponse(HttpStatusCode.OK, RefreshReply(refreshes)) :
                        JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                if (request.Method == HttpMethod.Put)
                {
                    Interlocked.Increment(ref putAttempts);
                    return JsonResponse(HttpStatusCode.OK, Equipped);
                }
                AssertEqual(Path, request.RequestUri!.AbsolutePath, "blocking read route");
                entered.TrySetResult();
                await release.Task.WaitAsync(token);
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = CreateHost(oauth, initial);
            using var runtime = new AccountBridgeRuntime(host);
            var generation = host.Generation;
            var read = Send(runtime, host, AppearanceReadEquipped);
            var limit = TimeSpan.FromSeconds(5);
            Task<BridgeDispatchBatch> equip;
            try
            {
                await entered.Task.WaitAsync(limit);
                equip = Send(runtime, host, AppearanceEquip, EquipBody());
                AssertEqual(false, equip.IsCompleted, "equip is queued behind the active read");
            }
            finally { release.TrySetResult(); }

            CheckError((await read.WaitAsync(limit)).Response, AccountBridgeStableErrors.ReauthorizationRequired);
            AssertEqual(true, host.Generation > generation, "read retired its own generation");
            var batch = await equip.WaitAsync(limit);
            CheckError(batch.Response, BridgeErrorCodes.StaleGeneration);
            AssertEqual(0, putAttempts, "queued equip never sends HTTP");
            AssertEqual(false, batch.Events.Any(ev => ev.Name == AppearanceChangedEvent), "queued equip publishes no change");
        }

        internal static async Task PointsCatalogProjectsBundlesAndBubbleMotion()
        {
            const string catalog = """
                {"schemaVersion":1,"quality":{},"milestones":{},
                 "bundles":{"verdict":["visor.verdict-legacy","bubble.verdict"]},"bundleDiscount":200,
                 "items":[{"id":"bubble.verdict","kind":"chat_bubble","default":false,"showcase":false,
                           "pricePeriod":"bundle","motion":"animated","unexpected":false},
                          {"id":"bubble.other","kind":"chat_bubble","default":true,"showcase":false,
                           "motion":"future"}]}
                """;
            var body = catalog;
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, body));
            using var host = CreateHost(handler, "profile.read");
            using var runtime = new AccountBridgeRuntime(host);
            var reply = (await Send(runtime, host, PointsReadCatalog)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "catalog succeeds");
            AssertEqual(200L, reply.Payload.GetProperty("bundleDiscount").GetInt64(), "bundle discount");
            var bundle = reply.Payload.GetProperty("bundles").GetProperty("verdict");
            AssertEqual(true, bundle.EnumerateArray().Select(item => item.GetString())
                .SequenceEqual(new[] { "visor.verdict-legacy", Item }), "bundle IDs stay in order");
            var items = reply.Payload.GetProperty("items").EnumerateArray().ToArray();
            AssertEqual(Slot, items[0].GetProperty("kind").GetString(), "bubble kind");
            AssertEqual("bundle", items[0].GetProperty("pricePeriod").GetString(), "bundle period");
            AssertEqual("animated", items[0].GetProperty("motion").GetString(), "known motion");
            AssertEqual("future", items[1].GetProperty("motion").GetString(), "unknown motion");
            AssertEqual(false, items[0].TryGetProperty("unexpected", out _), "other fields removed");

            foreach (var bad in new[]
            {
                catalog.Replace("{\"verdict\":[\"visor.verdict-legacy\",\"bubble.verdict\"]}", "[]"),
                catalog.Replace("[\"visor.verdict-legacy\",\"bubble.verdict\"]", "\"bubble.verdict\""),
                catalog.Replace("\"visor.verdict-legacy\"", "17"),
                catalog.Replace("\"bundleDiscount\":200", "\"bundleDiscount\":-1"),
                catalog.Replace("\"bundleDiscount\":200", "\"bundleDiscount\":1.5"),
                catalog.Replace("\"bundleDiscount\":200", "\"bundleDiscount\":9223372036854775808"),
                catalog.Replace("\"motion\":\"animated\"", "\"motion\":null")
            })
            {
                body = bad;
                CheckError((await Send(runtime, host, PointsReadCatalog)).Response, "points.invalid");
            }
        }

        private static string RefreshReply(int sequence) => JsonSerializer.Serialize(new
        {
            access_token = $"fixture-access-{sequence}", refresh_token = $"fixture-next-{sequence}", expires_in = 3600
        });

        private static ScmAccountBridgeHost CreateHost(HttpMessageHandler handler, params string[] scopes)
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            return CreateHost(oauth, new(options.AuthorityId, "subject-1", "Fixture",
                "fixture-access", DateTimeOffset.MaxValue, scopes));
        }

        private static ScmAccountBridgeHost CreateHost(OAuthPkceClient oauth, ScmOAuthSession initial) =>
            new(oauth, new ScmProfileCacheStore(System.IO.Path.Combine(System.IO.Path.GetTempPath(),
                "StarBridge-appearance-" + Guid.NewGuid())), "development", () => null, initialSession: initial);

        private static Task<BridgeDispatchBatch> Send(AccountBridgeRuntime runtime, ScmAccountBridgeHost host,
            string name, object? payload = null) =>
            runtime.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString(), host.Generation,
                payload ?? new { schemaVersion = 1 }, host.CurrentContext)).AsTask();

        private static void CheckError(BridgeEnvelope response, string code, bool retryable = false)
        {
            AssertEqual(BridgeResponseStatuses.Error, response.Status, code);
            AssertEqual(code, response.Error?.Code, "error code");
            AssertEqual<bool?>(retryable, response.Error?.Retryable, "retryability");
        }

        private static void CheckSlot(JsonElement payload, string? item, long version, int fieldCount)
        {
            AssertEqual(Slot, payload.GetProperty("slot").GetString(), "slot");
            AssertEqual(item, payload.GetProperty("itemId").GetString(), "item ID");
            AssertEqual(version, payload.GetProperty("version").GetInt64(), "slot version");
            AssertEqual(fieldCount, payload.EnumerateObject().Count(), "projected field count");
        }
    }
}
