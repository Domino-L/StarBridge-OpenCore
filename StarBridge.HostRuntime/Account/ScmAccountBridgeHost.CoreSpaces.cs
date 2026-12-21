using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private bool CoreSpacesCutover => _oauth.CoreSpacesCutover;
    private sealed record CorePartyView(BridgeAccountContext Owner, long Generation, string Key);
    private sealed record CorePartyPresence(CorePartyView View, long Actor);
    private readonly object _corePartyViewGate = new();
    private CorePartyView? _pendingCorePartyView;
    private CorePartyPresence? _corePartyPresence;

    public async Task<object> ReadCoreSpacesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var generation = Generation;
        var readOrder = Interlocked.Increment(ref _coreSpaceReadOrder);
        CorePartyView? view = null;
        object result;
        IReadOnlyDictionary<long, bool> visibility;
        try
        {
            (result, visibility) = await WithCoreSpacesAsync(context, async (session, current, ct) =>
            {
                var data = await _oauth.ReadCoreSpaceAsync(session, payload, current, ct,
                    key => view ??= BeginCorePartyView(context, generation, key)).ConfigureAwait(false);
                return (data, await ReadCoreSpacePeerVisibilityAsync(data, session, current, ct).ConfigureAwait(false));
            }, token).ConfigureAwait(false);
        }
        catch (AccountBridgeHostException error) when (error.Code == "socialSpaces.target_unavailable")
        {
            RevokeCoreSpaceTargets(context, generation, payload, observedRead: readOrder);
            throw;
        }
        if (view is not null && result is OAuthPkceClient.CoreSpaceHistory history)
            SelectCoreParty(view, history.ActorId);
        var avatars = result is OAuthPkceClient.CoreSpaceRoster roster
            ? await ReadCoreSpaceAvatarsAsync(context, generation, roster, visibility, token).ConfigureAwait(false)
            : null;
        return new { schemaVersion = AccountBridgeSchema.Version,
            data = ProjectCoreSpaceResponse(result, payload, context, generation, readOrder, token, visibility, avatars) };
    }

    public async Task<object> WriteCoreSpacesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var generation = Generation;
        if (payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("operation", out var operation) &&
            operation.ValueKind == JsonValueKind.String && operation.GetString() == "deactivate")
        {
            token.ThrowIfCancellationRequested();
            if (!_oauth.CoreSpacesEnabled) throw new AccountBridgeHostException("socialSpaces.unavailable");
            if (_disposed) throw MissingSessionError();
            _ = RequireSession(context);
            ClearCoreParty(context, generation, OAuthPkceClient.ParseCorePartyDeactivation(payload));
            return new { schemaVersion = AccountBridgeSchema.Version, data = true };
        }
        if (!_oauth.CoreSpacesEnabled) throw new AccountBridgeHostException("socialSpaces.unavailable");
        var targetWrite = OAuthPkceClient.IsCoreSpaceTargetWrite(payload);
        var send = _oauth.PrepareCoreSpaceWrite(payload,
            (kind, key, reference, version) => ResolveCoreSpaceTarget(context, generation, kind, key, reference, version));
        var result = await WithCoreSpacesAsync(context, (session, current, ct) =>
        {
            if (!targetWrite) return send(session, current, ct);
            // Resolve and start the request before session publication can switch owners.
            lock (_realtimeGate) return send(session, current, ct);
        }, token, write: true, targetGeneration: targetWrite ? generation : null).ConfigureAwait(false);
        if (result is true && payload.GetProperty("operation").GetString() is "leave" or "close" or "remove")
        {
            RevokeCoreSpaceTargets(context, generation, payload);
            if (payload.GetProperty("operation").GetString() is ("leave" or "close") &&
                payload.GetProperty("kind").GetString() == "PARTY")
                ClearCoreParty(context, generation, payload.GetProperty("spaceKey").GetString()!);
        }
        return new { schemaVersion = AccountBridgeSchema.Version,
            data = ProjectCoreSpaceResponse(result, payload, context, generation, 0, token) };
    }

    private void ClearCoreParty(BridgeAccountContext context, long generation, string key)
    {
        lock (_corePartyViewGate)
        {
            var closed = new CorePartyView(context, generation, key);
            if (_pendingCorePartyView == closed) _pendingCorePartyView = null;
            if (_corePartyPresence?.View == closed) Volatile.Write(ref _corePartyPresence, null);
        }
    }

    private void ResetCorePartyView()
    {
        lock (_corePartyViewGate)
        {
            _pendingCorePartyView = null;
            Volatile.Write(ref _corePartyPresence, null);
        }
    }

    private CorePartyView BeginCorePartyView(BridgeAccountContext context, long generation, string key)
    {
        var view = new CorePartyView(context, generation, key);
        lock (_corePartyViewGate)
            if (IsCurrentRoomKeepalive(context, generation)) _pendingCorePartyView = view;
        return view;
    }

    private void SelectCoreParty(CorePartyView view, long actor)
    {
        lock (_corePartyViewGate)
        {
            if (!ReferenceEquals(view, _pendingCorePartyView) || !IsCurrentRoomKeepalive(view.Owner, view.Generation)) return;
            var selected = new CorePartyPresence(view, actor);
            if (_corePartyPresence != selected) Volatile.Write(ref _corePartyPresence, selected);
        }
    }

    private async Task<T> WithCoreSpacesAsync<T>(BridgeAccountContext context,
        Func<ScmOAuthSession, Action, CancellationToken, Task<T>> run, CancellationToken token, bool write = false,
        string domain = "socialSpaces", long? targetGeneration = null)
    {
        if (!_oauth.CoreSpacesEnabled) throw new AccountBridgeHostException(domain + ".unavailable");
        if (_disposed || _credentialTemporarilyUnavailable || _reauthorizationRequired) throw MissingSessionError();
        var generation = Generation;
        if (targetGeneration is { } expected && (expected != generation || CurrentContext != context))
            throw CoreSpaceTargetChanged();
        var session = RequireSession(context);
        void Current()
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameSession(RequireSession(context), session);
        }

        try
        {
            // Reads use the shared 401 recovery. Writes refresh expired credentials up front
            // and are never replayed by Host after an attempted business request.
            var result = await _oauth.SendResourceRequestAsync(session,
                (active, ct) => run(active, Current, ct), token, optionalResource: write).ConfigureAwait(false);
            Current();
            CommitSharingSession(new RelayRequestSession(session), new RelayRequestSession(result.ActiveSession));
            return result.Result;
        }
        catch (ScmApiAuthenticationException)
        { throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
        catch (Exception error) when (error is JsonException or FormatException or KeyNotFoundException or InvalidOperationException or OverflowException)
        { throw new AccountBridgeHostException(domain + (write ? ".outcome_unknown" : ".data_invalid")); }
    }

    private async Task RenewCorePartyMembershipAsync(BridgeAccountContext owner, long generation, CancellationToken token)
    {
        var target = Volatile.Read(ref _corePartyPresence);
        if (target is null || target.View.Owner != owner || target.View.Generation != generation ||
            RoomPublicationSuspended(owner, generation)) return;
        var renewal = new RoomRenewalScope(owner, generation);
        Volatile.Write(ref _roomRenewal, renewal);
        try
        {
            var renewed = await WithCoreSpacesAsync(owner, async (active, sessionCurrent, ct) =>
            {
                using var positiveLease = _sharedPublicationAdmission is { } positiveAdmission
                    ? await positiveAdmission.EnterAsync(ct).ConfigureAwait(false) : null;
                void Current()
                {
                    sessionCurrent();
                    if (!IsCurrentRoomKeepalive(owner, generation) || RoomPublicationSuspended(owner, generation) ||
                        !ReferenceEquals(target, Volatile.Read(ref _corePartyPresence)))
                        throw new OperationCanceledException(ct);
                }
                return await _oauth.KeepCorePartyAliveAsync(active, target.View.Key, target.Actor, Current, ct).ConfigureAwait(false);
            }, token, write: true).ConfigureAwait(false);
            if (!renewed) LoseCoreParty(target);
        }
        catch (AccountBridgeHostException error) when (error.Code is "socialSpaces.target_unavailable" or "socialSpaces.forbidden")
        { LoseCoreParty(target); }
        finally { Interlocked.CompareExchange(ref _roomRenewal, null, renewal); }
    }

    private void LoseCoreParty(CorePartyPresence target)
    {
        if (ReferenceEquals(Interlocked.CompareExchange(ref _corePartyPresence, null, target), target))
            RevokeCoreSpaceTargets(target.View.Owner, target.View.Generation, ("PARTY", target.View.Key));
    }
}
