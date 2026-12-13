using System.Text;
using System.Security.Cryptography;

namespace StarBridge.HostRuntime.Storage;

/// <summary>Consumes the installer's literal UTF-8 path before any product stores
/// open. Only initialises empty roots; existing data must migrate through Settings.</summary>
public static class HostDataRootPending
{
    public const string FileName = "pending-data-root.path";
    public const string FailedFileName = "pending-data-root.failed";

    public static void Apply(string bootstrap, CancellationToken cancellation = default, string? installDirectory = null) =>
        Apply(bootstrap, cancellation, null, null, installDirectory);

    internal static void Apply(string bootstrap, CancellationToken cancellation,
        Func<string, DriveType>? driveType, Action<string>? writeProbe, string? installDirectory = null,
        Func<string, IEnumerable<string>>? enumerateSource = null, StoragePreflightGuard? preflight = null,
        Func<string, FileAttributes>? attributeProbe = null)
    {
        bootstrap = StorageRootLocator.Normalize(bootstrap);
        var pending = Path.Combine(bootstrap, FileName);
        if (!Path.Exists(pending)) return;
        var marker = Path.Combine(bootstrap, FailedFileName);
        string? hash = null;
        var locatorPresent = Path.Exists(Path.Combine(bootstrap, StorageRootLocator.FileName));
        var source = StorageRootLocator.Read(bootstrap);
        var destination = source; // Corrupt/refused input never becomes a result path.
        var results = new StorageMigrationResultStore(bootstrap);
        void Record(string state, string? code = null)
        {
            try { results.Write(state, source, destination, code, preflight); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        }
        try
        {
            cancellation.ThrowIfCancellationRequested();
            var bytes = ReadBounded(pending, out hash);
            hash = Convert.ToHexString(SHA256.HashData(bytes));
            try { if (File.Exists(marker) && File.ReadAllText(marker) == hash) return; }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
            var selected = Read(bytes);
            // A completed migration may leave a locked pending file behind.
            // Check before validation, which rejects an already populated root.
            if (Path.IsPathFullyQualified(selected))
            {
                var normalized = StorageRootLocator.Normalize(selected);
                if (StorageMigrationDestination.Equal(source, normalized) ||
                    StorageMigrationDestination.Equal(source, Path.Combine(normalized, "StarBridge"))) return;
            }
            var validation = StorageMigrationDestination.Check(source, selected,
                driveType: driveType, writeProbe: writeProbe, bootstrapRoot: bootstrap, installDirectory: installDirectory,
                attributeProbe: attributeProbe, cancellation: cancellation);
            preflight?.Check();
            if (validation.RefusalCode is not null)
            {
                Record("migration-failed", validation.RefusalCode);
                return;
            }
            destination = validation.Destination!;
            if (StorageMigrationDestination.Equal(source, destination)) return;
            if (HasProductData(source, bootstrap, locatorPresent, enumerateSource))
            {
                Record("migration-failed", "use-settings-migration");
                return;
            }
            // Older WPF instances may not participate in the activity lease.
            StorageMigrationWpfGuard.RequireStopped();
            preflight?.Check();
            var lease = StorageActivityLease.AcquireMigration(bootstrap, preflight);
            using (preflight is null ? lease : preflight.Hold(lease))
            {
                if (!StorageMigrationDestination.Equal(StorageRootLocator.Read(bootstrap), source))
                    throw new IOException("Source locator changed.");
                if (HasProductData(source, bootstrap, locatorPresent, enumerateSource))
                {
                    Record("migration-failed", "use-settings-migration");
                    return;
                }
                if (File.Exists(Path.Combine(bootstrap, StorageMigrationTransaction.JournalName)))
                    throw new IOException("Unresolved migration journal.");
                preflight?.Check();
                Directory.CreateDirectory(destination);
                StorageMigrationDestination.Validate(source, destination, cancellation);
                cancellation.ThrowIfCancellationRequested();
                StorageRootLocator.Write(bootstrap, destination, preflight);
                Record("migrated");
            }
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or InvalidOperationException)
        {
            if (error is InvalidDataException && hash is not null)
            {
                try { if (File.Exists(marker) && File.ReadAllText(marker) == hash) return; }
                catch (Exception markerError) when (markerError is IOException or UnauthorizedAccessException) { }
            }
            // A post-commit result/journal failure must not claim the old root is active.
            var committed = StorageMigrationDestination.Equal(StorageRootLocator.Read(bootstrap), destination) &&
                !StorageMigrationDestination.Equal(source, destination);
            Record(committed ? "migrated" : "migration-failed",
                committed ? null : error is SourceUnavailableException ? "source-unavailable" :
                error is InvalidDataException ? "invalid-pending" : "migration-failed");
        }
        finally
        {
            // Timeout owns the failure marker/result. A late worker must neither
            // remove that pending identity nor replace the timeout result.
            if (preflight?.Abandoned != true)
            {
                try
                {
                    if (File.Exists(pending))
                    {
                        var attributes = File.GetAttributes(pending) & ~FileAttributes.ReadOnly;
                        void ClearReadOnly() => File.SetAttributes(pending, attributes);
                        if (preflight is null) ClearReadOnly(); else preflight.Publish(ClearReadOnly);
                    }
                    if (preflight is null) File.Delete(pending); else preflight.Publish(() => File.Delete(pending));
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                {
                    // Preserve the exact identity even when Windows denies deletion.
                    try
                    {
                        preflight?.Check();
                        if (hash is not null) WriteFailureMarker(marker, hash, preflight);
                    }
                    catch (Exception markerError) when (markerError is IOException or UnauthorizedAccessException) { }
                }
            }
        }
    }

    internal static void RecordPreflightTimeout(string bootstrap)
    {
        try
        {
            var pending = Path.Combine(bootstrap, FileName);
            if (File.Exists(pending))
            {
                string? identity = null;
                try { identity = Convert.ToHexString(SHA256.HashData(ReadBounded(pending, out identity))); }
                catch (InvalidDataException) { }
                if (identity is not null)
                    WriteFailureMarker(Path.Combine(bootstrap, FailedFileName), identity);
            }
            var source = StorageRootLocator.Read(bootstrap);
            new StorageMigrationResultStore(bootstrap).Write("migration-failed", source, source, "preflight-timeout");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException)
        {
            System.Diagnostics.Trace.TraceWarning("Storage preflight-timeout bookkeeping unavailable: " + error.GetType().Name);
        }
    }

    private static void WriteFailureMarker(string marker, string identity, StoragePreflightGuard? preflight = null)
    {
        var temporary = marker + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            preflight?.Check();
            File.WriteAllText(temporary, identity, new UTF8Encoding(false));
            if (preflight is null) File.Move(temporary, marker, overwrite: true);
            else preflight.Publish(() => File.Move(temporary, marker, overwrite: true));
        }
        finally
        {
            if (preflight?.Abandoned != true && File.Exists(temporary))
            {
                if (preflight is null) File.Delete(temporary); else preflight.Publish(() => File.Delete(temporary));
            }
        }
    }

    private static byte[] ReadBounded(string pending, out string? identity)
    {
        const int limit = 131072;
        // Invalid inputs use metadata for the failure marker; never follow a link or hash oversized content.
        identity = "invalid:" + File.GetLastWriteTimeUtc(pending).Ticks;
        if ((File.GetAttributes(pending) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("Invalid pending locator.");
        var length = new FileInfo(pending).Length;
        identity += ":" + length;
        if (length > limit) throw new InvalidDataException("Invalid pending locator.");
        using var stream = File.OpenRead(pending);
        if (stream.Length > limit) throw new InvalidDataException("Invalid pending locator.");
        var bytes = new byte[limit];
        var count = 0;
        while (count < limit)
        {
            var read = stream.Read(bytes, count, limit - count);
            if (read == 0) break;
            count += read;
        }
        // Detect growth after the initial size check without reading beyond the cap.
        if (stream.Length > limit) throw new InvalidDataException("Invalid pending locator.");
        return bytes[..count];
    }

    private static string Read(byte[] bytes)
    {
        string value;
        try { value = new UTF8Encoding(false, true).GetString(bytes).TrimStart('\uFEFF'); }
        catch (DecoderFallbackException) { throw new InvalidDataException("Invalid pending encoding."); }
        if (string.IsNullOrWhiteSpace(value) || value != value.Trim() || value.IndexOfAny(['\r', '\n', '\0']) >= 0)
            throw new InvalidDataException("Pending locator must contain one path only.");
        return value;
    }

    private sealed class SourceUnavailableException(Exception inner) : IOException("Source root is unavailable.", inner);

    private static bool HasProductData(string source, string bootstrap, bool locatorPresent,
        Func<string, IEnumerable<string>>? enumerateSource)
    {
        try
        {
            // Exists hides access errors. Only a never-redirected default root may be absent.
            try { _ = File.GetAttributes(source); }
            catch (Exception error) when (error is DirectoryNotFoundException or FileNotFoundException)
            {
                if (!locatorPresent && StorageMigrationDestination.Equal(source, bootstrap)) return false;
                throw;
            }
            var entries = (enumerateSource ?? Directory.EnumerateFileSystemEntries)(source).ToArray();
            return entries.Any(entry => !StorageMigrationFiles.IsBootstrapOwned(Path.GetFileName(entry)));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            throw new SourceUnavailableException(error);
        }
    }
}
