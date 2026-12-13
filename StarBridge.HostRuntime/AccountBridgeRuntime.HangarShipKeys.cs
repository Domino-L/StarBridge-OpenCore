using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    /// <summary>
    /// SCM image scope synchronization and the Japanese relay's shared image carry.
    /// </summary>
    private HangarImageScopeSync CreateHangarImageScopeSync(ScmAccountBridgeHost host, LocalHangarStore localHangar)
    {
        host.ConfigureShipKeys(new ShipKeyStore(localHangar.Root));
        var sharedImages = new HangarSharedImageStore(localHangar.Root);
        host.ConfigureSharedImages(sharedImages);
        _hangarReader.CatalogImageChosen = (owner, ship) =>
        {
            try { sharedImages.Forget(owner, ship); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { /* Publications skip catalog-only ships anyway. */ }
        };
        _hangarReader.ImageScopeSupported = host.HasShipKey;
        _hangarReader.CachedImageScopeKey = host.CachedHangarInstanceKey;
        return new(localHangar, () => _host.HangarIdentity, host.RequireShipKeyAsync, host.SyncHangarImageScopeAsync,
            account => _dispatcher.PublishDomainInvalidation("hangarReader.changed", account.Generation), host.HasShipKey);
    }
}
