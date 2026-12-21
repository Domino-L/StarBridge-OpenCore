using System.Diagnostics;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Notifications.Wpf;

namespace StarBridge.HostRuntime.Notifications;

public sealed partial class PlayerActivityRuntime
{
    private Dictionary<(string Kind, string? Id), PlayerActivityTargetRule>? _targets;

    // Resolve only after checking source privacy. An explicit off shadows the
    // default even when a second membership has an independent positive vote.
    private bool Matches(PlayerActivityObservedMember member, string source, string? policy,
        PlayerActivityNotificationKind? kind = null)
    {
        if (_targets == null) return true;
        var rule = member.PersonId is { } person ? _targets.GetValueOrDefault(("person", person)) : null;
        rule ??= source switch {
            "friends" => _targets.GetValueOrDefault(("allFriends", null)),
            "room" => _targets.GetValueOrDefault(("currentRoom", null)),
            "officialFleet" => _targets.GetValueOrDefault(("officialFleet", null)),
            "organization" when policy?.StartsWith("organization:", StringComparison.Ordinal) == true =>
                _targets.GetValueOrDefault(("organization", policy["organization:".Length..])) ??
                _targets.GetValueOrDefault(("allOrganizations", null)),
            _ => null
        };
        return rule is { Enabled: true } && (kind switch {
            PlayerActivityNotificationKind.Online => rule.Online,
            PlayerActivityNotificationKind.Offline => rule.Offline,
            PlayerActivityNotificationKind.StartedGame => rule.StartedGame,
            PlayerActivityNotificationKind.StoppedGame => rule.StoppedGame,
            _ => rule.Online || rule.Offline || rule.StartedGame || rule.StoppedGame
        });
    }

