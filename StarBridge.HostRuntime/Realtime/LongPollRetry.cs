using System.Net.Sockets;

namespace StarBridge.HostRuntime.Realtime;

// One instance per logical wait, including compatibility or authentication replays.
internal sealed class LongPollRetry(Action<string> reopening)
{
    private bool _used;

    internal async Task<T> ReadAsync<T>(Func<CancellationToken, Task<T>> read, CancellationToken caller,
        TimeSpan timeout, Func<TimeSpan>? remaining = null)
    {
        while (true)
        {
            caller.ThrowIfCancellationRequested();
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(caller);
            deadline.CancelAfter(timeout);
            try { return await read(deadline.Token).ConfigureAwait(false); }
            catch (Exception error)
            {
                caller.ThrowIfCancellationRequested();
                if (_used || Reason(error, deadline.IsCancellationRequested) is not { } reason) throw;
                // A timeout that consumed the whole remaining budget cannot be retried.
                if (remaining is not null && deadline.IsCancellationRequested) throw;
                _used = true;
                reopening(reason);
                if (remaining is not null)
                {
                    // Measured after the callback, so its own time counts against the budget.
                    timeout = remaining();
                    if (timeout <= TimeSpan.Zero) throw;
                }
            }
        }
    }

    private static string? Reason(Exception error, bool expired)
    {
        if (error is OperationCanceledException)
            return expired || error.InnerException is TimeoutException ? "ReadTimeout" : null;
        if (error is HttpRequestException http)
        {
            if (http.StatusCode is not null) return null;
            if (http.HttpRequestError is HttpRequestError.ConnectionError or HttpRequestError.ResponseEnded
                or HttpRequestError.SecureConnectionError) return http.HttpRequestError.ToString();
        }
        for (var inner = error.InnerException; inner is not null; inner = inner.InnerException)
            if (inner is SocketException socket && socket.SocketErrorCode is SocketError.ConnectionReset
                or SocketError.ConnectionAborted or SocketError.TimedOut) return socket.SocketErrorCode.ToString();
        return null;
    }
}
