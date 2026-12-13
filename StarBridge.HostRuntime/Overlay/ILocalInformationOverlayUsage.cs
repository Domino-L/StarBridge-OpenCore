namespace StarBridge.HostRuntime.Overlay;

public interface ILocalInformationOverlayUsage
{
    Action<bool>? LocalUsageSample { get; set; }
}
