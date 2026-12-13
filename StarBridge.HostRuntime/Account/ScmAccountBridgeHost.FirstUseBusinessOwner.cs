using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Native-private ownership read through the existing S2 coordinator. It does
    // not link/provision an account, move files, start loops or enable publishing.
    // STUCK-PATHS-0742 #1 (D807 乙): read the local-data owner while the
    // candidate's sign-in lane is still open. The handoff seals that lane one
    // way, so a failure after sealing would need a new browser sign-in.
    // Read-only: the handoff still reads the owner again under its own gate.
    internal async Task<bool> ProbeFirstUseOwnerAsync(CancellationToken token)
    {
        if (_compatibilityReader is null) return true;
        try { return await EnsureLocalDataOwnerAsync(token).ConfigureAwait(false); }
        catch (Exception error) when (error is AccountBridgeHostException or
            Privacy.LocalPrivacyException or HttpRequestException or IOException or
            System.Text.Json.JsonException or InvalidOperationException)
        {
            Support.IdentityGateJournal.Event("handoff-owner", "probe exception=" + Support.IdentityGateJournal.Type(error));
            return false;
        }
    }

    internal sealed class FirstUseBusinessOwnerFacts
    {
        private readonly ScmAccountBridgeHost _owner;
        private readonly FirstUseScmIdentityFacts _identity;
        private readonly LocalOwnerBinding? _binding;
        private FirstUseBusinessOwnerFacts(ScmAccountBridgeHost owner, FirstUseScmIdentityFacts identity,
            BridgeAccountContext storage, LocalOwnerBinding? binding)
        { _owner = owner; _identity = identity; StorageOwner = storage; _binding = binding; }

        internal BridgeAccountContext StorageOwner { get; }
        internal long Generation => _identity.Generation;
        // After activation, pending-review expiry is not an account lifetime.
        // Ordinary same-subject refresh and equivalent storage reconfirmation
        // remain valid, but identity, generation or storage replacement does not.
        internal bool IsInstalledIdentityCurrent
        {
            get
            {
                if (_owner._disposed || _owner._localModeSessionLoopsStopped ||
                    _owner._reauthorizationRequired || _owner._credentialTemporarilyUnavailable ||
                    _owner._legacySession is not null || _owner._session is not { } session ||
                    _owner.Generation != _identity.Generation || _owner.CurrentContext != _identity.Context) return false;
                // Read only the exact installed lineage; this grants no local
                // storage or publication authority while its binding is absent.
                return _owner._oauth.ReadInstalledFirstUseSessionOrRefresh(_identity.Session, session) is not null;
            }
        }
        internal bool IsInstalledOwnerCurrent
        {
            get
            {
                if (!IsInstalledIdentityCurrent) return false;
                return IsResolvedOwnerCurrent;
            }
        }
        internal FirstUseBusinessAdmission? StageAdmission(Func<bool> current) =>
            FirstUseBusinessAdmission.Stage(_owner, this, current);
        internal bool IsCurrent
        {
            get
            {
                if (!_owner.IsFirstUseIdentityCurrent(_identity)) return false;
                return ReferenceEquals(Volatile.Read(ref _owner._localOwnerBinding), _binding) && IsResolvedOwnerCurrent;
            }
        }

        // Share the storage gate's three-minute/transport-failure/explicit-answer
        // rules, including the existing local alias semantics. Identity-only
        // renewal deliberately stays separate so a paused admission can recover.
        private bool IsResolvedOwnerCurrent
        {
            get
            {
                try { return _owner.ResolveLocalDataOwner(_identity.Context) == StorageOwner; }
                catch (Privacy.LocalPrivacyException) { return false; }
            }
        }

        internal static readonly TimeSpan HandoffGateWait = TimeSpan.FromSeconds(10);

        // Sign-in success alone does not attach the account: say in the auth log
        // why the post-sign-in handoff could not read its owner.
        private static FirstUseBusinessOwnerFacts? HandoffRefused(string reason)
        {
            Auth.ScmAuthDiagnostics.Write("account-handoff", "handoff-owner", "failed", "reason=" + reason);
            Support.IdentityGateJournal.Event("handoff-owner", "refused reason=" + reason);
            return null;
        }

        internal static async Task<FirstUseBusinessOwnerFacts?> ReadAsync(ScmAccountBridgeHost owner,
            FirstUseScmIdentityFacts identity, CancellationToken token)
        {
            // A login tail or second click may briefly hold the gate. Giving up at
            // once failed the handoff and left a signed-in, half-attached client.
            if (!await owner._mutationGate.WaitAsync(HandoffGateWait, token).ConfigureAwait(false))
                return HandoffRefused("gate-busy");
            try
            {
                if (!owner.IsFirstUseIdentityCurrent(identity)) return HandoffRefused("identity-changed");
                if (owner._compatibilityReader is not null &&
                    !await owner.EnsureLocalDataOwnerAsync(token, force: true).ConfigureAwait(false))
                    return HandoffRefused("owner-unconfirmed");
                token.ThrowIfCancellationRequested();
                if (!owner.IsFirstUseIdentityCurrent(identity)) return HandoffRefused("identity-changed");
                var storage = owner.ResolveLocalDataOwner(identity.Context);
                var facts = new FirstUseBusinessOwnerFacts(owner, identity, storage,
                    Volatile.Read(ref owner._localOwnerBinding));
                return facts.IsCurrent ? facts : HandoffRefused("owner-changed");
            }
            catch (Exception error) when (error is AccountBridgeHostException or
                Privacy.LocalPrivacyException or HttpRequestException or IOException or
                System.Text.Json.JsonException or InvalidOperationException)
            { return HandoffRefused("exception=" + Support.IdentityGateJournal.Type(error)); }
            finally { if (!owner._disposed) owner._mutationGate.Release(); }
        }
    }

    // Called only after the common mutation gate has acquired its exclusive
    // lease. Resource failure/cancellation may leave OAuth ahead of Host; the
    // next mutation or direct-send snapshot recovers without a resource retry.
    private void RecoverInstalledFirstUseRefresh()
    {
        var installed = _firstUseBusinessAdmission is { IsActive: true } ||
            !IsFirstUseAuthenticationCandidate && _firstUseGameIdentityReady is not null;
        if (!installed || Volatile.Read(ref _session) is not { } original ||
            _oauth.IsInstalledFirstUseSessionCurrent(original)) return;
        var generation = Generation; var context = ToContext(original);
        if (_oauth.ReadInstalledFirstUseRefreshSuccessor(original) is { } successor)
            AdoptInstalledFirstUseRefresh(original, successor, generation, context);
    }

    private bool AdoptInstalledFirstUseRefresh(Auth.ScmOAuthSession original, Auth.ScmOAuthSession successor,
        long generation, BridgeAccountContext context)
    {
        if (_disposed || _localModeSessionLoopsStopped || _reauthorizationRequired || _credentialTemporarilyUnavailable ||
            _legacySession is not null || Generation != generation || CurrentContext != context ||
            original.AuthoritativeGameIdentity != successor.AuthoritativeGameIdentity ||
            _oauth.ReadInstalledFirstUseRefreshSuccessor(original) is not { } actual || actual != successor) return false;
        // Exact old Host version and actual OAuth/vault successor, never expiry
        // ordering or a same-account replacement credential.
        Interlocked.CompareExchange(ref _session, successor, original);
        return Generation == generation && CurrentContext == context && _session is { } installed &&
            _oauth.IsInstalledFirstUseSessionCurrent(installed);
    }
}
