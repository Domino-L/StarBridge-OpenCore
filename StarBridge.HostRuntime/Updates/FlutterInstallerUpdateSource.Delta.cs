using System.Security.Cryptography;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

public sealed partial class FlutterInstallerUpdateSource
{
    private FlutterUpdateMirror[] _v3Mirrors = [];
    private IReadOnlyDictionary<string, string> _v3Keys = new Dictionary<string, string>();
    private AutoUpdateStore? _deltaStore;
    private FlutterDeltaUpdates? _deltaUpdates;
    private FlutterUpdateChannelRelease? _v3Release;
    private byte[]? _v3Bytes;
    private bool _v3TestChannel, _v3ChannelPreference;
    private readonly FlutterDeltaInventory _payloadInventory = new();

    internal FlutterInstallerUpdateSource ConfigureV3(FlutterUpdateMirror[] mirrors,
        IReadOnlyDictionary<string, string> keys, string dataRoot)
    {
        _v3Mirrors = mirrors;
        _v3Keys = keys;
        _deltaStore = new(dataRoot);
        _deltaUpdates = new(_deltaStore, _http, keys, _payloadInventory);
        return this;
    }

    internal static bool UsableByHand(FlutterInstallerManifestV3 manifest, DateTimeOffset now) =>
        manifest.ReadIssuedAt() <= now.AddMinutes(5);

    private async Task<ApplicationUpdateCheck?> CheckV3Async(CancellationToken token)
    {
        for (var attempt = 0; attempt < 3; attempt++)
        {
            var (superseded, check) = await TryCheckV3Async(token);
            if (superseded) continue;
            // A newer manifest exists but cannot be read now: the older feeds must not answer for it.
            if (check is null && attempt > 0) { SetAvailable(null); return new("channel-unavailable"); }
            return check;
        }
        throw new HttpRequestException("Update manifests keep changing.");
    }

