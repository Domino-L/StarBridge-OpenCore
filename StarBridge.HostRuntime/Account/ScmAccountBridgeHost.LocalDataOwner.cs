using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed record LocalOwnerBinding(BridgeAccountContext Authentication, long Generation, BridgeAccountContext Storage, long CheckedAt);
    private LocalOwnerBinding? _localOwnerBinding;
    private BridgeAccountContext? _previousLocalOwnerAuthentication;
    private LocalOwnerBinding? _localOwnerTransportFailure;
    private readonly object _localOwnerGate = new();
    private long _localOwnerReadSequence;
    private long? _localOwnerOkAt;
    internal TimeProvider LocalDataOwnerClock { get; init; } = TimeProvider.System;

    /// <summary>Owner aliases written after a verified migration (account plan item 8).
    /// Null keeps the pre-0.7.3 behaviour: ownership needs a fresh relay confirmation.</summary>
    internal LocalOwnerAliasStore? LocalOwnerAliases { get; init; }
    private bool LocalOwnerFresh(LocalOwnerBinding binding, TimeSpan maximumAge)
    {
        var elapsed = LocalDataOwnerClock.GetElapsedTime(binding.CheckedAt);
        return elapsed >= TimeSpan.Zero && elapsed < maximumAge;
    }

    private void ObserveLocalDataOwnerFailure(BridgeAccountContext context, long generation, long sequence,
        Auth.ScmOAuthSession session)
    {
        lock (_localOwnerGate)
        {
            if (!_disposed && generation == Generation && context == CurrentContext &&
                sequence == _localOwnerReadSequence && ReferenceEquals(_session, session) &&
                _localOwnerBinding is { } binding && binding.Authentication == context && binding.Generation == generation)
                Volatile.Write(ref _localOwnerTransportFailure, binding);
        }
    }

    // A mutation fences off both earlier reads and reads started during its IO.
    private long InvalidateLocalDataOwnerReads()
    {
        lock (_localOwnerGate)
        {
            _localOwnerRead = null;
            ++_ownerEnsureEpoch;
            // Async cancel: no callback runs inline under the owner gate.
            if (_ownerEnsure is { } stale) _ = stale.Lifetime.CancelAsync();
            return ++_localOwnerReadSequence;
        }
    }

    // Authentication stays SCM; only verified business file ownership is reused.
    public BridgeAccountContext ResolveLocalDataOwner(BridgeAccountContext authentication)
    {
        if (_disposed || authentication != CurrentContext || _reauthorizationRequired)
            throw new Privacy.LocalPrivacyException("privacy_local.account_changed");
        if (_credentialTemporarilyUnavailable || _legacyRestoreUnavailable)
            throw new Privacy.LocalPrivacyOwnerUnavailableException();
        if (_session is null || _compatibilityReader is null)
            return ResolveTransitionOwner(authentication,
                Volatile.Read(ref _localOwnerBinding)?.Authentication == authentication ||
                Volatile.Read(ref _previousLocalOwnerAuthentication) == authentication,
                TryLocalOwnerAlias(authentication, out _));
        var binding = Volatile.Read(ref _localOwnerBinding);
        if (TryLocalOwnerAlias(authentication, out var aliased))
        {
            // After migration the owner is a local fact: no per-minute relay check.
            // A live answer naming a different legacy owner is never silently ignored.
            if (AliasConflicts(binding, authentication, aliased))
            {
                Support.IdentityGateJournal.Changed("owner-resolve", "code=alias-conflict");
                throw new Privacy.LocalPrivacyOwnerUnavailableException();
            }
            return aliased;
        }
        if (binding is null || binding.Authentication != authentication || binding.Generation != Generation ||
            !LocalOwnerFresh(binding, ReferenceEquals(binding, Volatile.Read(ref _localOwnerTransportFailure))
                ? TimeSpan.FromMinutes(30) : TimeSpan.FromMinutes(3)))
        {
            Support.IdentityGateJournal.Changed("owner-resolve", binding is null ? "code=no-binding" :
                binding.Authentication != authentication ? "code=other-authentication" :
                binding.Generation != Generation ? "code=other-generation" : "code=stale");
            throw new Privacy.LocalPrivacyOwnerUnavailableException();
        }
        return binding.Storage;
    }

    internal static BridgeAccountContext ResolveTransitionOwner(BridgeAccountContext authentication,
        bool hasBinding, bool hasAlias)
    {
        if (hasBinding || hasAlias) throw new Privacy.LocalPrivacyOwnerUnavailableException();
        return authentication;
    }

    // Playtime may retain this owner in memory, but cannot commit using a
    // transport grace binding. A fresh business answer re-enables its lease.
    internal BridgeAccountContext ResolveGameplayDataOwner(BridgeAccountContext authentication)
    {
        var owner = ResolveLocalDataOwner(authentication);
        var binding = Volatile.Read(ref _localOwnerBinding);
        if (binding is not null && binding.Authentication == authentication &&
            binding.Generation == Generation &&
            ReferenceEquals(binding, Volatile.Read(ref _localOwnerTransportFailure)))
            throw new Privacy.LocalPrivacyOwnerUnavailableException();
        return owner;
    }

    internal DateTimeOffset GameplayOwnerConfirmedAt(BridgeAccountContext authentication)
    {
        var binding = Volatile.Read(ref _localOwnerBinding);
        return binding is not null && binding.Authentication == authentication && binding.Generation == Generation &&
            !TryLocalOwnerAlias(authentication, out _)
            ? LocalDataOwnerClock.GetUtcNow() - LocalDataOwnerClock.GetElapsedTime(binding.CheckedAt)
            : LocalDataOwnerClock.GetUtcNow();
    }

    private bool ObserveLocalDataOwner(BridgeAccountContext context, long generation, long sequence,
        AccountBridgeCompatibilityProjection? result, Auth.ScmOAuthSession session)
    {
        BridgeAccountContext? storage = result?.IdentityState switch {
            "unlinked" => context,
            "linked" when result.LegacyFeaturesAvailable && result.RelayState == "ready" &&
                !string.IsNullOrWhiteSpace(result.LegacyAccountId) && _legacyPasswordLogin is not null =>
                new(_environment, _legacyPasswordLogin.AuthorityId, result.LegacyAccountId),
            // SCM's link and the relay's migration answer name the same legacy ID:
            // the same owner the "ready" branch above uses, byte for byte.
            "linked" when result.RelayState == "migrated" &&
                !string.IsNullOrWhiteSpace(result.LegacyAccountId) && _legacyPasswordLogin is not null =>
                new(_environment, _legacyPasswordLogin.AuthorityId, result.LegacyAccountId),
            _ => null
        };
        if (storage is null)
            Support.IdentityGateJournal.Changed("owner-observe",
                $"code=compat-not-ready identity={SafeIdentity(result?.IdentityState)} relay={SafeRelay(result?.RelayState)}");
        lock (_localOwnerGate)
        {
            if (_disposed || generation != Generation || context != CurrentContext || !ReferenceEquals(_session, session))
            {
                // Which fact moved during the read; names only, no values.
                var cause = _disposed ? "disposed" : generation != Generation ? "generation" :
                    context != CurrentContext ? "context" : "session";
                Support.IdentityGateJournal.Event("owner-observe", $"code=stale cause={cause}");
                return false;
            }
            if (sequence != _localOwnerReadSequence)
            {
                Support.IdentityGateJournal.Event("owner-observe", "code=superseded-write");
                return false;
            }
            // Only a current observation records an alias; the write is one small file.
            // On a conflict the live owner is still bound, so ResolveLocalDataOwner
            // sees two different owners and pauses instead of choosing one.
            if (storage is not null && result?.RelayState == "migrated") RecordLocalOwnerAlias(context, storage);
            if (storage is not null) Volatile.Write(ref _previousLocalOwnerAuthentication, context);
            if (storage is not null) _ownerEnsureExhausted = null;
            var recovered = _localOwnerBinding is null ||
                ReferenceEquals(_localOwnerBinding, Volatile.Read(ref _localOwnerTransportFailure));
            Volatile.Write(ref _localOwnerBinding, storage is null ? null : new(context, generation, storage, LocalDataOwnerClock.GetTimestamp()));
            if (storage is not null && (recovered || _localOwnerOkAt is null ||
                LocalDataOwnerClock.GetElapsedTime(_localOwnerOkAt.Value) >= TimeSpan.FromMinutes(10)))
            {
                _localOwnerOkAt = LocalDataOwnerClock.GetTimestamp();
                Support.IdentityGateJournal.Event("owner-observe", "code=ok");
            }
            return true;
        }
    }

    private bool AliasConflicts(LocalOwnerBinding? binding, BridgeAccountContext authentication, BridgeAccountContext aliased) =>
        binding is not null && binding.Authentication == authentication && binding.Generation == Generation &&
        binding.Storage != authentication && binding.Storage != aliased;

    /// <summary>
    /// For the migration result page (account plan item 9): "none", "written" or
    /// "conflict" for this SCM identity. No account ID leaves this method.
    /// "conflict" is exactly the case ResolveLocalDataOwner pauses on.
    /// </summary>
    internal string LocalDataOwnerAliasState(BridgeAccountContext authentication)
    {
        if (!TryLocalOwnerAlias(authentication, out var aliased)) return "none";
        return AliasConflicts(Volatile.Read(ref _localOwnerBinding), authentication, aliased) ? "conflict" : "written";
    }

    private bool TryLocalOwnerAlias(BridgeAccountContext authentication, out BridgeAccountContext target)
    {
        target = null!;
        return LocalOwnerAliases is { } aliases && aliases.TryGet(authentication, out target);
    }

    // False only when an alias for this SCM identity already names another owner.
    // A failed write keeps the verified binding; the next background round retries.
    private bool RecordLocalOwnerAlias(BridgeAccountContext authentication, BridgeAccountContext storage)
    {
        if (LocalOwnerAliases is not { } aliases) return true;
        var result = aliases.Record(authentication, storage);
        if (result is LocalOwnerAliasStore.RecordResult.Conflict)
        {
            Support.IdentityGateJournal.Changed("owner-observe", "code=alias-conflict");
            return false;
        }
        if (result is LocalOwnerAliasStore.RecordResult.Full or LocalOwnerAliasStore.RecordResult.Failed)
            Support.IdentityGateJournal.Event("owner-observe", $"code=alias-{result.ToString().ToLowerInvariant()}");
        return true;
    }

    private static string SafeIdentity(string? value) => value is "linked" or "unlinked" ? value : "unavailable";
    private static string SafeRelay(string? value) => value is "ready" or "migrated" or "notApplicable" or "notEstablished" or "unavailable" or "accountMismatch" or "authorizationRequired" ? value : "unavailable";

    // One shared read per session/generation/epoch. It runs on its own lifetime,
    // never on the first caller's token: callers wait with their own tokens and
    // the read is cancelled only when the last waiter leaves or the epoch moves.
    private sealed class OwnerEnsure(Auth.ScmOAuthSession session, long generation,
        BridgeAccountContext context, long epoch, bool retryFailures)
    {
        internal Auth.ScmOAuthSession Session { get; } = session;
        internal long Generation { get; } = generation;
        internal BridgeAccountContext Context { get; } = context;
        internal long Epoch { get; } = epoch;
        internal TaskCompletionSource<bool> Completion { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal CancellationTokenSource Lifetime { get; } = new();
        internal int Waiters; // Guarded by _localOwnerGate.
        internal volatile bool RetryFailures = retryFailures;
    }
    private OwnerEnsure? _ownerEnsure;
    private OwnerEnsure? _ownerEnsureExhausted;
    private long _ownerEnsureEpoch;

    // Demand reads may repair an installed admission even while its storage
    // binding is unavailable. Authentication-only candidates remain fenced.
    // Requests never wait out the backoff: a usable owner (or alias) costs no
    // read, a missing one waits at most DemandWait, and an exhausted burst is
    // not reopened by the 3 s gameLog poll until DemandCooldown has passed.
    internal async Task EnsureRequestedLocalDataOwnerAsync(CancellationToken token)
    {
        if (_businessStartupDeferred && _firstUseBusinessAdmission?.CanRenewLocalDataOwner != true) return;
        if (CurrentContext is not { } context || LocalOwnerUsable(context)) return;
        lock (_localOwnerGate)
        {
            if (_ownerEnsureExhausted is { } exhausted && OwnerEnsureCurrent(exhausted) &&
                LocalDataOwnerClock.GetElapsedTime(_ownerEnsureExhaustedAt) < DemandCooldown) return;
        }
        try { await EnsureLocalDataOwnerAsync(token).WaitAsync(DemandWait, LocalDataOwnerClock, token).ConfigureAwait(false); }
        catch (TimeoutException) { }
    }

    private static readonly TimeSpan DemandWait = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan DemandCooldown = TimeSpan.FromMinutes(1);
    private long _ownerEnsureExhaustedAt;

    // Same acceptance as ResolveLocalDataOwner; renewal stays with the participation loop.
    private bool LocalOwnerUsable(BridgeAccountContext context)
    {
        if (_credentialTemporarilyUnavailable || _legacyRestoreUnavailable) return false;
        if (TryLocalOwnerAlias(context, out _)) return true;
        var binding = Volatile.Read(ref _localOwnerBinding);
        return binding is not null && binding.Authentication == context && binding.Generation == Generation &&
            LocalOwnerFresh(binding, ReferenceEquals(binding, Volatile.Read(ref _localOwnerTransportFailure))
                ? TimeSpan.FromMinutes(30) : TimeSpan.FromMinutes(3));
    }

    // paced: the participation loop's own backoff decides when to read, so an
    // exhausted demand burst does not stop it (STUCK-PATHS-0742 #2).
    private Task<bool> EnsureLocalDataOwnerAsync(CancellationToken token, bool force = false, bool retryFailures = true,
        bool paced = false)
    {
        if (_session is not { } session || _compatibilityReader is null || CurrentContext is not { } context)
        {
            Support.IdentityGateJournal.Changed("owner-ensure", "code=no-session-or-reader");
            return Task.FromResult(false);
        }
        var binding = Volatile.Read(ref _localOwnerBinding);
        if (!force && binding is not null && binding.Authentication == context && binding.Generation == Generation &&
            LocalOwnerFresh(binding, TimeSpan.FromMinutes(1))) return Task.FromResult(true);
        OwnerEnsure flight;
        lock (_localOwnerGate)
        {
            // Existing background renewal must not turn an exhausted foreground
            // burst into permanent polling. Only a new demand reopens it.
            if (!retryFailures && !paced && _ownerEnsureExhausted is { } exhausted && OwnerEnsureCurrent(exhausted))
                return Task.FromResult(false);
            // A cancelled flight may still be exiting; never join it.
            if (_ownerEnsure is { } pending && !pending.Lifetime.IsCancellationRequested && pending.Generation == Generation &&
                pending.Context == context && pending.Epoch == _ownerEnsureEpoch && ReferenceEquals(pending.Session, session))
            {
                // A demand joining a background single read upgrades it to the retry burst.
                if (retryFailures) pending.RetryFailures = true;
                pending.Waiters++;
                return WaitOwnerEnsureAsync(pending, token);
            }
            flight = new(session, Generation, context, _ownerEnsureEpoch, retryFailures);
            if (retryFailures) _ownerEnsureExhausted = null;
            flight.Waiters = 1;
            _ownerEnsure = flight;
        }
        _ = CompleteOwnerEnsureAsync(flight);
        return WaitOwnerEnsureAsync(flight, token);
    }

    private async Task<bool> WaitOwnerEnsureAsync(OwnerEnsure flight, CancellationToken token)
    {
        try { return await flight.Completion.Task.WaitAsync(token).ConfigureAwait(false); }
        finally
        {
            bool abandoned;
            lock (_localOwnerGate)
            {
                abandoned = --flight.Waiters == 0 && !flight.Completion.Task.IsCompleted;
                // Detach at once so a request arriving while this read exits starts its own.
                if (abandoned && ReferenceEquals(_ownerEnsure, flight)) _ownerEnsure = null;
            }
            if (abandoned)
            {
                // Outside the owner gate. The last waiter out also waits for the
                // physical read to exit: a handoff still holds the mutation gate,
                // and sign-out must not clear credentials under a running read.
                flight.Lifetime.Cancel();
                try { await flight.Completion.Task.ConfigureAwait(false); }
                catch { /* This waiter already reports its own cancellation. */ }
            }
        }
    }

    private bool OwnerEnsureCurrent(OwnerEnsure flight) => !_disposed && !_localModeSessionLoopsStopped &&
        !_reauthorizationRequired && !_credentialTemporarilyUnavailable && flight.Generation == Generation &&
        flight.Context == CurrentContext && flight.Epoch == Volatile.Read(ref _ownerEnsureEpoch) && ReferenceEquals(flight.Session, _session);

    private async Task CompleteOwnerEnsureAsync(OwnerEnsure flight)
    {
        var token = flight.Lifetime.Token;
        Exception? failure = null;
        var observed = false;
        try
        {
            var delays = new[] { TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(15) };
            for (var retry = 0; OwnerEnsureCurrent(flight); retry++)
            {
                token.ThrowIfCancellationRequested();
                try
                {
                    await GetCompatibilityStateAsync(flight.Context, token).ConfigureAwait(false);
                    observed = true;
                    break; // Every explicit answer, including denial, ends this burst.
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
                catch (Exception error)
                {
                    // Stable error code and retry flag only; never the message text.
                    Support.IdentityGateJournal.Event("owner-ensure",
                        $"code=compat-unavailable exception={Support.IdentityGateJournal.Type(error)}" +
                        (error is AccountBridgeHostException host ? $" error={host.Code} retryable={host.Retryable}" : "") +
                        $" current={OwnerEnsureCurrent(flight)}");
                    // Expired or refused authorization needs the user; retrying cannot help.
                    var retryable = error is AccountBridgeHostException { Retryable: true } hostError
                        ? hostError.Code is not ("account.authorization_expired" or AccountBridgeStableErrors.LoginCancelled)
                        : error is HttpRequestException { StatusCode: null } or IOException or TimeoutException ||
                          error is HttpRequestException { StatusCode: { } status } && (int)status is 407 or 502 or 503 or 504;
                    if (!flight.RetryFailures || !retryable || retry == delays.Length || !OwnerEnsureCurrent(flight)) break;
                    Support.IdentityGateJournal.Event("owner-ensure", $"retry={retry + 1}");
                    await Task.Delay(delays[retry], LocalDataOwnerClock, token).ConfigureAwait(false);
                }
            }
        }
        catch (Exception error) { failure = error; }
        finally
        {
            // No repeating timer or detached retry survives the finite burst.
            // A later demand starts another ensure; concurrent demands share it.
            lock (_localOwnerGate)
            {
                if (ReferenceEquals(_ownerEnsure, flight)) _ownerEnsure = null;
                // Any demand burst that ends without an answer cools down, retryable
                // or not, so the 3 s gameLog poll cannot hammer a failing relay.
                if (flight.RetryFailures && !observed && failure is null && OwnerEnsureCurrent(flight))
                {
                    _ownerEnsureExhausted = flight;
                    _ownerEnsureExhaustedAt = LocalDataOwnerClock.GetTimestamp();
                }
                if (failure is OperationCanceledException) flight.Completion.TrySetCanceled();
                else if (failure is not null) flight.Completion.TrySetException(failure);
                else flight.Completion.TrySetResult(observed);
            }
        }
    }
}
