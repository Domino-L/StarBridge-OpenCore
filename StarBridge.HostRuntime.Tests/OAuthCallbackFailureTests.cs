using System.Net;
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

    private static async Task Run(string scenario, bool hostMapping = false)
    {
        var directory = Directory.CreateTempSubdirectory("sb-oauth-callback-");
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            using var handler = new RejectExchange();
            var opened = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
            var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new EmptyVault(), Options,
                authorizationBrowser: uri => opened.SetResult(uri))
            {
                SignInTimeout = TimeSpan.FromSeconds(2)
            };
            using var host = new ScmAccountBridgeHost(oauth,
                new ScmProfileCacheStore(Path.Combine(directory.FullName, "profile")), "fixture", () => null,
                deferBusinessStartup: true);
            using var caller = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            Task login = hostMapping ? host.LoginAsync(caller.Token) : oauth.SignInAsync(caller.Token);
            var authorization = await opened.Task.WaitAsync(TimeSpan.FromSeconds(5));
            if (scenario != "empty")
            {
                var query = authorization.Query.TrimStart('?').Split('&').Select(item => item.Split('=', 2))
                    .ToDictionary(pair => pair[0], pair => Uri.UnescapeDataString(pair[1]));
                var result = scenario switch
                {
                    "code" => "&code=fixture-code",
                    "error" => "&error=server_error",
                    "denied" => "&error=access_denied",
                    _ => ""
                };
                var callback = new Uri(query["redirect_uri"] + "?state=" + Uri.EscapeDataString(query["state"]) + result);
                Check(callback.IsLoopback, "Only loopback HTTP is permitted.");
                using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false });
                using var response = await http.GetAsync(callback, caller.Token);
                Check(response.IsSuccessStatusCode, "Missing callback response.");
            }
            if (scenario == "cancel") caller.Cancel();
            try
            {
                await login.WaitAsync(TimeSpan.FromSeconds(5));
                throw new InvalidOperationException("Expected authorization failure.");
            }
            catch (AccountBridgeHostException error) when (hostMapping)
            {
                var expected = scenario switch
                {
                    "code" => AccountBridgeStableErrors.AuthorizationExpired,
                    "denied" => AccountBridgeStableErrors.LoginCancelled,
                    _ => AccountBridgeStableErrors.AuthorizationIncomplete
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
            Check(handler.Requests == (scenario == "code" ? 1 : 0), "Unexpected HTTP exchange.");
        }
        finally { directory.Delete(recursive: true); }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class RejectExchange : HttpMessageHandler
    {
        internal int Requests;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri == Options.TokenEndpoint, "Unexpected mock request.");
            Requests++;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadRequest)
            {
                Content = new StringContent("{}")
            });
        }
    }

    private sealed class EmptyVault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string accountKey) => null;
        public void SaveRefreshToken(string accountKey, string refreshToken) =>
            throw new InvalidOperationException("Failed authorization must not store credentials.");
        public void DeleteRefreshToken(string accountKey) { }
    }
}
