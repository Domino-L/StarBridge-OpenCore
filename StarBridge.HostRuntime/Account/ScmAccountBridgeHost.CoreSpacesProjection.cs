using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Auth.OAuthPkceClient;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed record SpaceView(string Kind, string SpaceKey, bool IsOwner, string Name, string Description,
        string JoinMode, int Capacity, DateTimeOffset? ExpiresAt, DateTimeOffset CreatedAt);
    private sealed record SpaceMemberView(bool IsSelf, bool IsOwner, DateTimeOffset JoinedAt, string MembershipVersion,
        bool? OnlineInRoom, string? Name,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] string? Avatar,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? MemberRef,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ProfileRef,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ManageRef);
    private sealed record SpaceMessageView(long Id, long Sequence, string ClientMessageId, string Body,
        DateTimeOffset CreatedAt, long? ReplyToId, bool IsSelf, string? SenderName,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? SenderRef,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ProfileRef,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? SenderUtcOffsetMinutes,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool Retracted);
    private sealed record SpaceHistoryView(long ConversationId, long Generation, SpaceMessageView[] Messages,
        long LatestSequence, long LastReadSequence);
    private sealed record SpaceRequestView(long Id, string Kind, string State, DateTimeOffset CreatedAt, DateTimeOffset ExpiresAt);
    private sealed record SpaceInvitationView(string Kind, string SpaceKey, string SpaceName, SpaceRequestView Request);
    private sealed record SpaceCandidateView(string Name, string? Handle, bool AlreadyMember,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? CandidateRef);

    // Accessed under the session publication lock. These bindings authorize use
    // of an issued reference within this Host; Core still authorizes the write.
    private readonly Dictionary<(string Kind, string Key), CoreSpaceTargets> _coreSpaceTargets = [];
    private readonly Dictionary<(string Kind, string Key), long> _coreSpaceRevocations = [];
    private (BridgeAccountContext Owner, long Generation)? _coreSpaceTargetOwner;
    private long _coreSpaceReadOrder;
    private long _coreSpaceRevokedThrough;
    private const int MaximumCoreSpaceTargetRooms = 64;
    private const int MaximumCoreSpaceTargetsPerRoom = 4096;
    private static readonly TimeSpan CoreSpaceDisclosureLifetime = TimeSpan.FromMinutes(30);

    private sealed record CoreSpaceDisclosure(string Kind, string Key, CoreSpaceTargets Room,
        long Actor, string ActorVersion, long Peer, string PeerVersion, long BlockVersion);
    private sealed record CoreSpaceBubbleTarget(CoreSpaceDisclosure Disclosure, DateTimeOffset Expires);

    private sealed class CoreSpaceTargets
    {
        internal long LastRead;
        internal long RosterOrder;
        internal Dictionary<string, (long Id, string Version)> Managers = new(StringComparer.Ordinal);
        internal readonly Dictionary<long, string> BubbleRefs = [];
        internal readonly Dictionary<string, CoreSpaceBubbleTarget> Bubbles = new(StringComparer.Ordinal);
        internal long CandidateListOrder;
        internal readonly HashSet<long> CandidateCursors = [];
        internal readonly Dictionary<string, long> Candidates = new(StringComparer.Ordinal);
    }

    internal const string CoreSpaceTargetChangedCode = "spaces.targetChanged";
    private static AccountBridgeHostException CoreSpaceTargetChanged() => new(CoreSpaceTargetChangedCode);

    private long ResolveCoreSpaceTarget(BridgeAccountContext context, long generation, string kind, string key,
        string reference, string? membershipVersion)
    {
        lock (_realtimeGate)
        {
            if (_disposed || Generation != generation || CurrentContext != context ||
                _coreSpaceTargetOwner != (context, generation) ||
                !_coreSpaceTargets.TryGetValue((kind, key), out var targets))
                throw CoreSpaceTargetChanged();
            if (membershipVersion is not null && targets.Managers.TryGetValue(reference, out var member) &&
                member.Version == membershipVersion) return member.Id;
            if (membershipVersion is null && targets.Candidates.TryGetValue(reference, out var id) &&
                !_oauth.IsCachedBlocked(ChatOwner(RequireSession(context)), id)) return id;
            throw CoreSpaceTargetChanged();
        }
    }

    private object ProjectCoreSpaceResponse(object result, JsonElement payload, BridgeAccountContext context,
        long generation, long readOrder, CancellationToken token, IReadOnlyDictionary<long, bool>? peerVisibility = null,
        IReadOnlyDictionary<long, string?>? avatars = null)
    {
        lock (_realtimeGate)
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
            var session = RequireSession(context);
            return result switch
            {
                CoreSpace space => ProjectSpace(space),
                CoreSpaceSlice<CoreSpace> spaces => new CoreSpaceSlice<SpaceView>(
                    spaces.Items.Select(ProjectSpace).ToArray(), spaces.NextAfter),
                CoreSpaceRoster roster => ProjectCoreSpaceRoster(roster, GetTargets()),
                CoreSpaceHistory history => ProjectCoreSpaceHistory(history, GetTargets()),
                CoreSpaceMessage message => ProjectMessage(message, message.SenderId, null, null),
                CoreSpaceRequest request => ProjectRequest(request),
                CoreSpaceSlice<CoreSpaceRequest> applications => new CoreSpaceSlice<SpaceRequestView>(
                    applications.Items.Select(ProjectRequest).ToArray(), applications.NextAfter),
                CoreSpaceSlice<CoreSpaceInvitation> invitations => new CoreSpaceSlice<SpaceInvitationView>(
                    invitations.Items.Select(row => new SpaceInvitationView(
                        row.Kind, row.SpaceKey, row.SpaceName, ProjectRequest(row.Request))).ToArray(), invitations.NextAfter),
                CoreSpaceCandidates candidates => ProjectCoreSpaceCandidates(candidates, GetTargets(),
                    id => _oauth.IsCachedBlocked(ChatOwner(session), id), readOrder),
                bool or long => result,
                _ => throw new InvalidOperationException("Unexpected Core space response.")
            };

            (string Kind, string Key) Room() =>
                (payload.GetProperty("kind").GetString()!, payload.GetProperty("spaceKey").GetString()!);

            CoreSpaceTargets GetTargets()
            {
                var room = Room();
                if (readOrder <= Math.Max(_coreSpaceRevokedThrough, _coreSpaceRevocations.GetValueOrDefault(room)))
                    throw CoreSpaceTargetChanged();
                if (_coreSpaceTargetOwner != (context, generation))
                {
                    foreach (var oldRoom in _coreSpaceTargets.Keys.ToArray()) ForgetCoreSpaceTargets(oldRoom);
                    _coreSpaceTargetOwner = (context, generation);
                }
                if (!_coreSpaceTargets.TryGetValue(room, out var targets))
                {
                    if (_coreSpaceTargets.Count >= MaximumCoreSpaceTargetRooms)
                        ForgetCoreSpaceTargets(_coreSpaceTargets.MinBy(entry => entry.Value.LastRead).Key);
                    _coreSpaceTargets.Add(room, targets = new());
                }
                targets.LastRead = Math.Max(targets.LastRead, readOrder);
                return targets;
            }

            (string? Bubble, string? Profile) DisclosureRefs(CoreSpaceTargets targets, CoreSpaceMember? actor,
                CoreSpaceMember? member)
            {
                if (actor is null || member is null || member.UserId == actor.UserId) return default;
                var owner = ChatOwner(session);
                var block = _oauth.CachedBlockStatus(owner, member.UserId);
                var room = Room();
                var disclosure = new CoreSpaceDisclosure(room.Kind, room.Key, targets, actor.UserId,
                    actor.MembershipVersion, member.UserId, member.MembershipVersion, block.Version);
                if (peerVisibility is null || !peerVisibility.TryGetValue(member.UserId, out var visible) || !visible)
                {
                    if (readOrder == targets.LastRead && peerVisibility?.GetValueOrDefault(member.UserId, true) == false)
                        ForgetCoreSpacePeer(disclosure);
                    return default;
                }
                if (block.Active) return default;
                var bubble = GetCoreSpaceBubbleRef(disclosure);
                var profile = CoreSpaceProfileScope(session)
                    ? RegisterMarketTrader(member.UserId, $"core-space:{room.Kind}:{room.Key}",
                        actor.UserId, FriendScope(context, generation), context, generation, disclosure)
                    : null;
                return (bubble, profile);
            }

            SpaceMemberView[] ProjectCoreSpaceRoster(CoreSpaceRoster roster, CoreSpaceTargets targets)
            {
                var actor = roster.Members.SingleOrDefault(member => member.UserId == roster.ActorId);
                var bindings = new Dictionary<string, (long Id, string Version)>(StringComparer.Ordinal);
                var previous = targets.Managers.ToDictionary(entry => entry.Value, entry => entry.Key);
                var rows = roster.Members.Select(member =>
                {
                    var (bubble, profile) = DisclosureRefs(targets, actor, member);
                    string? manage = null;
                    if (actor?.Owner == true && member.UserId != roster.ActorId && readOrder >= targets.RosterOrder)
                    {
                        var target = (member.UserId, member.MembershipVersion);
                        manage = previous.GetValueOrDefault(target) ?? Guid.NewGuid().ToString("N");
                        bindings.Add(manage, target);
                    }
                    // DisclosureRefs rechecks the local block state after the optional avatar request.
                    var self = member.UserId == roster.ActorId;
                    var avatar = self || bubble is not null
                        ? CoreSpaceAvatar(avatars?.GetValueOrDefault(member.UserId), roster.Members)
                            ?? CoreSpaceAvatar(member.Avatar, roster.Members)
                        : null;
                    return new SpaceMemberView(self, member.Owner, member.JoinedAt, member.MembershipVersion,
                        member.OnlineInRoom, member.Name, avatar, bubble, profile, manage);
                }).ToArray();
                if (readOrder >= targets.RosterOrder)
                {
                    targets.RosterOrder = readOrder;
                    targets.Managers = bindings;
                }
                return rows;
            }

            SpaceHistoryView ProjectCoreSpaceHistory(CoreSpaceHistory history, CoreSpaceTargets targets)
            {
                var members = history.Members.ToDictionary(member => member.UserId);
                var actor = members.GetValueOrDefault(history.ActorId);
                return new(history.ConversationId, generation, history.Messages.Select(message =>
                {
                    var (bubble, profile) = DisclosureRefs(targets, actor, members.GetValueOrDefault(message.SenderId));
                    return ProjectMessage(message, history.ActorId, bubble, profile);
                }).ToArray(), history.LatestSequence, history.LastReadSequence);
            }
        }
    }

    private string GetCoreSpaceBubbleRef(CoreSpaceDisclosure disclosure)
    {
        var targets = disclosure.Room;
        var now = MarketTraderClock();
        if (targets.BubbleRefs.TryGetValue(disclosure.Peer, out var known))
        {
            if (targets.Bubbles.TryGetValue(known, out var binding) &&
                binding.Expires > now && binding.Disclosure == disclosure) return known;
            targets.Bubbles.Remove(known);
        }
        if (targets.Bubbles.Count >= MaximumCoreSpaceTargetsPerRoom)
        {
            var oldest = targets.Bubbles.MinBy(entry => entry.Value.Expires);
            targets.Bubbles.Remove(oldest.Key);
            targets.BubbleRefs.Remove(oldest.Value.Disclosure.Peer);
        }
        var reference = Guid.NewGuid().ToString("N");
        targets.BubbleRefs[disclosure.Peer] = reference;
        targets.Bubbles.Add(reference, new(disclosure, now + CoreSpaceDisclosureLifetime));
        return reference;
    }

    private static string? CoreSpaceAvatar(string? avatar, CoreSpaceMember[] members)
    {
        if (RsiAvatarImage.Validate(avatar) is not { } rsi) return null;
        // Neither source may expose a roster ID, even in an escaped URL.
        var decoded = Uri.UnescapeDataString(avatar!);
        return members.Any(member => decoded.Contains(member.UserId.ToString(CultureInfo.InvariantCulture),
            StringComparison.Ordinal)) ? null : rsi.AbsoluteUri;
    }

    private static CoreSpaceSlice<SpaceCandidateView> ProjectCoreSpaceCandidates(CoreSpaceCandidates result,
        CoreSpaceTargets targets, Func<long, bool> blocked, long readOrder)
    {
        if (result.After == 0 && readOrder >= targets.CandidateListOrder)
        {
            targets.CandidateListOrder = readOrder;
            targets.Candidates.Clear();
            targets.CandidateCursors.Clear();
            targets.CandidateCursors.Add(0);
        }
        if (readOrder < targets.CandidateListOrder || !targets.CandidateCursors.Contains(result.After))
            throw CoreSpaceTargetChanged();
        if (result.Page.NextAfter is > 0 and var next && targets.CandidateCursors.Count < MaximumCoreSpaceTargetsPerRoom)
            targets.CandidateCursors.Add(next);

        var members = result.Members.Select(member => member.UserId).ToHashSet();
        var rows = result.Page.Items.Select(candidate =>
        {
            var alreadyMember = members.Contains(candidate.UserId);
            string? reference = null;
            if (!alreadyMember && !blocked(candidate.UserId))
            {
                if (targets.Candidates.Count >= MaximumCoreSpaceTargetsPerRoom)
                    targets.Candidates.Remove(targets.Candidates.First().Key);
                reference = Guid.NewGuid().ToString("N");
                targets.Candidates.Add(reference, candidate.UserId);
            }
            return new SpaceCandidateView(candidate.Name, candidate.Handle, alreadyMember, reference);
        }).ToArray();
        return new(rows, result.Page.NextAfter);
    }

    private static SpaceView ProjectSpace(CoreSpace space) =>
        new(space.Kind, space.SpaceKey, space.ActorId == space.OwnerId, space.Name, space.Description,
            space.JoinMode, space.Capacity, space.ExpiresAt, space.CreatedAt);

    private static SpaceMessageView ProjectMessage(CoreSpaceMessage message, long actor, string? bubble, string? profile) =>
        new(message.Id, message.Sequence, message.ClientMessageId, message.Body, message.CreatedAt,
            message.ReplyToId, message.SenderId == actor, message.SenderName, bubble, profile,
            message.SenderUtcOffsetMinutes, message.Retracted);

    private static SpaceRequestView ProjectRequest(CoreSpaceRequest request) =>
        new(request.Id, request.Kind, request.State, request.CreatedAt, request.ExpiresAt);
}
