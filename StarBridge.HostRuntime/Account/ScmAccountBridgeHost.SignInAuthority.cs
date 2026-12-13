namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Fault injection only; production leaves this unassigned.
    internal Action<string>? BeforeSignInAuthorityWrite { get; set; }

    private void SaveSignInAuthority(string root, string value)
    {
        using var lease = SignInAuthority.AcquireFileLock(root);
        BeforeSignInAuthorityWrite?.Invoke(value);
        SignInAuthority.SaveSelection(root, value);
    }

    private PendingSignInAuthority? BeginSignInAuthority()
    {
        if (_manualSignInAuthorityRoot is not { } root) return null;
        using var lease = SignInAuthority.AcquireFileLock(root);
        string? previous;
        try { previous = SignInAuthority.ReadSelection(root); }
        // An unreadable previous selection must not prevent a manual recovery.
        // If this attempt aborts, retaining pending preserves the closed restore gate.
        catch (Exception error) when (AuthorityStorageFailure(error)) { previous = "pending"; }
        var pending = "pending\n" + Guid.NewGuid().ToString("N");
        BeforeSignInAuthorityWrite?.Invoke("pending");
        SignInAuthority.SaveSelection(root, pending);
        return new(this, root, previous, pending);
    }

    private void BlockSignInRestoreForLogout()
    {
        if (_manualSignInAuthorityRoot is not { } root) return;
        // Bare pending also invalidates any other host's older rollback token.
        // Release the file lock before deleting/revoking the selected session.
        try { SaveSignInAuthority(root, "pending"); }
        catch (Exception error) when (AuthorityStorageFailure(error))
        { throw new AccountBridgeHostException("account.logout_incomplete", retryable: true); }
    }

    private static bool AuthorityStorageFailure(Exception error) =>
        error is IOException or UnauthorizedAccessException or System.Security.SecurityException;

    private sealed class PendingSignInAuthority(ScmAccountBridgeHost host, string root, string? previous, string pending) : IDisposable
    {
        private bool _stored;
        internal void CredentialStored() => _stored = true;
        internal void Complete(string value)
        {
            host.SaveSignInAuthority(root, value);
            _stored = true;
        }
        public void Dispose()
        {
            if (_stored) return;
            try
            {
                using var lease = SignInAuthority.AcquireFileLock(root);
                if (SignInAuthority.ReadSelection(root) != pending) return;
                if (previous is not null)
                    host.BeforeSignInAuthorityWrite?.Invoke(previous.StartsWith("pending\n", StringComparison.Ordinal) ? "pending" : previous);
                SignInAuthority.RestoreSelection(root, previous);
            }
            catch (Exception error) when (AuthorityStorageFailure(error))
            { Support.IdentityGateJournal.Event("manual-sign-in-authority-rollback-failed", "storage"); }
        }
    }
}
