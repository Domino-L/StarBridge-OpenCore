using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

// Native-private original auth facts. The token/session object is never a bridge
// payload, profile association, migration request or online activation receipt.
internal sealed record FirstUseScmIdentityFacts(BridgeAccountContext Context, long Generation,
    ScmOAuthSession Session);
internal sealed record FirstUseScmIdentityRead(string State, FirstUseScmIdentityFacts? Facts = null);

internal sealed partial class ScmAccountBridgeHost
{
    // Display only, from the already authenticated session; no refresh, network
    // request, confirmation key or installation authority is issued here.
    internal Onboarding.FirstUseOnlineIdentityObservation FirstUseAccountDisplay
    {
        get
        {
            var session = Volatile.Read(ref _session);
            if (session is null || !IsFirstUseIdentityCurrent(new(ToContext(session), Generation, session))) return new("unavailable");
            var identity = session.AuthoritativeGameIdentity;
            var verified = Core.Identity.IdentityBindingPolicy.Evaluate(identity, (string?)null).State == Core.Identity.IdentityVerificationState.Verified;
            return new("needsLocalIdentity", AuthoritativeHandle: verified ? identity.Handle ?? identity.NormalizedHandle : null,
                AccountDisplayName: session.DisplayName);
        }
    }
    internal string FirstUseSignInState
    {
        get
        {
            if (!IsFirstUseAuthenticationCandidate) return "contextChanged";
            lock (_loginGate) if (_loginCancellation is not null) return "authorizing";
            var session = Volatile.Read(ref _session);
            if (_credentialTemporarilyUnavailable && !_reauthorizationRequired) return "unavailable";
            if (_reauthorizationRequired) return "reauthorizationRequired";
            if (_freshSignInPending || session is null) return "signInRequired";
            if (session.ExpiresAt <= _oauth.SessionNow) return "sessionExpired";
            return IsFirstUseIdentityCurrent(new(ToContext(session), Generation, session))
                ? "identityCheckRequired" : "contextChanged";
        }
    }

    internal bool IsFirstUseIdentityCurrent(FirstUseScmIdentityFacts facts) => IsFirstUseAuthenticationCandidate &&
        Volatile.Read(ref _loginCancellation) is null &&
        !_freshSignInPending && !_reauthorizationRequired && !_credentialTemporarilyUnavailable &&
        _legacySession is null && Generation == facts.Generation && CurrentContext == facts.Context &&
        ReferenceEquals(Volatile.Read(ref _session), facts.Session) && _oauth.IsFreshFirstUseSessionCurrent(facts.Session);

    internal async Task<FirstUseScmIdentityRead> ReadFirstUseIdentityAsync(CancellationToken token)
    {
        var installedReview = _firstUseBusinessAdmission is { IsActive: true } ||
            !IsFirstUseAuthenticationCandidate && _firstUseGameIdentityReady is not null;
        if (!await _mutationGate.WaitAsync(installedReview ? TimeSpan.FromSeconds(5) : TimeSpan.Zero, token).ConfigureAwait(false))
            return new("operationInProgress");
        try
        {
            installedReview = _firstUseBusinessAdmission is { IsActive: true } ||
                !IsFirstUseAuthenticationCandidate && _firstUseGameIdentityReady is not null;
            var coldReview = !IsFirstUseAuthenticationCandidate && _firstUseGameIdentityReady is not null;
            if ((!IsFirstUseAuthenticationCandidate && !coldReview) || _legacySession is not null) return new("unavailable");
            var session = Volatile.Read(ref _session);
            if (_credentialTemporarilyUnavailable && !_reauthorizationRequired) return new("unavailable");
            if (_reauthorizationRequired) return new("reauthorizationRequired");
            if (_freshSignInPending || session is null) return new("signInRequired");
            if (!installedReview && session.ExpiresAt <= _oauth.SessionNow) return new("sessionExpired");
            var context = ToContext(session); var generation = Generation;
            if (installedReview)
                return await ReadInstalledReviewAsync(session, context, generation, token).ConfigureAwait(false);

            var current = await _oauth.RefreshFirstUseIdentityAsync(session, token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if (!IsFirstUseAuthenticationCandidate || Generation != generation || CurrentContext != context ||
                !ReferenceEquals(Volatile.Read(ref _session), session)) return new("contextChanged");
            RequireSameSession(session, current);
            if (current.ExpiresAt <= _oauth.SessionNow) return new("sessionExpired");
            Volatile.Write(ref _session, current);
            var facts = new FirstUseScmIdentityFacts(context, generation, current);
            return IsFirstUseIdentityCurrent(facts) ? new("observed", facts) : new("contextChanged");
        }
        catch (Exception error) when (error is ScmRefreshTemporarilyUnavailableException or ScmUpstreamBlockedException)
        { return new("unavailable"); }
        catch (ScmApiAuthenticationException) { return new("reauthorizationRequired"); }
        finally { _mutationGate.Release(); }
    }

    // The mutation lease does not exclude concurrent resource readers. Retry once
    // only after a committed refresh of the reviewed credential reached Host.
    private async Task<FirstUseScmIdentityRead> ReadInstalledReviewAsync(ScmOAuthSession session,
        BridgeAccountContext context, long generation, CancellationToken token)
    {
        bool OwnerCurrent() => !_disposed && !_localModeSessionLoopsStopped && !_reauthorizationRequired &&
            !_credentialTemporarilyUnavailable && !_freshSignInPending && _legacySession is null &&
            Volatile.Read(ref _loginCancellation) is null && Generation == generation && CurrentContext == context &&
            (_firstUseBusinessAdmission is { IsActive: true } ||
                !IsFirstUseAuthenticationCandidate && _firstUseGameIdentityReady is not null);

        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (!OwnerCurrent() || !ReferenceEquals(Volatile.Read(ref _session), session) ||
                !_oauth.IsInstalledFirstUseSessionCurrent(session)) return new("contextChanged");
            var current = await _oauth.RefreshInstalledIdentityAsync(session, token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if (!OwnerCurrent()) return new("contextChanged");
            if (current is not null)
            {
                RequireSameSession(session, current);
                if (current.ExpiresAt <= _oauth.SessionNow) return new("sessionExpired");
                if (ReferenceEquals(Interlocked.CompareExchange(ref _session, current, session), session))
                {
                    var facts = new FirstUseScmIdentityFacts(context, generation, current);
                    return InstalledFirstUseIdentityCurrent(facts) ? new("observed", facts) : new("contextChanged");
                }
            }

            if (attempt != 0 || Volatile.Read(ref _session) is not { } replacement ||
                ReferenceEquals(session, replacement) || replacement.AuthorityId != session.AuthorityId ||
                replacement.Subject != session.Subject || replacement.AuthoritativeGameIdentity != session.AuthoritativeGameIdentity ||
                _oauth.ReadInstalledFirstUseRefreshSuccessor(session) is not { } successor ||
                replacement.CredentialVersion != successor.CredentialVersion) return new("contextChanged");
            session = replacement;
        }
        return new("contextChanged");
    }
}
