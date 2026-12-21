using System.Diagnostics;
using System.Net.Sockets;
using System.Text;
using StarBridge.HostRuntime.Auth;

internal static class LoopbackCallbackListenerTests
{
    private const string State = "loopback-test-state";
    private const string Callback = "/oauth/callback?state=loopback-test-state&code=loopback-test-code";

    internal static async Task ClosedEmptyConnection()
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        using (var stray = await Connect(listener, budget.Token)) { }
        await Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        Check((await callback).Code == "loopback-test-code", "Closed preconnect ended sign-in.");
    }

    internal static async Task SilentOpenConnection()
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        using var stray = await Connect(listener, budget.Token);
        var elapsed = Stopwatch.StartNew();
        // Keep the first connection open until after the real callback completes.
        var response = Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        try
        {
            Check((await callback.WaitAsync(TimeSpan.FromSeconds(12))).Code == "loopback-test-code",
                "Silent preconnect lost the callback code.");
            await response.WaitAsync(TimeSpan.FromSeconds(2));
            Check(elapsed.Elapsed < TimeSpan.FromSeconds(12), "Silent preconnect consumed the caller's budget.");
        }
        finally
        {
            budget.Cancel();
            stray.Dispose();
            try { await response; } catch (Exception e) when (e is OperationCanceledException or IOException or SocketException) { }
            try { await callback; } catch (OperationCanceledException) { }
        }
    }

    internal static Task FaviconBeforeCallback() => StrayBeforeCallback("GET /favicon.ico HTTP/1.1\r\n\r\n");
    internal static Task NonGetBeforeCallback() => StrayBeforeCallback($"POST {Callback} HTTP/1.1\r\n\r\n");
    internal static Task MalformedBeforeCallback() => StrayBeforeCallback("not-an-http-request\r\n\r\n");

    private static async Task StrayBeforeCallback(string request)
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        await Send(listener, request, budget.Token);
        await Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        Check((await callback).Code == "loopback-test-code", "Stray request ended sign-in.");
    }

    internal static async Task StateMismatch()
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        var response = await Send(listener, "GET /oauth/callback?state=wrong&code=unused HTTP/1.1\r\n\r\n", budget.Token);
        Check(response.Contains("HTTP/1.1 200 OK", StringComparison.Ordinal), "Missing failure response.");
        Check(response.Contains("SCM 授权失败", StringComparison.Ordinal), "Expected failure page.");
        Check(!callback.IsCompleted, "State mismatch ended sign-in.");
        await Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        Check((await callback).Code == "loopback-test-code", "Accepted the wrong-state code.");
    }

    internal static Task DisconnectedWrongState() => DisconnectedCallback(wrongState: true);
    internal static Task DisconnectedSuccess() => DisconnectedCallback(wrongState: false);

    private static async Task DisconnectedCallback(bool wrongState)
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        using (var client = await Connect(listener, budget.Token))
        {
            var target = wrongState ? "/oauth/callback?state=wrong&code=unused" : Callback;
            await client.GetStream().WriteAsync(Encoding.ASCII.GetBytes($"GET {target} HTTP/1.1\r\n\r\n"), budget.Token);
            client.Client.Shutdown(SocketShutdown.Send);
        }
        if (wrongState) await Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        Check((await callback).Code == "loopback-test-code", "Disconnected browser ended authorization.");
    }

    internal static async Task ResponseWriteFailures()
    {
        foreach (var error in new Exception[] { new IOException(), new SocketException(), new ObjectDisposedException("fixture") })
        foreach (var success in new[] { false, true })
        {
            using var stream = new FailedResponseStream(error);
            await LoopbackCallbackListener.TryWriteResponseAsync(stream, success, CancellationToken.None, null);
            using var cancelled = new CancellationTokenSource();
            cancelled.Cancel();
            try
            {
                await LoopbackCallbackListener.TryWriteResponseAsync(stream, success, cancelled.Token, null);
                throw new InvalidOperationException("Response failure swallowed caller cancellation.");
            }
            catch (OperationCanceledException) when (cancelled.IsCancellationRequested) { }
        }
    }

    private sealed class FailedResponseStream(Exception error) : MemoryStream
    {
        public override ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken token = default) =>
            ValueTask.FromException(error);
    }

    internal static Task HeadBeforeCallback() => StrayBeforeCallback($"HEAD {Callback} HTTP/1.1\r\n\r\n");

    internal static Task MissingCodeBeforeCallback() => IncompleteBeforeCallback("?state=loopback-test-state");
    internal static Task WrongStateCodeBeforeCallback() => IncompleteBeforeCallback("?state=wrong&code=wrong-code");
    internal static Task MissingStateBeforeCallback() => IncompleteBeforeCallback("?code=wrong-code");

    private static async Task IncompleteBeforeCallback(string query)
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        var response = await Send(listener, $"GET /oauth/callback{query} HTTP/1.1\r\n\r\n", budget.Token);
        Check(response.Contains("SCM 授权失败", StringComparison.Ordinal), "Expected failure page.");
        Check(!callback.IsCompleted && listener.SawIncompleteCallback, "Incomplete request must keep waiting.");
        await Send(listener, $"GET {Callback} HTTP/1.1\r\n\r\n", budget.Token);
        Check((await callback).Code == "loopback-test-code", "Incomplete request supplied the accepted code.");
    }

    internal static Task CancelWhileAccepting() => CancelWhileWaiting(silentConnection: false);
    internal static Task CancelWhileReading() => CancelWhileWaiting(silentConnection: true);

    private static async Task CancelWhileWaiting(bool silentConnection)
    {
        await using var listener = LoopbackCallbackListener.Start("/oauth/callback");
        using var budget = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var callback = listener.WaitForCallbackAsync(State, budget.Token);
        using var stray = silentConnection ? await Connect(listener, budget.Token) : null;
        budget.Cancel();
        try { await callback.WaitAsync(TimeSpan.FromSeconds(2)); }
        catch (OperationCanceledException) when (budget.IsCancellationRequested) { return; }
        throw new InvalidOperationException("Caller cancellation did not end sign-in.");
    }

    private static async Task<TcpClient> Connect(LoopbackCallbackListener listener, CancellationToken token)
    {
        var client = new TcpClient();
        try
        {
            await client.ConnectAsync(listener.RedirectUri.Host, listener.RedirectUri.Port, token);
            return client;
        }
        catch { client.Dispose(); throw; }
    }

    private static async Task<string> Send(LoopbackCallbackListener listener, string request, CancellationToken token)
    {
        using var client = await Connect(listener, token);
        await using var stream = client.GetStream();
        await stream.WriteAsync(Encoding.ASCII.GetBytes(request), token);
        using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);
        return await reader.ReadToEndAsync(token);
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
