using System.Net;
using System.Net.Sockets;
using System.Security.Authentication;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;

internal static class OAuthCallbackFailureTests
{
    private static readonly Uri Origin = new("https://oauth-callback.invalid");
    private static readonly ScmOAuthOptions Options = new(
        "fixture", new(Origin, "/authorize"), new(Origin, "/token"), new(Origin, "/me"),
        "fixture-client", "fixture-resource", "openid offline_access", "/callback");

    internal static Task ExpiredLogin() => Run("code", hostMapping: true);
    internal static Task ExpiredStatusCode() => Run("code");
    internal static Task IncompleteTimeout() => Run("incomplete");
    internal static Task IncompleteLogin() => Run("error", hostMapping: true);
    internal static Task DeniedLogin() => Run("denied", hostMapping: true);
    internal static Task EmptyTimeout() => Run("empty");
    internal static Task CallerCancellation() => Run("cancel");
    internal static Task IncompleteThenHead() => Run("incomplete-head", true);
    internal static Task IncompleteThenOtherPath() => Run("incomplete-other-path", true);
    internal static async Task OtherTokenBadRequests()
    {
        foreach (var scenario in new[] { "invalid_request", "invalid_scope", "invalid_client", "unknown-error", "missing-error", "malformed-error" })
            await Run(scenario, true);
    }

    internal static Task ExpiredIdentityLink() => Run("code", true, "link");
    internal static Task DeniedIdentityLink() => Run("denied", true, "link");
    internal static Task ExpiredProvision() => Run("code", true, "provision");
    internal static Task DeniedProvision() => Run("denied", true, "provision");
    internal static Task AutomaticTransport() => Run("transport", true);
    internal static Task TokenBadGateway() => Run("token502", true);
    internal static Task OverseasTransport() => Run("overseas", true);
    internal static Task AutomaticTimeout() => Run("timeout", true);
    internal static Task ProxyStatuses() => StatusFailures(407, 504);
    internal static async Task ServerFailuresUnchanged()
    {
        await StatusFailures(500, 503, 401, 403, 429, 200);
        foreach (var scenario in new[] { "token500", "token503", "token403", "token401", "token429" })
            await Run(scenario, true);
    }
    internal static Task MeTransportRecovers() => Run("recover-me");
    internal static Task MeBadGatewayTwice() => Run("me502", true);
    internal static Task MeTimeoutNoRetry() => Run("me-timeout", true);
    internal static Task ExchangeRefusedRecovers() => Run("recover-connect");
    internal static Task ExchangeHandshakeRecovers() => Run("recover-tls");
    internal static Task ExchangeResponseInterrupted() => Run("exchange-body");
    internal static async Task ExchangeUncertainNoRetry()
    {
        await Run("exchange-reset");
        await Run("exchange-written");
    }
    internal static Task OnlyLoginDeviceRegistrationRetries() => Run("recover-device");

    private static async Task StatusFailures(params int[] statuses)
    {
        foreach (var status in statuses) await Run("me" + status, true);
    }

    internal static Task LoginOnRoute(string scenario, ScmRuntimeConfiguration configuration, string? expectedCode) =>
        Run(scenario, true, configuration: configuration, expectedCode: expectedCode);

