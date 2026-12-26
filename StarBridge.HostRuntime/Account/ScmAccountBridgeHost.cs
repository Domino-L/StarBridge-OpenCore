namespace StarBridge.HostRuntime.Account;

using StarBridge.Core.Identity;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using System.IO;
using System.Net;
using System.Net.Http;

/// <summary>
/// Native account owner for the Flutter bridge. OAuth, token persistence,
/// cache access and Game.log-derived identity stay inside this process.
/// </summary>
internal sealed partial class ScmAccountBridgeHost : IAccountBridgeHost, IAccountBridgeConcurrentResourceReads, IDisposable
{
    private static readonly IReadOnlyList<string> SupportedLocales = ["zh-CN", "en-US"];

    private readonly OAuthPkceClient _oauth;
    private readonly S2CompatibilityReader? _compatibilityReader;
    private readonly LegacyPasswordRecoveryClient? _passwordRecovery;
    private readonly LegacyPasswordLoginClient? _legacyPasswordLogin;
    private CancellationTokenSource? _legacyLoginCancellation;
    private readonly StarBridge.HostRuntime.PartyRooms.PartyRoomReader? _partyRooms;
    private readonly StarBridge.HostRuntime.Friends.FriendsReader? _friends;
    private readonly AccountSafetyClient? _accountSafety;
    private readonly DailySupportClient? _dailySupport;
    private readonly StarBridge.HostRuntime.Communities.CommunityClient? _communities;
    private readonly StarBridge.HostRuntime.Hangar.HangarMediaClient? _hangarMedia;
    private readonly IProfileWriteAuthorizationClient _profileAuthorization;
    private readonly ScmProfileCacheStore _profileCache;
    private readonly string _environment;
    private readonly Func<string?> _detectedGameIdentity;
    private readonly Func<string?>? _recentGameIdentity;
    private readonly Func<LocalIdentityCheckState> _lastGameIdentityCheck;
    private readonly AccountMutationGate _mutationGate;
    private readonly object _loginGate = new();
    private bool _routeRedetectionInProgress;
    private ScmOAuthSession? _session;
    private LegacyMigrationCredential? _legacySession;
    private string? _legacyDisplayName;
    private ScmGameIdentitySnapshot? _legacyIdentity;
    private string? _legacyAvatarImageData;
    private ScmOverlayEntitlementSnapshot? _legacyEntitlements;
    private bool _legacyRestoreUnavailable;
    private CancellationTokenSource? _loginCancellation;
    private CancellationTokenSource? _compatibilityCancellation;
    private volatile bool _restoreAttempted;
    private Task? _startupRestore;
    private bool _freshSignInPending;
    private readonly bool _freshSignInOnly;
    private readonly bool _retainedFirstUseOnly;
    private readonly bool _businessStartupDeferred;
    internal bool BusinessStartupDeferred => IsBusinessStartupDeferred;
    private bool _credentialTemporarilyUnavailable;
    private bool _reauthorizationRequired;
    private bool _disposed;
    private long _generation;

    internal ScmAccountBridgeHost(
        OAuthPkceClient oauth,
        ScmProfileCacheStore profileCache,
        string environment,
        Func<string?> detectedGameIdentity,
        ScmOAuthSession? initialSession = null,
        long initialGeneration = 0,
        IProfileWriteAuthorizationClient? profileAuthorization = null,
        Func<LocalIdentityCheckState>? lastGameIdentityCheck = null,
        StarBridge.HostRuntime.PartyRooms.PartyRoomReader? partyRooms = null,
        StarBridge.HostRuntime.Friends.FriendsReader? friends = null,
        StarBridge.HostRuntime.Communities.CommunityClient? communities = null,
        S2CompatibilityReader? compatibilityReader = null,
        LegacyPasswordRecoveryClient? passwordRecovery = null,
        LegacyPasswordLoginClient? legacyPasswordLogin = null,
        AccountSafetyClient? accountSafety = null,
        Func<string?>? recentGameIdentity = null,
        StarBridge.HostRuntime.Hangar.HangarMediaClient? hangarMedia = null,
        DailySupportClient? dailySupport = null,
        bool requireFreshSignIn = false,
        bool deferBusinessStartup = false,
        bool requireRetainedFirstUseSession = false,
        Func<Uri, CancellationToken, Task<byte[]?>>? rsiAvatarDownload = null,
        PublicOrganizationLogoReader? publicOrganizationLogos = null,
        bool suppressAutomaticRestore = false)
    {
        _rsiAvatarDownload = rsiAvatarDownload ?? RsiAvatarImage.DownloadAsync;
        if ((requireFreshSignIn || suppressAutomaticRestore) && initialSession is not null)
            throw new ArgumentException("Fresh sign-in cannot accept a preloaded session.", nameof(initialSession));
        if (requireRetainedFirstUseSession && (requireFreshSignIn || !deferBusinessStartup || initialSession is not null))
            throw new ArgumentException("Retained resume requires a separate deferred, empty authorization owner.",
                nameof(requireRetainedFirstUseSession));
        _oauth = oauth ?? throw new ArgumentNullException(nameof(oauth));
        if (_oauth.RouteState is { } routing) routing.RuntimeChanged += RuntimeRouteChanged;
        _mutationGate = new(RecoverInstalledFirstUseRefresh);
        _publicOrganizationLogos = publicOrganizationLogos ?? new PublicOrganizationLogoReader(_oauth);
        _compatibilityReader = compatibilityReader;
        _passwordRecovery = passwordRecovery;
        _legacyPasswordLogin = legacyPasswordLogin;
        _partyRooms = partyRooms;
        _friends = friends;
        _accountSafety = accountSafety;
        _dailySupport = dailySupport;
        _communities = communities;
        _communities?.UseIdentityClock(_oauth.OfficialFleetIdentityObservationClock);
        if (_friends is not null && _communities is not null) _friends.RepliesObserved = _communities.ChatRepliesObserved;
        _hangarMedia = hangarMedia;
        _profileAuthorization = profileAuthorization ?? oauth;
        _profileCache = profileCache ?? throw new ArgumentNullException(nameof(profileCache));
        _environment = string.IsNullOrWhiteSpace(environment)
            ? throw new ArgumentException("SCM environment is required.", nameof(environment))
            : environment.Trim();
        _detectedGameIdentity = detectedGameIdentity ??
            throw new ArgumentNullException(nameof(detectedGameIdentity));
        _recentGameIdentity = recentGameIdentity;
        _lastGameIdentityCheck = lastGameIdentityCheck ??
            (() => LocalIdentityCheckState.NotObserved);
        _session = initialSession;
        _heartbeatGeneration = initialGeneration;
        // Fresh-login and retained-resume candidates suppress ordinary restore.
        // The latter uses only its explicit Native resume operation; neither a
        // general account read nor legacy fallback may select its credentials.
        _restoreAttempted = suppressAutomaticRestore || requireFreshSignIn || requireRetainedFirstUseSession || initialSession is not null;
        _freshSignInPending = requireFreshSignIn;
        _freshSignInOnly = requireFreshSignIn;
        _retainedFirstUseOnly = requireRetainedFirstUseSession;
        _businessStartupDeferred = deferBusinessStartup;
        _generation = initialGeneration >= 0
            ? initialGeneration
            : throw new ArgumentOutOfRangeException(nameof(initialGeneration));
        _oauth.SessionInvalidated += OnSessionInvalidated;
        _oauth.AuthorizationScopesChanged += OnAuthorizationScopesChanged;
        _oauth.StoredCredentialRejected += OnStoredCredentialRejected;
        _oauth.StationTradeDiscovered += OnStationTradeDiscovered;
    }

    public long Generation => Interlocked.Read(ref _generation);

    // Only bootstrap, before exposing the runtime. Never clears or loads a vault.
    internal void SuppressAutomaticRestoreAtStartup()
    {
        if (_session is not null || _legacySession is not null || _hostRestoreFlight is not null || _credentialTemporarilyUnavailable)
            throw new Onboarding.LocalFirstUseException("firstUse.context_changed");
        _restoreAttempted = true;
    }

