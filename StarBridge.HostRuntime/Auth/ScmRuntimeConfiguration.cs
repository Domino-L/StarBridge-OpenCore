using System.Net.Http;

namespace StarBridge.HostRuntime.Auth;

/// <summary>
/// Resolves one stable SCM account environment into the regional endpoints and
/// environment-scoped local storage used by the headless Host.
/// </summary>
internal sealed record ScmRuntimeConfiguration(
    string EnvironmentId,
    bool AccountAccessEnabled,
    ScmOAuthOptions OAuthOptions,
    Uri LegacyRelayBaseUri,
    string TokenVaultPath,
    string LegacyMigrationCredentialPath,
    string RegionCachePath,
    string RouteSource)
{
    internal ScmRouteState? RouteState { get; init; }
    internal static HttpClientHandler CreateRegionHttpHandler() => new()
    {
        AllowAutoRedirect = false,
        UseCookies = false,
    };

    internal static async Task<ScmRuntimeConfiguration> ResolveDefaultAsync(
        string dataRoot,
        CancellationToken cancellationToken)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(dataRoot);
        _ = StarBridgeDotEnv.Load();
        var settings = ScmEnvironmentSettings.Load();
        var regionCachePath = Path.Combine(dataRoot, settings.RegionCacheFileName);
        return await ResolveAsync(
                settings,
                dataRoot,
                async (current, token) =>
                {
                    using var http = new HttpClient(CreateRegionHttpHandler());
                    return await new ScmRegionRouter(http, regionCachePath).ResolveAsync(current, token);
                },
                cancellationToken,
                preflightDomestic: async (route, token) =>
                {
                    using var http = new HttpClient(CreateRegionHttpHandler());
                    return await new ScmRegionRouter(http, regionCachePath).PreflightAsync(route, settings, token);
                })
            .ConfigureAwait(false);
    }

    internal static async Task<ScmRuntimeConfiguration> ResolveAsync(
        ScmEnvironmentSettings settings,
        string dataRoot,
        Func<ScmEnvironmentSettings, CancellationToken, Task<ScmRegionRoute>> resolveRoute,
        CancellationToken cancellationToken,
        Action<string>? diagnostic = null,
        Func<ScmRegionRoute, CancellationToken, Task<ScmRegionRoute>>? preflightDomestic = null)
    {
        ArgumentNullException.ThrowIfNull(settings);
        ArgumentException.ThrowIfNullOrWhiteSpace(dataRoot);
        ArgumentNullException.ThrowIfNull(resolveRoute);
        var userRouting = settings.AccountAccessEnabled && !settings.IsDevelopment && !settings.HasExplicitRouteOverride;
        Task<ScmRegionRoute> ResolvePolicy(string? fallback, CancellationToken token) =>
            settings.AccountAccessEnabled && fallback is null
            ? resolveRoute(settings, token)
            : Task.FromResult(new ScmRegionRoute(
                settings.ApiBaseUri,
                settings.ResourceBaseUri,
                settings.AccountAccessEnabled ? fallback! : "environment-locked",
                DateTimeOffset.UtcNow,
                settings.EffectiveWebSocketBaseUri));
        var state = new ScmRouteState(Path.Combine(dataRoot, "scm-route-state.json"))
        {
            RegionCachePath = Path.Combine(dataRoot, settings.RegionCacheFileName),
            PreflightDomestic = preflightDomestic,
            DetectRoute = (mode, token) => userRouting && mode == "domestic"
                ? Task.FromResult(ScmRegionRouter.ForcedDomestic())
                : ResolvePolicy(null, token)
        };
        var fallback = state.StartupFallback(userRouting);
        ScmRegionRoute route;
        if (fallback == "user-domestic")
        {
            route = ScmRegionRouter.ForcedDomestic();
            if (preflightDomestic is not null)
                route = await preflightDomestic(route, cancellationToken).ConfigureAwait(false);
        }
        else
        {
            route = await ResolvePolicy(fallback, cancellationToken).ConfigureAwait(false);
        }
        state.SetActive(route);
        ScmWebsiteRouting.SetActive(route);
        ScmRegionDiagnostics.WriteRoute(route, diagnostic);
        return new ScmRuntimeConfiguration(
            settings.EnvironmentName,
            settings.AccountAccessEnabled,
            ScmOAuthOptions.Create(settings, route),
            settings.RelayBaseUri,
            Path.Combine(dataRoot, settings.TokenVaultFileName),
            Path.Combine(dataRoot, settings.LegacyMigrationCredentialFileName),
            Path.Combine(dataRoot, settings.RegionCacheFileName),
            route.Source) { RouteState = state };
    }
}
