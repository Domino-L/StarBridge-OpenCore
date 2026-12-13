using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

// Created inside one gated tick only, never stored on the publisher or the store.
// Discard after local writes. Admission and post-send fences read independently.
internal sealed class PublicationReadRound(LocalPrivacyStore store)
{
    private readonly Dictionary<BridgeAccountContext, LocalPrivacyStore.PublicationReadSnapshot> _snapshots = [];
    internal LocalPrivacyStore.PublicationReadSnapshot Read(BridgeAccountContext owner)
    {
        if (!_snapshots.TryGetValue(owner, out var snapshot))
            _snapshots[owner] = snapshot = store.ReadPublicationSnapshot(owner);
        return snapshot;
    }
    internal void Clear() => _snapshots.Clear();
}
