using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    public Action<PlayerActivityObservation>? PlayerActivityObserved { get; set; }
    public Func<bool>? ShouldObservePlayerActivity { get; set; }
    internal OfficialFleetConnectedActivity? ConnectedFleetActivity { get; set; }
    private long _playerActivitySequence;
    private readonly object _playerActivityGate = new();
    private long _playerActivityGeneration = -1;
    private readonly Dictionary<string, long> _playerActivityLast = new();
    private readonly Dictionary<string, long> _playerActivityContentVersion = new();
    private readonly Dictionary<string, PlayerActivityObservation> _playerActivityPublished = new();
    private readonly CancellationTokenSource _activityLifetime = new();
    private readonly object _backgroundActivityGate = new();
    private bool _backgroundActivityReading;
    private (BridgeAccountContext Context, long Generation, string Bearer)? _backgroundActivityPending;

    // MemberKey is salted per run. Preferences need an owner-scoped reference
    // that survives restarts and matches the same person on every feed.
    internal static string ActivityPersonId(BridgeAccountContext owner, string accountId) =>
        Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(
            new[] { "playerActivity", owner.Environment, owner.Authority, owner.Subject, accountId.ToLowerInvariant() }))).ToLowerInvariant();

    internal PlayerActivityDirectory ActivityDirectory()
    {
        PlayerActivityObservation? friends, organizations;
        lock (_playerActivityGate)
        {
            friends = _playerActivityPublished.GetValueOrDefault("friends");
            organizations = _playerActivityPublished.GetValueOrDefault("organization");
        }
        // IsCurrent may enter the preferences lock. Never invoke it under the source lock.
        return ProjectActivityDirectory(Generation, friends, organizations);
    }

    internal static PlayerActivityDirectory ProjectActivityDirectory(long generation,
        PlayerActivityObservation? friends, PlayerActivityObservation? organizations)
    {
        bool Current(PlayerActivityObservation? o) => o is { IsComplete: true } && o.Generation == generation && o.IsCurrent();
        return new(
            Current(organizations) ? organizations!.Members.SelectMany(m => m.Organizations ?? [])
                .DistinctBy(o => o.Id).Select(o => new PlayerActivityChoice(o.Id, o.Name, o.Code, o.MemberCount))
                .OrderBy(o => o.Name, StringComparer.OrdinalIgnoreCase).ToArray() : null,
            Current(friends) ? friends!.Members.Where(m => !m.IsSelf && m.PersonId != null)
                .Select(m => new PlayerActivityChoice(m.PersonId!, string.IsNullOrWhiteSpace(m.Callsign) ? m.GameId : m.Callsign))
                .Where(m => !string.IsNullOrWhiteSpace(m.Name))
                .OrderBy(m => m.Name, StringComparer.OrdinalIgnoreCase).ToArray() : null);
    }

    private void QueueBackgroundFriendActivity(BridgeAccountContext context, long generation, string bearer)
    {
        if (!ObservePlayerActivity() || _friends is null) return;
        lock (_backgroundActivityGate)
        {
            _backgroundActivityPending = (context, generation, bearer);
            if (_backgroundActivityReading) return;
            _backgroundActivityReading = true;
        }
        _ = ReadBackgroundFriendActivityAsync();
        async Task ReadBackgroundFriendActivityAsync()
        {
            while (true)
            {
                (BridgeAccountContext Context, long Generation, string Bearer) next;
                lock (_backgroundActivityGate)
                {
                    if (_backgroundActivityPending is not { } pending) { _backgroundActivityReading = false; return; }
                    next = pending;
                    _backgroundActivityPending = null;
                }
                try
                {
                    if (_disposed || next.Generation != Generation || !ObservePlayerActivity() ||
                        RequireRelaySession(next.Context).AccessToken != next.Bearer) continue;
                    var sequence = Interlocked.Increment(ref _playerActivitySequence);
                    // One active GET and at most one coalesced follow-up. A wake
                    // during a GET may represent state newer than its response.
                    // Neither read refreshes credentials or issues action targets.
                    var view = await _friends.ReadAsync(next.Bearer, null, _activityLifetime.Token,
                        FriendScope(next.Context, next.Generation), observePresence: true, issueTargets: false);
                    if (_disposed || next.Generation != Generation || !ObservePlayerActivity() ||
                        RequireRelaySession(next.Context).AccessToken != next.Bearer) continue;
                    PublishPlayerActivity(next.Context, next.Generation, sequence, PlayerActivitySources.Friends(view));
                }
                catch { /* Optional presence reads never fail or replay the social wait. */ }
            }
        }
    }

    internal bool ObservePlayerActivity()
    {
        try { return !_disposed && PlayerActivityObserved != null && ShouldObservePlayerActivity?.Invoke() == true; }
        catch { return false; }
    }

    internal void PublishConnectedFleetActivity(OfficialFleetConnectedTarget target,
        PlayerActivitySourceSnapshot snapshot)
    {
        var participant = Volatile.Read(ref _participantIdentity);
        var viewer = participant is not null && participant.Owner == target.Owner &&
            participant.Generation == target.Generation ? participant.SubjectId : null;
        if (viewer is null)
            lock (_fleetViewerGate)
                if (_fleetViewer is { } known && known.Generation == target.Generation && known.Subject == target.Owner.Subject)
                    viewer = known.BusinessSubjectId;
        if (viewer is not null)
            snapshot = snapshot with { Members = snapshot.Members.Where(row => row.AccountId != viewer).ToArray() };
        PublishPlayerActivity(target.Owner, target.Generation, Interlocked.Increment(ref _playerActivitySequence), snapshot);
    }

    private void PublishPlayerActivity(BridgeAccountContext context, long generation, long sequence,
        PlayerActivitySourceSnapshot? snapshot)
    {
        if (snapshot == null || !ObservePlayerActivity()) return;
        var scope = PlayerActivitySources.Opaque("scope", FriendScope(context, generation));
        bool Current()
        {
            if (_disposed || Generation != generation || _reauthorizationRequired || _credentialTemporarilyUnavailable || !ObservePlayerActivity()) return false;
            try { RequireRelaySession(context); return true; } catch { return false; }
        }
        if (!Current()) return;
        var feed = snapshot.Feed ?? snapshot.Source;
        long contentVersion = sequence;
        bool ObservationCurrent()
        {
            if (!Current() || snapshot.IsCurrent?.Invoke() == false) return false;
            lock (_playerActivityGate)
                return _playerActivityGeneration == generation && _playerActivityContentVersion.GetValueOrDefault(feed) == contentVersion;
        }
        // Changed authoritative content invalidates old delivery immediately.
        // An identical refresh must not create a revocation gap before the
        // consumer receives it: a native card timer may run in that gap.
        try
        {
            PlayerActivityObservation observation;
            lock (_playerActivityGate)
            {
                if (_disposed || Generation != generation) return;
                if (_playerActivityGeneration != generation) {
                    _playerActivityLast.Clear(); _playerActivityContentVersion.Clear(); _playerActivityPublished.Clear();
                    _playerActivityGeneration = generation;
                }
                if (_playerActivityLast.GetValueOrDefault(feed) >= sequence) return;
                _playerActivityLast[feed] = sequence;
                var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                var verifiedHandle = OverlayLocalHandle();
                var members = snapshot.Members.Where(member => !string.IsNullOrWhiteSpace(member.AccountId) && seen.Add(member.AccountId))
                    .Select(member => new PlayerActivityObservedMember(PlayerActivitySources.Opaque(scope, "member:" + member.AccountId.ToLowerInvariant()),
                        member.Callsign, member.GameId, member.Presence,
                        string.Equals(member.AccountId, _legacySession?.AccountId, StringComparison.OrdinalIgnoreCase) ||
                            verifiedHandle.Length > 0 && string.Equals(member.GameId, verifiedHandle, StringComparison.OrdinalIgnoreCase),
                        member.AllowsPresenceEvents, member.AvatarImageData, member.PolicySources, member.Organizations)
                        { PersonId = ActivityPersonId(context, member.AccountId) }).ToArray();
                if (_playerActivityPublished.TryGetValue(feed, out var prior) &&
                    prior.Scope == scope && prior.IsComplete == snapshot.IsComplete && SameActivityMembers(prior.Members, members))
                    contentVersion = _playerActivityContentVersion[feed];
                _playerActivityContentVersion[feed] = contentVersion;
                observation = new(generation, scope, snapshot.Source,
                    PlayerActivitySources.Opaque(scope, "source:" + feed), sequence, snapshot.IsComplete, members, ObservationCurrent)
                {
                    ConnectedFleet = snapshot.ConnectedFleet,
                    EstablishFleetBaseline = snapshot.EstablishFleetBaseline
                };
                _playerActivityPublished[feed] = observation;
            }
            // Consumer preferences/notification locks must never run under this source lock.
            if (observation.IsCurrent()) PlayerActivityObserved?.Invoke(observation);
        }
        catch { /* Optional notification observers cannot break ordinary reads. */ }
    }

    private static bool SameActivityMembers(PlayerActivityObservedMember[] left, PlayerActivityObservedMember[] right)
    {
        if (left.Length != right.Length) return false;
        return left.OrderBy(m => m.MemberKey, StringComparer.Ordinal)
            .Zip(right.OrderBy(m => m.MemberKey, StringComparer.Ordinal)).All(pair => {
                var (a, b) = pair;
                return a.MemberKey == b.MemberKey && a.Callsign == b.Callsign && a.GameId == b.GameId &&
                    a.Presence == b.Presence && a.IsSelf == b.IsSelf && a.AllowsPresenceEvents == b.AllowsPresenceEvents &&
                    a.AvatarImageData == b.AvatarImageData &&
                    (a.PolicySources ?? []).Order(StringComparer.Ordinal).SequenceEqual((b.PolicySources ?? []).Order(StringComparer.Ordinal)) &&
                    (a.Organizations ?? []).OrderBy(o => o.PolicySource, StringComparer.Ordinal).ThenBy(o => o.Name, StringComparer.Ordinal)
                        .SequenceEqual((b.Organizations ?? []).OrderBy(o => o.PolicySource, StringComparer.Ordinal).ThenBy(o => o.Name, StringComparer.Ordinal));
            });
    }
}
