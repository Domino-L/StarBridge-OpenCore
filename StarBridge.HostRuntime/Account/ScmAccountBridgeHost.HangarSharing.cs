using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private Func<BridgeAccountContext, LocalHangarSnapshot>? _sharingHangarSource;
    private Func<BridgeAccountContext, long, string, string?>? _sharingHangarImages;
    public void ConfigureHangarSharingSource(Func<BridgeAccountContext, LocalHangarSnapshot> read) => _sharingHangarSource = read;
    public void ConfigureHangarSharingImages(Func<BridgeAccountContext, long, string, string?> read) => _sharingHangarImages = read;
    internal Func<CancellationToken, Task<HangarPublicationOutcome>>? CaptureHangarAutoPublication(
        BridgeAccountContext context, long generation, long revision)
    {
        if (_disposed || Generation != generation || _sharedPublicationPrivacy is not { } privacy)
            return null;
        var observed = privacy.PublicationGeneration(context);
        return SharingConsentBlock(context, generation) is null && privacy.PublicationGeneration(context) == observed
            ? token => UpdateSharedHangarAfterSaveAsync(context, generation, revision, observed, token)
            : null;
    }

    public Task<HangarPublicationOutcome> UpdateSharedHangarAfterSaveAsync(BridgeAccountContext context, long generation, long revision, CancellationToken token) =>
        CaptureHangarAutoPublication(context, generation, revision)?.Invoke(token) ?? Task.FromResult(HangarPublicationOutcome.Rejected);

    private async Task<HangarPublicationOutcome> UpdateSharedHangarAfterSaveAsync(
        BridgeAccountContext context, long generation, long revision, long observed, CancellationToken token)
    {
        bool StillAuthorized() => _sharedPublicationPrivacy?.PublicationGeneration(context) == observed &&
            SharingConsentBlock(context, generation) is null;
        if (!StillAuthorized()) return HangarPublicationOutcome.Rejected;
        try
        {
            var result = await RepublishSharedHangarAfterSaveAsync(context, generation, revision, observed, token);
            return StillAuthorized() && await InitializeHangarSharingDefaultsAsync(context, generation, revision, observed, token)
                ? HangarPublicationOutcome.Complete : result;
        }
        catch (AccountBridgeHostException error) when (SharingConsentErrors.IsBlock(error.Code))
        { return HangarPublicationOutcome.Rejected; }
    }

    private async Task<HangarPublicationOutcome> RepublishSharedHangarAfterSaveAsync(
        BridgeAccountContext context, long generation, long revision, long observed, CancellationToken token)
    {
        if (_disposed || generation != Generation || _communities is null || _sharingHangarSource is null)
            return HangarPublicationOutcome.Rejected;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var session = RequireRelaySession(context);
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var keys = ShipKeyGate.Choice.LocalIds;
        // Images shared earlier ride along again, so this publication does not turn them back into catalog images.
        var shared = await ReadSharedImagesAsync(context, token);
        Current();
        void InventoryCurrent()
        {
            Current();
            if (_sharingHangarSource(context).Revision != revision)
                throw new LocalHangarStoreException("hangar.revision_conflict", "The local import changed.");
        }
        Dictionary<string, string>? stillShared = null;
        var carriedRejected = false;
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) =>
            await _communities.UpdateSharedHangarAsync(active.AccessToken, Current,
                () => {
                    Current();
                    var snapshot = _sharingHangarSource(context);
                    if (snapshot.Revision != revision)
                        throw new LocalHangarStoreException("hangar.revision_conflict", "The local import changed.");
                    var ships = CommunityHangarPublication.Build(ShipKeyGate.Publishable(keys, snapshot));
                    if (shared is null) return ships;
                    (ships, stillShared, _) = HangarSharedImageCarry.Attach(ships, snapshot, keys, shared.Remembered, shared.Mine, shared.Owner);
                    return ships;
                }, ct, shared is null ? null : () => carriedRejected = true,
                (send, sendToken) => SendWithSharingConsentAsync(context, generation, InventoryCurrent, send, sendToken, observed)), token);
        Current();
        RememberSharedImages(context, result.Result, stillShared, carriedRejected);
        _session = result.ActiveSession.Scm;
        return result.Result is CommunityCommand command ? command.Status switch
        {
            "accepted" => HangarPublicationOutcome.Complete,
            "rejected" when command.Error is "busy" or "unavailable" => HangarPublicationOutcome.Retryable,
            "unknown" => HangarPublicationOutcome.Unknown,
            _ => HangarPublicationOutcome.Rejected,
        } : HangarPublicationOutcome.Unknown;
    }
    public Task<object> ReadCommunityHangarSharingAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityHangarSharingAsync(context, payload, false, token);
    public Task<object> SaveCommunityHangarSharingAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        CommunityHangarSharingAsync(context, payload, true, token);
    private async Task<object> CommunityHangarSharingAsync(BridgeAccountContext context, JsonElement payload, bool save, CancellationToken token)
    {
        if (save) CommunityClient.ParseHangarSharingSave(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var client = _communities ?? throw new AccountBridgeHostException("communities.unavailable");
        void Current()
        {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        var keys = ShipKeyGate.Choice.LocalIds;
        LocalHangarSnapshot? local = null;
        LocalHangarSnapshot? publication = null;
        // A save without uploads carries the images shared earlier; a save with uploads records what it carried.
        var uploading = save && payload.TryGetProperty("includeImages", out var includeImages) && includeImages.ValueKind == JsonValueKind.True;
        var shared = save && !uploading ? await ReadSharedImagesAsync(context, token) : null;
        Dictionary<string, string>? sharedAfter = null;
        var carriedRejected = false;
        var result = await SendRelayRequestAsync<object>(session, async (active, ct) =>
        {
            Task<Dictionary<string, DateTimeOffset>> ReadMemberships(CancellationToken membershipToken) =>
                (_privacyWriter ?? throw new AccountBridgeHostException("communities.refreshRequired"))
                .ReadSharingMembershipsAsync(active.AccessToken, membershipToken);

            if (!save)
                return await client.ReadHangarSharingAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct,
                    legacyViewerId: active.Legacy?.AccountId, readMemberships: ReadMemberships);

            return await client.SaveHangarSharingAsync(active.AccessToken, payload, FriendScope(context, generation), Current, ct,
                () => { Current(); var source = _sharingHangarSource ?? throw new LocalHangarStoreException("hangar.unavailable", "Local hangar unavailable.");
                    var read = source(context);
                    publication = ShipKeyGate.Publishable(keys, read);
                    local = read;
                    var ships = CommunityHangarPublication.Build(publication);
                    if (shared is not null)
                        (ships, sharedAfter, _) = HangarSharedImageCarry.Attach(ships, read, keys, shared.Remembered, shared.Mine, shared.Owner);
                    Current(); return ships; },
                async (_, verifyMembership, imageToken) =>
                {
                    var snapshot = publication ?? throw new LocalHangarStoreException("hangar.unavailable", "Local hangar unavailable.");
                    var read = _sharingHangarImages ?? throw new LocalHangarStoreException("hangar.unavailable", "Local images unavailable.");
                    void ImageCurrent()
                    {
                        Current();
                        if (_sharingHangarSource!(context).Revision != snapshot.Revision)
                            throw new LocalHangarStoreException("hangar.revision_conflict", "Local hangar changed.");
                    }
                    var prepared = await ExecuteHangarMediaAsync(context, async (bearer, owner, mediaCurrent, mediaToken) =>
                        await HangarImagePublication.PrepareAsync(snapshot, owner,
                            id => ShipKeyGate.LocalId(keys, local!, id) is { } localId ? read(context, snapshot.Revision, localId) : null,
                            (image, uploadToken) => _hangarMedia!.UploadAsync(bearer, owner, image, mediaCurrent, uploadToken,
                                (send, sendToken) => SendWithSharingConsentAsync(context, generation,
                                    () => { mediaCurrent(); ImageCurrent(); }, send, sendToken,
                                    verifyBeforeSend: verifyMembership)),
                            () => { mediaCurrent(); ImageCurrent(); }, mediaToken), imageToken);
                    sharedAfter = HangarSharedImageCarry.Record(prepared, local!, keys);
                    return prepared;
                }, shared is null ? null : () => carriedRejected = true,
                readMemberships: ReadMemberships,
                sharingGuard: verifyMembership => (send, sendToken) =>
                    SendWithSharingConsentAsync(context, generation, Current, send, sendToken, verifyBeforeSend: verifyMembership));
        }, token);
        Current();
        if (save) RememberSharedImages(context, result.Result, sharedAfter, carriedRejected);
        _session = result.ActiveSession.Scm;
        return result.Result;
    }

}
