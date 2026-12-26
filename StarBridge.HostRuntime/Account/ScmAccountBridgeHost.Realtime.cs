using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Settings;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private readonly object _realtimeGate = new();
    private ScmRealtimeClient? _accountRealtime;
    private Task _accountRealtimeStopCompletion = Task.CompletedTask;
    private sealed record RealtimeObservation(long Generation, int Status, DateTimeOffset ExpiresAt);
    private RealtimeObservation? _realtimeObservation;
    private long _realtimeObservationVersion;

    internal TimeProvider RealtimeClock { get; init; } = TimeProvider.System;
    private static readonly TimeSpan SelfGraceDuration = TimeSpan.FromSeconds(5);
    private sealed record SelfGrace(long Generation, int Status, long Started, TimeSpan Duration);
    private SelfGrace? _selfGrace;
    private ITimer? _selfGraceTimer;
    internal event Action<long>? SelfPresenceChanged;
    private void TakeoverChanged() => SelfPresenceChanged?.Invoke(Generation);

    private int? ReadSelfGrace(long generation)
    {
        var grace = Volatile.Read(ref _selfGrace);
        return grace is not null && grace.Generation == generation && Generation == generation &&
            !_disposed && GameplayTimeContext is not null &&
            RealtimeClock.GetElapsedTime(grace.Started) < grace.Duration ? grace.Status : null;
    }

    private int? ReadSelfDisplay(long generation)
    {
        // A read can straddle the first ACK. Resolve both sides under the gate.
        lock (_realtimeGate)
        {
            if (Generation != generation) return null;
            return RealtimePresenceStatus ?? ReadSelfGrace(generation);
        }
    }

    private void CancelSelfGrace()
    {
        System.Diagnostics.Debug.Assert(Monitor.IsEntered(_realtimeGate));
        Volatile.Write(ref _selfGrace, null);
        _selfGraceTimer?.Dispose();
        _selfGraceTimer = null;
    }

    private void ExpireSelfGrace(object? state)
    {
        long generation;
        lock (_realtimeGate)
        {
            if (state is not SelfGrace grace || !ReferenceEquals(_selfGrace, grace)) return;
            CancelSelfGrace();
            generation = grace.Generation;
        }
        if (!_disposed && GameplayTimeContext is not null && Generation == generation)
            SelfPresenceChanged?.Invoke(generation);
    }

    private void EndReticketGrace(Func<bool> isCurrent)
    {
        SelfGrace? grace;
        lock (_realtimeGate)
        {
            if (!isCurrent()) return;
            grace = _selfGrace;
        }
        ExpireSelfGrace(grace);
    }

    private void SetRealtimeObservation(RealtimeObservation? value)
    {
        System.Diagnostics.Debug.Assert(Monitor.IsEntered(_realtimeGate));
        CancelSelfGrace();
        if (value is null) _droppedRealtime = null;
        Volatile.Write(ref _realtimeObservation, value);
        ++_realtimeObservationVersion;
    }

    internal event Action<long>? RealtimePresenceChanged;
    internal event Action<BridgeAccountContext, long>? RealtimeRecovered;
    private (BridgeAccountContext Owner, long Generation)? _droppedRealtime;
    internal event Action<long>? UnifiedDirectChanged;
    /// D413: an SCM Core chat hint for groups and rooms (no key, no message).
    internal event Action<long>? CoreSpacesChanged;
    internal event Action<long>? MarketplaceChanged;
    internal event Action<long>? PointsInvalidated;

    // A short-lived server observation, not a local preference or sharing grant.
    private int? RealtimePresenceStatus
    {
        get
        {
            var observation = Volatile.Read(ref _realtimeObservation);
            return !_disposed && GameplayTimeContext is not null && observation?.Generation == Generation &&
                   observation.ExpiresAt > RealtimeClock.GetUtcNow() ? observation.Status : null;
        }
    }

    private PresenceVisibilityBridge? _publicationVisibility;
    private Func<BridgeAccountContext, long, Action, Action>? _recordRealtimeInvisible;

    // Only the snapshot producer receives the getter. Room leases also need
    // a live ACK even when the optional privacy publisher is absent.
    // Consumers receive the producer's already-observed full snapshot.
    internal PresenceVisibilityBridge ConfigurePublicationVisibility(
        Func<Func<int?>, PresenceVisibilityBridge> create,
        Func<BridgeAccountContext, long, Action, Action>? recordRealtimeInvisible = null)
    {
        _recordRealtimeInvisible = recordRealtimeInvisible;
        _publicationVisibility = create(() => RealtimePresenceStatus);
        _publicationVisibility.SelfDisplayFallback = ReadSelfDisplay;
        if (_oauth.RouteState is { } route)
        {
            _publicationVisibility.NetworkTakeover = () => route.Takeover.Visible;
            route.Takeover.Changed += TakeoverChanged;
        }
        return _publicationVisibility;
    }

    internal PublicationVisibilitySnapshot? ReadObservedPublicationVisibility(bool wakePublication = true)
        => _publicationVisibility?.ReadPublicationSnapshot(wakePublication: wakePublication);

    private void StopAccountRealtime()
    {
        lock (_realtimeGate)
        {
            var client = _accountRealtime;
            _accountRealtime = null;
            StopHallRealtime();
            ObserveInboxPush(false);
            SetRealtimeObservation(null);
            client?.Stop();
            if (client is not null)
                _accountRealtimeStopCompletion = Task.WhenAll(_accountRealtimeStopCompletion, client.StopCompletion);
            _oauth.ClearNotificationTradeReferences();
        }
        // Relay realtime v1 follows the same session lifetime; the next activity
        // wait reconnects with the then-current credential.
        _friends?.RealtimeClient?.Stop();
        _ = _oauth.StopChatAsync();
    }

    private void ObserveRealtime(BridgeAccountContext owner, long generation, Func<bool> isCurrent, int? status)
    {
        bool changed, recovered = false;
        Action? notifyInvisible = null;
        lock (_realtimeGate)
        {
            if (!isCurrent()) return;
            var live = RealtimePresenceStatus;
            var last = _realtimeObservation;
            // Only a socket drop after an ACK arms recovery.
            if (status is null)
            {
                if (last?.Generation == generation && GameplayTimeContext == owner)
                    _droppedRealtime = (owner, generation);
            }
            else
            {
                recovered = _droppedRealtime == (owner, generation) && GameplayTimeContext == owner;
                _droppedRealtime = null;
            }
            changed = live != status || (status is null && last is not null);
            if (status is null)
            {
                // Clear authority even at the 30s boundary. A second failed connection
                // before its first ACK cannot restart or extend the original grace.
                Volatile.Write(ref _realtimeObservation, null);
                ++_realtimeObservationVersion;
                if (last is not null && last.Generation == generation && GameplayTimeContext == owner)
                {
                    var duration = _accountRealtime?.Reticketing == true ? TimeSpan.FromMinutes(2) : SelfGraceDuration;
                    var grace = new SelfGrace(generation, last.Status, RealtimeClock.GetTimestamp(), duration);
                    Volatile.Write(ref _selfGrace, grace);
                    _selfGraceTimer = RealtimeClock.CreateTimer(ExpireSelfGrace, grace,
                        duration, Timeout.InfiniteTimeSpan);
                }
            }
            else
            {
                void WriteObservation() => SetRealtimeObservation(
                    new(generation, status.Value, RealtimeClock.GetUtcNow().AddSeconds(30)));
                if (status == 3 && _recordRealtimeInvisible is { } record)
                    notifyInvisible = record(owner, generation, WriteObservation);
                else
                    WriteObservation();
                // Same transition as RealtimePresenceChanged, serialized with the
                // ACK so a concurrent first renewal cannot miss or double it.
                if (changed && live is null && status is 1 or 2) // only after a drop or expiry, never after invisible
                    _roomLeaseRecovery.TrySetResult();
            }
        }
        if (notifyInvisible is not null) notifyInvisible();
        else _ = ReadObservedPublicationVisibility(wakePublication: false);
        if (recovered && isCurrent()) RealtimeRecovered?.Invoke(owner, generation);
        if (changed) RealtimePresenceChanged?.Invoke(generation);
    }

    private void RevokeRealtimeSession()
    {
        System.Diagnostics.Debug.Assert(Monitor.IsEntered(_realtimeGate));
        _reauthorizationRequired = true;
        SetRealtimeObservation(null);
        PublishSession(null, reauthorizationRequired: true);
    }

    private void RuntimeRouteChanged()
    {
        if (_disposed || _localModeSessionLoopsStopped || _oauth.RouteState?.Stopped == true) return;
        StopAccountRealtime();
        RealtimePresenceChanged?.Invoke(Generation);
        EnsureAccountRealtime();
    }

    private void EnsureAccountRealtime()
    {
        lock (_realtimeGate)
        {
            var session = _session;
            if (IsBusinessStartupDeferred || _disposed || _localModeSessionLoopsStopped || _reauthorizationRequired || _credentialTemporarilyUnavailable ||
                session is null || _accountRealtime is not null) return;
            var generation = Generation;
            var owner = ToContext(session);
            ScmRealtimeClient? client = null;
            bool IsCurrent() => !_disposed && Generation == generation && CurrentContext == owner &&
                                ReferenceEquals(_accountRealtime, client);
            void Observe(int? status) => ObserveRealtime(owner, generation, IsCurrent, status);
            var routing = _oauth.RouteState;
            client = _oauth.CreateRealtimeClient(
                (_, status) => Observe(status),
                (_, _) =>
                {
                    // Remove usable account context immediately, before awaiting
                    // credential deletion. The ticket/subject cannot revive it.
                    lock (_realtimeGate)
                    {
                        if (!IsCurrent()) return;
                        RevokeRealtimeSession();
                    }
                    _ = ClearRealtimeRevokedCredentialAsync(session);
                },
                async token =>
                {
                    await _mutationGate.WaitAsync(token).ConfigureAwait(false);
                    try
                    {
                        token.ThrowIfCancellationRequested();
                        if (!IsCurrent() || GameplayTimeContext != owner)
                            throw new OperationCanceledException(token);
                        var current = RequireSession(owner);
                        var result = await _oauth.IssueWebSocketTicketAsync(current, token).ConfigureAwait(false);
                        token.ThrowIfCancellationRequested();
                        lock (_realtimeGate)
                        {
                            if (!IsCurrent()) throw new OperationCanceledException(token);
                            RequireSameSession(current, result.ActiveSession);
                            _session = result.ActiveSession;
                        }
                        return result;
                    }
                    finally { _mutationGate.Release(); }
                }, _ =>
                {
                    Observe(null);
                    lock (_realtimeGate) { if (IsCurrent()) ObserveInboxPush(false); }
                    if (!IsCurrent()) return;
                    Interlocked.Increment(ref _marketplaceRevision);
                    MarketplaceChanged?.Invoke(generation);
                }, _ =>
                {
                    if (!IsCurrent()) return;
                    Interlocked.Increment(ref _marketplaceRevision);
                    MarketplaceChanged?.Invoke(generation);
                }, (unusedSequence, row) =>
                {
                    // A parameter named `_` would turn the discard below into an assignment.
                    lock (_realtimeGate) {
                        if (!IsCurrent()) return;
                        ObserveInboxPush(InboxPushHealthy);
                        _ = DeliverStationPushAsync(session, owner, generation, row.Clone(), IsCurrent);
                    }
                }, _ => { lock (_realtimeGate) { if (IsCurrent()) ObserveInboxPush(true); } },
                // The hint does not say which conversation changed, so it wakes
                // private messages and (D413) groups and rooms alike.
                UnifiedDirectEnabled || _oauth.CoreSpacesEnabled ? _ =>
                {
                    if (!IsCurrent()) return;
                    if (UnifiedDirectEnabled) UnifiedDirectChanged?.Invoke(generation);
                    if (_oauth.CoreSpacesEnabled) CoreSpacesChanged?.Invoke(generation);
                } : null);
            _accountRealtime = client;
            if (client is not null)
            {
                if (routing is not null) client.TrackRoute(routing, IsCurrent);
                client.ReticketFailed += () => EndReticketGrace(IsCurrent);
                client.ReconnectFailed += timestamp =>
                {
                    if (!IsCurrent()) return;
                    routing?.Takeover.Failed(timestamp);
                };
                client.PointsInvalidated += _ =>
                {
                    if (IsCurrent()) PointsInvalidated?.Invoke(generation);
                };
                client.Start(session);
            }
            StartTradeChatWithRealtime(session, owner, generation);
            StartHallRealtime(session, owner, generation);
        }
    }

    private async Task ClearRealtimeRevokedCredentialAsync(ScmOAuthSession revoked)
    {
        try
        {
            await _mutationGate.WaitAsync().ConfigureAwait(false);
            try
            {
                // Once this current socket's explicit force-logout is accepted,
                // delete that account unconditionally, including a rotated token.
                await _oauth.DeleteCredentialForRemoteLogoutAsync(revoked, CancellationToken.None).ConfigureAwait(false);
            }
            finally { _mutationGate.Release(); }
        }
        catch (Exception error) when (error is IOException or InvalidDataException or ScmLocalCredentialRetirementException or UnauthorizedAccessException or
            System.Security.Cryptography.CryptographicException or ObjectDisposedException)
        {
            // The current process stays signed out even if local storage fails.
            ScmAuthDiagnostics.Write("realtime", "credential-clear", "unavailable", "storageFailure=true");
        }
    }
}
