using System.Net;
using System.Net.Http.Headers;

namespace StarBridge.HostRuntime.Wallpapers;

internal sealed record WallpaperRoute(string Id, Uri Directory);
internal sealed class WallpaperNetworkException(string code) : Exception(code);
internal sealed class WallpaperIntegrityException() : Exception("wallpaper.integrity");
internal sealed class WallpaperDiskException(long remaining) : IOException("wallpaper.disk_full")
{
    internal long Remaining { get; } = remaining;
}

internal sealed class WallpaperTransport(HttpClient http, WallpaperRoute[] routes, TimeProvider clock,
    Action<string, string, long?> routeLog)
{
    private static readonly TimeSpan ProbeLifetime = TimeSpan.FromHours(6);
    private static readonly TimeSpan SlowWindow = TimeSpan.FromSeconds(15);
    private const int SlowRate = 50 * 1024;
    private readonly object _routeGate = new();
    private (WallpaperRoute Route, long Measured, long Epoch)? _preferred;
    private long _epoch;
    private string _probeReason = "auto";

    internal sealed class Transfer
    {
        internal WallpaperRoute? Route;
        internal int Switches;
        internal HashSet<string> SlowRoutes { get; } = new(StringComparer.Ordinal);
    }

    internal void NetworkChanged()
    {
        lock (_routeGate) { _epoch++; _preferred = null; _probeReason = "network-changed"; }
    }

    /// <summary>The configured lines ("hk" for "hk" and "hk-b"), so settings can grey out a missing one.</summary>
    internal string[] Lines { get; } = routes.Select(route => LineOf(route.Id)).Distinct().Order(StringComparer.Ordinal).ToArray();

    private static string LineOf(string id) => id.IndexOf('-') is var dash and >= 0 ? id[..dash] : id;

    /// <summary>
    /// A saved manual line whose sites are no longer configured (Japan, once only Hong Kong ships)
    /// runs as "auto". The saved setting itself is not changed.
    /// </summary>
    internal string Effective(string line) => line == "auto" || Lines.Contains(line) ? line : "auto";

    internal async Task<WallpaperRoute[]> OrderAsync(string line, CancellationToken token)
    {
        line = Effective(line);
        if (line != "auto")
        {
            var manual = routes.Where(route => InLine(route.Id, line)).ToArray();
            if (manual.Length != 0) routeLog(line, "manual", null);
            return manual;
        }
        long epoch;
        string reason;
        lock (_routeGate)
        {
            if (_preferred is { } cached && clock.GetElapsedTime(cached.Measured) < ProbeLifetime)
                return First(cached.Route);
            epoch = _epoch;
            reason = _probeReason;
        }
        if (routes.Length == 0) return [];
        var results = await Task.WhenAll(routes.Select(route => ProbeAsync(route, token))).ConfigureAwait(false);
        var winner = results.Where(result => result.Elapsed.HasValue)
            .OrderBy(result => result.Elapsed).FirstOrDefault();
        if (winner.Route is null) return routes;
        lock (_routeGate)
            if (epoch == _epoch) _preferred = (winner.Route, clock.GetTimestamp(), epoch);
        routeLog(winner.Route.Id, reason, winner.Elapsed);
        return First(winner.Route);
    }

    /// <summary>A manual line covers its own site and its named extras: "hk" covers "hk" and "hk-b".</summary>
    internal static bool InLine(string routeId, string line) =>
        routeId == line || routeId.StartsWith(line + "-", StringComparison.Ordinal);

    private WallpaperRoute[] First(WallpaperRoute route) =>
        [route, .. routes.Where(candidate => candidate.Id != route.Id)];

    private async Task<(WallpaperRoute Route, long? Elapsed)> ProbeAsync(WallpaperRoute route, CancellationToken token)
    {
        var start = clock.GetTimestamp();
        try
        {
            await GetSmallAsync(route, "probe.txt", 4096, TimeSpan.FromSeconds(4), token).ConfigureAwait(false);
            var elapsed = (long)clock.GetElapsedTime(start).TotalMilliseconds;
            return (route, elapsed);
        }
        catch (WallpaperNetworkException) { routeLog(route.Id, "failed", null); return (route, null); }
    }

    internal async Task RouteFailedAsync(WallpaperRoute route, string line, CancellationToken token)
    {
        line = Effective(line);
        routeLog(route.Id, line == "auto" ? "failed" : "manual", null);
        if (line != "auto") return;
        lock (_routeGate) { _epoch++; _preferred = null; _probeReason = "failed"; }
        await OrderAsync(line, token).ConfigureAwait(false);
    }

    internal async Task<WallpaperSignedBytes> GetManifestAsync(WallpaperRoute route, CancellationToken token)
    {
        var manifest = await GetSmallAsync(route, "manifest.json", WallpaperManifest.MaxBytes,
            TimeSpan.FromSeconds(20), token).ConfigureAwait(false);
        var signature = await GetSmallAsync(route, "manifest.json.sig", 8192,
            TimeSpan.FromSeconds(15), token).ConfigureAwait(false);
        return new(manifest, signature);
    }

    private async Task<byte[]> GetSmallAsync(WallpaperRoute route, string name, int limit, TimeSpan timeout, CancellationToken token)
    {
        using var deadline = new CancellationTokenSource(timeout, clock);
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(token, deadline.Token);
        try
        {
            using var response = await http.GetAsync(new Uri(route.Directory, name), HttpCompletionOption.ResponseHeadersRead,
                linked.Token).ConfigureAwait(false);
            if (response.StatusCode != HttpStatusCode.OK || response.Content.Headers.ContentLength > limit)
                throw new WallpaperNetworkException("wallpaper.network");
            using var body = await response.Content.ReadAsStreamAsync(linked.Token).ConfigureAwait(false);
            using var bytes = new MemoryStream();
            var buffer = new byte[8192];
            int count;
            while ((count = await body.ReadAsync(buffer, linked.Token).ConfigureAwait(false)) != 0)
            {
                if (bytes.Length + count > limit) throw new WallpaperNetworkException("wallpaper.network");
                bytes.Write(buffer, 0, count);
            }
            return bytes.ToArray();
        }
        catch (Exception error) when (NetworkFault(error, token))
        { throw new WallpaperNetworkException("wallpaper.network"); }
    }

    internal async Task DownloadAsync(string pack, WallpaperImage image, string destination, string line,
        Transfer transfer, Action<long> progress, CancellationToken token, Action<string>? requireSafePath = null)
    {
        line = Effective(line);
        var order = await OrderAsync(line, token).ConfigureAwait(false);
        if (order.Length == 0) throw new WallpaperNetworkException(line == "auto" ? "wallpaper.network" : "wallpaper.manual_unavailable");
        var route = order.FirstOrDefault(candidate => candidate.Id == transfer.Route?.Id) ?? order[0];
        var part = destination + ".part";
        requireSafePath?.Invoke(part);
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        var failedRoutes = new HashSet<string>(StringComparer.Ordinal);
        while (true)
        {
            token.ThrowIfCancellationRequested();
            transfer.Route = route;
            // With three or more sites, move on to one not yet tried rather than back to a failed or
            // slow one (review P2, 11-28); with two sites this is the same as before.
            var other = order.FirstOrDefault(candidate => candidate.Id != route.Id &&
                    !failedRoutes.Contains(candidate.Id) && !transfer.SlowRoutes.Contains(candidate.Id))
                ?? order.FirstOrDefault(candidate => candidate.Id != route.Id && !failedRoutes.Contains(candidate.Id));
            var canSwitch = other is not null && transfer.Switches < 2;
            try
            {
                var completed = await ReceiveAsync(route, pack, image, part,
                    canSwitch && !transfer.SlowRoutes.Contains(other!.Id), progress, token, requireSafePath).ConfigureAwait(false);
                if (completed) return;
                transfer.SlowRoutes.Add(route.Id);
                routeLog(other!.Id, "slow", null);
            }
            catch (WallpaperNetworkException)
            {
                failedRoutes.Add(route.Id);
                await RouteFailedAsync(route, line, token).ConfigureAwait(false);
                if (!canSwitch)
                    throw new WallpaperNetworkException(line == "auto" ? "wallpaper.network" : "wallpaper.manual_unavailable");
                routeLog(other!.Id, "failed", null);
            }
            transfer.Switches++;
            route = other!;
        }
    }

    private async Task<bool> ReceiveAsync(WallpaperRoute route, string pack, WallpaperImage image, string part,
        bool canSwitchSlow, Action<long> progress, CancellationToken token, Action<string>? requireSafePath)
    {
        requireSafePath?.Invoke(part);
        var offset = File.Exists(part) ? new FileInfo(part).Length : 0;
        if (offset == image.Size) return true;
        if (offset > image.Size) throw new WallpaperIntegrityException();
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(route.Directory, pack + "/" + image.FileName));
        if (offset > 0) request.Headers.Range = new RangeHeaderValue(offset, null);
        using var headers = new CancellationTokenSource(canSwitchSlow ? SlowWindow : TimeSpan.FromSeconds(45), clock);
        using var linkedHeaders = CancellationTokenSource.CreateLinkedTokenSource(token, headers.Token);
        HttpResponseMessage response;
        try { response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, linkedHeaders.Token).ConfigureAwait(false); }
        catch (OperationCanceledException) when (headers.IsCancellationRequested && !token.IsCancellationRequested && canSwitchSlow)
        { return false; }
        catch (Exception error) when (NetworkFault(error, token)) { throw new WallpaperNetworkException("wallpaper.network"); }

        using (response)
        {
            if (offset == 0 ? response.StatusCode != HttpStatusCode.OK :
                response.StatusCode != HttpStatusCode.PartialContent ||
                response.Content.Headers.ContentRange is not { Unit: "bytes" } range ||
                range.From != offset || range.To != image.Size - 1 || range.Length != image.Size)
                throw new WallpaperNetworkException("wallpaper.network");
            if (response.Content.Headers.ContentLength is { } length && length != image.Size - offset)
                throw new WallpaperIntegrityException();
            using var input = await ReadBodyAsync(response, token).ConfigureAwait(false);
            long bytes = offset;
            try
            {
                requireSafePath?.Invoke(part);
                await using var output = new FileStream(part, offset == 0 ? FileMode.Create : FileMode.Open,
                    FileAccess.Write, FileShare.Read, 1, FileOptions.Asynchronous | FileOptions.SequentialScan);
                output.Position = offset;
                progress(bytes);
                var buffer = new byte[64 * 1024];
                using var bodyCancellation = CancellationTokenSource.CreateLinkedTokenSource(token);
                var windowAt = clock.GetTimestamp();
                long windowBytes = 0;
                Task<int>? pending = null;
                try
                {
                    while (true)
                    {
                        if (bytes == image.Size && response.Content.Headers.ContentLength.HasValue) break;
                        var interval = canSwitchSlow ? SlowWindow - clock.GetElapsedTime(windowAt) : TimeSpan.FromSeconds(45);
                        if (interval <= TimeSpan.Zero)
                        {
                            if (windowBytes < SlowRate * SlowWindow.TotalSeconds) return false;
                            windowBytes = 0;
                            windowAt = clock.GetTimestamp();
                            interval = SlowWindow;
                        }

                        int count;
                        try
                        {
                            pending ??= input.ReadAsync(buffer, bodyCancellation.Token).AsTask();
                            count = await pending.WaitAsync(interval, clock, token).ConfigureAwait(false);
                        }
                        catch (TimeoutException) when (canSwitchSlow)
                        {
                            if (windowBytes < SlowRate * SlowWindow.TotalSeconds) return false;
                            windowBytes = 0;
                            windowAt = clock.GetTimestamp();
                            continue;
                        }
                        catch (TimeoutException) { throw new WallpaperNetworkException("wallpaper.network"); }
                        catch (Exception error) when (NetworkFault(error, token))
                        { throw new WallpaperNetworkException("wallpaper.network"); }
                        pending = null;
                        if (count == 0) break;
                        if (count > image.Size - bytes) throw new WallpaperIntegrityException();
                        await output.WriteAsync(buffer.AsMemory(0, count), token).ConfigureAwait(false);
                        bytes += count;
                        windowBytes += count;
                        progress(bytes);
                    }
                }
                finally
                {
                    if (pending is not null)
                    {
                        bodyCancellation.Cancel();
                        try { await pending.ConfigureAwait(false); }
                        catch (Exception error) when (error is OperationCanceledException or IOException or HttpRequestException) { }
                    }
                }
            }
            catch (IOException error) when (IsDiskFull(error)) { throw new WallpaperDiskException(Math.Max(1, image.Size - bytes)); }
            if (bytes != image.Size) throw new WallpaperIntegrityException();
            return true;
        }
    }

    private static async Task<Stream> ReadBodyAsync(HttpResponseMessage response, CancellationToken token)
    {
        try { return await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false); }
        catch (Exception error) when (NetworkFault(error, token)) { throw new WallpaperNetworkException("wallpaper.network"); }
    }

    private static bool NetworkFault(Exception error, CancellationToken token) =>
        !token.IsCancellationRequested && error is HttpRequestException or IOException or OperationCanceledException;

    internal static bool IsDiskFull(IOException error) => (error.HResult & 0xffff) is 39 or 112;
}
