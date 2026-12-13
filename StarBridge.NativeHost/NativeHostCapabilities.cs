using StarBridge.HostRuntime.Notifications;

namespace StarBridge.NativeHost;

internal static class NativeHostCapabilities
{
    internal static IReadOnlyList<string> Compose(IReadOnlyList<string> beforeNotifications,
        IReadOnlyList<string> afterNotifications) =>
    [
        "host.lifecycle",
        ContractRecordsReader.Read,
        .. beforeNotifications,
        .. NotificationAudioBridgeDispatcher.AdvertisedCapabilities,
        .. NotificationDndBridgeDispatcher.AdvertisedCapabilities,
        .. NotificationSettingsBridgeDispatcher.AdvertisedCapabilities,
        .. NotificationPolicyBridgeDispatcher.Capabilities,
        .. afterNotifications
    ];
}
