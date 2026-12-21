using System.Security.Cryptography;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

// The delta-v1 signature binds the installer and OLD inventory, not the new
// inventory digest. New inventory is supplied by the verified signed installer;
// this verifies every entry and the complete payload set, plus the existing
// publisher/startup checks. Do not claim independent signed inventory binding.
internal static class InstalledDeltaPatch
{
    internal static FlutterDeltaPatch Verify(DeltaReady ready, FlutterUpdateChannelRelease full,
        string currentVersion, IReadOnlyDictionary<string, string> keys, DateTimeOffset now)
    {
        if (ready.PayloadInventoryPath != "_starbridge/payload-files-v1.json" ||
            ready.PayloadDigestDomain != "starbridge-flutter-files-v1" || !ready.VerifyAllPayloadFiles ||
            ApplicationUpdateVersion.Parse(ready.FromVersion) != ApplicationUpdateVersion.Parse(currentVersion) ||
            ready.FullPackageSha256 != full.DownloadSha256) throw new InvalidDataException("delta-plan");
        var delta = FlutterDeltaManifest.Read(Convert.FromBase64String(ready.DeltaManifestBase64));
        delta.Verify(full, keys, now, null, null);
        return delta.Patches.Single(p => p.FromVersion == ready.FromVersion && p.FromFilesSha256 == ready.FromFilesSha256);
    }

    internal static async Task PrepareAsync(string installation, DeltaReady ready, CancellationToken token,
        Func<long>? freeBytes = null)
    {
        // Fresh instance deliberately bypasses the download-time snapshot cache.
        var actual = await new FlutterDeltaInventory().ReadAsync(installation, ready.FromVersion, token);
        if (actual.Sha256 != ready.FromFilesSha256) throw new InvalidDataException("delta-baseline-changed");
        var free = (freeBytes ?? (() => new DriveInfo(Path.GetPathRoot(installation)!).AvailableFreeSpace))();
        if (free < checked(actual.CopyBytes + AutoUpdateDownloader.DiskReserve)) throw new IOException("delta-copy-space");
    }

    internal static async Task CopyAsync(string previous, string installation, CancellationToken token,
        Func<string, string, CancellationToken, Task>? copyFile = null)
    {
        if (Path.GetFileName(previous) != "previous") throw new InvalidDataException("delta-copy-source");
        InstalledUpdateFiles.RequireSibling(installation, Path.GetDirectoryName(previous)!);
        using var paths = new InstalledUpdatePathLease();
        paths.Tree(previous, token);
        paths.Directory(Path.GetDirectoryName(installation)!);
        InstalledUpdateFiles.Tree(previous);
        InstalledUpdateFiles.Plain(installation);
        if (Directory.Exists(installation) || File.Exists(installation)) throw new IOException("delta-copy-destination");
        Directory.CreateDirectory(installation);
        paths.Directory(installation);
        var pending = new Stack<(string Source, string Target)>();
        pending.Push((previous, installation));
        while (pending.TryPop(out var pair))
        {
            token.ThrowIfCancellationRequested();
            paths.Directory(pair.Source); paths.Directory(pair.Target);
            InstalledUpdateFiles.Plain(pair.Source); InstalledUpdateFiles.Plain(pair.Target);
            foreach (var entry in Directory.EnumerateFileSystemEntries(pair.Source))
            {
                token.ThrowIfCancellationRequested();
                InstalledUpdateFiles.Plain(entry);
                if ((File.GetAttributes(entry) & FileAttributes.ReparsePoint) != 0) throw new IOException("delta-copy-link");
                if (System.Text.RegularExpressions.Regex.IsMatch(Path.GetRelativePath(previous, entry).Replace('\\', '/'),
                    @"(?i)(^|/)(config|\.git)(/|$)|\.(log|env)$|(^|/)\.env|secret|credential|(^|/)application-.*\.ya?ml$|(^|/)appsettings"))
                    throw new InvalidDataException("delta-copy-private-file");
                var target = Path.Combine(pair.Target, Path.GetFileName(entry));
                InstalledUpdateFiles.Plain(target);
                if (Directory.Exists(entry)) { Directory.CreateDirectory(target); paths.Directory(target); pending.Push((entry, target)); }
                else if (copyFile is not null) await copyFile(entry, target, token);
                else {
                    using var input = paths.Read(entry);
                    using var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                    await input.CopyToAsync(output, token); output.Flush(true);
                }
            }
        }
        if (Path.GetFileName(previous) != "previous") throw new InvalidDataException("delta-copy-source");
        InstalledUpdateFiles.RequireSibling(installation, Path.GetDirectoryName(previous)!);
        InstalledUpdateFiles.Tree(previous); InstalledUpdateFiles.Tree(installation);
    }

