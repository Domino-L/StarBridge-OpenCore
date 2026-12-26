using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Wallpapers;

public sealed class WallpaperHost : IAsyncDisposable
{
    private const string MetadataKey = "StarBridgeProfileWallpaperManifestUrls";
    private readonly HttpClient _http;
    private readonly WallpaperDownloads _downloads;
    private readonly CancellationTokenSource _ending = new();
    private readonly Task _ownerObserver;
    private readonly NativeAccountRuntimeBinding _account;
    public WallpaperBridge Bridge { get; }

    public WallpaperHost(Assembly assembly, string dataRoot, string? flutterExecutable,
        NativeAccountRuntimeBinding account, DeviceNetworkAdmission publicNetwork)
    {
        _account = account;
        var routes = ReadRoutes(assembly);
        var clock = TimeProvider.System;
        var assets = flutterExecutable is null ? null : Path.Combine(Path.GetDirectoryName(flutterExecutable)!,
            "data", "flutter_assets", "assets", "profile-wallpapers");
        _http = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false })
        { Timeout = Timeout.InfiniteTimeSpan };
        _downloads = new(new(Path.Combine(dataRoot, "profile-wallpapers"), assets, clock, WallpaperStorage.VisitorLimit),
            new(_http, routes, clock, LogRoute), FlutterReleaseUpdateSource.ReadTrustedKeys(), clock,
            () => GameLogIdentityReader.Probe().State != "notRunning", LogImage, FreeSpace, routes.Length != 0, publicNetwork,
            () => account.Generation);
        Bridge = new(_downloads, () => account.Generation, ReadOwner, LogImage);
        NetworkChange.NetworkAddressChanged += OnAddressChanged;
        NetworkChange.NetworkAvailabilityChanged += OnAvailabilityChanged;
        _downloads.Start();
        _ownerObserver = Task.Run(() => Task.WhenAll(ObserveOwnerAsync(), ObserveUnlocksAsync()));
    }

    private (BridgeAccountContext? Context, long Generation) ReadOwner() =>
        _account.Read(owner => owner.NativeNotificationOwner, (null, -1L));

    private async Task ObserveOwnerAsync()
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
        (BridgeAccountContext? Context, long Generation) last = default;
        var topology = ReadTopology();
        var nextTopologyCheck = DateTimeOffset.UtcNow.AddSeconds(15);
        try
        {
            do
            {
                if (DateTimeOffset.UtcNow >= nextTopologyCheck)
                {
                    var currentTopology = ReadTopology();
                    if (currentTopology is not null && topology is not null && currentTopology != topology)
                        _downloads.NetworkChanged();
                    topology = currentTopology;
                    nextTopologyCheck = DateTimeOffset.UtcNow.AddSeconds(15);
                }
                var owner = ReadOwner();
                if (owner == last) continue;
                last = owner;
                if (owner.Context is null) continue;
                // Use the same read and ownership fence as the editor.
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_ending.Token);
                timeout.CancelAfter(TimeSpan.FromSeconds(20));
                var request = BridgeEnvelope.Request("personalProfile.readBackground", Guid.NewGuid().ToString("N"),
                    owner.Generation, new { schemaVersion = 1 }, owner.Context);
                try
                {
                    var batch = await _account.DispatchAsync(request, timeout.Token).ConfigureAwait(false);
                    Bridge.Observe(request, batch.Response, timeout.Token);
                }
                catch (OperationCanceledException) when (timeout.IsCancellationRequested) { }
                catch (Exception error) when (error is not OutOfMemoryException)
                { LogImage("-", "account_background_unavailable", 1); }
            }
            while (await timer.WaitForNextTickAsync(_ending.Token).ConfigureAwait(false));
        }
        catch (OperationCanceledException) when (_ending.IsCancellationRequested) { }
    }

    private async Task ObserveUnlocksAsync()
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
        var unlocks = new WallpaperUnlocks(_downloads);
        var reads = new WallpaperUnlockReadSchedule(TimeProvider.System);
        ProfileUnlocksObservation? State() => _account.Read(owner => owner.ProfileUnlocksState, null);
        try
        {
            do
            {
                var state = State();
                unlocks.SelectOwner(state?.Owner);
                if (reads.ShouldRead(state) && state is not null)
                {
                    try
                    {
                        var items = await _account.ReadAsync((owner, token) => owner.ReadProfileUnlocksAsync(state, token),
                            _ending.Token).ConfigureAwait(false);
                        if (State()?.Owner == state.Owner)
                        {
                            var added = unlocks.Observe(items);
                            reads.MarkObserved();
                            _account.Read(owner =>
                            {
                                owner.PublishProfileUnlocksChanged(state, added);
                                return true;
                            }, false);
                            LogImage("-", items is null ? "unlocks_unsupported" : "unlocks_read", items?.Length ?? 0);
                        }
                    }
                    catch (OperationCanceledException) when (_ending.IsCancellationRequested) { break; }
                    catch (Exception error) when (error is not OutOfMemoryException)
                    {
                        reads.DelayRetry();
                        LogImage("-", "unlocks_unavailable", 0);
                    }
                }
                if (State()?.Owner == state?.Owner) unlocks.QueuePending();
            }
            while (await timer.WaitForNextTickAsync(_ending.Token).ConfigureAwait(false));
        }
        catch (OperationCanceledException) when (_ending.IsCancellationRequested) { }
    }

    internal static WallpaperRoute[] ReadRoutes(Assembly assembly) => ParseRoutes(
        assembly.GetCustomAttributes<AssemblyMetadataAttribute>().SingleOrDefault(item => item.Key == MetadataKey)?.Value);

    /// <summary>
    /// Reads the download sites. New server features live on Hong Kong only, so one Hong Kong site is
    /// enough: keys are "hk" or "hk-name" (one or more), plus an optional "jp". The older {jp, hk}
    /// pair still reads the same. Any bad entry turns downloads off, as before.
    /// </summary>
    internal static WallpaperRoute[] ParseRoutes(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return [];
        try
        {
            var sites = JsonSerializer.Deserialize<Dictionary<string, string>>(value);
            if (sites is null || sites.Count is 0 or > MaxSites || !sites.Keys.All(IsSiteKey) ||
                !sites.Keys.Any(key => WallpaperTransport.InLine(key, "hk"))) return [];
            var routes = new List<WallpaperRoute>();
            foreach (var (line, url) in sites.OrderBy(site => site.Key, StringComparer.Ordinal))
            {
                var uri = FlutterUpdateManifestVerifier.RequireHttps(url);
                if (uri.IsLoopback || uri.Host.EndsWith(".invalid", StringComparison.OrdinalIgnoreCase) ||
                    uri.AbsolutePath != "/downloads/profile-wallpapers/manifest.json" ||
                    uri.Query.Length > 0 || uri.Fragment.Length > 0) return [];
                routes.Add(new(line, new Uri(uri, ".")));
            }
            return routes.Select(route => route.Directory).Distinct().Count() == routes.Count ? routes.ToArray() : [];
        }
        catch (Exception error) when (error is InvalidDataException or JsonException or ArgumentException or FormatException)
        { return []; }
    }

    private const int MaxSites = 4;

    private static bool IsSiteKey(string key) => key == "jp" || key == "hk" ||
        (key.Length is > 3 and <= 19 && key.StartsWith("hk-", StringComparison.Ordinal) &&
         key[3..].All(c => c is (>= 'a' and <= 'z') or (>= '0' and <= '9')));

    private static string? ReadTopology()
    {
        try
        {
            return string.Join("|", NetworkInterface.GetAllNetworkInterfaces()
                .Where(adapter => adapter.OperationalStatus == OperationalStatus.Up)
                .SelectMany(adapter => adapter.GetIPProperties().GatewayAddresses
                    .Select(gateway => adapter.Id + "/" + gateway.Address).DefaultIfEmpty(adapter.Id))
                .Order(StringComparer.Ordinal));
        }
        catch (Exception error) when (error is NetworkInformationException or UnauthorizedAccessException)
        { return null; }
    }

    private static long? FreeSpace(string file)
    {
        try
        {
            var root = Path.GetPathRoot(file);
            return root is null ? null : new DriveInfo(root).AvailableFreeSpace;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException) { return null; }
    }

    private void OnAddressChanged(object? sender, EventArgs args) => _downloads.NetworkChanged();
    private void OnAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs args) => _downloads.NetworkChanged();
    private static void LogImage(string id, string result, int count) =>
        Trace.TraceInformation("wallpaper image={0} result={1} count={2}", id, result, count);
    private static void LogRoute(string line, string reason, long? elapsed) =>
        Trace.TraceInformation("wallpaper line={0} reason={1} probeMs={2}", line, reason, elapsed);

    public async ValueTask DisposeAsync()
    {
        NetworkChange.NetworkAddressChanged -= OnAddressChanged;
        NetworkChange.NetworkAvailabilityChanged -= OnAvailabilityChanged;
        _ending.Cancel();
        try { await _ownerObserver.ConfigureAwait(false); }
        finally
        {
            await _downloads.DisposeAsync().ConfigureAwait(false);
            _ending.Dispose();
            _http.Dispose();
        }
    }
}
