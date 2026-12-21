namespace StarBridge.HostRuntime.Auth;

public sealed record ScmOAuthOptions(
    string AuthorityId,
    Uri WebBaseUri,
    Uri AuthorizationServerBaseUri,
    Uri ResourceServerBaseUri,
    string ClientId,
    string Resource,
    string Scope,
    string CallbackPath,
    Uri? WebSocketServerBaseUri = null)
{
    public static ScmOAuthOptions CreateDefault() => Create(ScmEnvironmentSettings.Load());

    internal static ScmOAuthOptions Create(
        ScmEnvironmentSettings settings,
        ScmRegionRoute? route = null) => new(
        settings.AuthorityId,
        settings.AccountAccessEnabled && !settings.IsDevelopment && !settings.HasExplicitWebBaseOverride &&
            ScmWebsiteRouting.IsDomestic(route)
            ? ScmWebsiteRouting.DomesticRoot : settings.WebBaseUri,
        route?.ApiBaseUri ?? settings.ApiBaseUri,
        route?.ResourceBaseUri ?? settings.ResourceBaseUri,
        "starbridge-desktop",
        "starbridge-api",
        "openid profile.read profile.write game_identity.read game_identity.verify organizations.read presence.write fleet_broadcast.read fleet_broadcast.write trade.read trade.write checklist.read checklist.write blocklist.read blocklist.write offline_access",
        "/oauth/callback",
        route?.EffectiveWebSocketBaseUri ?? settings.EffectiveWebSocketBaseUri)
        {
            // 0.7.4 (D371 B): direct messages, groups and rooms always use
            // SCM Core through the Hong Kong gateway. Nothing switches back.
            CoreDirectChat = true,
            CoreSpacesChat = true
        };

    /// Which chat backend this options object uses. The production factory
    /// above always sets both. No environment variable, configuration file,
    /// command line or Host capability can set these. Only tests build
    /// options with the retired Relay paths (until 0.8.0 removes them); a
    /// source gate (ScmOAuthProductionCoreTests) keeps them out of every
    /// production project, including the InternalsVisibleTo ones.
    internal bool CoreDirectChat { get; init; }
    internal bool CoreSpacesChat { get; init; }
    internal bool UnifiedDirectEnabled => CoreDirectChat;
    internal bool CoreSpacesEnabled => CoreSpacesChat;
    internal const string CoreSpacesReadScope = "social.space.read";
    internal const string CoreSpacesWriteScope = "social.space.write";
    internal string SignInScope => Scope + (CoreDirectChat ? " social.chat.read social.chat.write" : "") +
        (CoreSpacesChat ? $" {CoreSpacesReadScope} {CoreSpacesWriteScope}" : "");

    public Uri AuthorizeEndpoint => new(WebBaseUri, "oauth/authorize");
    public Uri TokenEndpoint => new(AuthorizationServerBaseUri, "open-api/oauth2/token");
    public Uri RevokeEndpoint => new(AuthorizationServerBaseUri, "open-api/oauth2/revoke");
    public Uri MeEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/me");
    public Uri BootstrapEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/bootstrap");
    public Uri ProfileEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/profile");
    public Uri PersonalProfileEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/personal-profile");
    public Uri HandlePrivacyEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/handle-privacy");
    public Uri AchievementsEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/achievements");
    public Uri ScmAchievementsEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/achievements/scm");
    public Uri TimeZoneDirectoryEndpoint => new(AuthorizationServerBaseUri, "app-api/member/timezone/list");
    public Uri WebSocketTicketEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/ws-ticket");
    public Uri PresenceStatusEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/presence/status");
    public Uri FleetBroadcastEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/fleet-broadcasts");
    public Uri DeviceRegisterEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/device/register");
    public Uri DeviceStatusEndpoint => new(ResourceServerBaseUri, "app-api/starbridge/v1/device/status");
    public Uri WebSocketEndpoint
    {
        get
        {
            var baseUri = ScmEnvironmentSettings.NormalizeWebSocketBase(WebSocketServerBaseUri ?? ResourceServerBaseUri);
            var builder = new UriBuilder(baseUri)
            {
                Scheme = baseUri.Scheme is "https" or "wss" ? "wss" : "ws",
                Path = "/infra/ws/starbridge",
                Query = string.Empty
            };
            return builder.Uri;
        }
    }

}
