using System.Text.Json;
using StarBridge.Core.Friends;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

internal sealed partial class FriendSharingRuntime : IDisposable
{
    private readonly IFriendSharingRemote _remote;
    private readonly Func<PrivacyPublicationInput?> _current;
    private readonly Func<bool> _allowed;
    private readonly Func<PlayerPresenceVisibilityMode> _visibility;
    private readonly Func<CancellationToken, Task>? _initializeDefaults;
    private readonly Func<CancellationToken, Task>? _initializeOfficialFleetDefault;
    private readonly TimeProvider _time;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Lifecycle.DeferredWorkTimer _timer;
    private FriendSharingPublication _publisher;
    private FriendSharingRemoteSnapshot? _saved;
    private PrivacyPublicationInput? _owner;
    private DateTimeOffset _lastRead;
    private int _paused;
    private int _tickPending;
    private bool _shutdown;
    private volatile bool _disposed;
    internal string State { get; private set; } = "inactive";
    internal Action<string, string>? Diagnostic { get; set; }

    internal FriendSharingRuntime(IFriendSharingRemote remote, Func<PrivacyPublicationInput?> current,
        Func<bool> allowed, Func<PlayerPresenceVisibilityMode> visibility, bool startTimer = true,
        TimeProvider? timeProvider = null, Func<CancellationToken, Task>? initializeDefaults = null,
        Func<CancellationToken, Task>? initializeOfficialFleetDefault = null)
    {
        _remote = remote; _current = current; _allowed = allowed; _visibility = visibility;
        _time = timeProvider ?? TimeProvider.System;
        _initializeDefaults = initializeDefaults;
        _initializeOfficialFleetDefault = initializeOfficialFleetDefault;
        _publisher = CreatePublisher();
        _timer = new(_time, () => TickAsync(fromTimer: true),
            TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
        if (startTimer) _timer.Start();
    }
    internal bool StartDeferredWork() => !_disposed && !_shutdown && _timer.Start();
    private FriendSharingPublication CreatePublisher() => new(Snapshot,
        (value, ct) => Observe("start", () => _remote.WriteFriendLiveAsync(value.Input, "start", value.Revision, null, 0, null, ct)),
        async (value, session, sequence, source, ct) => { await Observe("publish", () => _remote.WriteFriendLiveAsync(value.Input, "publish", value.Revision, session, sequence, source, ct)); },
        async (value, session, offline, ct) => {
            var action = _shutdown || offline ? "offline" : "stop";
            await Observe(action, () => _remote.WriteFriendLiveAsync(value.Input, action, value.Revision, session, 0, null, ct));
            return action == "offline";
        }, _current, _time);
    private async Task<T> Observe<T>(string action, Func<Task<T>> operation)
    {
        void Record(string outcome) { try { Diagnostic?.Invoke(action, outcome); } catch { /* Evidence cannot alter publication. */ } }
        Record("started");
        try { var value = await operation(); Record("succeeded"); return value; }
        catch (Exception error) {
            Record(error switch {
                OperationCanceledException => "cancelled",
                HttpRequestException => "transportFailed",
                JsonException => "invalidResponse",
                AccountBridgeHostException => "accountOrServiceRejected",
                _ => "failed"
            });
            throw;
        }
    }
    private FriendSharingPublicationSnapshot? Snapshot()
    {
        var input = _current();
        if (_disposed || input is null || _saved?.Fields is not { } fields || _owner is null ||
            input.Owner != _owner.Owner || input.Generation != _owner.Generation) return null;
        return new(input, _saved.Revision, fields, !_shutdown && _paused == 0 && _allowed() &&
            _lastRead != default, ReadVisibility());
    }
    private PlayerPresenceVisibilityMode ReadVisibility()
    {
        try { return _visibility(); }
        catch { return PlayerPresenceVisibilityMode.Invisible; }
    }
    internal void Pause() => Interlocked.Increment(ref _paused);
    internal void Resume() => Interlocked.Decrement(ref _paused);
    internal async Task<bool> StopAsync(CancellationToken token, bool shutdown = false)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) return false;
        token = work.Token;
        if (shutdown) _shutdown = true;
        await _gate.WaitAsync(token);
        try { await _publisher.StopAsync(token, RequiresOffline()); State = "inactive"; return true; }
        catch { State = "unconfirmed"; return false; }
        finally { _gate.Release(); }
    }
    internal Task TickAsync() => TickAsync(fromTimer: false);

    private async Task TickAsync(bool fromTimer)
    {
        using var work = _work.Enter(default);
        if (work is null || _disposed) return;
        if (!_shutdown)
        {
            try
            {
                await Task.WhenAll(_initializeDefaults?.Invoke(work.Token) ?? Task.CompletedTask,
                    (fromTimer ? _initializeOfficialFleetDefault?.Invoke(work.Token) : null) ?? Task.CompletedTask);
            }
            catch (OperationCanceledException) { return; }
        }
        Interlocked.Exchange(ref _tickPending, 1);
        if (!await _gate.WaitAsync(0)) return;
        try {
            if (_disposed) return;
            var passes = 0;
            do {
                Interlocked.Exchange(ref _tickPending, 0);
                await TickCoreAsync();
                // Yield the gate after one trailing pass so a slow endpoint
                // cannot starve an explicit stop/save waiting behind heartbeats.
            } while (++passes < 2 && !_disposed && Volatile.Read(ref _tickPending) != 0);
        } finally {
            _gate.Release();
            // Close the wake/release race without a second concurrent publisher.
            if (!_disposed && Volatile.Read(ref _tickPending) != 0) _ = TickAsync();
        }
    }
    private async Task TickCoreAsync()
    {
        if (_disposed) return;
        try
        {
            var input = _current();
            if (_owner is not null && (input is null || input.Owner != _owner.Owner || input.Generation != _owner.Generation))
            {
                // Old credentials must never be substituted with the new login.
                // Its unrenewed source is bounded by the server's 45-second lease.
                _publisher = CreatePublisher(); _saved = null; _lastRead = default; _shutdown = false;
            }
            _owner = input;
            if (input is null) { State = "inactive"; return; }
            var offline = RequiresOffline();
            if (offline || _paused != 0 || _shutdown || !_allowed() || !input.IdentityConfirmed)
            { await _publisher.StopAsync(_lifetime.Token, offline); State = "inactive"; return; }
            if (_saved is null || _time.GetUtcNow() - _lastRead >= TimeSpan.FromMinutes(5))
            {
                try {
                    var value = await Observe("read", () => _remote.ReadFriendSharingAsync(input.Owner, input.Generation, _lifetime.Token));
                    if (_disposed || _current() is not { } current || current.Owner != input.Owner || current.Generation != input.Generation) return;
                    _saved = value; _lastRead = _time.GetUtcNow();
                }
                catch (Exception error) when (_saved is not null && FriendSharingPublication.IsTransient(error, _lifetime.Token)) {
                    // The server checks this cached revision on every publish.
                    // A transient policy read must not break an already authorized
                    // live session; remote revocation still rejects the write.
                }
            }
            if (_disposed) return;
            await _publisher.TickAsync(_lifetime.Token);
            State = Snapshot()?.Enabled == true ? "active" : "inactive";
        }
        catch (Exception error)
        {
            if (_disposed) return;
            State = "unconfirmed";
            // Transport uncertainty is not an intentional Offline event. Keep
            // the bounded session and last verified revision; a later tick can
            // renew it, and the server rejects a revoked or superseded policy.
            if (!FriendSharingPublication.IsTransient(error, _lifetime.Token)) {
                var owner = _owner;
                _saved = null; _lastRead = default;
                try { await _publisher.StopAsync(_lifetime.Token, RequiresOffline()); } catch { }
                if (owner is not null && IsRevisionRejection(error)) {
                    // Retire first, then read the current policy in this round.
                    // Never retry a rejected publication or reuse its revision.
                    try { await RefreshSettingsAsync(owner); } catch { }
                }
            }
        }
    }
    private static bool IsRevisionRejection(Exception error) =>
        error is AccountBridgeHostException { Code: "events.conflict" } or
            HttpRequestException { StatusCode: System.Net.HttpStatusCode.Conflict };

    private async Task RefreshSettingsAsync(PrivacyPublicationInput input)
    {
        if (_disposed || _current() is not { } before || before.Owner != input.Owner || before.Generation != input.Generation) return;
        var value = await Observe("read", () => _remote.ReadFriendSharingAsync(input.Owner, input.Generation, _lifetime.Token));
        if (_disposed || _current() is not { } current || current.Owner != input.Owner || current.Generation != input.Generation) return;
        _saved = value; _lastRead = _time.GetUtcNow();
    }
    internal async Task<FriendSharingRemoteSnapshot> ReadAsync(BridgeAccountContext owner, long generation, CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
        if (_initializeDefaults is not null) await _initializeDefaults(work.Token);
        var result = await Observe("read", () => _remote.ReadFriendSharingAsync(owner, generation, work.Token));
        if (!work.IsCurrent || _disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
        return result;
    }
    internal async Task<FriendSharingRemoteSnapshot> SaveAsync(BridgeAccountContext owner, long generation,
        long revision, string operation, FriendSharedFields fields, CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
        token = work.Token;
        Pause();
        try
        {
            await _gate.WaitAsync(token);
            try
            {
                token.ThrowIfCancellationRequested();
                if (_disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
                var stopAfterSave = fields == FriendSharedFields.None;
                FriendSharedFields? reduced = null;
                if (!stopAfterSave && revision > 0)
                {
                    // Only the revision being replaced can establish that fields are being removed.
                    var previous = _owner is { } savedOwner && savedOwner.Owner == owner && savedOwner.Generation == generation
                        ? _saved : null;
                    if (previous?.Revision != revision)
                        previous = await Observe("read", () => _remote.ReadFriendSharingAsync(owner, generation, token));
                    if (previous is { Fields: { } before } && previous.Revision == revision)
                    {
                        new FriendSharingPreferences(fields).Validate();
                        var retained = fields & before;
                        stopAfterSave = retained == fields;
                        if (!stopAfterSave && retained != before) reduced = retained;
                    }
                }
                _saved = null; _lastRead = default;
                FriendSharingRemoteSnapshot? result = null;
                if (stopAfterSave)
                    result = await SaveSettingsAsync(operation, fields);
                else if (reduced is { } narrowedFields)
                    revision = (await SaveSettingsAsync(Guid.NewGuid().ToString("N"), narrowedFields)).Revision;

                try
                {
                    await _publisher.StopAsync(token, RequiresOffline());
                    State = "inactive";
                }
                catch (Exception error)
                {
                    State = "unconfirmed";
                    if (error is OperationCanceledException && (!stopAfterSave || token.IsCancellationRequested)) throw;
                }
                if (result is null) result = await SaveSettingsAsync(operation, fields);
                if (!work.IsCurrent || _disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
                return result;

                Task<FriendSharingRemoteSnapshot> SaveSettingsAsync(string operationId, FriendSharedFields desired)
                {
                    token.ThrowIfCancellationRequested();
                    if (_disposed) throw new AccountBridgeHostException("friendsSharing.account_changed");
                    return Observe("save", () => _remote.SaveFriendSharingAsync(owner, generation, revision, operationId, desired, token));
                }
            }
            finally { _gate.Release(); }
        }
        finally { Resume(); }
    }
    private bool RequiresOffline() => FriendSharingPublicationSnapshot.RequiresOffline(ReadVisibility());
}

internal sealed class FriendSharingDispatcher(FriendSharingRuntime runtime, Func<(BridgeAccountContext? Context, long Generation)> current)
{
    internal async Task<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request); BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var owner = current();
            if (owner.Context is null || request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
                throw new AccountBridgeHostException("friendsSharing.account_changed");
            var body = request.Payload;
            LocalPrivacyStore.RejectDuplicates(body);
            if (request.MessageType != BridgeMessageTypes.Request || body.GetRawText().Length > 2048 || body.GetProperty("schemaVersion").GetInt32() != 1) throw new JsonException();
            FriendSharingRemoteSnapshot result;
            if (request.Name == "friendSharing.read" && body.EnumerateObject().Count() == 1)
                result = await runtime.ReadAsync(owner.Context, owner.Generation, token);
            else if (request.Name == "friendSharing.save")
            {
                var keys = body.EnumerateObject().Select(p => p.Name).ToArray();
                if (keys.Length != 4 || keys.Any(key => key is not ("schemaVersion" or "expectedRevision" or "operationId" or "fields"))) throw new JsonException();
                var revision = body.GetProperty("expectedRevision").GetInt64();
                var operation = body.GetProperty("operationId").GetString();
                var fields = (FriendSharedFields)body.GetProperty("fields").GetInt32();
                if (revision < 0 || revision == long.MaxValue || !Guid.TryParseExact(operation, "N", out _)) throw new JsonException();
                new FriendSharingPreferences(fields).Validate();
                result = await runtime.SaveAsync(owner.Context, owner.Generation, revision, operation!, fields, token);
            }
            else throw new JsonException();
            if (owner != current()) throw new AccountBridgeHostException("friendsSharing.account_changed");
            return new(BridgeEnvelope.Response(request, new { snapshot = result, state = runtime.State }), []);
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (AccountBridgeHostException e) { return Error(e.Code); }
        catch (Exception e) when (e is JsonException or ArgumentException or InvalidOperationException or KeyNotFoundException or FormatException)
        { return Error("friendsSharing.invalid_response"); }
        catch (HttpRequestException) { return Error("friendsSharing.temporarily_unavailable"); }
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request, new(code, "Friend sharing is unavailable.", true)), []);
    }
}
