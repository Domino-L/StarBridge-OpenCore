using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Auth.OAuthPkceClient;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Protected by _realtimeGate alongside session publication. A null result is cacheable.
    private sealed record CoreSpaceAvatarEntry(string? Url, DateTimeOffset Expires, long Order);
    private readonly Dictionary<(string Owner, long Id), CoreSpaceAvatarEntry> _coreSpaceAvatars = [];
    private long _coreSpaceAvatarOrder;
    private const int MaximumCoreSpaceAvatars = 1000;
    // Until the Java route is deployed it answers 404/405/501: skip the lookup for everybody for a while
    // instead of retrying every 30 seconds per roster. Protected by _realtimeGate.
    private static readonly TimeSpan ScmMemberAvatarsRouteMissingBackoff = TimeSpan.FromMinutes(30);
    private DateTimeOffset _scmMemberAvatarsRouteMissingUntil = DateTimeOffset.MinValue;

    internal async Task<IReadOnlyDictionary<long, string?>> ReadCoreSpaceAvatarsAsync(
        BridgeAccountContext context, long generation, CoreSpaceRoster roster,
        IReadOnlyDictionary<long, bool> visibility, CancellationToken token)
    {
        ScmOAuthSession Current()
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || Generation != generation) throw new BridgeStaleGenerationException(generation, Generation);
            return RequireSession(context);
        }

        var result = new Dictionary<long, string?>();
        var missing = new List<long>();
        string owner;
        lock (_realtimeGate)
        {
            var session = Current();
            if (!session.Capabilities.Contains("profile.read", StringComparer.Ordinal)) return result;
            owner = ChatOwner(session);
            var now = MarketTraderClock();
            // Route missing: only the Core RSI fallback applies; nothing is cached per member.
            if (now < _scmMemberAvatarsRouteMissingUntil) return result;
            foreach (var member in roster.Members)
            {
                var id = member.UserId;
                if (id != roster.ActorId && (!visibility.GetValueOrDefault(id) || _oauth.IsCachedBlocked(owner, id)))
                    continue;
                if (_coreSpaceAvatars.TryGetValue((owner, id), out var entry) && entry.Expires > now)
                    result[id] = entry.Url;
                else missing.Add(id);
            }
        }
        if (missing.Count == 0) return result;

        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(TimeSpan.FromSeconds(2));
        foreach (var batch in missing.Chunk(MaximumScmMemberAvatars))
        {
            ScmOAuthSession session;
            long[] ids;
            lock (_realtimeGate)
            {
                session = Current();
                ids = batch.Where(id => id == roster.ActorId || !_oauth.IsCachedBlocked(owner, id)).ToArray();
            }
            if (ids.Length == 0) continue;

            (Dictionary<long, string?> Result, ScmOAuthSession ActiveSession)? reply = null;
            if (!budget.IsCancellationRequested)
            {
                try
                {
                    reply = await _oauth.ReadScmMemberAvatarsAsync(session, ids, budget.Token)
                        .WaitAsync(budget.Token).ConfigureAwait(false);
                }
                catch (HttpRequestException missingRoute) when (!token.IsCancellationRequested &&
                    missingRoute.StatusCode is System.Net.HttpStatusCode.NotFound or
                        System.Net.HttpStatusCode.MethodNotAllowed or System.Net.HttpStatusCode.NotImplemented)
                {
                    lock (_realtimeGate)
                        _scmMemberAvatarsRouteMissingUntil = MarketTraderClock() + ScmMemberAvatarsRouteMissingBackoff;
                    return result;
                }
                catch (Exception) when (!token.IsCancellationRequested)
                {
                    // A rejected batch or elapsed budget cannot fail the Core read.
                }
            }

            lock (_realtimeGate)
            {
                Current();
                if (reply is { } success)
                    CommitSharingSession(new RelayRequestSession(session), new RelayRequestSession(success.ActiveSession));
                var expires = MarketTraderClock() + (reply is null ? TimeSpan.FromSeconds(30) : TimeSpan.FromMinutes(5));
                foreach (var id in ids)
                {
                    if (id != roster.ActorId && _oauth.IsCachedBlocked(owner, id)) continue;
                    var key = (owner, id);
                    if (_coreSpaceAvatars.Count >= MaximumCoreSpaceAvatars && !_coreSpaceAvatars.ContainsKey(key))
                        _coreSpaceAvatars.Remove(_coreSpaceAvatars.MinBy(pair => pair.Value.Order).Key);
                    var url = reply?.Result[id];
                    _coreSpaceAvatars[key] = new(url, expires, ++_coreSpaceAvatarOrder);
                    result[id] = url;
                }
            }
        }
        return result;
    }
}
