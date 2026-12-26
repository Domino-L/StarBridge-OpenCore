using System.Net;
using System.Net.Http;

namespace StarBridge.HostRuntime.Auth;

/// <summary>SCM answered with a redirect to a foreign host (an interception page).
/// The 503 status keeps every existing "unavailable, may retry" branch.</summary>
internal sealed class ScmUpstreamBlockedException(string redirectHost)
    : ScmApiUnavailableException("SCM upstream is blocked.", HttpStatusCode.ServiceUnavailable)
{
    internal string RedirectHost { get; } = redirectHost;

    /// <summary>True when nothing was sent because the origin is still cooling down.</summary>
    internal bool Local { get; init; }

    /// <summary>For a local failure: how long the brake still stays closed.</summary>
    internal TimeSpan RetryAfter { get; init; }

    internal static ScmUpstreamBlockedException? Find(Exception? error)
    {
        for (; error is not null; error = error.InnerException)
            if (error is ScmUpstreamBlockedException blocked) return blocked;
        return null;
    }
}

// One brake per SCM origin and direction: the 12-22 outage redirected every GET while
// PUT and POST kept working. Memory only: a restart may try again at once.
internal sealed class ScmBlockGate
{
    internal static readonly ScmBlockGate Shared = new();
    private static readonly double[] Steps = [15, 30, 60];

    internal TimeProvider Clock { get; init; } = TimeProvider.System;
    internal Func<double> Jitter { get; init; } = Random.Shared.NextDouble;
    internal IReadOnlySet<string> TrustedHosts { get; set; } = new HashSet<string>
    { "scm.flowcld.com", "scmk.flowcld.com", "scms.flowcld.com", "origin.flowcld.top", "flowcld.xyz" };

    private sealed class Cooldown
    {
        internal required string Host, RedirectHost;
        internal int Step;
        internal long RetryAt;
        internal object? Trial;
        internal int Suppressed;
    }

    private readonly object _gate = new();
    private readonly Dictionary<string, Cooldown> _origins = new(StringComparer.Ordinal);

    /// <summary>The failure this kind of request to this origin would get now, or null.</summary>
    internal ScmUpstreamBlockedException? Cooling(Uri uri, HttpMethod method)
    {
        lock (_gate)
            return _origins.TryGetValue(Key(uri, method), out var state) && Closed(state) ? Failure(state) : null;
    }

