using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Net.WebSockets;
using StarBridge.HostRuntime.Auth;

internal static class RealtimeDiagnosticTests
{
    private const string UnsafeMessage = "wss://example.invalid/path?ticket=FAKE_ONLY Bearer dummy.payload.sample";

    private static void Check(bool ok, string reason)
    {
        if (!ok) throw new InvalidOperationException(reason);
    }

    private static string Detail(Exception error, RealtimePhase phase, int status = 0,
        WebSocketCloseStatus? close = null)
    {
        var detail = RealtimeAttempt.RealtimeFailureDetail(phase, error, 3, 12345, 0, -1, status, close, 4500);
        foreach (var forbidden in new[] { "://", "example.invalid", "ticket=", "FAKE_ONLY", "Bearer", "dummy.payload.sample" })
            Check(!detail.Contains(forbidden, StringComparison.OrdinalIgnoreCase), "Unsafe failure detail");
        return detail;
    }

    internal static Task Timing()
    {
        Check(Detail(new TimeoutException(UnsafeMessage), RealtimePhase.HeartbeatAck) ==
            "exceptionType=TimeoutException attempt=3 phase=heartbeat-ack elapsedMs=12345 connectedMs=0 " +
            "sinceAckMs=-1 httpError=None httpStatus=0 wsError=None socketError=None closeStatus=0 nextDelayMs=4500",
            "Timeout fields");
        Check(Detail(new OperationCanceledException(UnsafeMessage), RealtimePhase.HeartbeatSend)
            .StartsWith("exceptionType=OperationCanceledException attempt=3 phase=heartbeat-send "), "Cancellation");
        return Task.CompletedTask;
    }

    internal static Task Http()
    {
        foreach (var status in new[] { 401, 403, 503 })
        {
            var http = new HttpRequestException(HttpRequestError.HttpProtocolError, UnsafeMessage, null, (HttpStatusCode)status);
            Check(Detail(http, RealtimePhase.Ticket).Contains($"phase=ticket elapsedMs=12345 connectedMs=0 sinceAckMs=-1 httpError=HttpProtocolError httpStatus={status} "), "Ticket HTTP");
            var refusal = new WebSocketException(WebSocketError.NotAWebSocket, UnsafeMessage);
            Check(Detail(refusal, RealtimePhase.Connect, status).Contains($"httpStatus={status} wsError=NotAWebSocket "), "Handshake");
        }
        var tls = new HttpRequestException(HttpRequestError.SecureConnectionError, UnsafeMessage);
        Check(Detail(new WebSocketException(WebSocketError.Faulted, UnsafeMessage, tls), RealtimePhase.Connect)
            .Contains("httpError=SecureConnectionError httpStatus=0 wsError=Faulted "), "Nested TLS");
        return Task.CompletedTask;
    }

    internal static Task Transport()
    {
        foreach (var code in new[] { SocketError.ConnectionReset, SocketError.HostNotFound })
        {
            var inner = new IOException(UnsafeMessage, new SocketException((int)code));
            var http = new HttpRequestException(code == SocketError.HostNotFound
                ? HttpRequestError.NameResolutionError : HttpRequestError.ConnectionError, UnsafeMessage, inner);
            var ws = new WebSocketException(WebSocketError.ConnectionClosedPrematurely, UnsafeMessage, http);
            var detail = Detail(ws, RealtimePhase.Receive);
            Check(detail.Contains($"wsError=ConnectionClosedPrematurely socketError={code} "), "Socket cause");
            if (code == SocketError.HostNotFound) Check(detail.Contains("httpError=NameResolutionError "), "DNS");
        }
        Check(Detail(new WebSocketException(UnsafeMessage), RealtimePhase.Receive,
            close: WebSocketCloseStatus.PolicyViolation).Contains("phase=receive ") &&
            Detail(new WebSocketException(UnsafeMessage), RealtimePhase.Receive,
            close: WebSocketCloseStatus.PolicyViolation).Contains("closeStatus=1008 "), "Close frame");
        return Task.CompletedTask;
    }

    internal static Task Rate()
    {
        var clock = new CelebrationTestClock();
        var lines = new List<string>();
        var limit = new RealtimeFailureLimit(clock, detail => lines.Add("suppressed " + detail));
        for (var i = 0; i < 11; i++)
            if (limit.Allow(RealtimePhase.Receive, typeof(WebSocketException))) lines.Add("reconnecting");
        Check(lines.Count == 10, "Ten writes");
        Check(limit.Allow(RealtimePhase.Connect, typeof(WebSocketException)) &&
            limit.Allow(RealtimePhase.Receive, typeof(TimeoutException)), "Independent buckets");
        clock.Advance(TimeSpan.FromSeconds(59));
        Check(lines.Count == 10, "Early summary");
        clock.Advance(TimeSpan.FromSeconds(1));
        Check(lines.Count == 11 && lines.Last() == "suppressed count=1 phase=receive exceptionType=WebSocketException",
            "Missing summary");
        Check(limit.Allow(RealtimePhase.Receive, typeof(WebSocketException)), "Window did not reopen");
        for (var i = 0; i < 12; i++) limit.Allow(RealtimePhase.Receive, typeof(WebSocketException));
        clock.Advance(TimeSpan.FromMinutes(1));
        Check(lines.Count == 12 && lines.Last().StartsWith("suppressed count=3 "), "Overflow aggregation");
        return Task.CompletedTask;
    }

    internal static Task Recovery()
    {
        var clock = new CelebrationTestClock();
        var lines = new List<string>();
        void Write(string outcome, string detail) => lines.Add(outcome + " " + detail);
        new RealtimeAttempt(clock, 1, null, Write).Acknowledged();
        var failed = clock.GetTimestamp();
        clock.Advance(TimeSpan.FromSeconds(2));
        var attempt = new RealtimeAttempt(clock, 2, failed, Write);
        clock.Advance(TimeSpan.FromMilliseconds(150));
        attempt.ConnectedAt = clock.GetTimestamp();
        clock.Advance(TimeSpan.FromMilliseconds(30));
        attempt.Acknowledged();
        clock.Advance(TimeSpan.FromSeconds(15));
        attempt.Acknowledged();
        Check(lines.SequenceEqual(new[] { "recovered attempt=2 downMs=2180" }), "First ACK only");
        return Task.CompletedTask;
    }
}
