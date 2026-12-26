using System.Net.Http;
using System.Net.Sockets;
using System.Net.WebSockets;

namespace StarBridge.HostRuntime.Auth;

internal enum RealtimePhase { Ticket, Connect, HeartbeatSend, HeartbeatAck, Receive }

internal sealed class RealtimeAttempt(TimeProvider clock, int connectionAttempt, long? previousFailure,
    Action<string, string> write)
{
    private static readonly RealtimeFailureLimit Limit = new(TimeProvider.System,
        detail => ScmAuthDiagnostics.Write("realtime", "presence-websocket", "suppressed", detail));
    private readonly long _started = clock.GetTimestamp();
    private long? _ack;
    internal RealtimePhase Phase { get; set; }
    internal long? ConnectedAt { get; set; }
    internal long? FailedAt { get; set; }
    internal long? ReceiveFailedAt { get; set; }
    internal WebSocketCloseStatus? CloseStatus { get; set; }

    private long Ms(long start, long end) => (long)clock.GetElapsedTime(start, end).TotalMilliseconds;

    internal void Acknowledged()
    {
        var first = _ack is null;
        _ack = clock.GetTimestamp();
        if (first && previousFailure is long failure)
            write("recovered", $"attempt={connectionAttempt} downMs={Ms(failure, _ack.Value)}");
    }

    internal void Failed(Exception error, int attempt, long end, int handshakeStatus, TimeSpan delay)
    {
        if (!Limit.Allow(Phase, error.GetType())) return;
        write("reconnecting", RealtimeFailureDetail(Phase, error, attempt, Ms(_started, end),
            ConnectedAt is long connected ? Ms(connected, end) : 0,
            _ack is long ack ? Ms(ack, end) : -1, handshakeStatus, CloseStatus, (long)delay.TotalMilliseconds));
    }

    internal static string Name(RealtimePhase phase) => phase switch
    {
        RealtimePhase.Ticket => "ticket",
        RealtimePhase.Connect => "connect",
        RealtimePhase.HeartbeatSend => "heartbeat-send",
        RealtimePhase.HeartbeatAck => "heartbeat-ack",
        _ => "receive"
    };

    internal static string RealtimeFailureDetail(RealtimePhase phase, Exception error, int attempt,
        long elapsedMs, long connectedMs, long sinceAckMs, int handshakeStatus,
        WebSocketCloseStatus? closeStatus, long nextDelayMs)
    {
        HttpRequestError? http = null;
        int? status = null;
        WebSocketError? ws = null;
        SocketError? socket = null;
        for (Exception? cause = error; cause != null; cause = cause.InnerException)
        {
            if (cause is HttpRequestException request)
            {
                http ??= request.HttpRequestError;
                status ??= (int?)request.StatusCode;
            }
            if (cause is WebSocketException webSocket) ws ??= webSocket.WebSocketErrorCode;
            if (cause is SocketException transport) socket ??= transport.SocketErrorCode;
        }
        return $"exceptionType={error.GetType().Name} attempt={attempt} phase={Name(phase)} " +
            $"elapsedMs={elapsedMs} connectedMs={connectedMs} sinceAckMs={sinceAckMs} " +
            $"httpError={http?.ToString() ?? "None"} httpStatus={status ?? handshakeStatus} " +
            $"wsError={ws?.ToString() ?? "None"} socketError={socket?.ToString() ?? "None"} " +
            $"closeStatus={(int?)closeStatus ?? 0} nextDelayMs={nextDelayMs}";
    }
}

// Sliding window shared by client generations. Only overflow needs a one-shot timer,
// so the final summary is emitted even if the next connection stays healthy.
internal sealed class RealtimeFailureLimit(TimeProvider clock, Action<string> summarize)
{
    private static readonly TimeSpan Window = TimeSpan.FromSeconds(60);
    private readonly Dictionary<(RealtimePhase, Type), Bucket> _buckets = new();

    private sealed class Bucket
    {
        internal readonly Queue<long> Writes = new();
        internal int Count;
        internal ITimer? Timer;
    }

    internal bool Allow(RealtimePhase phase, Type type)
    {
        lock (_buckets)
        {
            var now = clock.GetTimestamp();
            var key = (phase, type);
            if (!_buckets.TryGetValue(key, out var bucket)) _buckets[key] = bucket = new();
            while (bucket.Writes.TryPeek(out var oldest) && clock.GetElapsedTime(oldest, now) >= Window)
                bucket.Writes.Dequeue();
            if (bucket.Writes.Count < 10)
            {
                bucket.Writes.Enqueue(now);
                return true;
            }
            bucket.Count++;
            bucket.Timer ??= clock.CreateTimer(_ =>
            {
                int count;
                lock (_buckets)
                {
                    count = bucket.Count;
                    bucket.Count = 0;
                    bucket.Timer?.Dispose();
                    bucket.Timer = null;
                }
                summarize($"count={count} phase={RealtimeAttempt.Name(phase)} exceptionType={type.Name}");
            }, null, Window - clock.GetElapsedTime(bucket.Writes.Peek(), now), Timeout.InfiniteTimeSpan);
            return false;
        }
    }
}
