using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

/// <summary>A one-owner account host for tests; shared by the gameplay export and local overlay source tests (linked into the
/// overlay runtime tests too).</summary>
internal sealed class LocalAccountTestHost : IAccountBridgeHost
{
    public long Generation { get; private set; } = 1;
    public BridgeAccountContext? CurrentContext => new("test", "starbridge-relay-fixture", "owner-" + Generation);
    public BridgeAccountContext? GameplayTimeContext => CurrentContext;
    public StarBridge.HostRuntime.Hangar.HangarAccountIdentity? HangarIdentity { get; set; }
    internal Func<IReadOnlyList<string>>? OverlayEntitlements { get; set; }
    public IReadOnlyList<string> CurrentOverlayEntitlements => OverlayEntitlements?.Invoke() ?? [];
    public Task<StarBridge.Core.Presence.PlayerPresenceVisibilityMode> SetPresenceVisibilityAuthorityAsync(
        BridgeAccountContext owner, long generation, StarBridge.Core.Presence.PlayerPresenceVisibilityMode mode,
        CancellationToken token) => owner == CurrentContext && generation == Generation
            ? Task.FromResult(mode) : throw new InvalidOperationException("Unexpected presence owner");
    public event Action<long>? AccountChanged;
    internal int NetworkCalls;
    internal void Switch() { Generation++; AccountChanged?.Invoke(Generation); }
    private Task<T> Block<T>() { NetworkCalls++; throw new InvalidOperationException("Unexpected network access"); }
    public Task<AccountBridgeSessionProjection> GetCurrentAsync(CancellationToken t) => Block<AccountBridgeSessionProjection>();
    public Task<AccountBridgeSessionProjection> LoginAsync(CancellationToken t) => Block<AccountBridgeSessionProjection>();
    public Task CancelLoginAsync() => Task.CompletedTask;
    public Task LogoutAsync(BridgeAccountContext c, CancellationToken t) => Block<bool>();
    public Task<AccountBridgeProfileProjection> GetProfileAsync(BridgeAccountContext c, CancellationToken t) => Block<AccountBridgeProfileProjection>();
    public Task<PersonalProfileDocumentContract> GetPersonalProfileAsync(BridgeAccountContext c, CancellationToken t) => Block<PersonalProfileDocumentContract>();
    public Task<PersonalProfileDocumentContract> UpdatePersonalProfileAsync(BridgeAccountContext c, PersonalProfilePresentationUpdateContract p, CancellationToken t) => Block<PersonalProfileDocumentContract>();
    public Task<AccountBridgeOfficialFleetProjection> GetOfficialFleetAsync(BridgeAccountContext c, CancellationToken t) => Block<AccountBridgeOfficialFleetProjection>();
    public Task<AccountBridgeCompatibilityProjection> GetCompatibilityStateAsync(BridgeAccountContext c, CancellationToken t) => Block<AccountBridgeCompatibilityProjection>();
    public Task<AccountBridgeCompatibilityProjection> LinkLegacyAccountAsync(BridgeAccountContext c, AccountBridgeLegacyCredential? p, CancellationToken t) => Block<AccountBridgeCompatibilityProjection>();
    public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(BridgeAccountContext c, CancellationToken t) => Block<AccountBridgeCompatibilityProjection>();
    public Task<AccountBridgeProfileProjection> PatchPreferencesAsync(BridgeAccountContext c, AccountBridgePreferencePatch p, CancellationToken t) => Block<AccountBridgeProfileProjection>();
    public Task<bool> ClearProfileCacheAsync(BridgeAccountContext c, CancellationToken t) => Block<bool>();
    public Task<AccountBridgeIdentityProjection> GetGameIdentityPolicyAsync(BridgeAccountContext c, CancellationToken t) => Block<AccountBridgeIdentityProjection>();
}
