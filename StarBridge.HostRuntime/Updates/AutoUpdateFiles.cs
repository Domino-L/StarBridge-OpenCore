using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace StarBridge.HostRuntime.Updates;

internal readonly record struct AutoUpdateFileId(uint VolumeSerial, ulong FileIndex);

internal sealed record AutoUpdateDirectories(AutoUpdateDirectory Root, AutoUpdateDirectory Downloads)
{
    internal static AutoUpdateDirectories? Open(string dataRoot, bool create, bool includeDownloads = true)
    {
        lock (AutoUpdateDirectoryChain.Gate)
        {
            using var chain = AutoUpdateDirectoryChain.Open(dataRoot, create, includeDownloads);
            return chain is null ? null : new(new(dataRoot, Downloads: false), new(dataRoot, Downloads: true));
        }
    }
}

internal readonly record struct AutoUpdateDirectory(string DataRoot, bool Downloads)
{
    private AutoUpdateDirectoryChain? OpenChain() =>
        AutoUpdateDirectoryChain.Open(DataRoot, create: false, includeDownloads: Downloads);

    private AutoUpdateDirectoryHandle Select(AutoUpdateDirectoryChain chain) =>
        Downloads ? chain.Downloads : chain.Root;

    internal string Path
    {
        get
        {
            lock (AutoUpdateDirectoryChain.Gate)
            {
                using var chain = OpenChain() ?? throw new DirectoryNotFoundException();
                return Select(chain).Path;
            }
        }
    }

    internal AutoUpdateFile? Open(string name, uint access = AutoUpdateFiles.ReadData,
        FileShare share = FileShare.Read, uint disposition = AutoUpdateFiles.OpenExisting)
    {
        lock (AutoUpdateDirectoryChain.Gate)
        {
            using var chain = OpenChain() ?? throw new DirectoryNotFoundException();
            return Select(chain).Open(name, access, share, disposition);
        }
    }

    internal IReadOnlyList<string> Names()
    {
        lock (AutoUpdateDirectoryChain.Gate)
        {
            using var chain = OpenChain() ?? throw new DirectoryNotFoundException();
            return Select(chain).Names();
        }
    }

    internal void Move(string sourceName, string targetName, bool overwrite, AutoUpdateFileId? expectedId = null)
    {
        lock (AutoUpdateDirectoryChain.Gate)
        {
            string sourcePath, targetPath;
            using (var chain = OpenChain() ?? throw new DirectoryNotFoundException())
            {
                var directory = Select(chain);
                using var source = directory.Open(sourceName, access: 0) ?? throw new FileNotFoundException();
                RequireId(source, expectedId);
                using var target = directory.Open(targetName, access: 0);
                sourcePath = source.Path;
                targetPath = target?.Path ?? System.IO.Path.Combine(directory.Path, targetName);
            }

            try { File.Move(@"\\?\" + sourcePath, @"\\?\" + targetPath, overwrite); }
            catch (IOException error) { throw new IOException("auto-update-rename", error.HResult); }
        }
    }

    internal void Delete(string name, AutoUpdateFileId? expectedId = null)
    {
        lock (AutoUpdateDirectoryChain.Gate)
        {
            using var chain = OpenChain();
            if (chain is null) return;
            using var target = Select(chain).Open(name, AutoUpdateFiles.DeleteAccess);
            if (target is null) return;
            RequireId(target, expectedId);
            target.DeleteOnClose();
        }
    }

    private static void RequireId(AutoUpdateFile file, AutoUpdateFileId? expectedId)
    {
        if (expectedId is { } id && file.Id != id)
            throw new InvalidDataException("auto-update-package-object-changed");
    }
}

// Hold every ancestor while verifying a path or opening a file. All opens below the drive
// root are relative, single-component opens with reparse processing disabled.
// The data folder and everything above it also hold other people's files: settings are saved there
// by renaming, which needs write access to the folder. Share that, never deletion: a held folder can
// not be moved away, and one that contains a held child can not become a link.
internal sealed class AutoUpdateDirectoryChain : IDisposable
{
    // File.Move needs write access to the parent, which our pins on the update
    // folders deliberately deny. Serialize short directory operations across stores
    // and path aliases, including the move after its own pins are released.
    // Never hold this gate over network I/O, package streaming or callbacks.
    internal static readonly object Gate = new();

    private readonly List<SafeFileHandle> _handles = [];
    internal AutoUpdateDirectoryHandle Root { get; private set; }
    internal AutoUpdateDirectoryHandle Downloads { get; private set; }

    internal static AutoUpdateDirectoryChain? Open(string dataRoot, bool create, bool includeDownloads = true)
    {
        System.Diagnostics.Debug.Assert(Monitor.IsEntered(Gate));
        var chain = new AutoUpdateDirectoryChain();
        try
        {
            if (chain.OpenChain(dataRoot, create, includeDownloads)) return chain;
            chain.Dispose();
            return null;
        }
        catch { chain.Dispose(); throw; }
    }

    private bool OpenChain(string dataRoot, bool create, bool includeDownloads)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        dataRoot = AutoUpdateFiles.NormalizeDataRoot(dataRoot);
        var drive = Path.GetPathRoot(dataRoot)!;
        if (drive.Length != 3 || drive[1..] != ":\\")
            throw new InvalidDataException("unsafe-auto-update-directory");
        drive = char.ToUpperInvariant(drive[0]) + drive[1..];
        var handle = AutoUpdateFiles.OpenDrive(drive);
        _handles.Add(handle);
        var parent = new AutoUpdateDirectoryHandle(handle, AutoUpdateFiles.CheckDirectory(handle, drive, driveRoot: true));
        foreach (var part in dataRoot[drive.Length..].Split('\\', StringSplitOptions.RemoveEmptyEntries))
        {
            if (OpenChild(parent, part, create, FileShare.ReadWrite) is not { } child) return false;
            parent = child;
        }
        if (OpenChild(parent, "auto-update", create) is not { } root) return false;
        Root = root;
        if (!includeDownloads) return true;
        if (OpenChild(Root, "downloads", create) is not { } downloads) return false;
        Downloads = downloads;
        return true;
    }

    private AutoUpdateDirectoryHandle? OpenChild(AutoUpdateDirectoryHandle parent, string name, bool create,
        FileShare share = FileShare.Read)
    {
        var child = AutoUpdateFiles.OpenRelative(parent.Handle, name, AutoUpdateFiles.ReadData,
            share, create ? AutoUpdateFiles.OpenIf : AutoUpdateFiles.OpenExisting, directory: true);
        if (child is null) return null;
        _handles.Add(child);
        return new(child, AutoUpdateFiles.CheckDirectory(child, Path.Combine(parent.Path, name)));
    }

    public void Dispose()
    {
        for (var i = _handles.Count - 1; i >= 0; i--) _handles[i].Dispose();
        _handles.Clear();
    }
}

internal readonly record struct AutoUpdateDirectoryHandle(SafeFileHandle Handle, string Path)
{
    internal AutoUpdateFile? Open(string name, uint access = AutoUpdateFiles.ReadData,
        FileShare share = FileShare.Read, uint disposition = AutoUpdateFiles.OpenExisting)
    {
        var handle = AutoUpdateFiles.OpenRelative(Handle, name, access, share, disposition);
        if (handle is null) return null;
        try { return new(Path, handle, name, access); }
        catch { handle.Dispose(); throw; }
    }

    internal IReadOnlyList<string> Names() => AutoUpdateFiles.Names(Handle);
}

internal sealed class AutoUpdateFile : IDisposable
{
    private readonly string _directoryPath;
    private readonly uint _access;
    private SafeFileHandle Handle { get; }
    internal string Name { get; }
    internal string Path => System.IO.Path.Combine(_directoryPath, Name);
    internal AutoUpdateFileId Id { get; }
    internal bool IsClosed => Handle.IsClosed;
    private FileStream? _stream;

    internal AutoUpdateFile(string directoryPath, SafeFileHandle handle, string name, uint access)
    {
        _directoryPath = directoryPath;
        Handle = handle;
        Name = name;
        _access = access;
        Id = AutoUpdateFiles.CheckFile(handle, Path);
    }

    internal FileStream Stream => _stream ??= new(Handle,
        (_access & AutoUpdateFiles.WriteData) == 0 ? FileAccess.Read : FileAccess.ReadWrite,
        bufferSize: 1, isAsync: false);

    internal void Check()
    {
        if (AutoUpdateFiles.CheckFile(Handle, Path) != Id)
            throw new InvalidDataException("unsafe-auto-update-file");
    }

    internal void DeleteOnClose()
    {
        Check();
        AutoUpdateFiles.DeleteOnClose(Handle);
    }

    public void Dispose()
    {
        try { _stream?.Dispose(); }
        finally { Handle.Dispose(); }
    }
}

internal static class AutoUpdateFiles
{
    internal const uint ReadData = 0x0001, WriteData = 0x0002, DeleteAccess = 0x10000;
    internal const uint OpenExisting = 1, CreateNew = 2, OpenIf = 3;
    private const uint ReadAttributes = 0x0080, Synchronize = 0x100000;
    private const uint OpenReparsePoint = 0x00200000, SynchronousNonAlert = 0x20;
    private const uint DirectoryFile = 0x01, NonDirectoryFile = 0x40;
    private const uint BackupSemantics = 0x02000000;
    private const uint CaseInsensitive = 0x40, DontReparse = 0x1000;
    private const int FileIdBothDirectoryInfo = 10, FileIdBothDirectoryRestartInfo = 11;

    internal static void DeleteOnClose(SafeFileHandle handle)
    {
        const int fileDispositionInfo = 4;
        int deleteFile = 1;
        if (!SetFileInformationByHandle(handle, fileDispositionInfo, ref deleteFile, sizeof(int)))
            throw Failure(Marshal.GetLastWin32Error(), "auto-update-delete");
    }

    internal static SafeFileHandle OpenDrive(string drive)
    {
        var handle = CreateFileW(drive, ReadData | ReadAttributes | Synchronize, FileShare.ReadWrite, IntPtr.Zero,
            3, OpenReparsePoint | BackupSemantics, IntPtr.Zero);
        if (!handle.IsInvalid) return handle;
        var error = Marshal.GetLastWin32Error();
        handle.Dispose();
        throw Failure(error, "auto-update-drive-open");
    }

    internal static SafeFileHandle? OpenRelative(SafeFileHandle parent, string name, uint access,
        FileShare share, uint disposition, bool directory = false)
    {
        CheckComponent(name);
        var bytes = checked((ushort)(name.Length * sizeof(char)));
        var nameBuffer = Marshal.StringToHGlobalUni(name);
        var unicodeBuffer = IntPtr.Zero;
        var referenced = false;
        try
        {
            unicodeBuffer = Marshal.AllocHGlobal(Marshal.SizeOf<UnicodeString>());
            Marshal.StructureToPtr(new UnicodeString { Length = bytes, MaximumLength = bytes, Buffer = nameBuffer },
                unicodeBuffer, false);
            parent.DangerousAddRef(ref referenced);
            var attributes = new ObjectAttributes
            {
                Length = Marshal.SizeOf<ObjectAttributes>(), RootDirectory = parent.DangerousGetHandle(),
                ObjectName = unicodeBuffer, Attributes = CaseInsensitive | DontReparse
            };
            var status = NtCreateFile(out var file, access | ReadAttributes | Synchronize, ref attributes, out _,
                IntPtr.Zero, 0, share, disposition,
                OpenReparsePoint | SynchronousNonAlert | (directory ? DirectoryFile : NonDirectoryFile),
                IntPtr.Zero, 0);
            if (status >= 0) return new(file, ownsHandle: true);
            if (disposition == OpenExisting && status == unchecked((int)0xc0000034)) return null; // OBJECT_NAME_NOT_FOUND
            if (status == unchecked((int)0xc000050b) || status == unchecked((int)0xc0000279) ||
                directory && status == unchecked((int)0xc0000103))
                throw new InvalidDataException(directory ? "unsafe-auto-update-directory" : "unsafe-auto-update-file");
            throw Failure((int)RtlNtStatusToDosError(status), directory ? "auto-update-directory-open" : "auto-update-file-open");
        }
        finally
        {
            if (referenced) parent.DangerousRelease();
            Marshal.FreeHGlobal(unicodeBuffer);
            Marshal.FreeHGlobal(nameBuffer);
        }
    }

    internal static string CheckDirectory(SafeFileHandle handle, string expected, bool driveRoot = false)
    {
        var info = Info(handle);
        if ((info.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != FileAttributes.Directory)
            throw new InvalidDataException("unsafe-auto-update-directory");
        var actual = FinalPath(handle);
        // The verified parent and child stay open during this name lookup.
        // Expand only directory names. Package files still require exact spelling.
        if (!driveRoot)
        {
            var parent = Path.GetDirectoryName(expected)!;
            var expanded = LongPath(expected);
            if (!string.Equals(Path.GetDirectoryName(expanded), parent, StringComparison.Ordinal))
                throw new InvalidDataException("unsafe-auto-update-directory");
            var actualName = Path.GetFileName(actual);
            if (!string.Equals(actualName, Path.GetFileName(expanded), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("unsafe-auto-update-directory");
            expected = Path.Combine(parent, actualName);
        }
        if (!string.Equals(actual, expected, StringComparison.Ordinal))
            throw new InvalidDataException("unsafe-auto-update-directory");
        return actual;
    }

    private static string LongPath(string expected)
    {
        var input = @"\\?\" + expected;
        var path = new StringBuilder(512);
        var size = GetLongPathNameW(input, path, (uint)path.Capacity);
        if (size >= path.Capacity)
        {
            path.EnsureCapacity(checked((int)size + 1));
            size = GetLongPathNameW(input, path, (uint)path.Capacity);
        }
        if (size == 0 || size >= path.Capacity)
            throw Failure(Marshal.GetLastWin32Error(), "auto-update-long-path");
        return LocalDosPath(path.ToString());
    }

    internal static AutoUpdateFileId CheckFile(SafeFileHandle handle, string expected)
    {
        var info = Info(handle);
        if ((info.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0 || info.Links != 1)
            throw new InvalidDataException("unsafe-auto-update-file");
        var actual = FinalPath(handle);
        if (!string.Equals(actual, expected, StringComparison.Ordinal))
            throw new InvalidDataException(string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase)
                ? "auto-update-file-case-alias" : "unsafe-auto-update-file");
        return new(info.VolumeSerial, ((ulong)info.IndexHigh << 32) | info.IndexLow);
    }

    private static FileInformation Info(SafeFileHandle handle)
    {
        if (!GetFileInformationByHandle(handle, out var info))
            throw Failure(Marshal.GetLastWin32Error(), "auto-update-file-information");
        return info;
    }

    private static string FinalPath(SafeFileHandle handle)
    {
        var path = new StringBuilder(512);
        var size = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 0);
        if (size >= path.Capacity)
        {
            path.EnsureCapacity(checked((int)size + 1));
            size = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 0);
        }
        if (size == 0 || size >= path.Capacity)
            throw Failure(Marshal.GetLastWin32Error(), "auto-update-final-path");
        return LocalDosPath(path.ToString());
    }

    internal static string NormalizeDataRoot(string dataRoot)
    {
        if (dataRoot.StartsWith(@"\\?\", StringComparison.Ordinal))
            dataRoot = LocalDosPath(dataRoot);
        else if (dataRoot.Replace('/', '\\').StartsWith(@"\\", StringComparison.Ordinal))
            throw new InvalidDataException("unsafe-auto-update-directory");
        return Path.GetFullPath(dataRoot);
    }

    private static string LocalDosPath(string result)
    {
        if (result.Length < 7 || !result.StartsWith(@"\\?\", StringComparison.Ordinal) ||
            !char.IsAsciiLetter(result[4]) || result[5] != ':' || result[6] != '\\')
            throw new InvalidDataException("unsafe-auto-update-directory");
        return result[4..];
    }

    internal static List<string> Names(SafeFileHandle directory)
    {
        const int size = 64 * 1024;
        const int nameOffset = 104; // FILE_ID_BOTH_DIR_INFO.FileName
        var buffer = Marshal.AllocHGlobal(size);
        try
        {
            var names = new List<string>();
            var informationClass = FileIdBothDirectoryRestartInfo;
            while (GetFileInformationByHandleEx(directory, informationClass, buffer, size))
            {
                informationClass = FileIdBothDirectoryInfo;
                for (var offset = 0; ;)
                {
                    var next = Marshal.ReadInt32(buffer, offset);
                    var bytes = Marshal.ReadInt32(buffer, offset + 60);
                    if (bytes < 0 || (bytes & 1) != 0 || bytes > size - offset - nameOffset)
                        throw new InvalidDataException("unsafe-auto-update-directory");
                    names.Add(Marshal.PtrToStringUni(buffer + offset + nameOffset, bytes / 2)!);
                    if (next == 0) break;
                    if (next < nameOffset + bytes || next > size - offset - nameOffset)
                        throw new InvalidDataException("unsafe-auto-update-directory");
                    offset += next;
                }
            }
            var error = Marshal.GetLastWin32Error();
            if (error != 18) throw Failure(error, "auto-update-directory-list"); // ERROR_NO_MORE_FILES
            return names;
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    private static void CheckComponent(string name)
    {
        if (name is "" or "." or ".." || name.IndexOfAny(['\\', '/', ':', '\0']) >= 0)
            throw new InvalidDataException("unsafe-auto-update-file");
    }

    private static IOException Failure(int code, string reason) =>
        new(reason, unchecked((int)0x80070000) | (code & 0xffff));

    [StructLayout(LayoutKind.Sequential)]
    private struct UnicodeString
    {
        internal ushort Length, MaximumLength;
        internal IntPtr Buffer;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ObjectAttributes
    {
        internal int Length;
        internal IntPtr RootDirectory, ObjectName;
        internal uint Attributes;
        internal IntPtr SecurityDescriptor, SecurityQualityOfService;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IoStatusBlock { internal IntPtr Status, Information; }

    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        internal FileAttributes Attributes;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
        internal uint VolumeSerial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [DllImport("ntdll.dll")]
    private static extern int NtCreateFile(out IntPtr file, uint access, ref ObjectAttributes attributes,
        out IoStatusBlock ioStatus, IntPtr allocationSize, uint fileAttributes, FileShare share, uint disposition,
        uint options, IntPtr eaBuffer, uint eaLength);

    [DllImport("ntdll.dll")]
    private static extern uint RtlNtStatusToDosError(int status);

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share,
        IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder path, uint size, uint flags);

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetLongPathNameW(string input, StringBuilder path, uint size);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle file, int informationClass, ref int deleteFile, uint size);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInformation information);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int informationClass, IntPtr data, uint size);
}