    private static async Task Run(string scenario, bool hostMapping = false, string? identity = null,
        ScmRuntimeConfiguration? configuration = null, string? expectedCode = null)
    {
        var directory = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, "oauth-tests", Guid.NewGuid().ToString("N")));
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            var options = configuration?.OAuthOptions ?? Options;
            using var handler = new CallbackHandler(scenario, options);
            var expectSuccess = scenario.StartsWith("recover-", StringComparison.Ordinal);
            var vault = new CountingVault();
            var opened = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
            var route = configuration?.RouteState ?? new ScmRouteState(Path.Combine(directory.FullName, "route.json"));
            if (configuration is null)
            {
                if (scenario == "overseas") route.SaveMode("overseas");
                route.StartupFallback(true);
                route.SetActive(new ScmRegionRoute(new Uri(scenario == "overseas"
                    ? "https://scmk.flowcld.com" : "https://flowcld.xyz"), Origin, "fixture", DateTimeOffset.UtcNow));
            }
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), vault, options,
                deviceIdProvider: scenario is "recover-device" or "device-blocked" ? () => "fixture" : null,
                authorizationBrowser: uri => opened.SetResult(uri))
            {
                SignInTimeout = TimeSpan.FromSeconds(scenario is "empty" or "incomplete" or "incomplete-head" or
                    "incomplete-other-path" ? 2 : 8), RouteState = route
            };
            using var host = new ScmAccountBridgeHost(oauth,
                new ScmProfileCacheStore(Path.Combine(directory.FullName, "profile")), "fixture", () => null,
                deferBusinessStartup: true);
            using var caller = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            using var legacyHttp = new HttpClient(handler, disposeHandler: false);
            var scm = new ScmHttpClient(handler);
            var links = new IdentityLinkClient(scm, legacyHttp, Options, () => Origin);
            var coordinator = new ScmAccountCompatibilityCoordinator(
                new IdentityLinkCoordinator(oauth, links, new EmptyMigrationStore()), links, new EmptyMigrationStore());
            var session = new ScmOAuthSession("fixture", "fixture", "Fixture", "fixture-only", DateTimeOffset.UtcNow, []);
            Task login = identity switch
            {
                "link" => new S2CompatibilityReader(coordinator, null!).LinkAsync(session,
                    new LegacyIdentityLinkPasswordCredential("fixture", "fixture-only"), caller.Token),
                "provision" => coordinator.CreateCompatibilityIdentityAsync(session, caller.Token),
                _ => hostMapping ? host.LoginAsync(caller.Token) : oauth.SignInAsync(caller.Token)
            };
            var authorization = await opened.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Check(authorization.Host == options.AuthorizeEndpoint.Host, "Wrong authorization website.");
            if (scenario != "empty")
            {
                var query = authorization.Query.TrimStart('?').Split('&').Select(item => item.Split('=', 2))
                    .ToDictionary(pair => pair[0], pair => Uri.UnescapeDataString(pair[1]));
                var result = scenario switch
                {
                    "code" => "&code=fixture-code",
                    "error" => "&error=server_error",
                    "denied" => "&error=access_denied",
                    "cancel" or "incomplete" or "incomplete-head" or "incomplete-other-path" => "",
                    _ => "&code=fixture-code"
                };
                var callback = new Uri(query["redirect_uri"] + "?state=" + Uri.EscapeDataString(query["state"]) + result);
                Check(callback.IsLoopback, "Only loopback HTTP is permitted.");
                using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false });
                using var response = await http.GetAsync(callback, caller.Token);
                Check(response.IsSuccessStatusCode, "Missing callback response.");
                if (scenario is "incomplete-head" or "incomplete-other-path")
                {
                    var next = scenario == "incomplete-head" ? callback : new Uri(callback, "/favicon.ico");
                    using var request = new HttpRequestMessage(scenario == "incomplete-head" ? HttpMethod.Head : HttpMethod.Get, next);
                    // Ignored requests close without an HTTP response. Await the close before the sign-in deadline.
                    try { using var ignored = await http.SendAsync(request, caller.Token); }
                    catch (HttpRequestException) { }
                }
            }
            if (scenario == "cancel") caller.Cancel();
            try
            {
                await login.WaitAsync(TimeSpan.FromSeconds(5));
                Check(expectSuccess && expectedCode is null, "Expected authorization failure.");
                if (scenario == "recover-device")
                {
                    var signedIn = await (Task<ScmOAuthSession>)login;
                    try
                    {
                        await oauth.GetDesktopDeviceStatusAsync(signedIn, "fixture", caller.Token);
                        throw new InvalidOperationException("Expected the first device status failure.");
                    }
                    catch (IOException error) when (ReferenceEquals(error, handler.StatusFailure)) { }
                }
            }
            catch (HttpRequestException error) when (scenario is "exchange-body" or "exchange-reset" or "exchange-written")
            {
                Check(error.StatusCode is null, "Unexpected exchange status.");
            }
            catch (HttpRequestException error) when (scenario is "token500" or "token503" or "token403" or "token401" or "token429")
            {
                Check((int?)error.StatusCode == int.Parse(scenario[5..]), "Original exchange status changed.");
            }
            catch (ScmApiRateLimitException) when (scenario == "me429") { }
            catch (HttpRequestException error) when (scenario is "me500" or "me503" or "me403" or "me401")
            {
                Check((int?)error.StatusCode == int.Parse(scenario[2..]), "Original HTTP status changed.");
                Check(error is ScmApiUnavailableException or ScmApiForbiddenException or ScmApiAuthenticationException,
                    "Original API failure changed.");
            }
            // Domestic routing rejects malformed JSON before the OAuth error parser; preserve that behavior.
            catch (System.Text.Json.JsonException) when (scenario == "malformed-error") { }
            catch (HttpRequestException error) when (scenario is "invalid_request" or "invalid_scope" or "invalid_client" or "unknown-error" or "missing-error")
            {
                Check(error is not OAuthAuthorizationExpiredException, "Other token errors must not expire authorization.");
                Check(error.GetType() == typeof(HttpRequestException) && error.StatusCode == HttpStatusCode.BadRequest,
                    "Other token HTTP 400 failures must retain their original exception and status.");
            }
            catch (ScmApiProtocolException) when (scenario == "me200") { }
            catch (AccountBridgeHostException error) when (hostMapping && scenario is not ("me500" or "me503" or "me403" or "me200"))
            {
                var expected = expectedCode ?? scenario switch
                {
                    "code" => AccountBridgeStableErrors.AuthorizationExpired,
                    "denied" => AccountBridgeStableErrors.LoginCancelled,
                    "error" => AccountBridgeStableErrors.AuthorizationIncomplete,
                    "timeout" or "me-timeout" => AccountBridgeStableErrors.LoginTimeout,
                    "incomplete-head" => AccountBridgeStableErrors.LoginTimeout,
                    "incomplete-other-path" => AccountBridgeStableErrors.AuthorizationIncomplete,
                    "overseas" => AccountBridgeStableErrors.OverseasRouteUnreachable,
                    "transport" or "token502" or "me407" or "me502" or "me504" => AccountBridgeStableErrors.LoginRouteSwitchedRestart,
                    _ => throw new InvalidOperationException("Unexpected bridge failure.")
                };
                Check(error.Code == expected, "Incorrect account authorization failure code.");
                Check(error.Retryable == (scenario != "denied"), "Incorrect retryability.");
            }
            catch (OAuthAuthorizationExpiredException error) when (!hostMapping && scenario == "code")
            {
                Check(error.StatusCode == HttpStatusCode.BadRequest, "HTTP 400 status must be preserved.");
            }
            catch (OAuthCallbackIncompleteException) when (!hostMapping && scenario == "incomplete") { }
            catch (OperationCanceledException) when (!hostMapping && scenario is "empty" or "cancel")
            {
                Check(caller.IsCancellationRequested == (scenario == "cancel"), "Caller cancellation was misclassified.");
            }
            Check(vault.Saves == (expectSuccess ? 1 : 0), "Unexpected sign-in commit count.");
            if (configuration is null && hostMapping)
                Check(route.Inspect().RestartRequired == (scenario is "transport" or "token502" or "me407" or "me502" or "me504"),
                    "Unexpected pending restart.");
            var expectedCounts = scenario switch
            {
                "empty" or "cancel" or "incomplete" or "incomplete-head" or "incomplete-other-path" or "denied" or "error" => (0, 0),
                "token500" or "token503" or "token403" or "token401" or "token429" or
                "code" or "token502" or "token-blocked" or "token-timeout" or "invalid_request" or "invalid_scope" or "invalid_client" or "unknown-error" or
                    "missing-error" or "malformed-error" or "exchange-body" or "exchange-reset" or "exchange-written" => (1, 0),
                "recover-connect" or "recover-tls" => (2, 1),
                "recover-me" or "transport" or "reset" or "overseas" or "me407" or "me502" or "me503" or "me504" => (1, 2),
                _ => (1, 1)
            };
            Check((handler.Exchanges, handler.Identities) == expectedCounts, "Unexpected exchange or identity count.");
            Check((handler.Registers, handler.StatusChecks) == (scenario switch
                { "recover-device" => (2, 1), "device-blocked" => (1, 0), _ => (0, 0) }),
                "Unexpected device request count.");
            string[] retrySteps = expectedCounts switch
            {
                (2, 1) => ["token-exchange"],
                (1, 2) => ["me-request"],
                _ when scenario == "recover-device" => ["device-register"],
                _ => []
            };
            var retries = File.ReadLines(Path.Combine(directory.FullName, "scm-auth-diagnostics.log"))
                .Where(line => line.Contains("-retry outcome=", StringComparison.Ordinal))
                .Select(line => line[line.IndexOf("step=", StringComparison.Ordinal)..]);
            Check(retries.SequenceEqual(retrySteps.Select(step => $"step={step}-retry outcome=started")),
                "Unexpected retry diagnostics.");
        }
        finally { directory.Delete(recursive: true); }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class BrokenExchangeBody : HttpContent
    {
        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context) =>
            Task.FromException(new HttpRequestException("Synthetic response interruption.",
                new SocketException((int)SocketError.ConnectionRefused)));
        protected override bool TryComputeLength(out long length) { length = 0; return false; }
    }

    private sealed class CallbackHandler(string scenario, ScmOAuthOptions options) : HttpMessageHandler
    {
        internal int Exchanges, Identities, Registers, StatusChecks;
        internal readonly IOException StatusFailure = new("Synthetic status interruption.");

        private static async Task<HttpResponseMessage> FailAfterWrite(HttpRequestMessage request, CancellationToken token)
        {
            await request.Content!.CopyToAsync(Stream.Null, token);
            throw new HttpRequestException("Synthetic transport failure after write.", new AuthenticationException());
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri!.AbsolutePath.EndsWith("/identity-link", StringComparison.Ordinal))
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            if (request.RequestUri == options.TokenEndpoint && ++Exchanges == 1)
            {
                if (scenario == "token-blocked") return Html(HttpStatusCode.OK);
                if (scenario == "token-timeout") throw new TaskCanceledException("Synthetic deadline.");
                if (scenario is "token500" or "token503" or "token403" or "token401" or "token429")
                    return Task.FromResult(new HttpResponseMessage((HttpStatusCode)int.Parse(scenario[5..]))
                        { Content = new StringContent("{}") });
                if (scenario == "recover-connect" || scenario == "exchange-reset")
                    throw new HttpRequestException("Synthetic socket failure.", new SocketException((int)
                        (scenario == "recover-connect" ? SocketError.ConnectionRefused : SocketError.ConnectionReset)));
                if (scenario == "recover-tls")
                    throw new HttpRequestException(HttpRequestError.SecureConnectionError, "Synthetic handshake failure.",
                        new AuthenticationException());
                if (scenario == "exchange-body")
                    return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new BrokenExchangeBody() });
                if (scenario == "exchange-written") return FailAfterWrite(request, token);
            }
            if (request.RequestUri == options.TokenEndpoint && scenario is "invalid_request" or "invalid_scope" or "invalid_client" or "unknown-error" or "missing-error" or "malformed-error")
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadRequest)
                {
                    Content = new StringContent(scenario switch
                    {
                        "missing-error" => "{}",
                        "malformed-error" => "not-json",
                        _ => "{\"error\":\"" + scenario + "\",\"error_description\":\"fixture explanation\"}"
                    })
                });
            if (request.RequestUri == options.TokenEndpoint)
                return Task.FromResult(new HttpResponseMessage(scenario == "token502" ? HttpStatusCode.BadGateway :
                    scenario == "code" ? HttpStatusCode.BadRequest : HttpStatusCode.OK)
                {
                    Content = new StringContent(scenario == "code" ? "{\"error\":\"invalid_grant\"}" : scenario == "token502" ? "{}" :
                        "{\"access_token\":\"fixture-only\",\"refresh_token\":\"fixture-only\",\"expires_in\":3600,\"token_type\":\"Bearer\",\"scope\":\"openid\"}")
                });
            if (scenario == "device-blocked" && request.RequestUri == options.DeviceRegisterEndpoint)
            {
                Registers++;
                return Html(HttpStatusCode.Forbidden);
            }
            if (scenario == "recover-device" && request.RequestUri == options.DeviceRegisterEndpoint)
                return Task.FromResult(new HttpResponseMessage(++Registers == 1 ? HttpStatusCode.ServiceUnavailable : HttpStatusCode.OK)
                    { Content = new StringContent("""{"trusted":true}""") });
            if (scenario == "recover-device" && request.RequestUri == options.DeviceStatusEndpoint)
            {
                if (++StatusChecks == 1) throw StatusFailure;
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""{"trusted":true}""") });
            }
            Check(request.RequestUri == options.MeEndpoint, "Unexpected mock request.");
            Identities++;
            if (scenario == "reset")
                throw new HttpRequestException("Synthetic reset.", new SocketException((int)SocketError.ConnectionReset));
            if (scenario == "dns")
                throw new HttpRequestException(HttpRequestError.NameResolutionError, "Synthetic DNS failure.",
                    new SocketException((int)SocketError.HostNotFound));
            if (scenario == "no-data") throw new SocketException((int)SocketError.NoData);
            if (scenario == "socket-timeout") throw new SocketException((int)SocketError.TimedOut);
            if (scenario == "wrapped-timeout") throw new HttpRequestException("Synthetic timeout.", new TimeoutException());
            if (scenario == "blocked") return Html(HttpStatusCode.OK);
            if (scenario == "challenge")
            {
                var response = new HttpResponseMessage(HttpStatusCode.Forbidden);
                response.Headers.TryAddWithoutValidation("cf-mitigated", "challenge");
                return Task.FromResult(response);
            }
            if (scenario == "recover-me" && Identities == 1) throw new HttpRequestException("Synthetic transport failure.");
            if (scenario == "device-blocked" || scenario.StartsWith("recover-", StringComparison.Ordinal))
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                    { Content = new StringContent("""{"subject":"fixture","capabilities":[]}""") });
            if (scenario == "me-timeout") throw new TimeoutException("Synthetic request deadline.");
            if (scenario == "timeout") throw new OperationCanceledException("Synthetic request deadline.");
            if (scenario.StartsWith("me", StringComparison.Ordinal))
                return Task.FromResult(new HttpResponseMessage((HttpStatusCode)int.Parse(scenario[2..]))
                    { Content = new StringContent(scenario == "me200" ? "not-json" : "{}") });
            throw new HttpRequestException("Synthetic interrupted transport.");
        }

        private static Task<HttpResponseMessage> Html(HttpStatusCode status) =>
            Task.FromResult(new HttpResponseMessage(status)
                { Content = new StringContent("<html></html>", System.Text.Encoding.UTF8, "text/html") });
    }

    private sealed class EmptyMigrationStore : ILegacyMigrationCredentialStore
    {
        public LegacyMigrationCredential? Load() => null;
        public void Save(LegacyMigrationCredential credential) => throw new InvalidOperationException("Unexpected save.");
        public void Delete() => throw new InvalidOperationException("Unexpected delete.");
    }
    private sealed class CountingVault : ITokenVault
    {
        internal int Saves;
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string accountKey) => null;
        public void SaveRefreshToken(string accountKey, string refreshToken) => Saves++;
        public void DeleteRefreshToken(string accountKey) { }
    }
}
