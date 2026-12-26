using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace StarBridge.HostRuntime.Updates;

// Open each ancestor from the volume down, without following reparse points.
// No FILE_SHARE_DELETE: every checked directory keeps its identity until Dispose.
internal sealed class InstalledUpdatePathLease : IDisposable
{
    private readonly Dictionary<string, SafeFileHandle> _directories = new(StringComparer.Ordinal);
    private readonly Action<string>? _checkDirectory;
    internal InstalledUpdatePathLease(Action<string>? checkDirectory = null) => _checkDirectory = checkDirectory;

    internal void Directory(string path)
    {
        path = Path.GetFullPath(path);
        _checkDirectory?.Invoke(path);
        var parent = Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(path));
        if (parent is not null) Directory(parent);
        if (_directories.TryGetValue(path, out var pinned)) { RequireInsensitive(pinned); return; }
        var handle = Open(path, 0x80000000, FileShare.ReadWrite, directory: true);
        try { RequireInsensitive(handle); _directories.Add(path, handle); }
        catch { handle.Dispose(); throw; }
    }

    internal void Tree(string root, CancellationToken token)
    {
        Directory(root);
        var pending = new Stack<string>();
        pending.Push(root);
        var count = 0;
        while (pending.TryPop(out var current))
        {
            var entries = System.IO.Directory.GetFileSystemEntries(current);
            RequireUniqueNames(entries.Select(Path.GetFileName));
            foreach (var entry in entries)
            {
                token.ThrowIfCancellationRequested();
                if (++count > 100000) throw new IOException("Update tree is too large.");
                var attributes = File.GetAttributes(entry);
                if ((attributes & FileAttributes.ReparsePoint) != 0) throw new IOException("Redirected update tree.");
                if ((attributes & FileAttributes.Directory) == 0) continue;
                Directory(entry); // A replacement since enumeration is checked by handle.
                pending.Push(entry);
            }
        }
    }

    internal static void RequireUniqueNames(IEnumerable<string?> names)
    {
        var seen = new HashSet<string?>(StringComparer.OrdinalIgnoreCase);
        foreach (var name in names)
            if (!seen.Add(name)) throw new IOException("Case-colliding update tree.");
    }

    internal static void RequireInsensitiveFlags(int flags)
    {
        if ((flags & 1) != 0) throw new IOException("Case-sensitive update directory.");
    }

    internal FileStream Read(string path)
    {
        Directory(Path.GetDirectoryName(path)!);
        var handle = Open(path, 0x80000000, FileShare.Read, directory: false);
        try { return new FileStream(handle, FileAccess.Read); }
        catch { handle.Dispose(); throw; }
    }

    // Hash and delete the same exclusively opened file, with ancestors pinned.
    internal bool DeleteMatching(string path, FlutterPayloadFile expected) => DeleteStaged(path, expected, null, CancellationToken.None);

    // An unfinished copy has no content proof. It goes only when it is the very file
    // this product created (same volume and file number) and still shorter than planned.
    internal bool DeleteStaged(string path, FlutterPayloadFile expected, AutoUpdateFileId? unfinished, CancellationToken token)
    {
        Directory(Path.GetDirectoryName(path)!);
        using var handle = Open(path, 0x80010000, FileShare.None, directory: false);
        using var stream = new FileStream(handle, FileAccess.Read);
        if (!DefaultStreamOnly(handle)) return false;
        if (!(unfinished is { } id && stream.Length < expected.Length && Identify(handle) == id) &&
            (stream.Length != expected.Length || !string.Equals(Hash(stream, token), expected.Sha256, StringComparison.OrdinalIgnoreCase))) return false;
        var disposition = new Disposition { Delete = true };
        if (!SetFileInformationByHandle(handle, 4, ref disposition, (uint)Marshal.SizeOf<Disposition>()))
            throw new IOException("Cannot retire owned update file.");
        return true;
    }

    internal static AutoUpdateFileId Identify(SafeFileHandle handle) => GetFileInformationByHandle(handle, out var info)
        ? new(info.Volume, ((ulong)info.IndexHigh << 32) | info.IndexLow) : throw new IOException("Cannot identify update file.");

    private static string Hash(Stream stream, CancellationToken token)
    {
        using var hash = System.Security.Cryptography.IncrementalHash.CreateHash(System.Security.Cryptography.HashAlgorithmName.SHA256);
        var buffer = new byte[1 << 20];
        int read;
        while ((read = stream.Read(buffer)) > 0) { token.ThrowIfCancellationRequested(); hash.AppendData(buffer, 0, read); }
        return Convert.ToHexString(hash.GetHashAndReset());
    }

    private static void RequireInsensitive(SafeFileHandle handle)
    {
        var buffer = Marshal.AllocHGlobal(4);
        try {
            if (GetFileInformationByHandleEx(handle, 23, buffer, 4)) {
                RequireInsensitiveFlags(Marshal.ReadInt32(buffer));
            } else if (Marshal.GetLastWin32Error() is not (50 or 87)) throw new IOException("Cannot check directory case semantics.");
        } finally { Marshal.FreeHGlobal(buffer); }
    }

    // Keep directory ADS and uncertain filesystems. The stream query and delete
    // disposition use one exclusive directory handle; no path-based delete race.
    internal bool DeleteEmptyDirectory(string path)
    {
        Directory(Path.GetDirectoryName(path)!);
        using var handle = Open(path, 0x80010000, FileShare.None, directory: true);
        if (!DefaultStreamOnly(handle, directory: true)) return false;
        var disposition = new Disposition { Delete = true };
        if (!SetFileInformationByHandle(handle, 4, ref disposition, (uint)Marshal.SizeOf<Disposition>()))
            throw new IOException("Cannot retire empty update directory.");
        return true;
    }

    // FILE_STREAM_INFO is queried on the SAME exclusive handle used for deletion.
    // Any extra stream, unsupported query, or oversized result keeps the file.
    internal static bool DefaultStreamOnly(SafeFileHandle handle, bool directory = false)
    {
        const int size = 65536;
        var buffer = Marshal.AllocHGlobal(size);
        try {
            Marshal.WriteInt64(buffer, 0);
            // NTFS answers ERROR_HANDLE_EOF (38) for a directory without any stream;
            // every other failure keeps it.
            if (!GetFileInformationByHandleEx(handle, 7, buffer, size)) return directory && Marshal.GetLastWin32Error() == 38;
            if (directory && Marshal.ReadInt32(buffer, 4) == 0 && Marshal.ReadInt32(buffer) == 0) return true;
            var length = Marshal.ReadInt32(buffer, 4);
            return Marshal.ReadInt32(buffer) == 0 && length == 14 &&
                Marshal.PtrToStringUni(IntPtr.Add(buffer, 24), length / 2) == "::$DATA";
        } finally { Marshal.FreeHGlobal(buffer); }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind, IntPtr buffer, uint size);

    [StructLayout(LayoutKind.Sequential)]
    private struct Disposition { [MarshalAs(UnmanagedType.Bool)] internal bool Delete; }
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref Disposition value, uint size);

    private static SafeFileHandle Open(string path, uint access, FileShare share, bool directory)
    {
        // OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT.
        var handle = CreateFile(path, access, share, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
        try {
            if (handle.IsInvalid || !GetFileInformationByHandle(handle, out var info))
                throw new IOException("Cannot pin update path.", new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()));
            if ((info.Attributes & FileAttributes.ReparsePoint) != 0 ||
                ((info.Attributes & FileAttributes.Directory) != 0) != directory ||
                !directory && info.Links != 1)
                throw new IOException("Redirected update path.");
            return handle;
        }
        catch { handle.Dispose(); throw; }
    }

    public void Dispose()
    {
        foreach (var handle in _directories.Values.Reverse()) handle.Dispose();
        _directories.Clear();
    }

    [DllImport("kernel32.dll", EntryPoint = "CreateFileW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string name, uint access, FileShare share,
        IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation information);
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        internal FileAttributes Attributes;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
        internal uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
}
