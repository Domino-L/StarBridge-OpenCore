namespace StarBridge.HostRuntime.Updates;

/// <summary>The files this process created for one attempt, with their content, so that
/// an attempt that never started its helper can be removed again. Kept in memory only:
/// a later run has no such proof and leaves unknown files alone.</summary>
internal sealed class InstalledUpdateStaging
{
    private readonly List<FlutterPayloadFile> _files = [];
    private AutoUpdateFileId? _package;

    /// <param name="unfinished">Identity of a package that is still being copied: the only
    /// proof an unfinished copy can have. Finished files are proven by content.</param>
    internal void Add(FlutterPayloadFile file, AutoUpdateFileId? unfinished = null)
    {
        _files.Add(file);
        if (unfinished is not null) _package = unfinished;
    }

    /// <summary>Deletes these files and the directories left empty. A file with other
    /// content stays. False: something is in use, the workspace stays as it is.</summary>
    internal bool Delete(string root, CancellationToken token = default)
    {
        try
        {
            using (var paths = new InstalledUpdatePathLease())
            {
                paths.Tree(root, token);
                for (var index = 0; index < _files.Count; index++)
                {
                    token.ThrowIfCancellationRequested();
                    var path = Path.Combine(root, _files[index].Path);
                    if (File.Exists(path)) paths.DeleteStaged(path, _files[index], index == 0 ? _package : null, token);
                }
            }
            foreach (var directory in _files.SelectMany(file => Parents(root, file.Path)).Append(root)
                .Distinct(StringComparer.OrdinalIgnoreCase).OrderByDescending(path => path.Length))
            {
                if (!Directory.Exists(directory) || Directory.EnumerateFileSystemEntries(directory).Any()) continue;
                using var paths = new InstalledUpdatePathLease();
                paths.DeleteEmptyDirectory(directory);
            }
            return true;
        }
        catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
    }

    private static IEnumerable<string> Parents(string root, string path)
    {
        for (var parent = Path.GetDirectoryName(path); !string.IsNullOrEmpty(parent); parent = Path.GetDirectoryName(parent))
            yield return Path.Combine(root, parent);
    }
}

// Requests that arrive while one is running are answered by one more round.
internal sealed class CoalescedWork(SemaphoreSlim gate)
{
    private int _requested;

    /// <param name="work">Handles its own errors.</param>
    internal async Task RequestAsync(Func<Task> work, CancellationToken token)
    {
        Volatile.Write(ref _requested, 1);
        while (Volatile.Read(ref _requested) != 0)
        {
            if (!await gate.WaitAsync(0, token)) return; // Whoever holds it looks again afterwards.
            try { Volatile.Write(ref _requested, 0); await work(); }
            finally { gate.Release(); }
        }
    }
}
