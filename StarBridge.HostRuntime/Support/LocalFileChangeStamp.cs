using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace StarBridge.HostRuntime.Support;

// Attribute-only handles: never request FILE_READ_DATA or read an anchor. Restrict this
// shortcut to local NTFS, whose ChangeTime also changes on same-size rewrites and on
// restoring LastWriteTime. File identity detects atomic replacement with copied times.
internal sealed record LocalFileChangeStamp(uint Volume, uint IndexHigh, uint IndexLow,
    uint SizeHigh, uint SizeLow, long Creation, long Write, long Change, uint Attributes)
{
    internal static LocalFileChangeStamp? Read(string path)
    {
        try
        {
            if (!OperatingSystem.IsWindows() || !Path.IsPathFullyQualified(path) || path.StartsWith(@"\\")) return null;
            var drive = new DriveInfo(Path.GetPathRoot(path)!);
            if (drive.DriveType != DriveType.Fixed || drive.DriveFormat != "NTFS") return null;
            // FILE_READ_ATTRIBUTES only. Share writers/deleters; this metadata probe must
            // not interfere with game startup, appends or rotation. Query failure falls
            // back to the original reader, including its original error behavior.
            using var handle = CreateFile(path, 0x80, FileShare.ReadWrite | FileShare.Delete, IntPtr.Zero,
                3, 0x00200000, IntPtr.Zero); // OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT
            if (handle.IsInvalid || !GetFileInformationByHandle(handle, out var info) ||
                !GetFileInformationByHandleEx(handle, 0, out var basic, (uint)Marshal.SizeOf<BasicInformation>()) ||
                info.Links != 1 || (info.IndexHigh == 0 && info.IndexLow == 0) ||
                (info.Attributes & 0x410) != 0 || basic.Change == 0) return null;
            return new(info.Volume, info.IndexHigh, info.IndexLow, info.SizeHigh, info.SizeLow,
                basic.Creation, basic.Write, basic.Change, info.Attributes);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        { return null; }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BasicInformation
    {
        internal long Creation, Access, Write, Change;
        internal uint Attributes;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        internal uint Attributes;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
        internal uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string path, uint access, FileShare share, IntPtr security,
        uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation info);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind,
        out BasicInformation info, uint size);
}

// Cache only validated successful reads, after stable before/after metadata. Paths and
// account integrity are still checked by the owning store. Return private copies for
// mutable arrays; never let a caller mutate the stored validated value. Bound account slots.
internal sealed class UnchangedFileCache<T>
{
    private readonly Dictionary<string, (LocalFileChangeStamp Stamp, T Value)> _entries = new(StringComparer.OrdinalIgnoreCase);
    internal T Read(string path, Func<T> read, Func<T, T> copy)
    {
        lock (_entries)
        {
            var before = LocalFileChangeStamp.Read(path);
            if (before is not null && _entries.TryGetValue(path, out var saved) && saved.Stamp == before)
                return copy(saved.Value);
            _entries.Remove(path);
            var value = read(); // Failures are never cached; retries retain their existing cadence.
            if (before is not null && before == LocalFileChangeStamp.Read(path))
            {
                if (_entries.Count >= 4) _entries.Clear();
                _entries[path] = (before, copy(value));
            }
            return value;
        }
    }
}
