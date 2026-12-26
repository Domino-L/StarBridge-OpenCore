using System.Net;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static class ScmRegionFallbackTests
{
    internal static Task Verify() => Verify(false);
    internal static Task OldRegionFileIgnoredAcrossStarts() => Verify(true);
    private static readonly Uri Region = new("https://scms.flowcld.com/app-api/region");
    private static readonly Uri Domestic = new("https://flowcld.xyz/");
    private static ScmEnvironmentSettings Settings => new("production", true, true, Region,
        new("https://scm.flowcld.com/"), new("https://scm.flowcld.com/"),
        new("https://resource.example.invalid/"), new("https://relay.example.invalid/"),
        new HashSet<string> { "flowcld.xyz" }, TimeSpan.FromSeconds(2), new("https://ws.example.invalid/"));

    internal static Task CnUsesDomestic() => CheckStartup("cn", "region-api");
    internal static Task NonCnUsesEnvironment() => CheckStartup("overseas", "environment", switchOnFailure: true);
    internal static Task DomesticFallbackLoginFailure() => CheckStartup("transport", "fallback-domestic", "transport", switchOnFailure: true);

    internal static async Task DiscoveryFailureUsesDomestic()
    {
        foreach (var (scenario, category) in new[]
        {
            ("transport", "transport"), ("timeout", "timeout"), ("forbidden", "http"),
            ("redirect", "http"), ("server-error", "http"), ("invalid-json", "invalid-json"),
            ("bad-code", "invalid-json"), ("business-error", "invalid-json"), ("untrusted", "untrusted-host")
        })
            await CheckStartup(scenario, "fallback-domestic", category);
    }

    internal static async Task DomesticWebSocketBase()
    {
        foreach (var host in new[] { "FLOWCLD.XYZ.", "WS.FLOWCLD.XYZ.", "ws.flowcld.xyz", "flowcld.xyz" })
            Check(ScmEnvironmentSettings.NormalizeWebSocketBase(new($"https://{host}:444/old/")) == Domestic,
                "domestic sockets always use the canonical root");
        var other = new Uri("https://other.flowcld.xyz:444/custom/");
        Check(ScmEnvironmentSettings.NormalizeWebSocketBase(other) == other, "unrelated WS base preserved");

        var root = Directory.CreateTempSubdirectory("sb-manual-route-").FullName;
        try
        {
            using var handler = new Fixture("never");
            using var http = new HttpClient(handler);
            var lines = new List<string>();
            var router = new ScmRegionRouter(http, lines.Add);
            foreach (var mode in new[] { "domestic", "overseas" })
            {
                new ScmRouteState(Path.Combine(root, "scm-route-state.json")).SaveMode(mode);
                var config = await ScmRuntimeConfiguration.ResolveAsync(Settings, root, router.ResolveAsync, default, lines.Add);
                var route = config.RouteState.Resolved.Route;
                Check(route.Source == "user-" + mode && !config.RouteState.AutomaticLoginRouting &&
                    !config.RouteState.LoginNetworkFailed(), "manual route stays fixed");
                CheckEndpoints(route, mode == "domestic");
                Check(handler.Calls == 0 && config.RouteState.Inspect().Active == mode, "manual startup is local");
                CheckDiagnostic(lines.Single(), route, null);
                lines.Clear();
            }
        }
        finally { Directory.Delete(root, true); }
    }

    private static async Task CheckStartup(string scenario, string source, string? failure = null, bool switchOnFailure = false)
    {
        var root = Directory.CreateTempSubdirectory("sb-single-region-").FullName;
        try
        {
            var settings = scenario switch
            {
                "untrusted" => Settings with { TrustedRegionHosts = new HashSet<string>() },
                "timeout" => Settings with { RegionRequestTimeout = TimeSpan.FromMilliseconds(40) },
                _ => Settings
            };
            using var handler = new Fixture(scenario);
            using var http = new HttpClient(handler);
            var lines = new List<string>();
            var now = DateTimeOffset.UnixEpoch;
            var router = new ScmRegionRouter(http, lines.Add, () => now);
            Task<ScmRuntimeConfiguration> StartHere() =>
                ScmRuntimeConfiguration.ResolveAsync(settings, root, router.ResolveAsync, default, lines.Add);
            var config = await StartHere();
            var state = config.RouteState;
            var route = state.Resolved.Route;
            var domestic = source != "environment";
            Check(handler.Calls == 1 && route.Source == source && route.ResolvedAt == now, scenario + " single classifier");
            CheckEndpoints(route, domestic);
            Check(route.IsCN == domestic && state.Classification == (failure is null ? domestic : (bool?)null),
                "only a classifier answer supplies region information");
            CheckDiagnostic(lines.Single(), route, failure);
            using var runtime = new AccountBridgeRuntime(new EnvironmentLockedAccountBridgeHost("production")) { RouteState = state };
            var read = await runtime.DispatchAsync(BridgeEnvelope.Request("account.scmRouteRead", "route", runtime.Generation, new { schemaVersion = 1 }));
            var payload = read.Response.Payload;
            Check(payload.EnumerateObject().Count() == 4 && payload.GetProperty("mode").GetString() == "auto" &&
                payload.GetProperty("active").GetString() == (domestic ? "domestic" : "overseas") &&
                payload.GetProperty("reason").ValueKind == JsonValueKind.Null && !payload.GetProperty("restartRequired").GetBoolean(),
                "legacy route projection");
            if (!switchOnFailure) return;
            Check(state.AutomaticLoginRouting && !state.IsForcedDomestic && state.LoginNetworkFailed(), "automatic login failure");
            using var marker = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(root, "scm-route-state.json")));
            Check(marker.RootElement.GetProperty(domestic ? "domesticLoginFailedAt" : "overseasLoginFailedAt")
                .TryGetDateTimeOffset(out _), "login failure marker");
            lines.Clear();
            var next = await StartHere();
            var switched = next.RouteState.Resolved.Route;
            Check(switched.Source == (domestic ? "fallback-login" : "fallback-login-domestic") &&
                handler.Calls == 1 && !next.RouteState.LoginNetworkFailed(), "switch once without another request");
            CheckEndpoints(switched, !domestic);
            CheckDiagnostic(lines.Single(), switched, null);
        }
        finally { Directory.Delete(root, true); }
    }

    private static void CheckEndpoints(ScmRegionRoute route, bool domestic)
    {
        Check(route.ApiBaseUri == (domestic ? Domestic : Settings.ApiBaseUri) &&
            route.ResourceBaseUri == (domestic ? Domestic : Settings.ResourceBaseUri) &&
            route.EffectiveWebSocketBaseUri == (domestic ? Domestic : Settings.EffectiveWebSocketBaseUri),
            route.Source + " API, resource and WS roots");
    }

    private static void CheckDiagnostic(string line, ScmRegionRoute route, string? failure)
    {
        var rule = route.Source is "environment" or "fallback-domestic" ? "not-mainland" : route.Source;
        var expected = $"source={route.Source} rule={rule} apiHost={route.ApiBaseUri.Host} resourceHost={route.ResourceBaseUri.Host} wsHost={route.EffectiveWebSocketBaseUri.Host}";
        if (route.Source == "region-api") expected += " isCN=true";
        if (failure is not null) expected += $" failure={failure}";
        expected += $" {route.NetworkPath.Fields}";
        Check(line == expected, route.Source + " single diagnostic without response data or redirect target");
    }

    private static async Task Verify(bool oldFiles)
    {
        var names = new[] { "STARBRIDGE_ENVIRONMENT", "STARBRIDGE_SCM_REGION_DISCOVERY_ENABLED",
            "STARBRIDGE_SCM_REGION_API_URL", "STARBRIDGE_SCM_WEB_BASE_URL", "STARBRIDGE_SCM_API_BASE_URL",
            "STARBRIDGE_SCM_RESOURCE_BASE_URL", "STARBRIDGE_RELAY_BASE_URL", "STARBRIDGE_SCM_TRUSTED_REGION_HOSTS",
            "STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED", "STARBRIDGE_SCM_REGION_TIMEOUT_MS",
            "STARBRIDGE_SCM_WS_BASE_URL" };
        var previous = names.ToDictionary(name => name, Environment.GetEnvironmentVariable);
        var root = Directory.CreateTempSubdirectory("sb-region-offline-").FullName;
        try
        {
            foreach (var name in names) Environment.SetEnvironmentVariable(name, null);
            var settings = ScmEnvironmentSettings.Load();
            Check(settings.RegionDiscoveryEnabled, "production discovery defaults on");
            Check(!settings.HasExplicitWebBaseOverride, "default web root is not explicit");
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_WEB_BASE_URL", "https://scm.flowcld.com/");
            var explicitWeb = ScmEnvironmentSettings.Load();
            Check(explicitWeb.HasExplicitWebBaseOverride, "explicit default-valued web root remains explicit");
            Check(!explicitWeb.HasExplicitRouteOverride, "web override does not change API routing");
            var domesticWebRoute = new ScmRegionRoute(new Uri("https://flowcld.xyz/"),
                new Uri("https://flowcld.xyz/"), "region-api", DateTimeOffset.UnixEpoch);
            Check(RelayTestOptions.From(explicitWeb, domesticWebRoute).AuthorizeEndpoint ==
                new Uri("https://scm.flowcld.com/oauth/authorize"), "explicit web root wins");
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_WEB_BASE_URL", null);
            Check(settings.RegionApiUri == new Uri("https://scms.flowcld.com/app-api/region") &&
                typeof(ScmEnvironmentSettings).GetProperties().Single(p => p.PropertyType == typeof(Uri) &&
                    p.Name.StartsWith("Region", StringComparison.Ordinal)).Name == nameof(settings.RegionApiUri), "only one classifier");
            using var transport = ScmRuntimeConfiguration.CreateRegionHttpHandler();
            Check(!transport.UseCookies && !transport.AllowAutoRedirect, "anonymous nonredirecting transport");
            using var noCalls = new Fixture("forbidden");
            using var disabledHttp = new HttpClient(noCalls);
            var baseline = await new ScmRegionRouter(disabledHttp, _ => { })
                .ResolveAsync(settings with { RegionDiscoveryEnabled = false }, default);
            Check(noCalls.Calls == 0, "explicit false sends no requests");
            Check(baseline.ApiBaseUri.AbsoluteUri == "https://scm.flowcld.com/" &&
                baseline.ResourceBaseUri.AbsoluteUri == "https://scm.flowcld.com/" &&
                baseline.EffectiveWebSocketBaseUri.AbsoluteUri == "https://scm.flowcld.com/", "production API, resource and WebSocket defaults");
            if (oldFiles) { await IgnoreOldFiles(settings, root); return; }
            foreach (var scenario in new[] { "overseas", "missing-cn", "null-cn" })
            {
                using var handler = new Fixture(scenario);
                using var http = new HttpClient(handler);
                var router = new ScmRegionRouter(http, _ => { });
                var route = await router.ResolveAsync(settings, default);
                Check(handler.Calls == 1 && route.Source == "environment" && route.IsCN == (scenario == "overseas" ? false : (bool?)null),
                    "ignored response hosts never override configured endpoints");
                Check(route.ApiBaseUri == baseline.ApiBaseUri && route.ResourceBaseUri == baseline.ResourceBaseUri &&
                    route.EffectiveWebSocketBaseUri == baseline.EffectiveWebSocketBaseUri, "overseas environment preserved");
            }
            foreach (var kind in new[] { "disabled", "development", "explicit", "locked" })
            {
                var current = settings with
                {
                    RegionDiscoveryEnabled = kind != "disabled", EnvironmentName = kind == "development" ? "development" : "production",
                    HasExplicitRouteOverride = kind == "explicit", AccountAccessEnabled = kind != "locked"
                };
                var path = Path.Combine(root, "scm-region-cache.json");
                File.WriteAllText(path, "stale");
                var before = File.ReadAllBytes(path);
                using (var held = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                {
                    Check((await Start(current, root, new(disabledHttp, _ => { }))).RouteState!.Classification is null, kind);
                }
                Check(noCalls.Calls == 0 && before.SequenceEqual(File.ReadAllBytes(path)), kind + " bypasses cache and HTTP");
            }
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_API_BASE_URL", "https://api.example.invalid/");
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_RESOURCE_BASE_URL", "https://resource.example.invalid/");
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_WS_BASE_URL", "wss://ws.example.invalid/");
            var explicitSettings = ScmEnvironmentSettings.Load();
            var explicitRoute = await new ScmRegionRouter(disabledHttp, _ => { })
                .ResolveAsync(explicitSettings, default);
            Check(explicitRoute.ApiBaseUri == explicitSettings.ApiBaseUri && explicitRoute.ResourceBaseUri == explicitSettings.ResourceBaseUri &&
                explicitRoute.EffectiveWebSocketBaseUri == explicitSettings.EffectiveWebSocketBaseUri && noCalls.Calls == 0, "loaded explicit addresses win");
            foreach (var name in names) Environment.SetEnvironmentVariable(name, null);
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_REGION_DISCOVERY_ENABLED", "false");
            Check(!ScmEnvironmentSettings.Load().RegionDiscoveryEnabled, "explicit false respected");
            Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "development");
            Environment.SetEnvironmentVariable("STARBRIDGE_SCM_REGION_DISCOVERY_ENABLED", null);
            var development = ScmEnvironmentSettings.Load();
            Check(!development.RegionDiscoveryEnabled && development.ApiBaseUri.IsLoopback, "development defaults unchanged");
            Check(development.RegionApiUri is null, "development has no classifier");
            Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "local");
            Check(ScmEnvironmentSettings.Load().RegionApiUri is null, "local has no classifier");
            Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", null);
            using var cancellation = new CancellationTokenSource();
            using var pending = new Fixture("timeout");
            using var pendingHttp = new HttpClient(pending);
            var diagnostics = new List<string>();
            var resolution = new ScmRegionRouter(pendingHttp, diagnostics.Add).ResolveAsync(settings, cancellation.Token);
            cancellation.Cancel();
            try
            {
                await resolution;
                throw new Exception("Caller cancellation was lost");
            }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
            Check(pending.Calls == 1 && diagnostics.Count == 0, "caller cancellation does not select a fallback");
        }
        finally
        {
            foreach (var (name, value) in previous) Environment.SetEnvironmentVariable(name, value);
            Directory.Delete(root, true);
        }
    }

    private static async Task IgnoreOldFiles(ScmEnvironmentSettings settings, string root)
    {
        var path = Path.Combine(root, "scm-region-cache.json");
        using var handler = new Fixture("transport");
        using var http = new HttpClient(handler);
        var router = new ScmRegionRouter(http, _ => { });
        var starts = 0;
        foreach (var schema in new[] { 2, 3, 4 })
        foreach (var cn in new bool?[] { false, null, true })
        foreach (var age in new[] { 0, 2, 31 })
        {
            var host = cn == true ? Domestic : settings.ApiBaseUri;
            File.WriteAllText(path, JsonSerializer.Serialize(new
            {
                ApiBaseUri = host, ResourceBaseUri = host, WebSocketBaseUri = host,
                ResolvedAt = DateTimeOffset.UtcNow.AddDays(-age), SchemaVersion = schema, IsCN = cn
            }));
            var before = File.ReadAllBytes(path);
            var result = await Start(settings, root, router);
            Check(handler.Calls == ++starts && result.RouteSource == "fallback-domestic" &&
                result.RouteState.Classification is null && before.SequenceEqual(File.ReadAllBytes(path)),
                "each startup ignores old files without modifying them");
        }
        File.WriteAllText(path, "{broken");
        using var overseas = new Fixture("overseas");
        using var overseasHttp = new HttpClient(overseas);
        var fresh = await Start(settings, root, new(overseasHttp, _ => { }));
        Check(fresh.RouteState.Classification == false && overseas.Calls == 1 && File.ReadAllText(path) == "{broken",
            "live classification supersedes stale data");
        File.Delete(path);
        await Start(settings, root, router);
        Check(!File.Exists(path), "no new region cache");
    }

    private static Task<ScmRuntimeConfiguration> Start(ScmEnvironmentSettings settings, string root, ScmRegionRouter router) =>
        ScmRuntimeConfiguration.ResolveAsync(settings, root, router.ResolveAsync, default, _ => { });

    private static void Check(bool condition, string message)
    { if (!condition) throw new InvalidOperationException("Regional fallback: " + message); }

    private sealed class Fixture(string scenario) : HttpMessageHandler
    {
        internal int Calls;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            Check(request.Method == HttpMethod.Get && request.RequestUri == Region &&
                request.Headers.Authorization is null && !request.Headers.Contains("Upgrade"),
                "only an anonymous GET of the scms region endpoint is allowed");
            if (scenario == "transport") throw new HttpRequestException("PrivateCity");
            if (scenario == "timeout") await Task.Delay(Timeout.Infinite, token);
            var body = scenario switch
            {
                "invalid-json" => "<html>PrivateCity</html>",
                "bad-code" => """{"code":"0","data":{"isCN":true}}""",
                "business-error" => """{"code":403,"data":null}""",
                "missing-cn" => """{"apiHost":"untrusted.example.invalid"}""",
                "null-cn" => """{"isCN":null}""",
                "cn" or "untrusted" => """{"code":0,"data":{"isCN":true,"city":"PrivateCity","apiHost":"ignored.example.invalid"}}""",
                _ => """{"isCN":false,"city":"PrivateCity","apiHost":"ignored.example.invalid","wsHost":"ignored.example.invalid"}"""
            };
            var status = scenario switch
            {
                "forbidden" => HttpStatusCode.Forbidden,
                "server-error" => HttpStatusCode.BadGateway,
                "redirect" => HttpStatusCode.Found,
                _ => HttpStatusCode.OK
            };
            var response = new HttpResponseMessage(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
            if (scenario == "redirect") response.Headers.Location = new Uri("https://redirect.example.invalid/target");
            return response;
        }
    }
}
