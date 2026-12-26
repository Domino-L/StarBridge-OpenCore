namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private readonly object _restoreFlightSync = new();
    private Task<ScmOAuthSession?>? _restoreFlight;
    private RestoreFlight? _activeRestore;
    internal TimeSpan RestoreFlightLifetime { get; init; } = TimeSpan.FromMinutes(2);
    internal TimeProvider RestoreFlightClock { get; init; } = TimeProvider.System;
    internal Action<Task>? RestoreIoDetached { get; init; }
    private ScmOAuthSession? _rejectedSession;
    private Guid? _notifiedCredentialVersion;
    private volatile bool _sessionWasInstalled;

    internal Task? PendingRestoreFlight
    {
        get { lock (_restoreFlightSync) return _restoreFlight; }
    }

    /// <summary>
    /// Opaque, process-local version of the latest committed credential. Rotation
    /// changes it; metadata updates do not. Null means no installed credential.
    /// Compare with ScmOAuthSession.CredentialVersion, never with account generation.
    /// It contains no token, token hash, account identifier or persistent data.
    /// </summary>
    public Guid? CurrentCredentialVersion =>
        Volatile.Read(ref _retainedRefresh)?.CredentialVersion ??
        Volatile.Read(ref _currentSession)?.CredentialVersion;

    private async Task<ScmOAuthSession?> RestoreSessionAsync(
        CancellationToken token, ScmOAuthSession? rejectedSession, Action<ScmRestoreDisplayRead>? observeDisplay = null)
    {
        token.ThrowIfCancellationRequested();
        Task<ScmOAuthSession?> flight;
        lock (_restoreFlightSync)
        {
            // The flight owns its deadline and transport; no waiter owns its
            // cancellation. A completed failure permits a later independent retry.
            if (_restoreFlight is { IsCompleted: false } pending) flight = pending;
            else
            {
                // Only the initiating waiter may publish this flight's display.
                var owner = _activeRestore = new(RestoreFlightLifetime, RestoreFlightClock);
                flight = _restoreFlight = RunRestoreFlightAsync(owner, rejectedSession, token, observeDisplay);
                // All waiters may leave. Observe a later failure without changing
                // the task result delivered to any remaining/new waiter.
                _ = flight.ContinueWith(completed => { _ = completed.Exception; }, CancellationToken.None,
                    TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
                    TaskScheduler.Default);
            }
        }
        ScmOAuthSession? restored;
        try { restored = await flight.WaitAsync(token).ConfigureAwait(false); }
        catch (ScmRefreshTemporarilyUnavailableException) when (token.IsCancellationRequested)
        {
            // A completed flight can win WaitAsync's race with this waiter's cancellation.
            token.ThrowIfCancellationRequested();
            throw;
        }
        token.ThrowIfCancellationRequested();
        if (rejectedSession is not null && restored is not null && !SameOwner(restored, rejectedSession))
            throw new ScmRefreshTemporarilyUnavailableException("Account changed during session recovery.");
        return restored;
    }

    private Task EnterSignInCommitAsync(CancellationToken token)
    {
        lock (_restoreFlightSync)
        {
            token.ThrowIfCancellationRequested();
            _activeRestore?.Stop(superseded: true);
            // Queue login before another restore can register a flight.
            return _refreshGate.WaitAsync(token);
        }
    }

    private async Task<ScmOAuthSession?> RunRestoreFlightAsync(RestoreFlight flight, ScmOAuthSession? rejected,
        CancellationToken displayOwnerCancellation, Action<ScmRestoreDisplayRead>? observeDisplay)
    {
        // Register the flight before starting synchronous vault and display
        // work. Sign-in only needs the registry lock to signal and queue.
        await Task.CompletedTask.ConfigureAwait(ConfigureAwaitOptions.ForceYielding);
        try
        {
            await WaitForRouteAsync(flight.Token).ConfigureAwait(false);
            while (true)
            {
                try
                {
                    return await RestoreSessionCoreAsync(flight, rejected, displayOwnerCancellation, observeDisplay).ConfigureAwait(false);
                }
                catch (RetryRefreshCapture retry)
                {
                    await WaitForRefreshRotationAsync(retry, flight.Token).ConfigureAwait(false);
                }
            }
        }
        catch (OperationCanceledException) when (flight.Token.IsCancellationRequested)
        {
            LastSessionRestoreOutcome = ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable;
            throw new ScmRefreshTemporarilyUnavailableException(flight.Superseded
                ? "Session recovery was superseded by sign-in." : "Session recovery timed out.");
        }
        finally
        {
            lock (_restoreFlightSync)
            {
                if (ReferenceEquals(_activeRestore, flight)) _activeRestore = null;
            }
            flight.Dispose();
        }
    }

    private sealed class RestoreFlight : IDisposable
    {
        private readonly object _sync = new();
        private readonly CancellationTokenSource _lifetime = new();
        private readonly CancellationTokenSource _transport = new();
        private readonly ITimer _deadline;
        private Task? _cancellation;
        private bool _disposed;
        internal CancellationToken Token { get; }
        internal CancellationToken TransportToken { get; }
        internal bool Superseded { get; private set; }

        internal RestoreFlight(TimeSpan lifetime, TimeProvider clock)
        {
            Token = _lifetime.Token;
            TransportToken = _transport.Token;
            _deadline = clock.CreateTimer(_ => Stop(superseded: false), null, lifetime, Timeout.InfiniteTimeSpan);
        }

        internal void Stop(bool superseded)
        {
            lock (_sync)
            {
                if (_disposed || _cancellation is not null) return;
                Superseded = superseded;
                // Gate and I/O waits have their own signal so a transport
                // cancellation callback cannot delay their release.
                _cancellation = Task.WhenAll(_lifetime.CancelAsync(), _transport.CancelAsync());
            }
        }

        public void Dispose()
        {
            _deadline.Dispose();
            lock (_sync)
            {
                _disposed = true;
                if (_cancellation is null) DisposeSources();
                else _ = DisposeAfterCancellationAsync(_cancellation);
            }
        }

        private async Task DisposeAfterCancellationAsync(Task cancellation)
        {
            try { await cancellation.ConfigureAwait(false); }
            catch (Exception) { /* A transport callback cannot change the flight outcome. */ }
            finally { DisposeSources(); }
        }

        private void DisposeSources()
        {
            _lifetime.Dispose();
            _transport.Dispose();
        }
    }

    private void ObserveDetachedRestoreIo(Task operation)
    {
        _ = operation.ContinueWith(completed => { _ = completed.Exception; }, CancellationToken.None,
            TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);
        RestoreIoDetached?.Invoke(operation);
    }

    private static bool SameOwner(ScmOAuthSession first, ScmOAuthSession second) =>
        first.AuthorityId == second.AuthorityId && first.Subject == second.Subject;

    private static bool SameCredential(ScmOAuthSession first, ScmOAuthSession second) =>
        SameOwner(first, second) && first.CredentialVersion == second.CredentialVersion;

    private async Task AdoptInitialResourceSessionAsync(ScmOAuthSession session, CancellationToken token)
    {
        // Existing hosts may supply an already authenticated session. Adopt it
        // once, without storage writes; a retired lifecycle can never be revived
        // by a late caller handing the old session back.
        if (_currentSession is not null || _sessionWasInstalled) return;
        await _refreshGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            if (_currentSession is null && !_sessionWasInstalled)
            {
                _currentSession = session;
                _sessionWasInstalled = true;
            }
        }
        finally { _refreshGate.Release(); }
    }

    // Successful resource reads can finish after rotation or logout. They may
    // update metadata, but must never install their old credential again.
    private ScmOAuthSession PublishResourceSession(ScmOAuthSession updated)
    {
        while (true)
        {
            var current = Volatile.Read(ref _currentSession);
            if (current is null) return updated; // A caller-owned/preloaded projection only.
            if (!SameOwner(current, updated))
                throw new ScmRefreshTemporarilyUnavailableException("Account changed during resource read.");
            if (!SameCredential(current, updated) || current.ExpiresAt == DateTimeOffset.MinValue)
                return current;
            if (ReferenceEquals(Interlocked.CompareExchange(ref _currentSession, updated, current), current))
                return updated;
        }
    }

    private async Task<ScmOAuthSession> ReuseSupersedingSessionAsync(
        ScmOAuthSession rejected, CancellationToken token)
    {
        await _refreshGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            var current = _currentSession;
            if (current is not null && SameOwner(current, rejected) && !SameCredential(current, rejected) &&
                _retainedRefresh is null && current.ExpiresAt > SessionNow)
                return current;
            throw new ScmRefreshTemporarilyUnavailableException("Session recovery is temporarily unavailable.");
        }
        finally { _refreshGate.Release(); }
    }

    private async Task<bool> ExpireRejectedResourceSessionAsync(ScmOAuthSession rejected)
    {
        await _refreshGate.WaitAsync(CancellationToken.None).ConfigureAwait(false);
        try
        {
            if (_currentSession is not { } current || !SameCredential(current, rejected) ||
                _retainedRefresh is not null) return false;
            // Resource 401 proves only that this access token is unusable. Keep
            // the refresh credential and version, without a sign-out notification.
            _currentSession = current with { ExpiresAt = DateTimeOffset.MinValue };
            _sessionWasInstalled = true;
            return true;
        }
        finally { _refreshGate.Release(); }
    }

    private async Task<(bool Retired, bool Notify)> ObserveAuthoritativeCredentialRejectionAsync(ScmOAuthSession rejected)
    {
        await _refreshGate.WaitAsync(CancellationToken.None).ConfigureAwait(false);
        try
        {
            // Only the guarded refresh/identity/device rejection path may have
            // cleared storage. Resource failures themselves never retire it.
            if (_currentSession is not null || _retainedRefresh is not null ||
                _rejectedSession is not { } actual || !SameCredential(actual, rejected)) return (false, false);
            var notify = _notifiedCredentialVersion != rejected.CredentialVersion;
            _notifiedCredentialVersion = rejected.CredentialVersion;
            return (true, notify);
        }
        finally { _refreshGate.Release(); }
    }
}

/// <summary>A token refresh/credential recovery failed temporarily, never proof of
/// user rejection. StatusCode is deliberately null; endpoint status cannot be
/// classified as a resource 401. Callers may use existing retry/backoff policy.</summary>
public sealed class ScmRefreshTemporarilyUnavailableException(string message, Exception? inner = null)
    : HttpRequestException(message, inner);
