using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private void ConfigureHangarSharingDefaults(ScmAccountBridgeHost host, LocalPrivacyStore privacy)
    {
        if (_sharingDefaults is not { } defaults || _privacyPublication is not { } publication) return;
        host.ConfigureHangarSharingDefaults(defaults, privacy, publication.IsPositivePublicationAllowed,
            generation => _dispatcher.PublishDomainInvalidation("privacy.sharingDefaultsChanged", generation));
    }
}
