using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private Func<BridgeAccountContext, long, bool>? _positivePublicationAllowed;
    private Func<BridgeAccountContext, long, bool>? _publicationSuspended;
    private PositivePublicationAdmission? _sharedPublicationAdmission;
    private LocalPrivacyStore? _sharedPublicationPrivacy;

    internal void ConfigureSharedPublicationAuthorization(Func<BridgeAccountContext, long, bool> allowed,
        Func<BridgeAccountContext, long, bool> suspended, LocalPrivacyStore privacy)
    {
        _positivePublicationAllowed = allowed;
        _publicationSuspended = suspended;
        _sharedPublicationPrivacy = privacy;
        _sharedPublicationAdmission = privacy.PositiveAdmission;
    }

    private void RequireSharedPublication(BridgeAccountContext owner, long generation)
    {
        if (_positivePublicationAllowed?.Invoke(owner, generation) == false)
            throw new OperationCanceledException("Positive publication admission has closed.");
    }

    private bool RoomPublicationSuspended(BridgeAccountContext owner, long generation) =>
        _publicationSuspended?.Invoke(owner, generation) == true;

    internal bool CanStartSharingDefaults(BridgeAccountContext owner, long generation) =>
        SharingConsentBlock(owner, generation) is null;

    private string? SharingConsentBlock(BridgeAccountContext owner, long generation)
    {
        LocalPrivacyStore.PublicationMetadata? metadata;
        try { metadata = _sharedPublicationPrivacy?.ReadPublicationMetadata(owner); }
        catch (Exception error) when (error is LocalPrivacyException or IOException or UnauthorizedAccessException)
        { return SharingConsentErrors.ConsentRequired; }
        if (metadata?.ConsentVersion != 1) return SharingConsentErrors.ConsentRequired;
        if (metadata.PublicationPaused) return SharingConsentErrors.Paused;

        if (RealtimePresenceStatus == 3 ||
            _publicationVisibility?.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false) is
                { Mode: PlayerPresenceVisibilityMode.Invisible, SuspensionError: null })
            return SharingConsentErrors.Invisible;

        return _positivePublicationAllowed?.Invoke(owner, generation) == true ? null : SharingConsentErrors.Paused;
    }

    private async Task<HttpResponseMessage> SendWithSharingConsentAsync(BridgeAccountContext owner, long generation,
        Action current, Func<Task<HttpResponseMessage>> send, CancellationToken token,
        long? expectedObservation = null, bool legacyHangarError = false,
        Func<CancellationToken, Task>? verifyBeforeSend = null, Action? verifyAtSend = null)
    {
        AccountBridgeHostException Blocked(string code) =>
            new(legacyHangarError ? "privacy_local.publication_changed" : code);

        var privacy = _sharedPublicationPrivacy ?? throw Blocked(SharingConsentErrors.ConsentRequired);
        using var admission = await privacy.PositiveAdmission.EnterAsync(token);
        current();
        var observed = privacy.PublicationGeneration(owner);
        if (SharingConsentBlock(owner, generation) is { } reason) throw Blocked(reason);
        if (verifyBeforeSend is not null)
        {
            await verifyBeforeSend(token);
            current();
        }

        // Reads precede the observation monitor. Realtime status 3 can race
        // those reads, so verify the observation and start HTTP under the same monitor.
        Task<HttpResponseMessage> response;
        lock (privacy.PublicationObservationGate)
        {
            if (privacy.PublicationGeneration(owner) != observed)
                throw Blocked(SharingConsentErrors.Invisible);
            if (expectedObservation is { } expected && expected != observed)
                throw Blocked(SharingConsentErrors.Paused);
            token.ThrowIfCancellationRequested();
            // Recheck local default authority after asynchronous preparation,
            // in the same observation boundary that starts the actual send.
            verifyAtSend?.Invoke();
            response = send();
        }
        return await response;
    }
}

internal static class SharingConsentErrors
{
    internal const string ConsentRequired = "privacy_publication.consent_required";
    internal const string Paused = "privacy_local.sharing_paused";
    internal const string Invisible = "privacy_local.invisible";

    internal static bool IsBlock(string code) => code is ConsentRequired or Paused or Invisible;
}