    internal async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,
        Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send, CancellationToken token)
    {
        if (request.RequestUri is not { IsAbsoluteUri: true } uri) return await send(request, token).ConfigureAwait(false);
        var origin = Key(uri, request.Method);
        var trial = Enter(origin);
        HttpResponseMessage? response = null;
        string? redirectHost;
        try
        {
            response = await send(request, token).ConfigureAwait(false);
            // The address is remote input: a failure to read it must also free the trial.
            redirectHost = RedirectHost(uri, response);
        }
        catch
        {
            response?.Dispose();
            // A cancelled or timed-out read says nothing about SCM: the next request may try at once.
            if (trial is not null) Abandon(origin, trial, cool: !token.IsCancellationRequested);
            throw;
        }
        if (redirectHost is null)
        {
            if (trial is not null) Clear(origin, trial);
            return response;
        }
        var status = (int)response.StatusCode;
        response.Dispose();
        var wait = Block(origin, uri, redirectHost, trial);
        ScmAuthDiagnostics.Write(
            request.Headers.TryGetValues(ScmAuthDiagnostics.CorrelationHeader, out var ids) ? ids.First() : "missing",
            "http-response", "blocked",
            $"method={request.Method.Method} status={status} host={SafeHost(Host(uri))} redirectHost={SafeHost(redirectHost)} waitSeconds={wait}");
        throw new ScmUpstreamBlockedException(redirectHost);
    }

    private static string Key(Uri uri, HttpMethod method) =>
        $"{(method == HttpMethod.Get || method == HttpMethod.Head ? "read" : "write")} {uri.Scheme}://{Host(uri)}:{uri.Port}";

    // IdnHost throws for some hosts that Uri itself accepts, such as "xn--" with a non-ASCII letter.
    private static string Host(Uri uri)
    {
        try { return uri.IdnHost; }
        catch (UriFormatException) { return uri.Host; }
    }

    private bool Closed(Cooldown state) => state.Trial is not null || Clock.GetTimestamp() < state.RetryAt;

    private ScmUpstreamBlockedException Failure(Cooldown state)
    {
        // While a trial is out its answer is due shortly; look again in a second.
        var seconds = Math.Max(1d, (state.RetryAt - Clock.GetTimestamp()) / (double)Clock.TimestampFrequency);
        return new(state.RedirectHost) { Local = true, RetryAfter = TimeSpan.FromSeconds(seconds) };
    }

    // Null: the origin is open. Otherwise the caller owns the only trial.
    private object? Enter(string origin)
    {
        string host;
        int suppressed;
        object trial;
        lock (_gate)
        {
            if (!_origins.TryGetValue(origin, out var state)) return null;
            if (Closed(state))
            {
                state.Suppressed++;
                throw Failure(state);
            }
            state.Trial = trial = new();
            (host, suppressed, state.Suppressed) = (state.Host, state.Suppressed, 0);
        }
        LogSuppressed(host, suppressed);
        return trial;
    }

    private void Abandon(string origin, object trial, bool cool)
    {
        lock (_gate)
        {
            if (!_origins.TryGetValue(origin, out var state) || state.Trial != trial) return;
            state.Trial = null;
            if (cool) Cool(state);
        }
    }

    private void Clear(string origin, object trial)
    {
        Cooldown state;
        lock (_gate)
        {
            if (!_origins.TryGetValue(origin, out state!) || state.Trial != trial) return;
            _origins.Remove(origin);
        }
        LogSuppressed(state.Host, state.Suppressed);
    }

    private int Block(string origin, Uri uri, string redirectHost, object? trial)
    {
        lock (_gate)
        {
            if (!_origins.TryGetValue(origin, out var state))
            {
                _origins[origin] = state = new() { Host = Host(uri), RedirectHost = redirectHost };
                Cool(state);
            }
            else if (trial is not null && state.Trial == trial)
            {
                state.Trial = null;
                state.RedirectHost = redirectHost;
                state.Step = Math.Min(state.Step + 1, Steps.Length - 1);
                Cool(state);
            }
            // Sent before the brake closed: the same block, not a longer one.
            else if (!Closed(state)) Cool(state);
            return Math.Max(1, (int)Math.Ceiling(
                (state.RetryAt - Clock.GetTimestamp()) / (double)Clock.TimestampFrequency));
        }
    }

    private void Cool(Cooldown state)
    {
        var factor = 0.8d + 0.4d * Math.Clamp(Jitter(), 0d, 1d);
        var seconds = Math.Min(Steps[^1], Steps[state.Step] * factor);
        state.RetryAt = Clock.GetTimestamp() + (long)(seconds * Clock.TimestampFrequency);
    }

    private string? RedirectHost(Uri request, HttpResponseMessage response)
    {
        if ((int)response.StatusCode is not (301 or 302 or 303 or 307 or 308) ||
            response.Headers.Location is not { } location ||
            !Uri.TryCreate(request, location, out var target)) return null;
        var host = Host(target).TrimEnd('.');
        return host.Length == 0 || host.Equals(Host(request).TrimEnd('.'), StringComparison.OrdinalIgnoreCase) ||
            TrustedHosts.Contains(host, StringComparer.OrdinalIgnoreCase) ? null : host;
    }

    private static void LogSuppressed(string host, int count)
    {
        if (count > 0) ScmAuthDiagnostics.Write(ScmAuthDiagnostics.NewCorrelationId(), "http-response",
            "blocked-suppressed", $"host={SafeHost(host)} count={count}");
    }

    // The redirect host is remote input written to a line-based log.
    private static string SafeHost(string host) =>
        new(host.Where(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-').Take(100).ToArray());
}
