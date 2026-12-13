using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Images;

public sealed class PublicImageBridgeDispatcher(DeviceNetworkAdmission network, Func<long> generation,
    Func<bool> offline, HttpMessageHandler? handler = null, TimeProvider? time = null) : IBridgeRequestDispatcher
{
    public const string Open = "publicImages.open";
    public const string Read = "publicImages.read";
    private const int MaxBytes = 4 * 1024 * 1024;
    private const int CacheBudget = 32 * 1024 * 1024;
    private const int ChunkBytes = 256 * 1024;
    private readonly HttpClient _client = new(handler ?? new HttpClientHandler
    {
        UseCookies = false, UseDefaultCredentials = false, AllowAutoRedirect = false
    });
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly object _gate = new();
    private readonly SemaphoreSlim _downloads = new(6, 6);
    private readonly Dictionary<(Uri Source, bool Redirects), Image> _cache = [];
    private readonly Dictionary<Guid, Transfer> _transfers = [];
    private int _cacheBytes, _transferBytes, _queued;

    private sealed record Image(byte[] Bytes, DateTimeOffset FreshUntil, bool Reusable, bool OfflineAllowed);
    private sealed record Transfer(Image Image, long Generation, object? Epoch, DateTimeOffset Expires);

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    internal static Uri? PublicUri(string? source)
    {
        if (source is not { Length: > 0 and <= 2048 } || source.Any(char.IsControl) ||
            source.Contains('\\') || source.Contains('%') ||
            !Uri.TryCreate(source, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps ||
            uri.Port != 443 || uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0)
            return null;
        var host = uri.IdnHost.ToLowerInvariant();
        var mediaHost = host is "media.robertsspaceindustries.com" or "cdn.robertsspaceindustries.com" or
            "img.flowcld.com" or "img.flowcld.xyz" or "img.flowcld.top" or
            "cdn.flowcld.com" or "cdn.flowcld.xyz" or "cdn.flowcld.top";
        var mediaPath = (host is "robertsspaceindustries.com" or "www.robertsspaceindustries.com") &&
            uri.AbsolutePath.StartsWith("/media/", StringComparison.Ordinal);
        if (!mediaHost && !mediaPath) return null;
        return Path.GetExtension(uri.AbsolutePath).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".webp" or ".gif" or ".avif"
            ? uri : null;
    }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request with { AccountContext = null },
            new(code, "Public image unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            var body = request.Payload;
            if (request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null ||
                request.Name is not (Open or Read) || body.ValueKind != JsonValueKind.Object ||
                body.EnumerateObject().Count() != (request.Name == Open ? 4 : 3) ||
                body.GetProperty("schemaVersion").GetInt32() != 1)
                return Error("publicImages.invalid_request");
            if (current != request.SessionGeneration) return Error("publicImages.context_changed");
            using var work = network.Enter(token);
            bool Current() => !token.IsCancellationRequested && generation() == current &&
                (work is null ? offline() : work.IsCurrent);
            if (!Current()) return Error("publicImages.unavailable");
            var now = _time.GetUtcNow();
            if (request.Name == Read)
            {
                if (!Guid.TryParseExact(body.GetProperty("transfer").GetString(), "N", out var id))
                    return Error("publicImages.invalid_request");
                var offset = body.GetProperty("offset").GetInt32();
                lock (_gate)
                {
                    if (!Current() || !_transfers.TryGetValue(id, out var transfer) ||
                        transfer.Expires <= now || transfer.Generation != current ||
                        !ReferenceEquals(transfer.Epoch, work?.Epoch) ||
                        offset <= 0 || offset % ChunkBytes != 0 || offset >= transfer.Image.Bytes.Length)
                        return Error("publicImages.unavailable");
                    var result = Chunk(request, id, transfer.Image, offset);
                    if (offset + ChunkBytes >= transfer.Image.Bytes.Length) DropTransfer(id);
                    return result;
                }
            }

            var uri = PublicUri(body.GetProperty("source").GetString());
            var limit = body.GetProperty("maxBytes").GetInt32();
            var redirects = body.GetProperty("followRedirects").GetBoolean();
            if (uri is null || limit is <= 0 or > MaxBytes) return Error("publicImages.invalid_request");
            var key = (uri, redirects);
            Image? image;
            lock (_gate) _cache.TryGetValue(key, out image);
            if (image is null || (work is null ? !image.OfflineAllowed : image.FreshUntil <= now))
            {
                if (work is null) return Error("publicImages.unavailable");
                if (Interlocked.Increment(ref _queued) > 64)
                {
                    Interlocked.Decrement(ref _queued);
                    return Error("publicImages.busy");
                }
                try
                {
                    using var deadline = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
                    deadline.CancelAfter(TimeSpan.FromSeconds(12));
                    await _downloads.WaitAsync(deadline.Token).ConfigureAwait(false);
                    try
                    {
                        work.RequireCurrent();
                        image = await DownloadAsync(uri, limit, redirects, deadline.Token).ConfigureAwait(false);
                    }
                    finally { _downloads.Release(); }
                }
                finally { Interlocked.Decrement(ref _queued); }
                if (image is null) return Error("publicImages.unavailable");
                lock (_gate)
                {
                    if (!Current()) return Error("publicImages.context_changed");
                    if (_cache.Remove(key, out var previous)) _cacheBytes -= previous.Bytes.Length;
                    if (image.Reusable)
                    {
                        while (_cacheBytes + image.Bytes.Length > CacheBudget || _cache.Count >= 128)
                        {
                            var oldest = _cache.First();
                            _cache.Remove(oldest.Key);
                            _cacheBytes -= oldest.Value.Bytes.Length;
                        }
                        _cache.Add(key, image);
                        _cacheBytes += image.Bytes.Length;
                    }
                }
            }
            if (image.Bytes.Length > limit) return Error("publicImages.unavailable");
            lock (_gate)
            {
                if (!Current()) return Error("publicImages.context_changed");
                foreach (var expired in _transfers.Where(pair => pair.Value.Expires <= now ||
                             pair.Value.Generation != current || !ReferenceEquals(pair.Value.Epoch, work?.Epoch))
                             .Select(pair => pair.Key).ToArray())
                    DropTransfer(expired);
                var id = Guid.NewGuid();
                if (image.Bytes.Length > ChunkBytes)
                {
                    if (_transferBytes + image.Bytes.Length > CacheBudget || _transfers.Count >= 64)
                        return Error("publicImages.busy");
                    _transfers.Add(id, new(image, current, work?.Epoch, now.AddSeconds(30)));
                    _transferBytes += image.Bytes.Length;
                }
                return Chunk(request, id, image, 0);
            }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is BridgeProtocolException or HttpRequestException or IOException or
            InvalidOperationException or JsonException or ArgumentException or KeyNotFoundException or FormatException)
        { return Error("publicImages.unavailable"); }
    }

    private static BridgeDispatchBatch Chunk(BridgeEnvelope request, Guid id, Image image, int offset)
    {
        var length = Math.Min(ChunkBytes, image.Bytes.Length - offset);
        return new(BridgeEnvelope.Response(request, new
        {
            schemaVersion = 1, transfer = id.ToString("N"), offset, length = image.Bytes.Length,
            chunk = Convert.ToBase64String(image.Bytes, offset, length)
        }), []);
    }

    private void DropTransfer(Guid id)
    {
        if (_transfers.Remove(id, out var transfer)) _transferBytes -= transfer.Image.Bytes.Length;
    }

    private async Task<Image?> DownloadAsync(Uri uri, int limit, bool redirects, CancellationToken token)
    {
        for (var hop = 0; hop <= 3; hop++)
        {
            using var message = new HttpRequestMessage(HttpMethod.Get, uri);
            message.Headers.Accept.ParseAdd("image/*");
            using var response = await _client.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308)
            {
                if (!redirects || response.Headers.Location is not { } location ||
                    PublicUri(new Uri(uri, location).AbsoluteUri) is not { } next) return null;
                uri = next;
                continue;
            }
            if (response.StatusCode != System.Net.HttpStatusCode.OK || response.Content.Headers.ContentLength > limit ||
                response.Content.Headers.ContentType?.MediaType is not ("image/png" or "image/jpeg" or "image/webp" or "image/gif" or "image/avif" or "application/octet-stream"))
                return null;
            await using var stream = await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
            using var output = new MemoryStream();
            var buffer = new byte[16 * 1024];
            int read;
            while ((read = await stream.ReadAsync(buffer, token).ConfigureAwait(false)) != 0)
            {
                if (output.Length + read > limit) return null;
                output.Write(buffer, 0, read);
            }
            if (output.Length == 0) return null;
            var policy = response.Headers.CacheControl;
            var reusable = policy is not { NoStore: true } and not { Private: true } and not { NoCache: true } &&
                !response.Headers.Contains("Set-Cookie");
            var age = (policy?.MaxAge ?? TimeSpan.FromMinutes(10)) - (response.Headers.Age ?? TimeSpan.Zero);
            var freshUntil = _time.GetUtcNow().AddSeconds(Math.Clamp(age.TotalSeconds, 0, 3600));
            return new(output.ToArray(), freshUntil, reusable, reusable && policy?.MustRevalidate != true);
        }
        return null;
    }

    public void Dispose() => _client.Dispose();
}
