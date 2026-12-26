namespace StarBridge.HostRuntime.Overlay;

using System.Runtime.Versioning;

/// <summary>
/// Whether Windows can capture the sound of one app. Older systems, every Windows 10 included, only capture all audio:
/// the overlay falls back to it, and the settings page says so (D243).
/// </summary>
internal static class OverlayAppAudioSupport
{
    [SupportedOSPlatformGuard("windows10.0.20348")]
    internal static bool IsSupported => OperatingSystem.IsWindowsVersionAtLeast(10, 0, 20348);
}
