using StarBridge.Core.Events;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Presence;

internal sealed partial class ContractJoinNotifier
{
    private sealed record Outcome(string Kind, string? MissionId, Mission? Mission, DateTimeOffset At,
        DateTimeOffset ObservedAt, bool Quiet, DateTimeOffset? AcceptedAt, MissionEvidence? TimingEvidence);
    private sealed record PendingOutcome(Outcome Event, Task<ContractCollaborationNotice> Row);

    private static readonly TimeSpan OutcomeWindow = TimeSpan.FromSeconds(5);
    // An incoming share is seen at most ~994 s before its acceptance in local logs.
    private static readonly TimeSpan OwnershipGapWindow = TimeSpan.FromSeconds(1000);
    private DateTimeOffset? _ownershipGapAt;
    private readonly Dictionary<(string? DefinitionId, string? Code), double> _runFastest = [];
    private readonly HashSet<string> _sampleMissions = new(StringComparer.Ordinal);
    private readonly List<Outcome> _outcomes = [];
    private readonly List<PendingOutcome> _endWindow = [];
    private readonly HashSet<string> _seenEndings = new(StringComparer.Ordinal);
    private readonly HashSet<string> _quarantined = new(StringComparer.Ordinal);
    private bool _sampleGap;

    internal void BeginSample()
    {
        _sampleMissions.Clear();
        _sampleGap = false;
    }

    internal void MarkSampleGap()
    {
        _sampleGap = true;
        foreach (var missionId in _sampleMissions) Quarantine(missionId);
        for (var i = 0; i < _outcomes.Count; i++)
            _outcomes[i] = _outcomes[i] with { Quiet = true };
        InvalidateTiming();
    }

    // A read interruption can hide an incoming share (R1 P1-1). Missions named in the
    // damaged line are quarantined; an unidentified gap keeps ownership uncertain for
    // acceptances that follow it, across samples, until the window has passed.
    internal void ObserveReadInterruption(IReadOnlyCollection<string> damagedMissions, bool identified)
    {
        foreach (var missionId in damagedMissions) Quarantine(missionId);
        if (!identified) _ownershipGapAt = time.GetUtcNow();
        MarkSampleGap();
    }

    private bool OwnershipUncertain() =>
        _ownershipGapAt is { } gap && time.GetUtcNow() - gap <= OwnershipGapWindow;

    internal void Quarantine(string missionId)
    {
        if (_quarantined.Count < 16384) _quarantined.Add(missionId);
        if (GetMission(missionId) is { } mission) MakeQuiet(mission);
    }

    private static void MakeQuiet(Mission mission)
    {
        mission.Quiet = true;
        mission.LiveAcceptance = null;
        mission.TimingEvidence = null;
    }

    internal void InvalidateTiming()
    {
        foreach (var mission in _missions.Values)
        {
            mission.LiveAcceptance = null;
            mission.TimingEvidence = null;
        }
    }

    internal void ResetAccount()
    {
        _seenEndings.Clear();
        _quarantined.Clear();
        _runFastest.Clear();
        _ownershipGapAt = null;
        Reset();
    }

    private void ResetOutcomes()
    {
        _sampleMissions.Clear();
        _outcomes.Clear();
        _endWindow.Clear();
    }

    private Mission? GetMission(string missionId)
    {
        if (_missions.TryGetValue(missionId, out var mission)) return mission;
        if (_missions.Count >= 4096) return null;
        _missions.Add(missionId, mission = new() { Quiet = _quarantined.Contains(missionId) });
        return mission;
    }

    private void ObserveOutcome(FleetEvent e, Mission mission, bool live, bool connected, DateTimeOffset at)
    {
        var data = e.Contract!;
        if (e.Type == FleetEventType.ContractShared &&
            (mission.SharedAt is null || at < mission.SharedAt))
            mission.SharedAt = at;

        // A startup replay can supply a label and deduplicate a replayed ending.
        // A clock starts only at an acceptance seen live while connected.
        if (live && connected && !mission.Quiet && !mission.Ended)
        {
            mission.TimingEvidence ??= new();
            mission.TimingEvidence.Observe(e);
        }

        if (e.Type == FleetEventType.ContractAccepted && !mission.AcceptanceSeen)
        {
            mission.AcceptanceSeen = true;
            if (live && !mission.Ended)
            {
                if (connected && !mission.Quiet && _enteredAt is { } entered && at >= entered)
                    mission.LiveAcceptance = at;
                QueueOutcome(ContractCollaborationNotices.OwnAccepted, mission, at, data.MissionId);
            }
        }
        if (e.Type != FleetEventType.ContractEnded || mission.Ended ||
            ContractCollaborationNotices.EndKind(data.State) is not { } kind) return;
        mission.Ended = true;
        // A reader reset/rotation can replay one ending format and later see the other.
        // Keep first endings across source resets within the same account.
        if (_seenEndings.Count >= 16384 || !_seenEndings.Add(data.MissionId)) return;
        if (live) QueueOutcome(kind, mission, at, data.MissionId);
    }

