using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;

internal static class OAuthLoginRouteTests
{
    private const string Restart = "account.login_route_switched_restart";
    private static readonly Uri Overseas = ScmWebsiteRouting.OverseasRoot;
    private static readonly ScmEnvironmentSettings Settings = new("production", true, true, null,
        Overseas, Overseas, Overseas, new Uri("https://relay.invalid/"),
        new HashSet<string> { "flowcld.xyz" }, TimeSpan.FromSeconds(1));

    internal static Task Reset() => SwitchFromDomestic("reset");
    internal static Task Challenge() => SwitchFromDomestic("challenge");
    internal static Task Html() => SwitchFromDomestic("blocked");
    internal static Task Dns() => SwitchFromDomestic("dns");
    internal static Task NoData() => SwitchFromDomestic("no-data");
    internal static Task TokenHtml() => SwitchFromDomestic("token-blocked");
    internal static Task DeviceHtml() => SwitchFromDomestic("device-blocked");

    private static Task SwitchFromDomestic(string scenario) => WithRoot(async root =>
    {
        var first = await Start(root);
        await OAuthCallbackFailureTests.LoginOnRoute(scenario, first, Restart);
        Check(first.RouteState!.Inspect() is { Mode: "auto", Active: "domestic", RestartRequired: true },
            "current endpoints must not change");
        Check(File.Exists(PathFor(root)), "missing pending route");
        ScmRuntimeConfiguration.CreateLocalRouteState(root);
        Check(File.Exists(PathFor(root)), "local startup consumed the pending route");
        var next = await Start(root, skipDiscovery: true);
        Check(next.RouteSource == "fallback-login" && next.RouteState!.IsOverseas &&
            next.OAuthOptions.AuthorizeEndpoint.Host == Overseas.Host &&
            next.OAuthOptions.TokenEndpoint.Host == Overseas.Host && next.OAuthOptions.MeEndpoint.Host == Overseas.Host,
            "overseas website, token and resource endpoints expected");
        Check((await Start(root)).RouteState!.IsDomestic, "one restart only");
    });

    internal static Task Reverse() => WithRoot(async root =>
    {
        var first = await Start(root, overseas: true);
        await OAuthCallbackFailureTests.LoginOnRoute("challenge", first, Restart);
        var next = await Start(root, overseas: true, skipDiscovery: true);
        Check(next.RouteSource == "fallback-login-domestic" && next.RouteState!.IsDomestic &&
            !next.RouteState.IsForcedDomestic && next.RouteState.Inspect().Mode == "auto" &&
            next.OAuthOptions.AuthorizeEndpoint.Host == ScmWebsiteRouting.DomesticRoot.Host &&
            next.OAuthOptions.MeEndpoint.Host == ScmWebsiteRouting.DomesticRoot.Host,
            "reverse switch must keep automatic mode");
        await OAuthCallbackFailureTests.LoginOnRoute("recover-ok", next, null);
        Check(!File.Exists(PathFor(root)), "successful fallback left a pending switch");
    });

    internal static Task BothUnavailable() => WithRoot(async root =>
    {
        var first = await Start(root);
        await OAuthCallbackFailureTests.LoginOnRoute("blocked", first, Restart);
        var next = await Start(root, skipDiscovery: true);
        await OAuthCallbackFailureTests.LoginOnRoute("reset", next, AccountBridgeStableErrors.LoginNetworkInterrupted);
        Check(!File.Exists(PathFor(root)) && !next.RouteState!.Inspect().RestartRequired,
            "second failure must not schedule another switch");
    });

    internal static Task ManualDomestic() => WithRoot(async root =>
    {
        new ScmRouteState(PathFor(root)).SaveMode("domestic");
        var first = await Start(root, skipDiscovery: true);
        await OAuthCallbackFailureTests.LoginOnRoute("reset", first, AccountBridgeStableErrors.DomesticRouteUnreachable);
        Check(!first.RouteState!.Inspect().RestartRequired, "manual failure must not schedule a switch");
        var next = await Start(root, skipDiscovery: true);
        Check(next.RouteState.IsForcedDomestic, "manual preference changed");
        await OAuthCallbackFailureTests.LoginOnRoute("recover-ok", next, null);
    });

    internal static Task Timeout() => WithRoot(async root =>
    {
        var first = await Start(root);
        foreach (var scenario in new[] { "token-timeout", "me-timeout", "socket-timeout", "wrapped-timeout" })
            await OAuthCallbackFailureTests.LoginOnRoute(scenario, first, AccountBridgeStableErrors.LoginTimeout);
        Check(!File.Exists(PathFor(root)) && (await Start(root)).RouteState!.IsDomestic, "timeout changed route");
    });

    internal static Task SuccessClears() => WithRoot(async root =>
    {
        var first = await Start(root);
        await OAuthCallbackFailureTests.LoginOnRoute("challenge", first, Restart);
        Check(File.Exists(PathFor(root)), "expected pending switch before retry");
        await OAuthCallbackFailureTests.LoginOnRoute("recover-ok", first, null);
        Check(!File.Exists(PathFor(root)) && !first.RouteState!.Inspect().RestartRequired &&
            (await Start(root)).RouteState!.IsDomestic, "successful retry must cancel a pending switch");
    });

    internal static Task WriteFailure() => WithRoot(async root =>
    {
        var first = await Start(root);
        Directory.CreateDirectory(PathFor(root));
        await OAuthCallbackFailureTests.LoginOnRoute("blocked", first, AccountBridgeStableErrors.LoginNetworkInterrupted);
        Check(!first.RouteState!.Inspect().RestartRequired, "storage failure cannot promise a switch");
    });

    private static Task<ScmRuntimeConfiguration> Start(string root, bool overseas = false, bool skipDiscovery = false) =>
        ScmRuntimeConfiguration.ResolveAsync(Settings, root, (_, _) =>
        {
            Check(!skipDiscovery, "unexpected discovery");
            return Task.FromResult(overseas
                ? new ScmRegionRoute(Overseas, Overseas, "environment", DateTimeOffset.UtcNow)
                : ScmRegionRouter.ForcedDomestic() with { Source = "region-api" });
        }, default, _ => { });

    private static string PathFor(string root) => Path.Combine(root, "scm-route-state.json");

    private static async Task WithRoot(Func<string, Task> test)
    {
        var root = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, "oauth-routes", Guid.NewGuid().ToString("N")));
        try { await test(root.FullName); }
        finally
        {
            ScmWebsiteRouting.SetActive(null);
            root.Delete(recursive: true);
        }
    }

    private static void Check(bool condition, string label)
    {
        if (!condition) throw new InvalidOperationException("Login route: " + label);
    }
}
