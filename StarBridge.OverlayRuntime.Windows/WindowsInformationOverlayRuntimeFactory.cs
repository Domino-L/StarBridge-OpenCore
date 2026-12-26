namespace StarBridge.OverlayRuntime.Windows;

using System.Runtime.InteropServices;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Presence;

/// <summary>
/// Windows platform boundary for the native information overlay. The headless
/// Host depends only on the runtime contract and asks this platform plug-in for
/// the Windows implementation.
/// </summary>
public static class WindowsInformationOverlayRuntimeFactory
{
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint id);

    public static bool IsGameForeground(int processId)
    {
        var window = GetForegroundWindow();
        return window != IntPtr.Zero && GetWindowThreadProcessId(window, out var pid) != 0 && pid == processId;
    }

    public static void WriteStartupHintDiagnostic(string message) =>
        StarBridge.Desktop.DesktopRuntimeDiagnostics.WriteDiagnosticLog(message);

    // Shares the host's one process observation instead of listing processes per name.
    public static StarBridge.HostRuntime.Overlay.GameStartupSession ReadGameStartupSession()
    {
        try { return StarBridge.HostRuntime.Presence.SharedGameProcesses.Startup(); }
        catch { return new("unknown"); }
    }
    public static StarBridge.HostRuntime.Notifications.IDesktopNotificationSink CreateDesktopNotifications(int parentProcessId, GlobalQuietRuntime? quiet = null) =>
        new StarBridge.Desktop.NativeDesktopNotificationRuntime(parentProcessId, quiet);

    public static bool SystemAllowsNotifications() => StarBridge.Desktop.DesktopNotificationEnvironment.SuppressionReason().Length == 0;
    public static string SystemNotificationSuppressionReason()
    {
        var reason = StarBridge.Desktop.DesktopNotificationEnvironment.SuppressionReason();
        return reason.Length == 0 ? "" : StarBridge.Desktop.DesktopNotificationEnvironment.UserReason(reason);
    }
    public static bool SystemAllowsSocialSound() => StarBridge.Desktop.DesktopNotificationEnvironment.SocialSoundSuppressionReason().Length == 0;
    public static string SystemTradeSuppressionReason() =>
        StarBridge.Desktop.DesktopNotificationEnvironment.TradeSuppressionReason();
    public static bool SystemAllowsExecHangar(string gameState) =>
        StarBridge.Desktop.DesktopNotificationEnvironment.ExecHangarSuppressionReason(gameState).Length == 0;
    public static IInformationOverlayRuntime Create(
        Func<GameLogSessionSnapshot> sessionProvider,
        Func<IReadOnlyList<string>>? entitlementProvider = null,
        Func<InformationOverlayRoomContent?>? roomProvider = null,
        Func<InformationOverlayCommunityContent?>? communityProvider = null,
        Func<string?>? sceneModeProvider = null,
        Func<string?>? languageProvider = null,
        Func<InformationOverlayRosterPreferences>? rosterPreferences = null,
        Func<LocalGamePresenceSnapshot>? localPresenceProvider = null,
        Func<CancellationToken, Task>? prepareCommunity = null,
        Func<InformationOverlayRuntimeWorkspace, InformationOverlayModuleReadResult>? moduleProvider = null,
        string? installedAppearanceDataRoot = null,
        IInstalledAppearanceProgress? installedAppearanceProgress = null,
        IInformationOverlayLocalSource? localSource = null, GlobalQuietRuntime? quiet = null,
        NativeAccountRuntimeBinding? accountBinding = null) =>
        new StarBridge.Desktop.NativeInformationOverlayRuntime(
            sessionProvider,
            entitlementProvider,
            roomProvider,
            communityProvider,
            sceneModeProvider,
            languageProvider,
            rosterPreferences,
            localPresenceProvider,
            prepareCommunity,
            moduleProvider,
            installedAppearanceDataRoot,
            installedAppearanceProgress,
            localSource,
            quiet,
            accountBinding: accountBinding)
        {
            // 夜幕之声's music: the system media session and this computer's sound, read only while that look is shown
            VisorMusicSourceFactory = () => new StarBridge.OverlayRuntime.Windows.Music.OverlayVisorMusicSource(),
        };
}