    private void QueueOutcome(string kind, Mission? mission, DateTimeOffset at, string? missionId = null)
    {
        if (_notices is not null && _outcomes.Count < 8192)
            _outcomes.Add(new(kind, missionId, mission, at, time.GetUtcNow(), _sampleGap,
                mission?.LiveAcceptance, mission?.TimingEvidence));
    }

    private static ContractCollaborationNotice PrepareOutcome(Outcome outcome)
    {
        var mission = outcome.Mission;
        var row = new ContractCollaborationNotice(outcome.Kind, outcome.At, mission?.Title, 1,
            ContractCollaborationNotices.Anonymous);
        if (outcome.Kind is not (ContractCollaborationNotices.Completed or ContractCollaborationNotices.Failed) ||
            outcome.Quiet || mission is null || mission.Quiet || outcome.AcceptedAt is not { } start)
            return row;

        var elapsed = outcome.At - start;
        if (elapsed < TimeSpan.Zero || elapsed > TimeSpan.FromHours(12)) return row;
        if (mission.Shared && (mission.SharedAt is not { } shared || shared > outcome.At ||
            outcome.TimingEvidence?.JoinedFromStart(shared, start, outcome.At, requireCreatedAfterAcceptance: true) != true))
            return row;

        return row with { ElapsedSeconds = elapsed.TotalSeconds, Joined = mission.Shared };
    }

    private void FlushOutcomes(ContractCollaborationNotices notices, BridgeAccountContext owner,
        Func<bool> accountCurrent, Func<bool> sessionCurrent, DateTimeOffset now, List<Task> deliveries,
        LocalMissionRecords? records)
    {
        foreach (var outcome in _outcomes)
        {
            var row = PrepareOutcome(outcome);
            var kind = outcome.TimingEvidence?.ContractKind;
            // Earlier completions of this run count even before their records are on disk (R1 P2-3).
            double? runBest = null;
            if (kind is { } runKind && row.Kind == ContractCollaborationNotices.Completed && row.ElapsedSeconds is { } finished)
            {
                var key = (runKind.DefinitionId, runKind.Code);
                if (_runFastest.TryGetValue(key, out var best)) runBest = best;
                if ((runBest is null || finished < runBest) && _runFastest.Count < 4096) _runFastest[key] = finished;
            }
            var saved = Task.Run(async () =>
            {
                var comparison = FindPrevious(records, owner, outcome, row, kind, runBest);
                var enriched = row with { PreviousSeconds = comparison };
                await SaveAsync(notices, owner, enriched,
                    Task.FromResult<ContractCollaborationNotice?>(null), accountCurrent).ConfigureAwait(false);
                return enriched;
            });
            deliveries.Add(saved);
            if (outcome.Quiet || outcome.Mission?.Quiet == true) continue;

            var pending = new PendingOutcome(outcome, saved);
            if (ContractCollaborationNotices.IsEnding(outcome.Kind))
            {
                DeliverReadyEndings(outcome.ObservedAt, sessionCurrent, deliveries);
                _endWindow.Add(pending);
            }
            else
            {
                deliveries.Add(PresentOutcomeAsync(pending, sessionCurrent));
            }
        }
        _outcomes.Clear();
        DeliverReadyEndings(now, sessionCurrent, deliveries);
    }

