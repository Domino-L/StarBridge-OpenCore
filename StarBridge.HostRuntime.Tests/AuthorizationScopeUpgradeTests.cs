using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static class AuthorizationScopeUpgradeTests
{
    private static readonly Uri Origin = new("https://authorization-upgrade.invalid");
    private static readonly ScmOAuthOptions Options = new(
        "fixture", new(Origin, "/authorize"), new(Origin, "/token"), new(Origin, "/me"),
        "fixture-client", "fixture-resource", "openid profile.read profile.write offline_access identity.link", "/callback");

    internal static Task BrowserFallbackWaitsAndClears() => BrowserFallbackWaitsAndClearsCore();

    internal static async Task BrowserFallbackListenerExceptions()
    {
        // Exercise both the OAuth notification guard and dispatcher fan-out.
        foreach (var atHost in new[] { true, false })
            foreach (var onPublish in new[] { true, false })
                await BrowserFallbackWaitsAndClearsCore(atHost, onPublish);
    }

    private static async Task BrowserFallbackWaitsAndClearsCore(bool? atHost = null, bool onPublish = false)
    {
        var directory = Directory.CreateTempSubdirectory("sb-browser-fallback-");
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            using var transport = new Transport();
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new Vault(), Options,
                authorizationBrowser: _ => throw new System.ComponentModel.Win32Exception("No browser association"));
            using var host = CreateHost(oauth, directory.FullName);
            using var dispatcher = new AccountBridgeDispatcher(host);
            void ThrowListener(string? url)
            {
                if ((url is not null) == onPublish)
                    throw new InvalidOperationException("Fixture listener failed");
            }
            if (atHost == true)
                host.LoginBrowserFallbackChanged += (_, _, url) => ThrowListener(url);
            if (atHost == false)
                dispatcher.EventReady += frame => {
                    if (frame.Name == "account.loginBrowserFallback")
                        ThrowListener(frame.Payload.TryGetProperty("authorizationUrl", out var url) ? url.GetString() : null);
                };
            var links = new List<string?>();
            var attempts = new List<string?>();
            var published = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
            dispatcher.EventReady += frame => {
                if (frame.Name != "account.loginBrowserFallback") return;
                // Cleared optional fields are omitted by bridge serialization.
                var url = frame.Payload.TryGetProperty("authorizationUrl", out var value) ? value.GetString() : null;
                links.Add(url);
                attempts.Add(frame.Payload.GetProperty("attemptId").GetString());
                if (url is not null) published.TrySetResult(new Uri(url));
            };
            var attemptId = Guid.NewGuid().ToString("N");
            Task<AccountBridgeDispatchResult> Login() => dispatcher.DispatchAsync(BridgeEnvelope.Request(
                "account.login", attemptId, host.Generation, new { schemaVersion = 1 }));
            var login = Login();
            await Task.WhenAny(login, published.Task).WaitAsync(TimeSpan.FromSeconds(5));
            Check(published.Task.IsCompletedSuccessfully && !login.IsCompleted,
                "Browser failure must publish a link while login still waits");
            var authorization = await published.Task;
            Check(links.Count == 1 && transport.Requests == 0, "Publish URL once before callback; no remote requests yet");
            await CompleteLoopbackAsync(authorization);
            var result = await login.WaitAsync(TimeSpan.FromSeconds(5));
            Check(result.Response.Status == "ok", $"Manual browser callback must finish login: {result.Response.Error?.Code} {result.Response.Error?.Message}");
            Check(links.Count == 2 && links[^1] is null, "Success must clear link");
            Check(attempts.SequenceEqual(new[] { attemptId, attemptId }), "Publish and clear must carry login request id");

            links.Clear();
            attempts.Clear();
            attemptId = Guid.NewGuid().ToString("N");
            published = new(TaskCreationOptions.RunContinuationsAsynchronously);
            var cancelled = Login();
            await Task.WhenAny(cancelled, published.Task).WaitAsync(TimeSpan.FromSeconds(5));
            Check(published.Task.IsCompletedSuccessfully && !cancelled.IsCompleted, "Second attempt must wait");
            await host.CancelLoginAsync();
            var cancellation = await cancelled.WaitAsync(TimeSpan.FromSeconds(5));
            Check(cancellation.Response.Error?.Code == "account.login_cancelled", "Cancellation must end waiting");
            Check(links.Count == 2 && links[^1] is null, "Cancellation must clear link once");
            Check(attempts.SequenceEqual(new[] { attemptId, attemptId }), "Cancelled attempt must keep its request id");
            var diagnostics = File.ReadAllText(Path.Combine(directory.FullName, "scm-auth-diagnostics.log"));
            Check(!diagnostics.Contains(authorization.Query, StringComparison.Ordinal), "Never log authorize query");
            if (atHost is not null)
            {
                var failures = diagnostics.Split('\n').Where(line => line.Contains("step=browser-fallback-notify ")).ToArray();
                Check(failures.Length == 2 && failures.All(line => line.TrimEnd().EndsWith("outcome=subscriber-failed")),
                    "Each throwing notification logs only a fixed reason");
                Check(!diagnostics.Contains("Fixture listener failed"), "Never log subscriber exception details");
            }
        }
        finally { directory.Delete(recursive: true); }
    }

    internal static async Task RestoreRefreshAndLogin()
    {
        var directory = Directory.CreateTempSubdirectory("sb-scope-upgrade-");
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            using var transport = new Transport();
            var vault = new Vault();
            vault.SaveRefreshToken("fixture:offline-fixture", "fixture-refresh");
            var (clock, advance) = AccountSessionRestoreTests.ManualClock();
            Task? callback = null;
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), vault, Options,
                authorizationBrowser: authorization => callback = CompleteLoopbackAsync(authorization))
                { SessionClock = clock };
            using var host = CreateHost(oauth, directory.FullName);
            using var dispatcher = new AccountBridgeDispatcher(host);

            async Task<JsonElement> State(string name)
            {
                var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                    name, Guid.NewGuid().ToString("N"), host.Generation, new { schemaVersion = 1 }));
                Check(result.Response.Error is null, "Expected successful account response");
                return result.Response.Payload;
            }

            AssertUpgrade(await State("account.getCurrent"), required: true);
            Check(transport.Rotations == 1 && transport.IdentityReads == 1, "Cold restore did not reload identity");
            var installed = (await oauth.TryRestoreSessionAsync(default))!;
            var generation = host.Generation;
            var invalidations = new List<BridgeEnvelope>();
            dispatcher.EventReady += invalidations.Add;

            // The rotation and its identity reload run without moving the account generation.
            transport.HasWriteScope = true;
            advance(TimeSpan.FromHours(2));
            var refreshed = await oauth.RefreshIdentityAsync(installed, default);
            Check(transport.Rotations == 2 && host.Generation == generation, "Refresh changed account generation");
            Check(invalidations.Any(e => e.Name == "account.authorizationUpgradeChanged" &&
                e.SessionGeneration == generation), "Missing refresh notification");
            AssertUpgrade(await State("account.getCurrent"), required: false);

            transport.HasWriteScope = false;
            advance(TimeSpan.FromHours(2));
            await oauth.RefreshIdentityAsync(refreshed, default);
            Check(transport.Rotations == 3 && host.Generation == generation, "Expected a second in-session rotation");
            AssertUpgrade(await State("account.getCurrent"), required: true);

            AssertUpgrade(await State("account.login"), required: true);
            await (callback ?? throw new InvalidOperationException("Login callback missing")).WaitAsync(TimeSpan.FromSeconds(5));
            transport.HasWriteScope = true;
            AssertUpgrade(await State("account.login"), required: false);
            await (callback ?? throw new InvalidOperationException("Login callback missing")).WaitAsync(TimeSpan.FromSeconds(5));
            Check(transport.Logins == 2, "Fixture did not exercise both sign-ins");

            var entries = File.ReadLines(Path.Combine(directory.FullName, "scm-auth-diagnostics.log"))
                .Where(line => line.Contains("step=scope-check ", StringComparison.Ordinal))
                .Select(line => line[(line.IndexOf("step=scope-check ", StringComparison.Ordinal))..])
                .ToArray();
            Check(entries.Count(line => line == "step=scope-check outcome=missing missingCount=1") >= 3 &&
                entries.Count(line => line == "step=scope-check outcome=complete missingCount=0") >= 2 &&
                entries.All(line => line is "step=scope-check outcome=missing missingCount=1" or
                    "step=scope-check outcome=complete missingCount=0"),
                "Scope diagnostics must contain only the outcome and count");
        }
        finally { directory.Delete(recursive: true); }
    }

    internal static async Task PageWriteMissingScopeDoesNotSendHttp()
    {
        var directory = Directory.CreateTempSubdirectory("sb-page-scope-");
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            using var transport = new Transport();
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new Vault(), Options);
            using var host = CreateHost(oauth, directory.FullName, new(
                "fixture", "offline-fixture", "Fixture", "fixture-access", DateTimeOffset.MaxValue, ["profile.read"]));
            using var dispatcher = new AccountBridgeDispatcher(host);
            var owner = host.CurrentContext!;
            var content = JsonSerializer.SerializeToNode(PersonalProfileContentContract.Empty with
                { Introduction = "Fixture edit" }, new JsonSerializerOptions(JsonSerializerDefaults.Web))!.AsObject();
            content.Remove("presenceIntent");
            var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                "personalProfile.updatePresentation", "fixture-page-edit", host.Generation,
                new { schemaVersion = 1, expectedRevision = 7, sourceVersion = new string('a', 64),
                    editedGroups = new[] { "introduction" }, avatarStyle = 0, wallpaperId = "none", content }, owner));
            Check(result.Response.Error?.Code == AccountBridgeStableErrors.PersonalProfileWriteScopeMissing &&
                transport.Requests == 0 && host.CurrentContext == owner, "Missing scope must preserve the account and send no HTTP");
            var log = File.ReadAllLines(Path.Combine(directory.FullName, "scm-auth-diagnostics.log"));
            Check(log.Count(line => line.EndsWith(" step=profile-write outcome=scope-missing", StringComparison.Ordinal)) == 1,
                "Missing scope diagnostic was not recorded exactly once");

            await host.LogoutAsync(owner, default);
            try
            {
                await host.UpdatePagePresentationAsync(owner, new(7, new string('a', 64), ["introduction"],
                    0, "none", PersonalProfileContentContract.Empty with { Introduction = "Fixture edit" }), default);
                throw new InvalidOperationException("Retired session accepted a profile edit");
            }
            catch (AccountBridgeHostException error)
            {
                Check(error.Code == AccountBridgeStableErrors.ReauthorizationRequired,
                    "Retired session must still require reauthorization");
            }
        }
        finally { directory.Delete(recursive: true); }
    }

    private static ScmAccountBridgeHost CreateHost(OAuthPkceClient oauth, string root, ScmOAuthSession? initial = null) =>
        new(oauth, new ScmProfileCacheStore(Path.Combine(root, "profile")), "fixture", () => null,
            initialSession: initial, deferBusinessStartup: true);

    private static void AssertUpgrade(JsonElement payload, bool required)
    {
        Check(payload.GetProperty("state").GetString() == "signedIn", "Scope check must keep the account signed in");
        Check(payload.TryGetProperty("authorizationUpgrade", out var upgrade) == required, "Unexpected upgrade field");
        Check(!payload.TryGetProperty("avatarUrl", out _) && !payload.TryGetProperty("maskedAccount", out _),
            "Unchanged optional fields must still be omitted");
        if (required)
            Check(upgrade.GetProperty("required").GetBoolean() &&
                upgrade.GetProperty("missing").EnumerateArray().Select(scope => scope.GetString()).SequenceEqual(["profile.write"]) &&
                upgrade.EnumerateObject().Count() == 2, "Unexpected scope diagnostic payload");
    }

    private static async Task CompleteLoopbackAsync(Uri authorization)
    {
        var query = authorization.Query.TrimStart('?').Split('&').Select(item => item.Split('=', 2))
            .ToDictionary(pair => pair[0], pair => Uri.UnescapeDataString(pair[1]));
        var callback = new Uri(query["redirect_uri"] + "?code=fixture-code&state=" + Uri.EscapeDataString(query["state"]));
        Check(callback.IsLoopback, "Fixture browser may only call its local PKCE listener");
        using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false });
        using var response = await http.GetAsync(callback);
        response.EnsureSuccessStatusCode();
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Transport : HttpMessageHandler
    {
        internal bool HasWriteScope;
        internal int Requests;
        internal int IdentityReads;
        internal int Rotations;
        internal int Logins;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Requests++;
            if (request.RequestUri == Options.TokenEndpoint)
            {
                var form = await request.Content!.ReadAsStringAsync(token);
                if (form.Contains("grant_type=refresh_token", StringComparison.Ordinal)) Rotations++;
                else if (form.Contains("grant_type=authorization_code", StringComparison.Ordinal)) Logins++;
                else throw new InvalidOperationException("Unexpected fixture grant");
                return Json(new { access_token = "fixture-access", refresh_token = "fixture-refresh",
                    token_type = "Bearer", expires_in = 3600 });
            }
            if (request.RequestUri == Options.MeEndpoint)
            {
                IdentityReads++;
                return Json(new { subject = "offline-fixture", displayName = "Fixture",
                    capabilities = HasWriteScope ? new[] { "profile.read", "profile.write" } : ["profile.read"] });
            }
            throw new InvalidOperationException("Unexpected fixture HTTP");
        }

        private static HttpResponseMessage Json(object payload) => new(HttpStatusCode.OK) { Content = JsonContent.Create(payload) };
    }

    private sealed class Vault : ITokenVault
    {
        private string? _owner;
        private string? _value;
        public string? LoadActiveAccountKey() => _owner;
        public string? LoadRefreshToken(string accountKey) => accountKey == _owner ? _value : null;

        public void SaveRefreshToken(string accountKey, string refreshToken)
        {
            _owner = accountKey;
            _value = refreshToken;
        }

        public void DeleteRefreshToken(string accountKey)
        {
            if (accountKey == _owner) { _owner = null; _value = null; }
        }
    }
}
