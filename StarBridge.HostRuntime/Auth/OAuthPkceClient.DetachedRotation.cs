namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    // The persisted stamp includes a binding to the canonical vault path.
    // Other ITokenVault implementations only expose their instance and local version.
    private readonly record struct RotationKey(ScmCredentialRetirementStamp? PersistedVersion,
        ITokenVault? Vault = null, Guid? LocalVersion = null);

    private static readonly object RotationSync = new();
    private static readonly Dictionary<RotationKey, RefreshRotation> UnsettledRotations = new();
    private static readonly Dictionary<RotationKey, int> ExpiredRotations = new();
    private static TimeSpan RotationSettlementTimeout => TokenRequestTimeout + TimeSpan.FromSeconds(1);
    private const string RotationSettlementFailure = "Credential rotation did not settle in time.";

    private sealed class RefreshRotation : IDisposable
    {
        private readonly RotationKey _key;
        private readonly TimeProvider _clock;
        private readonly TaskCompletionSource _settled = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource _settlementDeadline = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly long _startedAt;
        private readonly ITimer _deadline;
        private ITimer? _expiredCleanup;
        private bool _abandoned;
        private bool _committing;
        private bool _detached;
        private bool _finished;

        internal RefreshRotation(RotationKey key, TimeProvider clock)
        {
            _key = key;
            HadExpiredPredecessor = ExpiredRotations.ContainsKey(key);
            _clock = clock;
            _startedAt = clock.GetTimestamp();
            _deadline = clock.CreateTimer(_ => Abandon(), null, RotationSettlementTimeout,
                Timeout.InfiniteTimeSpan);
        }

        internal Task Completion => _settled.Task;
        internal Task SettlementDeadline => _settlementDeadline.Task;
        internal bool HadExpiredPredecessor { get; }
        internal ScmCredentialRetirementStamp? PersistedVersion => _key.PersistedVersion;
        internal Guid? LocalVersion => _key.LocalVersion;
        internal TimeSpan Remaining => TokenRequestTimeout - _clock.GetElapsedTime(_startedAt);
        internal bool IsAbandoned
        {
            get
            {
                lock (RotationSync) return !_committing &&
                    (_abandoned || _clock.GetElapsedTime(_startedAt) >= RotationSettlementTimeout);
            }
        }

        internal bool TryBeginCommit()
        {
            lock (RotationSync)
            {
                if (_settled.Task.IsCompleted || _abandoned ||
                    _clock.GetElapsedTime(_startedAt) >= RotationSettlementTimeout) return false;
                _committing = true;
                return true;
            }
        }

        internal required string? AccountKey { get; init; }
        internal required string InputRefreshToken { get; init; }
        internal ScmResumeCredential? Captured { get; init; }

        internal bool TryDetach()
        {
            lock (RotationSync)
            {
                if (_detached) return false;
                _detached = true;
                _committing = false;
            }
            // A cancelled caller may leave before writing, or after a fenced
            // write was rejected. Do not pin the reservation while waiting again.
            if (IsAbandoned) Abandon();
            return true;
        }

        internal void ThrowIfAbandoned()
        {
            if (IsAbandoned)
                throw new ScmRefreshTemporarilyUnavailableException(RotationSettlementFailure);
        }

        internal void BeginRejection()
        {
            lock (RotationSync)
            {
                ThrowIfAbandoned();
                if (ExpiredRotations.ContainsKey(_key))
                    throw new ScmRefreshTemporarilyUnavailableException("An earlier credential rotation is still pending.");
                // The exchange we overlapped may have changed the vault since
                // we captured it. Start over before acting on this rejection.
                if (HadExpiredPredecessor) throw new RetryRefreshCapture();
                if (!TryBeginCommit())
                    throw new ScmRefreshTemporarilyUnavailableException(RotationSettlementFailure);
            }
        }

        public void Dispose() => Finish(detachedOwner: false);

        internal void FinishDetached() => Finish(detachedOwner: true);

        private void Abandon()
        {
            lock (RotationSync)
            {
                // The exit wait ends even when an in-progress commit retains its reservation.
                _settlementDeadline.TrySetResult();
                if (_settled.Task.IsCompleted || _committing) return;
                _abandoned = true;
                // Publish the expired exchange before a replacement can reserve
                // this key. A stuck transport can defer rejection for one more window.
                ExpiredRotations[_key] = ExpiredRotations.GetValueOrDefault(_key) + 1;
                _expiredCleanup = _clock.CreateTimer(_ => RemoveExpiredRecord(), null, RotationSettlementTimeout,
                    Timeout.InfiniteTimeSpan);
                ReleaseReservation();
            }
            _deadline.Dispose();
        }

        private void Finish(bool detachedOwner)
        {
            lock (RotationSync)
            {
                if (_finished || _detached != detachedOwner) return;
                _finished = true;
                if (_abandoned) RemoveExpiredRecord();
                else ReleaseReservation();
            }
            _deadline.Dispose();
        }

        private void RemoveExpiredRecord()
        {
            lock (RotationSync)
            {
                if (_expiredCleanup is not { } timer) return;
                _expiredCleanup = null;
                var pending = ExpiredRotations[_key] - 1;
                if (pending == 0) ExpiredRotations.Remove(_key);
                else ExpiredRotations[_key] = pending;
                timer.Dispose();
            }
        }

        private void ReleaseReservation()
        {
            UnsettledRotations.Remove(_key);
            _settled.SetResult();
        }
    }

    // Unwind the caller's refresh gate before waiting or recapturing the vault.
    private sealed class RetryRefreshCapture(RefreshRotation? pending = null) : Exception
    {
        internal RefreshRotation? Pending { get; } = pending;
    }

    private Task<ScmTokenResponse> StartRefreshRotation(string correlation, string refreshToken,
        ScmResumeCredential? captured, CancellationToken transport, CancellationToken lifetime,
        out RefreshRotation rotation)
    {
        rotation = ReserveRefreshRotation(captured, refreshToken, lifetime);
        return RefreshTokenAsync(correlation, refreshToken, transport, lifetime);
    }

    private async Task<ScmTokenResponse> AwaitRefreshExchangeAsync(RefreshRotation rotation,
        Task<ScmTokenResponse> operation, CancellationToken waitCancellation = default)
    {
        await Task.WhenAny(operation, rotation.Completion).WaitAsync(waitCancellation).ConfigureAwait(false);
        if (!rotation.IsAbandoned)
        {
            var response = await operation.ConfigureAwait(false);
            // Both restore callers hold their refresh gate and proceed directly
            // to their synchronous save when handed a successful response.
            if (rotation.TryBeginCommit()) return response;
        }

        var detached = FinishDetachedRotationAsync(rotation, operation, rotation.Captured, _credentialRetirement,
            _currentSession, rotation.AccountKey, rotation.InputRefreshToken);
        ObserveDetachedRestoreIo(detached);
        throw new ScmRefreshTemporarilyUnavailableException(RotationSettlementFailure);
    }

    private RefreshRotation ReserveRefreshRotation(ScmResumeCredential? captured, string refreshToken,
        CancellationToken lifetime)
    {
        lifetime.ThrowIfCancellationRequested();
        var accountKey = captured?.AccountKey ?? tokenVault.LoadActiveAccountKey();
        var key = captured is null ? new RotationKey(null, tokenVault, CurrentCredentialVersion)
            : new RotationKey(captured.Version);
        RefreshRotation rotation;
        lock (RotationSync)
        {
            if (UnsettledRotations.TryGetValue(key, out var pending)) throw new RetryRefreshCapture(pending);
            rotation = new(key, RestoreFlightClock)
            {
                Captured = captured,
                AccountKey = accountKey,
                InputRefreshToken = refreshToken
            };
            UnsettledRotations.Add(key, rotation);
        }
        try
        {
            // The previous reservation may have settled after capture and before
            // we acquired this one. Validate before sending from that snapshot.
            if (captured is not null && tokenVault is WindowsTokenVault vault &&
                !vault.IsRetirementCurrent(captured.Version))
                throw new RetryRefreshCapture();
            return rotation;
        }
        catch
        {
            rotation.Dispose();
            throw;
        }
    }

    private async Task WaitForRefreshRotationAsync(RetryRefreshCapture retry, CancellationToken lifetime)
    {
        if (retry.Pending is not { } pending || pending.Completion.IsCompleted) return;
        bool InputIsCurrent() => pending.PersistedVersion is { } version && tokenVault is WindowsTokenVault vault
            ? vault.IsRetirementCurrent(version)
            : pending.LocalVersion == CurrentCredentialVersion;
        if (!InputIsCurrent()) return;

        // A retry after the restore stops may still see the original refresh
        // token. Give the outstanding exchange the rest of its token budget
        // to save the rotation before sending that potentially spent token.
        var remaining = pending.Remaining;
        if (remaining > TimeSpan.Zero)
        {
            try { await pending.Completion.WaitAsync(remaining, RestoreFlightClock, lifetime).ConfigureAwait(false); }
            catch (TimeoutException) { /* Recheck whether the rotation settled as the wait expired. */ }
        }

        lifetime.ThrowIfCancellationRequested();
        if (!pending.Completion.IsCompleted && InputIsCurrent() && !pending.Completion.IsCompleted)
        {
            LastSessionRestoreOutcome = ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable;
            throw new ScmRefreshTemporarilyUnavailableException("A previous credential rotation is still pending.");
        }
    }

    private async Task FinishDetachedRotationAsync(RefreshRotation rotation, Task<ScmTokenResponse> operation,
        ScmResumeCredential? captured, ScmCredentialRetirementStamp? originalVersion,
        ScmOAuthSession? previousSession, string? accountKey, string refreshToken)
    {
        if (!rotation.TryDetach()) return;
        try
        {
            await SaveDetachedRotationAsync(rotation, operation, captured, originalVersion, previousSession, accountKey,
                refreshToken).ConfigureAwait(false);
        }
        finally { rotation.FinishDetached(); }
    }

    private async Task SaveDetachedRotationAsync(RefreshRotation rotation, Task<ScmTokenResponse> operation,
        ScmResumeCredential? captured, ScmCredentialRetirementStamp? originalVersion,
        ScmOAuthSession? previousSession, string? accountKey, string refreshToken)
    {
        ScmTokenResponse response;
        // An abandoned failure (including invalid_grant) cannot retire the
        // credential or contribute to restore backoff.
        try { response = await operation.ConfigureAwait(false); }
        catch (Exception) { return; }
        await _refreshGate.WaitAsync().ConfigureAwait(false);
        try
        {
            bool OwnsInput() => _credentialRetirement == originalVersion &&
                (previousSession is null ? _currentSession is null :
                    _currentSession is { } current && SameCredential(current, previousSession) &&
                    current.AccessToken == previousSession.AccessToken);

            if (tokenVault is WindowsTokenVault windows)
            {
                // The storage fence compares protected selection and credential
                // bytes, including a same-account login with the same token.
                lock (_installedLineageGate)
                {
                    if (captured is null) return;
                    // An expired response can still save under the input version fence.
                    rotation.TryBeginCommit();
                    if (windows.RotateResumeCredential(captured, response.RefreshToken, OwnsInput) is not { } version)
                        return;
                    _credentialRetirement = version;
                    if (_firstUseResumeCredential?.Version == captured.Version)
                        _firstUseResumeCredential = captured with { RefreshToken = response.RefreshToken, Version = version };
                }
            }
            else if (accountKey is not null && OwnsInput() && rotation.LocalVersion == CurrentCredentialVersion &&
                tokenVault.LoadActiveAccountKey() == accountKey &&
                tokenVault.LoadRefreshToken(accountKey) == refreshToken)
            {
                rotation.TryBeginCommit();
                tokenVault.SaveRefreshToken(accountKey, response.RefreshToken);
            }
        }
        catch (Exception error) when (OfflineDisplayStorageFailure(error) || CredentialStorageFailure(error))
        {
            ScmAuthDiagnostics.Write("session-restore", "detached-rotation", "vault-unavailable");
        }
        finally { _refreshGate.Release(); }
    }
}
