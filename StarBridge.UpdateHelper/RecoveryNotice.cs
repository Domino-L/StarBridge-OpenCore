using System.Globalization;
using System.Runtime.InteropServices;
using StarBridge.HostRuntime.Updates;

internal static class RecoveryNotice
{
    internal static void ShowHealthRollback(string version)
    {
        if (InstalledUpdateRecoveryNotice.NeedsLegacyNotice(version))
            _ = MessageBoxW(IntPtr.Zero,
                InstalledUpdateRecoveryNotice.HealthMessage(CultureInfo.CurrentUICulture.Name, version), "StarBridge", 0x40);
    }
    internal static void ShowForLegacyClient(string version)
    {
        if (!InstalledUpdateRecoveryNotice.NeedsLegacyNotice(version)) return;
        // Only after a successful, explicit recovery. No startup hook, account
        // access or second exit chain; never used during an ordinary update.
        _ = MessageBoxW(IntPtr.Zero, InstalledUpdateRecoveryNotice.Message(CultureInfo.CurrentUICulture.Name), "StarBridge", 0x40);
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int MessageBoxW(IntPtr owner, string text, string caption, uint flags);
}
