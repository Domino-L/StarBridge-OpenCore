using System.Collections.Concurrent;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private ShipKeyStore? _shipKeys;
    private readonly ConcurrentDictionary<(BridgeAccountContext, long), bool> _shipKeySupport = new();

    internal void ConfigureShipKeys(ShipKeyStore store) => _shipKeys = store;

    internal async Task<ShipKeySecret> RequireShipKeyAsync(BridgeAccountContext context, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if (_shipKeys is not { } store || _session is null)
            throw new AccountBridgeHostException(ShipKeyGate.UnsupportedCode);

        var generation = Generation;
        var kept = store.Read(context);
        if (_shipKeySupport.TryGetValue((context, generation), out var support) && support && kept is not null)
            return kept;

        try
        {
            var fetched = await WithShipScopeSessionAsync(context, generation, () => { },
                (session, adopt, ct) => _oauth.ReadShipKeyAsync(session, ct, adopt), token).ConfigureAwait(false);
            var saved = store.Save(context, fetched);
            _shipKeySupport[(context, generation)] = true;
            return saved;
        }
        catch (AccountBridgeHostException error) when (error.Code == ShipKeyGate.UnsupportedCode)
        {
            _shipKeySupport[(context, generation)] = false;
            throw;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (Exception error) when (error is not (OutOfMemoryException or StackOverflowException))
        {
            token.ThrowIfCancellationRequested();
            if (kept is not null && generation == Generation && HasShipKey(context)) return kept;
            throw new AccountBridgeHostException(ShipKeyGate.UnavailableCode, retryable: true);
        }
    }

    internal bool HasShipKey(BridgeAccountContext context) =>
        (!_shipKeySupport.TryGetValue((context, Generation), out var support) || support) && CachedShipKey(context) is not null;

    internal string? CachedHangarInstanceKey(BridgeAccountContext context, LocalHangarSnapshot snapshot, string shipId) =>
        CachedShipKey(context) is { } cached && cached.Map(snapshot).TryKey(shipId, out var key) ? key : null;

    private ShipKeySecret? CachedShipKey(BridgeAccountContext context) =>
        !_disposed && _session is not null && CurrentContext == context ? _shipKeys?.Read(context) : null;

    internal async Task<LocalHangarStore.ImageScopeRemote> SyncHangarImageScopeAsync(BridgeAccountContext context,
        LocalHangarStore.ImageScopeKeyedWork work, Action current, CancellationToken token)
    {
        async Task<bool> DeleteRestrictedMedia()
        {
            if (!work.Dirty || work.DeleteInstanceIds.Length == 0) return true;
            if (RelayServicePolicy.Current.Blocked(Updates.RelayFeature.ShipImages)) return false;
            return await ExecuteHangarMediaAsync(context, async (bearer, owner, mediaCurrent, ct) =>
            {
                await _hangarMedia!.DeleteRestrictedMediaAsync(bearer, owner, work.DeleteInstanceIds,
                    () => { current(); mediaCurrent(); }, ct);
                return true;
            }, token).ConfigureAwait(false);
        }

        var generation = Generation;
        LocalHangarStore.ImageScopeRemote result;
        try
        {
            result = await WithShipScopeSessionAsync(context, generation, current,
                (session, adopt, ct) => _oauth.SyncShipImageScopeAsync(session, work, current, ct, adopt), token).ConfigureAwait(false);
        }
        catch (AccountBridgeHostException error) when (error.Code == OAuthPkceClient.ShipImageScopeUnsupported)
        {
            _shipKeySupport[(context, generation)] = false;
            // The local choice still requires removal of the Japanese upload. Keep the list change pending.
            await DeleteRestrictedMedia().ConfigureAwait(false);
            throw;
        }
        var cleaned = await DeleteRestrictedMedia().ConfigureAwait(false);
        current();
        return result with { MediaPending = !cleaned };
    }

    private async Task<T> WithShipScopeSessionAsync<T>(BridgeAccountContext context, long generation, Action current,
        Func<ScmOAuthSession, Action<ScmOAuthSession>, CancellationToken, Task<(T Result, ScmOAuthSession ActiveSession)>> send,
        CancellationToken token)
    {
        var session = RequireSession(context);
        void Adopt(ScmOAuthSession active)
        {
            token.ThrowIfCancellationRequested();
            current();
            if (_disposed || Generation != generation) throw new BridgeStaleGenerationException(generation, Generation);
            RequireSameSession(session, RequireSession(context));
            CommitSharingSession(new RelayRequestSession(session), new RelayRequestSession(active));
        }
        var result = await send(session, Adopt, token).ConfigureAwait(false);
        Adopt(result.ActiveSession);
        return result.Result;
    }
}
