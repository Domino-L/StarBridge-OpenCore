using StarBridge.Core.Events;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

internal sealed partial class EventSharingRuntime : IDisposable
{
    private readonly IEventSharingRemote _settings;
    private readonly IEventFeedRemote _remote;
    private readonly Func<PrivacyPublicationInput?> _current;
    private readonly Func<bool> _allowed;
    private readonly Func<CancellationToken, Task>? _initializeDefaults;
    private readonly SharedActivityEventSource _source;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Lifecycle.DeferredWorkTimer _timer;
    private readonly object _timerLifecycle = new();
    private bool _liveEventsAttached;
    private EventSharingRemoteSnapshot? _saved;
    private PrivacyPublicationInput? _owner;
    private EventSourceLease? _lease;
    private string? _session;
    private long _sequence;
    private int _paused;
    private DateTimeOffset _lastRead;
    private bool _withdrawPending;
    private PrivacyPublicationInput? _shutdownOwner;
    private volatile bool _disposed;
    private int _liveWakeRequested, _liveWakeRunning;
    internal string State { get; private set; } = "inactive";
    private readonly object _wideningLock = new();
    private readonly TimeProvider _probeTime;
    private Task? _wideningProbe;
    private CancellationTokenSource? _probeCancellation;
    private DateTimeOffset? _probeRetryAfter;
    private (BridgeAccountContext Owner, long Generation)? _wideningOwner;
    private string _widening = "unknown";
    internal string Widening
    {
        get
        {
            lock (_wideningLock)
            {
                var now = _current();
                ResetWideningOwner(now is null ? null : (now.Owner, now.Generation));
                return _widening;
            }
        }
    }
    // Call under _wideningLock. A new session never joins an old session's work.
    private void ResetWideningOwner((BridgeAccountContext Owner, long Generation)? owner)
    {
        if (_wideningOwner == owner) return;
        _probeCancellation?.Cancel();
        _probeCancellation = null; _wideningProbe = null;
        _probeRetryAfter = null;
        _wideningOwner = owner; _widening = "unknown";
    }
    private void SetWidening(BridgeAccountContext owner, long generation, string value)
    {
        lock (_wideningLock)
            if (!_disposed && _current() is { } now && now.Owner == owner && now.Generation == generation)
            {
                ResetWideningOwner((owner, generation));
                if (value is "available" or "serverUpgradeRequired") _widening = value;
                // An uncertain response cannot discard a confirmed capability.
                _probeRetryAfter = value == "available" ? null : _probeTime.GetUtcNow() + TimeSpan.FromSeconds(60);
            }
    }

