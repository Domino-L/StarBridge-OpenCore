using System.Collections.Frozen;
using System.Net;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class AccountSessionRestoreTests
{
    internal static partial class PointsBridgeTests
    {
        // The overlay asking for ownership is what starts the read.
        private static void Demand(AccountBridgeRuntime runtime) => _ = runtime.PointsOwnership.OwnedItemIds;

        internal static async Task OwnershipWaitsForAReader()
        {
            var reads = 0;
            using var handler = new RaceHandler((request, _) =>
            {
                AssertEqual(Path + "/owned", request.RequestUri!.AbsolutePath, "on-demand owned route");
                Interlocked.Increment(ref reads);
                return Task.FromResult(JsonResponse(HttpStatusCode.OK, Owned));
            });
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null,
                initialSession: new(options.AuthorityId, "subject-1", "Fixture", "fixture-access",
                    DateTimeOffset.MaxValue, ["profile.read"]));
            using var runtime = new AccountBridgeRuntime(host);
            var changes = 0;
            runtime.PointsOwnership.Changed += (_, _) => Interlocked.Increment(ref changes);
            await Task.Delay(200);
            AssertEqual(Task.CompletedTask, runtime.PointsOwnershipRefresh, "a ready session alone queues no read");
            AssertEqual(0, Volatile.Read(ref reads), "no HTTP until ownership is asked for");
            AssertEqual<IReadOnlySet<string>?>(null, runtime.PointsOwnership.OwnedItemIds, "first ask has no reply yet");
            var refresh = runtime.PointsOwnershipRefresh;
            AssertEqual(false, ReferenceEquals(Task.CompletedTask, refresh), "the first ask starts the read");
            Demand(runtime);
            AssertEqual(refresh, runtime.PointsOwnershipRefresh, "asking again reuses the same read");
            await refresh.WaitAsync(OwnedTimeout);
            AssertEqual(1, Volatile.Read(ref reads), "one owned read");
            AssertEqual(true, runtime.PointsOwnership.OwnedItemIds?.SetEquals([Item]) == true, "ownership is ready");
            AssertEqual(1, Volatile.Read(ref changes), "the reply notifies");
        }

        internal static async Task OwnershipReadsWhenSessionIsReady()
        {
            var entered = Signal();
            var release = Signal();
            var reads = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                AssertEqual(Path + "/owned", request.RequestUri!.AbsolutePath, "automatic owned route");
                Interlocked.Increment(ref reads);
                entered.TrySetResult();
                await release.Task.WaitAsync(token);
                return JsonResponse(HttpStatusCode.OK, Owned);
            });
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null,
                initialSession: new(options.AuthorityId, "subject-1", "Fixture", "fixture-access",
                    DateTimeOffset.MaxValue, ["profile.read"]));
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            var changes = 0;
            runtime.PointsOwnership.Changed += (_, _) => Interlocked.Increment(ref changes);
            await entered.Task.WaitAsync(OwnedTimeout);
            AssertEqual<IReadOnlySet<string>?>(null, runtime.PointsOwnership.OwnedItemIds, "no reply yet");
            release.TrySetResult();
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            AssertEqual(1, Volatile.Read(ref reads), "one automatic owned read");
            AssertEqual(true, runtime.PointsOwnership.OwnedItemIds?.SetEquals([Item]) == true, "ownership is ready");
            AssertEqual(1, Volatile.Read(ref changes), "automatic owned read notifies");
        }

        internal static async Task OwnershipStartupUnauthorizedDuringRefresh()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            var accountKey = options.AuthorityId + ":subject-1";
            vault.SaveRefreshToken(accountKey, "fixture-refresh");
            var ownedEntered = Signal();
            var releaseOwned = Signal();
            var refreshEntered = Signal();
            var releaseRefresh = Signal();
            var refreshes = 0;
            var reads = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                {
                    var attempt = Interlocked.Increment(ref refreshes);
                    if (attempt == 1) return JsonResponse(HttpStatusCode.OK, TokenReply);
                    refreshEntered.TrySetResult();
                    await releaseRefresh.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", "fixture-rotated"));
                }
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                switch (request.RequestUri!.AbsolutePath)
                {
                    case Path + "/owned":
                        AssertEqual(HttpMethod.Get, request.Method, "startup ownership method");
                        Interlocked.Increment(ref reads);
                        ownedEntered.TrySetResult();
                        await releaseOwned.Task.WaitAsync(token);
                        return JsonResponse(HttpStatusCode.Unauthorized, "{}");
                    case Path:
                        return Volatile.Read(ref refreshes) == 1 ? JsonResponse(HttpStatusCode.Unauthorized, "{}") :
                            JsonResponse(HttpStatusCode.OK, Summary);
                    default:
                        throw new InvalidOperationException("Unexpected fixture route.");
                }
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            var startup = runtime.PointsOwnershipRefresh;
            var context = host.CurrentContext!;
            var generation = host.Generation;
            var state = runtime.PointsOwnership;
            var snapshot = new[] { Item }.ToFrozenSet(StringComparer.Ordinal);
            state.ApplyRead(context, generation, state.BeginRead(), snapshot);
            var changes = 0;
            state.Changed += (_, _) => Interlocked.Increment(ref changes);
            var savedRefresh = vault.LoadRefreshToken(accountKey);
            try
            {
                await ownedEntered.Task.WaitAsync(OwnedTimeout);
                var summary = Send(runtime, host, PointsReadSummary);
                await refreshEntered.Task.WaitAsync(OwnedTimeout);
                releaseOwned.TrySetResult();
                await startup.WaitAsync(OwnedTimeout);
                AssertEqual(false, summary.IsCompleted, "startup 401 completes while the independent refresh is held");
                AssertEqual(1, Volatile.Read(ref reads), "startup 401 does not retry owned");
                AssertEqual(2, Volatile.Read(ref refreshes), "only restore and the independent refresh reach OAuth");
                AssertEqual(true, savedRefresh is not null && savedRefresh == vault.LoadRefreshToken(accountKey),
                    "startup 401 preserves the stored credential");
                AssertEqual(true, ReferenceEquals(initial, oauth.CurrentAuthorizationFor(initial)),
                    "startup 401 preserves the active authorization while refresh is pending");
                AssertEqual(true, host.SupportsConcurrentResourceReads, "startup 401 does not mark the host for reauthorization");
                AssertEqual(context, host.CurrentContext, "startup 401 preserves the session owner");
                AssertEqual(generation, host.Generation, "startup 401 preserves the generation");
                AssertEqual(true, ReferenceEquals(snapshot, state.OwnedItemIds), "startup 401 preserves the snapshot");
                AssertEqual(0, Volatile.Read(ref changes), "startup 401 does not notify ownership changes");

                releaseRefresh.TrySetResult();
                AssertEqual(BridgeResponseStatuses.Ok, (await summary.WaitAsync(OwnedTimeout)).Response.Status,
                    "the independent refresh completes and summary succeeds");
                AssertEqual(generation, host.Generation, "the successful refresh stays in the same generation");
                AssertEqual(startup, runtime.PointsOwnershipRefresh, "the same-generation refresh does not schedule another read");
                AssertEqual(true, ReferenceEquals(snapshot, state.OwnedItemIds), "the refreshed session keeps the snapshot");
            }
            finally
            {
                releaseOwned.TrySetResult();
                releaseRefresh.TrySetResult();
            }
        }

        internal static async Task OwnershipReadsOnceWhenCapabilityAppears()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var refreshes = 0;
            var reads = 0;
            var ownedEntered = Signal();
            var release = Signal();
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{++refreshes}"));
                if (request.RequestUri == options.MeEndpoint)
                    return JsonResponse(HttpStatusCode.OK, refreshes switch
                    {
                        1 => """{"subject":"subject-1","capabilities":["profile.write"]}""",
                        2 => Identity,
                        _ => """{"subject":"subject-1","capabilities":["profile.read"]}"""
                    });
                switch (request.RequestUri!.AbsolutePath)
                {
                    case Path + "/owned":
                        Interlocked.Increment(ref reads);
                        ownedEntered.TrySetResult();
                        await release.Task.WaitAsync(token);
                        return JsonResponse(HttpStatusCode.OK, Owned);
                    case Path + "/scm-sync":
                        return refreshes == 1 ? JsonResponse(HttpStatusCode.Unauthorized, "{}") :
                            JsonResponse(HttpStatusCode.OK, """{"schemaVersion":1,"state":"ok","cached":false,"granted":[],"balance":18150}""");
                    case Path:
                        return refreshes == 2 ? JsonResponse(HttpStatusCode.Unauthorized, "{}") :
                            JsonResponse(HttpStatusCode.OK, Summary);
                    default:
                        throw new InvalidOperationException("Unexpected fixture route.");
                }
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            AssertEqual(Task.CompletedTask, runtime.PointsOwnershipRefresh, "startup queues no read without capability");
            AssertEqual(0, Volatile.Read(ref reads), "no HTTP read without capability");
            var generation = host.Generation;
            AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsSyncScm)).Response.Status, "capability gained");
            var refresh = runtime.PointsOwnershipRefresh;
            try
            {
                await ownedEntered.Task.WaitAsync(OwnedTimeout);
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsReadSummary)
                    .WaitAsync(OwnedTimeout)).Response.Status, "another scope change while active owned read is pending");
                AssertEqual(generation, host.Generation, "both scope changes are in the same session generation");
                AssertEqual(3, refreshes, "both authorization changes occurred");
                AssertEqual(refresh, runtime.PointsOwnershipRefresh, "second readiness signal reuses the first trigger");
            }
            finally { release.TrySetResult(); }
            await refresh.WaitAsync(OwnedTimeout);
            AssertEqual(1, Volatile.Read(ref reads), "only one owned read while readiness stays true");
            AssertEqual(true, runtime.PointsOwnership.OwnedItemIds?.SetEquals([Item]) == true, "gained capability publishes");
        }

        internal static async Task OwnershipAutoReadDoesNotBlockHandshakeRequestsOrSwitch()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var oldEntered = Signal();
            var releaseOld = Signal();
            var ownedReads = 0;
            var tokenReplies = 0;
            Task? callback = null;
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return JsonResponse(HttpStatusCode.OK, TokenReply.Replace("fixture-access", $"fixture-access-{++tokenReplies}"));
                if (request.RequestUri == options.MeEndpoint)
                    return JsonResponse(HttpStatusCode.OK, tokenReplies == 1 ? Identity : Identity.Replace("subject-1", "subject-2"));
                if (request.RequestUri!.AbsolutePath == Path)
                    return JsonResponse(HttpStatusCode.OK, Summary);
                AssertEqual(Path + "/owned", request.RequestUri.AbsolutePath, "automatic owned route");
                if (Interlocked.Increment(ref ownedReads) == 1)
                {
                    oldEntered.TrySetResult();
                    await releaseOld.Task.WaitAsync(token);
                    return JsonResponse(HttpStatusCode.OK, Owned);
                }
                return JsonResponse(HttpStatusCode.OK, Owned.Replace(Item, NightShadow));
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options, authorizationBrowser: authorization =>
            {
                var query = authorization.Query.TrimStart('?').Split('&').Select(parameter => parameter.Split('=', 2))
                    .ToDictionary(parameter => Uri.UnescapeDataString(parameter[0]), parameter => Uri.UnescapeDataString(parameter[1]));
                var uri = new Uri(query["redirect_uri"] + "?code=fixture&state=" + Uri.EscapeDataString(query["state"]));
                AssertEqual(true, uri.IsLoopback, "the synthetic callback is local");
                callback = LocalCallback(uri);
            });
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            var old = runtime.PointsOwnershipRefresh;
            var previousGeneration = host.Generation;
            var changes = 0;
            runtime.PointsOwnership.Changed += (_, _) => Interlocked.Increment(ref changes);
            try
            {
                await oldEntered.Task.WaitAsync(OwnedTimeout);
                using var lifecycle = new HostBridgeDispatcher("points-fixture", () => host.Generation,
                    additionalCapabilities: () => runtime.AdditionalHostCapabilities);
                var hello = await lifecycle.DispatchAsync(BridgeEnvelope.Request("host.hello", "points-ready-hello", host.Generation,
                    new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))
                    .AsTask().WaitAsync(OwnedTimeout);
                AssertEqual(BridgeResponseStatuses.Ok, hello.Response.Status, "handshake returns with owned pending");
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsReadSummary)
                    .WaitAsync(OwnedTimeout)).Response.Status, "summary returns with owned pending");
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, AccountBridgeRequestNames.Login)
                    .WaitAsync(OwnedTimeout)).Response.Status, "login returns with old owned pending");
                await callback!.WaitAsync(OwnedTimeout);
                AssertEqual("subject-2", host.CurrentContext?.Subject, "account switched");
                AssertEqual(true, host.Generation > previousGeneration, "session generation advanced");
                await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
                AssertEqual(false, old.IsCompleted, "old session owned reply is still pending");
                AssertEqual(true, runtime.PointsOwnership.OwnedItemIds?.SetEquals([NightShadow]) == true,
                    "switch automatically reads the replacement account");
            }
            finally { releaseOld.TrySetResult(); }
            await old.WaitAsync(OwnedTimeout);
            AssertEqual(true, runtime.PointsOwnership.OwnedItemIds?.SetEquals([NightShadow]) == true, "old account reply discarded");
            AssertEqual(2, Volatile.Read(ref ownedReads), "one read per account");
            AssertEqual(1, Volatile.Read(ref changes), "only replacement account publishes");
        }

        internal static async Task OwnershipAutoReadCancelsOnDispose()
        {
            var entered = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            using var handler = new RaceHandler(async (_, token) =>
            {
                entered.TrySetResult(token);
                await Task.Delay(Timeout.InfiniteTimeSpan, token);
                return JsonResponse(HttpStatusCode.OK, Owned);
            });
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null,
                initialSession: new(options.AuthorityId, "subject-1", "Fixture", "fixture-access",
                    DateTimeOffset.MaxValue, ["profile.read"]));
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            var transport = await entered.Task.WaitAsync(OwnedTimeout);
            var read = runtime.PointsOwnershipRefresh;
            AssertEqual(false, transport.IsCancellationRequested, "read begins live");
            runtime.Dispose();
            await read.WaitAsync(OwnedTimeout);
            AssertEqual(true, transport.IsCancellationRequested, "dispose cancels the actual HTTP request");
            AssertEqual<IReadOnlySet<string>?>(null, runtime.PointsOwnership.OwnedItemIds, "disposed read cannot publish");
        }

        internal static async Task OwnershipBackgroundRejectsOutOfOrderAndRetiredReplies()
        {
            var options = RelayTestOptions.From(CreateEnvironmentSettings());
            var vault = new MemoryTokenVault();
            vault.SaveRefreshToken(options.AuthorityId + ":subject-1", "fixture-refresh");
            var entered = new[] { Signal(), Signal(), Signal() };
            var releases = new[] { Signal(), Signal(), Signal() };
            var refreshes = 0;
            var reads = 0;
            using var handler = new RaceHandler(async (request, token) =>
            {
                if (request.RequestUri == options.TokenEndpoint)
                    return ++refreshes == 1 ? JsonResponse(HttpStatusCode.OK, TokenReply) :
                        JsonResponse(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");
                if (request.RequestUri == options.MeEndpoint) return JsonResponse(HttpStatusCode.OK, Identity);
                switch (request.RequestUri!.AbsolutePath)
                {
                    case Path + "/redemptions": return JsonResponse(HttpStatusCode.Created, Redemption);
                    case Path: return JsonResponse(HttpStatusCode.Unauthorized, "{}");
                    case Path + "/owned":
                        var index = Interlocked.Increment(ref reads) - 1;
                        entered[index].TrySetResult();
                        // Allow an old-generation transport reply to arrive after invalidation.
                        await releases[index].Task;
                        return JsonResponse(HttpStatusCode.OK, index == 1 ? Owned.Replace(Item, NightShadow) : Owned);
                    default: throw new InvalidOperationException("Unexpected fixture route.");
                }
            });
            var oauth = new OAuthPkceClient(new ScmHttpClient(new InitialOwnedNotLiveHandler(handler)), vault, options);
            var initial = (await oauth.TryRestoreSessionAsync(default))!;
            using var host = new ScmAccountBridgeHost(oauth, TestCache(), "development", () => null, initialSession: initial);
            using var runtime = new AccountBridgeRuntime(host);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            var state = runtime.PointsOwnership;
            var generation = host.Generation;
            var changes = 0;
            var invalidated = Signal();
            state.Changed += (_, _) =>
            {
                Interlocked.Increment(ref changes);
                if (state.OwnedItemIds is null) invalidated.TrySetResult();
            };

            async Task<Task> RedeemAndCaptureRead(int index)
            {
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsRedeem, RedeemBody)
                    .WaitAsync(OwnedTimeout)).Response.Status, "redemption schedules a background read");
                await entered[index].Task.WaitAsync(OwnedTimeout);
                return runtime.PointsOwnershipRefresh;
            }

            try
            {
                var first = await RedeemAndCaptureRead(0);
                var second = await RedeemAndCaptureRead(1);
                releases[1].TrySetResult();
                await second.WaitAsync(OwnedTimeout);
                var snapshot = state.OwnedItemIds;
                AssertEqual(true, snapshot?.SetEquals([NightShadow]) == true, "second read publishes first");
                releases[0].TrySetResult();
                await first.WaitAsync(OwnedTimeout);
                AssertEqual(true, ReferenceEquals(snapshot, state.OwnedItemIds), "late first read cannot replace second");
                AssertEqual(1, Volatile.Read(ref changes), "out-of-order reply does not notify");

                var retired = await RedeemAndCaptureRead(2);
                CheckError((await Send(runtime, host, PointsReadSummary).WaitAsync(OwnedTimeout)).Response,
                    AccountBridgeStableErrors.ReauthorizationRequired, false);
                AssertEqual(true, host.Generation > generation, "authorization retired the old generation");
                await invalidated.Task.WaitAsync(OwnedTimeout);
                releases[2].TrySetResult();
                await retired.WaitAsync(OwnedTimeout);
                AssertEqual<IReadOnlySet<string>?>(null, state.OwnedItemIds, "old generation reply does not republish");
                AssertEqual(2, Volatile.Read(ref changes), "one publish and one invalidation");
            }
            finally
            {
                foreach (var release in releases) release.TrySetResult();
            }
        }
    }
}
