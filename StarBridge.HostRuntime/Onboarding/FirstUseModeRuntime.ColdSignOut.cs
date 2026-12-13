namespace StarBridge.HostRuntime.Onboarding;

internal sealed partial class FirstUseModeRuntime
{
    // STUCK-PATHS-0742 D813: a logout or offline exit that stopped half way
    // (process ended or exit refused) leaves the durable receipt at
    // offlinePending. Nothing in a new process owns that exit, so a cold start
    // with a stopped device-only account finishes it as a sign-out: the saved
    // sign-in on this device is removed and the mode becomes local. The intent
    // (logout or offline) is not recorded, so the result is always signed out.
    internal bool HasColdSignOutPending => !_closed && !_changing && deviceOnly && account.IsDeviceOnlyFirstUseStopped &&
        _candidateStart is null && _onlineCommit is null && _offline is null && _rootOffline is null &&
        _accepted is { Phase: "offlinePending" } pending && store.Read() == pending;

    internal async Task<FirstUseModeObservation> RecoverColdSignOutAsync(long revision, string operationId,
        CancellationToken token = default)
    {
        if (revision < 0 || !LocalFirstUseValidation.Id(operationId)) throw new LocalFirstUseException("firstUse.invalid_request");
        if (!await _writer.WaitAsync(0, token).ConfigureAwait(false)) throw new LocalFirstUseException("firstUse.operation_in_progress");
        try
        {
            var pending = _accepted;
            if (!HasColdSignOutPending || pending is null || pending.Revision != revision || pending.OperationId == operationId)
                throw new LocalFirstUseException("firstUse.context_changed");
            token.ThrowIfCancellationRequested();
            Support.IdentityGateJournal.Event("signout-cold", "step=begin");
            // Credential first: a crash after this repeats the same idempotent step.
            store.RetireColdSignOutCredential();
            _accepted = store.CompleteColdSignOut(pending, operationId, () => !token.IsCancellationRequested &&
                _accepted == pending && HasColdSignOutPending);
            _issuedIdentity = null; _confirmedIdentity = null; _preparedOnline = null;
            Support.IdentityGateJournal.Event("signout-cold", "step=done");
            return Current;
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            Support.IdentityGateJournal.Event("signout-cold", "step=refused type=" + Support.IdentityGateJournal.Type(error) +
                (error is LocalFirstUseException local ? " code=" + local.Code : ""));
            throw;
        }
        finally { _writer.Release(); }
    }
}