    private sealed record Inventory(int SchemaVersion, FlutterPayloadFile[] Files);
    internal static async Task VerifyPayloadAsync(string installation, CancellationToken token, Action<string>? beforeRead = null)
    {
        using var paths = new InstalledUpdatePathLease();
        paths.Tree(installation, token);
        using var inventoryLease = paths.Read(Path.Combine(installation, "_starbridge", "payload-files-v1.json"));
        InstalledUpdateFiles.Tree(installation);
        var document = InstalledUpdateFiles.Read<JsonElement>(Path.Combine(installation, "_starbridge", "payload-files-v1.json"), 16 * 1024 * 1024);
        FlutterDeltaManifest.Fields(document, "schemaVersion", "files");
        foreach (var entry in document.GetProperty("files").EnumerateArray())
            FlutterDeltaManifest.Fields(entry, "path", "length", "sha256");
        var inventory = document.Deserialize<Inventory>(new JsonSerializerOptions(InstalledUpdateFiles.Json) {
            NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict }) ?? throw new InvalidDataException();
        if (inventory.SchemaVersion != 1 || inventory.Files is not { Length: > 0 and <= 100000 }) throw new InvalidDataException("delta-inventory");
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string? prior = null;
        foreach (var file in inventory.Files)
        {
            token.ThrowIfCancellationRequested();
            if (file.Path is null || file.Path.Length > 1024 || file.Path.Contains('\\') ||
                file.Path.Split('/').Any(p => p is "" or "." or ".." || p.EndsWith('.') || p.EndsWith(' ') ||
                    p.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
                    System.Text.RegularExpressions.Regex.IsMatch(p, @"(?i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])($|\.)")) ||
                !names.Add(file.Path) || prior is not null && StringComparer.Ordinal.Compare(prior, file.Path) >= 0 ||
                file.Length < 0 || !FlutterUpdateChannelRelease.IsLowerHex(file.Sha256, 64))
                throw new InvalidDataException("delta-inventory-entry");
            if (System.Text.RegularExpressions.Regex.IsMatch(file.Path,
                @"(?i)(^|/)(config|\.git|_starbridge)(/|$)|\.(pdb|log|env)$|(^|/)\.env|secret|credential|(^|/)application-.*\.ya?ml$|(^|/)appsettings") ||
                file.Path.Equals(InstalledLaunchHealth.FileName, StringComparison.OrdinalIgnoreCase) ||
                !file.Path.Contains('/') && file.Path.StartsWith("unins", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("delta-non-payload");
            prior = file.Path;
            var path = Path.GetFullPath(Path.Combine(installation, file.Path));
            if (!InstalledUpdateRegistration.Contains(installation, path)) throw new InvalidDataException();
            InstalledUpdateFiles.Plain(path);
            beforeRead?.Invoke(path);
            using var input = paths.Read(path);
            if (input.Length != file.Length || !CryptographicOperations.FixedTimeEquals(
                await SHA256.HashDataAsync(input, token), Convert.FromHexString(file.Sha256))) throw new InvalidDataException("delta-payload-mismatch");
        }
        // Also catches stale/deleted/extra payload files. Inventory excludes its
        // own reserved metadata and Inno files, exactly as the D1 contract does.
        var actual = await new FlutterDeltaInventory().ReadAsync(installation, "verify", token);
        if (actual.Sha256 != FlutterDeltaInventory.Digest(inventory.Files)) throw new InvalidDataException("delta-payload-set");
    }
}