    // Superseded: another check accepted a newer manifest while this one was being read.
    private async Task<(bool Superseded, ApplicationUpdateCheck? Check)> TryCheckV3Async(CancellationToken token)
    {
        _v3Release = null; _v3Bytes = null;
        if (_v3Mirrors.Length == 0 || _deltaStore is null) return default;
        var state = _deltaStore.ReadStateForCheck();
        var outdated = false;
        var result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(_http, _v3Mirrors, _readRegion?.Invoke(),
            _platform, _v3Keys, token, accept: manifest =>
            {
                var time = manifest.ReadIssuedAt();
                var current = state.LastSeenIssuedAt is null || time > state.LastSeenIssuedAt ||
                    time == state.LastSeenIssuedAt && manifest.PayloadSha256() == state.LastSeenPayloadSha256;
                outdated |= !current;
                return UsableByHand(manifest, DateTimeOffset.UtcNow) && current;
            });
        if (result.Manifest is not { } accepted)
        {
            if (!outdated) return default;
            // Only a manifest older than the one already seen: the older feeds beside it may still
            // offer what the newer one took back, so nothing can be said now.
            SetAvailable(null);
            return (false, new("channel-unavailable"));
        }
        // Automatic rollout remains owned by the scheduler and silent handoff policy. A paused or
        // blocked release is refused at installation, so it is not offered here in the first place.
        _v3ChannelPreference = state.TestChannel;
        _v3TestChannel = FlutterAutoUpdateDecision.SelectChannel(accepted, state.TestChannel) == FlutterUpdateChannel.Test;
        var release = FlutterAutoUpdateDecision.SelectRelease(accepted, state.TestChannel);
        // Use the scheduler's watermark transaction, even when automatic updates are off.
        // A storage write failure must not turn a verified manual check into a failure.
        try { if (!_deltaStore.AcceptManifest(accepted.ReadIssuedAt(), accepted.PayloadSha256(), release)) return (true, null); }
        catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error))
        { AutoUpdateDiagnostics.Write($"step=manual-watermark {AutoUpdateDiagnostics.Failure(error)}"); }
        if (ApplicationUpdateVersion.Parse(release.Version) <= _current ||
            !FlutterAutoUpdateDecision.InstallableByHand(accepted, release)) { SetAvailable(null); return (false, new("up-to-date")); }
        _v3Release = release; _v3Bytes = result.ManifestBytes;
        _availableV2 = null;
        _domestic = _readRegion?.Invoke();
        SetAvailable(new("flutter", _platform, "inno-setup", release.Version, release.DownloadUrls[0].Url,
            release.DownloadSha256, release.Notes, accepted.SignatureKeyId, accepted.Signature), new Uri(_v3Mirrors[0].Url), ManifestProtocol.V2);
        return (false, new("available", release.Version, release.Notes));
    }

    internal void RequireCurrentChannel(VerifiedInstallerDownload download)
    {
        if (download.ChannelPreference is { } preference) RequireChannelPreference(preference);
    }

    private void RequireChannelPreference(bool preference)
    {
        if (_deltaStore is null || _deltaStore.ReadStateForCheck().TestChannel != preference)
            throw new InvalidOperationException("The confirmed update channel changed.");
    }

    private async Task<VerifiedInstallerDownload> DownloadV3Async(string ownedRoot, string version,
        Func<string, string, CancellationToken, Task> publisher, Action<FlutterUpdateProgress>? progress, CancellationToken token)
    {
        if (_v3Release is not { } release || _v3Bytes is null || _deltaStore is null || _deltaUpdates is null || release.Version != version)
            throw new InvalidOperationException("The confirmed update changed.");
        RequireChannelPreference(_v3ChannelPreference);
        var manifest = FlutterInstallerManifestV3.Read(_v3Bytes);
        manifest.Verify(_platform, _v3Keys);
        long Free() => new DriveInfo(Path.GetPathRoot(Path.GetFullPath(ownedRoot))!).AvailableFreeSpace;
        var delta = await _deltaUpdates.ReadAsync(release, _v3Mirrors, _domestic, DateTimeOffset.UtcNow, token);
        var selection = await _deltaUpdates.SelectAsync(release, delta, _current.ToString(), null, Free, token);
        var totalBytes = selection.Release.DownloadBytes;
        var downloader = new AutoUpdateDownloader(_deltaStore, _http, publisher, _ => { });
        using var prepared = await _deltaUpdates.PrepareAsync(downloader, selection, release, _domestic, Free,
            bytes => progress?.Invoke(new("downloading", bytes, totalBytes)), token, selected => totalBytes = selected.DownloadBytes);
        var file = Path.Combine(ownedRoot, "installer-" + Guid.NewGuid().ToString("N") + ".exe");
        FileStream? lease = null;
        try
        {
            RequirePlainDirectory(ownedRoot);
            prepared.File.Stream.Position = 0;
            using (var output = new FileStream(file, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                await prepared.File.Stream.CopyToAsync(output, token);
                output.Flush(true);
            }
            lease = new(file, FileMode.Open, FileAccess.Read, FileShare.Read);
            var selected = prepared.Selection.Release;
            if (lease.Length != selected.DownloadBytes || !CryptographicOperations.FixedTimeEquals(
                await SHA256.HashDataAsync(lease, token), Convert.FromHexString(selected.DownloadSha256))) throw new InvalidDataException("download-hash-mismatch");
            await publisher(file, version, token);
            token.ThrowIfCancellationRequested();
            using var signed = JsonDocument.Parse(_v3Bytes);
            var common = _available! with { DownloadSha256 = selected.DownloadSha256, DownloadUrl = selected.DownloadUrls[0].Url };
            RequireChannelPreference(_v3ChannelPreference);
            var download = new VerifiedInstallerDownload(file, common, lease, signedManifest: signed.RootElement.Clone())
                { Patch = prepared.Selection.Patch, TestChannel = _v3TestChannel, ChannelPreference = _v3ChannelPreference };
            lease = null;
            return download;
        }
        catch { lease?.Dispose(); if (File.Exists(file)) File.Delete(file); throw; }
    }
}
