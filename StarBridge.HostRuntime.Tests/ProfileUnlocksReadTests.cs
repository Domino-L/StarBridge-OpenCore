using System.Net;
using System.Net.Http.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class AccountSessionRestoreTests
{
    private const string Unlocks = AccountBridgeRuntime.ProfileUnlocksCapability;
    private const string UnlocksPath = "/app-api/starbridge/v1/personal-profile/unlocks";
    private const string UnlockFixture = """
        {"schemaVersion":1,"unlocked":[{"itemId":"w93","unlockedAt":"2026-11-23T12:34:56.123456789Z"}]}
        """;
    private const string EmptyUnlocks = """{"schemaVersion":1,"unlocked":[]}""";

    internal static async Task ProfileUnlocksResponseAndDowngrade()
    {
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        var status = HttpStatusCode.OK;
        var body = UnlockFixture;
        using var handler = new ScriptedHandler(request =>
        {
            AssertEqual(HttpMethod.Get, request.Method, "unlocks method");
            AssertEqual(UnlocksPath, request.RequestUri!.PathAndQuery, "self-only unlocks path");
            return JsonResponse(status, body);
        });
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "development", () => null,
            initialSession: new(options.AuthorityId, "fixture-owner", "Synthetic", "fixture-access",
                DateTimeOffset.MaxValue, ["profile.read"]));
        using var runtime = new AccountBridgeRuntime(host);
        var context = host.CurrentContext!;
        var generation = host.Generation;
        async Task<BridgeEnvelope> Read(BridgeAccountContext? owner, object? payload = null, long? at = null) =>
            (await runtime.DispatchAsync(BridgeEnvelope.Request(Unlocks, "unlocks", at ?? generation,
                payload ?? new { schemaVersion = 1 }, owner))).Response;

        var response = await Read(context);
        AssertEqual(BridgeResponseStatuses.Ok, response.Status, "normal response");
        AssertEqual<BridgeAccountContext?>(context, response.AccountContext, "owner echo");
        AssertEqual(generation, response.SessionGeneration, "generation echo");
        AssertEqual(1, response.Payload.GetProperty("schemaVersion").GetInt32(), "response schema");
        var item = response.Payload.GetProperty("unlocked")[0];
        AssertEqual("w93", item.GetProperty("itemId").GetString(), "item id");
        AssertEqual("2026-11-23T12:34:56.123456789Z", item.GetProperty("unlockedAt").GetString(), "original timestamp");
        AssertEqual(2, item.EnumerateObject().Count(), "item projection");

        var count = handler.RequestCount;
        foreach (var bad in new[]
        {
            await Read(null),
            await Read(context with { Subject = "visitor" }),
            await Read(context, new { schemaVersion = 1, subject = "visitor" }),
            await Read(context, at: generation + 1)
        })
            AssertEqual(BridgeResponseStatuses.Error, bad.Status, "visitor or stale context rejected");
        AssertEqual(count, handler.RequestCount, "invalid requests never use the SCM session");

        body = EmptyUnlocks;
        AssertEqual(0, (await Read(context)).Payload.GetProperty("unlocked").GetArrayLength(), "empty result");
        status = HttpStatusCode.NotFound;
        body = "older deployment";
        response = await Read(context);
        AssertEqual(BridgeResponseStatuses.Ok, response.Status, "404 is a compatible empty result");
        AssertEqual(0, response.Payload.GetProperty("unlocked").GetArrayLength(), "404 results");
        AssertEqual(generation, host.Generation, "404 did not retire the session");
        AssertEqual<BridgeAccountContext?>(context, host.CurrentContext, "owner remains signed in");

        status = HttpStatusCode.OK;
        foreach (var invalid in new[]
        {
            "{", """{"schemaVersion":2,"unlocked":[]}""", """{"schemaVersion":1,"unlocked":{}}""",
            UnlockFixture.Replace("w93", "-leading", StringComparison.Ordinal),
            UnlockFixture.Replace("w93", "UPPER", StringComparison.Ordinal),
            UnlockFixture.Replace("w93", "x/y", StringComparison.Ordinal),
            UnlockFixture.Replace("w93", new string('x', 81), StringComparison.Ordinal),
            UnlockFixture.Replace("w93", "x\\n", StringComparison.Ordinal),
            UnlockFixture.Replace("2026-11-23T12:34:56.123456789Z", "undated", StringComparison.Ordinal)
        })
        {
            body = invalid;
            response = await Read(context);
            AssertEqual("personal_profile.unlocks_invalid", response.Error?.Code, "malformed list rejected");
        }
    }

    internal static Task ProfileUnlocksUnauthorizedWithRejectedRefresh() =>
        ProfileUnlocksUnauthorizedPreservesSession(HttpStatusCode.BadRequest, """{"error":"invalid_grant"}""");

    internal static Task ProfileUnlocksUnauthorizedWithUnavailableRefresh() =>
        ProfileUnlocksUnauthorizedPreservesSession(HttpStatusCode.ServiceUnavailable, "{}");

    private static async Task ProfileUnlocksUnauthorizedPreservesSession(HttpStatusCode refreshFailure, string failureBody)
    {
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        var vault = new MemoryTokenVault();
        var accountKey = $"{options.AuthorityId}:subject-1";
        vault.SaveRefreshToken(accountKey, "fixture-refresh");
        var refreshes = 0;
        var unlockReads = 0;
        var profileReads = 0;
        using var handler = new ScriptedHandler(request =>
        {
            if (request.RequestUri == options.TokenEndpoint)
                return ++refreshes == 1
                    ? JsonResponse(HttpStatusCode.OK,
                        """{"access_token":"fixture-access","refresh_token":"fixture-next","token_type":"Bearer","expires_in":3600}""")
                    : JsonResponse(refreshFailure, failureBody);
            if (request.RequestUri == options.MeEndpoint)
                return JsonResponse(HttpStatusCode.OK,
                    """{"subject":"subject-1","displayName":"Synthetic Pilot","capabilities":["profile.read"]}""");
            AssertEqual("fixture-access", request.Headers.Authorization?.Parameter, "original access session used");
            if (request.RequestUri!.AbsolutePath == UnlocksPath)
            {
                unlockReads++;
                return JsonResponse(HttpStatusCode.Unauthorized, "{}");
            }
            AssertEqual(options.PersonalProfileEndpoint, request.RequestUri, "old profile read endpoint");
            profileReads++;
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new PersonalProfileDocumentContract(3, "fixture-public", false, 7,
                    DateTimeOffset.UnixEpoch, new("Synthetic", ""), PersonalProfileContentContract.Empty, null))
            };
        });
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
        var initial = (await oauth.TryRestoreSessionAsync(default))!;
        var cache = new ScmProfileCacheStore(Path.Combine(Path.GetTempPath(), "StarBridge-unlock-read-" + Guid.NewGuid()));
        using var host = new ScmAccountBridgeHost(oauth, cache, "development", () => null,
            initialSession: initial);
        using var runtime = new AccountBridgeRuntime(host);
        var context = host.CurrentContext!;
        var generation = host.Generation;
        var result = await runtime.DispatchAsync(
            BridgeEnvelope.Request(Unlocks, "unlocks-401", generation, new { schemaVersion = 1 }, context));
        AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status, "optional 401 resolves to an empty list");
        AssertEqual(0, result.Response.Payload.GetProperty("unlocked").GetArrayLength(), "empty list");
        AssertEqual(1, unlockReads, "optional 401 is never replayed");
        AssertEqual(0, result.Events.Count, "no session invalidation event");

        var oldRead = await runtime.DispatchAsync(BridgeEnvelope.Request(
            "personalProfile.getSelf", "profile-after-unlocks-401", generation, new { schemaVersion = 1 }, context));
        AssertEqual(BridgeResponseStatuses.Ok, oldRead.Response.Status, "old profile read still succeeds");
        AssertEqual(1, profileReads, "old profile read reached its endpoint");
        try
        {
            await runtime.ReadProfileUnlocksAsync(runtime.ProfileUnlocksState!, default);
            throw new InvalidOperationException("The observer must distinguish 401 from success or 404.");
        }
        catch (AccountBridgeHostException error)
        {
            AssertEqual("personal_profile.unlocks_unavailable", error.Code, "observer sees an unavailable read");
            AssertEqual(true, error.Retryable, "observer can retry the read");
        }
        AssertEqual(2, unlockReads, "observer also sends only one request");
        AssertEqual(1, refreshes, "only initial restore contacted the refresh endpoint");
        AssertEqual(generation, host.Generation, "unlocks 401 did not retire the session");
        AssertEqual<BridgeAccountContext?>(context, host.CurrentContext, "same owner remains signed in");
        AssertEqual(accountKey, vault.LoadActiveAccountKey(), "active account is still saved");
        AssertEqual("fixture-next", vault.LoadRefreshToken(accountKey), "saved credential is unchanged");
    }

    internal static async Task ProfileUnlocksExpiredSessionRefreshesBeforeRead()
    {
        // R2: an expired session refreshes before sending, as every other read does, so a 404
        // (HK not live yet) still reads as an empty list instead of a new Host error.
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        var vault = new MemoryTokenVault();
        vault.SaveRefreshToken($"{options.AuthorityId}:subject-1", "fixture-refresh");
        var refreshes = 0;
        var unlockReads = 0;
        using var handler = new ScriptedHandler(request =>
        {
            if (request.RequestUri == options.TokenEndpoint)
            {
                refreshes++;
                return JsonResponse(HttpStatusCode.OK,
                    """{"access_token":"fixture-access","refresh_token":"fixture-next","token_type":"Bearer","expires_in":3600}""");
            }
            if (request.RequestUri == options.MeEndpoint)
                return JsonResponse(HttpStatusCode.OK,
                    """{"subject":"subject-1","displayName":"Synthetic Pilot","capabilities":["profile.read"]}""");
            AssertEqual(UnlocksPath, request.RequestUri!.AbsolutePath, "only the unlocks endpoint is read");
            AssertEqual("fixture-access", request.Headers.Authorization?.Parameter, "refreshed access session used");
            unlockReads++;
            return JsonResponse(HttpStatusCode.NotFound, "{}");
        });
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options);
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(
                Path.Combine(Path.GetTempPath(), "StarBridge-unlock-expired-" + Guid.NewGuid())), "development", () => null,
            initialSession: new(options.AuthorityId, "subject-1", "Synthetic", "fixture-expired",
                DateTimeOffset.UnixEpoch, ["profile.read"]));
        using var runtime = new AccountBridgeRuntime(host);
        var result = await runtime.DispatchAsync(BridgeEnvelope.Request(
            Unlocks, "unlocks-expired", host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
        AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status, "expired session still reads the 404 as empty");
        AssertEqual(0, result.Response.Payload.GetProperty("unlocked").GetArrayLength(), "empty list");
        AssertEqual(1, unlockReads, "one unlocks request");
        AssertEqual(1, refreshes, "expiry refresh ran once before the read");
        AssertEqual(true, host.CurrentContext is not null, "still signed in");
    }

    internal static async Task ProfileUnlocksCapabilityFollowsScmSession()
    {
        var options = RelayTestOptions.From(CreateEnvironmentSettings());
        foreach (var mode in new[] { "scm", "missing-scope", "signed-out" })
        {
            using var handler = new ScriptedHandler(_ => throw new InvalidOperationException("Capabilities cannot query remote."));
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "development", () => null,
                initialSession: mode == "signed-out" ? null : new(options.AuthorityId, "subject-1", "Synthetic",
                    "fixture-access", DateTimeOffset.MaxValue, mode == "scm" ? ["profile.read"] : ["profile.write"]));
            using var runtime = new AccountBridgeRuntime(host);
            AssertEqual(mode == "scm", runtime.AdditionalHostCapabilities.Contains(Unlocks), mode);
            if (mode == "missing-scope")
            {
                var result = await runtime.DispatchAsync(BridgeEnvelope.Request(Unlocks, "missing-profile-read",
                    host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
                AssertEqual(BridgeErrorCodes.CapabilityUnavailable, result.Response.Error?.Code, "missing scope rejects direct requests");
            }
            AssertEqual(0, handler.RequestCount, "capability check is local");
        }
        using var isolated = AccountBridgeRuntime.CreateIsolatedSandboxShell();
        AssertEqual(false, isolated.AdditionalHostCapabilities.Contains(Unlocks), "isolated hangar");
        await LegacyPasswordLoginTests.ProfileUnlocksLegacyCapability();
    }
}
