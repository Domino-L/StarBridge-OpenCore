using System.Text.Json;

namespace StarBridge.HostRuntime.Auth;

// Device-local route policy and failure cooldown. This file never contains account data.
internal sealed partial class ScmRouteState(string path, Func<DateTimeOffset>? clock = null)
{
    private readonly object _gate = new();
    private readonly CancellationTokenSource _lifetime = new();
    private volatile Task<(ScmRegionRoute Route, ScmOAuthOptions Options)>? _startup;
    internal bool Stopped => _lifetime.IsCancellationRequested;
    internal bool HasStartup => _startup is not null;
    internal bool Checking => _startup is { IsCompleted: false };
    internal (ScmRegionRoute Route, ScmOAuthOptions Options) Resolved =>
        _startup is { IsCompletedSuccessfully: true } ready ? ready.Result : throw new InvalidOperationException("Route unavailable.");
    internal Task WaitAsync(CancellationToken token) => _startup?.WaitAsync(token) ?? Task.CompletedTask;
    internal static string LocalTimeZoneId() => TimeZoneInfo.Local.Id;
    internal RealtimeTakeoverHint Takeover { get; init; } = new(TimeProvider.System, LocalTimeZoneId);
    internal void Stop()
    {
        lock (_gate) _ = _lifetime.CancelAsync();
        Takeover.Dispose();
    }

    internal void Start(Func<CancellationToken, Task<(ScmRegionRoute Route, ScmOAuthOptions Options)>> select)
    {
        var token = _lifetime.Token;
        _startup = Task.Run(async () =>
        {
            var result = await select(token).WaitAsync(token).ConfigureAwait(false);
            lock (_gate)
            {
                token.ThrowIfCancellationRequested();
                SetActive(result.Route);
                ScmWebsiteRouting.SetActive(result.Route);
            }
            return result;
        }, token);
    }

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private DateTimeOffset Now => (clock ?? (() => DateTimeOffset.UtcNow))();
    private string _startupMode = "auto";
    private bool _domestic;
    private bool _overseas;
    private string? _reason;
    private bool _forcedDomestic;
    private bool _automatic;
    private bool _usingLoginFallback;
    private bool _pendingRestart;
    private bool? _redetectedDomestic;
    internal bool IsDomestic { get { lock (_gate) return _domestic; } }
    internal bool IsOverseas { get { lock (_gate) return _overseas; } }
    internal bool IsForcedDomestic { get { lock (_gate) return _forcedDomestic; } }
    internal bool AutomaticLoginRouting { get { lock (_gate) return _automatic; } }
    internal Func<string, CancellationToken, Task<ScmRegionRoute>>? DetectRoute { get; init; }
    private bool? _classification;
    internal bool? Classification { get { lock (_gate) return _classification; } }
    private static bool? Classify(ScmRegionRoute route) =>
        route.Source is "region-api" or "environment" ? route.IsCN : null;

