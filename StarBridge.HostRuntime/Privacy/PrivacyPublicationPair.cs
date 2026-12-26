using System.Text.Json;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

// One consent store and admission fence, two independent delivery state machines.
// A failure/compensating clear/backoff belongs only to the lane that produced it.
internal sealed class PrivacyPublicationPair : IDisposable
{
    private readonly PrivacyPublication _ordinary, _official;
    private readonly LocalPrivacyStore _store;
    private readonly SemaphoreSlim _visibilityGate = new(1, 1);
    private readonly object _statusGate = new();
    private PrivacyPublicationStatus _notifiedStatus = new("inactive");
    private bool? _resumeForTransition;
    // The bridge uses an opaque numeric receipt for guarded saves. Keep it
    // stable through heartbeats, and within the exact JSON integer range.
    private static long _nextReceipt = Random.Shared.NextInt64(1L << 40, 1L << 51);
    private (BridgeAccountContext Owner, long Session, long Revision, long PauseGeneration)? _receiptKey;
    private long _receipt;
    internal PrivacyPublicationPair(LocalPrivacyStore store, Func<PrivacyPublicationInput?> current,
        Func<PrivacyPublicationInput, JsonElement, CancellationToken, Task> send, bool startTimer = true,
        Func<PlayerPresenceVisibilityMode>? visibility = null, TimeProvider? timeProvider = null,
        Action<BridgeAccountContext, long>? confirmExplicitSharing = null,
        Func<PublicationVisibilitySnapshot>? visibilitySnapshot = null,
        Func<BridgeAccountContext, long, bool>? consumeExplicitOnlineResume = null,
        Func<PrivacyPublicationInput?>? currentOwner = null,
        Func<BridgeAccountContext, long, bool>? roomPublicationActive = null)
    {
        _store = store;
        PrivacyPublication Create(PrivacyPublicationLane lane) => new(store, current, send, startTimer,
            visibility, timeProvider, confirmExplicitSharing, visibilitySnapshot,
            (owner, generation) => _resumeForTransition ??= consumeExplicitOnlineResume?.Invoke(owner, generation) == true,
            currentOwner, roomPublicationActive, lane);
        _ordinary = Create(PrivacyPublicationLane.Ordinary);
        _official = Create(PrivacyPublicationLane.Official);
        _ordinary.StatusChanged += Changed; _official.StatusChanged += Changed;
    }
    internal event Action? StatusChanged;
    internal Action<string, string?>? Diagnostic { get; set; }
    private void Changed()
    {
        // Both lanes may complete concurrently. Compare the merged view, not
        // the lane that woke us. Flutter consumes revision/error/first-use and
        // state, but not receipt time. Status still exposes fresh AppliedAt for
        // admission/recovery checks and on-demand readers.
        lock (_statusGate)
        {
            // Fixed state names and stable error codes only.
            Support.IdentityGateJournal.Changed("publication-lanes",
                $"ordinary={_ordinary.Status.State}:{_ordinary.Status.ErrorCode ?? "none"} official={_official.Status.State}:{_official.Status.ErrorCode ?? "none"}");
            var status = Status with { AppliedAt = null };
            if (_notifiedStatus == status) return;
            _notifiedStatus = status;
            Diagnostic?.Invoke(status.State, status.ErrorCode);
            StatusChanged?.Invoke();
        }
    }
    internal PrivacyPublicationStatus OrdinaryStatus => _ordinary.Status;
    internal PrivacyPublicationStatus OfficialStatus => _official.Status;
    internal bool OfficialClearPending => _official.ClearPending;
    internal PrivacyPublicationStatus Status => Combine(_ordinary.Status, _official.Status);

