using StarBridge.Core.Events;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Presence;

// The resolver is session-local. A late result can only enrich the saved notice.
internal delegate ValueTask<string?> ContractParticipantName(string missionId, DateTimeOffset acceptedAt);

internal sealed partial class ContractJoinNotifier(TimeProvider time)
{
    private ContractCollaborationNotices? _notices;
    private ILocalGameOverlayEventSink? _overlay;
    private ContractParticipantName? _resolveName;

    internal void Configure(ContractCollaborationNotices notices, ILocalGameOverlayEventSink? overlay,
        ContractParticipantName? resolveName = null)
    {
        _notices = notices;
        _overlay = overlay;
        _resolveName = resolveName;
    }

    private sealed class Mission
    {
        internal bool Accepted, Shared;
        internal volatile bool Quiet;
        internal bool Ended, AcceptanceSeen;
        internal DateTimeOffset? LiveAcceptance, SharedAt;
        internal MissionEvidence? TimingEvidence;
        internal string? Title;
        internal string? TitleMarkup;
        internal readonly HashSet<DateTimeOffset> Endings = [];
        internal readonly HashSet<string> Joined = new(StringComparer.Ordinal);
        internal readonly HashSet<string> Left = new(StringComparer.Ordinal);
        internal readonly List<Group> Pending = [];
    }

    private sealed class Group(string kind, DateTimeOffset observedAt)
    {
        internal string Kind { get; } = kind;
        internal DateTimeOffset ObservedAt { get; } = observedAt;
        internal List<(DateTimeOffset At, DateTimeOffset Observed)> Members { get; } = [];
        internal int SavedCount { get; set; }
        internal Task<ContractCollaborationNotice?> Saved { get; set; } =
            Task.FromResult<ContractCollaborationNotice?>(null);
        internal DateTimeOffset ReadyAt
        {
            get
            {
                var windowEnd = ObservedAt.AddSeconds(30);
                var leaveSettled = Members[^1].Observed.AddSeconds(10);
                return Kind == ContractCollaborationNotices.Left && leaveSettled > windowEnd
                    ? leaveSettled : windowEnd;
            }
        }
    }

    private readonly Dictionary<string, Mission> _missions = new(StringComparer.Ordinal);
    private DateTimeOffset? _enteredAt;
    private long _session;

    internal void Reset()
    {
        _missions.Clear();
        ResetOutcomes();
        _enteredAt = null;
        Interlocked.Increment(ref _session);
    }

    internal void Enter(DateTimeOffset at)
    {
        InvalidateTiming();
        _enteredAt = at;
    }

    internal void EnterFromLog(string line)
    {
        if (StarBridge.Core.Parsing.LocalGameIdentityLine.TryTimestamp(line, time.GetUtcNow(), out var at, out _))
            Enter(at);
    }

    internal int? KnownTeammateAcceptances(string missionId, string? self) =>
        self is not null && _missions.TryGetValue(missionId, out var mission) && mission.Accepted && !mission.Shared && !mission.Quiet
            ? mission.Joined.Count - (mission.Joined.Contains(self) ? 1 : 0) : null;

    internal void Observe(FleetEvent evidence, bool live, string? self, bool connected = true)
    {
        if (evidence.Timestamp is not { } at) return;
        if (evidence.Type == FleetEventType.ContractLimitReached)
        {
            if (live) QueueOutcome(ContractCollaborationNotices.LimitReached, null, at);
            return;
        }
        if (evidence.Contract is not { } data) return;
        if (GetMission(data.MissionId) is not { } mission) return;
        _sampleMissions.Add(data.MissionId);
        if (_sampleGap || evidence.Type == FleetEventType.ContractAccepted && OwnershipUncertain()) Quarantine(data.MissionId);
        ObserveOutcome(evidence, mission, live, connected, at);
        switch (evidence.Type)
        {
            case FleetEventType.ContractAccepted:
                mission.Accepted = true;
                if (mission.Title is null)
                {
                    mission.Title = ContractCollaborationNotices.Clean(data.Text);
                    if (mission.Title == data.Text) mission.TitleMarkup = data.TextMarkup;
                }
                return;
            case FleetEventType.ContractShared:
                mission.Shared = true;
                return;
            case FleetEventType.ContractEnded:
                mission.Endings.Add(at);
                return;
            case not (FleetEventType.ContractPlayerJoined or FleetEventType.ContractPlayerLeft):
                return;
        }

        if (data.PlayerId is not { } player || player == self || mission.Shared ||
            mission.Joined.Count >= 4096) return;

        var joined = evidence.Type == FleetEventType.ContractPlayerJoined;
        if (joined ? !mission.Joined.Add(player) : !mission.Joined.Contains(player) || !mission.Left.Add(player))
            return;
        if (_notices is null || !live || self is null || !mission.Accepted) return;

        var observed = time.GetUtcNow();
        if (joined && (mission.Endings.Count != 0 || _enteredAt is not { } entered ||
            at < entered.AddSeconds(15) || observed < entered.AddSeconds(15))) return;

        var kind = joined ? ContractCollaborationNotices.Accepted : ContractCollaborationNotices.Left;
        var group = mission.Pending.LastOrDefault(g => g.Kind == kind && at >= g.Members[0].At &&
            at < g.Members[0].At.AddSeconds(30));
        if (group is null) mission.Pending.Add(group = new(kind, observed));
        group.Members.Add((at, observed));
    }

