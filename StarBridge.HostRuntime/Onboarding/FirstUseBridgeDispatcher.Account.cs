using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Onboarding;

public sealed partial class FirstUseBridgeDispatcher
{
    private readonly SemaphoreSlim _directSignIn = new(1, 1);
    private CancellationTokenSource? _directSignInCancellation;

    internal bool HandlesLocalAccount(string name) =>
        name == AccountBridgeRequestNames.Logout ? _mode.CanTransitionOnlineAccount(_native) :
        (name is AccountBridgeRequestNames.GetCurrent or AccountBridgeRequestNames.Login or AccountBridgeRequestNames.CancelLogin) &&
        (_mode.LocalMode().Active || _mode.HasColdOnlinePending || _mode.HasColdSignOutPending ||
            Volatile.Read(ref _directSignInCancellation) is not null);

    internal async ValueTask<BridgeDispatchBatch> DispatchLocalAccountAsync(BridgeEnvelope request, CancellationToken token)
    {
        BridgeDispatchBatch Response(object payload) => new(
            BridgeEnvelope.Response(request, payload, preserveRequestAccountContext: false), []);
        BridgeDispatchBatch Failure(string code) => new(BridgeEnvelope.ErrorResponse(request,
            new(code, "The account operation could not be completed.", true)), []);
        using var work = _work.Enter(token);
        if (work is null) return Failure("firstUse.context_changed");
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (_closed || request.SessionGeneration != _mode.ControlGeneration)
                return Failure("firstUse.context_changed");
            var logout = request.Name == AccountBridgeRequestNames.Logout;
            if (request.MessageType != BridgeMessageTypes.Request ||
                request.Name is not (AccountBridgeRequestNames.GetCurrent or AccountBridgeRequestNames.Login or
                    AccountBridgeRequestNames.CancelLogin or AccountBridgeRequestNames.Logout) ||
                !logout && request.AccountContext is not null ||
                request.Payload.ValueKind != JsonValueKind.Object ||
                request.Payload.EnumerateObject().Any(p => p.Name != "schemaVersion" &&
                    (request.Name != AccountBridgeRequestNames.GetCurrent || p.Name is not ("restoreDisplayProgress" or "acceptsRestoring") ||
                        p.Value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))) ||
                request.Payload.EnumerateObject().Select(p => p.Name).Distinct(StringComparer.Ordinal).Count() != request.Payload.EnumerateObject().Count() ||
                !request.Payload.TryGetProperty("schemaVersion", out var schema) ||
                schema.ValueKind != JsonValueKind.Number || !schema.TryGetInt32(out var version) || version != 1)
                return Failure("firstUse.invalid_request");
            if (logout)
            {
                if (request.AccountContext is null ||
                    request.AccountContext != _native.Read(owner => owner.NativeNotificationOwner.Context, null))
                    return Failure("firstUse.context_changed");
                var local = await _mode.SignOutAsync(_mode.Current.Revision, Op(), _native, work.Token).ConfigureAwait(false);
                return local.State == "local"
                    ? Response(new { schemaVersion = 1, state = "signedOut", controlGeneration = _mode.ControlGeneration })
                    : Failure("account.logout_incomplete");
            }
            if (request.Name == AccountBridgeRequestNames.GetCurrent)
                return Response(new { schemaVersion = 1, state = "signedOut" });
            if (request.Name == AccountBridgeRequestNames.CancelLogin)
            {
                try { Volatile.Read(ref _directSignInCancellation)?.Cancel(); }
                catch (ObjectDisposedException) { }
                return Response(new { schemaVersion = 1, cancelled = true });
            }
            if (!await _directSignIn.WaitAsync(0, work.Token).ConfigureAwait(false))
                return Failure("firstUse.operation_in_progress");
            using var attempt = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
            Volatile.Write(ref _directSignInCancellation, attempt);
            try
            {
                await SignInAndInstallAsync(attempt.Token).ConfigureAwait(false);
                return Response(new { schemaVersion = 1, controlGeneration = _mode.ControlGeneration });
            }
            finally
            {
                Volatile.Write(ref _directSignInCancellation, null);
                _directSignIn.Release();
            }
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (LocalFirstUseException error) { return Failure(error.Code); }
        catch (BridgeProtocolException) { return Failure("firstUse.invalid_request"); }
        catch { return Failure(request.Name == AccountBridgeRequestNames.Logout ? "account.logout_incomplete" : "firstUse.installation_failed"); }
    }

    // True when this call confirmed the identity, false when it already was.
    internal static bool ConfirmSignInEvidence(LocalLogEvidenceOwner owner, string source, CancellationToken token)
    {
        var evidence = owner.Refresh(source, token);
        if (evidence.State is "changed" or "incomplete")
            evidence = owner.Refresh(source, token);
        if (evidence.IdentityConfirmed) return false;
        if (evidence.State != "candidate" || evidence.EvidenceKey is not { } key)
            throw new LocalFirstUseException(owner.BlockReason(source, evidence.State));
        owner.Confirm(source, key);
        return true;
    }

    // Confirming the log identity alone leaves the statistics setting pending, so the
    // sign-in finishes it like the log step does, also for one an earlier attempt left
    // behind. Listening the user stopped stays stopped, also when the identity was
    // confirmed again just now. A failure keeps the notice and its explicit retry,
    // and never fails the sign-in.
    private async Task FinishPendingLogSetupAsync(bool identityConfirmedNow, CancellationToken token)
    {
        try
        {
            var local = _local.Read();
            if (local.SelectedSourceKey is null ||
                !identityConfirmedNow && !local.LogSetupPending && local.DeferredStatisticsAllowed is null) return;
            FinishLogSetup(local, await Capture(token).ConfigureAwait(false), token, keepStopped: true);
        }
        catch (Exception error) when (error is LocalFirstUseException or IOException or
            UnauthorizedAccessException or InvalidOperationException) { }
    }

    private async Task SignInAndInstallAsync(CancellationToken token)
    {
        if (_mode.HasColdOnlinePending)
        {
            var recovered = await _mode.RecoverColdOnlineAsync(_mode.Current.Revision, Op(), token).ConfigureAwait(false);
            if (recovered.State is not ("local" or "offline"))
                throw new LocalFirstUseException("firstUse.recovery_required");
        }
        if (_mode.HasColdSignOutPending)
        {
            var finished = await _mode.RecoverColdSignOutAsync(_mode.Current.Revision, Op(), token).ConfigureAwait(false);
            if (finished.State != "local") throw new LocalFirstUseException("firstUse.recovery_required");
        }
        if (!_mode.LocalMode().Active) throw new LocalFirstUseException("firstUse.context_changed");
        var current = _mode.Current;
        var pending = current.State switch
        {
            "local" => _mode.RequestOnline(current.Revision, Op()),
            "offline" => _mode.RequestResume(current.Revision, Op()),
            _ => current
        };
        if (pending.State != "signInRequired") throw new LocalFirstUseException("firstUse.context_changed");
        if (!_mode.HasAuthenticatedOnlineCandidate)
        {
            if (_mode.RetainsOnlineReviewSession)
            {
                var resumed = await _mode.ResumeOnlineCandidateAsync(pending.Revision, token).ConfigureAwait(false);
                if (resumed is "reauthorizationRequired" or "sessionExpired")
                    await _mode.ReauthorizeOnlineCandidateAsync(pending.Revision, token).ConfigureAwait(false);
            }
            else if (!await _mode.AuthenticateOnlineCandidateAsync(pending.Revision, token).ConfigureAwait(false))
                throw new LocalFirstUseException("firstUse.sign_in_not_confirmed");
        }
        _mode.BindDirectSignInIdentity(pending.Revision);
        var identityConfirmedNow = false;
        if (!_mode.HasLocalIdentityForOnlineSelection && _local.Read().SelectedSourceKey is { } source)
            identityConfirmedNow = ConfirmSignInEvidence(_evidence, source, token);
        await FinishPendingLogSetupAsync(identityConfirmedNow, token).ConfigureAwait(false);
        var identity = await _mode.ReadOnlineIdentityAsync(pending.Revision, token).ConfigureAwait(false);
        if (identity.ConfirmationKey is { } confirmation)
            identity = await _mode.ConfirmOnlineIdentityAsync(pending.Revision, confirmation, token).ConfigureAwait(false);
        var confirmed = identity.State is "confirmedForHandoff" or "accountConfirmedForHandoff";
        ScmAuthDiagnostics.Write(ScmAuthDiagnostics.NewCorrelationId(), LoginDiagnosticsReport.IdentityStep,
            confirmed ? "completed" : "blocked", "reason=" + identity.State);
        if (!confirmed)
            throw new LocalFirstUseException(identity.State switch
            {
                "mismatch" => "firstUse.identity_mismatch",
                "needsLocalIdentity" => "firstUse.evidence_required",
                "reauthorizationRequired" => "firstUse.reauthorization_required",
                "verificationRequired" => "firstUse.verification_required",
                "reverifyRequired" or "revoked" => "firstUse.reverification_required",
                "verificationPending" => "firstUse.verification_pending",
                "contextChanged" or "reviewExpired" => "firstUse.context_changed",
                _ => "firstUse.identity_unavailable"
            });
        // The authorized sign-in is kept; retry re-confirms identity without the browser.
        if (!await _mode.ProbeOnlineOwnerAsync(pending.Revision, token).ConfigureAwait(false))
            throw new LocalFirstUseException("firstUse.account_unreachable");
        var installed = await _native.InstallConfirmedOnlineAsync(pending.Revision, _configure, token).ConfigureAwait(false);
        if (installed.State != "online") throw new LocalFirstUseException("firstUse.installation_failed");
    }
}
