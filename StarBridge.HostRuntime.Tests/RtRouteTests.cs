using System.Globalization;
using System.Net;
using StarBridge.HostRuntime.Auth;

internal static partial class RtRouteTests
{
    private const string China = "China Standard Time";
    private static readonly Uri Domestic = ScmWebsiteRouting.DomesticRoot;
    private static readonly Uri Overseas = new("https://api.example.invalid/");
    private static readonly ScmEnvironmentSettings Settings = new("production", true, true,
        new("https://region.example.invalid/"), Overseas, Overseas, new("https://resource.example.invalid/"),
        new("https://relay.example.invalid/"), new HashSet<string> { Domestic.Host }, TimeSpan.FromSeconds(2));

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }

    internal static Task DirectHandler()
    {
        using var handler = ScmRuntimeConfiguration.CreateRegionHttpHandler();
        Check(!handler.UseProxy && !handler.AllowAutoRedirect && !handler.UseCookies, "direct discovery");
        return Task.CompletedTask;
    }

    private sealed class Fake(bool domestic, bool overseas, string region) : HttpMessageHandler
    {
        internal int Regions, Local, Remote;
        private readonly TaskCompletionSource both = new(TaskCreationOptions.RunContinuationsAsynchronously);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.Method == HttpMethod.Get, "GET only");
            if (request.RequestUri == Settings.RegionApiUri)
            {
                Interlocked.Increment(ref Regions);
                return new HttpResponseMessage(region == "fail" ? HttpStatusCode.BadGateway : HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"isCN\":" + region + "}")
                };
            }

            var local = request.RequestUri == Domestic;
            Check(local || request.RequestUri == Overseas, "unexpected root");
            if (local) Interlocked.Increment(ref Local);
            else Interlocked.Increment(ref Remote);
            if (Local + Remote == 2) both.TrySetResult();
            await both.Task.WaitAsync(token);
            if (!(local ? domestic : overseas)) throw new HttpRequestException();
            return new HttpResponseMessage(HttpStatusCode.NotFound);
        }
    }

    internal static async Task ManualRoutes()
    {
        var fake = new Fake(true, true, "false");
        using var http = new HttpClient(fake);
        var router = new ScmRegionRouter(http, _ => { }, timeZoneId: () => China,
            homeLocation: () => throw new InvalidOperationException("unexpected home location read"));
        var policy = new ScmRuntimeConfiguration.RoutePolicy(Settings, (current, token, automatic) =>
            router.ResolveAsync(current, token, automatic));
        foreach (var source in new[] { "user-domestic", "user-overseas", "fallback-login", "fallback-login-domestic" })
        {
            var lines = new List<string>();
            var route = await policy.Resolve(source, default, lines.Add);
            var local = source is "user-domestic" or "fallback-login-domestic";
            Check(route.Source == source && route.ApiBaseUri == (local ? Domestic : Overseas) &&
                lines.Single().StartsWith($"source={source} rule={source} ", StringComparison.Ordinal),
                "manual or login fallback");
        }
        var explicitRoute = await router.ResolveAsync(Settings with { HasExplicitRouteOverride = true }, default);
        Check(explicitRoute.Source == "environment" && fake.Regions == 0, "explicit bypass");
        var report = await policy.Resolve(null, default, _ => { }, automatic: false);
        Check(report.IsCN == false && fake.Regions == 1 && fake.Local + fake.Remote == 0, "manual report only");
    }

    internal static async Task TaipeiAndOtherZones()
    {
        var previous = CultureInfo.CurrentUICulture;
        try
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-TW");
            foreach (var zone in new[] { "Taipei Standard Time", "UTC", "Asia/Shanghai" })
                await Verify(true, true, "false", "environment", zone, false, home: "US");
        }
        finally { CultureInfo.CurrentUICulture = previous; }
    }

    internal static async Task NonMainlandHome()
    {
        foreach (var home in new string?[] { "HK", "MO", "TW", null, "" })
        {
            await Verify(true, true, "false", "environment", "UTC", false, home: home);
            await Verify(true, true, "fail", "fallback-domestic", "UTC", false, home: home);
        }
    }

    internal static Task ChinaZoneOnly() => Verify(true, true, "false", "probe-domestic", home: "US");
    internal static Task ChinaHomeOnly() => Verify(true, true, "false", "probe-domestic", "UTC");
    private sealed class Run : IDisposable
    {
        private readonly string root = Path.Combine(Directory.GetCurrentDirectory(), "_route-" + Guid.NewGuid().ToString("N"));
        internal DateTimeOffset Now = DateTimeOffset.UtcNow;
        internal int Regions, Changes;
        internal readonly List<Uri> Probes = [];
        internal bool Reachable = true, Recovered;
        internal string StatePath => Path.Combine(root, "scm-route-state.json");
        private bool starting;
        internal TaskCompletionSource<bool>? Pending;
        internal readonly TaskCompletionSource Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal ScmRouteState State = null!;
        internal async Task Start(string mode = "auto")
        {
            State?.Stop();
            starting = true;
            if (mode != "auto") new ScmRouteState(StatePath).SaveMode(mode);
            var policy = new ScmRuntimeConfiguration.RoutePolicy(Settings, (s, ct, automatic) =>
            {
                Regions++;
                return Task.FromResult(new ScmRegionRoute(Overseas, s.ResourceBaseUri, "environment", Now));
            }, Probe: (uri, ct) =>
            {
                Probes.Add(uri);
                Started.TrySetResult();
                return Pending?.Task ??
                    Task.FromResult(Reachable && (starting || Recovered || uri != State?.Resolved.Route.ApiBaseUri));
            });
            State = ScmRuntimeConfiguration.Start(policy, root, default, _ => { }, () => Now).RouteState;
            State.RuntimeChanged += () => Changes++;
            await State.WaitAsync(default);
            starting = false;
        }
        internal async Task Fail(int count = 3)
        {
            for (var i = 0; i < count; ++i)
            {
                Now = Now.AddSeconds(3);
                await State.RuntimeFailureAsync(State.Capture()!);
            }
        }
        public void Dispose()
        {
            State?.Stop();
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }

    internal static async Task Healthy()
    {
        using var r = new Run();
        await r.Start();
        Check(r.State.Inspect().Active == "overseas" && r.Changes == 0 && r.Probes.Count == 0, "healthy");
    }

    internal static async Task RestartRedetects()
    {
        using var r = new Run();
        await r.Start();
        var old = r.State.Capture()!;
        await r.Fail(2);
        Check(r.Probes.Count == 0, "too early");
        await r.Fail(1);
        Check(r.State.Resolved.Route.Source == "runtime-domestic" && r.Changes == 1 &&
            r.State.Resolved.Options.ResourceServerBaseUri == Domestic && r.State.Inspect().Reason == "runtimeDomestic", "switch");
        for (int i = 0; i < 3; i++) await r.State.RuntimeFailureAsync(old);
        Check(!File.Exists(r.StatePath), "runtime switch must not persist");
        r.State.LoginSucceeded();
        await r.Start();
        Check(!r.State.IsDomestic && r.State.Resolved.Route.Source == "environment" && r.Regions == 2 &&
            r.Probes.SequenceEqual(new[] { Domestic, Overseas }) && !File.Exists(r.StatePath), "fresh startup");
    }

    internal static async Task LegacyPreferenceIgnored()
    {
        using var r = new Run();
        Directory.CreateDirectory(Path.GetDirectoryName(r.StatePath)!);
        var legacy = $$"""{"scmRouteMode":"auto","preferDomestic":true,"preferredAt":"{{r.Now:O}}"}""";
        File.WriteAllText(r.StatePath, legacy);
        await r.Start();
        Check(!r.State.IsDomestic && r.Regions == 1 && r.Probes.Count == 0, "ignore legacy preference");
        await r.Fail();
        Check(r.State.IsDomestic && File.ReadAllText(r.StatePath) == legacy, "leave legacy file untouched");
        r.Now = r.Now.AddMinutes(5);
        await r.Fail();
        Check(!r.State.IsDomestic && File.ReadAllText(r.StatePath) == legacy, "rollback leaves file untouched");
    }

    internal static async Task Cooldown()
    {
        using var r = new Run { Reachable = false };
        await r.Start();
        await r.Fail(9);
        Check(!r.State.IsDomestic && r.Probes.Count == 1 && r.Changes == 0, "cooldown");
        r.Now = r.Now.AddMinutes(5);
        await r.Fail();
        Check(r.Probes.Count == 2, "retry");
    }

    internal static async Task ManualDuringProbe()
    {
        using var r = new Run { Pending = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        await r.Start();
        var attempt = r.Fail();
        await r.Started.Task.WaitAsync(TimeSpan.FromSeconds(2));
        await r.Fail(6);
        r.State.SaveMode("overseas");
        r.Pending.SetResult(true);
        await attempt;
        Check(r.Probes.Count == 1 && r.Changes == 0 && !r.State.IsDomestic, "manual wins in flight");
    }

    internal static async Task RollbackIgnores299Seconds()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail();
        Check(r.State.IsDomestic && r.Probes.Count == 2, "initial domestic switch");
        r.Now = r.Now.AddSeconds(299);
        await r.State.RuntimeFailureAsync(r.State.Capture()!);
        await r.Fail(2); // 302s and 305s: only two eligible failures.
        Check(r.State.IsDomestic && r.Changes == 1 && r.Probes.Count == 2, "299s must not seed rollback");
    }

    internal static async Task RollbackCounts300Seconds()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail();
        Check(r.State.IsDomestic && r.Probes.Count == 2, "initial domestic switch");
        r.Now = r.Now.AddSeconds(300);
        await r.State.RuntimeFailureAsync(r.State.Capture()!);
        await r.Fail(1);
        Check(r.Probes.Count == 2, "only two failures at 300s and 303s");
        await r.Fail(1);
        Check(r.Probes.Skip(2).SequenceEqual(new[] { Overseas, Domestic }), "probe at 306s");
        Check(r.State.Resolved.Route.Source == "runtime-overseas" && r.State.Inspect().Reason == "runtimeOverseas", "rollback");
        await r.Fail();
        Check(r.Changes == 2 && r.Probes.Count == 4, "cooldown after return");
        r.Now = r.Now.AddMinutes(5);
        await r.Fail();
        Check(r.Changes == 3 && r.State.IsDomestic, "correct mistaken rollback");
        r.Now = r.Now.AddMinutes(10);
        await r.Fail(8);
        Check(r.Changes == 3 && r.Probes.Count == 6, "switch budget");
    }

    internal static async Task Manual()
    {
        foreach (var mode in new[] { "domestic", "overseas" })
        {
            using var r = new Run();
            await r.Start(mode);
            await r.Fail(8);
            Check(r.Probes.Count == 0 && r.Changes == 0 && r.State.Inspect().Active == mode, mode);
        }
    }

    private sealed class BrokenResource : HttpMessageHandler
    {
        internal int Attempts;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            return ++Attempts switch
            {
                1 => Task.FromResult(new HttpResponseMessage(HttpStatusCode.Unauthorized)),
                2 => Task.FromResult(new HttpResponseMessage(HttpStatusCode.Forbidden)),
                3 => throw new TimeoutException(),
                _ => throw new HttpRequestException()
            };
        }
    }

    internal static async Task ResourceFailures()
    {
        using var r = new Run();
        await r.Start();
        Check(r.State.ResourceRoute(r.State.Resolved.Options.WebSocketTicketEndpoint) is null, "ticket counted by realtime only");
        var client = new ScmHttpClient(new BrokenResource()) { RouteState = r.State };
        var changed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        r.State.RuntimeChanged += () => changed.TrySetResult();
        for (int i = 0; i < 5; i++)
        {
            r.Now = r.Now.AddSeconds(3);
            if (i == 4) Check(r.Probes.Count == 0, "HTTP status must not count");
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(Settings.ResourceBaseUri, "fixture"));
            try { using var response = await client.SendAsync(request); }
            catch (Exception ex) when (ex is TimeoutException or HttpRequestException) { }
        }
        await changed.Task.WaitAsync(TimeSpan.FromSeconds(2));
        Check(r.State.IsDomestic && r.Probes.Count == 2, "resource fallback");
    }

    internal static async Task Denied()
    {
        using var r = new Run();
        await r.Start();
        foreach (var code in new[] { 401, 403 })
            Check(!ScmRouteState.CountRealtime(new HttpRequestException(null, null, (HttpStatusCode)code), 0)
                && !ScmRouteState.CountRealtime(new IOException(), code), "authentication");
        await r.Fail(2);
        Check(r.Probes.Count == 0, "no probe");
    }

    internal static async Task Redetect()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail();
        await r.State.RedetectAsync(default);
        await r.Start();
        Check(!r.State.IsDomestic && r.Probes.Count == 2, "redetect");
    }

    internal static async Task ChangeMode()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail();
        r.State.SaveMode("overseas");
        r.State.SaveMode("auto");
        await r.Start();
        Check(!r.State.IsDomestic && r.Probes.Count == 2, "mode");
    }

    internal static async Task Expired()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail(2);
        r.Now = r.Now.AddMinutes(5);
        await r.Fail(1);
        Check(r.Probes.Count == 0, "expired");
    }

    internal static Task DomesticOnly() => Verify(true, false, "false", "probe-domestic");
    internal static Task OverseasOnly() => Verify(false, true, "false", "probe-overseas");
    internal static Task FastDomestic() => Verify(true, true, "false", "probe-domestic");

    internal static async Task BothFailed()
    {
        // Mainland and neither root answers: stay domestic either way.
        await Verify(false, false, "false", "probe-domestic", expectedRule: "cn-both-unreachable");
        await Verify(false, false, "fail", "probe-domestic", expectedRule: "cn-both-unreachable");
    }

    internal static Task DiscoveryFailure() => Verify(false, true, "fail", "probe-overseas");

    internal static async Task SelectionOnly()
    {
        await Verify(true, true, "true", "region-api", China, false);
        await Verify(true, false, "false", "probe-domestic");
    }

    internal static async Task Takeover()
    {
        foreach (var path in new[] { new NetworkPath(true, NetworkPathKind.Physical),
                                     new NetworkPath(false, NetworkPathKind.Virtual) })
        {
            await Verify(false, true, "fail", "probe-overseas", path: path);
            await Verify(true, true, "false", "probe-domestic", path: path);
        }
    }

    internal static async Task SlowDomestic()
    {
        Check(ScmRegionRouter.PreferDomestic(TimeSpan.FromMilliseconds(1600), TimeSpan.FromMilliseconds(100))
            == true, "reachable domestic wins even when slower");
        await Verify(true, true, "false", "probe-domestic", path: new NetworkPath(false, NetworkPathKind.Physical));
        await Verify(true, true, "fail", "probe-domestic");
    }

    private static async Task Verify(bool domestic, bool overseas, string region, string expected,
        string zone = China, bool probe = true, NetworkPath? path = null, string? home = "CN",
        string? expectedRule = null)
    {
        var fake = new Fake(domestic, overseas, region);
        using var http = new HttpClient(fake);
        var lines = new List<string>();
        var measurements = 0;
        NetworkPathProbe? probePath = path is not { } expectedPath ? null : new(
            _ => { Interlocked.Increment(ref measurements); return expectedPath.SystemProxy; },
            (_, _) => Task.FromResult<NetworkPathProbe.Adapter?>(new NetworkPathProbe.Adapter(
                expectedPath.Kind == NetworkPathKind.Virtual ? System.Net.NetworkInformation.NetworkInterfaceType.Tunnel
                    : System.Net.NetworkInformation.NetworkInterfaceType.Ethernet, "fixture", "")));
        var reads = 0;
        var router = new ScmRegionRouter(http, lines.Add, timeZoneId: () => zone, pathProbe: probePath,
            homeLocation: () => { reads++; return home; });
        await Task.Yield();
        Check(fake.Regions + fake.Local + fake.Remote == 0, "idle");
        var route = await router.ResolveAsync(Settings, default);
        var rule = expectedRule ?? expected switch
        {
            "region-api" => "region-api",
            "probe-domestic" => "cn-domestic-reachable",
            "probe-overseas" => "cn-domestic-unreachable",
            _ => probe ? "cn-both-unreachable" : "not-mainland"
        };
        Check(route.Source == expected &&
            lines.Single().StartsWith($"source={expected} rule={rule} ", StringComparison.Ordinal), expected);
        Check(reads == (zone != China && region != "true" ? 1 : 0), "home location read count");
        if (path.HasValue)
            Check(measurements == 1 && route.NetworkPath == path.Value &&
                lines.Single().EndsWith(" " + path.Value.Fields, StringComparison.Ordinal), "single path sample");
        var local = expected is "region-api" or "probe-domestic" or "fallback-domestic";
        Check(route.ApiBaseUri == (local ? Domestic : Overseas) &&
            route.ResourceBaseUri == (local ? Domestic : Settings.ResourceBaseUri), "endpoint pair");
        await Task.Yield();
        var count = probe ? 1 : 0;
        Check(fake.Regions == 1 && fake.Local == count && fake.Remote == count, "one selection only");
    }
}
