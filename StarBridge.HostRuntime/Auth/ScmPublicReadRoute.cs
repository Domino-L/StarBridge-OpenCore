using System.Net;

namespace StarBridge.HostRuntime.Auth;

// One cooldown per public reader in this process. The account route and the
// caller's admission, quota and overall deadline belong to the logical read.
internal sealed class ScmPublicReadRoute(string reader, TimeProvider time)
{
    internal static readonly ScmPublicReadRoute Catalog = new("catalog", TimeProvider.System);
    internal static readonly ScmPublicReadRoute ExecHangar = new("exec-hangar", TimeProvider.System);
    private static readonly TimeSpan Cooldown = TimeSpan.FromMinutes(10);
    private readonly object _gate = new();
    private long? _failedAt;

    internal async Task<T> ReadAsync<T>(HttpClient http, Uri overseas, Uri? domestic, string path,
        Func<HttpResponseMessage, CancellationToken, Task<T>> read, TimeSpan timeout,
        CancellationToken deadline, Func<bool>? canRetry = null)
    {
        long? observed;
        lock (_gate)
        {
            observed = _failedAt;
            if (observed is long at && time.GetElapsedTime(at) < Cooldown) domestic = null;
        }

        async Task<T> Attempt(Uri origin, CancellationToken token, bool recovering = false)
        {
            using var response = await http.GetAsync(new Uri(origin, path), HttpCompletionOption.ResponseHeadersRead, token);
            var value = await read(response, token);
            if (recovering)
            {
                lock (_gate)
                {
                    // A concurrent read may already have recovered or started a new window.
                    if (_failedAt == observed)
                    {
                        _failedAt = null;
                        Log("domestic-ok", overseas, origin, $"status={(int)response.StatusCode}");
                    }
                }
            }
            return value;
        }

        if (domestic is not { IsAbsoluteUri: true, Scheme: "https", UserInfo: "", Query: "", Fragment: "" } ||
            domestic == overseas)
            return await Attempt(overseas, deadline);

        try
        {
            // Reserve half of the original deadline for overseas on a stalled connection or body.
            using var first = CancellationTokenSource.CreateLinkedTokenSource(deadline);
            first.CancelAfter(timeout / 2);
            return await Attempt(domestic, first.Token, observed.HasValue);
        }
        catch (Exception error) when (Retryable(error))
        {
            deadline.ThrowIfCancellationRequested();
            if (canRetry?.Invoke() == false) throw new OperationCanceledException();
            lock (_gate)
            {
                // Another in-flight read may have just recovered. Its success
                // must not hide this later failure or extend an active window.
                if (_failedAt is null || _failedAt == observed)
                {
                    _failedAt = time.GetTimestamp();
                    var reason = error is HttpRequestException { StatusCode: { } status }
                        ? $"status={(int)status}" : $"exceptionType={error.GetType().Name}";
                    Log("fallback", domestic, overseas, reason);
                }
            }
        }
        return await Attempt(overseas, deadline);
    }

    private static bool Retryable(Exception error) => error switch
    {
        HttpRequestException { StatusCode: { } status } => status == HttpStatusCode.NotFound || (int)status is >= 500 and <= 599,
        HttpRequestException or IOException or TimeoutException or OperationCanceledException => true,
        _ => false
    };

    private void Log(string outcome, Uri from, Uri to, string reason) =>
        ScmAuthDiagnostics.Write(ScmAuthDiagnostics.NewCorrelationId(), "public-read-route", outcome,
            $"reader={reader} from={from.Host} to={to.Host} {reason}");
}
