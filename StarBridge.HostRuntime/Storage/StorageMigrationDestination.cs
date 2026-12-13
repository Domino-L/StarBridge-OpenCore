using System.Runtime.InteropServices;

namespace StarBridge.HostRuntime.Storage;

public sealed record StorageDestinationValidation(string? Destination, string? RefusalCode);

/// <summary>Shared installer/settings policy. The write probe creates and deletes
/// a temporary file in the nearest existing directory.</summary>
public static class StorageMigrationDestination
{
    public static StorageDestinationValidation Check(string sourceRoot, string selectedRoot,
        bool resolveNonEmptyFolder = true, Func<string, DriveType>? driveType = null,
        Action<string>? writeProbe = null, string? installDirectory = null, string? bootstrapRoot = null,
        Func<string, FileAttributes>? attributeProbe = null, CancellationToken cancellation = default)
    {
        try
        {
            var source = StorageRootLocator.Normalize(sourceRoot);
            if (string.IsNullOrWhiteSpace(selectedRoot) ||
                selectedRoot.Contains('\uFFFD') || selectedRoot.IndexOfAny(['\r', '\n', '\0']) >= 0)
                return Refuse("invalid-path");
            var destination = StorageRootLocator.Normalize(selectedRoot);
            var root = Path.GetPathRoot(destination);
            if (destination.StartsWith(@"\\", StringComparison.Ordinal) ||
                (driveType ?? ProbeDrive)(root!) != DriveType.Fixed) return Refuse("drive-not-fixed");
            if (Equal(destination, root)) return Refuse("drive-root");
            foreach (var protectedRoot in new[] { Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), installDirectory ?? AppContext.BaseDirectory })
            {
                if (string.IsNullOrWhiteSpace(protectedRoot)) continue;
                var normalized = Path.TrimEndingDirectorySeparator(Path.GetFullPath(protectedRoot));
                if (Equal(destination, normalized) || Nested(normalized, destination)) return Refuse("protected-directory");
            }
            cancellation.ThrowIfCancellationRequested();
            var refusal = CheckAncestors(destination, attributeProbe, cancellation);
            cancellation.ThrowIfCancellationRequested();
            if (refusal is not null) return Refuse(refusal);
            if (Equal(source, destination)) return new(destination, null);
            if (resolveNonEmptyFolder && Directory.Exists(destination) &&
                Directory.EnumerateFileSystemEntries(destination).Any() && !IsDataRoot(destination))
            {
                destination = Path.Combine(destination, "StarBridge");
                refusal = CheckAncestors(destination, attributeProbe, cancellation);
                if (refusal is not null) return Refuse(refusal);
            }
            if (Nested(source, destination) || Nested(destination, source)) return Refuse("overlapping-roots");
            if (bootstrapRoot is not null && !Equal(source, bootstrapRoot) &&
                (Equal(destination, bootstrapRoot) || Nested(destination, bootstrapRoot) || Nested(bootstrapRoot, destination)))
                return Refuse("overlapping-controls");
            // Never merge another data root or an occupied StarBridge child.
            if (Directory.Exists(destination) && Directory.EnumerateFileSystemEntries(destination).Any())
                return Refuse("destination-not-empty");
            var existing = destination;
            while (!Directory.Exists(existing)) existing = Path.GetDirectoryName(existing)
                ?? throw new DirectoryNotFoundException();
            cancellation.ThrowIfCancellationRequested();
            if (writeProbe is null) ProbeWrite(existing, cancellation); else writeProbe(existing);
            cancellation.ThrowIfCancellationRequested();
            return new(destination, null);
        }
        catch (UnauthorizedAccessException) { return Refuse("not-writable"); }
        catch (IOException) { return Refuse("destination-unavailable"); }
        catch (InvalidDataException) { return Refuse("invalid-path"); }
        catch (ArgumentException) { return Refuse("invalid-path"); }
        catch (NotSupportedException) { return Refuse("invalid-path"); }
    }

    // Journal/copy destinations are exact: never silently redirect after confirmation.
    public static string Validate(string sourceRoot, string destinationRoot, CancellationToken cancellation = default)
    {
        var result = Check(sourceRoot, destinationRoot, resolveNonEmptyFolder: false, cancellation: cancellation);
        return result.RefusalCode is null ? result.Destination! :
            throw new InvalidOperationException(result.RefusalCode);
    }

    internal static string? CheckAncestors(string destination, Func<string, FileAttributes>? attributeProbe = null,
        CancellationToken cancellation = default)
    {
        // Inspect the root before any child: probing a child can follow an ancestor
        // junction onto an unavailable server before we have rejected that junction.
        var ancestors = new Stack<string>();
        for (var current = destination; current is not null; current = Path.GetDirectoryName(current))
            ancestors.Push(current);
        foreach (var current in ancestors)
        {
            cancellation.ThrowIfCancellationRequested();
            FileAttributes attributes;
            try { attributes = (attributeProbe ?? File.GetAttributes)(current); }
            catch (FileNotFoundException) { break; }
            catch (DirectoryNotFoundException) { break; }
            if ((attributes & FileAttributes.ReparsePoint) != 0) return "reparse-point";
            if ((attributes & FileAttributes.Directory) == 0) return "not-directory";
        }
        return null;
    }

    // Inspect layout names only; never open account/configuration files.
    private static bool IsDataRoot(string directory) =>
        new[] { "data-root.path", "local-event-log.json", "application-preferences.v1.json" }
            .Any(name => File.Exists(Path.Combine(directory, name))) ||
        Directory.Exists(Path.Combine(directory, "local-contract-history-v1"));

    private static void ProbeWrite(string directory, CancellationToken cancellation)
    {
        var path = Path.Combine(directory, ".starbridge-write-" + Guid.NewGuid().ToString("N") + ".tmp");
        cancellation.ThrowIfCancellationRequested();
        using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None,
            1, FileOptions.DeleteOnClose))
        {
            cancellation.ThrowIfCancellationRequested();
            stream.WriteByte(0);
            cancellation.ThrowIfCancellationRequested();
            stream.Flush(true);
        }
        if (File.Exists(path)) throw new UnauthorizedAccessException();
    }

    private static DriveType ProbeDrive(string root) => OperatingSystem.IsWindows()
        ? (DriveType)GetDriveType(root) : new DriveInfo(root).DriveType;
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "GetDriveTypeW")]
    private static extern uint GetDriveType(string root);
    private static StorageDestinationValidation Refuse(string code) => new(null, code);
    internal static bool Equal(string first, string? second) => string.Equals(first, second, StringComparison.OrdinalIgnoreCase);
    private static bool Nested(string parent, string child) => child.StartsWith(
        Path.TrimEndingDirectorySeparator(parent) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
}
