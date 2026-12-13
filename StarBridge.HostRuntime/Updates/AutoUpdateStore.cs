using System.Text.Json;
using System.Text.RegularExpressions;

namespace StarBridge.HostRuntime.Updates;

internal sealed record AutoUpdatePreferences(
    bool Enabled = true, bool TestChannel = false, DateTimeOffset? LastSeenIssuedAt = null,
    string? LastSeenPayloadSha256 = null, Guid ReadyGeneration = default)
{
    public HashSet<string> BlockedVersions { get; init; } = [];
    public Dictionary<string, int> Failures { get; init; } = new(StringComparer.Ordinal);
}

internal sealed record AutoUpdateReady(
    string Version, string Sha256, long Bytes, string FileName, string ManifestBase64, DateTimeOffset PreparedAt,
    AutoUpdateFileId? PackageId = null, Guid ReadyGeneration = default);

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
            var state = change(ReadState(directories.Root) ?? new());
            Write(directories.Root, StateName, state);
            return state;
        }
    }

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
                    state.BlockedVersions.Any(version => SameVersion(version, ready.Version))) return null;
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
    internal void AcceptManifest(DateTimeOffset issuedAt, string payloadSha, FlutterUpdateChannelRelease? release)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var directory = directories.Root;
            var state = ReadState(directory) ?? new();
            _ = TryReadReadyRecord(directory, out var ready);
            var revoke = ready is null || release is null || ready.Version != release.Version ||
                ready.Sha256 != release.DownloadSha256 || ready.Bytes != release.DownloadBytes;
            Write(directory, StateName, state with
            {
                LastSeenIssuedAt = issuedAt,
                LastSeenPayloadSha256 = payloadSha,
                ReadyGeneration = revoke ? Guid.NewGuid() : state.ReadyGeneration
            });
            if (revoke) DeleteReady(directory);
        }
    }

    internal void RevokeReady(FlutterUpdateChannelRelease release)
    {
        lock (_gate)
        {
            var directories = OpenDirectories();
            using var writer = LockMetadata(directories.Root);
            var directory = directories.Root;
            var readable = TryReadReadyRecord(directory, out var ready);
            if (readable && ready?.Sha256 != release.DownloadSha256) return;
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
        return state is { BlockedVersions: not null, Failures: not null } &&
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
