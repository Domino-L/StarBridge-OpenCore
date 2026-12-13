using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private ActivitiesEndpoint? _activitiesEndpoint;
    private ActivityReminderConfiguration? _activityReminderConfiguration;
    private TimeProvider _activityTimeProvider = TimeProvider.System;

    private sealed record ActivityReminderConfiguration(string Root, Func<bool> Current,
        Func<ActivityReminderDelivery, CancellationToken, Task> Present, Func<bool> EventRemindersEnabled);

    internal Action<string, long, object, ActivityResponseDelivery>? ActivityBridgeEvent { get; set; }

    private void PublishActivityInvalidated(long generation, long connection, string scopeRef, ActivityResponseDelivery delivery) =>
        ActivityBridgeEvent?.Invoke("organizationActivities.invalidated", generation,
            new { schemaVersion = 1, scopeRef, connectionGeneration = connection }, delivery);


    internal void ConfigureActivityReminders(string root, Func<bool> current,
        Func<ActivityReminderDelivery, CancellationToken, Task> present, TimeProvider? clock = null,
        Func<bool>? eventRemindersEnabled = null)
    {
        if (clock is not null) UseActivityClock(clock);
        // The composition passes the notification dispatcher's own method; its settings own the schedule switch.
        var settings = present.Target as Notifications.NotificationSettingsBridgeDispatcher;
        if (_activityReminderConfiguration is not null) return;
        _activityReminderConfiguration = new(root, current, present,
            eventRemindersEnabled ?? (settings is null ? () => true : settings.EventRemindersEnabled));
        if (settings is not null) settings.EventRemindersReenabled += RefreshActivityReminderSchedule;
    }

    private void RefreshActivityReminderSchedule() => AttachedActivities?.RefreshActivityReminderSchedule();

    internal void UseActivityClock(TimeProvider clock)
    {
        if (_activitiesEndpoint is not null)
            throw new InvalidOperationException("The activity clock is already in use.");
        _activityTimeProvider = clock;
    }

    private void PublishActivityInboxChanged(long generation, bool healthy) => InboxChanged?.Invoke(generation, healthy);
    private void RetireActivities()
    {
        if (Volatile.Read(ref _activitiesEndpoint) is not { } endpoint) return;
        BeforeActivitySessionRetired?.Invoke();
        endpoint.RetireSession();
    }
    internal void RetireAttachedActivities() => RetireActivities();

    internal void ObserveActivitiesRealtimeConnection(BridgeAccountContext context, long generation)
    {
        Volatile.Read(ref _activitiesEndpoint)?.Connected(context, generation)?.Invoke();
    }

    private ActivitiesModule? AttachedActivities => Volatile.Read(ref _activitiesEndpoint)?.Attached;

    internal bool HasAttachedActivities => AttachedActivities is not null;
    internal object? ActivityRegistrationGate => Volatile.Read(ref _activitiesEndpoint)?.Gate;
    internal Action? BeforeActivityAttachmentPublished { get; set; }
    internal Action? BeforeActivitySessionRetired { get; set; }
    internal Action? BeforeActivityInboxMarkRead { get; set; }

    internal async Task<BridgeEnvelope> DispatchActivityInboxAsync(BridgeEnvelope request, BridgeAccountContext context,
        CancellationToken token)
    {
        var module = AttachedActivities;
        if (request.Name == AccountBridgeRequestNames.MarkNotificationInboxRead)
        {
            var projection = await (module?.TryMarkNotificationInboxReadAsync(context, request.Payload, token) ??
                MarkNotificationInboxReadAsync(context, request.Payload, token));
            return BridgeEnvelope.Response(request, projection);
        }

        if (module is null || !module.CanReadInbox(context, Generation))
            return BridgeEnvelope.Response(request, await ReadNotificationInboxAsync(context, request.Payload, token));

        var (payload, delivery) = await module.ReadNotificationInboxProjectionAsync(context, request.Payload, token);
        var response = BridgeEnvelope.Response(request, payload);
        if (delivery is not null) ActivityResponseDelivery.Bind(response, delivery);
        return response;
    }

    internal object SetOrganizationActivitiesScope(BridgeAccountContext context, long generation, JsonElement payload)
    {
        lock (_realtimeGate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            return (_activitiesEndpoint ??= new(this)).SetScope(context, generation, payload);
        }
    }

    internal Task<object> ReadOrganizationActivitiesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        (Volatile.Read(ref _activitiesEndpoint) ?? throw new AccountBridgeHostException(ActivitiesModule.ActivitiesClosed))
            .ReadAsync(context, payload, token);

    private ActivitiesModule RequireAttachedActivities() => AttachedActivities ??
        throw new AccountBridgeHostException(Volatile.Read(ref _activitiesEndpoint)?.Block ?? ActivitiesModule.ActivitiesClosed);

    private ActivitiesModule RequireActivitiesForPermissions(BridgeAccountContext context, JsonElement payload)
    {
        if (AttachedActivities is { } module) return module;
        Volatile.Read(ref _activitiesEndpoint)?.RejectPendingNativeCommunityPermissions(context, payload);
        return RequireAttachedActivities();
    }

    internal Task<object> ReadCommunityActivityPermissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        WithActivitiesLifetimeAsync(RequireActivitiesForPermissions(context, payload), (module, ct) => module.ReadCommunityActivityPermissionsAsync(context, payload, ct), token);

    internal Task<object> SaveCommunityActivityPermissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        WithActivitiesLifetimeAsync(RequireActivitiesForPermissions(context, payload), (module, ct) => module.SaveCommunityActivityPermissionsAsync(context, payload, ct), token);

    internal Task<object> WriteActivityPollAsync(BridgeAccountContext context, JsonElement payload, string action, CancellationToken token) =>
        WithActivitiesLifetimeAsync(RequireAttachedActivities(), (module, ct) => module.WriteActivityPollAsync(context, payload, action, ct), token);

    internal Task<object> WriteActivityEventAsync(BridgeAccountContext context, JsonElement payload, string action, CancellationToken token) =>
        WithActivitiesLifetimeAsync(RequireAttachedActivities(), (module, ct) => module.WriteActivityEventAsync(context, payload, action, ct), token);

    internal Task<object> ActivityReminderAsync(BridgeAccountContext context, JsonElement payload, bool save, CancellationToken token) =>
        AttachedActivities is { } module
            ? WithActivitiesLifetimeAsync(module, (active, ct) => active.ActivityReminderAsync(context, payload, save, ct), token)
            : throw new AccountBridgeHostException("activities.reminderUnavailable");

    internal Task<object> ResolveActivityNotificationAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        WithActivitiesLifetimeAsync(RequireAttachedActivities(), (module, ct) => module.ResolveActivityNotificationAsync(context, payload, ct), token);

    private static async Task<T> WithActivitiesLifetimeAsync<T>(ActivitiesModule module,
        Func<ActivitiesModule, CancellationToken, Task<T>> dispatch, CancellationToken token)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(token, module.Lifetime);
        return await dispatch(module, lifetime.Token).ConfigureAwait(false);
    }

    internal Func<BridgeEnvelope, (BridgeEnvelope Response, ActivityResponseDelivery Delivery)>? CaptureActivitiesResponseScope(
        BridgeEnvelope request) => Volatile.Read(ref _activitiesEndpoint)?.CaptureResponse(request);

    internal ActivityResponseDelivery? CaptureActivityScopeControl(BridgeEnvelope request, BridgeEnvelope response) =>
        Volatile.Read(ref _activitiesEndpoint)?.CaptureControl(request, response);

    // Registrations are separate leases even for the same target. Only
    // outbound reads consume the shared budget.
    private static void TakeActivityReadSlot(Queue<long> budget, TimeProvider clock, long at)
    {
        var window = TimeSpan.FromMinutes(1);
        while (budget.TryPeek(out var prior) && clock.GetElapsedTime(prior, at) >= window)
            budget.Dequeue();
        if (budget.Count == 2)
        {
            var error = new AccountBridgeHostException("activities.readBudgetExceeded", retryable: true);
            ActivityBridgeErrors.Details(error).RetryAfterSeconds =
                (int)Math.Ceiling((window - clock.GetElapsedTime(budget.Peek(), at)).TotalSeconds);
            throw error;
        }
        budget.Enqueue(at);
    }

    // The registration holds only the addressing and lifetime necessary to
    // prove availability. It has no inbox, reminders or projection authority.
    private sealed class ActivitiesEndpoint(ScmAccountBridgeHost host)
    {
        private readonly record struct RelayIdentity(CommunityClient? Communities, AccountSafetyClient? AccountSafety)
        {
            internal bool Matches(ScmAccountBridgeHost owner) =>
                ReferenceEquals(Communities, owner._communities) && ReferenceEquals(AccountSafety, owner._accountSafety);
        }

        private sealed record RelayAvailabilityEvidence(ActivityConnectionSnapshot Owner, RelayIdentity Relay, string Block);

        internal object Gate { get; } = new();
        // Both HTTP clients are fixed for the lifetime of this host. Realtime handshakes advance only the snapshot's state.
        private readonly RelayIdentity _relay = new(host._communities, host._accountSafety);
        private ActivityConnectionSnapshot? _connection;
        private ActivityFrameDrain? _frames;
        private ActivitiesModule.ActivitiesScope? _pending;
        private string? _registeredReference;
        private CancellationTokenSource? _pendingLifetime;
        private CancellationToken _pendingToken;
        private bool _probeInFlight;
        private (string Reference, Task<object> Read)? _probeFlight;
        private volatile string? _accountBlock;
        private volatile RelayAvailabilityEvidence? _availability;
        private bool _observing;
        private long? _reopenConnection;
        private readonly Queue<long> _probeBudget = new(2);

        internal ActivitiesModule? Attached => Volatile.Read(ref _connection)?.Current.Module is { } module &&
            module.IsAttached ? module : null;
        internal string? Block
        {
            get
            {
                if (Volatile.Read(ref _connection) is not { } owner || !IsCurrentOwner(owner)) return null;
                var availability = AvailabilityBlock();
                return availability == ActivitiesModule.ActivitiesUnsupported ? availability : _accountBlock ?? availability;
            }
        }

        private bool IsCurrentOwner(ActivityConnectionSnapshot owner) =>
            ReferenceEquals(owner, Volatile.Read(ref _connection)) && !host._disposed &&
            owner.SessionGeneration == host.Generation && owner.Owner == host.CurrentContext;

        private bool IsCurrentRelayOwner(ActivityConnectionSnapshot owner, RelayIdentity relay) =>
            IsCurrentOwner(owner) && relay.Matches(host);

        private string? AvailabilityBlock() =>
            _availability is { } evidence && IsCurrentRelayOwner(evidence.Owner, evidence.Relay)
                ? evidence.Block : null;

        internal object SetScope(BridgeAccountContext context, long generation, JsonElement payload)
        {
            lock (Gate)
            {
                RequireOwner(context, generation);
                if (_connection is not { } connection || connection.SessionGeneration != generation || connection.Owner != context)
                {
                    _accountBlock = null;
                    _availability = null;
                    _probeBudget.Clear();
                    _registeredReference = null;
                    connection = new(context, generation);
                    Volatile.Write(ref _connection, connection);
                }
                if (connection.Current.Module is { } module) return module.SetOrganizationActivitiesScope(context, generation, payload);
                var (reference, type, id, openIntent) = ActivitiesModule.ParseRegistration(payload);
                if (reference is not null)
                {
                    if (_registeredReference != reference) throw ActivitiesModule.StaleActivitiesScope();
                    CancelPending();
                    _registeredReference = null;
                    return new { schemaVersion = 1, closed = true, connectionGeneration = connection.Current.Generation };
                }
                CancelPending();
                var pending = new ActivitiesModule.ActivitiesScope(context, generation, Guid.NewGuid().ToString("N"), type!, id!);
                _registeredReference = pending.Reference;
                _frames ??= new();
                var block = Block;
                if (block is null || block == ActivitiesModule.ActivitiesClosed && openIntent)
                {
                    _pending = pending;
                    _pendingLifetime = new();
                    _pendingToken = _pendingLifetime.Token;
                    WatchConnection(connection);
                    if (block is not null) _reopenConnection = connection.Current.Generation;
                }
                return new { schemaVersion = 1, scopeRef = pending.Reference, connectionGeneration = connection.Current.Generation };
            }
        }

        private void WatchConnection(ActivityConnectionSnapshot connection)
        {
            if (_observing || host._friends?.RealtimeClient is not { } realtime) return;
            realtime.ActivitiesConnected = () => Connected(connection.Owner, connection.SessionGeneration);
            if (realtime.IsConnectedForActivities) connection.ObserveAlreadyConnected();
            _observing = true;
        }

        private void UnwatchConnection()
        {
            if (!_observing || host._friends?.RealtimeClient is not { } realtime) return;
            realtime.ActivitiesConnected = null;
            realtime.EventReceived -= ObserveRealtime;
            _observing = false;
        }

        private void ObserveRealtime(string type, JsonElement data) => Attached?.ObserveActivityEvent(type, data);

        internal Action? Connected(BridgeAccountContext? context, long generation)
        {
            var connection = Volatile.Read(ref _connection);
            if (context is null || connection is null || connection.Owner != context || connection.SessionGeneration != generation ||
                host.Generation != generation || host.CurrentContext != context) return null;
            var next = connection.Advance();
            return next.Module?.PrepareActivitiesRealtimeConnection(context, generation, next.Generation);
        }

        internal async Task<object> ReadAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        {
            if (Attached is { } module)
                return await WithActivitiesLifetimeAsync(module, (active, ct) => active.ReadOrganizationActivitiesAsync(context, payload, ct), token).ConfigureAwait(false);

            var page = ActivitiesModule.CheckActivityReadFields(payload);
            var reference = ActivitiesModule.ActivitiesText(payload, "scopeRef", 32);
            ActivitiesModule.ActivitiesScope scope;
            CancellationTokenSource lifetime;
            ActivityConnectionSnapshot connection;
            ActivityConnectionSnapshot.State connectionState;
            Task<object>? joined = null;
            var lead = new TaskCompletionSource<object>(TaskCreationOptions.RunContinuationsAsynchronously);
            lock (Gate)
            {
                RequireOwner(context, host.Generation);
                connection = _connection ?? throw ActivitiesModule.StaleActivitiesScope();
                connectionState = connection.Current;
                if (_pending is not { } pending || pending.Reference != reference || pending.Owner != context ||
                    pending.Generation != host.Generation ||
                    _reopenConnection is { } reopen && reopen != connectionState.Generation)
                {
                    if (Block is { } blocked && (_registeredReference is null || _registeredReference == reference))
                        throw new AccountBridgeHostException(blocked);
                    throw ActivitiesModule.StaleActivitiesScope();
                }
                // D342: a native community probe is refused before the read budget.
                if (pending.Type == "COMMUNITY" && host._communities?.ActivityResourceBaseUri is not null)
                    throw new AccountBridgeHostException(NativeCommunityScopeUnsupported);
                if (page is not null) throw new AccountBridgeHostException(ActivitiesModule.ActivitiesClosed);
                // A second read of the same pending scope waits for the probe
                // already on the wire instead of being refused as over budget.
                if (_probeInFlight && _probeFlight is { } flight && flight.Reference == reference) joined = flight.Read;
                else if (_probeInFlight) throw new AccountBridgeHostException("activities.readBudgetExceeded", retryable: true);
                scope = pending;
                lifetime = joined is null ? CancellationTokenSource.CreateLinkedTokenSource(token, _pendingToken) : null!;
                if (joined is null)
                {
                    _probeInFlight = true;
                    _probeFlight = (reference!, lead.Task);
                    _ = lead.Task.ContinueWith(task => _ = task.Exception, CancellationToken.None,
                        TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
                }
            }
            if (joined is not null) return await joined.WaitAsync(token).ConfigureAwait(false);
            using (lifetime)
            try
            {
                var session = await host.ReadDirectRelaySessionAsync(context, lifetime.Token).ConfigureAwait(false);
                if (session.Scm is null) throw new AccountBridgeHostException(ActivitiesModule.ActivitiesAccountInvalid);
                var client = host._communities ?? throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                void Current()
                {
                    RequireOwner(context, scope.Generation);
                    if (!ReferenceEquals(scope, _pending) || connection != _connection ||
                        !ReferenceEquals(connectionState, connection.Current)) throw ActivitiesModule.StaleActivitiesScope();
                    lifetime.Token.ThrowIfCancellationRequested();
                    RequireSameRelaySession(session, host.RequireRelaySession(context));
                }

                long started = 0;
                var fence = new ActivityRequestFence(Gate, request =>
                {
                    Current();
                    if (CommunityClient.IsNativeActivityNamesRequest(request)) return;
                    started = host._activityTimeProvider.GetTimestamp();
                    TakeActivityReadSlot(_probeBudget, host._activityTimeProvider, started);
                });

                JsonElement projection;
                try
                {
                    projection = await client.ReadOrganizationActivitiesAsync(session.AccessToken, Current, fence, lifetime.Token,
                        communityId: scope.Type == "COMMUNITY" ? scope.Id : null,
                        profileReference: (id, subject) => host.FindActivityAuthorProfileReference(context, scope.Generation, id, subject))
                        .ConfigureAwait(false);
                }
                catch (AccountBridgeHostException error)
                {
                    lock (Gate)
                    {
                        var block = ActivitiesModule.GlobalFailure(error, mainRead: true);
                        if (block is ActivitiesModule.ActivitiesUnsupported or ActivitiesModule.ActivitiesClosed)
                            RecordRelayAvailability(connection, session, block);
                        else
                        {
                            RequireOwner(context, scope.Generation);
                            RequireSameRelaySession(session, host.RequireRelaySession(context));
                            if (block is not null) Detach(block);
                        }
                    }
                    throw;
                }

                var attached = false;
                lock (Gate)
                {
                    Current();
                    if (projection.GetProperty("organizations").EnumerateArray().Any(row =>
                        ActivitiesModule.ActivityOrganization.From(row) == scope.Organization))
                    {
                        module = new(host, this, scope, connection, connectionState.Generation, _pendingLifetime!, _frames!, _probeBudget);
                        _pending = null;
                        host.BeforeActivityAttachmentPublished?.Invoke();
                        if (!connection.TryAttach(connectionState, module))
                        {
                            _pending = scope;
                            throw ActivitiesModule.StaleActivitiesScope();
                        }
                        _pendingLifetime = null;
                        _accountBlock = null;
                        _availability = null;
                        if (host._friends?.RealtimeClient is { } realtime) realtime.EventReceived += ObserveRealtime;
                        module.ApplyFirstProjection(scope, projection, started);
                        attached = true;
                    }
                    else if (Block is { } block)
                    {
                        CancelPending();
                        throw new AccountBridgeHostException(block);
                    }
                }
                if (attached) host.PublishActivityInboxChanged(scope.Generation, host.InboxPushHealthy);
                lead.TrySetResult(projection);
                return projection;
            }
            // The filter hands the failure to any joined reader and never catches it.
            catch (Exception error) when (!lead.TrySetException(error))
            {
                throw;
            }
            finally
            {
                lock (Gate)
                {
                    if (_probeFlight is { } flight && ReferenceEquals(flight.Read, lead.Task)) _probeFlight = null;
                    if (ReferenceEquals(scope, _pending))
                    {
                        if (Block == ActivitiesModule.ActivitiesClosed) CancelPending();
                        else _probeInFlight = false;
                    }
                }
            }
        }

        internal void RecordRelayAvailability(ActivityConnectionSnapshot owner, RelayRequestSession session, string block)
        {
            RequireOwner(owner.Owner, owner.SessionGeneration);
            RequireSameRelaySession(session, host.RequireRelaySession(owner.Owner));
            if (!IsCurrentRelayOwner(owner, _relay)) throw ActivitiesModule.StaleActivitiesScope();

            // A later closure response cannot reopen a route already known to be unsupported.
            if (AvailabilityBlock() == ActivitiesModule.ActivitiesUnsupported) block = ActivitiesModule.ActivitiesUnsupported;
            _availability = new(owner, _relay, block);
            owner.Current.Module?.RecordActivityGlobalBlock(block);
            Detach(_accountBlock);
        }

        internal void Detach(string? accountBlock)
        {
            lock (Gate)
            {
                _accountBlock = accountBlock;
                var frames = _frames;
                frames?.MarkRetired();
                _frames = null;
                _connection?.RemoveModule()?.Retire();
                CancelPending();
                _registeredReference = null;
                frames?.WaitForWriter();
            }
        }

        internal void RetireSession()
        {
            lock (Gate)
            {
                _availability = null;
                Detach(null);
                _probeBudget.Clear();
                Volatile.Write(ref _connection, null);
            }
        }

        private void CancelPending()
        {
            _pending = null;
            _reopenConnection = null;
            _probeInFlight = false;
            ActivitiesModule.CancelActivityEpoch(_pendingLifetime);
            _pendingLifetime = null;
            if (_connection?.Current.Module is null) UnwatchConnection();
        }

        internal void RequireOwner(BridgeAccountContext context, long generation)
        {
            if (host._disposed || host.Generation != generation || host.CurrentContext != context)
                throw new BridgeStaleGenerationException(generation, host.Generation);
            if (host._credentialTemporarilyUnavailable || host._reauthorizationRequired) throw host.MissingSessionError();
        }

        internal void RejectPendingNativeCommunityPermissions(BridgeAccountContext context, JsonElement payload)
        {
            lock (Gate)
            {
                if (host._communities?.ActivityResourceBaseUri is null ||
                    _pending is not { Type: "COMMUNITY" } scope || scope.Owner != context ||
                    payload.ValueKind != JsonValueKind.Object ||
                    !payload.TryGetProperty("scopeRef", out var reference) || reference.ValueKind != JsonValueKind.String ||
                    !reference.ValueEquals(scope.Reference)) return;
                RequireOwner(context, scope.Generation);
                throw new AccountBridgeHostException(NativeCommunityScopeUnsupported);
            }
        }

        internal Func<BridgeEnvelope, (BridgeEnvelope Response, ActivityResponseDelivery Delivery)>? CaptureResponse(BridgeEnvelope request)
        {
            lock (Gate)
            {
                if (Attached is { } module) return module.CaptureActivitiesResponseScope(request);
                if (request.Name != ActivityBridgeRequestNames.ReadOrganizationActivities ||
                    _pending is not { } scope || request.AccountContext != scope.Owner ||
                    request.SessionGeneration != scope.Generation || request.Payload.ValueKind != JsonValueKind.Object ||
                    !request.Payload.TryGetProperty("scopeRef", out var reference) || reference.ValueKind != JsonValueKind.String ||
                    !reference.ValueEquals(scope.Reference)) return null;
                var snapshot = _connection!;
                var connection = snapshot.Current.Generation;
                var delivery = new ActivityResponseDelivery(Gate, connection,
                    () => host.Generation == scope.Generation && host.CurrentContext == scope.Owner &&
                        _connection == snapshot && snapshot.Current.Generation == connection &&
                        (ReferenceEquals(_pending, scope) || Attached?.HasScope(scope) == true), _frames);
                return response =>
                {
                    lock (Gate)
                    {
                        return Attached is { } now && now.HasScope(scope)
                            ? now.FinishInitialResponse(request, response, delivery)
                            : (response, delivery);
                    }
                };
            }
        }

        internal ActivityResponseDelivery? CaptureControl(BridgeEnvelope request, BridgeEnvelope response)
        {
            lock (Gate)
            {
                if (Attached is { } module) return module.CaptureActivityScopeControl(request, response);
                if (response.Status != BridgeResponseStatuses.Ok) return null;
                var connection = response.Payload.GetProperty("connectionGeneration").GetInt64();
                var reference = response.Payload.TryGetProperty("scopeRef", out var value) ? value.GetString() : null;
                var drain = reference is null ? null : _frames;
                return new ActivityResponseDelivery(Gate, connection,
                    () => !host._disposed && host.Generation == request.SessionGeneration &&
                        host.CurrentContext == request.AccountContext && connection == _connection?.Current.Generation &&
                        (reference is null || _registeredReference == reference), drain);
            }
        }
    }
}
