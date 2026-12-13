using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    internal const string AppearanceReadEquipped = "appearance.readEquipped";
    internal const string AppearanceEquip = "appearance.equip";
    internal const string AppearanceReadChatBubbles = "appearance.readChatBubbles";
    internal const string AppearanceChangedEvent = "appearance.changed";

    private IReadOnlyList<string> AppearanceCapabilities =>
        !_disposed && _host is ScmAccountBridgeHost scm &&
        (_firstUseCandidate ? Volatile.Read(ref _firstUseInstallation)?.IsActive == true : !_requestRetirement.IsClosed)
            ? scm.AppearanceCapabilities
            : [];
}