    // Called after the complete reader batch, once current account and identity are confirmed.
    internal IReadOnlyList<Task> Flush(BridgeAccountContext owner, Func<bool> accountCurrent,
        LocalMissionRecords? records = null)
    {
        if (_notices is not { } notices) return [];
        var now = time.GetUtcNow();
        var session = Interlocked.Read(ref _session);
        bool Current() => accountCurrent() && session == Interlocked.Read(ref _session);
        var deliveries = new List<Task>();
        foreach (var (missionId, mission) in _missions)
        {
            foreach (var group in mission.Pending.ToArray())
            {
                if (mission.Shared)
                {
                    mission.Pending.Remove(group);
                    if (group.SavedCount > 0)
                        deliveries.Add(Task.Run(() => DiscardAsync(notices, owner, group.Saved, accountCurrent)));
                    continue;
                }
                var count = group.Members.Count;
                if (count != group.SavedCount)
                {
                    var previous = group.Saved;
                    var row = new ContractCollaborationNotice(group.Kind, group.Members[0].At,
                        mission.Title, count, ContractCollaborationNotices.Anonymous);
                    group.SavedCount = count;
                    group.Saved = Task.Run(() => SaveAsync(notices, owner, row, previous, accountCurrent));
                    deliveries.Add(group.Saved);
                }
                if (!mission.Quiet && now < group.ReadyAt) continue;

                mission.Pending.Remove(group);
                var accepted = group.Kind == ContractCollaborationNotices.Accepted;
                var eligible = mission.Quiet ? 0 : group.Members.Count(member => !mission.Endings.Any(end =>
                    accepted ? member.At >= end : (member.At - end).Duration() <= TimeSpan.FromSeconds(10)));
                var queryMission = accepted ? missionId : null;
                var copy = new ContractCollaborationNotice(group.Kind, group.Members[0].At,
                    mission.Title, eligible, ContractCollaborationNotices.Anonymous);
                if (eligible == 0) continue;
                deliveries.Add(Task.Run(() => DeliverAsync(notices, owner, copy, group.Saved,
                    queryMission, mission.TitleMarkup, () => Current() && !mission.Quiet, accountCurrent)));
            }
        }
        FlushOutcomes(notices, owner, accountCurrent, Current, now, deliveries, records);
        return deliveries;
    }

    private static async Task<ContractCollaborationNotice?> SaveAsync(ContractCollaborationNotices notices,
        BridgeAccountContext owner, ContractCollaborationNotice row, Task<ContractCollaborationNotice?> previous,
        Func<bool> current)
    {
        var before = await previous.ConfigureAwait(false);
        try { return notices.Save(owner, row, current, before) ?? before; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or System.Text.Json.JsonException)
        { return before; }
    }

    private static async Task DiscardAsync(ContractCollaborationNotices notices, BridgeAccountContext owner,
        Task<ContractCollaborationNotice?> saving, Func<bool> current)
    {
        if (await saving.ConfigureAwait(false) is not { } saved) return;
        try { notices.Remove(owner, saved, current); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or System.Text.Json.JsonException) { }
    }

    private async Task DeliverAsync(ContractCollaborationNotices notices, BridgeAccountContext owner,
        ContractCollaborationNotice row, Task<ContractCollaborationNotice?> saving, string? queryMission, string? markup,
        Func<bool> current, Func<bool> accountCurrent)
    {
        var saved = await saving.ConfigureAwait(false);
        if (!current()) return;
        Task<string?>? lookup = null;
        if (queryMission is not null && _resolveName is { } resolveName)
        {
            try { lookup = resolveName(queryMission, row.CreatedAt).AsTask(); }
            catch (Exception) { }
        }
        string? name = null;
        if (lookup?.IsCompletedSuccessfully == true)
            name = ContractCollaborationNotices.Clean(lookup.Result);
        if (name is not null) row = row with { DisplayName = name };

        if (row.Count != 0 && _overlay is { } overlay && current())
        {
            try
            {
                await overlay.TryPresentLocalGameEventAsync(new(Guid.NewGuid().ToString("N"), row.Kind,
                    LifeEventContext.Unknown, current, Copy: language => ContractCollaborationNotices.Copy(
                        row.Kind, row.ContractTitle, row.Count, row.DisplayName, language), ContractMarkup: markup),
                    CancellationToken.None).ConfigureAwait(false);
            }
            catch (Exception) { }
        }
        if (lookup is null || saved is null) return;
        try
        {
            name ??= ContractCollaborationNotices.Clean(await lookup.ConfigureAwait(false));
            if (name is not null) notices.UpdateName(owner, saved, name, accountCurrent);
        }
        catch (Exception) { }
    }
}
