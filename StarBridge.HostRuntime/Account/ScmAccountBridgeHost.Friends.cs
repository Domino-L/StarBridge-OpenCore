namespace StarBridge.HostRuntime.Account;

using System.Diagnostics;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

internal sealed partial class ScmAccountBridgeHost
{
    // Two-minute friend-identity results; emptied with the owner (see the generation exchange).
    private FriendIdentityCache? _friendIdentityCache;
    private FriendIdentityCache _friendIdentities =>
        LazyInitializer.EnsureInitialized(ref _friendIdentityCache, () => new FriendIdentityCache(FriendIdentityTime));

    /// Tests advance this clock to expire friend-identity results.
    internal TimeProvider? FriendIdentityTime { get; init; }

    public async Task<object> WaitSocialActivityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        => await WaitActivityAsync(context, payload, token, false);

    public async Task<object> WaitCommunityActivityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        => await WaitActivityAsync(context, payload, token, true);

    private async Task<object> WaitActivityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token, bool community)
    {
        FriendsReader.ParseActivity(payload);
        var session = await ReadDirectRelaySessionAsync(context, token).ConfigureAwait(false);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("friends.read_unavailable");
        // The snapshot can recover a previously committed refresh. The wait
        // itself runs outside the write barrier without delaying send/logout.
        var result = await reader.WaitActivityAsync(session.AccessToken, payload, token, community);
        if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
        RequireSameRelaySession(RequireRelaySession(context), session);
        if (!community) QueueBackgroundFriendActivity(context, generation, session.AccessToken);
        return result;
    }

    public async Task<FriendsView> ReadFriendsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var started = System.Diagnostics.Stopwatch.GetTimestamp();
        try
        {
            var result = await ReadFriendsCoreAsync(context, payload, token);
            FriendsReadProbeDiagnostics.RecordResult(FriendsProbePhase.HostBoundary,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), result.Friends.Length);
            return result;
        }
        catch (Exception error)
        {
            FriendsReadProbeDiagnostics.RecordResult(FriendsProbePhase.HostBoundary,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), 0, error);
            throw;
        }
    }

    private async Task<FriendsView> ReadFriendsCoreAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        // Refresh and any 401 retry share the budget from entry to this read.
        var searchStartedAt = Stopwatch.GetTimestamp();
        var query = FriendsReader.ParseQuery(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("friends.read_unavailable");
        var observe = query is null && ObservePlayerActivity();
        var sequence = Interlocked.Increment(ref _playerActivitySequence);
        var displayLease = query is null
            ? await (FriendsReadStarting?.Invoke(context, generation, FriendsReader.WantsCachedDisplay(payload), token) ?? Task.FromResult<OfflineFriendsReadLease?>(null)) : null;
        var displayOutcome = OfflineFriendsReadOutcome.Abandoned;
        FriendsView? displayResult = null;
        void CurrentSearch() {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        try
        {
            RelayServicePolicy.Current.Require(Updates.RelayFeature.Friends);
            var result = await SendRelayRequestAsync(session,
                (active, ct) => query is not null && active.Scm is { } scm
                    ? reader.ReadScmSearchAsync(active.AccessToken, query, (q, cancellation) => _oauth.SearchParticipantsAsync(scm, q, cancellation),
                        ct, FriendScope(context, generation), CurrentSearch, searchStartedAt: searchStartedAt)
                    : query is null && active.Scm is { } directoryScm
                        ? reader.ReadScmDirectoryAsync(active.AccessToken, (id, cancellation) => _friendIdentities.ReadAsync(FriendScope(context, generation), id,
                                (friend, ct2) => _oauth.ReadFriendIdentityAsync(directoryScm, friend, ct2), cancellation),
                            ct, FriendScope(context, generation), observe, CurrentSearch)
                        : reader.ReadAsync(active.AccessToken, query, ct, FriendScope(context, generation), observe, sharing: true), token);
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
            CommitSharingSession(session, result.ActiveSession);
            if (observe) PublishPlayerActivity(context, generation, sequence, Notifications.PlayerActivitySources.Friends(result.Result));
            displayResult = !UnifiedDirectEnabled ? result.Result : query is null
                ? WithPreparedCoreChat(context, reader, result.ActiveSession.AccessToken, generation, result.Result)
                : await WithCoreChatAsync(context, reader, result.ActiveSession.AccessToken, generation, result.Result, token);
            displayOutcome = OfflineFriendsReadOutcome.Success;
            return displayResult;
        }
        catch (ScmApiAuthenticationException)
        { displayOutcome = OfflineFriendsReadOutcome.Rejected; throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
        catch (AccountBridgeHostException error)
        {
            displayOutcome = RelayServicePolicy.IsUnavailable(error.Code) ||
                error.Code == "friends.read_transient" && error.Retryable
                ? OfflineFriendsReadOutcome.Transient : OfflineFriendsReadOutcome.Rejected;
            throw;
        }
        finally
        {
            FinishFriendsDisplay(displayLease, generation, displayOutcome, displayResult);
        }
    }

    private static string FriendScope(BridgeAccountContext context, long generation) => JsonSerializer.Serialize(context) + ":" + generation;

    public async Task<object> ReadDirectMessagesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        if (UnifiedDirectEnabled) return await ReadUnifiedDirectAsync(context, payload, token);
        FriendsReader.ParseChatRead(payload);
        var session = RequireRelaySession(context); var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("directMessages.unavailable");
        try {
            var result = await SendRelayRequestAsync(session,
                (active, ct) => reader.ReadChatAsync(active.AccessToken, payload, ct, FriendScope(context, generation), JsonSerializer.Serialize(context)), token);
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
            _session = result.ActiveSession.Scm;
            return result.Result;
        } catch (ScmApiAuthenticationException) { throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
    }

    public async Task<object> MarkDirectMessagesReadAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        if (UnifiedDirectEnabled) return await MarkUnifiedDirectReadAsync(context, payload, token);
        FriendsReader.ParseChatMarkRead(payload);
        var session = RequireRelaySession(context); var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("directMessages.unavailable");
        void Current() {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        try {
            var result = await SendRelayRequestAsync(session,
                (active, ct) => reader.MarkChatReadAsync(active.AccessToken, payload, ct, FriendScope(context, generation), Current), token);
            Current();
            _session = result.ActiveSession.Scm;
            return result.Result;
        } catch (ScmApiAuthenticationException) { throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
    }

    public async Task<object> SendDirectMessageAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        if (UnifiedDirectEnabled) return await SendUnifiedDirectAsync(context, payload, token);
        FriendsReader.ParseChatSend(payload);
        var session = RequireRelaySession(context); var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("directMessages.unavailable");
        void Current() {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        try {
            var result = await SendRelayRequestAsync(session,
                (active, ct) => reader.SendChatAsync(active.AccessToken, payload, ct, FriendScope(context, generation), Current), token);
            Current();
            _session = result.ActiveSession.Scm;
            return result.Result;
        } catch (ScmApiAuthenticationException) { throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired); }
    }

    public async Task<FriendCommandView> ExecuteFriendAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        FriendsReader.ParseCommand(payload);
        var session = RequireRelaySession(context);
        var generation = Generation;
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var reader = _friends ?? throw new AccountBridgeHostException("friends.read_unavailable");
        RelayServicePolicy.Current.Require(Updates.RelayFeature.Friends);
        OfflineFriendsReadLease? displayLease;
        try { displayLease = await (FriendsReadStarting?.Invoke(context, generation, false, token) ?? Task.FromResult<OfflineFriendsReadLease?>(null)); }
        catch (AccountBridgeHostException error) when (error.Code == "friends.read_transient" && error.Retryable)
        { return new("rejected", "refreshRequired"); } // Guard failed before any preflight or POST.
        var displayOutcome = OfflineFriendsReadOutcome.Abandoned;
        FriendsView? displayResult = null;
        void Current() {
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        try {
            var result = await SendRelayRequestAsync(session,
                (active, ct) => reader.ExecuteAsync(active.AccessToken, payload, ct, FriendScope(context, generation), Current,
                    active.Scm is { } scm ? (q, cancellation) => _oauth.SearchParticipantsAsync(scm, q, cancellation) : null), token);
            Current();
            _session = result.ActiveSession.Scm;
            displayResult = result.Result.Directory is { } directory && UnifiedDirectEnabled
                ? await WithCoreChatAsync(context, reader, result.ActiveSession.AccessToken, generation, directory, token)
                : result.Result.Directory;
            displayOutcome = result.Result.Status switch {
                "accepted" when displayResult is not null => OfflineFriendsReadOutcome.ConfirmedWrite,
                "rejected" when result.Result.Error is "busy" or "rateLimited" or "cooldown" or "tooManyPending" or "rejected"
                    => OfflineFriendsReadOutcome.Unchanged,
                "rejected" when result.Result.Error is "identityUnavailable" or "forbidden" => OfflineFriendsReadOutcome.Rejected,
                _ => OfflineFriendsReadOutcome.Abandoned
            };
            return result.Result with { Directory = displayResult };
        } catch (AccountBridgeHostException error) when (RelayServicePolicy.IsUnavailable(error.Code)) {
            displayOutcome = OfflineFriendsReadOutcome.Unchanged;
            throw;
        } catch (ScmApiAuthenticationException) {
            displayOutcome = OfflineFriendsReadOutcome.Rejected;
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        } finally { FinishFriendsDisplay(displayLease, generation, displayOutcome, displayResult); }
    }
}
