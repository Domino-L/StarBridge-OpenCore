using System.Collections.Concurrent;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Auth.OAuthPkceClient;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private static bool CoreSpaceProfileScope(ScmOAuthSession session) =>
        session.Capabilities.Contains("profile.read", StringComparer.Ordinal) &&
        session.Capabilities.Contains("trade.read", StringComparer.Ordinal) &&
        session.Capabilities.Contains("social.chat.read", StringComparer.Ordinal);

    private async Task<IReadOnlyDictionary<long, bool>> ReadCoreSpacePeerVisibilityAsync(object data, ScmOAuthSession session,
        Action current, CancellationToken token)
    {
        var visibility = new ConcurrentDictionary<long, bool>();
        if (session.Capabilities.Contains("profile.read", StringComparer.Ordinal) &&
            session.Capabilities.Contains("social.chat.read", StringComparer.Ordinal))
        {
            var peers = data switch
            {
                CoreSpaceRoster roster => roster.Members.Where(member => member.UserId != roster.ActorId)
                    .Select(member => member.UserId),
                CoreSpaceHistory history => history.Members.Where(member => member.UserId != history.ActorId &&
                    history.Messages.Any(message => message.SenderId == member.UserId)).Select(member => member.UserId),
                _ => []
            };
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
            budget.CancelAfter(TimeSpan.FromSeconds(3));
            try
            {
                await Parallel.ForEachAsync(peers, new ParallelOptions
                {
                    MaxDegreeOfParallelism = 4, CancellationToken = budget.Token
                }, async (peer, ct) =>
                {
                    if (!_oauth.IsCachedBlocked(ChatOwner(session), peer) &&
                        await ReadCoreSpacePeerVisibilityAsync(session, peer, current, ct).ConfigureAwait(false) is { } visible)
                        visibility.TryAdd(peer, visible);
                }).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested && budget.IsCancellationRequested)
            {
                // Display actions are optional. Keep the roster/history usable on slow checks.
            }
        }
        return visibility;
    }

    private async Task<bool?> ReadCoreSpacePeerVisibilityAsync(ScmOAuthSession session, long peer, Action current,
        CancellationToken token)
    {
        try
        {
            await _oauth.RequireCoreSpacePeerVisibleAsync(session, peer, current, token).ConfigureAwait(false);
            return true;
        }
        catch (AccountBridgeHostException error) when (error.Code == "socialSpaces.peer_hidden")
        {
            return false;
        }
        catch (Exception error) when (error is AccountBridgeHostException or ScmApiAuthenticationException or
            JsonException or InvalidOperationException or FormatException or KeyNotFoundException)
        {
            return null;
        }
    }

    // Call under the publication lock to compare the same room, session and block observation.
    private bool CoreSpaceDisclosureLocallyCurrent(CoreSpaceDisclosure disclosure, BridgeAccountContext context,
        long generation)
    {
        if (_disposed || CurrentContext != context || Generation != generation ||
            _coreSpaceTargetOwner != (context, generation) ||
            _coreSpaceTargets.GetValueOrDefault((disclosure.Kind, disclosure.Key)) != disclosure.Room)
            return false;
        var block = _oauth.CachedBlockStatus(ChatOwner(RequireSession(context)), disclosure.Peer);
        return !block.Active && block.Version == disclosure.BlockVersion;
    }

    private async Task<bool> IsCoreSpaceDisclosureCurrentAsync(CoreSpaceDisclosure disclosure,
        BridgeAccountContext context, long generation, CancellationToken token)
    {
        lock (_realtimeGate)
            if (!CoreSpaceDisclosureLocallyCurrent(disclosure, context, generation)) return false;

        var room = (disclosure.Kind, disclosure.Key);
        try
        {
            var status = await WithCoreSpacesAsync(context, async (session, current, ct) =>
            {
                var members = await _oauth.ReadCoreSpaceMembersAsync(session, room.Kind, room.Key, current, ct)
                    .ConfigureAwait(false);
                var actorCurrent = members.Any(member =>
                    member.UserId == disclosure.Actor && member.MembershipVersion == disclosure.ActorVersion);
                var peerCurrent = actorCurrent && members.Any(member =>
                    member.UserId == disclosure.Peer && member.MembershipVersion == disclosure.PeerVersion)
                    ? await ReadCoreSpacePeerVisibilityAsync(session, disclosure.Peer, current, ct).ConfigureAwait(false)
                    : false;
                return (actorCurrent, peerCurrent);
            }, token).ConfigureAwait(false);
            if (!status.actorCurrent)
                RevokeCoreSpaceTargets(context, generation, room, expected: disclosure.Room);
            else if (status.peerCurrent == false)
            {
                lock (_realtimeGate) ForgetCoreSpacePeer(disclosure);
            }
            if (status.peerCurrent != true) return false;
        }
        catch (AccountBridgeHostException error)
        {
            if (error.Code is "socialSpaces.target_unavailable" or "socialSpaces.forbidden")
                RevokeCoreSpaceTargets(context, generation, room, expected: disclosure.Room);
            return false;
        }
        lock (_realtimeGate)
            return CoreSpaceDisclosureLocallyCurrent(disclosure, context, generation);
    }

    private void RevokeCoreSpaceTargets(BridgeAccountContext context, long generation, JsonElement payload,
        long? observedRead = null)
    {
        if (!payload.TryGetProperty("kind", out var kind) || !payload.TryGetProperty("spaceKey", out var key)) return;
        RevokeCoreSpaceTargets(context, generation, (kind.GetString()!, key.GetString()!), observedRead);
    }

    private void RevokeCoreSpaceTargets(BridgeAccountContext context, long generation, (string Kind, string Key) room,
        long? observedRead = null, CoreSpaceTargets? expected = null)
    {
        lock (_realtimeGate)
        {
            if (CurrentContext != context || Generation != generation) return;
            var targets = _coreSpaceTargetOwner == (context, generation) ? _coreSpaceTargets.GetValueOrDefault(room) : null;
            if (expected is not null && targets != expected || observedRead is { } read && targets?.LastRead > read) return;
            var through = observedRead ?? Volatile.Read(ref _coreSpaceReadOrder);
            if (_coreSpaceRevocations.Count >= MaximumCoreSpaceTargetRooms && !_coreSpaceRevocations.ContainsKey(room))
            {
                var oldest = _coreSpaceRevocations.MinBy(entry => entry.Value);
                _coreSpaceRevokedThrough = Math.Max(_coreSpaceRevokedThrough, oldest.Value);
                _coreSpaceRevocations.Remove(oldest.Key);
            }
            _coreSpaceRevocations[room] = Math.Max(_coreSpaceRevocations.GetValueOrDefault(room), through);
            if (targets is not null) ForgetCoreSpaceTargets(room);
        }
    }

    // Call under the publication lock, even when evicting a room for capacity.
    private void ForgetCoreSpaceTargets((string Kind, string Key) room)
    {
        if (!_coreSpaceTargets.Remove(room, out var targets)) return;
        lock (_marketTraderGate)
            foreach (var reference in _marketTraderTargets.Where(entry => entry.Value.Disclosure?.Room == targets)
                         .Select(entry => entry.Key).ToArray())
                RemoveMarketTrader(reference);
    }

    private void ForgetCoreSpacePeer(CoreSpaceDisclosure disclosure)
    {
        var room = disclosure.Room;
        if (room.BubbleRefs.TryGetValue(disclosure.Peer, out var bubble) &&
            (!room.Bubbles.TryGetValue(bubble, out var binding) || binding.Disclosure == disclosure))
        {
            room.BubbleRefs.Remove(disclosure.Peer);
            room.Bubbles.Remove(bubble);
        }
        lock (_marketTraderGate)
            foreach (var reference in _marketTraderTargets.Where(entry => entry.Value.Disclosure == disclosure)
                         .Select(entry => entry.Key).ToArray())
                RemoveMarketTrader(reference);
    }
}
