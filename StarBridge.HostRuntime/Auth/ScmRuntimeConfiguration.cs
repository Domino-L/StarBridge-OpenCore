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
        UseProxy = false,
    };

    internal static ScmRuntimeConfiguration StartDefault(string dataRoot) =>
        Start(CreateDefaultPolicy(), dataRoot, default, null);

    private static RoutePolicy CreateDefaultPolicy()
    {
        _ = StarBridgeDotEnv.Load();
        var settings = ScmEnvironmentSettings.Load();
        ScmBlockGate.Shared.TrustedHosts = settings.TrustedRegionHosts;
        return new RoutePolicy(
            settings,
            async (current, token, automatic) =>
            {
                using var http = new HttpClient(CreateRegionHttpHandler());
                return await new ScmRegionRouter(http, timeZoneId: ScmRouteState.LocalTimeZoneId,
                    pathProbe: NetworkPathProbe.SystemDefault, homeLocation: ScmRegionRouter.ReadHomeLocation)
                    .ResolveAsync(current, token, automatic);
            }, NetworkPathProbe.SystemDefault);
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
        Func<ScmEnvironmentSettings, CancellationToken, bool, Task<ScmRegionRoute>> ResolveRoute,
        NetworkPathProbe? PathProbe = null,
        Func<Uri, CancellationToken, Task<bool>>? Probe = null)
    {
        internal RoutePolicy(ScmEnvironmentSettings settings,
            Func<ScmEnvironmentSettings, CancellationToken, Task<ScmRegionRoute>> resolve)
            : this(settings, (current, token, _) => resolve(current, token)) { }

        internal bool UserRouting => Settings.AccountAccessEnabled && !Settings.IsDevelopment && !Settings.HasExplicitRouteOverride;

        internal async Task<bool> Reachable(bool domestic, CancellationToken token)
        {
            var root = domestic ? ScmWebsiteRouting.DomesticRoot : Settings.ApiBaseUri;
            if (domestic && !ScmRegionRouter.IsTrustedUri(root, Settings)) return false;
            if (Probe is not null) return await Probe(root, token).ConfigureAwait(false);
            using var http = new HttpClient(CreateRegionHttpHandler());
            return await new ScmRegionRouter(http).StrictProbeAsync(root, token).ConfigureAwait(false);
        }

        internal Task<ScmRegionRoute> Resolve(string? fallback, CancellationToken token, Action<string>? diagnostic,
            bool automatic = true)
        {
            token.ThrowIfCancellationRequested();
            // The classifier logs its own decision. Only routes that bypass it are logged here.
            if (Settings.AccountAccessEnabled && fallback is null)
                return ResolveRoute(Settings, token, automatic);

            var source = Settings.AccountAccessEnabled ? fallback! : "environment-locked";
            var route = source is "user-domestic" or "fallback-login-domestic" or "runtime-domestic"
                ? ScmRegionRouter.ForcedDomestic() with { Source = source }
                : new ScmRegionRoute(Settings.ApiBaseUri, Settings.ResourceBaseUri, source,
                    DateTimeOffset.UtcNow, Settings.EffectiveWebSocketBaseUri);
            return ScmRegionDiagnostics.CompleteAsync(route, PathProbe, token, diagnostic);
        }
    }

    private static ScmRouteState CreateRouteState(string dataRoot, Func<RoutePolicy> policy, Action<string>? diagnostic,
        Func<DateTimeOffset>? clock = null) =>
        new(Path.Combine(dataRoot, "scm-route-state.json"), clock)
        {
            Diagnostic = diagnostic,
            DetectRoute = (mode, token) =>
            {
                var current = policy();
                // Manual overseas still reports the classifier result, without comparing roots.
                return current.Resolve(current.UserRouting && mode == "domestic" ? "user-domestic" : null,
                    token, diagnostic, automatic: mode == "auto");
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
        RoutePolicy policy, string dataRoot, CancellationToken cancellationToken, Action<string>? diagnostic,
        Func<DateTimeOffset>? clock = null)
    {
        var settings = policy.Settings;
        var state = CreateRouteState(dataRoot, () => policy, diagnostic, clock);
        state.Policy = policy;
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
