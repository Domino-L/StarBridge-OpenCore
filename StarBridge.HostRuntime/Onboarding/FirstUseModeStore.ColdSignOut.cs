using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;

namespace StarBridge.HostRuntime.Onboarding;

internal sealed partial class FirstUseModeStore
{
    // D813: only a cold start may turn an orphaned offlinePending into local,
    // and only after RetireColdSignOutCredential removed the saved sign-in.
    internal FirstUseModeChoice CompleteColdSignOut(FirstUseModeChoice pending, string operationId, Func<bool> current) =>
        SaveCore(pending.Revision, operationId, "local", current, coldSignOut: true);

    // The same local effect as a completed logout: the restore gate is closed
    // (bare pending) and the active saved credential is deleted. No server call.
    internal void RetireColdSignOutCredential()
    {
        var root = Path.GetDirectoryName(_directory)!;
        try
        {
            using (SignInAuthority.AcquireFileLock(root)) SignInAuthority.SaveSelection(root, "pending");
            foreach (var name in new[] { "scm-token-vault.json", "scm-token-vault.development.json", "scm-token-vault.local.json" })
            {
                var path = Path.Combine(root, name);
                if (!File.Exists(path)) continue;
                var vault = new WindowsTokenVault(path);
                if (vault.LoadActiveAccountKey() is { Length: > 0 } key) vault.DeleteRefreshToken(key);
            }
        }
        catch (Exception error) when (error is not LocalFirstUseException)
        { throw new LocalFirstUseException("firstUse.recovery_required"); }
    }
}
