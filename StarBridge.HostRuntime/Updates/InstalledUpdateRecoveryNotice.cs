namespace StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateRecoveryNotice
{
    internal static void AfterRestoration(Action releaseInstallLock, Action showNotice) {
        releaseInstallLock();
        showNotice();
    }
    internal static string HealthMessage(string language, string version) => language.StartsWith("zh", StringComparison.OrdinalIgnoreCase)
        ? language.Contains("TW", StringComparison.OrdinalIgnoreCase) || language.Contains("HK", StringComparison.OrdinalIgnoreCase) ||
            language.Contains("Hant", StringComparison.OrdinalIgnoreCase)
            ? $"新版本未能正常啟動，已回到 {version}。" : $"新版本没能正常启动，已回到 {version}。"
        : $"The new version could not start correctly. Restored {version}.";
    // Older restored clients cannot consume the new Bridge recovery state.
    internal static bool NeedsLegacyNotice(string version) => ApplicationUpdateVersion.Parse(version) < new Version(0, 7, 4, 2);
    internal static string Message(string language) => language.StartsWith("zh", StringComparison.OrdinalIgnoreCase)
        ? language.Contains("TW", StringComparison.OrdinalIgnoreCase) || language.Contains("HK", StringComparison.OrdinalIgnoreCase) ||
            language.Contains("Hant", StringComparison.OrdinalIgnoreCase)
            ? "已恢復上次可用的版本，可以繼續檢查更新。"
            : "已恢复上次可用的版本，可以继续检查更新。"
        : "The previous version has been restored. You can check for updates again.";
}