    // TODO 75 R1 P2-2: a main fleet read is refreshed only when something changes, so its observation
    // can age past 45 s between reads. Keep those members' last state as a tracker baseline while no
    // current source lists them; otherwise any other source's evaluation in the gap would drop them and
    // the next read would only re-baseline, losing the very change that triggered it.
    // Held at most this long after the main fleet observation arrived (R2 P1-2): long enough to span a
    // change-driven re-read while the page or overlay is open, never hours after it closed.
    internal static TimeSpan FleetBaselineHold { get; set; } = TimeSpan.FromMinutes(3);
    private readonly Dictionary<string, long> _fleetSeenAt = new(StringComparer.Ordinal);
    private readonly HashSet<string> _fleetOnlyLast = new(StringComparer.Ordinal);
    private readonly HashSet<string> _fleetRebaseline = new(StringComparer.Ordinal);
    private HashSet<string> CurrentFleetKeysLocked(int scope, bool liveOnly = false)
    {
        if ((scope & OfficialFleetScope) == 0) return [];
        var policies = Policies();
        return _sources.Values.Where(o => o.Source == "officialFleet" && o.IsCurrent())
            .SelectMany(o => o.Members.Where(m => MemberAllowed(o, m, policies) && !m.IsSelf && m.AllowsPresenceEvents &&
                (m.Presence is "online" or "inGame" or "away" || !liveOnly && m.Presence == "offline"))
                .Select(m => m.MemberKey))
            .ToHashSet(StringComparer.Ordinal);
    }
    // Members listed by a current non-fleet source, filtered exactly like Members().
    private HashSet<string> OtherSourceKeysLocked(int scope)
    {
        var policies = Policies();
        return _sources.Values.Where(o => o.Source != "officialFleet" && o.IsCurrent() &&
                (scope & (o.Source == "friends" ? 4 : o.Source == "organization" ? 2 : 1)) != 0)
            .SelectMany(o => o.Members.Where(m => MemberAllowed(o, m, policies) && !m.IsSelf && m.AllowsPresenceEvents &&
                m.Presence is "online" or "inGame" or "away" or "offline").Select(m => m.MemberKey))
            .ToHashSet(StringComparer.Ordinal);
    }
    private bool MemberAllowed(PlayerActivityObservation observation, PlayerActivityObservedMember member, NotificationPolicySnapshot? policies)
    {
        if (observation.Source == "organization")
            return _targets == null && _policyOwner == null || member.PolicySources?.Any(key =>
                (_policyOwner == null || policies != null && OrganizationAllows(policies, key)) &&
                Matches(member, "organization", key)) == true;
        return Matches(member, observation.Source, null) && (_policyOwner == null || policies != null &&
            (observation.Source == "officialFleet"
                ? member.PolicySources?.Any(key => policies.For(key) == NotificationSourceMode.Normal) == true
                : policies.For(observation.Source) == NotificationSourceMode.Normal));
    }
    private PlayerActivityMemberState[] StaleFleetBaselineLocked(PlayerActivityMemberState[] current, int scope)
    {
        if ((scope & OfficialFleetScope) == 0) return [];
        var generation = _generation();
        var now = _timestamp();
        var policies = Policies();
        bool Allowed(PlayerActivityObservedMember member) => _policyOwner == null || policies != null &&
            member.PolicySources?.Any(key => policies.For(key) == NotificationSourceMode.Normal) == true;
        var present = current.Select(member => member.Key).ToHashSet(StringComparer.Ordinal);
        return _sources.Values.Where(o => o.Source == "officialFleet" && !o.ConnectedFleet && o.Generation == generation && !o.IsCurrent() &&
                _fleetSeenAt.TryGetValue(o.SourceKey, out var seen) && Stopwatch.GetElapsedTime(seen, now) <= FleetBaselineHold)
            .SelectMany(o => o.Members)
            .Where(m => !m.IsSelf && m.AllowsPresenceEvents && Allowed(m) && Matches(m, "officialFleet", null) &&
                m.Presence is "online" or "inGame" or "away" or "offline" && present.Add(m.MemberKey))
            .Select(m => new PlayerActivityMemberState(m.MemberKey, m.GameId, m.Callsign,
                string.IsNullOrWhiteSpace(m.Callsign) ? m.GameId : m.Callsign, "", m.AvatarImageData, null,
                m.Presence switch { "online" => PlayerPresenceKind.AppOnline, "inGame" => PlayerPresenceKind.InGame,
                    "away" => PlayerPresenceKind.Away, _ => PlayerPresenceKind.Offline }, false, true, true, false, false))
            .ToArray();
    }
    private PlayerActivityMemberState[] Members(int scope)
    {
        var policies = Policies();
        bool Allowed(PlayerActivityObservation observation, PlayerActivityObservedMember member) => MemberAllowed(observation, member, policies);
        var valid = _sources.Values.Where(o => o.IsCurrent() &&
            (scope & (o.Source == "friends" ? 4 : o.Source == "organization" ? 2 : o.Source == "officialFleet" ? OfficialFleetScope : 1)) != 0);
        return valid.SelectMany(o => o.Members.Where(m => Allowed(o, m) && !m.IsSelf && m.AllowsPresenceEvents &&
                m.Presence is "online" or "inGame" or "away" or "offline")
            .Select(m => (Member: m, Observation: o)))
            .GroupBy(row => row.Member.MemberKey, StringComparer.Ordinal).Select(group =>
            {
                // Sequence orders reads within a source, not the freshness of
                // different sources. Prefer the explicit friend-live projection,
                // then the official realtime page, then room and organization.
                // Retain the authorized audience labels for this same account.
                // An offline main fleet row may be only private or unavailable to the main fleet:
                // it never outranks a room or organization row that sees the member (R2 P1-1).
                var selected = group.OrderByDescending(row => row.Observation.Source switch {
                        "friends" => 4, "officialFleet" => row.Member.Presence == "offline" ? 0 : 3, "room" => 2, _ => 1
                    }).ThenByDescending(row => row.Observation.Sequence).First().Member;
                return new PlayerActivityMemberState(selected.MemberKey, selected.GameId, selected.Callsign,
                    string.IsNullOrWhiteSpace(selected.Callsign) ? selected.GameId : selected.Callsign, "", selected.AvatarImageData,
                    null, selected.Presence switch { "online" => PlayerPresenceKind.AppOnline, "inGame" => PlayerPresenceKind.InGame,
                        "away" => PlayerPresenceKind.Away, _ => PlayerPresenceKind.Offline }, false, true,
                    group.Any(r => r.Observation.Source is "organization" or "officialFleet"), group.Any(r => r.Observation.Source == "friends"),
                    group.Any(r => r.Observation.Source == "room"));
            }).ToArray();
    }
    private string[] SourceLabels(string memberKey, int scope, PlayerActivityNotificationKind kind, bool includeConnectedOffline = false)
    {
        var labels = new List<string>();
        var policies = Policies();
        bool Allowed(string key) => _policyOwner == null || policies != null && (key.StartsWith("organization:", StringComparison.Ordinal)
            ? OrganizationAllows(policies, key) : policies.For(key) == NotificationSourceMode.Normal);
        foreach (var source in _sources.Values.Where(o => o.IsCurrent()))
        foreach (var member in source.Members.Where(m => m.MemberKey == memberKey && !m.IsSelf && m.AllowsPresenceEvents &&
            m.Presence is "online" or "inGame" or "away" or "offline")) {
            if (source.Source == "friends" && (scope & 4) != 0 && Allowed("friends") && Matches(member, "friends", null, kind)) labels.Add("friends");
            if (source.Source == "room" && (scope & 1) != 0 && Allowed("room") && Matches(member, "room", null, kind)) labels.Add("room");
            // Only r54 disappearance can label an offline card. Legacy offline rows are baseline-only.
            if (source.Source == "officialFleet" && (scope & OfficialFleetScope) != 0 &&
                (member.Presence != "offline" || includeConnectedOffline && source.ConnectedFleet) &&
                member.PolicySources?.Any(Allowed) == true && Matches(member, "officialFleet", null, kind))
                labels.Add("officialFleet");
            if (source.Source == "organization" && (scope & 2) != 0)
                foreach (var organization in member.Organizations ?? [])
                    if (Allowed(organization.PolicySource) && Matches(member, "organization", organization.PolicySource, kind)) labels.Add("organization:" + organization.Name);
        }
        return labels.Distinct(StringComparer.Ordinal).OrderBy(label => label == "friends" ? 0 : label == "room" ? 2 : 1)
            .ThenBy(label => label, StringComparer.Ordinal).ToArray();
    }
}
