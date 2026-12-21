using System.Net.Http;

namespace StarBridge.HostRuntime.Auth;

/// <summary>
/// Resolves one stable SCM account environment into the regional endpoints and
/// environment-scoped local storage used by the headless Host.
/// </summary>
internal sealed record ScmRuntimeConfiguration(
    string EnvironmentId,
    bool AccountAccessEnabled,
    ScmOAuthOptions LocalOptions,
    Uri LegacyRelayBaseUri,
    string TokenVaultPath,
    string LegacyMigrationCredentialPath,
    ScmRouteState RouteState)
{
    internal ScmOAuthOptions OAuthOptions => RouteState.Resolved.Options;
    internal string RouteSource => RouteState.Resolved.Route.Source;
    internal static HttpClientHandler CreateRegionHttpHandler() => new()
    {
        AllowAutoRedirect = false,
        UseCookies = false,
    };

    internal static ScmRuntimeConfiguration StartDefault(string dataRoot) =>
        Start(CreateDefaultPolicy(), dataRoot, default, null);

    private static RoutePolicy CreateDefaultPolicy()
    {
        _ = StarBridgeDotEnv.Load();
        var settings = ScmEnvironmentSettings.Load();
        return new RoutePolicy(
            settings,
            async (current, token) =>
            {
                using var http = new HttpClient(CreateRegionHttpHandler());
                return await new ScmRegionRouter(http).ResolveAsync(current, token);
            });
    }

    internal static async Task<ScmRuntimeConfiguration> ResolveAsync(
        ScmEnvironmentSettings settings,
        string dataRoot,
        Func<ScmEnvironmentSettings, CancellationToken, Task<ScmRegionRoute>> resolveRoute,
        CancellationToken cancellationToken,
        Action<string>? diagnostic = null)
    {
        ArgumentNullException.ThrowIfNull(settings);
        ArgumentException.ThrowIfNullOrWhiteSpace(dataRoot);
        ArgumentNullException.ThrowIfNull(resolveRoute);
        var configuration = Start(new RoutePolicy(settings, resolveRoute), dataRoot, cancellationToken, diagnostic);
        await configuration.RouteState.WaitAsync(cancellationToken).ConfigureAwait(false);
        return configuration;
    }

    internal sealed record RoutePolicy(
        ScmEnvironmentSettings Settings,
        Func<ScmEnvironmentSettings, CancellationToken, Task<ScmRegionRoute>> ResolveRoute)
    {
        internal bool UserRouting => Settings.AccountAccessEnabled && !Settings.IsDevelopment && !Settings.HasExplicitRouteOverride;

        internal Task<ScmRegionRoute> Resolve(string? fallback, CancellationToken token, Action<string>? diagnostic)
        {
            token.ThrowIfCancellationRequested();
            // The classifier logs its own decision. Only routes that bypass it are logged here.
            if (Settings.AccountAccessEnabled && fallback is null)
                return ResolveRoute(Settings, token);

            var source = Settings.AccountAccessEnabled ? fallback! : "environment-locked";
            var route = source is "user-domestic" or "fallback-login-domestic"
                ? ScmRegionRouter.ForcedDomestic() with { Source = source }
                : new ScmRegionRoute(Settings.ApiBaseUri, Settings.ResourceBaseUri, source,
                    DateTimeOffset.UtcNow, Settings.EffectiveWebSocketBaseUri);
            ScmRegionDiagnostics.WriteRoute(route, diagnostic);
            return Task.FromResult(route);
        }
    }

    private static ScmRouteState CreateRouteState(string dataRoot, Func<RoutePolicy> policy, Action<string>? diagnostic) =>
        new(Path.Combine(dataRoot, "scm-route-state.json"))
        {
            DetectRoute = (mode, token) =>
            {
                var current = policy();
                return current.Resolve(current.UserRouting && mode == "domestic" ? "user-domestic" : null, token, diagnostic);
            }
        };

    internal static ScmRouteState CreateLocalRouteState(string dataRoot)
    {
        // Device-only startup and preference edits must not even load the online configuration.
        var policy = new Lazy<RoutePolicy>(CreateDefaultPolicy);
        var state = CreateRouteState(dataRoot, () => policy.Value, null);
        state.CaptureLocalStartupMode();
        return state;
    }

    internal static ScmRuntimeConfiguration Start(
        RoutePolicy policy, string dataRoot, CancellationToken cancellationToken, Action<string>? diagnostic)
    {
        var settings = policy.Settings;
        var state = CreateRouteState(dataRoot, () => policy, diagnostic);
        var fallback = state.StartupFallback(policy.UserRouting);
        state.Start(async lifetime =>
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(lifetime, cancellationToken);
            var route = await policy.Resolve(fallback, linked.Token, diagnostic).ConfigureAwait(false);
            linked.Token.ThrowIfCancellationRequested();
            return (route, ScmOAuthOptions.Create(settings, route));
        });
        return new(settings.EnvironmentName, settings.AccountAccessEnabled, ScmOAuthOptions.Create(settings),
            settings.RelayBaseUri, Path.Combine(dataRoot, settings.TokenVaultFileName),
            Path.Combine(dataRoot, settings.LegacyMigrationCredentialFileName), state);
    }
}