    internal Action? ManualSignInAccepted { get; set; }
    internal Func<Task>? BeforeProfileSessionWrite { get; set; }
    private string? _manualSignInAuthorityRoot;
    internal void ConfigureManualSignInAuthority(string root) => _manualSignInAuthorityRoot = root;

    private void NotifyManualSignInAccepted()
    {
        try { ManualSignInAccepted?.Invoke(); }
        catch (Exception)
        {
            Support.IdentityGateJournal.Event("first-use-mode-recovered-write-failed", "notification");
        }
    }

    // Native-only display selection; never substitute it for CurrentContext.
    internal (BridgeAccountContext Owner, ScmOfflineDisplayOwner Credential)? ReadOfflineDisplaySelection()
    {
        if (_disposed || !_credentialTemporarilyUnavailable || _reauthorizationRequired ||
            _legacySession is not null || _localModeSessionLoopsStopped || IsBusinessStartupDeferred) return null;
        var selected = _oauth.ReadOfflineDisplayOwner();
        return selected is null ? null : (new(_environment, selected.Authority, selected.Subject), selected);
    }

    // Legacy reads do not refresh or replace credentials. SCM resource reads
    // still share mutable refresh state, so retain their serialized dispatch.
    public bool SupportsConcurrentReads => !_disposed && _restoreAttempted &&
        _session is null && _legacySession is not null &&
        !_reauthorizationRequired && !_credentialTemporarilyUnavailable && !_legacyRestoreUnavailable;
    public bool IsLegacyCompatibilitySession => SupportsConcurrentReads;
    // DL-129 option 3: friend and organization resource reads only. Refresh is
    // single-flight inside OAuth, and those reads commit sessions monotonically
    // (CommitSharingSession), as the sharing and fleet lanes already do.
    public bool SupportsConcurrentResourceReads => !_disposed && _restoreAttempted && _session is not null &&
        !_reauthorizationRequired && !_credentialTemporarilyUnavailable && !_localModeSessionLoopsStopped &&
        !IsBusinessStartupDeferred;

    public StarBridge.HostRuntime.Hangar.HangarAccountIdentity? HangarIdentity {
        get {
            if (_disposed || !_restoreAttempted) return null;
            var session = _session;
            if (session is null && LegacyContext is { } legacy && !_legacyRestoreUnavailable)
                return new(legacy, Generation, _legacyIdentity ?? new(ScmGameIdentityStatus.Unknown, null, null));
            return session is null || _reauthorizationRequired || _credentialTemporarilyUnavailable
                ? null : StarBridge.HostRuntime.Hangar.HangarAccountIdentity.FromSession(_environment, Generation, session);
        }
    }

    public BridgeAccountContext? CurrentContext
    {
        get { if (!_restoreAttempted) return null; var session = _session; return session is null ? LegacyContext : ToContext(session); }
    }

    private BridgeAccountContext? LegacyContext => _legacySession is { } legacy && _legacyPasswordLogin is not null
        ? new(_environment, _legacyPasswordLogin.AuthorityId, legacy.AccountId) : null;

    public BridgeAccountContext? GameplayTimeContext =>
        IsBusinessStartupDeferred || _disposed || _localModeSessionLoopsStopped || _reauthorizationRequired || _credentialTemporarilyUnavailable || _legacyRestoreUnavailable ? null : CurrentContext;

    public IReadOnlyList<string> CurrentOverlayEntitlements
    {
        get
        {
            var session = _session;
            if (session is null && !_disposed && !_legacyRestoreUnavailable && !_reauthorizationRequired && !_credentialTemporarilyUnavailable &&
                _legacySession is { } legacy && _legacyEntitlements?.AccountId == legacy.AccountId)
                return _legacyEntitlements.ResolveActive(DateTimeOffset.UtcNow).Concat(SupportEntitlements()).Distinct().ToArray();
            return session is null || _reauthorizationRequired || _credentialTemporarilyUnavailable
                ? []
                : session.ActiveOverlayEntitlements.Concat(SupportEntitlements()).Distinct().ToArray();
        }
    }

    public event Action<long>? AccountChanged;
    internal event Action<long>? AuthorizationUpgradeChanged;
    internal event Action<long, string, string?>? LoginBrowserFallbackChanged;
    internal event Action<BridgeAccountContext>? AuthenticatedSessionRetired;

    // Opaque authenticated transport only. Validation and storage belong to the
    // optional private module; this value never establishes an account context.
    internal ScmOverlayEntitlementSnapshot? ReadCurrentOfflineAppearanceSnapshot() =>
        _disposed || _reauthorizationRequired || _credentialTemporarilyUnavailable ||
        _localModeSessionLoopsStopped || IsBusinessStartupDeferred ||
        _session?.OverlayEntitlements is not { Status: "ready", Entitlements: not null,
            TemporaryEntitlements: not null, AccountId: { Length: > 0 } }
            ? null : _session.OverlayEntitlements;

    public Task<AccountBridgeSessionProjection> GetCurrentAsync(
        CancellationToken cancellationToken) => GetCurrentAsync(cancellationToken, null, null);

