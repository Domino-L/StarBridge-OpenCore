using System.Net;
using System.Net.Sockets;
using System.Text;

namespace StarBridge.HostRuntime.Auth;

public sealed record OAuthCallback(string Code);

public sealed class LoopbackCallbackListener : IAsyncDisposable
{
    private const int MaximumRequestLineBytes = 8192;
    private const int MaximumRequestHeadersBytes = 32768;
    private readonly TcpListener _listener;
    private readonly string _callbackPath;
    private bool _completed;

    private LoopbackCallbackListener(TcpListener listener, string callbackPath)
    {
        _listener = listener;
        _callbackPath = callbackPath;
        RedirectUri = new Uri($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}{callbackPath}");
    }

    public Uri RedirectUri { get; }
    // Only the last request on the callback path counts; unrelated paths leave this unchanged.
    public bool SawIncompleteCallback { get; private set; }

    public static LoopbackCallbackListener Start(string callbackPath)
    {
        if (string.IsNullOrWhiteSpace(callbackPath) || !callbackPath.StartsWith('/'))
        {
            throw new ArgumentException("OAuth callback path must be absolute.", nameof(callbackPath));
        }

        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start(4);
        return new LoopbackCallbackListener(listener, callbackPath);
    }

    public async Task<OAuthCallback> WaitForCallbackAsync(string expectedState, CancellationToken cancellationToken,
        string? correlationId = null)
    {
        if (_completed)
        {
            throw new InvalidOperationException("OAuth callback listener can only be consumed once.");
        }

        _completed = true;
        while (true)
        {
            using var client = await _listener.AcceptTcpClientAsync(cancellationToken);
            if (client.Client.RemoteEndPoint is not IPEndPoint remote || !IPAddress.IsLoopback(remote.Address))
            {
                throw new InvalidOperationException("OAuth callback was not received from loopback.");
            }

            await using var stream = client.GetStream();
            using var requestBudget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            requestBudget.CancelAfter(TimeSpan.FromSeconds(5));
            Dictionary<string, string> query;
            try
            {
                // A speculative connection must not consume the whole sign-in budget.
                var requestLine = await ReadRequestLineAsync(stream, requestBudget.Token);
                await ConsumeRequestHeadersAsync(stream, requestBudget.Token);
                var parts = requestLine.Split(' ', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length != 3 ||
                    (parts[2] != "HTTP/1.1" && parts[2] != "HTTP/1.0"))
                {
                    continue;
                }

                if (!Uri.TryCreate(RedirectUri, parts[1], out var requestUri) ||
                    !requestUri.IsLoopback ||
                    requestUri.Port != RedirectUri.Port ||
                    !requestUri.AbsolutePath.Equals(_callbackPath, StringComparison.Ordinal))
                {
                    continue;
                }

                SawIncompleteCallback = false;
                if (!parts[0].Equals("GET", StringComparison.Ordinal))
                {
                    continue;
                }
                query = ParseQuery(requestUri.Query);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                continue;
            }
            catch (Exception stray) when (stray is IOException or SocketException or InvalidOperationException or UriFormatException)
            {
                cancellationToken.ThrowIfCancellationRequested();
                // Empty, disconnected or malformed requests are unrelated to sign-in.
                continue;
            }

            cancellationToken.ThrowIfCancellationRequested();
            // Only a matching state with an authorization result is terminal.
            if (!query.TryGetValue("state", out var state) || !state.Equals(expectedState, StringComparison.Ordinal))
            {
                SawIncompleteCallback = true;
                ScmAuthDiagnostics.Write(correlationId ?? "", "callback-ignored", "ignored",
                    string.IsNullOrEmpty(state) ? "reason=state-missing" : "reason=state-mismatch");
                await TryWriteResponseAsync(stream, false, cancellationToken, correlationId);
                continue;
            }

            if (query.TryGetValue("error", out var error))
            {
                await TryWriteResponseAsync(stream, false, cancellationToken, correlationId);
                if (error.Equals("access_denied", StringComparison.OrdinalIgnoreCase))
                    throw new OAuthAuthorizationDeniedException();
                throw new OAuthCallbackIncompleteException();
            }

            if (!query.TryGetValue("code", out var code) || string.IsNullOrWhiteSpace(code))
            {
                SawIncompleteCallback = true;
                ScmAuthDiagnostics.Write(correlationId ?? "", "callback-ignored", "ignored", "reason=code-missing");
                await TryWriteResponseAsync(stream, false, cancellationToken, correlationId);
                continue;
            }

            await TryWriteResponseAsync(stream, true, cancellationToken, correlationId);
            return new OAuthCallback(code);
        }
    }

