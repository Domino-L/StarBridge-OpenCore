using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.HomeFeedHttp;

namespace StarBridge.HostRuntime;

public sealed class HomeNewsBridgeDispatcher(Uri? apiBase, DeviceNetworkAdmission network, Func<long> generation,
    HttpMessageHandler? handler = null, TimeProvider? time = null, Func<bool>? connected = null,
    Action<Uri>? openPublicPage = null) : IBridgeRequestDispatcher
{
    public const string Read = "home.news";
    public const string Open = "home.openNews";
    public const string OpenSource = "home.openNewsSource";
    public static IReadOnlyList<string> Capabilities { get; } = [Read, Open, OpenSource];

    private readonly HttpClient _http = Create(handler);
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly Action<Uri> _open = openPublicPage ?? HelpSupportBridgeDispatcher.OpenBrowser;
    private readonly Edition _zh = new(), _en = new();
    private readonly object _gate = new();
    private Edition? _latest;
    private volatile bool _disposed;

    private sealed record Item(string Id, string Title, string Kind, string Date);
    private sealed record News(string State, string? FetchedAt, List<Item> Items);
    private sealed record Snapshot(News Payload, Dictionary<string, Uri> Links, DateTimeOffset Expires);

    private sealed class Edition
    {
        internal readonly SemaphoreSlim Refresh = new(1, 1);
        internal Snapshot? Last;
    }

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Reply(object body) => new(BridgeEnvelope.Response(request, body), []);
        BridgeDispatchBatch Error() => new(BridgeEnvelope.ErrorResponse(request with { AccountContext = null },
            new("home.invalid_request", "Invalid news request.", false)), []);
        BridgeDispatchBatch Opened(bool opened) => Reply(new { schemaVersion = 1, opened });
        BridgeDispatchBatch Offline() => request.Name == Read ? Reply(new { state = "offline" }) : Opened(false);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var payload = request.Payload;
            if (!Capabilities.Contains(request.Name) || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || request.SessionGeneration != generation() ||
                payload.ValueKind != JsonValueKind.Object || payload.EnumerateObject().Count() != 1)
                return Error();

            var arg = Field(payload, request.Name == Open ? "id" : "lang");
            if (arg is null || (request.Name != Open && arg is not ("zh" or "en"))) return Error();
            if (request.Name == Read && apiBase is null) return Reply(new { state = "unavailable" });
            using var work = network.Enter(token);
            if (_disposed || work is null || connected?.Invoke() == false) return Offline();
            if (request.Name != Read)
            {
                var uri = request.Name == Open ? FindLink(arg) : new Uri(arg == "zh"
                    ? "https://news.citizenwiki.cn/" : "https://robertsspaceindustries.com/comm-link");
                if (uri is null) return Opened(false);
                work.RequireCurrent();
                if (_disposed || request.SessionGeneration != generation()) return Error();
                try { _open(uri); }
                catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or InvalidOperationException
                    or NotSupportedException or IOException or UnauthorizedAccessException) { return Opened(false); }
                return Opened(true);
            }

            var edition = arg == "zh" ? _zh : _en;
            await edition.Refresh.WaitAsync(work.Token).ConfigureAwait(false);
            try
            {
                work.RequireCurrent();
                if (_disposed || request.SessionGeneration != generation()) return Error();
                var next = edition.Last;
                if (next is null || _time.GetUtcNow() >= next.Expires)
                {
                    try
                    {
                        using var document = await GetAsync(_http, apiBase!, "news?lang=" + arg, work.Token)
                            .ConfigureAwait(false);
                        next = Parse(document.RootElement, _time.GetUtcNow().AddSeconds(300));
                    }
                    catch (Exception ex) when (ex is HttpRequestException or IOException or JsonException or OperationCanceledException)
                    {
                        // Same six hours as Java keeps a failed feed: old news is still news.
                        next = next is not null && _time.GetUtcNow() < next.Expires.AddHours(6)
                            ? next with { Payload = next.Payload with { State = "stale" } } : null;
                    }
                }
                work.RequireCurrent();
                if (_disposed || request.SessionGeneration != generation()) return Error();
                lock (_gate)
                {
                    edition.Last = next;
                    _latest = edition;
                }
                return next is null ? Reply(new { state = "unavailable" }) : Reply(next.Payload);
            }
            finally { edition.Refresh.Release(); }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (ObjectDisposedException) { return Offline(); }
        catch (BridgeProtocolException) { return Error(); }
    }

    private Uri? FindLink(string id)
    {
        // A translated story can share an ID with its original. Prefer the last
        // edition returned to the UI, including a response served from cache.
        lock (_gate)
        {
            var other = _latest == _zh ? _en : _zh;
            return _latest?.Last?.Links.GetValueOrDefault(id) ?? other.Last?.Links.GetValueOrDefault(id);
        }
    }

    private static Snapshot Parse(JsonElement root, DateTimeOffset expires)
    {
        var state = Field(root, "state");
        if (state is not ("ok" or "stale") || !root.TryGetProperty("items", out var items) ||
            items.ValueKind != JsonValueKind.Array) throw new JsonException();

        var rows = new List<Item>();
        var links = new Dictionary<string, Uri>(StringComparer.Ordinal);
        foreach (var item in items.EnumerateArray())
        {
            var id = Field(item, "id");
            var title = Field(item, "title");
            var kind = Field(item, "kind");
            var date = Field(item, "date");
            var link = Field(item, "link");
            if (id is not { Length: >= 1 and <= 40 } || !id.All(char.IsAsciiLetterOrDigit) ||
                string.IsNullOrWhiteSpace(title) || title.Length > 120 || title.Any(char.IsControl) ||
                kind is not { Length: >= 1 and <= 40 } || kind.Any(c => c is not (>= 'a' and <= 'z' or >= '0' and <= '9' or '-')) ||
                date is null || !DateTimeOffset.TryParse(date, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out _) ||
                link is null || link.Any(char.IsControl) || !Uri.TryCreate(link, UriKind.Absolute, out var uri) ||
                uri.Scheme != Uri.UriSchemeHttps || uri.UserInfo.Length != 0 ||
                uri.Host is not ("tieba.baidu.com" or "news.citizenwiki.cn" or "robertsspaceindustries.com" or "www.robertsspaceindustries.com") ||
                !links.TryAdd(id, uri)) continue;
            rows.Add(new(id, title, kind, date));
            if (rows.Count == 8) break;
        }
        return new(new(state, Field(root, "fetchedAt"), rows), links, expires);
    }

    public void Dispose()
    {
        _disposed = true;
        _http.Dispose();
    }
}
