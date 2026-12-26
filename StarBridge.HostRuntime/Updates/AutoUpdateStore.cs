using System.Text.Json;
using System.Text.RegularExpressions;

namespace StarBridge.HostRuntime.Updates;

internal sealed record AutoUpdatePreferences(
    bool Enabled = true, bool TestChannel = false, DateTimeOffset? LastSeenIssuedAt = null,
    string? LastSeenPayloadSha256 = null, Guid ReadyGeneration = default)
{
    public DateTimeOffset? LastDeltaIssuedAt { get; init; }
    public string? LastDeltaPayloadSha256 { get; init; }
    public HashSet<string> PatchFailedVersions { get; init; } = [];
    public HashSet<string> SilentInstallFailures { get; init; } = [];
    public SilentUpdateReceipt? LastSilentUpdate { get; init; }
    public SilentUpdateReceipt? LastSilentRollback { get; init; }
    public string? SeenSilentUpdateNotice { get; init; }
    public HashSet<string> BlockedVersions { get; init; } = [];
    public Dictionary<string, int> Failures { get; init; } = new(StringComparer.Ordinal);
    public string? ServiceStatusVersion { get; init; }
    public bool CurrentVersionBlocked { get; init; }
    public DateTimeOffset? NoticeIssuedAt { get; init; }
    public string? NoticePayloadSha256 { get; init; }
    public string? NoticeVersion { get; init; }
    public string? EndOfServiceAt { get; init; }
}

internal sealed record SilentUpdateReceipt(string FromVersion, string ToVersion, DateTimeOffset InstalledAt);

internal sealed record AutoUpdateReady(
    string Version, string Sha256, long Bytes, string FileName, string ManifestBase64, DateTimeOffset PreparedAt,
    AutoUpdateFileId? PackageId = null, Guid ReadyGeneration = default, DeltaReady? Patch = null);

internal sealed class AutoUpdateStore(string dataRoot, Action<string>? diagnostic = null)
{
    private const string StateName = "state.json", ReadyName = "ready.json";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly Regex PackageName = new("\\A[0-9a-f]{64}\\.(partial|exe)\\z",
        RegexOptions.CultureInvariant);
    private static readonly Regex StagingPackageName = new("\\A[0-9a-f]{64}\\.[0-9a-f]{8}\\.partial\\z",
        RegexOptions.CultureInvariant);
    private readonly object _gate = new();
    private readonly string _dataRoot = Path.IsPathFullyQualified(dataRoot) ? dataRoot : Path.GetFullPath(dataRoot);
    private readonly Action<string> _diagnostic = diagnostic ?? AutoUpdateDiagnostics.Write;

    internal AutoUpdateDirectories OpenDirectories() =>
        AutoUpdateDirectories.Open(_dataRoot, create: true)!;

    internal void ValidateDirectories()
    {
        _ = AutoUpdateDirectories.Open(_dataRoot, create: false);
    }

