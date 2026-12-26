using System.Collections.Frozen;
using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class AccountSessionRestoreTests
{
    internal static partial class PointsBridgeTests
    {
        private const string Path = "/app-api/starbridge/v1/points";
        private const string Id = "3F0C539A-DC23-4CAC-8F07-9226A4AC7A55";
        private const string Item = "visor.verdict-v2";
        private const string Verdict = "overlay.skin.verdict";
        private const string NightShadow = "overlay.skin.night-shadow";
        private const string Owned = """
            {"schemaVersion":1,"items":[{"quantity":1,"itemId":"visor.verdict-v2","source":"redeem",
              "acquiredAtUtc":"2026-01-01T00:00:00Z"}]}
            """;
        private const string Summary = """
            {"schemaVersion":1,"balance":18750,"earnedTotal":19750,"spentTotal":1000,"drawThisMonth":35,
             "unexpected":"discard","backfill":{"own":"done","scm":"pending","unexpected":4},
             "scmSync":{"lastAtUtc":null,"state":"ok","unexpected":true}}
            """;
        private const string Redemption = """
            {"redemptionId":15,"itemId":"visor.verdict-v2","price":1200,"balance":17550,"unexpected":true}
            """;
        private const string Identity = """{"subject":"subject-1","capabilities":["profile.read","profile.write"]}""";
        private const string TokenReply = """
            {"access_token":"fixture-access","refresh_token":"fixture-next","expires_in":3600}
            """;
        private static readonly object RedeemBody = new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = 1200 };
        private static readonly string[] Reads = [PointsReadSummary, PointsReadCatalog, PointsReadOwned, PointsReadEntries];
        private static readonly string[] Writes = [PointsRedeem, PointsSyncScm];

        internal static async Task StatusAndProjection()
        {
            var status = HttpStatusCode.OK;
            var body = Summary;
            using var handler = new ScriptedHandler(request =>
            {
                AssertEqual(HttpMethod.Get, request.Method, "read method");
                AssertEqual(Path, request.RequestUri!.PathAndQuery, "self summary path");
                return JsonResponse(status, body);
            });
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            async Task<BridgeEnvelope> Read() => (await Send(runtime, host, PointsReadSummary)).Response;

            var ok = await Read();
            AssertEqual(BridgeResponseStatuses.Ok, ok.Status, "summary 200");
            AssertEqual<BridgeAccountContext?>(host.CurrentContext, ok.AccountContext, "owner echo");
            AssertEqual(host.Generation, ok.SessionGeneration, "generation echo");
            AssertEqual(18750L, ok.Payload.GetProperty("balance").GetInt64(), "balance forwarded");
            AssertEqual(35L, ok.Payload.GetProperty("drawThisMonth").GetInt64(), "monthly count forwarded");
            AssertEqual(false, ok.Payload.TryGetProperty("unexpected", out _), "top-level projection");
            AssertEqual(2, ok.Payload.GetProperty("backfill").EnumerateObject().Count(), "nested backfill projection");
            AssertEqual(2, ok.Payload.GetProperty("scmSync").EnumerateObject().Count(), "nested sync projection");

            status = HttpStatusCode.NotFound;
            body = "older deployment";
            var notLive = await Read();
            AssertEqual(BridgeResponseStatuses.Ok, notLive.Status, "404 normal response");
            AssertEqual("notLive", notLive.Payload.GetProperty("state").GetString(), "404 only");

            foreach (var (failure, code, retryable) in new[]
            {
                (HttpStatusCode.BadRequest, "points.invalid", false),
                (HttpStatusCode.TooManyRequests, "points.unavailable", true),
                (HttpStatusCode.ServiceUnavailable, "points.unavailable", true),
                (HttpStatusCode.BadGateway, "points.unavailable", true),
            })
            {
                status = failure;
                CheckError(await Read(), code, retryable);
            }

            status = HttpStatusCode.OK;
            foreach (var invalid in new[] { "{", "{}", Summary.Replace("\"balance\":18750", "\"balance\":\"18750\""),
                Summary.Replace("\"schemaVersion\":1", "\"schemaVersion\":2"), Summary + new string(' ', 128 * 1024) })
            {
                body = invalid;
                CheckError(await Read(), "points.invalid", false);
            }
        }

        internal static async Task RoutesAndChanges()
        {
            var status = HttpStatusCode.OK;
            var body = """
                {"schemaVersion":1,"quality":{"gold":1500},"milestones":{"scm-holiday":600},
                 "items":[{"id":"slot.favorite-showcase","kind":"small_item","default":false,"showcase":true,
                   "free":0,"max":5,"showcaseKind":"favorite","priceSteps":[{"from":1,"to":1,"price":600,"extra":0}]}],
                 "drawRules":{"rule":2,"base":{"quantum":200},"multipliers":{"super-lucky":[5.0,5.0]},
                   "highlight":["super-lucky"],"draw7Bonus":200,"extra":true}}
                """;
            string? path = null;
            HttpMethod? method = null;
            using var handler = new ScriptedHandler(request =>
            {
                method = request.Method;
                path = request.RequestUri!.PathAndQuery;
                if (path == Path + "/scm-sync") AssertEqual<HttpContent?>(null, request.Content, "sync has no body");
                return JsonResponse(status, body);
            });
            using var host = CreateHost(handler, ["profile.read", "profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var catalog = (await Send(runtime, host, PointsReadCatalog)).Response.Payload;
            AssertEqual(Path + "/catalog", path, "catalog route");
            AssertEqual(HttpMethod.Get, method, "catalog method");
            AssertEqual(3, catalog.GetProperty("items")[0].GetProperty("priceSteps")[0].EnumerateObject().Count(), "step projection");
            AssertEqual(5, catalog.GetProperty("drawRules").EnumerateObject().Count(), "draw rules projection");
            AssertEqual(5m, catalog.GetProperty("drawRules").GetProperty("multipliers").GetProperty("super-lucky")[0].GetDecimal(),
                "numeric range forwarded");

            body = """
                {"schemaVersion":1,"items":[{"itemId":"slot.favorite-showcase","source":"redeem",
                  "acquiredAtUtc":"2026-11-24T00:00:00Z","quantity":1,"free":0,"max":5,"total":1,"extra":0}]}
                """;
            var owned = (await Send(runtime, host, PointsReadOwned)).Response.Payload;
            AssertEqual(Path + "/owned", path, "owned route");
            AssertEqual(7, owned.GetProperty("items")[0].EnumerateObject().Count(), "owned row projection");

            body = """
                {"schemaVersion":1,"entries":[{"entryId":812,"kind":"redeem","sourceKey":"redeem:15","delta":-1200,
                  "balanceAfter":17550,"createdAtUtc":"2026-11-24T00:00:00Z","itemId":"visor.verdict-v2","extra":0}],"nextBefore":null}
                """;
            var entries = (await Send(runtime, host, PointsReadEntries, new { schemaVersion = 1, before = 900L, limit = 100 })).Response.Payload;
            AssertEqual(Path + "/entries?limit=100&before=900", path, "encoded entries query");
            AssertEqual(Item, entries.GetProperty("entries")[0].GetProperty("itemId").GetString(), "optional item forwarded");
            AssertEqual(7, entries.GetProperty("entries")[0].EnumerateObject().Count(), "entry projection");
            var count = handler.RequestCount;
            foreach (var size in new[] { 0, 101 })
                CheckError((await Send(runtime, host, PointsReadEntries, new { schemaVersion = 1, limit = size })).Response,
                    "points.invalid", false);
            AssertEqual(count, handler.RequestCount, "invalid pagination never sent");

            body = """{"schemaVersion":1,"state":"ok","cached":false,"granted":[{"sourceKey":"scm:fixture","delta":600,"extra":0}],"balance":18150}""";
            var sync = await Send(runtime, host, PointsSyncScm);
            AssertEqual(Path + "/scm-sync", path, "sync route");
            AssertEqual(HttpMethod.Post, method, "sync method");
            AssertEqual(2, sync.Response.Payload.GetProperty("granted")[0].EnumerateObject().Count(), "grant projection");
            CheckBalanceEvent(sync.Events, host.Generation, 18150);
            body = """{"schemaVersion":1,"state":"ok","cached":true,"granted":[],"balance":18150}""";
            AssertEqual(0, (await Send(runtime, host, PointsSyncScm)).Events.Count, "no event without a grant");

            var syncReply = body;
            foreach (var invalid in new[]
            {
                syncReply.Replace("\"ok\"", "\"notLive\""),
                syncReply.Replace("\"ok\"", "\"pending\""),
                syncReply.Replace("\"cached\":true", "\"cached\":1"),
                syncReply.Replace("\"granted\":[]", "\"granted\":{}"),
                syncReply.Replace("\"balance\":18150", "\"balance\":-1"),
                syncReply.Replace("\"balance\":18150", "\"balance\":1.5")
            })
            {
                body = invalid;
                var rejected = await Send(runtime, host, PointsSyncScm);
                CheckError(rejected.Response, "points.invalid", false);
                AssertEqual(0, rejected.Events.Count, "invalid sync never changes balance");
            }

            status = HttpStatusCode.ServiceUnavailable;
            count = handler.RequestCount;
            CheckError((await Send(runtime, host, PointsSyncScm)).Response, "points.scm_unavailable", true);
            AssertEqual(count + 1, handler.RequestCount, "503 does not retry sync");
        }

        internal static async Task ZeroPointClaimReplyWithoutRedemptionId()
        {
            const string itemId = "visor.nightshade-v2";
            var calls = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                calls++;
                AssertEqual(HttpMethod.Post, request.Method, "claim method");
                AssertEqual(Path + "/redemptions", request.RequestUri!.AbsolutePath, "claim route");
                using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                AssertEqual(0, json.RootElement.GetProperty("expectedPrice").GetInt32(), "zero expected price is forwarded");
                return JsonResponse(HttpStatusCode.Created,
                    """{"itemId":"visor.nightshade-v2","price":0,"balance":18750}""");
            });
            using var host = CreateHost(handler, ["profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = (await Send(runtime, host, PointsRedeem,
                new { schemaVersion = 1, requestId = Id, itemId, expectedPrice = 0 })).Response;

            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "zero-point claim succeeds");
            AssertEqual(1, reply.Payload.GetProperty("schemaVersion").GetInt32(), "claim schema");
            AssertEqual(itemId, reply.Payload.GetProperty("itemId").GetString(), "claimed item");
            AssertEqual(0L, reply.Payload.GetProperty("price").GetInt64(), "claim price");
            AssertEqual(18750L, reply.Payload.GetProperty("balance").GetInt64(), "balance is forwarded unchanged");
            AssertEqual(false, reply.Payload.TryGetProperty("redemptionId", out _), "bridge reply omits redemption ID");
            AssertEqual(1, calls, "write-only capability does not send an owned read");
            AssertEqual<IReadOnlySet<string>?>(null, runtime.PointsOwnership.OwnedItemIds,
                "write-only capability has no owned state");
        }

        internal static async Task OwnershipUsesLedgerSnapshot()
        {
            var body = Owned;
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, body));
            using var host = CreateHost(handler, ["profile.read"], Snapshot([Verdict, NightShadow]));
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var state = runtime.PointsOwnership;
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "ownership starts unknown");

            var throwingCalls = 0;
            var received = new List<IReadOnlySet<string>?>();
            state.Changed += (_, _) =>
            {
                throwingCalls++;
                throw new InvalidOperationException("Fixture subscriber failure.");
            };
            state.Changed += (sender, _) =>
            {
                if (!ReferenceEquals(state, sender)) return;
                received.Add(Task.Run(async () =>
                {
                    var items = state.OwnedItemIds;
                    // A same-content update enters the state lock without recursively notifying.
                    if (items?.Contains(Item) == true)
                        AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsReadOwned)).Response.Status,
                            "a subscriber can perform a read on another thread");
                    return items;
                }).WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult());
            };

            var owner = host.CurrentContext!;
            var first = (await runtime.DispatchAsync(BridgeEnvelope.Request(PointsReadOwned, "points-owner-case",
                host.Generation, new { schemaVersion = 1 }, owner with
                {
                    Environment = owner.Environment.ToUpperInvariant(),
                    Authority = owner.Authority.ToUpperInvariant()
                }))).Response;
            AssertEqual(BridgeResponseStatuses.Ok, first.Status, "throwing subscriber does not change the reply");
            AssertEqual(2, first.Payload.GetProperty("legacyEntitlements").GetArrayLength(), "SCM reply projection stays");
            AssertEqual(1, throwingCalls, "first subscriber called once");
            AssertEqual(1, received.Count, "second subscriber can read the snapshot on another thread");
            var firstItems = received[0]!;
            AssertEqual(true, firstItems.SetEquals([Item]), "only ledger item IDs are published");

            body = Owned.Replace("\"quantity\":1", "\"quantity\":2");
            AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsReadOwned)).Response.Status, "repeat read succeeds");
            AssertEqual(1, throwingCalls, "the same IDs do not notify again");
            AssertEqual(1, received.Count, "the same IDs do not notify any subscriber");

            body = """{"schemaVersion":1,"items":[]}""";
            await Send(runtime, host, PointsReadOwned);
            AssertEqual(2, received.Count, "an empty ledger is a known snapshot");
            AssertEqual(0, received[1]!.Count, "empty ledger contains no IDs");
            AssertEqual(true, firstItems.SetEquals([Item]), "prior snapshots remain immutable");
        }

        internal static async Task OwnershipReadFailuresAndNotLive()
        {
            var status = HttpStatusCode.ServiceUnavailable;
            using var handler = new ScriptedHandler(_ => JsonResponse(status, Owned));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var state = runtime.PointsOwnership;
            var changes = 0;
            state.Changed += (_, _) => changes++;

            CheckError((await Send(runtime, host, PointsReadOwned)).Response, "points.unavailable", true);
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "initial failure leaves ownership unknown");
            AssertEqual(0, changes, "initial failure does not notify");
            status = HttpStatusCode.OK;
            await Send(runtime, host, PointsReadOwned);
            var snapshot = state.OwnedItemIds;
            AssertEqual(true, snapshot?.Contains(Item) == true, "successful read seeds ownership");
            status = HttpStatusCode.ServiceUnavailable;
            CheckError((await Send(runtime, host, PointsReadOwned)).Response, "points.unavailable", true);
            AssertEqual(true, ReferenceEquals(snapshot, state.OwnedItemIds), "failed read preserves ownership");
            AssertEqual(1, changes, "failed read does not notify");
            status = HttpStatusCode.NotFound;
            var notLive = (await Send(runtime, host, PointsReadOwned)).Response;
            AssertEqual("notLive", notLive.Payload.GetProperty("state").GetString(), "404 forwards notLive");
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "404 clears ownership");
            await Send(runtime, host, PointsReadOwned);
            AssertEqual(2, changes, "repeated 404 does not notify");
        }

        internal static async Task OwnershipRefreshesAfterRedemption()
        {
            foreach (var price in new[] { 1200, 0 })
            {
                var redemption = price == 0
                    ? """{"itemId":"visor.verdict-v2","price":0,"balance":18750}"""
                    : Redemption;
                var failRefresh = false;
                var refreshed = Signal();
                var calls = new List<(HttpMethod Method, string Path)>();
                using var handler = new ScriptedHandler(request =>
                {
                    var path = request.RequestUri!.AbsolutePath;
                    calls.Add((request.Method, path));
                    return path == Path + "/redemptions"
                        ? JsonResponse(HttpStatusCode.Created, redemption)
                        : JsonResponse(failRefresh ? HttpStatusCode.ServiceUnavailable : HttpStatusCode.OK, Owned);
                });
                using var host = CreateHost(handler, ["profile.read", "profile.write"]);
                using var runtime = new AccountBridgeRuntime(host);
                Demand(runtime);
                await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
                var changes = 0;
                runtime.PointsOwnership.Changed += (_, _) =>
                {
                    Interlocked.Increment(ref changes);
                    refreshed.TrySetResult();
                };
                var body = new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = price };
                var result = await Send(runtime, host, PointsRedeem, body);
                AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status, "redemption succeeds");
                AssertEqual(price != 0, result.Response.Payload.TryGetProperty("redemptionId", out _), "redemption ID shape");
                await refreshed.Task.WaitAsync(TimeSpan.FromSeconds(5));
                AssertEqual(true, calls.SequenceEqual([(HttpMethod.Post, Path + "/redemptions"),
                    (HttpMethod.Get, Path + "/owned")]), "one owned read follows the redemption");
                await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
                var snapshot = runtime.PointsOwnership.OwnedItemIds;
                AssertEqual(true, snapshot?.SetEquals([Item]) == true, "refresh publishes the new item");

                failRefresh = true;
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsRedeem, body)).Response.Status,
                    "failed follow-up preserves the successful redemption");
                await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
                AssertEqual(4, calls.Count, "failed follow-up sends one GET");
                AssertEqual(true, ReferenceEquals(snapshot, runtime.PointsOwnership.OwnedItemIds),
                    "failed follow-up preserves the snapshot");
                AssertEqual(1, Volatile.Read(ref changes), "failed follow-up does not notify");
            }
        }

        internal static async Task OwnershipRefreshOutlivesRedemptionCaller()
        {
            var entered = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = Signal();
            var changed = Signal();
            var disposingReadEntered = Signal();
            var disposingReadCancelled = Signal();
            var reads = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Post)
                    return JsonResponse(HttpStatusCode.Created, Redemption);
                AssertEqual(Path + "/owned", request.RequestUri!.AbsolutePath, "background owned route");
                if (Interlocked.Increment(ref reads) == 1)
                {
                    entered.TrySetResult(token);
                    await release.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.OK, Owned);
                }
                disposingReadEntered.TrySetResult();
                try
                {
                    await Task.Delay(Timeout.InfiniteTimeSpan, token);
                    throw new InvalidOperationException("Expected the host to cancel the owned read.");
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested)
                {
                    disposingReadCancelled.TrySetResult();
                    throw;
                }
            });
            using var host = CreateHost(handler, ["profile.read", "profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            using var caller = new CancellationTokenSource();
            var state = runtime.PointsOwnership;
            state.Changed += (_, _) =>
            {
                if (state.OwnedItemIds?.SetEquals([Item]) == true) changed.TrySetResult();
            };
            var timeout = TimeSpan.FromSeconds(5);
            var redeem = runtime.DispatchAsync(BridgeEnvelope.Request(PointsRedeem, "points-background",
                host.Generation, RedeemBody, host.CurrentContext), caller.Token).AsTask();
            try
            {
                var transport = await entered.Task.WaitAsync(timeout);
                var result = await redeem.WaitAsync(timeout);
                AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status, "redemption returns while owned is pending");
                AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "pending owned read has not published");
                caller.Cancel();
                AssertEqual(false, transport.IsCancellationRequested, "caller cannot cancel the host's read");
                AssertEqual(BridgeResponseStatuses.Ok, (await redeem).Response.Status, "returned success stays successful");
            }
            finally { release.TrySetResult(); }
            await changed.Task.WaitAsync(timeout);
            AssertEqual(true, state.OwnedItemIds?.SetEquals([Item]) == true, "background read publishes ownership");

            AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsRedeem, RedeemBody)).Response.Status,
                "second redemption also returns with its refresh pending");
            await disposingReadEntered.Task.WaitAsync(timeout);
            runtime.Dispose();
            await disposingReadCancelled.Task.WaitAsync(timeout);
        }

        internal static async Task OwnershipClearsWhenReadScopeIsRevoked()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var syncCalls = 0;
            var allowRestoredRead = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{++refreshes}"));
                if (request.RequestUri == options.MeEndpoint)
                    return JsonResponse(HttpStatusCode.OK, refreshes == 2
                        ? """{"subject":"subject-1","capabilities":["profile.write"]}""" : Identity);
                if (request.RequestUri!.AbsolutePath == Path + "/owned")
                {
                    if (refreshes >= 3) await allowRestoredRead.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.OK, Owned);
                }
                AssertEqual(Path + "/scm-sync", request.RequestUri.AbsolutePath, "refresh triggered by sync");
                return ++syncCalls % 2 == 1 ? JsonResponse(HttpStatusCode.Unauthorized, "{}") :
                    JsonResponse(HttpStatusCode.OK, """{"schemaVersion":1,"state":"ok","cached":false,"granted":[],"balance":18150}""");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var state = runtime.PointsOwnership;
            var context = host.CurrentContext!;
            var generation = host.Generation;
            await Send(runtime, host, PointsReadOwned);
            AssertEqual(true, state.OwnedItemIds?.SetEquals([Item]) == true, "ownership seeded before revocation");
            var pendingRead = state.BeginRead();
            var cleared = Signal();
            var changes = 0;
            state.Changed += (_, _) =>
            {
                Interlocked.Increment(ref changes);
                if (state.OwnedItemIds is null) cleared.TrySetResult();
            };

            AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsSyncScm)).Response.Status, "sync after revocation");
            AssertEqual(context, host.CurrentContext, "same account after revocation");
            AssertEqual(generation, host.Generation, "same generation after revocation");
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "revocation clears immediately");
            await cleared.Task.WaitAsync(TimeSpan.FromSeconds(5));

            AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsSyncScm)).Response.Status, "sync after restoration");
            AssertEqual(context, host.CurrentContext, "same account after restoration");
            AssertEqual(generation, host.Generation, "same generation after restoration");
            AssertEqual(true, runtime.AdditionalHostCapabilities.Contains(PointsReadOwned), "read scope restored");
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "old snapshot stays cleared");
            state.ApplyRead(context, generation, pendingRead, new[] { Item }.ToFrozenSet());
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "pre-revocation read stays retired");
            AssertEqual(1, Volatile.Read(ref changes), "only revocation notified so far");
            allowRestoredRead.TrySetResult();
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            AssertEqual(true, state.OwnedItemIds?.SetEquals([Item]) == true, "automatic read republishes ownership");
            AssertEqual(2, Volatile.Read(ref changes), "fresh read notifies again");
        }

        internal static async Task OwnershipRejectsHigherReadFromRetiredGeneration()
        {
            var owner = new BridgeAccountContext("development", "fixture", "subject-1");
            var generation = 1L;
            var state = new PointsOwnershipState((context, candidate) => context == owner && candidate == generation);
            var changes = 0;
            state.Changed += (_, _) => changes++;
            generation++;
            state.ApplyRead(owner, generation, state.BeginRead(), new[] { Item }.ToFrozenSet());
            var snapshot = state.OwnedItemIds;
            AssertEqual(true, snapshot?.SetEquals([Item]) == true, "current generation was published");
            state.ApplyRead(owner, generation - 1, state.BeginRead(), new[] { NightShadow }.ToFrozenSet());
            AssertEqual(true, ReferenceEquals(snapshot, state.OwnedItemIds), "larger sequence cannot overwrite the new generation");
            AssertEqual(1, changes, "retired generation cannot notify");
            await Task.CompletedTask;
        }

        internal static async Task OwnershipLateInvalidationNotificationReadsNewSnapshot()
        {
            var owner = new BridgeAccountContext("development", "fixture", "subject-1");
            var generation = 1L;
            var state = new PointsOwnershipState((context, candidate) => context == owner && candidate == Volatile.Read(ref generation));
            state.ApplyRead(owner, generation, state.BeginRead(), new[] { Item }.ToFrozenSet());
            var invalidationStarted = Signal();
            var release = Signal();
            var invalidationObserved = Signal();
            var callbacks = 0;
            IReadOnlySet<string>? observed = null;
            var timeout = TimeSpan.FromSeconds(5);
            state.Changed += (_, _) =>
            {
                if (Interlocked.Increment(ref callbacks) != 1) return;
                invalidationStarted.TrySetResult();
                release.Task.WaitAsync(timeout).GetAwaiter().GetResult();
                observed = state.OwnedItemIds;
                invalidationObserved.TrySetResult();
            };

            Interlocked.Increment(ref generation);
            state.InvalidateOwner();
            try
            {
                await invalidationStarted.Task.WaitAsync(timeout);
                state.ApplyRead(owner, generation, state.BeginRead(), new[] { NightShadow }.ToFrozenSet());
                state.InvalidateOwner(); // An additional late owner check must preserve the replacement.
                AssertEqual(true, state.OwnedItemIds?.SetEquals([NightShadow]) == true, "new generation wins");
            }
            finally { release.TrySetResult(); }
            await invalidationObserved.Task.WaitAsync(timeout);
            AssertEqual(true, observed?.SetEquals([NightShadow]) == true, "late subscriber reads the new snapshot");
            AssertEqual(2, Volatile.Read(ref callbacks), "one invalidation and one replacement notification");
        }

        internal static async Task OwnershipPublishesLatestReadWhenRepliesFinishOutOfOrder()
        {
            var earlierEntered = Signal();
            var releaseEarlier = Signal();
            var calls = 0;
            using var handler = new RaceHandler(async (_, token) =>
            {
                if (Interlocked.Increment(ref calls) == 1)
                {
                    earlierEntered.TrySetResult();
                    await releaseEarlier.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.OK, Owned);
                }
                return JsonResponse(HttpStatusCode.OK, Owned.Replace(Item, NightShadow));
            });
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var state = runtime.PointsOwnership;
            var changes = 0;
            state.Changed += (_, _) => Interlocked.Increment(ref changes);
            var timeout = TimeSpan.FromSeconds(5);

            var earlier = Send(runtime, host, PointsReadOwned);
            IReadOnlySet<string>? latest;
            try
            {
                await earlierEntered.Task.WaitAsync(timeout);
                var later = await Send(runtime, host, PointsReadOwned).WaitAsync(timeout);
                AssertEqual(BridgeResponseStatuses.Ok, later.Response.Status, "later read succeeds first");
                latest = state.OwnedItemIds;
                AssertEqual(true, latest?.SetEquals([NightShadow]) == true, "later read publishes");
            }
            finally { releaseEarlier.TrySetResult(); }
            AssertEqual(BridgeResponseStatuses.Ok, (await earlier.WaitAsync(timeout)).Response.Status, "earlier read succeeds last");
            AssertEqual(true, ReferenceEquals(latest, state.OwnedItemIds), "earlier read cannot overwrite the later snapshot");
            AssertEqual(1, Volatile.Read(ref changes), "only the later read notifies");
        }

        internal static async Task NegativeExpectedPriceIsRejectedBeforeHttp()
        {
            var requests = 0;
            using var handler = new ScriptedHandler(_ =>
            {
                requests++;
                return JsonResponse(HttpStatusCode.BadRequest, "{}");
            });
            using var host = CreateHost(handler, ["profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = (await Send(runtime, host, PointsRedeem,
                new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = -1 })).Response;

            CheckError(reply, "points.invalid", false);
            AssertEqual(0, requests, "negative expected price is rejected before HTTP");
        }

        internal static async Task OwnedProjectsBothLegacyEntitlements()
        {
            var reply = await ReadOwned(Snapshot([NightShadow, Verdict]), Owned);
            CheckLegacyEntitlements(reply, Verdict, NightShadow);
            using var original = JsonDocument.Parse(Owned);
            AssertEqual(JsonSerializer.Serialize(original.RootElement.GetProperty("items")),
                JsonSerializer.Serialize(reply.GetProperty("items")), "ledger rows preserved");
        }

        internal static async Task OwnedOmitsMissingLegacyEntitlements()
        {
            CheckLegacyEntitlements(await ReadOwned(Snapshot([]), Owned));

            var supportBody = JsonSerializer.Serialize(new
            {
                schemaVersion = 1,
                outcome = "ready",
                temporaryEntitlements = new[] { new { entitlement = Verdict, expiresAt = DateTimeOffset.MaxValue } },
            });
            using var supportHandler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, supportBody));
            using var dailySupport = new DailySupportClient(new Uri("https://support.example.invalid/"), supportHandler);
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, Owned));
            using var host = CreateHost(handler, ["profile.read"], Snapshot([]), dailySupport);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var support = (await Send(runtime, host, "account.supportRead")).Response;
            AssertEqual(BridgeResponseStatuses.Ok, support.Status, "daily support fixture installed");
            AssertEqual(true, host.CurrentOverlayEntitlements.Contains(Verdict), "support policy grants Verdict");
            var owned = (await Send(runtime, host, PointsReadOwned)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, owned.Status, "owned read succeeds with local support grant");
            CheckLegacyEntitlements(owned.Payload);
        }

        internal static async Task OwnedProjectsIndividualLegacyEntitlements()
        {
            CheckLegacyEntitlements(await ReadOwned(Snapshot(["Overlay.Skin.VERDICT"],
                [new(NightShadow, DateTimeOffset.UnixEpoch)]), Owned), Verdict);
            CheckLegacyEntitlements(await ReadOwned(Snapshot([],
                [new("OVERLAY.skin.Night-Shadow", DateTimeOffset.MaxValue)]), Owned), NightShadow);
        }

        internal static async Task OwnedIgnoresUnrelatedAndRemoteLegacyEntitlements()
        {
            const string remote = """
                {"schemaVersion":1,"items":[],"legacyEntitlements":["overlay.skin.night-shadow","remote.other"]}
                """;
            CheckLegacyEntitlements(await ReadOwned(Snapshot([Verdict, "OVERLAY.SKIN.VERDICT", "overlay.skin.other"]),
                remote), Verdict);
            CheckLegacyEntitlements(await ReadOwned(Snapshot([]), remote));
        }

        internal static void OwnedProjectionDeduplicatesActiveGrants()
        {
            using var document = JsonDocument.Parse(Owned);
            CheckLegacyEntitlements(ScmAccountBridgeHost.ProjectPointsOwned(document.RootElement,
                [NightShadow, "OVERLAY.SKIN.VERDICT", Verdict, NightShadow, "overlay.skin.other"],
                () => { }), Verdict, NightShadow);
        }

        internal static void OwnedProjectionRejectsGenerationChangeAfterReadingGrants()
        {
            using var document = JsonDocument.Parse(Owned);
            const long requestedGeneration = 1;
            var activeGeneration = requestedGeneration;
            IEnumerable<string> ReadGrants()
            {
                yield return Verdict;
                activeGeneration++;
            }

            try
            {
                ScmAccountBridgeHost.ProjectPointsOwned(document.RootElement, ReadGrants(), () =>
                {
                    if (requestedGeneration != activeGeneration)
                        throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                });
            }
            catch (AccountBridgeHostException)
            {
                AssertEqual(requestedGeneration + 1, activeGeneration, "grants were read before checking ownership");
                return;
            }
            throw new InvalidOperationException("Owned projection returned grants after its generation retired.");
        }

        internal static async Task LegacyEntitlementsAreOwnedOnly()
        {
            var replies = new Dictionary<string, string>
            {
                [Path] = Summary,
                [Path + "/catalog"] = """{"schemaVersion":1,"quality":{},"milestones":{},"items":[]}""",
                [Path + "/entries"] = """{"schemaVersion":1,"entries":[]}""",
                [Path + "/redemptions"] = Redemption,
                [Path + "/scm-sync"] = """{"schemaVersion":1,"state":"ok","cached":false,"granted":[],"balance":17550}""",
            };
            using var handler = new ScriptedHandler(request =>
                replies.TryGetValue(request.RequestUri!.AbsolutePath, out var reply)
                    ? JsonResponse(HttpStatusCode.OK, reply)
                    : JsonResponse(HttpStatusCode.NotFound, "{}"));
            using var host = CreateHost(handler, ["profile.read", "profile.write"], Snapshot([Verdict, NightShadow]));
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            foreach (var capability in new[] { PointsReadSummary, PointsReadCatalog, PointsReadEntries, PointsRedeem, PointsSyncScm })
            {
                var response = (await Send(runtime, host, capability, capability == PointsRedeem ? RedeemBody : null)).Response;
                AssertEqual(BridgeResponseStatuses.Ok, response.Status, capability);
                CheckLegacyEntitlements(response.Payload);
            }
            var notLive = (await Send(runtime, host, PointsReadOwned)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, notLive.Status, "owned request returns a normal notLive reply");
            AssertEqual("notLive", notLive.Payload.GetProperty("state").GetString(), "older deployment");
            CheckLegacyEntitlements(notLive.Payload);
        }

        private static ScmOverlayEntitlementSnapshot Snapshot(string[] permanent,
            ScmTemporaryOverlayEntitlementGrant[]? temporary = null) =>
            new("ready", "subject-1", permanent, temporary);

        private static async Task<JsonElement> ReadOwned(ScmOverlayEntitlementSnapshot snapshot, string body)
        {
            using var handler = new ScriptedHandler(request =>
            {
                AssertEqual(Path + "/owned", request.RequestUri!.AbsolutePath, "owned route");
                return JsonResponse(HttpStatusCode.OK, body);
            });
            using var host = CreateHost(handler, ["profile.read"], snapshot);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var reply = (await Send(runtime, host, PointsReadOwned)).Response;
            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "owned read succeeds");
            return reply.Payload;
        }

        private static void CheckLegacyEntitlements(JsonElement reply, params string[] expected)
        {
            AssertEqual(1, reply.GetProperty("schemaVersion").GetInt32(), "points reply version");
            AssertEqual(expected.Length != 0, reply.TryGetProperty("legacyEntitlements", out var grants),
                "legacy entitlement field presence");
            if (expected.Length != 0)
                AssertEqual(true, grants.EnumerateArray().Select(key => key.GetString()).SequenceEqual(expected),
                    "exact canonical legacy entitlement keys");
        }

        internal static async Task CatalogProjectsOptionalTestPeriodPricing()
        {
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, """
                {"schemaVersion":1,"quality":{},"milestones":{},"items":[
                  {"id":"visor.nightshade-v2","kind":"visor_appearance","default":false,"showcase":true,"showcaseKind":"visor",
                   "price":0,"regularPrice":7000,"pricePeriod":"testPeriod","discountEndsAt":"2026-12-01T09:00:00+08:00","discountLabelKey":"discountTestPeriod"},
                  {"id":"visor.verdict-v2","kind":"visor","default":false,"showcase":false,"price":1200,"discountEndsAt":false,"discountLabelKey":42}
                ]}
                """));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = (await Send(runtime, host, PointsReadCatalog)).Response;

            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "catalog succeeds with mixed pricing fields");
            var items = reply.Payload.GetProperty("items");
            AssertEqual("visor_appearance", items[0].GetProperty("kind").GetString(), "Nightshade kind");
            AssertEqual(false, items[0].GetProperty("default").GetBoolean(), "Nightshade is not a default item");
            AssertEqual(true, items[0].GetProperty("showcase").GetBoolean(), "Nightshade is a showcase item");
            AssertEqual("visor", items[0].GetProperty("showcaseKind").GetString(), "Nightshade showcase kind");
            AssertEqual(0L, items[0].GetProperty("price").GetInt64(), "test-period price");
            AssertEqual(7000L, items[0].GetProperty("regularPrice").GetInt64(), "regular price");
            AssertEqual("testPeriod", items[0].GetProperty("pricePeriod").GetString(), "price period");
            AssertEqual("2026-12-01T09:00:00+08:00", items[0].GetProperty("discountEndsAt").GetString(), "offer end");
            AssertEqual("discountTestPeriod", items[0].GetProperty("discountLabelKey").GetString(), "offer label");
            AssertEqual(false, items[1].TryGetProperty("discountEndsAt", out _), "malformed offer end is omitted");
            AssertEqual(false, items[1].TryGetProperty("discountLabelKey", out _), "malformed offer label is omitted");
            AssertEqual(1200L, items[1].GetProperty("price").GetInt64(), "ordinary price");
            AssertEqual(false, items[1].TryGetProperty("regularPrice", out _), "absent regular price is omitted");
            AssertEqual(false, items[1].TryGetProperty("pricePeriod", out _), "absent price period is omitted");
        }

        /// <summary>
        /// The fixture is the live server's own catalog reply, and the Flutter shop test reads the same file. Every field
        /// the server sends must pass, so a new one cannot be lost here unnoticed. Shop previews use this route too:
        /// STARBRIDGE_POINTS_CATALOG_OUT keeps the bridge reply, STARBRIDGE_POINTS_CATALOG_IN swaps the server reply.
        /// </summary>
        internal static async Task LiveCatalogReachesTheShopUnchanged()
        {
            string body;
            if (Environment.GetEnvironmentVariable("STARBRIDGE_POINTS_CATALOG_IN") is { Length: > 0 } input)
                body = await File.ReadAllTextAsync(input);
            else
            {
                using var stream = typeof(PointsBridgeTests).Assembly.GetManifestResourceStream("Points.live_catalog.json")!;
                using var reader = new StreamReader(stream);
                body = await reader.ReadToEndAsync();
            }
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, body));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = (await Send(runtime, host, PointsReadCatalog)).Response;

            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "live catalog succeeds");
            if (Environment.GetEnvironmentVariable("STARBRIDGE_POINTS_CATALOG_OUT") is { Length: > 0 } output)
                await File.WriteAllTextAsync(output, reply.Payload.GetRawText());
            using var server = JsonDocument.Parse(body);
            var items = reply.Payload.GetProperty("items");
            AssertEqual(server.RootElement.GetProperty("items").GetArrayLength(), items.GetArrayLength(), "item count");
            foreach (var (sent, received) in server.RootElement.GetProperty("items").EnumerateArray().Zip(items.EnumerateArray()))
                foreach (var field in sent.EnumerateObject())
                    AssertEqual(true, received.TryGetProperty(field.Name, out _),
                        $"{sent.GetProperty("id").GetString()} keeps {field.Name}");
            AssertEqual(true, System.Text.Json.Nodes.JsonNode.DeepEquals(System.Text.Json.Nodes.JsonNode.Parse(body),
                System.Text.Json.Nodes.JsonNode.Parse(reply.Payload.GetRawText())), "the whole reply is unchanged");
        }

        internal static async Task CatalogKeepsBackgroundSetFields()
        {
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, """
                {"schemaVersion":1,"quality":{},"milestones":{},"items":[
                  {"id":"wallpapers.ship.p09","kind":"wallpaper_set","default":false,"showcase":false,"price":600,"regularPrice":1200,
                   "wallpapers":["w29","w30","w33"],"owned":false,
                   "discountCondition":{"kind":"ship","ids":["AEGS_Idris"],"rate":50,"met":true,"extra":1}},
                  {"id":"wallpapers.far-stars","kind":"wallpaper_set","default":false,"showcase":false,"price":2000,
                   "wallpapers":["w02",3],"owned":"yes","discountCondition":null},
                  {"id":"visor.verdict-v2","kind":"visor_appearance","default":false,"showcase":true,"price":7000}
                ]}
                """));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = (await Send(runtime, host, PointsReadCatalog)).Response;

            AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "catalog succeeds with background sets");
            var items = reply.Payload.GetProperty("items");
            AssertEqual("w29,w30,w33", string.Join(',',
                items[0].GetProperty("wallpapers").EnumerateArray().Select(id => id.GetString())), "set pictures in order");
            AssertEqual(false, items[0].GetProperty("owned").GetBoolean(), "whole-set ownership");
            var condition = items[0].GetProperty("discountCondition");
            AssertEqual("ship", condition.GetProperty("kind").GetString(), "condition kind");
            AssertEqual("AEGS_Idris", condition.GetProperty("ids")[0].GetString(), "condition id");
            AssertEqual(50, condition.GetProperty("rate").GetInt32(), "condition rate");
            AssertEqual(true, condition.GetProperty("met").GetBoolean(), "condition met");
            AssertEqual(4, condition.EnumerateObject().Count(), "only the four condition fields pass");
            foreach (var index in new[] { 1, 2 })
                foreach (var name in new[] { "wallpapers", "owned", "discountCondition" })
                    AssertEqual(false, items[index].TryGetProperty(name, out _), $"item {index} omits {name}");
        }

        internal static async Task RedemptionValidationAndRejections()
        {
            var status = HttpStatusCode.Created;
            var body = Redemption;
            using var handler = new RaceHandler(async (request, token) =>
            {
                AssertEqual(HttpMethod.Post, request.Method, "redemption method");
                AssertEqual(Path + "/redemptions", request.RequestUri!.PathAndQuery, "redemption path");
                using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var fields = json.RootElement;
                AssertEqual(3, fields.EnumerateObject().Count(), "only three HTTP fields");
                AssertEqual(Id, fields.GetProperty("requestId").GetString(), "request ID preserved including case");
                AssertEqual(Item, fields.GetProperty("itemId").GetString(), "item ID preserved");
                AssertEqual(1200, fields.GetProperty("expectedPrice").GetInt32(), "price preserved");
                return JsonResponse(status, body);
            });
            using var host = CreateHost(handler, ["profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var redeemed = await Send(runtime, host, PointsRedeem, RedeemBody);
            AssertEqual(BridgeResponseStatuses.Ok, redeemed.Response.Status, "201 normal response");
            AssertEqual(5, redeemed.Response.Payload.EnumerateObject().Count(), "bridge version and four reply fields");
            CheckBalanceEvent(redeemed.Events, host.Generation, 17550);

            foreach (var invalid in new object[]
            {
                new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = 1200, recipient = "fixture" },
                new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = 1200, extra = true },
                new { schemaVersion = 1, requestId = Id.Replace("4CAC", "1CAC"), itemId = Item, expectedPrice = 1200 },
                new { schemaVersion = 1, requestId = Id.Replace("8F07", "0F07"), itemId = Item, expectedPrice = 1200 },
                new { schemaVersion = 1, requestId = Id.Replace("-", ""), itemId = Item, expectedPrice = 1200 },
                new { schemaVersion = 1, requestId = Id, itemId = "a/invalid", expectedPrice = 1200 },
                new { schemaVersion = 1, requestId = Id, itemId = Item, expectedPrice = 1.5 },
                new { schemaVersion = 1, requestId = Id, itemId = Item }
            })
                CheckError((await Send(runtime, host, PointsRedeem, invalid)).Response, "points.invalid", false);

            status = HttpStatusCode.Conflict;
            foreach (var code in new[] { "insufficient", "price_changed", "already_owned", "gift_unavailable",
                "limit_reached", "backfill_pending" })
            {
                body = JsonSerializer.Serialize(new { code, unexpected = true });
                var rejected = await Send(runtime, host, PointsRedeem, RedeemBody);
                AssertEqual(BridgeResponseStatuses.Ok, rejected.Response.Status, "409 normal response");
                AssertEqual(code, rejected.Response.Payload.GetProperty("rejected").GetString(), "known code forwarded");
                AssertEqual(2, rejected.Response.Payload.EnumerateObject().Count(), "409 projection");
                AssertEqual(0, rejected.Events.Count, "rejection never updates balance");
            }
            body = """{"code":"new_rejection"}""";
            CheckError((await Send(runtime, host, PointsRedeem, RedeemBody)).Response, "points.invalid", false);
        }

        internal static async Task RedemptionReplayedAfterRefreshingAuthorization()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var readCalls = 0;
            var postBodies = new List<byte[]>();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                {
                    refreshes++;
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{refreshes}"));
                }
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                if (request.Method == HttpMethod.Get)
                {
                    if (request.RequestUri!.AbsolutePath == Path + "/owned")
                        return JsonResponse(HttpStatusCode.OK, Owned);
                    AssertEqual(Path, request.RequestUri!.AbsolutePath, "summary after refresh");
                    readCalls++;
                    return JsonResponse(HttpStatusCode.OK, Summary);
                }
                AssertEqual(HttpMethod.Post, request.Method, "redemption method");
                AssertEqual(Path + "/redemptions", request.RequestUri!.AbsolutePath, "redemption path");
                postBodies.Add(await request.Content!.ReadAsByteArrayAsync(token));
                return postBodies.Count == 1
                    ? JsonResponse(HttpStatusCode.Unauthorized, "{}")
                    : JsonResponse(HttpStatusCode.Created, Redemption);
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var owner = host.CurrentContext;
            var generation = host.Generation;

            var reply = await Send(runtime, host, PointsRedeem, RedeemBody);

            AssertEqual(2, postBodies.Count, "one replay");
            AssertEqual(true, postBodies[0].SequenceEqual(postBodies[1]), "request body bytes match");
            foreach (var bytes in postBodies)
            {
                using var json = JsonDocument.Parse(bytes);
                AssertEqual(Id, json.RootElement.GetProperty("requestId").GetString(), "request ID preserved");
            }
            AssertEqual(2, refreshes, "one recovery refresh after initial restore");
            AssertEqual(BridgeResponseStatuses.Ok, reply.Response.Status, "201 becomes a successful Flutter bridge response");
            AssertEqual(15L, reply.Response.Payload.GetProperty("redemptionId").GetInt64(), "redemption forwarded");
            AssertEqual(17550L, reply.Response.Payload.GetProperty("balance").GetInt64(), "response balance forwarded");
            CheckBalanceEvent(reply.Events, generation, 17550);
            AssertEqual(owner, host.CurrentContext, "same signed-in account");
            AssertEqual(generation, host.Generation, "same login generation");
            AssertEqual(owner, reply.Response.AccountContext, "same account in the bridge reply");
            AssertEqual(generation, reply.Response.SessionGeneration, "same generation in the bridge reply");

            var next = await Send(runtime, host, PointsReadSummary);
            AssertEqual(BridgeResponseStatuses.Ok, next.Response.Status, "subsequent read works");
            AssertEqual(1, readCalls, "subsequent read reaches HTTP");
            AssertEqual(2, refreshes, "subsequent read uses the recovered session");
        }

        internal static async Task RedemptionRetryLimitKeepsSupersedingSession()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var summaryCalls = 0;
            var postBodies = new List<byte[]>();
            var secondPostEntered = Signal();
            var releaseSecondPost = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{++refreshes}"));
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                if (request.Method == HttpMethod.Get)
                {
                    AssertEqual(Path, request.RequestUri!.AbsolutePath, "concurrent summary route");
                    return ++summaryCalls == 1
                        ? JsonResponse(HttpStatusCode.Unauthorized, "{}")
                        : JsonResponse(HttpStatusCode.OK, Summary);
                }

                AssertEqual(HttpMethod.Post, request.Method, "redemption method");
                AssertEqual(Path + "/redemptions", request.RequestUri!.AbsolutePath, "redemption path");
                postBodies.Add(await request.Content!.ReadAsByteArrayAsync(token));
                if (postBodies.Count == 2)
                {
                    secondPostEntered.TrySetResult();
                    await releaseSecondPost.Task.WaitAsync(token);
                }
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var owner = host.CurrentContext;
            var generation = host.Generation;
            var redemption = Send(runtime, host, PointsRedeem, RedeemBody);
            var limit = TimeSpan.FromSeconds(5);

            try
            {
                await secondPostEntered.Task.WaitAsync(limit);
                AssertEqual(2, refreshes, "initial restore and redemption refresh");
                // Redemption holds the dispatcher's exclusive lane. Use the host's
                // shared resource lane to install a session while the POST is pending.
                var summary = await host.SendPointsAsync(owner!, generation, new(PointsReadSummary), default).WaitAsync(limit);
                AssertEqual(18750L, summary.GetProperty("balance").GetInt64(), "concurrent summary refreshed successfully");
                AssertEqual(2, summaryCalls, "concurrent summary was replayed");
                AssertEqual(3, refreshes, "concurrent summary installed a newer session");
                var superseding = await oauth.TryRestoreSessionAsync(default).WaitAsync(limit);
                AssertEqual(true, superseding is not null, "superseding session is active");

                releaseSecondPost.TrySetResult();
                var reply = await redemption.WaitAsync(limit);
                CheckError(reply.Response, "points.unavailable", true);
                AssertEqual(2, postBodies.Count, "no third redemption send");
                AssertEqual(true, postBodies[0].SequenceEqual(postBodies[1]), "replayed request body is unchanged");
                using var json = JsonDocument.Parse(postBodies[1]);
                AssertEqual(Id, json.RootElement.GetProperty("requestId").GetString(), "request ID preserved");
                AssertEqual(owner, host.CurrentContext, "same signed-in account");
                AssertEqual(generation, host.Generation, "same login generation");
                var current = await oauth.TryRestoreSessionAsync(default).WaitAsync(limit);
                AssertEqual(true, ReferenceEquals(superseding, current), "superseding session remains installed");
                AssertEqual(3, refreshes, "no additional refresh or recovery");
            }
            finally { releaseSecondPost.TrySetResult(); }
        }

        internal static async Task ScmSyncReplayedAfterRefreshingAuthorization()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var syncCalls = 0;
            using var handler = new ScriptedHandler(request =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{++refreshes}"));
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);

                AssertEqual(HttpMethod.Post, request.Method, "sync method");
                AssertEqual(Path + "/scm-sync", request.RequestUri!.AbsolutePath, "sync path");
                AssertEqual(true, request.Content is null, "sync has no body");
                AssertEqual(++syncCalls, refreshes, "sync sends follow restore and recovery refresh");
                return syncCalls == 1
                    ? JsonResponse(HttpStatusCode.Unauthorized, "{}")
                    : JsonResponse(HttpStatusCode.OK, """
                        {"schemaVersion":1,"state":"ok","cached":false,
                         "granted":[{"sourceKey":"fixture-grant","delta":600}],"balance":18150}
                        """);
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var reply = await Send(runtime, host, PointsSyncScm);

            AssertEqual(2, syncCalls, "sync was sent twice");
            AssertEqual(2, refreshes, "one recovery refresh after initial restore");
            AssertEqual(BridgeResponseStatuses.Ok, reply.Response.Status, "sync succeeded after refresh");
            var payload = reply.Response.Payload;
            AssertEqual(1, payload.GetProperty("schemaVersion").GetInt32(), "sync schema");
            AssertEqual("ok", payload.GetProperty("state").GetString(), "sync state forwarded");
            AssertEqual(false, payload.GetProperty("cached").GetBoolean(), "cached flag forwarded");
            AssertEqual(18150L, payload.GetProperty("balance").GetInt64(), "sync balance forwarded");
            var grant = payload.GetProperty("granted").EnumerateArray().Single();
            AssertEqual("fixture-grant", grant.GetProperty("sourceKey").GetString(), "grant source forwarded");
            AssertEqual(600L, grant.GetProperty("delta").GetInt64(), "grant amount forwarded");
        }

        internal static async Task DuplicateRedemptionReturnsOriginalSuccess()
        {
            var redemptions = new Dictionary<string, string>(StringComparer.Ordinal);
            var postCalls = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                AssertEqual(Path + "/redemptions", request.RequestUri!.AbsolutePath, "redemption path");
                postCalls++;
                using var body = JsonDocument.Parse(await request.Content!.ReadAsByteArrayAsync(token));
                var requestId = body.RootElement.GetProperty("requestId").GetString()!;
                if (!redemptions.TryGetValue(requestId, out var redemption))
                {
                    redemption = redemptions.Count == 0 ? Redemption : Redemption.Replace("17550", "16350");
                    redemptions.Add(requestId, redemption);
                }
                return JsonResponse(HttpStatusCode.Created, redemption);
            });
            using var host = CreateHost(handler, ["profile.write"]);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);

            var first = (await Send(runtime, host, PointsRedeem, RedeemBody)).Response;
            var duplicate = (await Send(runtime, host, PointsRedeem, RedeemBody)).Response;
            AssertEqual(2, postCalls, "both redemptions reach the fake HTTP ledger");
            AssertEqual(1, redemptions.Count, "same request ID reuses the original redemption");
            AssertEqual(BridgeResponseStatuses.Ok, first.Status, "original 201");
            AssertEqual(BridgeResponseStatuses.Ok, duplicate.Status, "duplicate 201 also succeeds");
            AssertEqual(first.Payload.GetProperty("redemptionId").GetInt64(),
                duplicate.Payload.GetProperty("redemptionId").GetInt64(), "original redemption ID");
            AssertEqual(17550L, duplicate.Payload.GetProperty("balance").GetInt64(), "original response balance");
        }

        internal static Task ReadForbiddenDoesNotRefresh() =>
            CheckForbiddenDoesNotRefresh(PointsReadSummary, AccountBridgeStableErrors.ProfileReadForbidden);

        internal static Task WriteForbiddenDoesNotRefresh() =>
            CheckForbiddenDoesNotRefresh(PointsRedeem, AccountBridgeStableErrors.ProfileWriteForbidden, RedeemBody);

        private static async Task CheckForbiddenDoesNotRefresh(string capability, string error, object? payload = null)
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var refreshes = 0;
            var resourceCalls = 0;
            using var handler = new ScriptedHandler(request =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                {
                    refreshes++;
                    return JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                }
                resourceCalls++;
                return JsonResponse(HttpStatusCode.Forbidden, "{}");
            });
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null,
                initialSession: new(options.AuthorityId, "subject-1", "Fixture",
                    "fixture-access", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]));
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var generation = host.Generation;
            var owner = host.CurrentContext;

            CheckError((await Send(runtime, host, capability, payload)).Response, error, false);
            AssertEqual(1, resourceCalls, "403 is never replayed");
            AssertEqual(0, refreshes, "403 does not refresh");
            AssertEqual(owner, host.CurrentContext, "403 preserves the account");
            AssertEqual(generation, host.Generation, "403 preserves the login generation");
        }

        internal static Task ReadRetiredWhenGenerationChanges() => RetiredRead(PointsReadSummary, PointsReadOwned);
        internal static Task OwnedRetiredWhenGenerationChanges() => RetiredRead(PointsReadOwned, PointsReadSummary);

        private static async Task RetiredRead(string delayed, string immediate)
        {
            var delayedPath = delayed == PointsReadOwned ? Path + "/owned" : Path;
            var immediatePath = immediate == PointsReadOwned ? Path + "/owned" : Path;
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var entered = Signal();
            var release = Signal();
            var seededOwned = false;
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return ++refreshes == 1 ? JsonResponse(HttpStatusCode.OK, TokenReply) :
                        JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                if (request.RequestUri == options.MeEndpoint)
                    return JsonResponse(HttpStatusCode.OK, """
                        {"subject":"subject-1","capabilities":["profile.read","profile.write"],
                         "overlayEntitlements":{"status":"ready","accountId":"subject-1","entitlements":["overlay.skin.verdict"]}}
                        """);
                if (!seededOwned && request.RequestUri!.AbsolutePath == Path + "/owned")
                {
                    seededOwned = true;
                    return JsonResponse(HttpStatusCode.OK, Owned);
                }
                if (request.RequestUri!.AbsolutePath == immediatePath)
                    return JsonResponse(HttpStatusCode.Unauthorized, "{}");
                AssertEqual(delayedPath, request.RequestUri.AbsolutePath, "delayed points read");
                entered.TrySetResult();
                await release.Task.WaitAsync(token);
                return JsonResponse(HttpStatusCode.OK, delayed == PointsReadOwned ? Owned : Summary);
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var generation = host.Generation;
            var state = runtime.PointsOwnership;
            await Send(runtime, host, PointsReadOwned);
            AssertEqual(true, state.OwnedItemIds?.SetEquals([Item]) == true, "ownership seeded in the active generation");
            var cleared = Signal();
            state.Changed += (_, _) =>
            {
                if (state.OwnedItemIds is null) cleared.TrySetResult();
            };
            var read = Send(runtime, host, delayed);
            try
            {
                await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
                var retired = await Send(runtime, host, immediate).WaitAsync(TimeSpan.FromSeconds(5));
                CheckError(retired.Response, AccountBridgeStableErrors.ReauthorizationRequired, false);
                AssertEqual(2, refreshes, "one recovery refresh was rejected");
                AssertEqual(true, host.Generation > generation, "authorization failure retired the generation");
                AssertEqual(true, ReferenceEquals(state, runtime.PointsOwnership), "same state instance after retirement");
                AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "retirement clears ownership before the late reply");
                await cleared.Task.WaitAsync(TimeSpan.FromSeconds(5));
                AssertEqual(false, runtime.AdditionalHostCapabilities.Contains(PointsReadSummary),
                    "retired session no longer grants points access");
            }
            finally { release.TrySetResult(); }
            var late = await read.WaitAsync(TimeSpan.FromSeconds(5));
            AssertEqual(false, late.Response.Status == BridgeResponseStatuses.Ok, "late balance discarded");
            AssertEqual(false, late.Response.Payload.TryGetProperty("balance", out _), "no late balance leaks");
            AssertEqual(false, late.Response.Payload.TryGetProperty("legacyEntitlements", out _), "no late grants leak");
            AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "late reply cannot revive ownership");
        }

        internal static async Task ConditionalCapabilities()
        {
            foreach (var (scopes, expected) in new (string[]?, string[])[]
            {
                (null, []), ([], []), (["profile.read"], Reads), (["profile.write"], Writes),
                (["profile.read", "profile.write"], [.. Reads, .. Writes]),
            })
            {
                using var handler = new ScriptedHandler(request =>
                {
                    AssertEqual(HttpMethod.Get, request.Method, "composed summary HTTP method");
                    AssertEqual(Path, request.RequestUri!.AbsolutePath, "composed summary HTTP route");
                    return JsonResponse(HttpStatusCode.OK, Summary);
                });
                using var host = CreateHost(handler, scopes);
                using var runtime = new AccountBridgeRuntime(host);
                if (scopes is null)
                {
                    AssertEqual(0, host.PointsCapabilities.Count, "signed-out session has no points capabilities");
                    AssertEqual(true, AdvertisedCapabilities.Contains("account.read"), "signed-out account read stays advertised");
                }
                Demand(runtime);
                await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
                using var lifecycle = new HostBridgeDispatcher("points-fixture", () => host.Generation,
                    additionalCapabilities: () => runtime.AdditionalHostCapabilities);
                var hello = (await lifecycle.DispatchAsync(BridgeEnvelope.Request("host.hello", "points-hello", host.Generation,
                    new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
                var advertised = hello.Payload.GetProperty("hostCapabilities").EnumerateArray().Select(item => item.GetString()).ToArray();
                foreach (var capability in Reads.Concat(Writes))
                {
                    AssertEqual(expected.Contains(capability), runtime.AdditionalHostCapabilities.Contains(capability), capability);
                    AssertEqual(expected.Contains(capability), advertised.Contains(capability), "hello: " + capability);
                }
                AssertEqual(false, AdvertisedCapabilities.Any(cap => cap.StartsWith("points.", StringComparison.Ordinal)), "static list");
                if (scopes is not null && !expected.Contains(PointsReadSummary))
                    CheckError((await Send(runtime, host, PointsReadSummary)).Response, BridgeErrorCodes.CapabilityUnavailable, false);
                if (scopes is not null && !expected.Contains(PointsRedeem))
                    CheckError((await Send(runtime, host, PointsRedeem, RedeemBody)).Response, BridgeErrorCodes.CapabilityUnavailable, false);
                AssertEqual(0, handler.RequestCount, "capability checks are local");
                if (expected.Contains(PointsReadSummary))
                {
                    using var preferences = new HostBridgeDispatcher("points-fixture", () => host.Generation);
                    using var composite = new CompositeBridgeDispatcher(lifecycle, runtime, preferences);
                    var reply = (await composite.DispatchAsync(BridgeEnvelope.Request(PointsReadSummary,
                        "points-composite-summary", host.Generation, new { schemaVersion = 1 }, host.CurrentContext))).Response;
                    AssertEqual(1, handler.RequestCount, "authorized composed request reaches HTTP");
                    AssertEqual(BridgeResponseStatuses.Ok, reply.Status, "authorized composed summary succeeds");
                    AssertEqual(18750L, reply.Payload.GetProperty("balance").GetInt64(), "composed balance forwarded");
                }
            }
        }

        private static readonly TimeSpan OwnedTimeout = TimeSpan.FromSeconds(5);

        // Fixture scripts below explicitly count and sequence the user-triggered IO.
        // Give their startup read an independent response from the in-memory transport.
        private sealed class InitialOwnedNotLiveHandler(HttpMessageHandler inner) : DelegatingHandler(inner)
        {
            private int _observed;

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
                request.RequestUri!.AbsolutePath == Path + "/owned" && Interlocked.Exchange(ref _observed, 1) == 0
                    ? Task.FromResult(JsonResponse(HttpStatusCode.NotFound, "{}"))
                    : base.SendAsync(request, token);
        }

        private static ScmAccountBridgeHost CreateHost(HttpMessageHandler handler, string[]? scopes,
            ScmOverlayEntitlementSnapshot? snapshot = null, DailySupportClient? dailySupport = null)
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), new MemoryTokenVault(), options);
            return new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null,
                initialSession: scopes is null ? null : new(options.AuthorityId, "subject-1", "Fixture",
                    "fixture-access", DateTimeOffset.MaxValue, scopes, OverlayEntitlements: snapshot), dailySupport: dailySupport);
        }

        private static ScmProfileCacheStore TestCache() =>
            new(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "StarBridge-points-" + Guid.NewGuid()));

        private static async Task<BridgeDispatchBatch> Send(AccountBridgeRuntime runtime, ScmAccountBridgeHost host,
            string capability, object? payload = null) =>
            await runtime.DispatchAsync(BridgeEnvelope.Request(capability, Guid.NewGuid().ToString(),
                host.Generation, payload ?? new { schemaVersion = 1 }, host.CurrentContext));

        private static void CheckError(BridgeEnvelope response, string code, bool retryable)
        {
            AssertEqual(BridgeResponseStatuses.Error, response.Status, code);
            AssertEqual(code, response.Error?.Code, "stable bridge error");
            AssertEqual<bool?>(retryable, response.Error?.Retryable, "retryability");
        }

        private static void CheckBalanceEvent(IReadOnlyList<BridgeEnvelope> events, long generation, long balance)
        {
            var change = events.Single(envelope => envelope.Name == PointsChangedEvent);
            AssertEqual(generation, change.SessionGeneration, "event generation");
            AssertEqual(1, change.Payload.GetProperty("schemaVersion").GetInt32(), "event schema");
            AssertEqual(balance, change.Payload.GetProperty("balance").GetInt64(), "event balance");
            AssertEqual(2, change.Payload.EnumerateObject().Count(), "event fields");
        }
    }
}
