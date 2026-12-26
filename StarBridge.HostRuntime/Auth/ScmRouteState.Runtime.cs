using System.Diagnostics;
using System.Net;

namespace StarBridge.HostRuntime.Auth;

internal sealed partial class ScmRouteState
{
    internal ScmRuntimeConfiguration.RoutePolicy? Policy { get; set; }
    internal Action<string>? Diagnostic { get; init; }
    internal event Action? RuntimeChanged;
    private readonly Queue<DateTimeOffset> _failures = new();
    private DateTimeOffset? _lastProbe;
    private int _switches;
    private int _successes;
    private ScmRegionRoute? _active;
    private const int MaxSwitches = 3;

    internal sealed record Observation(ScmRegionRoute Route, int Revision, ScmOAuthOptions? Options)
    {
        internal bool Domestic => IsDomesticRoute(Route);
    }

    internal Observation? Capture()
    {
        lock (_gate)
            return _active is null ? null : new(_active, _revision,
                _startup is { IsCompletedSuccessfully: true } ready ? ready.Result.Options : null);
    }

    private bool Current(Observation observed) => !Stopped && observed.Revision == _revision &&
        ReferenceEquals(observed.Route, _active);

    private void ClearStreak()
    {
        _failures.Clear();
        _successes++;
    }

    internal void RuntimeSuccess(Observation observed)
    {
        lock (_gate)
            if (Current(observed)) ClearStreak();
    }

    private int _revision;

    private void Log(string rule, int failures, long elapsed) =>
        ScmRegionDiagnostics.Write($"rule={rule} failures={failures} probeMs={elapsed}", Diagnostic);

    private void ResetRuntimeTracking()
    {
        _revision++;
        _failures.Clear();
        if (_reason is "runtimeDomestic" or "runtimeOverseas") _reason = null;
    }

    internal static bool CountRealtime(Exception error, int status)
    {
        if (status is 401 or 403) return false;
        for (Exception? e = error; e is not null; e = e.InnerException)
            if (e is HttpRequestException { StatusCode: HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden })
                return false;
        return true;
    }

    internal static bool TransportFailure(Exception error) =>
        error is HttpRequestException { StatusCode: null } or IOException or TimeoutException or OperationCanceledException;

    internal Observation? ResourceRoute(Uri? uri)
    {
        if (uri is not { IsAbsoluteUri: true } || Capture() is not { Options: { } options } observed) return null;
        // Ticket errors are reported once by the realtime attempt, after disconnect.
        return options.ResourceServerBaseUri.IsBaseOf(uri) &&
            uri.AbsolutePath != options.WebSocketTicketEndpoint.AbsolutePath &&
            !uri.AbsolutePath.StartsWith("/oauth", StringComparison.OrdinalIgnoreCase) ? observed : null;
    }

    internal async Task RuntimeFailureAsync(Observation observed)
    {
        if (Policy is not { } policy) return;
        int successes;
        bool toDomestic;
        lock (_gate)
        {
            if (!_automatic || _switches >= MaxSwitches || !Current(observed)) return;
            toDomestic = !_domestic && observed.Route.ApiBaseUri == policy.Settings.ApiBaseUri;
            if (!toDomestic && observed.Route.Source != "runtime-domestic") return;
            var now = Now;
            var window = RealtimeTakeoverHint.Window;
            if (_lastProbe is { } last && now - last < window) return;
            while (_failures.TryPeek(out var oldest) && now - oldest >= window) _failures.Dequeue();
            // A fixed two-second interval starts at the first failure. Parallel requests
            // in that interval share one event; continuous failures cannot extend it forever.
            if (_failures.Count > 0 && now - _failures.Last() < TimeSpan.FromSeconds(2)) return;
            _failures.Enqueue(now);
            if (_failures.Count < RealtimeTakeoverHint.Threshold) return;
            _failures.Clear();
            if (Read().ScmRouteMode != "auto") return;
            _lastProbe = now;
            successes = _successes;
        }

        // Never tear down the realtime client inline on its own failure callback.
        await Task.Yield();
        var token = _lifetime.Token;
        var watch = Stopwatch.StartNew();
        const int count = RealtimeTakeoverHint.Threshold;
        var source = toDomestic ? "runtime-domestic" : "runtime-overseas";
        try
        {
            var reachable = await policy.Reachable(toDomestic, token).ConfigureAwait(false);
            var ms = watch.ElapsedMilliseconds;
            if (!reachable)
            {
                Log(source + "-unreachable", count, ms);
                return;
            }
            lock (_gate)
                if (!Current(observed) || successes != _successes) return;
            var route = await policy.Resolve(source, token, _ => { }).ConfigureAwait(false);
            var options = ScmOAuthOptions.Create(policy.Settings, route);
            if (await policy.Reachable(!toDomestic, token).ConfigureAwait(false))
            {
                Log(source + "-recovered", count, watch.ElapsedMilliseconds);
                return;
            }
            ms = watch.ElapsedMilliseconds;
            lock (_gate)
            {
                if (!Current(observed) || successes != _successes ||
                    Read(requireAccessible: true).ScmRouteMode != "auto") return;
                _switches++;
                // Keep the probe start time for both directions.
                _redetectedDomestic = null;
                _startup = Task.FromResult((route, options));
                SetActive(route);
                ScmWebsiteRouting.SetActive(route);
            }
            Log(source, count, ms);
            RuntimeChanged?.Invoke();
        }
        catch (OperationCanceledException) when (Stopped) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or HttpRequestException
            or TimeoutException or OperationCanceledException)
        {
            Log(source + "-failed", count, watch.ElapsedMilliseconds);
        }
    }
}