    internal async Task<AccountBridgeSessionProjection> GetCurrentAsync(
        CancellationToken cancellationToken,
        Func<Task, Task>? waitOutsideDispatch,
        Action? beginPublication, bool acceptsRestoring = false)
    {
        using (var restore = AccountReadTiming.Measure(AccountReadPhase.Restore))
        {
            Task? startup;
            lock (_realtimeGate)
            {
                cancellationToken.ThrowIfCancellationRequested();
                if (acceptsRestoring && !_restoreAttempted && _startupRestore is null && !_disposed && !_localModeSessionLoopsStopped)
                {
                    // The instance owns this waiter. No request lease, display receipt or dispatch callback escapes.
                    using (ExecutionContext.SuppressFlow())
                        _startupRestore = Task.Run(() => EnsureRestoredAsync(_activityLifetime.Token));
                    _ = _startupRestore.ContinueWith(t => _ = t.Exception, CancellationToken.None,
                        TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
                }
                startup = _startupRestore;
                if (acceptsRestoring && startup is { IsCompleted: false } && !_restoreAttempted)
                    return new("restoring", Generation, null, null, null);
            }
            if (startup is null)
                await EnsureRestoredAsync(cancellationToken, waitOutsideDispatch, beginPublication);
            else
            {
                var wait = startup.WaitAsync(cancellationToken);
                if (!wait.IsCompleted && waitOutsideDispatch is not null) await waitOutsideDispatch(wait);
                try { await wait; }
                finally { if (startup.IsCompleted) _ = Interlocked.CompareExchange(ref _startupRestore, null, startup); }
            }
            restore?.Returned();
        }
        beginPublication?.Invoke();
        Support.IdentityGateJournal.Changed("account-current", $"code=startup-state deferred={IsBusinessStartupDeferred} startupDeferredFlag={_businessStartupDeferred} loopEnabled={Volatile.Read(ref _participantLoopEnabled)} loopRunning={_participantLoopCancellation is not null}");
        if (IsBusinessStartupDeferred)
        {
            Support.IdentityGateJournal.Changed("owner-ensure", "code=skipped-deferred");
            return ProjectCurrent();
        }
        using var business = _businessStartupDeferred ? _firstUseBusinessAdmission?.Enter(cancellationToken) : null;
        if (_businessStartupDeferred && business is null) return ProjectCurrent();
        cancellationToken = business?.Token ?? cancellationToken;
        using (var owner = AccountReadTiming.Measure(AccountReadPhase.LocalOwner))
        {
            await EnsureRootOwnerAsync(cancellationToken);
            owner?.Returned();
        }
        cancellationToken.ThrowIfCancellationRequested();
        if (business is not null && !business.IsCurrent) return ProjectCurrent();
        // Runtime-owned discovery already has a cancellable session loop.
        // Root readiness must not wait for this optional registration.
        if (!Volatile.Read(ref _participantLoopEnabled))
        {
            using var participation = AccountReadTiming.Measure(AccountReadPhase.Participation);
            await EnsureParticipantEnrollmentAsync(cancellationToken);
            participation?.Returned();
        }
        using var projectionTiming = AccountReadTiming.Measure(AccountReadPhase.Projection);
        EnsureParticipantLoop();
        EnsureAccountRealtime();
        EnsureRoomMembershipKeepalive();
        EnsureSupportRead();
        var projection = ProjectCurrent();
        AccountDisplayObserved?.Invoke(projection, cancellationToken);
        Volatile.Write(ref _lastFullCurrent, new(projection, LocalDataOwnerClock.GetTimestamp()));
        projectionTiming?.Returned();
        return projection;
    }

    internal static readonly TimeSpan LoginMutationGateWait = TimeSpan.FromSeconds(2);
    internal TimeProvider LoginMutationGateClock { get; init; } = TimeProvider.System;

    public Task<AccountBridgeSessionProjection> LoginAsync(CancellationToken cancellationToken) =>
        LoginAsync(Guid.NewGuid().ToString("N"), cancellationToken);

    internal async Task<AccountBridgeSessionProjection> LoginAsync(
        string attemptId, CancellationToken cancellationToken)
    {
        using (var deadline = new CancellationTokenSource(LoginMutationGateWait, LoginMutationGateClock))
        using (var admission = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, deadline.Token))
        {
            try { await _mutationGate.WaitAsync(admission.Token); }
            catch (OperationCanceledException) when (deadline.IsCancellationRequested && !cancellationToken.IsCancellationRequested)
            {
                throw new AccountBridgeHostException(AccountBridgeStableErrors.OperationInProgress);
            }
        }

        using var loginCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        lock (_loginGate)
        {
            if (_loginCancellation is not null || _routeRedetectionInProgress)
            {
                _mutationGate.Release();
                throw new AccountBridgeHostException(AccountBridgeStableErrors.OperationInProgress);
            }

            _loginCancellation = loginCancellation;
        }

        var routeFailed = false;
        ScmRouteState.Observation? loginRoute = null;
        var routeState = _oauth.RouteState;
        try
        {
            await _oauth.WaitForRouteAsync(loginCancellation.Token).ConfigureAwait(false);
            loginCancellation.Token.ThrowIfCancellationRequested();
            loginRoute = routeState?.Capture();
            _oauth.ThrowIfSignInBlocked();
            using var selection = BeginSignInAuthority();
            var session = await _oauth.SignInWithRouteClassificationAsync(loginCancellation.Token, () => routeFailed = true,
                uri => LoginBrowserFallbackChanged?.Invoke(Generation, attemptId, uri?.AbsoluteUri),
                () => selection?.CredentialStored());
            // Persist the selected authority before mode becomes online. A stale
            // Relay file must not overrule this SCM sign-in on a cold start.
            selection?.Complete("scm");
            NotifyManualSignInAccepted();
            try { _legacyPasswordLogin?.ForgetSession(); }
            catch (Exception)
            {
                Support.IdentityGateJournal.Event("manual-sign-in-relay-forget-failed", "storage");
            }
            PublishSession(session, reauthorizationRequired: false);
            if (!IsBusinessStartupDeferred) await EnsureRootOwnerAsync(loginCancellation.Token);
            return ProjectCurrent();
        }
        catch (OperationCanceledException) when (loginCancellation.IsCancellationRequested)
        {
            throw;
        }
        // Before the route results: those would blame the player's own connection.
        catch (Exception error) when (!loginCancellation.IsCancellationRequested &&
            ScmUpstreamBlockedException.Find(error) is not null)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ScmUnreachable, true);
        }
        catch (Exception) when (routeFailed && !loginCancellation.IsCancellationRequested &&
            routeState?.AutomaticLoginRouting == true)
        {
            throw new AccountBridgeHostException(loginRoute is not null && routeState.LoginNetworkFailed(loginRoute)
                ? AccountBridgeStableErrors.LoginRouteSwitchedRestart
                : AccountBridgeStableErrors.LoginNetworkInterrupted, true);
        }
        catch (Exception) when (routeFailed && !loginCancellation.IsCancellationRequested &&
            routeState is not null && (routeState.IsOverseas || routeState.IsForcedDomestic))
        {
            throw new AccountBridgeHostException(routeState.IsForcedDomestic
                ? AccountBridgeStableErrors.DomesticRouteUnreachable
                : AccountBridgeStableErrors.OverseasRouteUnreachable, true);
        }
        // Route failures above keep priority over authorization result mapping.
        catch (OAuthAuthorizationExpiredException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.AuthorizationExpired, true);
        }
        catch (OAuthCallbackIncompleteException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.AuthorizationIncomplete, true);
        }
        catch (OAuthAuthorizationDeniedException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginCancelled);
        }
        catch (OperationCanceledException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginTimeout, true);
        }
        catch (TimeoutException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginTimeout, true);
        }
        catch (Exception error) when (!loginCancellation.IsCancellationRequested && OAuthPkceClient.IsLoginTransportTimeout(error))
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginTimeout, true);
        }
        // Bridge results already decided above and local credential-store
        // failures keep their own meaning; only transport failures are
        // reported as an interrupted connection.
        catch (Exception error) when (!loginCancellation.IsCancellationRequested &&
            error is not AccountBridgeHostException && !AuthorityStorageFailure(error) &&
            (routeFailed || error is HttpRequestException
            {
                StatusCode: System.Net.HttpStatusCode.ProxyAuthenticationRequired or
                    System.Net.HttpStatusCode.BadGateway or System.Net.HttpStatusCode.GatewayTimeout
            }))
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginNetworkInterrupted, true);
        }
        catch (Exception error) when (AuthorityStorageFailure(error))
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, true);
        }
        finally
        {
            lock (_loginGate)
            {
                if (ReferenceEquals(_loginCancellation, loginCancellation))
                {
                    _loginCancellation = null;
                }
            }

            _mutationGate.Release();
        }
    }

    internal ScmRouteState.Projection SaveScmRouteMode(ScmRouteState state, string mode)
    {
        lock (_loginGate)
        {
            RequireScmRouteIdle();
            return state.SaveMode(mode);
        }
    }

    internal async Task<ScmRouteState.Redetection> RedetectScmRouteAsync(ScmRouteState state, CancellationToken token)
    {
        lock (_loginGate)
        {
            RequireScmRouteIdle();
            _routeRedetectionInProgress = true;
        }
        try { return await state.RedetectAsync(token).ConfigureAwait(false); }
        finally { lock (_loginGate) _routeRedetectionInProgress = false; }
    }

    private void RequireScmRouteIdle()
    {
        if (_loginCancellation is not null || _legacyLoginCancellation is not null ||
            _compatibilityCancellation is not null || _routeRedetectionInProgress)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.OperationInProgress, true);
    }

    public Task CancelLoginAsync()
    {
        lock (_loginGate)
        {
            _loginCancellation?.Cancel();
        }

        return Task.CompletedTask;
    }

    public async Task LogoutAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
        => await LogoutCoreAsync(context, null, cancellationToken).ConfigureAwait(false);

    private async Task<bool> LogoutCoreAsync(
        BridgeAccountContext context,
        long? expectedGeneration,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (expectedGeneration is { } requestedGeneration &&
            (_disposed || Generation != requestedGeneration || CurrentContext != context)) return false;
        BeginHeartbeatSignOut(context);
        await _mutationGate.WaitAsync(cancellationToken);
        try
        {
            // A local-mode transition may wait behind an already queued account
            // mutation. Recheck inside the actual writer lane, not just before it.
            if (expectedGeneration is { } generation &&
                (_disposed || Generation != generation || CurrentContext != context)) return false;
            BeginHeartbeatSignOut(context);
            if (_session is null && LegacyContext is { } legacyContext && legacyContext == context)
            {
                BlockSignInRestoreForLogout();
                _legacyPasswordLogin!.ForgetSession();
                PublishSession(null, reauthorizationRequired: false);
                return true;
            }
            var session = RequireSession(context);
            BlockSignInRestoreForLogout();
            try
            {
                await _oauth.RevokeAsync(session, cancellationToken);
            }
            catch (ScmLocalCredentialRetirementException)
            {
                throw new AccountBridgeHostException("account.logout_incomplete", retryable: true);
            }
            catch (ScmRemoteRevocationException)
            {
                // RevokeAsync deletes the local DPAPI-backed credential before
                // the best-effort remote revocation request is made.
            }

            PublishSession(null, reauthorizationRequired: false);
            return true;
        }
        finally
        {
            _mutationGate.Release();
        }
    }

    public Task<AccountBridgeProfileProjection> GetProfileAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => GetProfileCoreAsync(context, cancellationToken, includeDirectory: true);

    private async Task<AccountBridgeProfileProjection> GetProfileCoreAsync(
        BridgeAccountContext context, CancellationToken cancellationToken, bool includeDirectory)
    {
        var generation = Generation;
        var session = RequireSession(context);
        var route = CurrentRoute();
        ScmProfileResult result;
        try
        {
            result = await _oauth.LoadProfileAsync(session, cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            cancellationToken.ThrowIfCancellationRequested();
            lock (_realtimeGate)
            {
                RequireAccountProfileReadOwner(context, generation);
                var failure = AccountProfileReadFailures.Classify(exception);
                if (failure is null || !failure.Retryable)
                {
                    InvalidateAccountProfileCache(route);
                    if (failure is null) throw;
                    throw failure;
                }
                if (_profileReadSnapshot is { } memory && memory.Owner == context && memory.Generation == generation)
                    return ProjectProfile(memory.Profile.ToOfflineProfile(), "cache", memory.Profile.CachedAtUtc, []);
                var cached = _profileReadCacheSuppressed ? null : _profileCache.Load(route);
                if (cached is null) throw failure;
                return ProjectProfile(cached.ToOfflineProfile(), "cache", cached.CachedAtUtc, []);
            }
        }
        if (BeforeProfileSessionWrite is { } beforeWrite) await beforeWrite();
        cancellationToken.ThrowIfCancellationRequested();
        var observedAtUtc = DateTimeOffset.UtcNow;
        lock (_realtimeGate)
        {
            RequireAccountProfileReadOwner(context, generation);
            RequireSameSession(session, result.ActiveSession);
            // OAuth may have rotated since LoadProfileAsync returned, and identity
            // confirmation can replace the Host session outside _realtimeGate.
            if (result.ActiveSession.CredentialVersion == _oauth.CurrentCredentialVersion)
                Interlocked.CompareExchange(ref _session, result.ActiveSession, session);
            _profileReadSnapshot = new(context, generation,
                ScmCachedProfileContract.Create(route.Environment, route.Authority, result.Profile, observedAtUtc));
        }
        var directory = includeDirectory ? await LoadDirectoryAsync(cancellationToken) : [];
        cancellationToken.ThrowIfCancellationRequested();
        lock (_realtimeGate)
        {
            RequireAccountProfileReadOwner(context, generation);
            try
            {
                _profileCache.Save(route, result.Profile, observedAtUtc);
                _profileReadCacheSuppressed = false;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                ReportAccountProfileCacheFailure("write", error);
            }
            return ProjectProfile(result.Profile, "live", null, directory, includeDirectory ? null : observedAtUtc);
        }
    }

    public async Task<object> RecoverPasswordAsync(string action, System.Text.Json.JsonElement payload, CancellationToken token)
    {
        if (_disposed || _passwordRecovery is null) throw new AccountBridgeHostException("bridge.capability_unavailable");
        return await _passwordRecovery.ExecuteAsync(action, payload, token);
    }

    public async Task<AccountBridgeCompatibilityProjection> GetCompatibilityStateAsync(
        BridgeAccountContext context, CancellationToken cancellationToken)
    {
        var session = RequireSession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable || _reauthorizationRequired || _compatibilityReader is null)
            throw new AccountBridgeHostException(_credentialTemporarilyUnavailable && RestoreBlockedByScm
                ? AccountBridgeStableErrors.ScmUnreachable
                : AccountBridgeStableErrors.CompatibilityReadUnavailable, true);
        return await ReadLocalDataOwnerSingleFlightAsync(context, generation, session, cancellationToken).ConfigureAwait(false);
    }

    public async Task<AccountBridgeCompatibilityProjection> LinkLegacyAccountAsync(
        BridgeAccountContext context, AccountBridgeLegacyCredential? credential,
        CancellationToken cancellationToken)
    {
        if (credential is null || string.IsNullOrWhiteSpace(credential.AccountName) ||
            credential.AccountName.Length > 320 || string.IsNullOrEmpty(credential.Password) || credential.Password.Length > 1024)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.LegacyCredentialsRequired);
        if (_disposed || _compatibilityReader is null || _reauthorizationRequired || _credentialTemporarilyUnavailable)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityWriteUnavailable, true);
        if (!await _mutationGate.WaitAsync(0, cancellationToken))
            throw new AccountBridgeHostException(AccountBridgeStableErrors.OperationInProgress);
        using var operation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        operation.CancelAfter(TimeSpan.FromMinutes(3));
        try
        {
            var original = RequireSession(context);
            var generation = Generation;
            InvalidateLocalDataOwnerReads();
            lock (_loginGate) { _compatibilityCancellation = operation; }
            if (_disposed || generation != Generation || CurrentContext != context)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityWriteUnavailable, true);
            var result = await _compatibilityReader.LinkAsync(original,
                new LegacyIdentityLinkPasswordCredential(credential.AccountName.Trim(), credential.Password), operation.Token);
            operation.Token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation || CurrentContext != context)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityWriteUnavailable, true);
            lock (_localOwnerGate)
            {
                var ownerReadSequence = InvalidateLocalDataOwnerReads();
                if (!ObserveLocalDataOwner(context, generation, ownerReadSequence, result, original))
                    throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityReadUnavailable, true);
            }
            return result;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (AccountBridgeHostException) { throw; }
        catch (Exception error) when (error is HttpRequestException or IOException or InvalidOperationException or
            System.Text.Json.JsonException or OperationCanceledException or TimeoutException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityWriteUnavailable, true);
        }
        finally
        {
            // Failed/cancelled writes also retire reads started while the write was in flight.
            InvalidateLocalDataOwnerReads();
            lock (_loginGate)
            {
                if (ReferenceEquals(_compatibilityCancellation, operation)) _compatibilityCancellation = null;
            }
            if (!_disposed) _mutationGate.Release();
        }
    }

    public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(
        BridgeAccountContext context, CancellationToken cancellationToken) =>
        throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);

    public async Task<AccountBridgeProfileProjection> PatchPreferencesAsync(
        BridgeAccountContext context,
        AccountBridgePreferencePatch patch,
        CancellationToken cancellationToken)
    {
        if (patch.IsEmpty)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ProfileWriteConflict);
        }

        await _mutationGate.WaitAsync(cancellationToken);
        try
        {
            var originalSession = RequireSession(context);
            var generation = Generation;
            var contract = ToProfilePatch(patch);
            try
            {
                var writeSession = await _profileAuthorization.AuthorizeProfileWriteAsync(
                    originalSession,
                    cancellationToken);
                RequireSameSession(originalSession, writeSession);
                var update = await _oauth.UpdateProfileAsync(
                    writeSession,
                    contract,
                    cancellationToken);
                RequireSameSession(originalSession, update.ActiveSession);
                var confirmed = await _oauth.LoadProfileAsync(
                    originalSession,
                    cancellationToken);
                RequireSameSession(originalSession, confirmed.ActiveSession);
                cancellationToken.ThrowIfCancellationRequested();
                lock (_realtimeGate)
                {
                    RequireAccountProfileReadOwner(context, generation);
                    _session = confirmed.ActiveSession;
                    var observedAtUtc = DateTimeOffset.UtcNow;
                    var route = CurrentRoute();
                    _profileReadSnapshot = new(context, generation,
                        ScmCachedProfileContract.Create(route.Environment, route.Authority, confirmed.Profile, observedAtUtc));
                    try
                    {
                        _profileCache.Save(route, confirmed.Profile, observedAtUtc);
                        _profileReadCacheSuppressed = false;
                    }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                    {
                        ReportAccountProfileCacheFailure("write-confirmed", error);
                    }
                    return ProjectProfile(confirmed.Profile, "live", null, [], observedAtUtc);
                }
            }
            catch (ScmApiForbiddenException)
            {
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ProfileWriteForbidden);
            }
            catch (OAuthAuthorizationDeniedException)
            {
                throw new OperationCanceledException("Profile authorization was cancelled.");
            }
            catch (TimeoutException)
            {
                throw new AccountBridgeHostException(AccountBridgeStableErrors.LoginTimeout, retryable: true);
            }
            catch (ScmApiAuthenticationException)
            {
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
            }
            catch (HttpRequestException exception) when (exception.StatusCode == HttpStatusCode.Conflict)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.ProfileWriteConflict,
                    retryable: true);
            }
            catch (HttpRequestException)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.ProfileWriteUnavailable,
                    retryable: true);
            }
        }
        finally
        {
            _mutationGate.Release();
        }
    }

    public async Task<PersonalProfileDocumentContract> GetPersonalProfileAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
    {
        if (_session is null)
        {
            var legacy = RequireRelaySession(context);
            var result = await SendRelayRequestAsync(legacy,
                (active, ct) => _legacyPasswordLogin!.ReadOwnProfileAsync(active.Legacy!, ct), cancellationToken);
            RequireSameRelaySession(legacy, RequireRelaySession(context));
            return result.Result;
        }
        var session = RequireSession(context);
        var generation = Generation;
        try
        {
            var result = await _oauth.LoadPersonalProfileAsync(session, cancellationToken)
                .ConfigureAwait(false);
            RequireSameSession(session, result.ActiveSession);
            _session = result.ActiveSession;
            // User 11-11: the owner's rail shows the same fleet mark visitors get.
            return await OwnPageWithFleetLogoAsync(
                await WithRsiAvatarAsync(result.Profile, context, generation, cancellationToken),
                session, context, generation, cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException(
                AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (Exception exception) when (
            exception is HttpRequestException or InvalidOperationException or IOException or InvalidDataException or UnauthorizedAccessException)
        {
            var failure = PersonalProfileReadFailures.FromException(exception, cancellationToken);
            if (failure.Code is AccountBridgeStableErrors.PersonalProfileReadForbidden or AccountBridgeStableErrors.PersonalProfileDataInvalid &&
                !_disposed && generation == Generation && CurrentContext == context)
            {
                ForgetAvatarImage(context);
                AvatarDenied?.Invoke(context, generation);
            }
            throw failure;
        }
    }

    public async Task<PersonalProfileDocumentContract> UpdatePersonalProfileAsync(
        BridgeAccountContext context,
        PersonalProfilePresentationUpdateContract update,
        CancellationToken cancellationToken)
    {
        await _mutationGate.WaitAsync(cancellationToken);
        try
        {
            var originalSession = RequireSession(context);
            var generation = Generation;
            try
            {
                var writeSession = await _oauth.AuthorizeProfileWriteAsync(
                    originalSession,
                    cancellationToken);
                RequireSameSession(originalSession, writeSession);
                var result = await _oauth.UpdatePersonalProfileAsync(
                    writeSession,
                    update,
                    cancellationToken);
                RequireSameSession(originalSession, result.ActiveSession);
                _session = result.ActiveSession;
                // The saved page keeps the fleet mark its read showed (user 11-11).
                return await OwnPageWithFleetLogoAsync(
                    await WithRsiAvatarAsync(result.Profile, context, generation, cancellationToken),
                    originalSession, context, generation, cancellationToken);
            }
            catch (ScmApiForbiddenException)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.PersonalProfileWriteForbidden);
            }
            catch (ScmApiAuthenticationException)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.ReauthorizationRequired);
            }
            catch (HttpRequestException exception) when (exception.StatusCode == HttpStatusCode.Conflict)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.PersonalProfileWriteConflict,
                    retryable: true);
            }
            catch (Exception exception) when (
                exception is HttpRequestException or InvalidOperationException or IOException or UnauthorizedAccessException)
            {
                throw new AccountBridgeHostException(
                    AccountBridgeStableErrors.PersonalProfileWriteConflict,
                    retryable: true);
            }
        }
        finally
        {
            _mutationGate.Release();
        }
    }

    public Task<AccountBridgeOfficialFleetProjection> GetOfficialFleetAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => ReadOfficialFleetAsync(context, cancellationToken, includeProfile: true);

    public Task<AccountBridgeOfficialFleetProjection> GetOfficialFleetIdentityAsync(
        BridgeAccountContext context, CancellationToken token) => ReadOfficialFleetAsync(context, token, includeProfile: false);

    private async Task<AccountBridgeOfficialFleetProjection> ReadOfficialFleetAsync(
        BridgeAccountContext context, CancellationToken cancellationToken, bool includeProfile)
    {
        var session = RequireSession(context);
        var generation = Generation;
        try
        {
            var result = await _oauth.LoadBootstrapAsync(session, cancellationToken)
                .ConfigureAwait(false);
            RequireFleetReadOwner(context, generation);
            RequireSameSession(session, result.ActiveSession);
            _session = result.ActiveSession;
            var projection = ProjectOfficialFleet(result.Snapshot, DateTimeOffset.UtcNow);
            ObserveFleetNotificationMembership(context, generation, projection.Fleet?.SourceRef);
            if (projection.Fleet is { } fleet && includeProfile) {
                try {
                    var enriched = await AddOfficialFleetProfileAsync(fleet, context, generation, cancellationToken);
                    projection = projection with { Fleet = enriched,
                        ProfileRead = new("available", DateTimeOffset.UtcNow) };
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
                catch (Exception error) {
                    // Public profile availability must not erase verified membership.
                    // Account changes, however, must still reject the entire old projection.
                    RequireFleetReadOwner(context, generation);
                    projection = projection with {
                        ProfileRead = OfficialFleet.OfficialFleetReadFailures.ForProfile(error, cancellationToken) };
                }
            }
            else if (projection.Fleet is { } identity) {
                Volatile.Write(ref _fleetPublicSource, new(context, generation, identity.SourceRef, identity.Sid));
                projection = projection with { ProfileRead = new("deferred") };
            }
            else {
                Volatile.Write(ref _fleetPublicSource, null);
            }
            return projection;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (AccountBridgeHostException)
        {
            throw;
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException(
                AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (Exception exception) when (
            exception is HttpRequestException or InvalidOperationException or IOException or UnauthorizedAccessException or
                System.Text.Json.JsonException or InvalidDataException or KeyNotFoundException or FormatException or OverflowException or
                OperationCanceledException or TimeoutException)
        {
            throw OfficialFleet.OfficialFleetReadFailures.FromException(exception, cancellationToken);
        }
    }

    public Task<bool> ClearProfileCacheAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        _ = RequireSession(context);
        try
        {
            lock (_realtimeGate)
            {
                _ = RequireSession(context);
                var memoryCleared = _profileReadSnapshot is { } memory &&
                    memory.Owner == context && memory.Generation == Generation;
                var diskCleared = _profileCache.Clear(CurrentRoute());
                _profileReadSnapshot = null;
                _profileReadCacheSuppressed = true;
                return Task.FromResult(diskCleared || memoryCleared);
            }
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            throw new AccountBridgeHostException("profile.cache_clear_unavailable", retryable: true);
        }
    }

    public Task<AccountBridgeIdentityProjection> GetGameIdentityPolicyAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        return Task.FromResult(ReadCurrentGameIdentityPolicy(context));
    }

    public AccountBridgeIdentityProjection ReadCurrentGameIdentityPolicy(BridgeAccountContext context)
    {
        var relaySession = RequireRelaySession(context);
        var identity = relaySession.Scm?.AuthoritativeGameIdentity ??
            _legacyIdentity ?? new(ScmGameIdentityStatus.Unknown, null, null);
        // Compatibility login authenticates the old account, not an SCM
        // verification ceremony. Keep the comparison below: mismatch still blocks.
        if (relaySession.Scm is null && relaySession.Legacy is not null &&
            IdentityBindingPolicy.IsValidGameName(identity.Handle))
            identity = identity with { Status = ScmGameIdentityStatus.Verified };
        // Recent local identity is a cross-check, not SCM authentication. Live
        // telemetry retains its separate current-session contract.
        var detected = _detectedGameIdentity() ?? _recentGameIdentity?.Invoke();
        var assessment = detected is null
            ? IdentityBindingPolicy.Evaluate(
                identity,
                // SCM absence of a fresh log observation is not a conflict.
                // Retain the compatibility account's persisted-check semantics.
                relaySession.Scm is not null ? LocalIdentityCheckState.NotObserved : _lastGameIdentityCheck())
            : IdentityBindingPolicy.Evaluate(
                identity,
                detected);
        var state = assessment.State switch
        {
            IdentityVerificationState.Verified => "match",
            IdentityVerificationState.BindingRequired => "verificationRequired",
            IdentityVerificationState.VerificationPending => "verificationPending",
            IdentityVerificationState.Mismatch => "mismatch",
            IdentityVerificationState.AwaitingGameIdentity => "awaitingGameIdentity",
            IdentityVerificationState.ReverificationRequired => "reverifyRequired",
            IdentityVerificationState.Revoked => "revoked",
            _ => "unknown"
        };
        return new AccountBridgeIdentityProjection(
                state,
                assessment.BoundGameName,
                // Only a first-use candidate waits on the guide's review. An
                // installed old-account session is judged by this assessment
                // alone, like an SCM session (no guide receipt or local identity).
                assessment.CanUseIdentitySensitiveNetworkWrites &&
                    (relaySession.Scm is not null || !IsFirstUseAuthenticationCandidate || FirstUseGameIdentityReady),
                IdentityBindingPolicy.IsValidGameName(detected) ? detected?.Trim() : null,
                "unknown");
    }

    private sealed class HostRestoreFlight(long generation)
    {
        internal readonly long Generation = generation;
        internal Task<ScmOAuthSession?>? Transport;
        internal AccountRestoreDisplayScope? Display;
    }

    private HostRestoreFlight? _hostRestoreFlight;

    private async Task EnsureRestoredAsync(CancellationToken cancellationToken,
        Func<Task, Task>? waitOutsideDispatch = null, Action? beginPublication = null)
    {
        if (_restoreAttempted && !_credentialTemporarilyUnavailable && !_legacyRestoreUnavailable)
            return;

        HostRestoreFlight flight;
        Task<ScmOAuthSession?> wait;
        var ownsDisplay = false;
        await _mutationGate.WaitAsync(cancellationToken);
        try
        {
            if (_disposed || _localModeSessionLoopsStopped || _oauth.RouteState?.Stopped == true ||
                (_restoreAttempted && !_credentialTemporarilyUnavailable && !_legacyRestoreUnavailable))
                return;

            if (_hostRestoreFlight is { Transport: { } shared } pending && pending.Generation == Generation &&
                ReferenceEquals(shared, _oauth.PendingRestoreFlight))
            {
                flight = pending;
                wait = shared.WaitAsync(cancellationToken);
            }
            else
            {
                // An explicit SCM selection supersedes even a Relay file whose
                // deletion failed. Without it, preserve legacy restore priority;
                // SCM availability must not gate an explicitly selected Relay account.
                var authority = _manualSignInAuthorityRoot is { } root ? SignInAuthority.Read(root) : null;
                if (authority == "pending")
                {
                    beginPublication?.Invoke();
                    _restoreAttempted = true;
                    _credentialTemporarilyUnavailable = false;
                    _legacyRestoreUnavailable = false;
                    PublishSession(null, reauthorizationRequired: false);
                    Support.IdentityGateJournal.Event("manual-sign-in-restore-skipped", "pending");
                    return;
                }
                if (_legacyPasswordLogin is not null && authority != "scm")
                {
                    var legacy = await _legacyPasswordLogin.RestoreAsync(cancellationToken);
                    cancellationToken.ThrowIfCancellationRequested();
                    if (_disposed || _localModeSessionLoopsStopped || _oauth.RouteState?.Stopped == true) return;
                    if (legacy.Result.Outcome != "absent")
                    {
                        beginPublication?.Invoke();
                        _restoreAttempted = true;
                        _credentialTemporarilyUnavailable = false;
                        _reauthorizationRequired = false;
                        var unavailable = legacy.Result.Outcome == "unavailable";
                        if (legacy.Credential is not null)
                        {
                            var displayName = unavailable && _legacySession == legacy.Credential
                                ? _legacyDisplayName : legacy.DisplayName;
                            var identity = unavailable && _legacySession == legacy.Credential ? _legacyIdentity : legacy.Identity;
                            var avatar = unavailable && _legacySession == legacy.Credential ? _legacyAvatarImageData : legacy.AvatarImageData;
                            if (_legacySession != legacy.Credential || _legacyRestoreUnavailable != unavailable ||
                                _legacyDisplayName != displayName || _legacyIdentity != identity || _legacyAvatarImageData != avatar)
                                PublishLegacySession(legacy.Credential, unavailable, displayName, identity, avatar, legacy.Entitlements);
                        }
                        else if (legacy.Result.Outcome == "rejected")
                            PublishSession(null, reauthorizationRequired: false);
                        else
                            _legacyRestoreUnavailable = unavailable;
                        return;
                    }
                }
                flight = new(Generation);
                ownsDisplay = WantsRestoreDisplay;
                void ObserveDisplay(ScmRestoreDisplayRead read)
                {
                    if (cancellationToken.IsCancellationRequested) { read.Dispose(); return; }
                    var scope = ObserveRestoreDisplay(read);
                    Volatile.Write(ref flight.Display, scope);
                    if (cancellationToken.IsCancellationRequested) scope?.Dispose();
                }

                // OAuth owns the transport. Its initiating wrapper also carries the
                // request token required by the restore-display transaction.
                cancellationToken.ThrowIfCancellationRequested();
                wait = _oauth.TryRestoreSessionAsync(cancellationToken, ownsDisplay ? ObserveDisplay : null);
                if (_oauth.PendingRestoreFlight is Task<ScmOAuthSession?> transport)
                {
                    flight.Transport = transport;
                    _hostRestoreFlight = flight;
                }
            }
        }
        finally
        {
            _mutationGate.Release();
        }

        try
        {
            var completion = waitOutsideDispatch is not null && !wait.IsCompleted
                ? waitOutsideDispatch(wait)
                : Task.WhenAny(wait);
            RestoreWaitStarted?.Invoke();
            await completion;

            cancellationToken.ThrowIfCancellationRequested();
            await _mutationGate.WaitAsync(cancellationToken);
            try
            {
                lock (_realtimeGate)
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    // One waiter applies this flight. Other waiters project the
                    // resulting state, including any newer login or logout.
                    if (!ReferenceEquals(_hostRestoreFlight, flight)) return;
                    _hostRestoreFlight = null;
                    var outcome = _oauth.LastSessionRestoreOutcome;
                    if (_disposed || _localModeSessionLoopsStopped || _oauth.RouteState?.Stopped == true || flight.Generation != Generation ||
                        !ReferenceEquals(flight.Transport, _oauth.PendingRestoreFlight))
                        return;

                    ScmOAuthSession? restored;
                    try { restored = wait.GetAwaiter().GetResult(); }
                    catch (HttpRequestException) { restored = null; }
                    catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested &&
                        outcome == ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable) { restored = null; }
                    catch (TimeoutException) when (outcome == ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable) { restored = null; }
                    catch (InvalidOperationException) when (outcome == ScmSessionRestoreOutcome.ReauthorizationRequired) { restored = null; }

                    if (restored is not null && restored.CredentialVersion != _oauth.CurrentCredentialVersion) return;
                    beginPublication?.Invoke();
                    _restoreAttempted = true;
                    _credentialTemporarilyUnavailable = outcome == ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable;
                    _reauthorizationRequired = outcome == ScmSessionRestoreOutcome.ReauthorizationRequired;
                    if (restored is not null)
                        PublishRestoredSession(restored, Volatile.Read(ref flight.Display));
                }
            }
            finally { _mutationGate.Release(); }
        }
        finally
        {
            if (wait.IsFaulted) _ = wait.Exception;
            if (ownsDisplay && cancellationToken.IsCancellationRequested) Volatile.Read(ref flight.Display)?.Dispose();
        }
    }

    private async Task<IReadOnlyList<AccountBridgeTimeZone>> LoadDirectoryAsync(
        CancellationToken cancellationToken, bool strictFailures = false)
    {
        try
        {
            var directory = await _oauth.LoadTimeZoneDirectoryAsync(cancellationToken);
            return directory
                .Select(entry => new AccountBridgeTimeZone(entry.Value, entry.Label, entry.Offset))
                .ToArray();
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception) when (strictFailures)
        {
            var failure = AccountProfileReadFailures.Directory(exception);
            if (failure is null) throw;
            throw failure;
        }
        catch (Exception exception) when (exception is HttpRequestException or InvalidOperationException)
        {
            throw new AccountBridgeHostException(
                AccountBridgeStableErrors.ProfileDirectoryUnavailable,
                retryable: true);
        }
    }

    private AccountBridgeSessionProjection ProjectCurrent()
    {
        var session = _session;
        if (session is not null)
        {
            var missingScopes = _oauth.CurrentAuthorizationFor(session).MissingAuthorizationScopes;
            return new AccountBridgeSessionProjection(
                "signedIn",
                Generation,
                ToContext(session),
                _scmDisplayCallSign ?? EmptyToNull(session.DisplayName),
                null, _scmAvatarImageData,
                MissingAuthorizationScopes: missingScopes.Count == 0 ? null : missingScopes);
        }

        if (_legacySession is { } legacy)
            return new AccountBridgeSessionProjection(
                _legacyRestoreUnavailable ? "legacyUnavailable" : "legacySignedIn",
                Generation, LegacyContext, _legacyDisplayName ?? legacy.AccountName, null, _legacyAvatarImageData,
                AccountDisplayLabel.Mask(legacy.AccountName));

        return new AccountBridgeSessionProjection(
            _reauthorizationRequired
                ? "reauthorizationRequired"
                : _credentialTemporarilyUnavailable
                    ? "credentialTemporarilyUnavailable"
                    : "signedOut",
            Generation,
            null,
            null,
            null);
    }

    private static AccountBridgeProfileProjection ProjectProfile(
        ScmSelfProfileContract profile,
        string source,
        DateTimeOffset? cachedAtUtc,
        IReadOnlyList<AccountBridgeTimeZone> directory, DateTimeOffset? observedAtUtc = null)
    {
        var normalized = profile.Normalize();
        return new AccountBridgeProfileProjection(
            new AccountBridgeProfile(
                normalized.DisplayName,
                normalized.AvatarUrl,
                source == "cache" ? null : normalized.Email,
                normalized.Locale,
                normalized.TimeZone),
            source,
            cachedAtUtc,
            SupportedLocales,
            directory,
            observedAtUtc);
    }

    internal static AccountBridgeOfficialFleetProjection ProjectOfficialFleet(
        ScmBootstrapSnapshot snapshot,
        DateTimeOffset observedAtUtc)
    {
        var fleets = snapshot.Fleets;
        if (fleets is null || fleets.Length > 1 || fleets.Any(fleet => fleet is null))
        {
            throw InvalidOfficialFleetData();
        }

        var primary = snapshot.PrimaryFleet;
        if (primary is not null &&
            (fleets.Length != 1 ||
             primary.Id != fleets[0].Id ||
             primary.Sid != fleets[0].Sid ||
             primary.Name != fleets[0].Name ||
             primary.LogoUrl != fleets[0].LogoUrl ||
             primary.RankName != fleets[0].RankName ||
             primary.RankValue != fleets[0].RankValue ||
             primary.Primary != fleets[0].Primary))
        {
            throw InvalidOfficialFleetData();
        }

        var resourceVersion = snapshot.ResourceVersions is { } versions &&
                              versions.TryGetValue("fleets", out var value)
            ? (long?)value
            : null;
        if (resourceVersion < 0)
        {
            throw InvalidOfficialFleetData();
        }
        var fleet = primary ?? fleets.SingleOrDefault();
        if (fleet is null)
        {
            return new AccountBridgeOfficialFleetProjection(
                "notMember",
                null,
                "live",
                resourceVersion,
                observedAtUtc);
        }

        var sid = EmptyToNull(fleet.Sid);
        var name = EmptyToNull(fleet.Name);
        if (fleet.Id <= 0 ||
            sid is null ||
            name is null ||
            fleet.RankValue is < 0 or > 127)
        {
            throw InvalidOfficialFleetData();
        }

        var logoUrl = EmptyToNull(fleet.LogoUrl);
        if (logoUrl is not null &&
            (!Uri.TryCreate(logoUrl, UriKind.Absolute, out var logoUri) ||
             logoUri.Scheme != Uri.UriSchemeHttps ||
             string.IsNullOrEmpty(logoUri.Host) ||
             !string.IsNullOrEmpty(logoUri.UserInfo)))
        {
            throw InvalidOfficialFleetData();
        }

        return new AccountBridgeOfficialFleetProjection(
            "member",
            new AccountBridgeOfficialFleetSummary(
                $"officialFleet:{fleet.Id}",
                sid,
                name,
                logoUrl,
                EmptyToNull(fleet.RankName),
                // SCM custom-rank values are not normalized RSI star counts.
                // Keep the official title; a verified star projection is unavailable.
                null),
            "live",
            resourceVersion,
            observedAtUtc);
    }

    private static AccountBridgeHostException InvalidOfficialFleetData() => new(
        AccountBridgeStableErrors.OfficialFleetDataInvalid);

    private static ScmProfilePatchContract ToProfilePatch(
        AccountBridgePreferencePatch patch)
    {
        try
        {
            var contract = new ScmProfilePatchContract(
                patch.Locale.IsSpecified
                    ? ScmProfilePatchField.Set(patch.Locale.Value)
                    : ScmProfilePatchField.Unspecified,
                patch.TimeZone.IsSpecified
                    ? ScmProfilePatchField.Set(patch.TimeZone.Value)
                    : ScmProfilePatchField.Unspecified);
            _ = contract.ToWirePayload();
            return contract;
        }
        catch (ArgumentException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ProfileWriteConflict);
        }
    }

    private ScmOAuthSession RequireSession(BridgeAccountContext context)
    {
        // A missing session during a temporary recovery failure is a connection
        // problem, not a sign-in request. Present sessions keep each caller's own
        // guard (and its diagnostic classification).
        var session = _session ?? throw MissingSessionError();
        var current = ToContext(session);
        if (!context.Environment.Equals(current.Environment, StringComparison.OrdinalIgnoreCase) ||
            !context.Authority.Equals(current.Authority, StringComparison.OrdinalIgnoreCase) ||
            !context.Subject.Equals(current.Subject, StringComparison.Ordinal))
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }

        return session;
    }

    private void PublishSession(ScmOAuthSession? session, bool reauthorizationRequired,
        LegacyMigrationCredential? legacy = null, bool legacyUnavailable = false, string? legacyDisplayName = null,
        ScmGameIdentitySnapshot? legacyIdentity = null, string? legacyAvatarImageData = null, ScmOverlayEntitlementSnapshot? legacyEntitlements = null)
    {
        lock (_realtimeGate)
            PublishSessionCore(session, reauthorizationRequired, legacy, legacyUnavailable, legacyDisplayName,
                legacyIdentity, legacyAvatarImageData, legacyEntitlements);
    }

    private void PublishSessionCore(ScmOAuthSession? session, bool reauthorizationRequired,
        LegacyMigrationCredential? legacy, bool legacyUnavailable, string? legacyDisplayName,
        ScmGameIdentitySnapshot? legacyIdentity, string? legacyAvatarImageData, ScmOverlayEntitlementSnapshot? legacyEntitlements) =>
        PublishSessionState(session, reauthorizationRequired, legacy, legacyUnavailable, legacyDisplayName,
            legacyIdentity, legacyAvatarImageData, legacyEntitlements, null);

    private void PublishSessionState(ScmOAuthSession? session, bool reauthorizationRequired,
        LegacyMigrationCredential? legacy, bool legacyUnavailable, string? legacyDisplayName,
        ScmGameIdentitySnapshot? legacyIdentity, string? legacyAvatarImageData, ScmOverlayEntitlementSnapshot? legacyEntitlements,
        AccountRestoreDisplayScope? restoredDisplay)
    {
        var retiredOwner = _session is { } previousSession
            ? new BridgeAccountContext(_environment, previousSession.AuthorityId, previousSession.Subject) : null;
        var generation = ReserveSessionGeneration(); // Exhaustion cannot partially publish new identity under an old generation.
        ReplaceHeartbeatGeneration(generation);
        ClearFleetNavigation();
        ClearOfficialFleetProfileTargets();
        Volatile.Write(ref _fleetPublicSource, null);
        _profileReadSnapshot = null;
        _profileReadCacheSuppressed = false;
        lock (_loginGate) { _compatibilityCancellation?.Cancel(); }
        StopAccountRealtime();
        StopRoomMembershipKeepalive();
        StopParticipantLoop();
        _compatibilityReader?.Reset();
        Volatile.Write(ref _localOwnerBinding, null);
        lock (LocalRecordsCommitGate)
        {
            LocalRecords?.OwnerChanged(null, generation);
            _legacySession = legacy;
            _legacyDisplayName = legacyDisplayName;
            _legacyIdentity = legacyIdentity;
            _legacyAvatarImageData = legacyAvatarImageData;
            _scmAvatarImageData = null;
            _scmAvatarShown = false;
            _scmAvatarShownImage = null;
            _rsiAvatarCache = null;
            _avatarClearedOwner = null;
            Volatile.Write(ref _keptAvatarImage, null);
            _scmDisplayCallSign = null;
            _legacyEntitlements = legacyEntitlements;
            _legacyRestoreUnavailable = legacyUnavailable;
            _session = session;
            if (session is not null) _freshSignInPending = false;
            _restoreAttempted = true;
            _credentialTemporarilyUnavailable = false;
            _reauthorizationRequired = reauthorizationRequired;
            Interlocked.Exchange(ref _generation, generation);
            // Core peers and the friend match belong to the retired owner.
            _oauth.ForgetUnifiedDirect();
            _friendIdentities.Clear();
            _friends?.ClearSearchAvatars();
            _oauth.RetireTradeBubblePeers();
            _othersChatBubbles.Clear();
            _coreSpaceAvatars.Clear();
            _communities?.ClearOfficialChatAuthorDisplay();
            LocalRecords?.StartOverlaySegment();
        }
        if (session is not null) restoredDisplay?.BindAuthenticated(ToContext(session), generation);
        _communities?.InvalidateProfileEdits();
        _communities?.InvalidateHangarEdits();
        _communities?.InvalidateRolesEdits();
        _communities?.InvalidateMemberRoleEdits();
        _communities?.InvalidateMemberRemovalEdits();
        _communities?.InvalidateOwnershipTransferEdits();
        _communities?.InvalidateInvitePreviews();
        if (retiredOwner is not null) AuthenticatedSessionRetired?.Invoke(retiredOwner);
        RelayServicePolicy.Current.ForgetMigrated();
        AccountChanged?.Invoke(generation);
        EnsureAccountRealtime();
        EnsureRoomMembershipKeepalive();
        EnsureParticipantLoop();
    }

    private void PublishLegacySession(LegacyMigrationCredential credential, bool unavailable = false, string? displayName = null,
        ScmGameIdentitySnapshot? identity = null, string? avatarImageData = null, ScmOverlayEntitlementSnapshot? entitlements = null)
    {
        // A separate Relay authority; RequireSession still rejects SCM-only operations.
        PublishSession(null, reauthorizationRequired: false, legacy: credential, legacyUnavailable: unavailable, legacyDisplayName: displayName, legacyIdentity: identity, legacyAvatarImageData: avatarImageData, legacyEntitlements: entitlements);
    }

    private void OnAuthorizationScopesChanged(ScmOAuthSession updated)
    {
        var generation = Generation;
        var owner = _session;
        if (!_disposed && owner is not null && owner.AuthorityId == updated.AuthorityId &&
            owner.Subject == updated.Subject && generation == Generation)
            AuthorizationUpgradeChanged?.Invoke(generation);
    }

    private void OnSessionInvalidated(OAuthPkceClient source, ScmOAuthSession invalidated)
    {
        lock (_realtimeGate)
        {
            var current = _session;
            if (current is null ||
                !current.AuthorityId.Equals(invalidated.AuthorityId, StringComparison.Ordinal) ||
                !current.Subject.Equals(invalidated.Subject, StringComparison.Ordinal) ||
                source.CurrentCredentialVersion is { } version && version != invalidated.CredentialVersion)
                return;
            // Retire the rejected owner's cache before publishing a new
            // generation makes the in-flight read's owner check fail.
            InvalidateAccountProfileCache(CurrentRoute());
            PublishSession(null, reauthorizationRequired: true);
        }
    }

    private void OnStoredCredentialRejected(string authority, string subject)
    {
        // Cold restoration has no installed session to retire. The OAuth writer
        // supplies its exact rejected owner while excluding a replacement login.
        if (!_disposed) AuthenticatedSessionRetired?.Invoke(new(_environment, authority, subject));
    }

    private AccountRouteIdentity CurrentRoute()
    {
        var session = _session ??
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        return AccountRouteIdentity.Create(
            _environment,
            session.AuthorityId,
            session.Subject,
            legacyAccountId: null);
    }

    private BridgeAccountContext ToContext(ScmOAuthSession session) =>
        new(_environment, session.AuthorityId, session.Subject);

    private static void RequireSameSession(
        ScmOAuthSession expected,
        ScmOAuthSession actual)
    {
        if (!expected.AuthorityId.Equals(actual.AuthorityId, StringComparison.Ordinal) ||
            !expected.Subject.Equals(actual.Subject, StringComparison.Ordinal))
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
    }

    private static string? EmptyToNull(string? value) =>
        string.IsNullOrWhiteSpace(value) ? null : value.Trim();

    public void Dispose()
    {
        lock (_loginGate)
        {
            if (_disposed) return;
            lock (LocalRecordsCommitGate)
            {
                LocalRecords?.Stop();
                _disposed = true;
            }
            ClearFleetNavigation();
            ClearOfficialFleetProfileTargets();
            Volatile.Write(ref _fleetPublicSource, null);
            _profileReadSnapshot = null;
            _compatibilityCancellation?.Cancel();
            _legacyLoginCancellation?.Cancel();
        }
        StopHeartbeatAccount();
        var businessExit = RetireFirstUseBusinessAdmissionAsync();
        _ = businessExit.ContinueWith(task => _ = task.Exception, CancellationToken.None,
            TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        if (_oauth.RouteState is { } routeState)
        {
            routeState.RuntimeChanged -= RuntimeRouteChanged;
            routeState.Takeover.Changed -= TakeoverChanged;
        }
        _compatibilityReader?.Dispose();
        StopParticipantLoop();
        StopAccountRealtime();
        StopRoomMembershipKeepalive();
        _activityLifetime.Cancel();
        _passwordRecovery?.Dispose();
        _legacyPasswordLogin?.Dispose();
        _partyRooms?.Dispose();
        _friends?.Dispose();
        _accountSafety?.Dispose();
        LegacyMigration?.Dispose();
        _dailySupport?.Dispose();
        _communities?.Dispose();
        _hangarMedia?.Dispose();
        _privacyWriter?.Dispose();
        _oauth.SessionInvalidated -= OnSessionInvalidated;
        _oauth.AuthorizationScopesChanged -= OnAuthorizationScopesChanged;
        _oauth.StoredCredentialRejected -= OnStoredCredentialRejected;
        _oauth.StationTradeDiscovered -= OnStationTradeDiscovered;
        lock (_loginGate)
        {
            _loginCancellation?.Cancel();
            _loginCancellation = null;
        }

        DisposeInstalledAccountExtensions();
        DisposeMutationGateAfterFirstUseResume();
    }

    // Optional installed account modules share disposal, never credentials or
    // policy through this erased-on-public-build lifecycle seam.
    partial void DisposeInstalledAccountExtensions();
}
