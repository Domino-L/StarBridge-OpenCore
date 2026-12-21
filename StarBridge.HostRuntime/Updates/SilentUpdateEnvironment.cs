using System.Runtime.InteropServices;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;

namespace StarBridge.HostRuntime.Updates;

public static class SilentUpdateEnvironment
{
    public static async Task<bool> AllowsAsync(IRuntimeOverlayStatusReader? overlay, CancellationToken token)
    {
        if (!AllowsReplacement()) return false;
        // Unknown observations fail closed, including failed process enumeration.
        if (SharedGameProcesses.ObserveForNetwork() != GameNetworkObservation.NotRunning || overlay is null) return false;
        var status = await overlay.ReadStatusAsync(token);
        return new SilentUpdateGuards(OverlayOpen: status.WindowState != "closed", LowBattery: LowBattery()).AllowsInstall;
    }

    internal static bool AllowsReplacement() => GetSystemMetrics(0x2000) == 0 &&
        SharedGameProcesses.ObserveForNetwork() == GameNetworkObservation.NotRunning && !LowBattery();

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    private static bool LowBattery()
    {
        if (!GetSystemPowerStatus(out var status)) return true;
        return IsLowBattery(status.ACLineStatus != 1, status.BatteryLifePercent);
    }

    internal static bool IsLowBattery(bool onBattery, int percentage) =>
        onBattery && (percentage < 20 || percentage > 100);

    [StructLayout(LayoutKind.Sequential)]
    private struct PowerStatus
    {
        internal byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag;
        internal uint BatteryLifeTime, BatteryFullLifeTime;
    }
    [DllImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetSystemPowerStatus(out PowerStatus status);
}
