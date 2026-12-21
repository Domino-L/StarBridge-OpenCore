namespace StarBridge.HostRuntime.Auth;

internal static class ScmRegionDiagnostics
{
    internal static void WriteRoute(ScmRegionRoute route, Action<string>? sink = null, string? failure = null)
    {
        var detail = $"source={route.Source} apiHost={route.ApiBaseUri.Host} resourceHost={route.ResourceBaseUri.Host} wsHost={route.EffectiveWebSocketBaseUri.Host}";
        if (route.Source == "region-api")
            detail += $" isCN={route.IsCN?.ToString().ToLowerInvariant() ?? "unknown"}";
        if (failure is not null) detail += $" failure={failure}";
        Write(detail, sink);
    }

    internal static void Write(string detail, Action<string>? sink = null)
    {
        if (sink is not null) sink(detail);
        else ScmAuthDiagnostics.Write("region-routing", "region-routing", "observation", detail);
    }
}
