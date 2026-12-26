using System.Security.Cryptography;
using System.Text.Json;

namespace StarBridge.HostRuntime.Wallpapers;

internal sealed record WallpaperDownloadSettings(string Line = "auto", bool AutoDownloadUnlocked = true);
internal sealed record WallpaperSignedBytes(byte[] Manifest, byte[] Signature);
internal sealed record WallpaperManifestFloor(long Version, string Sha256);
internal sealed record WallpaperFile(string PackId, string ImageId, string Sha256, long Size, DateTimeOffset? VisitorUse);

internal sealed class WallpaperStorage(string root, string? assets, TimeProvider clock, long visitorLimit)
{
    internal const long VisitorLimit = 300L * 1024 * 1024;
    private const string LegacyPack = "bundled-074";
    private sealed record Cache(string? Pinned, WallpaperFile[] Files, string[]? Cleared = null);
    private readonly HashSet<string> _cleared = new(StringComparer.Ordinal);
    internal bool Cleared(string pack) => _cleared.Contains(pack);

    internal void MarkCleared(string pack, bool cleared)
    {
        if (!(cleared ? _cleared.Add(pack) : _cleared.Remove(pack))) return;
        try { SaveCache(); }
        catch
        {
            if (cleared) _cleared.Remove(pack);
            else _cleared.Add(pack);
            throw;
        }
    }
    private readonly Dictionary<(string Pack, string Id, string Hash), WallpaperFile> _files = [];
    private static readonly HashSet<string> Bundled = new(StringComparer.Ordinal)
    {
        "sc-4k-exterior-3", "sc-11", "sc-22", "sc-qhd-interior-grd-brt", "formation-flight"
    };
    internal string? Pinned { get; private set; }
    private readonly string _root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(root));
    internal string PathFor(string pack, WallpaperImage image) => Path.Combine(_root, pack, image.FileName);
    private string PathFor(WallpaperFile file) => Path.Combine(_root, file.PackId, WallpaperManifest.FileName(file.ImageId, file.Sha256));

    internal void RequireSafePath(string path)
    {
        var full = Path.GetFullPath(path);
        if (!full.StartsWith(_root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new IOException("wallpaper-path-outside-root");
        RequireNoReparsePoint(full);
    }

    private static void RequireNoReparsePoint(string path)
    {
        if (Path.GetDirectoryName(path) is { } parent) RequireNoReparsePoint(parent);
        try
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("wallpaper-reparse-point");
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { }
    }

    private bool SafeFileExists(string path)
    {
        try
        {
            RequireSafePath(path);
            return File.Exists(path);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    private void DeleteFile(string path)
    {
        RequireSafePath(path);
        File.Delete(path);
    }

    internal string? BundledFile(string id)
    {
        if (assets is null || !Bundled.Contains(id)) return null;
        var path = Path.Combine(assets, id + ".jpg");
        try
        {
            RequireNoReparsePoint(path);
            return File.Exists(path) ? path : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    internal string? Thumbnail(WallpaperImage image)
    {
        if (assets is null) return null;
        var path = Path.Combine(assets, "thumbs", image.Id + ".jpg");
        try
        {
            RequireNoReparsePoint(path);
            return File.Exists(path) && Matches(path, new FileInfo(path).Length, image.ThumbnailSha256) ? path : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    internal WallpaperSignedBytes? Snapshot()
    {
        if (assets is null) return null;
        var manifest = Path.Combine(assets, "manifest-snapshot.json");
        RequireNoReparsePoint(manifest);
        RequireNoReparsePoint(manifest + ".sig");
        if (!File.Exists(manifest) || !File.Exists(manifest + ".sig")) return null;
        return new(ReadBounded(manifest, WallpaperManifest.MaxBytes), ReadBounded(manifest + ".sig", 8192));
    }

    internal WallpaperSignedBytes? ReadManifest() => Read<WallpaperSignedBytes>("verified-manifest.json", 3 * WallpaperManifest.MaxBytes);
    private readonly HashSet<(string Pack, string Id, string Hash, long Size)> _signedFiles = [];
    internal IEnumerable<string> KnownIds(string pack) => _signedFiles.Where(file => file.Pack == pack).Select(file => file.Id);
    internal void Trust(WallpaperManifest manifest)
    {
        foreach (var pack in manifest.Packs)
            foreach (var image in pack.Images) _signedFiles.Add((pack.Id, image.Id, image.Sha256, image.Size));
    }

    internal WallpaperManifestFloor? ReadManifestFloor()
    {
        var floor = Read<WallpaperManifestFloor>("manifest-floor.json", 4096);
        if (floor is not null && (floor.Version <= 0 || !WallpaperManifest.ValidHash(floor.Sha256)))
            throw new InvalidDataException("manifest-floor");
        return floor;
    }

    internal void SaveManifestProof(WallpaperManifestFloor floor, WallpaperSignedBytes bytes)
    {
        var history = Path.Combine("manifest-history", floor.Version.ToString(System.Globalization.CultureInfo.InvariantCulture) + ".json");
        Write(history, bytes);
        Write("manifest-floor.json", floor);
    }

    internal void SaveManifestCache(WallpaperSignedBytes bytes) => Write("verified-manifest.json", bytes);

    internal IReadOnlyList<WallpaperSignedBytes> ReadProofs()
    {
        var proofs = new List<WallpaperSignedBytes>();
        var folder = Path.Combine(_root, "manifest-history");
        try
        {
            RequireSafePath(folder);
            if (!Directory.Exists(folder)) return proofs;
            foreach (var path in Directory.EnumerateFiles(folder, "*.json"))
            {
                try
                {
                    RequireSafePath(path);
                    var proof = JsonSerializer.Deserialize<WallpaperSignedBytes>(
                        ReadBounded(path, 3 * WallpaperManifest.MaxBytes), WallpaperManifest.Json);
                    if (proof is not null) proofs.Add(proof);
                }
                // One oversized or unreadable history file must not stop recovery from the others (W1 R2).
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or InvalidDataException) { }
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException) { }
        return proofs;
    }
    internal WallpaperDownloadSettings ReadSettings()
    {
        try
        {
            var result = Read<WallpaperDownloadSettings>("preferences.json", 4096);
            return result?.Line is "auto" or "jp" or "hk" ? result : new();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException) { return new(); }
    }
    internal void SaveSettings(WallpaperDownloadSettings settings) => Write("preferences.json", settings);

    internal void LoadCache()
    {
        try
        {
            var cache = Read<Cache>("cache.json", WallpaperManifest.MaxBytes);
            if (cache?.Files is null) return;
            _cleared.UnionWith((cache.Cleared ?? []).Where(WallpaperManifest.ValidId));
            Pinned = WallpaperManifest.ValidId(cache.Pinned) ? cache.Pinned : null;
            foreach (var file in cache.Files)
                if (file is not null && WallpaperManifest.ValidId(file.PackId) && WallpaperManifest.ValidId(file.ImageId) &&
                    file.PackId != "manifest-history" && WallpaperManifest.ValidHash(file.Sha256) &&
                    file.Size > 0 && SafeFileExists(PathFor(file)))
                    _files[(file.PackId, file.ImageId, file.Sha256)] = file;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException) { }
    }

    internal void Pin(string? id)
    {
        if (Pinned == id) return;
        var old = Pinned;
        Pinned = id;
        try { SaveCache(); }
        catch { Pinned = old; throw; }
    }

    internal void ImportBundled(string id, WallpaperPack? pack, WallpaperImage? image)
    {
        if (BundledFile(id) is not { } source) return;
        using var input = File.OpenRead(source);
        var hash = Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant();
        var targetPack = image?.Sha256 == hash && image.Size == input.Length ? pack!.Id : LegacyPack;
        var file = new WallpaperFile(targetPack, id, hash, input.Length, null);
        var path = PathFor(file);
        RequireSafePath(path);
        if (!Matches(path, file.Size, hash))
        {
            var temporary = path + ".import";
            RequireSafePath(temporary);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            DeleteFile(temporary);
            input.Position = 0;
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write))
                input.CopyTo(output);
            RequireSafePath(temporary);
            if (!Matches(temporary, file.Size, hash))
            {
                DeleteFile(temporary);
                return;
            }
            RequireSafePath(path);
            File.Move(temporary, path, true);
        }
        _files[(file.PackId, file.ImageId, file.Sha256)] = file;
        SaveCache();
    }

    internal string? Existing(string pack, WallpaperImage image)
    {
        var path = PathFor(pack, image);
        return MatchesLocal(path, image.Size, image.Sha256) ? path : null;
    }

    internal string? Previous(string id, bool allowRemote)
    {
        if (allowRemote)
        {
            foreach (var file in _files.Values.Where(item => item.ImageId == id && item.PackId != LegacyPack).Reverse())
            {
                var path = PathFor(file);
                if (_signedFiles.Contains((file.PackId, id, file.Sha256, file.Size)) &&
                    MatchesLocal(path, file.Size, file.Sha256)) return path;
            }
        }
        if (BundledFile(id) is not { } source) return null;
        try
        {
            using var input = File.OpenRead(source);
            var hash = Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant();
            var path = PathFor(new WallpaperFile(LegacyPack, id, hash, input.Length, null));
            return MatchesLocal(path, input.Length, hash) ? path : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    internal void TouchVisitor(string path)
    {
        foreach (var (key, file) in _files)
        {
            if (!file.VisitorUse.HasValue || PathFor(file) != path) continue;
            _files[key] = file with { VisitorUse = clock.GetUtcNow() };
            SaveCache();
            return;
        }
    }

    internal void Record(string pack, WallpaperImage image, bool visitor)
    {
        var key = (pack, image.Id, image.Sha256);
        var existing = _files.GetValueOrDefault(key);
        DateTimeOffset? visitorUse = visitor && (existing is null || existing.VisitorUse.HasValue)
            ? clock.GetUtcNow() : null;
        _files[key] = new(pack, image.Id, image.Sha256, image.Size, visitorUse);
        foreach (var old in _files.Values.Where(file => file.ImageId == image.Id &&
            (file.PackId != pack || file.Sha256 != image.Sha256)).ToArray())
        {
            if (PathFor(old) == PathFor(pack, image)) _files.Remove((old.PackId, old.ImageId, old.Sha256));
            else Remove(old);
        }
        Trim();
    }

    internal void Trim()
    {
        var visitors = _files.Values.Where(file => file.VisitorUse.HasValue && file.ImageId != Pinned)
            .OrderBy(file => file.VisitorUse).ToArray();
        var size = visitors.Sum(file => file.Size);
        foreach (var file in visitors)
        {
            if (size <= visitorLimit) break;
            Remove(file);
            size -= file.Size;
        }
        SaveCache();
    }

    internal long PackSize(string pack) => _files.Values.Where(file => file.PackId == pack && SafeFileExists(PathFor(file))).Sum(file => file.Size);

    internal bool HasPin(string pack, IReadOnlySet<string> ids) => Pinned is { } pin &&
        (ids.Contains(pin) || _files.Values.Any(file => file.PackId == pack && file.ImageId == pin));

    internal void Delete(string pack, IReadOnlySet<string> ids, bool withdrawn)
    {
        if (!withdrawn && HasPin(pack, ids)) throw new InvalidOperationException("wallpaper.in_use");
        var directory = Path.Combine(_root, pack);
        RequireSafePath(directory);
        if (Directory.Exists(directory))
        {
            var names = _signedFiles.Where(file => file.Pack == pack)
                .Select(file => WallpaperManifest.FileName(file.Id, file.Hash))
                .Concat(_files.Values.Where(file => file.PackId == pack)
                    .Select(file => WallpaperManifest.FileName(file.ImageId, file.Sha256)))
                .SelectMany(name => new[] { name, name + ".part", name + ".import" })
                .ToHashSet(StringComparer.OrdinalIgnoreCase);
            var paths = Directory.EnumerateFiles(directory)
                .Where(path => names.Contains(Path.GetFileName(path))).ToArray();
            foreach (var path in paths) RequireSafePath(path);
            foreach (var path in paths) DeleteFile(path);
        }
        foreach (var file in _files.Values.Where(file => file.PackId == pack ||
            withdrawn && ids.Contains(file.ImageId)).ToArray()) Remove(file);
        SaveCache();
    }

    private bool MatchesLocal(string path, long size, string hash)
    {
        try
        {
            RequireSafePath(path);
            return Matches(path, size, hash);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    internal static bool Matches(string path, long size, string hash)
    {
        if (!File.Exists(path)) return false;
        try
        {
            using var input = File.OpenRead(path);
            return input.Length == size && Convert.ToHexString(SHA256.HashData(input)).Equals(hash, StringComparison.OrdinalIgnoreCase);
        }
        catch (FileNotFoundException) { return false; }
    }

    private void Remove(WallpaperFile file)
    {
        DeleteFile(PathFor(file));
        _files.Remove((file.PackId, file.ImageId, file.Sha256));
    }
    private void SaveCache() => Write("cache.json", new Cache(Pinned, _files.Values.ToArray(), _cleared.ToArray()));
    private T? Read<T>(string name, int limit)
    {
        var path = Path.Combine(_root, name);
        RequireSafePath(path);
        return File.Exists(path) ? JsonSerializer.Deserialize<T>(ReadBounded(path, limit), WallpaperManifest.Json) : default;
    }

    private static byte[] ReadBounded(string path, int limit)
    {
        using var stream = File.OpenRead(path);
        if (stream.Length > limit) throw new InvalidDataException("wallpaper-file-size");
        var bytes = new byte[(int)stream.Length];
        stream.ReadExactly(bytes);
        return bytes;
    }

    private void Write<T>(string name, T item)
    {
        var path = Path.Combine(_root, name);
        RequireSafePath(path);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        RequireSafePath(temporary);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        try
        {
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write))
            {
                JsonSerializer.Serialize(output, item, WallpaperManifest.Json);
                output.Flush(flushToDisk: true);
            }
            RequireSafePath(path);
            RequireSafePath(temporary);
            File.Move(temporary, path, true);
        }
        finally
        {
            if (SafeFileExists(temporary)) DeleteFile(temporary);
        }
    }
}