    private static double? FindPrevious(LocalMissionRecords? records, BridgeAccountContext owner,
        Outcome outcome, ContractCollaborationNotice row, (string? DefinitionId, string? Code)? kind, double? runBest)
    {
        if (records is null || outcome.MissionId is not { } missionId || kind is not { } key ||
            row.Kind != ContractCollaborationNotices.Completed || row.ElapsedSeconds is not { } elapsed)
            return null;
        try
        {
            var fastest = records.PreviousFastestSeconds(owner, missionId, key.DefinitionId, key.Code, outcome.At);
            // Only tightens readable history; without it there is no record to beat.
            if (fastest is not null && runBest is { } earlier && earlier < fastest) fastest = earlier;
            return fastest > elapsed ? fastest : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or ArgumentException)
        { return null; }
    }

    private void DeliverReadyEndings(DateTimeOffset now, Func<bool> current, List<Task> deliveries)
    {
        _endWindow.RemoveAll(p => p.Event.Mission?.Quiet == true);
        while (_endWindow.Count > 0)
        {
            var end = _endWindow[0].Event.ObservedAt + OutcomeWindow;
            if (now < end) return;
            var window = _endWindow.TakeWhile(p => p.Event.ObservedAt < end).ToArray();
            if (window.Length <= 3)
            {
                // A later event may still form a burst with events in the next five seconds.
                deliveries.Add(PresentOutcomeAsync(_endWindow[0], current));
                _endWindow.RemoveAt(0);
                continue;
            }
            _endWindow.RemoveRange(0, window.Length);
            foreach (var group in window.GroupBy(p => p.Event.Kind))
            {
                var members = group.ToArray();
                deliveries.Add(members.Length == 1 ? PresentOutcomeAsync(members[0], current) :
                    PresentOutcomeGroupAsync(members, current));
            }
        }
    }

    private async Task PresentOutcomeAsync(PendingOutcome pending, Func<bool> current)
    {
        var row = await pending.Row.ConfigureAwait(false);
        await PresentOutcomeCopyAsync(row, () => current() && pending.Event.Mission?.Quiet != true, pending.Event.Mission?.TitleMarkup)
            .ConfigureAwait(false);
    }

    private async Task PresentOutcomeGroupAsync(PendingOutcome[] members, Func<bool> current)
    {
        var first = await members[0].Row.ConfigureAwait(false);
        var count = members.Count(p => p.Event.Mission?.Quiet != true);
        if (count == 1)
        {
            await PresentOutcomeAsync(members.Single(p => p.Event.Mission?.Quiet != true), current).ConfigureAwait(false);
        }
        else if (count > 1)
        {
            await PresentOutcomeCopyAsync(first with { Count = count, ContractTitle = null,
                ElapsedSeconds = null, PreviousSeconds = null, Joined = false },
                () => current() && members.Count(p => p.Event.Mission?.Quiet != true) == count).ConfigureAwait(false);
        }
    }

    private async Task PresentOutcomeCopyAsync(ContractCollaborationNotice row, Func<bool> current, string? markup = null)
    {
        if (_overlay is not { } overlay || !current()) return;
        try
        {
            await overlay.TryPresentLocalGameEventAsync(new(Guid.NewGuid().ToString("N"), row.Kind,
                LifeEventContext.Unknown, current, Copy: language => ContractCollaborationNotices.Copy(row, language), ContractMarkup: markup),
                CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception) { }
    }

    internal async Task PresentGauntletPrerequisiteAsync(string required, Func<bool> current)
    {
        if (_overlay is not { } overlay || !current()) return;
        try
        {
            await overlay.TryPresentLocalGameEventAsync(new(Guid.NewGuid().ToString("N"),
                ContractCollaborationNotices.Completed, LifeEventContext.Unknown, current,
                Copy: language => (GauntletPrerequisiteCopy(required, language), "")), CancellationToken.None)
                .ConfigureAwait(false);
        }
        catch (Exception) { }
    }

    internal static string GauntletPrerequisiteCopy(string required, string language) =>
        language.StartsWith("en", StringComparison.OrdinalIgnoreCase)
            ? $"This attempt does not count. Complete “Combat Gauntlet · {required[^1]}” first."
            : language.Equals("zh-TW", StringComparison.OrdinalIgnoreCase) ||
                language.Equals("zh-HK", StringComparison.OrdinalIgnoreCase) ||
                language.StartsWith("zh-Hant", StringComparison.OrdinalIgnoreCase)
                ? $"這次不計入：先完成「戰鬥試煉·{required[^1]}」"
                : $"这次不计入：先完成「战斗试炼·{required[^1]}」";
}