    internal EventSharingRuntime(IEventSharingRemote settings, IEventFeedRemote remote, LocalGameEventJournal journal,
        Func<PrivacyPublicationInput?> current, Func<bool> allowed, bool startTimer = true, TimeProvider? timeProvider = null,
        Func<CancellationToken, Task>? initializeDefaults = null)
    {
        _settings = settings; _remote = remote; _current = current; _allowed = allowed;
        _probeTime = timeProvider ?? TimeProvider.System;
        _initializeDefaults = initializeDefaults;
        _source = new(journal);
        _timer = new(timeProvider ?? TimeProvider.System, TickAsync,
            TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
        if (startTimer) StartDeferredWork();
    }
    internal bool StartDeferredWork()
    {
        lock (_timerLifecycle)
        {
            if (_disposed) return false;
            if (!_liveEventsAttached) { _source.PendingChanged += WakeLiveEvents; _liveEventsAttached = true; }
        }
        try { return _timer.Start(); }
        catch { Dispose(); throw; }
    }
    internal void Pause() { Interlocked.Increment(ref _paused); _source.Activate(null); }
    internal void Resume() { Interlocked.Decrement(ref _paused); }
    private bool Same(PrivacyPublicationInput owner) => !_disposed && _current() is { } now &&
        now.Owner == owner.Owner && now.Generation == owner.Generation;
    private void Ensure(PrivacyPublicationInput owner)
    { if (!Same(owner)) throw new AccountBridgeHostException("events.account_changed"); }
    private bool CanPublish(PrivacyPublicationInput owner) => Same(owner) &&
        _current()?.IdentityConfirmed == true && _paused == 0 && _allowed() &&
        (_shutdownOwner is null || !Same(_shutdownOwner));

    private Task GetWideningProbe(BridgeAccountContext owner, long generation)
    {
        lock (_wideningLock)
        {
            if (_disposed || _current() is not { } now || now.Owner != owner || now.Generation != generation)
                throw new AccountBridgeHostException("events.account_changed");
            ResetWideningOwner((owner, generation));
            if (_widening == "available") return Task.CompletedTask;
            if (_wideningProbe is { IsCompleted: false }) return _wideningProbe;
            if (_probeRetryAfter is { } retry && _probeTime.GetUtcNow() < retry) return Task.CompletedTask;
            // This lease is independent of every reader, but belongs to runtime retirement.
            var work = _work.Enter(_lifetime.Token);
            if (work is null) throw new AccountBridgeHostException("events.account_changed");
            var cancellation = CancellationTokenSource.CreateLinkedTokenSource(work.Token, _lifetime.Token);
            cancellation.CancelAfter(TimeSpan.FromSeconds(4));
            _probeCancellation = cancellation;
            return _wideningProbe = Task.Run(async () =>
            {
                using (work)
                using (cancellation)
                {
                    var watching = WatchOwnerAsync();
                    try
                    {
                        var result = await _settings.ProbeEventWideningAsync(owner, generation, cancellation.Token).ConfigureAwait(false);
                        SetWidening(owner, generation, cancellation.IsCancellationRequested ? "unknown" : result);
                    }
                    catch (Exception error) when (error is HttpRequestException or OperationCanceledException or AccountBridgeHostException)
                    { SetWidening(owner, generation, "unknown"); }
                    finally
                    {
                        // Clear before disposing; session invalidation may otherwise cancel a disposed source.
                        lock (_wideningLock)
                            if (ReferenceEquals(_probeCancellation, cancellation)) _probeCancellation = null;
                        cancellation.Cancel();
                        await watching.ConfigureAwait(false);
                    }
                }

                async Task WatchOwnerAsync()
                {
                    try
                    {
                        while (!cancellation.IsCancellationRequested)
                        {
                            if (_current() is not { } current || current.Owner != owner || current.Generation != generation)
                            { cancellation.Cancel(); return; }
                            await Task.Delay(50, cancellation.Token).ConfigureAwait(false);
                        }
                    }
                    catch (OperationCanceledException) { }
                }
            });
        }
    }
    internal async Task<EventSharingRemoteSnapshot> ReadAsync(BridgeAccountContext owner, long generation, CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) throw new AccountBridgeHostException("events.account_changed");
        // Start (or join) the shared probe beside the settings read; it never delays the read.
        // After the read, allow a short grace so a normal probe lands in the same payload.
        var probe = GetWideningProbe(owner, generation);
        if (_initializeDefaults is not null) await _initializeDefaults(work.Token);
        var result = await _settings.ReadEventsAsync(owner, generation, work.Token);
        try { await probe.WaitAsync(TimeSpan.FromMilliseconds(250), work.Token); }
        catch (TimeoutException) { /* A slow probe updates later reads. */ }
        if (!work.IsCurrent || _disposed || _current() is not { } now || now.Owner != owner || now.Generation != generation)
            throw new AccountBridgeHostException("events.account_changed");
        return result;
    }
    internal async Task<EventSharingRemoteSnapshot> SaveAsync(BridgeAccountContext owner, long generation, long revision,
        string operation, bool enabled, SharedEventPreferences preferences, CancellationToken token,
        Func<bool>? canDefault = null, long? basisRevision = null)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) throw new AccountBridgeHostException("events.account_changed");
        token = work.Token;
        RequireDefaultAuthority();
        Pause();
        try
        {
            await _gate.WaitAsync(token);
            try
            {
                token.ThrowIfCancellationRequested();
                if (_disposed) throw new AccountBridgeHostException("events.account_changed");
                var stopAfterSave = !enabled;
                SharedEventPreferences? reduced = null;
                if (enabled && _session is not null && _owner is { } active && Same(active) &&
                    active.Owner == owner && active.Generation == generation)
                {
                    // A revision identifies the exact baseline used by the
                    // settings writer. Unmatched revisions still use stop-first.
                    var previous = _saved;
                    if (previous?.Revision != revision)
                        previous = await _settings.ReadEventsAsync(owner, generation, token);
                    if (previous is { PublicationEnabled: true, Settings: { } settings } && previous.Revision == revision)
                    {
                        preferences = preferences.ValidatedCopy();
                        stopAfterSave = !PrivacyRelayWriter.AddsEventSettings(preferences, settings);
                        if (!stopAfterSave && PrivacyRelayWriter.AddsEventSettings(settings, preferences))
                            reduced = PrivacyRelayWriter.RetainEventSettings(preferences, settings);
                    }
                }
                // A failed or uncertain write must be followed by an authoritative read.
                _saved = null; _lastRead = default;
                if (reduced is not null)
                {
                    // Give the narrowing its own receipt and use that revision for expansion.
                    var narrowed = await _settings.SaveEventsAsync(owner, generation, revision, Guid.NewGuid().ToString("N"),
                        true, reduced, token, null, basisRevision);
                    if (basisRevision == revision) basisRevision = narrowed.Revision;
                    revision = narrowed.Revision;
                }
                if (!stopAfterSave)
                {
                    try { await StopLocked(token); }
                    catch { State = "unconfirmed"; throw; }
                }
                token.ThrowIfCancellationRequested();
                if (_disposed) throw new AccountBridgeHostException("events.account_changed");
                RequireDefaultAuthority();
                var result = await _settings.SaveEventsAsync(owner, generation, revision, operation, enabled, preferences, token, canDefault, basisRevision);
                if (stopAfterSave) await TryStopLocked(token);
                if (!work.IsCurrent || _disposed || _current() is not { } now || now.Owner != owner || now.Generation != generation)
                    throw new AccountBridgeHostException("events.account_changed");
                return result;
            }
            finally { _gate.Release(); }
        }
        catch (AccountBridgeHostException error) when (error.Code == "events.server_upgrade_required")
        { SetWidening(owner, generation, "serverUpgradeRequired"); throw; }
        finally { Resume(); }

        void RequireDefaultAuthority()
        {
            if (canDefault?.Invoke() == false)
                throw new AccountBridgeHostException("events.publication_changed");
        }
    }
    internal async Task<bool> StopAsync(CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) return false;
        token = work.Token;
        await _gate.WaitAsync(token);
        try { return await TryStopLocked(token); }
        finally { _gate.Release(); }
    }
    internal async Task<bool> StopForShutdownAsync(CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null || _disposed) return false;
        _shutdownOwner = _current();
        _source.Activate(null);
        return await StopAsync(work.Token).ConfigureAwait(false);
    }
    private async Task<bool> TryStopLocked(CancellationToken token)
    {
        try { await StopLocked(token); return true; }
        catch { _withdrawPending = true; State = "unconfirmed"; return false; }
    }
    private async Task StopLocked(CancellationToken token)
    {
        _source.Activate(null);
        if (_session is not null && _owner is not null && _lease is not null)
        {
            _withdrawPending = true;
            await _remote.WriteEventFeedAsync(_owner.Owner, _owner.Generation, "stop", _lease.Revision,
                _session, ++_sequence, [], token);
        }
        _session = null; _lease = null;
        _withdrawPending = false;
        State = "inactive";
    }
    internal async Task TickAsync()
        => await TickAsync(waitForGate: false).ConfigureAwait(false);

    private async Task TickAsync(bool waitForGate)
    {
        using var work = _work.Enter(default);
        if (work is null || _disposed) return;
        if (_initializeDefaults is not null && _shutdownOwner is null)
        {
            try { await _initializeDefaults(work.Token); }
            catch (OperationCanceledException) { return; }
        }
        if (waitForGate) await _gate.WaitAsync().ConfigureAwait(false);
        else if (!await _gate.WaitAsync(0).ConfigureAwait(false)) return;
        try
        {
            if (_disposed) return;
            var input = _current();
            if (_owner is not null && !Same(_owner))
            { _source.Activate(null); _session = null; _lease = null; _saved = null; _owner = null; _lastRead = default; }
            if (input is null) { State = "inactive"; return; }
            _owner = input;
            if (_withdrawPending) await StopLocked(_lifetime.Token);
            if (_shutdownOwner is not null && Same(_shutdownOwner)) { await StopLocked(_lifetime.Token); return; }
            _shutdownOwner = null;
            if (_paused != 0 || !_allowed() || !input.IdentityConfirmed)
            { await StopLocked(_lifetime.Token); return; }
            if (_saved is null || DateTimeOffset.UtcNow - _lastRead >= TimeSpan.FromSeconds(15))
            {
                var saved = await _settings.ReadEventsAsync(input.Owner, input.Generation, _lifetime.Token);
                Ensure(input);
                if (_saved?.Revision != saved.Revision) await StopLocked(_lifetime.Token);
                _saved = saved; _lastRead = DateTimeOffset.UtcNow;
            }
            var prefs = _saved.Settings;
            if (!_saved.PublicationEnabled || prefs is null) { await StopLocked(_lifetime.Token); return; }
            var mask = prefs.Room.EffectiveTypes;
            foreach (var row in prefs.Communities) mask |= row.Choice.EffectiveTypes;
            if (mask == 0) { await StopLocked(_lifetime.Token); return; }
            if (_session is null)
            {
                // A settings read can outlive installation admission. Retained
                // owner equality permits withdrawal, never a fresh feed start.
                if (!CanPublish(input)) { await StopLocked(_lifetime.Token); return; }
                var start = await _remote.WriteEventFeedAsync(input.Owner, input.Generation, "start", _saved.Revision, null, 0, [], _lifetime.Token);
                Ensure(input);
                _session = start.SessionId; _sequence = 0;
                _lease = new(input.Owner, input.Generation, _saved.Revision, mask);
                // Subscribe only AFTER the server has accepted a fresh session.
                if (CanPublish(input)) _source.Activate(_lease);
            }
            Ensure(input);
            if (!CanPublish(input)) { await StopLocked(_lifetime.Token); return; }
            await _remote.WriteEventFeedAsync(input.Owner, input.Generation, "append", _saved.Revision,
                _session, ++_sequence, _source.Take(_lease!), _lifetime.Token);
            Ensure(input);
            State = "active";
        }
        catch
        {
            _source.Activate(null);
            if (_disposed) return;
            _withdrawPending = true;
            // Keep the session only for a withdrawal attempt, never resend events.
            State = "unconfirmed";
            try { await StopLocked(_lifetime.Token); } catch { }
            _saved = null; _lastRead = default;
        }
        finally { _gate.Release(); }
    }

    private void WakeLiveEvents()
    {
        // Acquire before scheduling: queued Task.Run work is part of the original
        // exit receipt even if it has not reached TickAsync yet.
        var work = _work.Enter(default);
        if (work is null) return;
        if (_disposed) { work.Dispose(); return; }
        Interlocked.Exchange(ref _liveWakeRequested, 1);
        if (Interlocked.CompareExchange(ref _liveWakeRunning, 1, 0) == 0)
        {
            try { _ = Task.Run(async () => { using (work) await DrainLiveEventsAsync().ConfigureAwait(false); }); }
            catch { work.Dispose(); Interlocked.Exchange(ref _liveWakeRunning, 0); throw; }
        }
        else work.Dispose();
    }

    private async Task DrainLiveEventsAsync()
    {
        try
        {
            while (!_disposed && Interlocked.Exchange(ref _liveWakeRequested, 0) != 0)
                await TickAsync(waitForGate: true).ConfigureAwait(false);
        }
        catch { /* Tick retains the existing failure/withdrawal policy. */ }
        finally
        {
            Interlocked.Exchange(ref _liveWakeRunning, 0);
            if (!_disposed && Volatile.Read(ref _liveWakeRequested) != 0) WakeLiveEvents();
        }
    }
    private async Task DisposeSourceAsync()
    {
        await _gate.WaitAsync();
        try { _source.Dispose(); } finally { _gate.Release(); }
    }
}