    // The store already holds admission when it invokes this reader. A stop
    // can close admission before the published status reflects its clear.
    internal PrivacyPublicationStatus? ReadStatusForLocalSave(BridgeAccountContext owner, long generation)
    {
        if (!IsPositivePublicationAllowed(owner, generation) || _ordinary.IsWithdrawingAppliedPublication ||
            _official.IsWithdrawingAppliedPublication) return null;
        var ordinary = _ordinary.Status;
        var official = _official.Status;
        var status = Combine(ordinary, official);
        if (status.State != "applied" || status.AppliedRevision != _store.Read(owner).Revision) return null;
        lock (_store.PublicationObservationGate)
        {
            var pause = _store.PublicationGeneration(owner);
            var acknowledgement = (owner, generation, pause);
            if ((ordinary.State == "applied" && ordinary.GuardedAcknowledgement != acknowledgement) ||
                (official.State == "applied" && official.GuardedAcknowledgement != acknowledgement)) return null;
            var key = (owner, generation, status.AppliedRevision!.Value, pause);
            if (_receiptKey != key)
            {
                _receiptKey = key;
                _receipt = Interlocked.Increment(ref _nextReceipt);
            }
            return status with { GuardReceipt = _receipt };
        }
    }

    private static PrivacyPublicationStatus Combine(PrivacyPublicationStatus a, PrivacyPublicationStatus b)
    {
        // Never report global success when either configured lane is still failing.
        // A refused main fleet choice waits for the user's explicit save and never
        // retries by itself, so it is reported first: both settings entries must be
        // able to offer that save. The ordinary error shows again once it is done.
        if (b.ErrorCode == "official_fleet.choice_changed") return b;
        if (a.ErrorCode is not null) return a;
        if (b.ErrorCode is not null) return b;
        if (a.State == "inactive") return b;
        if (b.State == "inactive") return a;
        if (a.State == "publishing" || b.State == "publishing") return new("publishing");
        if (a.State != "applied" && a.State != "withdrawn") return a;
        if (b.State != "applied" && b.State != "withdrawn") return b;
        return a;
    }
    internal PrivacyPublicationStatus StatusFor(BridgeAccountContext owner, long generation)
    {
        var status = Combine(_ordinary.StatusFor(owner), _official.StatusFor(owner)) with { ConsentUnasked = _ordinary.IsConsentUnasked(owner) };
        return status.State == "applied"
            ? status with { GuardReceipt = ReadStatusForLocalSave(owner, generation)?.GuardReceipt }
            : status;
    }
    internal bool StartDeferredWork() { var a = _ordinary.StartDeferredWork(); var b = _official.StartDeferredWork(); return a && b; }
    internal void Invalidate() { _ordinary.Invalidate(); _official.Invalidate(); }
    internal Task TickAsync() => Task.WhenAll(_ordinary.TickAsync(), _official.TickAsync());
    internal async Task<PrivacyPublicationStatus> ApplyAsync(BridgeAccountContext owner, long generation, long revision,
        CancellationToken token, bool preservePause = false, bool firstOfficialDefault = false, bool grantUnasked = false,
        PublicationGrant? grant = null)
    {
        if (grantUnasked)
        {
            grant ??= new PublicationGrant();
            // Both lanes share one consent record. Once the ordinary lane
            // records it, the official lane can publish from durable consent.
            await _ordinary.ApplyAsync(owner, generation, revision, token, preservePause, firstOfficialDefault, true, grant).ConfigureAwait(false);
            if (grant.Granted)
            {
                _ = Task.Run(() => PublishOfficialAfterGrantAsync(owner, generation));
                return Status;
            }
            try
            {
                await _official.ApplyAsync(owner, generation, revision, token, preservePause, firstOfficialDefault, true, grant).ConfigureAwait(false);
            }
            catch (LocalPrivacyException error) when (grant.Granted && !token.IsCancellationRequested &&
                error.Code is "privacy_publication.refresh_required" or "privacy_local.conflict")
            {
                // Consent is already recorded: only a newer save racing the
                // official lane is absorbed so the user is still told; it
                // catches up on the next apply or timer pass. Other failures surface.
            }
            return Status;
        }
        await Task.WhenAll(_ordinary.ApplyAsync(owner, generation, revision, token, preservePause, firstOfficialDefault, grantUnasked),
            _official.ApplyAsync(owner, generation, revision, token, preservePause, firstOfficialDefault, grantUnasked)).ConfigureAwait(false);
        return Status;
    }

    private async Task PublishOfficialAfterGrantAsync(BridgeAccountContext owner, long generation)
    {
        try { await _official.TickAfterGrantAsync(owner, generation).ConfigureAwait(false); }
        catch (Exception)
        {
            // The lane reports normal publication failures in its status.
            Support.IdentityGateJournal.Event("publication-official-grant", "code=background_failed");
        }
    }