    public ValueTask DisposeAsync()
    {
        _listener.Stop();
        return ValueTask.CompletedTask;
    }

    private static async Task<string> ReadRequestLineAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var bytes = new List<byte>();
        var buffer = new byte[1];
        while (bytes.Count < MaximumRequestLineBytes)
        {
            if (await stream.ReadAsync(buffer, cancellationToken) == 0 || buffer[0] == (byte)'\n')
            {
                break;
            }
            if (buffer[0] != (byte)'\r')
            {
                bytes.Add(buffer[0]);
            }
        }

        if (bytes.Count == 0 || bytes.Count >= MaximumRequestLineBytes)
        {
            throw new InvalidOperationException("OAuth callback request was invalid.");
        }
        return Encoding.ASCII.GetString(bytes.ToArray());
    }

    private static async Task ConsumeRequestHeadersAsync(NetworkStream stream, CancellationToken cancellationToken)
    {
        var buffer = new byte[1];
        var totalBytes = 0;
        var lineBytes = 0;
        while (totalBytes < MaximumRequestHeadersBytes)
        {
            if (await stream.ReadAsync(buffer, cancellationToken) == 0)
            {
                throw new InvalidOperationException("OAuth callback request headers were incomplete.");
            }

            totalBytes++;
            if (buffer[0] == (byte)'\n')
            {
                if (lineBytes == 0)
                {
                    return;
                }
                lineBytes = 0;
            }
            else if (buffer[0] != (byte)'\r')
            {
                lineBytes++;
            }
        }

        throw new InvalidOperationException("OAuth callback request headers were too large.");
    }

    private static Dictionary<string, string> ParseQuery(string query)
    {
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = pair.Split('=', 2);
            var name = Uri.UnescapeDataString(parts[0].Replace('+', ' '));
            values[name] = parts.Length == 2 ? Uri.UnescapeDataString(parts[1].Replace('+', ' ')) : "";
        }
        return values;
    }

    internal static async Task TryWriteResponseAsync(Stream stream, bool succeeded,
        CancellationToken cancellationToken, string? correlationId)
    {
        try
        {
            await WriteResponseAsync(stream, succeeded, cancellationToken);
        }
        catch (Exception exception) when (exception is IOException or SocketException or ObjectDisposedException)
        {
            cancellationToken.ThrowIfCancellationRequested();
            ScmAuthDiagnostics.Write(correlationId ?? "", "callback-response-write-failed", "failed");
        }
        cancellationToken.ThrowIfCancellationRequested();
    }

    private static async Task WriteResponseAsync(Stream stream, bool succeeded, CancellationToken cancellationToken)
    {
        var title = succeeded ? "SCM 授权成功" : "SCM 授权失败";
        var message = succeeded ? "可以关闭此页面并返回星海舰桥。" : "请返回星海舰桥后重试。";
        var body = $"<!doctype html><meta charset=\"utf-8\"><title>{title}</title><body style=\"font-family:sans-serif;padding:40px\"><h1>{title}</h1><p>{message}</p></body>";
        var bodyBytes = Encoding.UTF8.GetBytes(body);
        var headers = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n" +
            $"Content-Length: {bodyBytes.Length}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n");
        await stream.WriteAsync(headers, cancellationToken);
        await stream.WriteAsync(bodyBytes, cancellationToken);
        await stream.FlushAsync(cancellationToken);
    }
}
