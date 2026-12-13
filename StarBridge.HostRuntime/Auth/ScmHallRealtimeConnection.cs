using System.Net;
using System.Net.Http;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

internal sealed class ScmHallRealtimeConnection(
    Uri endpoint, bool inbox, bool trades, Func<CancellationToken, Task<string>> issueTicket,
    Func<IScmChatTransport> createTransport, Action<string, JsonElement> dispatch,
    TimeProvider? timeProvider = null, Action<string, string>? diagnosticSink = null)
{
    private readonly TimeProvider _clock = timeProvider ?? TimeProvider.System;
    private static readonly TimeSpan PingInterval = TimeSpan.FromSeconds(20);
    private static readonly TimeSpan PongTimeout = TimeSpan.FromSeconds(10);
    private static readonly TimeSpan SilenceLimit = TimeSpan.FromSeconds(60);
    // A refused ticket (signed out, missing scope, forbidden) is retried slowly instead of
    // giving up for the whole run (user feedback 11-23); a connection resets it.
    internal static readonly TimeSpan RefusalFirst = TimeSpan.FromMinutes(5);
    internal static readonly TimeSpan RefusalLimit = TimeSpan.FromMinutes(30);

    internal const string InboxSubscription = """{"type":"message-subscribe","content":"{}"}""";
    internal const string TradeSubscription = """{"type":"transaction-subscribe"}""";
    internal const string MarketSubscription = """{"type":"order-list-subscribe","content":"{\"type\":\"order-list-subscribe\",\"filter\":\"market\"}"}""";
    internal const string SelfSubscription = """{"type":"order-list-subscribe","content":"{\"type\":\"order-list-subscribe\",\"filter\":\"my-orders\"}"}""";

    private void Log(string phase, string detail = "")
    {
        if (diagnosticSink is null) ScmAuthDiagnostics.Write("realtime", "hall-websocket", phase, detail);
        else diagnosticSink(phase, detail);
    }

    internal async Task RunAsync(CancellationToken token)
    {
        var delay = TimeSpan.FromSeconds(2);
        var refusal = RefusalFirst;
        var failures = 0;
        while (!token.IsCancellationRequested)
        {
            var refused = false;
            try
            {
                using var timeout = new CancellationTokenSource(PongTimeout, _clock);
                using var connect = CancellationTokenSource.CreateLinkedTokenSource(token, timeout.Token);
                var ticket = await issueTicket(connect.Token).ConfigureAwait(false);
                var address = new UriBuilder(endpoint) { Query = "ticket=" + Uri.EscapeDataString(ticket) }.Uri;
                await using var transport = createTransport();
                await transport.ConnectAsync(address, connect.Token).ConfigureAwait(false);
                delay = TimeSpan.FromSeconds(2);
                refusal = RefusalFirst;
                failures = 0;
                Log("connected");
                dispatch("connected", default);
                await PumpAsync(transport, token).ConfigureAwait(false);
                Log("disconnected");
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { return; }
            catch (AccountBridgeHostException e) when (e.Code is "marketplace.sign_in_required" or
                       "marketplace.reauthorize_required" or "marketplace.forbidden")
            {
                refused = true;
                Refused(e.Code["marketplace.".Length..], e.HttpStatus, refusal);
            }
            catch (HttpRequestException e) when (e.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden)
            {
                refused = true;
                Refused(e.StatusCode == HttpStatusCode.Unauthorized ? "sign_in_required" : "forbidden", e.StatusCode, refusal);
            }
            catch (Exception e) when (e is WebSocketException or HttpRequestException or TimeoutException or
                       OperationCanceledException or AccountBridgeHostException or InvalidOperationException or IOException or JsonException)
            {
                Log("disconnected", $"attempt={++failures}");
            }
            finally { dispatch("disconnected", default); }

            try { await Task.Delay(refused ? refusal : delay, _clock, token).ConfigureAwait(false); }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { return; }
            if (refused) refusal = refusal * 2 < RefusalLimit ? refusal * 2 : RefusalLimit;
            else delay = TimeSpan.FromSeconds(Math.Min(30, delay.TotalSeconds * 1.5));
        }
    }

    // Reason and HTTP status only (status=200 means SCM's body code refused); never the ticket or a token.
    private void Refused(string reason, HttpStatusCode? status, TimeSpan retry)
    {
        Log("authorization-required", $"reason={reason}" + (status is { } code ? $" status={(int)code}" : "") +
            $" retryMinutes={(int)retry.TotalMinutes}");
        dispatch("authorization-required", default);
    }

    private async Task PumpAsync(IScmChatTransport transport, CancellationToken lifetime)
    {
        using var connection = CancellationTokenSource.CreateLinkedTokenSource(lifetime);
        var token = connection.Token;
        var lastReceived = _clock.GetTimestamp();
        var lastPing = lastReceived;
        var waitingForPong = true;
        Task<string?>? receive = null;
        async Task SendAsync(string text)
        {
            using var timeout = new CancellationTokenSource(PongTimeout, _clock);
            using var send = CancellationTokenSource.CreateLinkedTokenSource(token, timeout.Token);
            await transport.SendAsync(text, send.Token).ConfigureAwait(false);
        }
        try
        {
            if (inbox) await SendAsync(InboxSubscription).ConfigureAwait(false);
            if (trades)
            {
                await SendAsync(TradeSubscription).ConfigureAwait(false);
                await SendAsync(MarketSubscription).ConfigureAwait(false);
                await SendAsync(SelfSubscription).ConfigureAwait(false);
            }
            lastPing = _clock.GetTimestamp();
            await SendAsync("ping").ConfigureAwait(false);
            while (true)
            {
                token.ThrowIfCancellationRequested();
                var sincePing = _clock.GetElapsedTime(lastPing);
                var sinceFrame = _clock.GetElapsedTime(lastReceived);
                if (sinceFrame >= SilenceLimit)
                {
                    Log("silence-timeout");
                    throw new TimeoutException();
                }
                if (waitingForPong && sincePing >= PongTimeout)
                {
                    Log("heartbeat-timeout");
                    throw new TimeoutException();
                }
                if (sincePing >= PingInterval)
                {
                    lastPing = _clock.GetTimestamp();
                    waitingForPong = true;
                    await SendAsync("ping").ConfigureAwait(false);
                    sincePing = _clock.GetElapsedTime(lastPing);
                }
                receive ??= transport.ReceiveAsync(token);
                var heartbeat = (waitingForPong ? PongTimeout : PingInterval) - sincePing;
                var silence = SilenceLimit - sinceFrame;
                var next = heartbeat < silence ? heartbeat : silence;
                if (!receive.IsCompleted && next > TimeSpan.Zero)
                {
                    try { await receive.WaitAsync(next, _clock, token).ConfigureAwait(false); }
                    catch (TimeoutException) { continue; }
                }
                if (!receive.IsCompleted) continue;
                var text = await receive.ConfigureAwait(false);
                receive = null;
                if (text is null) return;
                lastReceived = _clock.GetTimestamp();
                if (text is "ping" or "pong") waitingForPong = false;
                else ReadFrame(text);
            }
        }
        finally
        {
            connection.Cancel();
            if (receive is not null)
            {
                try { await receive.ConfigureAwait(false); }
                catch (Exception e) when (e is OperationCanceledException or WebSocketException) { }
            }
        }
    }

    private void ReadFrame(string text)
    {
        if (text.Length == 0 || Encoding.UTF8.GetByteCount(text) > 65536) return;
        try
        {
            using var frame = JsonDocument.Parse(text);
            var root = frame.RootElement;
            var type = Text(root, "type");
            var content = At(root, "content");
            using var inner = content.ValueKind == JsonValueKind.String ? JsonDocument.Parse(content.GetString()!) : null;
            if (inner is not null) content = inner.RootElement;
            if (type == "transaction-subscribe-confirm" && trades)
            {
                // SCM's SubscribeConfirmMessage carries a boolean success; only an explicit true confirms.
                if (At(content, "success").ValueKind == JsonValueKind.True ||
                    At(root, "success").ValueKind == JsonValueKind.True)
                    dispatch(type, default);
                return;
            }
            if (!(inbox && type is ("new-message" or "unread-count-update") ||
                  trades && type is ("transaction-event" or "order-market-event" or "order-self-event" or "pushOrderUpdateToUser")))
                return;
            if (content.ValueKind == JsonValueKind.Object) dispatch(type!, content);
        }
        catch (Exception e) when (e is JsonException or System.Text.RegularExpressions.RegexMatchTimeoutException) { }
    }

    internal static JsonElement At(JsonElement row, string key) =>
        row.ValueKind == JsonValueKind.Object && row.TryGetProperty(key, out var value) ? value : default;

    internal static string? Text(JsonElement row, string key) =>
        At(row, key) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;
}
