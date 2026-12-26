namespace StarBridge.HostRuntime.Auth;

internal static class ScmRegionDiagnostics
{
    internal static async Task<ScmRegionRoute> CompleteAsync(ScmRegionRoute route, NetworkPathProbe? probe,
        CancellationToken token, Action<string>? sink, string? failure = null, string? rule = null)
    {
        if (probe is not null)
            route = route with { NetworkPath = await probe.MeasureAsync(route.ApiBaseUri, token).ConfigureAwait(false) };
        token.ThrowIfCancellationRequested();
        WriteRoute(route, sink, failure, rule);
        return route;
    }

    internal static void WriteRoute(ScmRegionRoute route, Action<string>? sink = null, string? failure = null,
        string? rule = null)
    {
        static string Host(Uri uri) => uri.HostNameType is UriHostNameType.IPv4 or UriHostNameType.IPv6
            ? "redacted" : uri.Host;
        var detail = $"source={route.Source} rule={rule ?? route.Source} apiHost={Host(route.ApiBaseUri)} resourceHost={Host(route.ResourceBaseUri)} wsHost={Host(route.EffectiveWebSocketBaseUri)}";
        if (route.Source == "region-api")
            detail += $" isCN={route.IsCN?.ToString().ToLowerInvariant() ?? "unknown"}";
        if (failure is not null) detail += $" failure={failure}";
        Write($"{detail} {route.NetworkPath.Fields}", sink);
    }

    internal static void Write(string detail, Action<string>? sink = null)
    {
        if (sink is not null) sink(detail);
        else ScmAuthDiagnostics.Write("region-routing", "region-routing", "observation", detail);
    }
}