    private sealed record State(string ScmRouteMode = "auto", DateTimeOffset? DomesticLoginFailedAt = null,
        DateTimeOffset? OverseasLoginFailedAt = null)
    {
        internal State ClearFailures() => new(ScmRouteMode);
    }
    internal sealed record Projection(string Mode, string Active,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)]
        string? Reason, bool RestartRequired);
    internal sealed record Redetection(Projection Status,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)]
        bool? IsDomestic)
    {
        // Retained for older bridge clients.
        public bool DomesticPreflightFailed => false;
    }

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

    internal void CaptureLocalStartupMode()
    {
        lock (_gate) _startupMode = Read().ScmRouteMode;
    }

    internal string? StartupFallback(bool automaticRouting)
    {
        lock (_gate)
        {
            var state = Read();
            _startupMode = state.ScmRouteMode;
            _automatic = automaticRouting && _startupMode == "auto";
            if (!automaticRouting) return null;
            if (_startupMode == "domestic") return "user-domestic";
            if (_startupMode == "overseas") return "user-overseas";
            var now = Now;
            if ((state.DomesticLoginFailedAt ?? state.OverseasLoginFailedAt) is not { } failed) return null;
            if (failed > now || now - failed >= TimeSpan.FromHours(24) ||
                state.DomesticLoginFailedAt is not null && state.OverseasLoginFailedAt is not null)
            {
                TryWrite(state.ClearFailures());
                return null;
            }
            return state.DomesticLoginFailedAt is not null ? "fallback-login" : "fallback-login-domestic";
        }
    }

    internal void SetActive(ScmRegionRoute route)
    {
        lock (_gate)
        {
            _revision++;
            _active = route;
            _failures.Clear();
            _classification = Classify(route);
            _domestic = IsDomesticRoute(route);
            _overseas = route.ApiBaseUri.Host.Equals("scmk.flowcld.com", StringComparison.OrdinalIgnoreCase) ||
                route.ApiBaseUri.Host.Equals("scm.flowcld.com", StringComparison.OrdinalIgnoreCase);
            _forcedDomestic = route.Source == "user-domestic";
            _usingLoginFallback = route.Source is "fallback-login" or "fallback-login-domestic";
            // Consume only once the online endpoints are selected. Keep the attempt in
            // memory so a second outage cannot schedule a return trip on every restart.
            if (_usingLoginFallback) TryWrite(Read().ClearFailures());
            _pendingRestart = false;
            _reason = route.Source switch
            {
                "runtime-domestic" => "runtimeDomestic",
                "runtime-overseas" => "runtimeOverseas",
                "fallback-login" => "domesticLoginFailed",
                "user-overseas" => "userOverseas",
                _ => null
            };
        }
        Takeover.Select(route.NetworkPath);
    }

    internal Projection Inspect()
    {
        lock (_gate)
        {
            var mode = Read().ScmRouteMode;
            var restartRequired = _pendingRestart || mode != _startupMode ||
                (mode == "auto" && _redetectedDomestic is { } detected && detected != _domestic);
            return new(mode, _domestic ? "domestic" : "overseas", _reason, restartRequired);
        }
    }

    internal Projection SaveMode(string mode)
    {
        if (mode is not ("auto" or "domestic" or "overseas")) throw new ArgumentException("Invalid route mode.");
        lock (_gate)
        {
            var state = Read();
            if (state.ScmRouteMode != mode)
            {
                Write(new State(mode));
                ResetRuntimeTracking();
                _pendingRestart = false;
            }
            return Inspect();
        }
    }

    internal async Task<Redetection> RedetectAsync(CancellationToken token)
    {
        await WaitAsync(token).ConfigureAwait(false);
        var detect = DetectRoute ?? throw new InvalidOperationException("SCM route detection is unavailable.");
        string mode;
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            RequirePlainPath(path);
            var state = Read(requireAccessible: true);
            var cleared = new State(state.ScmRouteMode);
            if (state != cleared) Write(cleared);
            ResetRuntimeTracking();
            _pendingRestart = false;
            mode = state.ScmRouteMode;
            _classification = null;
            _redetectedDomestic = null;
        }

        var route = await detect(mode, token).ConfigureAwait(false);
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            _classification = Classify(route);
            if (mode != "domestic") _redetectedDomestic = IsDomesticRoute(route);
            return new(Inspect(), route.IsCN);
        }
    }

    private static bool IsDomesticRoute(ScmRegionRoute route) =>
        route.ApiBaseUri.Host.Equals("flowcld.xyz", StringComparison.OrdinalIgnoreCase);

    internal bool LoginNetworkFailed(Observation? observed = null)
    {
        lock (_gate)
        {
            if (observed is not null && !Current(observed)) return false;
            if (!_automatic || _usingLoginFallback || (!_domestic && !_overseas)) return false;
            try
            {
                var state = Read(requireAccessible: true);
                if (state.ScmRouteMode != "auto") return false;
                Write(_domestic ? new State(DomesticLoginFailedAt: Now) : new State(OverseasLoginFailedAt: Now));
                ResetRuntimeTracking();
                _pendingRestart = true;
                return true;
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                ScmRegionDiagnostics.Write("failure=route-state-write");
                return false;
            }
        }
    }

    // The refresh may only meet the brake that another request closed, again and again:
    // record the outage for the next start, but only once.
    internal void DomesticBlocked(Observation observed)
    {
        lock (_gate)
        {
            if (!_pendingRestart) LoginNetworkFailed(observed);
        }
    }

    internal void LoginSucceeded()
    {
        lock (_gate)
        {
            ClearStreak();
            var state = Read();
            if (state != state.ClearFailures()) TryWrite(state.ClearFailures());
            _pendingRestart = false;
            _usingLoginFallback = false;
        }
    }

    private void TryWrite(State state)
    {
        try { Write(state); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        { ScmRegionDiagnostics.Write("failure=route-state-write"); }
    }
}
