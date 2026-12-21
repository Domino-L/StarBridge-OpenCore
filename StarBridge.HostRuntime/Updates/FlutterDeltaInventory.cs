using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace StarBridge.HostRuntime.Updates;

internal sealed record FlutterPayloadFile(string Path, long Length, string Sha256);
internal sealed record FlutterPayloadDigest(string Sha256, long CopyBytes);

internal sealed class FlutterDeltaInventory
{
    private readonly Dictionary<string, FlutterPayloadDigest> _cache = new(StringComparer.Ordinal);
    private readonly object _gate = new();

    // A dedicated low-priority worker never changes the priority of a shared pool thread.
    // Only completed hashes are cached; cancellation/error never poisons the next attempt.
    internal Task<FlutterPayloadDigest> ReadAsync(string root, string version, CancellationToken cancellation)
    {
        var completion = new TaskCompletionSource<FlutterPayloadDigest>(TaskCreationOptions.RunContinuationsAsynchronously);
        var worker = new Thread(() =>
        {
            // Hash returns only after its directory leases are released, so the
            // caller may move the folder as soon as the task completes.
            try { completion.SetResult(Hash(root, version, cancellation)); }
            catch (OperationCanceledException) { completion.SetCanceled(cancellation); }
            catch (Exception error) { completion.SetException(error); }
        }) { IsBackground = true, Priority = ThreadPriority.Lowest, Name = "StarBridge payload hash" };
        worker.Start();
        return completion.Task;
    }

    private FlutterPayloadDigest Hash(string root, string version, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        using var paths = new InstalledUpdatePathLease();
        paths.Tree(root, cancellation);
        var files = Enumerate(root, cancellation);
        var key = root + "\n" + version + "\n" + string.Join('\n', files.Select(f => f.Relative + "|" + f.Length + "|" + f.Ticks));
        FlutterPayloadDigest? cached;
        lock (_gate) _cache.TryGetValue(key, out cached);
        if (cached is not null) return cached;
        var payload = new List<FlutterPayloadFile>();
        long size = 0;
        foreach (var file in files)
        {
            cancellation.ThrowIfCancellationRequested();
            size = checked(size + file.Length);
            if (file.Excluded) continue;
            Plain(file.Full);
            using var input = paths.Read(file.Full);
            using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var buffer = new byte[65536];
            int count;
            while ((count = input.Read(buffer)) != 0) { cancellation.ThrowIfCancellationRequested(); hash.AppendData(buffer, 0, count); }
            if (input.Length != file.Length || File.GetLastWriteTimeUtc(file.Full).Ticks != file.Ticks)
                throw new IOException("delta-baseline-changed");
            payload.Add(new(file.Relative, file.Length, Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant()));
        }
        cancellation.ThrowIfCancellationRequested();
        var after = Enumerate(root, cancellation);
        if (!files.SequenceEqual(after)) throw new IOException("delta-baseline-changed");
        var result = new FlutterPayloadDigest(Digest(payload), size);
        lock (_gate) { _cache.Clear(); _cache[key] = result; }
        return result;
    }

    internal static string Digest(IEnumerable<FlutterPayloadFile> files)
    {
        var sorted = files.OrderBy(f => f.Path, StringComparer.Ordinal).ToArray();
        var lines = new List<string> { "starbridge-flutter-files-v1", sorted.Length.ToString(CultureInfo.InvariantCulture) };
        foreach (var file in sorted) lines.AddRange([file.Path, file.Length.ToString(CultureInfo.InvariantCulture), file.Sha256]);
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join('\n', lines)))).ToLowerInvariant();
    }

    private sealed record Entry(string Full, string Relative, long Length, long Ticks, bool Excluded);
    private static List<Entry> Enumerate(string root, CancellationToken token)
    {
        if (!Path.IsPathFullyQualified(root)) throw new InvalidDataException("delta-installation-path");
        Plain(root);
        var pending = new Stack<string>(); pending.Push(root);
        var result = new List<Entry>();
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (pending.Count > 0)
        {
            token.ThrowIfCancellationRequested();
            var directory = pending.Pop(); Plain(directory);
            foreach (var entry in new DirectoryInfo(directory).EnumerateFileSystemInfos())
            {
                token.ThrowIfCancellationRequested();
                Plain(entry.FullName);
                var relative = Path.GetRelativePath(root, entry.FullName).Replace('\\', '/');
                if (!names.Add(relative) || names.Count > 100000 || relative.Length > 1024 ||
                    relative.Split('/').Any(p => p is "" or "." or ".." || p.EndsWith('.') || p.EndsWith(' ') ||
                        p.IndexOfAny([':', '\n', '\r']) >= 0)) throw new InvalidDataException("delta-path");
                // Runtime health state, reserved metadata and Inno root files are not payload.
                var excluded = relative.Equals(InstalledLaunchHealth.FileName, StringComparison.OrdinalIgnoreCase) ||
                    entry is FileInfo && Regex.IsMatch(relative, @"\A(?i:launch-health\.json\.[0-9]+\.tmp)\z") ||
                    relative.Equals("_starbridge", StringComparison.OrdinalIgnoreCase) ||
                    relative.StartsWith("_starbridge/", StringComparison.OrdinalIgnoreCase) ||
                    !relative.Contains('/') && entry is FileInfo && entry.Name.StartsWith("unins", StringComparison.OrdinalIgnoreCase);
                // Fail closed without opening private/configuration files on older installs.
                if (!excluded && Regex.IsMatch(relative, @"(?i)(^|/)(config|\.git)(/|$)|\.(pdb|log|env)$|(^|/)\.env|secret|credential|(^|/)application-.*\.ya?ml$|(^|/)appsettings"))
                    throw new InvalidDataException("delta-non-payload");
                if (entry is DirectoryInfo) pending.Push(entry.FullName);
                else if (entry is FileInfo file) result.Add(new(file.FullName, relative, file.Length, file.LastWriteTimeUtc.Ticks, excluded));
            }
        }
        return result.OrderBy(f => f.Relative, StringComparer.Ordinal).ToList();
    }

    private static void Plain(string path)
    {
        for (var item = new DirectoryInfo(path); item is not null; item = item.Parent)
            if ((File.GetAttributes(item.FullName) & FileAttributes.ReparsePoint) != 0) throw new IOException("delta-reparse-point");
    }
}
