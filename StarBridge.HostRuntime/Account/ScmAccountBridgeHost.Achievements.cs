using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost : IAchievementRemote
{
    public Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ReadSquadLeaderboardAsync(session, token, ready, track), token);
    public Task<TsgSwiftLeaderboard> ReadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ReadLeaderboardAsync(session, token, ready, track), token);
    public Task<LeaderboardConsent> ReadLeaderboardConsentAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ReadLeaderboardConsentAsync(session, token, ready, track), token);
    public Task<LeaderboardConsent> WriteLeaderboardConsentAsync(BridgeAccountContext owner, long generation, bool optIn, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.WriteLeaderboardConsentAsync(session, optIn, token, ready, track), token);
    public async Task<AchievementRarity?> ReadRarityAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
        await WithAchievementSession(owner, generation, (session, ready) => _oauth.ReadAchievementRarityAsync(session, token, ready), token);
    public Task<ContractAchievementReceipt> ObserveContractAsync(BridgeAccountContext owner, long generation, ContractObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveContractAsync(session, observation, token, ready), token);
    public async Task TriggerScmAchievementsAsync(BridgeAccountContext owner, CancellationToken token) =>
        _ = await WithAchievementSession(owner, Generation, (session, ready) => _oauth.TriggerScmAchievementsAsync(session, token, ready), token);
    public Task<ScmAchievementCatalog> ReadScmAchievementsAsync(BridgeAccountContext owner, CancellationToken token) =>
        WithAchievementSession(owner, Generation, (session, ready) => _oauth.ReadScmAchievementsAsync(session, token, ready), token);
    public Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ReadAchievementsAsync(session, token, ready), token);
    public Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation, FirstEntryObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveFirstEntryAsync(session, observation, token, ready), token);
    public Task<AchievementReceipt> ObserveCrashAsync(BridgeAccountContext owner, long generation, CrashObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveCrashAsync(session, observation, token, ready), token);
    public Task<AchievementReceipt> ObserveEscapeAsync(BridgeAccountContext owner, long generation, EscapeObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveEscapeAsync(session, observation, token, ready), token);
    public Task<AchievementReceipt> ObserveCollectionAsync(BridgeAccountContext owner, long generation, CollectionObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveCollectionAsync(session, observation, token, ready), token);
    public Task<AchievementReceipt> ObserveFirstDeathAsync(BridgeAccountContext owner, long generation, FirstDeathObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveFirstDeathAsync(session, observation, token, ready), token);
    public Task<AchievementReceipt> ObserveLastDrinkAsync(BridgeAccountContext owner, long generation, LastDrinkObservation observation, CancellationToken token, Func<bool>? allowed = null) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveLastDrinkAsync(session, observation, token, ready, allowed), token);
    public Task<CollectionItemsReceipt> ObserveCollectionItemsAsync(BridgeAccountContext owner, long generation, CollectionItemsObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveCollectionItemsAsync(session, observation, token, ready), token);
    public Task<CityAchievementReceipt> ObserveCityAsync(BridgeAccountContext owner, long generation, CityObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveCityAsync(session, observation, token, ready), token);
    public Task<HangarAchievementReceipt> ObserveHangarAsync(BridgeAccountContext owner, long generation, HangarAchievementObservation observation, CancellationToken token) =>
        WithAchievementSession(owner, generation, (session, ready) => _oauth.ObserveHangarAchievementsAsync(session, observation, token, ready), token);

    private async Task<T> WithAchievementSession<T>(BridgeAccountContext owner, long generation,
        Func<Auth.ScmOAuthSession, Action<Auth.ScmOAuthSession>, Task<(T Result, Auth.ScmOAuthSession ActiveSession)>> send, CancellationToken token)
    {
        await _mutationGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            void Current() {
                token.ThrowIfCancellationRequested();
                if (_disposed || generation != Generation || GameplayTimeContext != owner || _session is null)
                    throw new AccountBridgeHostException("achievements.account_changed");
            }
            Current(); var session = RequireSession(owner);
            var originalContext = CurrentContext;
            void Adopt(Auth.ScmOAuthSession active)
            {
                // OAuth has committed this exact refresh. Adopt before resource
                // IO and admission checks, including on a failed resource request.
                // Request cancellation cannot undo an already committed refresh.
                if (_disposed || generation != Generation || CurrentContext != originalContext ||
                    _session is null || _legacySession is not null || _localModeSessionLoopsStopped ||
                    active.AuthoritativeGameIdentity != session.AuthoritativeGameIdentity ||
                    !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                    throw new AccountBridgeHostException("achievements.account_changed");
                RequireSameSession(session, active);
                RequireSameSession(session, RequireSession(owner));
                CommitSharingSession(new RelayRequestSession(session), new RelayRequestSession(active));
            }
            var result = await send(session, Adopt).ConfigureAwait(false);
            Adopt(result.ActiveSession); Current();
            return result.Result;
        }
        finally { if (!_disposed) _mutationGate.Release(); }
    }
}
