using System.Text.Json;

namespace StarBridge.HostRuntime.Auth;

// Device-local route policy and failure cooldown. This file never contains account data.
internal sealed class ScmRouteState(string path, Func<DateTimeOffset>? clock = null)
{
    private readonly object _gate = new();
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private DateTimeOffset Now => (clock ?? (() => DateTimeOffset.UtcNow))();
    private string _startupMode = "auto";
    private bool _domestic;
    private bool _overseas;
    private string? _reason;
    private bool _forcedDomestic;
    private bool? _redetectedDomestic;
    internal bool IsDomestic { get { lock (_gate) return _domestic; } }
    internal bool IsOverseas { get { lock (_gate) return _overseas; } }
    internal bool IsForcedDomestic { get { lock (_gate) return _forcedDomestic; } }
    internal bool ForcedDomesticUnavailable { get { lock (_gate) return _reason == "forcedDomesticUnavailable"; } }
    internal Func<string, CancellationToken, Task<ScmRegionRoute>>? DetectRoute { get; init; }
    internal Func<ScmRegionRoute, CancellationToken, Task<ScmRegionRoute>>? PreflightDomestic { get; init; }
    internal string? RegionCachePath { get; init; }

    private sealed record State(string ScmRouteMode = "auto", DateTimeOffset? DomesticLoginFailedAt = null);
    internal sealed record Projection(string Mode, string Active,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)]
        string? Reason, bool RestartRequired);
    internal sealed record Redetection(Projection Status,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)]
        bool? IsDomestic, bool DomesticPreflightFailed);

    // The state file and the folder that holds it must be ordinary: a junction, symlink or mount point
    // on either is never followed (read as default, write refused).
    private static void RequirePlainPath(string path)
    {
        var directory = Path.GetDirectoryName(path);
        if (File.Exists(path) && new FileInfo(path).Attributes.HasFlag(FileAttributes.ReparsePoint) ||
            directory is not null && Directory.Exists(directory) &&
            new DirectoryInfo(directory).Attributes.HasFlag(FileAttributes.ReparsePoint))
            throw new IOException("SCM route path is redirected.");
    }

    private State Read(bool requireAccessible = false)
    {
        try
        {
            RequirePlainPath(path);
            var info = new FileInfo(path);
            if (info.Length > 4096) return new();
            var state = JsonSerializer.Deserialize<State>(File.ReadAllText(path), Json);
            return state is not null && state.ScmRouteMode is "auto" or "domestic" or "overseas" ? state : new();
        }
        catch (Exception exception) when (exception is FileNotFoundException or DirectoryNotFoundException or JsonException ||
            !requireAccessible && (exception is IOException or UnauthorizedAccessException))
        { return new(); }
    }

    private void Write(State state)
    {
        RequirePlainPath(path);
        if (state == new State()) { if (File.Exists(path)) File.Delete(path); return; }
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        RequirePlainPath(path);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temp, JsonSerializer.Serialize(state, Json));
            File.Move(temp, path, true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    internal string? StartupFallback(bool automaticRouting)
    {
        lock (_gate)
        {
            var state = Read();
            _startupMode = state.ScmRouteMode;
            if (automaticRouting && state.ScmRouteMode == "domestic") return "user-domestic";
            if (state.DomesticLoginFailedAt is { } failed && (failed > Now || Now - failed >= TimeSpan.FromHours(24)))
            {
                state = state with { DomesticLoginFailedAt = null };
                TryWrite(state);
            }
            if (!automaticRouting) return null;
            if (state.ScmRouteMode == "overseas") return "user-overseas";
            return state.DomesticLoginFailedAt is not null ? "fallback-login" : null;
        }
    }

    internal void SetActive(ScmRegionRoute route)
    {
        lock (_gate)
        {
            _domestic = IsDomesticRoute(route);
            _overseas = route.ApiBaseUri.Host.Equals("scmk.flowcld.com", StringComparison.OrdinalIgnoreCase);
            _forcedDomestic = route.Source is "user-domestic" or "user-domestic-unavailable";
            _reason = route.Source switch
            {
                "fallback-preflight" => "domesticUnavailable",
                "fallback-login" => "domesticLoginFailed",
                "user-overseas" => "userOverseas",
                "user-domestic-unavailable" => "forcedDomesticUnavailable",
                _ => null
            };
        }
    }

    internal Projection Inspect()
    {
        lock (_gate)
        {
            var mode = Read().ScmRouteMode;
            var restartRequired = mode != _startupMode ||
                (mode == "auto" && _redetectedDomestic is { } detected && detected != _domestic);
            return new(mode, _domestic ? "domestic" : "overseas", _reason, restartRequired);
        }
    }

    internal Projection SaveMode(string mode)
    {
        if (mode is not ("auto" or "domestic" or "overseas")) throw new ArgumentException("Invalid route mode.");
        lock (_gate) { Write(Read() with { ScmRouteMode = mode }); return Inspect(); }
    }

    internal async Task<Redetection> RedetectAsync(CancellationToken token)
    {
        var detect = DetectRoute ?? throw new InvalidOperationException("SCM route detection is unavailable.");
        var cachePath = RegionCachePath ?? throw new InvalidOperationException("SCM region cache is unavailable.");
        string mode;
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            RequirePlainPath(path);
            RequirePlainPath(cachePath);
            var state = Read(requireAccessible: true);
            if (File.Exists(cachePath)) File.Delete(cachePath);
            if (state.DomesticLoginFailedAt is not null)
                Write(state with { DomesticLoginFailedAt = null });
            mode = state.ScmRouteMode;
            _redetectedDomestic = null;
        }

        var route = await detect(mode, token).ConfigureAwait(false);
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            if (mode != "domestic") _redetectedDomestic = IsDomesticRoute(route);
            return new(Inspect(), route.IsCN, route.Source == "fallback-preflight");
        }
    }

    internal async Task<bool> RecheckForcedDomesticAsync(CancellationToken token)
    {
        if (PreflightDomestic is not { } preflight) return false;
        var route = await preflight(ScmRegionRouter.ForcedDomestic(), token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        if (route.Source == "user-domestic-unavailable") return false;
        lock (_gate) _reason = null;
        return true;
    }

    private static bool IsDomesticRoute(ScmRegionRoute route) =>
        route.ApiBaseUri.Host.Equals("flowcld.xyz", StringComparison.OrdinalIgnoreCase);

    internal void LoginNetworkFailed()
    {
        lock (_gate) { if (_domestic && !_forcedDomestic) TryWrite(Read() with { DomesticLoginFailedAt = Now }); }
    }

    internal void LoginSucceeded()
    {
        lock (_gate) { if (!_domestic) TryWrite(Read() with { DomesticLoginFailedAt = null }); }
    }

    private void TryWrite(State state)
    {
        try { Write(state); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        { ScmRegionDiagnostics.Write("failure=route-state-write"); }
    }
}
