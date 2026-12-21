using System.Net;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

internal sealed record DeltaReady(string FromVersion, string FromFilesSha256, string FullPackageSha256,
    string DeltaManifestBase64, string PayloadInventoryPath = "_starbridge/payload-files-v1.json",
    string PayloadDigestDomain = "starbridge-flutter-files-v1", bool VerifyAllPayloadFiles = true);
internal sealed record DeltaPackage(FlutterUpdateChannelRelease Release, DeltaReady? Patch = null);
internal sealed class PreparedDeltaPackage(AutoUpdateFile file, DeltaPackage selection) : IDisposable
{
    internal AutoUpdateFile File { get; } = file;
    internal DeltaPackage Selection { get; } = selection;
    public void Dispose() => File.Dispose();
}

internal sealed class FlutterDeltaUpdates(AutoUpdateStore store, HttpClient http,
    IReadOnlyDictionary<string, string> keys, FlutterDeltaInventory? inventory = null)
{
    // The helper copies the old install, applies the patch and verifies every file (D3).
    // No release metadata, user preference or remotely supplied field can enable it.
    internal const bool HelperSupportsPatches = true;
    private readonly FlutterDeltaInventory _inventory = inventory ?? new();

    internal static void RequireHelperCapability(DeltaReady? patch, string? helperVersion = null)
    {
        if (patch is not null && (!HelperSupportsPatches || helperVersion is not null &&
            ApplicationUpdateVersion.Parse(helperVersion) < new Version(0, 7, 4, 2))) throw new InvalidDataException("delta-helper-unsupported");
    }

    internal async Task<FlutterDeltaManifest?> ReadAsync(FlutterUpdateChannelRelease target,
        FlutterUpdateMirror[] v3Mirrors, bool? domestic, DateTimeOffset now, CancellationToken token)
    {
        foreach (var mirror in FlutterUpdateMirror.Order(v3Mirrors, domestic))
        {
            token.ThrowIfCancellationRequested();
            try
            {
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(3));
                // Preserve the compiled v3 directory/route; never derive this from package URLs.
                var uri = new Uri(new Uri(mirror.Url), "StarBridge-flutter-delta-v1.json");
                using var response = await http.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
                if (response.StatusCode != HttpStatusCode.OK) continue;
                if (response.Content.Headers.ContentLength is > FlutterDeltaManifest.MaximumBytes) continue;
                using var input = await response.Content.ReadAsStreamAsync(deadline.Token);
                using var output = new MemoryStream();
                var buffer = new byte[8192];
                int count;
                while ((count = await input.ReadAsync(buffer, deadline.Token)) != 0)
                {
                    if (output.Length + count > FlutterDeltaManifest.MaximumBytes) throw new InvalidDataException("delta-size");
                    output.Write(buffer, 0, count);
                }
                var manifest = FlutterDeltaManifest.Read(output.ToArray());
                store.UpdateState(state =>
                {
                    manifest.Verify(target, keys, now, state.LastDeltaIssuedAt, state.LastDeltaPayloadSha256);
                    return state with { LastDeltaIssuedAt = manifest.Timestamp(), LastDeltaPayloadSha256 = manifest.PayloadSha256() };
                });
                token.ThrowIfCancellationRequested();
                return manifest;
            }
            catch (Exception error) when (!token.IsCancellationRequested && OptionalFailure(error)) { }
        }
        token.ThrowIfCancellationRequested();
        return null;
    }

    internal async Task<DeltaPackage> SelectAsync(FlutterUpdateChannelRelease full, FlutterDeltaManifest? delta,
        string currentVersion, string? installation, Func<long> freeBytes, CancellationToken token,
        bool helperSupportsPatches = HelperSupportsPatches)
    {
        token.ThrowIfCancellationRequested();
        if (!helperSupportsPatches || delta is null) return new(full);
        try
        {
            if (ApplicationUpdateVersion.ParseInstalled(currentVersion) < new Version(0, 7, 4, 2)) return new(full);
            if (installation is null)
            {
                var registration = InstalledUpdateRegistration.Read();
                registration.RequireShape();
                if (ApplicationUpdateVersion.ParseInstalled(currentVersion) != ApplicationUpdateVersion.Parse(registration.Version)) return new(full);
                installation = registration.Directory;
            }
            var state = store.ReadStateForCheck();
            delta.Verify(full, keys, DateTimeOffset.UtcNow, state.LastDeltaIssuedAt, state.LastDeltaPayloadSha256);
            if (state.PatchFailedVersions.Any(v => ApplicationUpdateVersion.Parse(v) == ApplicationUpdateVersion.Parse(full.Version))) return new(full);
            var patch = delta.Patches.SingleOrDefault(p => ApplicationUpdateVersion.Parse(p.FromVersion) == ApplicationUpdateVersion.ParseInstalled(currentVersion));
            if (patch is null) return new(full);
            var digest = await _inventory.ReadAsync(installation, currentVersion, token);
            if (digest.Sha256 != patch.FromFilesSha256) return new(full);
            var required = checked(patch.DownloadBytes + digest.CopyBytes + AutoUpdateDownloader.DiskReserve);
            if (freeBytes() < required || new DriveInfo(Path.GetPathRoot(installation)!).AvailableFreeSpace < required) return new(full);
            return new(full with { DownloadUrls = patch.DownloadUrls, DownloadBytes = patch.DownloadBytes, DownloadSha256 = patch.DownloadSha256 },
                new(patch.FromVersion, patch.FromFilesSha256, delta.FullPackageSha256,
                    Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(delta, FlutterInstallerManifestV2.Json))));
        }
        catch (Exception error) when (!token.IsCancellationRequested && OptionalFailure(error)) { return new(full); }
    }

    internal async Task<PreparedDeltaPackage> PrepareAsync(AutoUpdateDownloader downloader, DeltaPackage selection,
        FlutterUpdateChannelRelease full, bool? domestic, Func<long> freeBytes, Action<long> progress, CancellationToken token,
        Action<FlutterUpdateChannelRelease>? packageChanged = null)
    {
        packageChanged?.Invoke(selection.Release);
        try { return new(await downloader.PrepareAsync(selection.Release, domestic, freeBytes, progress, token), selection); }
        catch (Exception error) when (selection.Patch is not null && !token.IsCancellationRequested && OptionalFailure(error))
        {
            // Persist independently of the generic per-session full-download retry counter.
            try { store.MarkPatchFailed(full.Version); }
            catch (Exception storage) when (OptionalFailure(storage)) { }
            packageChanged?.Invoke(full);
            return new(await downloader.PrepareAsync(full, domestic, freeBytes, progress, token), new(full));
        }
    }

    internal static bool OptionalFailure(Exception error) => error is IOException or InvalidDataException or
        UnauthorizedAccessException or HttpRequestException or OperationCanceledException or JsonException or
        System.Security.Cryptography.CryptographicException or ArgumentException or InvalidOperationException or
        KeyNotFoundException or FormatException or OverflowException or NotSupportedException or
        System.ComponentModel.Win32Exception or AutoUpdateLowDiskException;
}
