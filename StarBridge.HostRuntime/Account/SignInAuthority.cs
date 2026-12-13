using System.Text;

namespace StarBridge.HostRuntime.Account;

// Only an explicit local restore preference, never identity or authentication.
// Keep outside the mode tree: quarantine must not revive an older Relay choice.
internal static class SignInAuthority
{
    private const string FileName = "manual-sign-in-authority.v1";

    internal static string? Read(string root)
    {
        var value = ReadSelection(root);
        return value?.StartsWith("pending\n", StringComparison.Ordinal) == true ? "pending" : value;
    }

    // Keep the exact pending version for compare-and-restore, including nested attempts.
    internal static string? ReadSelection(string root)
    {
        var path = Path.Combine(root, FileName);
        Safe(path);
        FileStream file;
        try { file = new(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete); }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
        using (file)
        {
            if (file.Length is not (3 or 5 or 7 or 40)) throw new IOException();
            var bytes = new byte[(int)file.Length];
            file.ReadExactly(bytes);
            var value = Encoding.ASCII.GetString(bytes);
            return ValidSelection(value) ? value : throw new IOException();
        }
    }

    internal static void Save(string root, string authority)
    {
        using var lease = AcquireFileLock(root);
        SaveSelection(root, authority);
    }

    // Caller must hold AcquireFileLock through the entire read/compare/write.
    internal static void SaveSelection(string root, string authority)
    {
        if (!ValidSelection(authority)) throw new ArgumentException(nameof(authority));
        var path = Path.Combine(root, FileName);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        Safe(path);
        Directory.CreateDirectory(root);
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write,
                FileShare.None, 4096, FileOptions.WriteThrough))
            {
                file.Write(Encoding.ASCII.GetBytes(authority));
                file.Flush(true);
            }
            Safe(path);
            File.Move(temporary, path, overwrite: true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }

    internal static void Restore(string root, string? authority)
    {
        using var lease = AcquireFileLock(root);
        RestoreSelection(root, authority);
    }

    internal static void RestoreSelection(string root, string? authority)
    {
        if (authority is not null) { SaveSelection(root, authority); return; }
        var path = Path.Combine(root, FileName);
        Safe(path);
        File.Delete(path);
    }

    private static bool ValidSelection(string value) =>
        value is "scm" or "relay" or "pending" ||
        (value.Length == 40 && value.StartsWith("pending\n", StringComparison.Ordinal) &&
            Guid.TryParseExact(value.AsSpan(8), "N", out _));

    internal static FileStream AcquireFileLock(string root)
    {
        var path = Path.Combine(root, FileName + ".lock");
        Safe(path);
        Directory.CreateDirectory(root);
        // Same bounded sharing-violation retry style as LocalOwnerAliasStore.AcquireFileLock.
        // The persistent lock file is shared across processes and Windows sessions.
        for (var attempt = 1; ; attempt++)
        {
            Safe(path);
            try { return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
            catch (IOException error) when (attempt < 40 && (error.HResult & 0xFFFF) is 32 or 33)
            { Thread.Sleep(25); }
        }
    }

    private static void Safe(string path)
    {
        for (var parent = Path.GetFullPath(path); parent is not null; parent = Path.GetDirectoryName(parent))
        {
            FileAttributes attributes;
            try { attributes = File.GetAttributes(parent); }
            catch (FileNotFoundException) { continue; }
            catch (DirectoryNotFoundException) { continue; }
            if (attributes.HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
        }
    }
}
