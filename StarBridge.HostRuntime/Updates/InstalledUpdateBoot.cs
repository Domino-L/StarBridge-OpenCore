using System.Runtime.InteropServices;

namespace StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateBoot
{
    // The kernel boot identifier survives wall-clock changes and distinguishes
    // boots without enumerating processes (an Inno child may outlive its loader).
    internal static Guid Read()
    {
        var status = NtQuerySystemInformation(90, out var boot, Marshal.SizeOf<BootEnvironment>(), out _);
        if (status != 0 || boot.Identifier == Guid.Empty) throw new IOException("Cannot identify Windows boot.");
        return boot.Identifier;
    }

    // The identifier only adds a way to recover. When Windows will not give it,
    // updates and recovery carry on with the installer process record alone.
    internal static Guid? TryRead(Func<Guid>? read = null)
    {
        try { var boot = (read ?? Read)(); return boot == Guid.Empty ? null : boot; }
        catch (Exception) { return null; }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BootEnvironment
    {
        internal Guid Identifier;
        internal uint FirmwareType;
        internal ulong Flags;
    }
    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int kind, out BootEnvironment information, int size, out int returned);
}