    internal AutoUpdatePreferences ReadState()
    {
        lock (_gate)
        {
            try
            {
                var directories = AutoUpdateDirectories.Open(_dataRoot, create: false);
                return directories is null ? new() : ReadState(directories.Root) ?? new();
            }
            catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error)) { return new(); }
        }
    }

    // Decisions must not silently discard replay watermarks on a sharing or I/O failure.
    internal AutoUpdatePreferences ReadStateForCheck()
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            return ReadState(directories.Root) ?? new();
        }
    }

    internal AutoUpdatePreferences UpdateState(Func<AutoUpdatePreferences, AutoUpdatePreferences> change)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var previous = ReadState(directories.Root) ?? new();
            var state = change(previous);
            var channelChanged = state.TestChannel != previous.TestChannel;
            if (channelChanged) state = state with { ReadyGeneration = Guid.NewGuid() };
            Write(directories.Root, StateName, state);
            if (channelChanged) DeleteReady(directories.Root);
            return state;
        }
    }

    internal void MarkPatchFailed(string version)
    {
        _ = ApplicationUpdateVersion.Parse(version);
        UpdateState(state => { state.PatchFailedVersions.Add(version); return state; });
    }
    internal static string PackageKey(string version, string sha256) => ApplicationUpdateVersion.Parse(version) + "|" + sha256.ToLowerInvariant();
    internal void MarkSilentInstallFailed(string version, string sha256) => UpdateState(state => {
        state.SilentInstallFailures.Add(PackageKey(version, sha256)); return state;
    });

    internal void AddBlockedVersion(string version)
    {
        _ = ApplicationUpdateVersion.Parse(version);
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var directory = directories.Root;
            var state = ReadState(directory) ?? new();
            state.BlockedVersions.Add(version);
            var readable = TryReadReadyRecord(directory, out var ready);
            var revoke = !readable || ready is not null && SameVersion(ready.Version, version);
            Write(directory, StateName, revoke ? state with { ReadyGeneration = Guid.NewGuid() } : state);
            if (revoke) DeleteReady(directory);
        }
    }

    internal AutoUpdateReady? ReadReady()
    {
        lock (_gate)
        {
            try
            {
                var directories = AutoUpdateDirectories.Open(_dataRoot, create: false);
                if (directories is null) return null;
                var ready = ReadReadyRecord(directories.Root);
                var state = ReadState(directories.Root);
                if (ready?.PackageId is not { } id || state is null ||
                    ready.ReadyGeneration != state.ReadyGeneration ||
                    state.BlockedVersions.Any(version => SameVersion(version, ready.Version)) ||
                    state.SilentInstallFailures.Contains(PackageKey(ready.Version, ready.Sha256)) ||
                    ready.Patch is not null && state.PatchFailedVersions.Any(version => SameVersion(version, ready.Version))) return null;
                using var file = directories.Downloads.Open(ready.FileName);
                return file?.Id == id && file.Stream.Length == ready.Bytes ? ready : null;
            }
            catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error)) { return null; }
        }
    }

    internal void WriteReady(AutoUpdateReady ready, AutoUpdateFile package)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var state = ReadState(directories.Root) ?? throw new InvalidDataException("auto-update-state-unavailable");
            package.Check();
            if (package.Name != ready.FileName || package.Stream.Length != ready.Bytes ||
                state.BlockedVersions.Any(version => SameVersion(version, ready.Version)))
                throw new InvalidDataException("auto-update-ready-rejected");
            Write(directories.Root, ReadyName,
                ready with { PackageId = package.Id, ReadyGeneration = state.ReadyGeneration });
        }
    }

    // Rotate the generation in the same transaction as the replay watermark.
    // This invalidates a ready record even when it cannot be opened or deleted.
    // False when a newer one was accepted meanwhile: this one must not be used then.
    internal bool AcceptManifest(DateTimeOffset issuedAt, string payloadSha, FlutterUpdateChannelRelease? release,
        string? currentVersion = null, bool currentVersionBlocked = false)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var directory = directories.Root;
            var state = ReadState(directory) ?? new();
            // A newer manifest may have been accepted while this one was in flight;
            // the watermark is only ever moved forward, under the write lock.
            if (state.LastSeenIssuedAt is { } seen && (issuedAt < seen ||
                issuedAt == seen && state.LastSeenPayloadSha256 != payloadSha)) return false;
            _ = TryReadReadyRecord(directory, out var ready);
            var revoke = ready is null || release is null || ready.Version != release.Version ||
                (ready.Patch is null ? ready.Sha256 != release.DownloadSha256 || ready.Bytes != release.DownloadBytes : ready.Patch.FullPackageSha256 != release.DownloadSha256);
            Write(directory, StateName, state with
            {
                LastSeenIssuedAt = issuedAt,
                LastSeenPayloadSha256 = payloadSha,
                ServiceStatusVersion = currentVersion ?? state.ServiceStatusVersion,
                CurrentVersionBlocked = currentVersion is null ? state.CurrentVersionBlocked : currentVersionBlocked,
                ReadyGeneration = revoke ? Guid.NewGuid() : state.ReadyGeneration
            });
            if (revoke) DeleteReady(directory);
            return true;
        }
    }

    internal void MarkCurrentBlocked(IReadOnlyList<string> versions, Func<InstalledUpdateRegistration>? readRegistration = null)
    {
        if (versions.Count == 0) return;
        // Called only after signature/replay acceptance. No network on startup.
        try {
            var registration = (readRegistration ?? InstalledUpdateRegistration.Read)();
            registration.RequireShape();
            var health = InstalledLaunchHealth.Read(registration.Directory);
            if (!SameVersion(registration.Version, health.Version)) return;
            if (!versions.Any(v => SameVersion(v, health.Version))) return;
            var candidate = InstalledLaunchHealth.Candidate(registration.Directory, health);
            if (!InstalledUpdateRegistration.Same(candidate.Plan.DataRoot, _dataRoot)) return;
            using var gate = InstalledLaunchHealth.Lock(health.Workspace);
            var current = InstalledLaunchHealth.Read(registration.Directory);
            if (current.Nonce != health.Nonce || current.Version != health.Version || current.Workspace != health.Workspace) return;
            InstalledLaunchHealth.Write(registration.Directory, current with { Blocked = true });
        } catch { /* Invalid/missing installation state leaves the current client alone. */ }
    }

    // A null release revokes any prepared update when automatic updates are disabled.
    internal void RevokeReady(FlutterUpdateChannelRelease? release)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var directory = directories.Root;
            var readable = TryReadReadyRecord(directory, out var ready);
            if (release is not null && readable && (ready?.Patch?.FullPackageSha256 ?? ready?.Sha256) != release.DownloadSha256) return;
            var state = ReadState(directory) ?? new();
            Write(directory, StateName, state with { ReadyGeneration = Guid.NewGuid() });
            DeleteReady(directory);
        }
    }

    private void DeleteReady(AutoUpdateDirectory directory)
    {
        TryDelete(directory, ReadyName, "clear-ready");
        TryDelete(directory, Backup(ReadyName), "clear-ready-backup");
    }

    internal static string PackageFileName(string sha256, string suffix)
    {
        var name = sha256 + suffix;
        if (!PackageName.IsMatch(name)) throw new InvalidDataException("invalid-package-name");
        return name;
    }

    internal static bool IsStagingPackageName(string name) => StagingPackageName.IsMatch(name);

    internal void CleanOtherPackages(AutoUpdateDirectory directory, IReadOnlyList<string> names, string sha256)
    {
        foreach (var name in names)
            if (IsStagingPackageName(name) ||
                PackageName.IsMatch(name) && !name.StartsWith(sha256 + ".", StringComparison.Ordinal))
                TryDelete(directory, name, "clean-package");
    }

    private static AutoUpdatePreferences? ReadState(AutoUpdateDirectory directory)
    {
        var state = Read<AutoUpdatePreferences>(directory, StateName);
        return state is { BlockedVersions: not null, Failures: not null, PatchFailedVersions: not null, SilentInstallFailures: not null } &&
            state.PatchFailedVersions.All(IsVersion) &&
            state.SilentInstallFailures.All(key => key.Split('|') is [var version, var hash] &&
                IsVersion(version) && FlutterUpdateChannelRelease.IsLowerHex(hash, 64)) &&
            (state.LastDeltaIssuedAt is null ? state.LastDeltaPayloadSha256 is null :
                FlutterUpdateChannelRelease.IsLowerHex(state.LastDeltaPayloadSha256, 64)) &&
            (state.LastSeenIssuedAt is null ? state.LastSeenPayloadSha256 is null :
                FlutterUpdateChannelRelease.IsLowerHex(state.LastSeenPayloadSha256, 64)) &&
            state.BlockedVersions.All(IsVersion) &&
            state.Failures.All(failure => IsVersion(failure.Key) && failure.Value is >= 1 and <= 3)
            ? state : null;
    }

    private static AutoUpdateReady? ReadReadyRecord(AutoUpdateDirectory directory)
    {
        var ready = Read<AutoUpdateReady>(directory, ReadyName);
        if (ready is null || !FlutterUpdateChannelRelease.IsLowerHex(ready.Sha256, 64) ||
            ready.FileName != ready.Sha256 + ".exe" ||
            ready.Bytes is <= 0 or > FlutterUpdateManifestVerifier.MaximumPackageBytes ||
            ready.PreparedAt == default || string.IsNullOrEmpty(ready.ManifestBase64) ||
            ready.ManifestBase64.Length > ((FlutterInstallerManifestV3.MaximumManifestBytes + 2) / 3) * 4)
            return null;
        try
        {
            _ = ApplicationUpdateVersion.Parse(ready.Version);
            _ = FlutterInstallerManifestV3.Read(Convert.FromBase64String(ready.ManifestBase64));
            if (ready.Patch is { } patch)
            {
                if (patch.PayloadInventoryPath != "_starbridge/payload-files-v1.json" ||
                    patch.PayloadDigestDomain != "starbridge-flutter-files-v1" || !patch.VerifyAllPayloadFiles ||
                    patch.DeltaManifestBase64 is null || patch.DeltaManifestBase64.Length > ((FlutterDeltaManifest.MaximumBytes + 2) / 3) * 4)
                    return null;
                var delta = FlutterDeltaManifest.Read(Convert.FromBase64String(patch.DeltaManifestBase64));
                if (delta.ToVersion != ready.Version || delta.FullPackageSha256 != patch.FullPackageSha256 ||
                    !delta.Patches.Any(p => p.FromVersion == patch.FromVersion && p.FromFilesSha256 == patch.FromFilesSha256 &&
                        p.DownloadSha256 == ready.Sha256 && p.DownloadBytes == ready.Bytes)) return null;
            }
            return ready;
        }
        catch (Exception error) when (error is InvalidDataException or ArgumentException or FormatException
            or JsonException or InvalidOperationException or KeyNotFoundException)
        { return null; }
    }

    private bool TryReadReadyRecord(AutoUpdateDirectory directory, out AutoUpdateReady? ready)
    {
        try { ready = ReadReadyRecord(directory); return true; }
        catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error))
        {
            ready = null;
            _diagnostic($"step=read-ready {AutoUpdateDiagnostics.Failure(error)}");
            return false;
        }
    }

    private static T? Read<T>(AutoUpdateDirectory directory, string name) where T : class
    {
        try
        {
            using var file = OpenMetadata(directory, name);
            return file is not null && file.Stream.Length <= 256 * 1024
                ? JsonSerializer.Deserialize<T>(file.Stream, Json) : null;
        }
        catch (JsonException) { return null; }
    }

    private void Write<T>(AutoUpdateDirectory directory, string name, T value) =>
        ReplaceMetadata(directory, name, stream => JsonSerializer.Serialize(stream, value, Json), _diagnostic);

    internal static AutoUpdateFile LockMetadata(AutoUpdateDirectory directory) =>
        directory.Open("metadata.lock", share: FileShare.None, disposition: AutoUpdateFiles.OpenIf)!;

    private static string Backup(string name) => name + ".previous";

    internal static AutoUpdateFile? OpenMetadata(AutoUpdateDirectory directory, string name) =>
        directory.Open(name, share: FileShare.Read | FileShare.Delete) ??
        directory.Open(Backup(name), share: FileShare.Read | FileShare.Delete);

    internal static void ReplaceMetadata(AutoUpdateDirectory directory, string name, Action<FileStream> write,
        Action<string> diagnostic)
    {
        var temporaryName = Guid.NewGuid().ToString("N") + ".tmp";
        var temporaryPath = @"\\?\" + Path.Combine(directory.Path, temporaryName);
        var created = false;
        var published = false;
        try
        {
            using (var temporary = new FileStream(temporaryPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                write(temporary);
                temporary.Flush(flushToDisk: true);
            }
            directory.Move(temporaryName, name, overwrite: true);
            published = true;
            TryDelete(directory, Backup(name), "metadata-backup", diagnostic);
        }
        finally
        {
            if (created && !published) TryDelete(directory, temporaryName, "metadata-temp", diagnostic);
        }
    }

    private void TryDelete(AutoUpdateDirectory directory, string name, string step) =>
        TryDelete(directory, name, step, _diagnostic);

    private static void TryDelete(AutoUpdateDirectory directory, string name, string step, Action<string> diagnostic)
    {
        try { directory.Delete(name); }
        catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error))
        { diagnostic($"step={step} {AutoUpdateDiagnostics.Failure(error)}"); }
    }

    private static bool SameVersion(string value, string expected) =>
        ApplicationUpdateVersion.Parse(value) == ApplicationUpdateVersion.Parse(expected);

    private static bool IsVersion(string? value)
    {
        try { _ = ApplicationUpdateVersion.Parse(value); return true; }
        catch (InvalidDataException) { return false; }
    }
}
