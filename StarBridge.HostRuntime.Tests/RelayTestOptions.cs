using StarBridge.HostRuntime.Auth;

/// The production options with the retired Relay chat paths, for tests written
/// against them (before 0.7.4 D371 B, CreateDefault returned exactly this).
/// 0.8.0 removes the Relay chat code and these tests together.
internal static class RelayTestOptions
{
    internal static ScmOAuthOptions Create() =>
        ScmOAuthOptions.CreateDefault() with { CoreDirectChat = false, CoreSpacesChat = false };

    internal static ScmOAuthOptions From(StarBridge.HostRuntime.Auth.ScmEnvironmentSettings settings,
        StarBridge.HostRuntime.Auth.ScmRegionRoute? route = null) =>
        ScmOAuthOptions.Create(settings, route) with { CoreDirectChat = false, CoreSpacesChat = false };
}
