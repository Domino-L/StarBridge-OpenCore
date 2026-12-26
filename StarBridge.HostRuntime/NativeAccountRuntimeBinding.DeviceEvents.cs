using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class NativeAccountRuntimeBinding
{
    // Device operations use the public bridge generation even while first-use
    // mode projects a different epoch from the installed account slot.
    public (string? OwnerKey, long Generation) DeviceOverlayScope => Read(owner =>
    {
        var scope = owner.CurrentOverlaySourceScope;
        return (scope.OwnerKey, Generation: _root.FirstUseMode?.ControlGeneration ?? scope.Generation);
    }, (OwnerKey: (string?)null, Generation: -1L));

    // Explicit device-only projection: never reuse this path for account events
    // or social activity. The captured actual slot still owns the callback.
    private BridgeEnvelope DeviceEvent(long generation, object payload, string name) =>
        Read(owner =>
        {
            var control = _root.FirstUseMode?.ControlGeneration ?? owner.Generation;
            if (control < 0 || generation != control) return null;
            var envelope = BridgeEnvelope.Event(name, control, 0, payload);
            // Serialization may invoke external payload getters. A subsequent
            // epoch change can only reject the captured callback, never retag it.
            return control == (_root.FirstUseMode?.ControlGeneration ?? owner.Generation) ? envelope : null;
        }, (BridgeEnvelope?)null)
        ?? throw new OperationCanceledException("Native device callback ownership has changed.");

    public BridgeEnvelope DeviceNotificationActivation(long generation, object payload) =>
        DeviceEvent(generation, payload, "notificationSettings.activated");
    public BridgeEnvelope DeviceUpdateProgress(long generation, object payload) =>
        DeviceEvent(generation, payload, Updates.FlutterUpdateBridgeDispatcher.ProgressEventName);
    public BridgeEnvelope DeviceTelemetryChanged(long generation, object payload) =>
        DeviceEvent(generation, payload, Telemetry.TelemetryBridgeDispatcher.Changed);
    public BridgeEnvelope DeviceAutoUpdateChanged(long generation, object payload) =>
        DeviceEvent(generation, payload, Updates.FlutterUpdateBridgeDispatcher.AutoChangedEventName);
    public BridgeEnvelope DeviceMenuHotkeyIntent(long generation, object payload) =>
        DeviceEvent(generation, payload, Overlay.MenuHotkeyBridgeDispatcher.IntentEvent);
}