    internal async Task<bool> StopAsync(CancellationToken token, bool explicitRequest = false)
    {
        var results = await Task.WhenAll(_ordinary.StopAsync(token, explicitRequest), _official.StopAsync(token, explicitRequest)).ConfigureAwait(false);
        return results.All(v => v);
    }
    internal async Task<bool> ChangeVisibilityAsync(BridgeAccountContext owner, long generation,
        Func<CancellationToken, Task> change, CancellationToken token)
    {
        await _visibilityGate.WaitAsync(token).ConfigureAwait(false);
        try {
            _resumeForTransition = null;
            // Consume the one explicit resume observation once for this same
            // owner/transition; both lanes must see it, never a later transition.
            var first = await _ordinary.PrepareVisibilityAsync(owner, generation, change, token).ConfigureAwait(false);
            var second = await _official.PrepareVisibilityAsync(owner, generation, _ => Task.CompletedTask, token).ConfigureAwait(false);
            if (RelayServicePolicy.Current.Blocked(Updates.RelayFeature.Presence)) return first && second;
            await TickAsync().ConfigureAwait(false);
            bool Acknowledged(PrivacyPublicationStatus s) => s.State is "applied" or "withdrawn" or "inactive" || s.State == "identityRequired" && s.AppliedAt is not null;
            return first && second && Acknowledged(_ordinary.Status) && Acknowledged(_official.Status);
        }
        catch {
            // A failed authority change is uncertain for both lanes. Their
            // snapshots fail closed; no old positive payload is replayed.
            await Task.WhenAll(_ordinary.TickAsync(), _official.TickAsync()).ConfigureAwait(false);
            throw;
        }
        finally { _resumeForTransition = null; _visibilityGate.Release(); }
    }
    internal void ObserveVisibility(PublicationVisibilitySnapshot snapshot, bool wakePublication = false)
    {
        _ordinary.ObserveVisibility(snapshot, wakePublication); _official.ObserveVisibility(snapshot, wakePublication);
        NotifyVisibilityObserved(snapshot);
    }

    // This ingress shares the final guarded save's check-and-replace monitor.
    // The caller runs the returned notification outside its transport lock.
    internal Action RecordRealtimeInvisible(BridgeAccountContext owner, long generation, Action writeObservation)
    {
        var snapshot = new PublicationVisibilitySnapshot(owner, generation, "", 3,
            PlayerPresenceVisibilityMode.Invisible, null);
        lock (_store.PublicationObservationGate)
        {
            writeObservation();
            _ordinary.ObserveVisibility(snapshot);
            _official.ObserveVisibility(snapshot);
        }
        return () => NotifyVisibilityObserved(snapshot);
    }

    private void NotifyVisibilityObserved(PublicationVisibilitySnapshot snapshot)
    {
        // After both lanes recorded it: extra observers (r54 connected members) only react, never change sharing.
        try { VisibilityObserved?.Invoke(snapshot); } catch { /* Notification cannot change sharing. */ }
    }
    internal event Action<PublicationVisibilitySnapshot>? VisibilityObserved;
    internal bool IsPositivePublicationAllowed(BridgeAccountContext owner, long generation) =>
        _ordinary.IsPositivePublicationAllowed(owner, generation) && _official.IsPositivePublicationAllowed(owner, generation);
    internal bool IsPositivePublicationAllowed(BridgeAccountContext owner, long generation, PublicationVisibilitySnapshot visibility) =>
        _ordinary.IsPositivePublicationAllowed(owner, generation, visibility) &&
        _official.IsPositivePublicationAllowed(owner, generation, visibility);
    internal bool IsPublicationSuspended(BridgeAccountContext owner, long generation) =>
        _ordinary.IsPublicationSuspended(owner, generation) || _official.IsPublicationSuspended(owner, generation);
    internal void RequireNoObservedPause(PrivacyPublicationInput input)
    { _ordinary.RequireNoObservedPause(input); _official.RequireNoObservedPause(input); }
    internal Task RetireAsync() => Task.WhenAll(_ordinary.RetireAsync(), _official.RetireAsync());
    public void Dispose() { _ordinary.Dispose(); _official.Dispose(); }
}

internal enum PrivacyPublicationLane { Combined, Ordinary, Official }


