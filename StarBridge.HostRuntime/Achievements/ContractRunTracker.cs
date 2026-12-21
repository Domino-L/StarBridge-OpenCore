using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Support;
using static StarBridge.HostRuntime.Achievements.ContractAchievementStore;

namespace StarBridge.HostRuntime.Achievements;

// A rule seam for verified template stages. Empty RequiredStages deliberately means
// first created objective + uninterrupted reading, not all 38 observed dynamic IDs.
internal sealed record ContractRequiredStage(string[] Texts, bool RequireCompleted);
internal sealed record ContractStageRule(string[] TravelTexts, ContractRequiredStage[] RequiredStages)
{
    internal static ContractStageRule? For(string? contract) => ContractAchievementPolicy.TsgContracts.Contains(contract)
        ? new(["前往 QV 采矿站", "Go to QV Mining Station"], []) : null;
    internal bool IsTravel(string? text) => text is not null && TravelTexts.Any(t =>
        text.TrimEnd(' ', ':', '：').Equals(t, StringComparison.OrdinalIgnoreCase));
}

internal sealed partial class ContractRunTracker(ContractAchievementStore store, Func<string?, ContractStageRule?>? rules = null,
    ContractRecordStore? records = null, LocalContractHistory? history = null,
    Action<ContractObservation>? liveCompletion = null)
{
    private readonly Func<string?, ContractStageRule?> _rules = rules ?? ContractStageRule.For;
    private readonly Guid _readingPeriod = Guid.NewGuid();
    private readonly HashSet<BridgeAccountContext> _broken = [];
    private bool _historyFailed;
    // Lets the other history writer of the same sample see that this one faulted.
    internal int HistoryFaults { get; private set; }
    internal bool NeedsFlush(BridgeAccountContext owner) => _broken.Contains(owner);
    private readonly HashSet<BridgeAccountContext> _damaged = [];
    internal void Break(BridgeAccountContext? owner, bool damaged = true)
    {
        if (owner is null) return;
        _broken.Add(owner);
        if (damaged) _damaged.Add(owner);
    }

    internal bool Observe(BridgeAccountContext owner, string handleHash, IReadOnlyList<(FleetEvent Event, bool Live)> events,
        Func<bool> current, bool ownershipCovered = false, bool continuationOnly = false, long? historyRevision = null,
        DateTimeOffset? gapThrough = null, DateTimeOffset? replayFrom = null, DateTimeOffset? replayThrough = null,
        IReadOnlyList<(FleetEvent Event, bool Live)>? interrupted = null)
    {
        _historyFailed = false;
        try { return ObserveRuns(owner, handleHash, events, current, ownershipCovered, continuationOnly,
            historyRevision, gapThrough, replayFrom, replayThrough, interrupted); }
        catch
        {
            Break(owner);
            // Display history has its own durable queue. An unavailable achievement
            // journal cannot stop it; replay is idempotent in LocalContractHistory.
            foreach (var (e, live) in events)
                if (e.Contract is { } data)
                    ObserveHistory(owner, e, new Run(data.MissionId, handleHash, _readingPeriod), current,
                        live && !(continuationOnly && e.Type == FleetEventType.ContractAccepted), historyRevision);
            throw;
        }
    }

    private bool ObserveRuns(BridgeAccountContext owner, string handleHash, IReadOnlyList<(FleetEvent Event, bool Live)> events,
        Func<bool> current, bool ownershipCovered, bool continuationOnly, long? historyRevision, DateTimeOffset? gapThrough,
        DateTimeOffset? replayFrom, DateTimeOffset? replayThrough,
        IReadOnlyList<(FleetEvent Event, bool Live)>? interrupted)
    {
        using var lease = store.Open(owner);
        var state = lease.Read(); var runs = state.Runs.ToDictionary(r => r.MissionId);
        var broken = _broken.Contains(owner); var changed = false; var queued = false;
        List<ContractObservation>? liveCompletions = null;
        changed |= ResumeSieges(runs, handleHash, events, replayFrom, replayThrough, _damaged.Contains(owner));
        if (broken)
            foreach (var (id, run) in runs.ToArray())
                if (run.AcceptedAt is not null && run.Outcome is null && !run.Gap)
                { runs[id] = run with { Gap = true }; changed = true; }
        var prefix = interrupted?.Count ?? 0;
        for (var index = -prefix; index < events.Count; index++)
        {
            var (e, live) = index < 0 ? interrupted![index + prefix] : events[index];
            if (!current()) throw new OperationCanceledException();
            if (e.Timestamp is not { } at || at.Offset != TimeSpan.Zero) continue;
            if (e.Type is FleetEventType.OrisonEvidenceLost or FleetEventType.PlayerDowned or FleetEventType.PlayerRevived or FleetEventType.PlayerDied
                or FleetEventType.PlayerRespawned or FleetEventType.OrisonSessionEnded or FleetEventType.OrisonInstanceEntered)
                changed |= ObserveSiegeLife(runs, handleHash, e.Type, at, live);
            if (e.Type is FleetEventType.PlayerDied or FleetEventType.PlayerRespawned)
            {
                if (index < 0) continue;
                foreach (var (id, run) in runs.ToArray())
                {
                    if (run.OrisonCandidate || run.AcceptedAt is null || at < run.AcceptedAt || run.Outcome is not null || run.EndedAt is not null || run.HandleHash != handleHash ||
                        (!live && run.ReadingPeriod != _readingPeriod) || at <= run.LastDeathAt) continue;
                    // Died then Respawned is one death; a parser-confirmed respawn without a preceding
                    // Died is itself death evidence. Downed/Revived never enter this branch.
                    var deaths = run.Deaths + (e.Type == FleetEventType.PlayerDied ? (run.Dead ? 0 : 1) : (run.Dead ? 0 : 1));
                    runs[id] = run with { Deaths = deaths, Dead = e.Type == FleetEventType.PlayerDied, LastDeathAt = at };
                    changed = true;
                }
                continue;
            }
            if (e.Contract is not { } data) continue;
            runs.TryGetValue(data.MissionId, out var prior);
            var runState = prior ?? new Run(data.MissionId, handleHash, _readingPeriod);
            if (runState.HandleHash != handleHash) continue;
            if (index < 0 && (runState.Outcome is not null || e.Type is FleetEventType.ContractShared or FleetEventType.ContractDefined))
                continue;
            // A delayed batch can touch a mission before its acceptance, or finish it in
            // this same pass. Persist the gap before either transition can certify the run.
            if (index >= 0 && at <= gapThrough && !runState.Gap && runState.Outcome is null)
            {
                runs[data.MissionId] = runState = runState with { Gap = true };
                changed = true;
            }
            // A historical end still blocks replay when draining a previous source.
            if (continuationOnly && prior?.AcceptedAt is null && prior?.Siege?.Start is null &&
                (live || e.Type != FleetEventType.ContractEnded))
            {
                ObserveHistory(owner, e, runState, current, live && e.Type != FleetEventType.ContractAccepted, historyRevision);
                continue; // Achievement continuation admission remains unchanged.
            }
            // Startup replay can disprove ownership. It can never grant it.
            if (e.Type == FleetEventType.ContractShared && runState.Outcome is null)
            {
                runs[data.MissionId] = runState with { Shared = true, Owner = false };
                changed = true;
                continue;
            }
            var siege = TrackSiege(runState, e.Type, data, at, live, ownershipCovered);
            if (index < 0 && siege.Siege is { } lost)
                siege = siege with { Siege = lost with { Incomplete = true } };
            if (siege != runState)
            {
                runs[data.MissionId] = runState = siege;
                changed = true;
            }
            var siegeOnly = runState.OrisonCandidate || runState.Siege is { Start: not null } or { ReplayPhase: true };
            if (index < 0 && (!siegeOnly || !live)) continue;
            // Historical startup acceptance only blocks a later repeated HUD acceptance. It never
            // supplies an acceptedAt, ownership, stages, or an upload. A run accepted live in this
            // Host may continue across game/process/log rotation, including its catch-up lines.
            if (!live && (siegeOnly || runState.AcceptedAt is null || runState.ReadingPeriod != _readingPeriod))
            {
                ObserveHistory(owner, e, runState, current, false, historyRevision);
                if (runState.AcceptedAt is null && !runState.Historical &&
                    e.Type is FleetEventType.ContractAccepted or FleetEventType.ContractEnded)
                { runs[data.MissionId] = runState with { Historical = true }; changed = true; }
                continue;
            }
            if (runState.Outcome is not null)
            {
                if (e.Type != FleetEventType.ContractAccepted) ObserveHistory(owner, e, runState, current, live, historyRevision);
                if (e.Type == FleetEventType.ContractEnded && data.State != runState.Outcome && !runState.Confirmed)
                { runs[data.MissionId] = runState with { Outcome = "CONFLICT", Pending = null }; changed = true; }
                continue;
            }
            if (runState.AcceptedAt is { } accepted && at < accepted) continue;
            var next = e.Type switch {
                _ when siegeOnly => ObserveOrison(runState, e.Type, data, at, live),
                FleetEventType.ContractShared when runState.AcceptedAt is null => runState with { Shared = true },
                FleetEventType.ContractDefined => Objective(runState with {
                    // The synthetic code is never sourced from a marker's contract field.
                    Contract = data.Contract == ContractAchievementPolicy.Orison ? null : data.Contract,
                    DefinitionId = data.DefinitionId }, data, at),
                FleetEventType.ContractAccepted when runState.AcceptedAt is null && !runState.Historical => runState with {
                    AcceptedAt = at, Owner = ownershipCovered && !runState.Shared && !runState.Gap && runState.ReadingPeriod == _readingPeriod,
                    ReadingPeriod = _readingPeriod },
                FleetEventType.ContractObjective when runState.AcceptedAt is not null => Objective(runState, data, at),
                FleetEventType.ContractEnded when runState.AcceptedAt is not null => End(runState, data.State, at),
                _ => runState };
            // Optional diagnostics share the admitted evidence and computed stages.
            // They never contribute to eligibility, ownership, or the durable outbox.
            if (live && (e.Type != FleetEventType.ContractAccepted ||
                runState.AcceptedAt is null && next.AcceptedAt is not null))
                ObserveHistory(owner, e, next, current, true, historyRevision);
            if (next != runState)
            {
                // Presentation facts precede durable enqueue. Records are display-only: a
                // capture failure (even a persistently corrupt records file) is recorded and
                // skipped, and never interrupts achievement judgement for this batch.
                try
                {
                    if (e.Type == FleetEventType.ContractAccepted && next.AcceptedAt is not null && runState.AcceptedAt is null)
                        records?.Capture(owner, next.MissionId, data.Text, null, current);
                    if (next.Pending is { } observation)
                        records?.Capture(owner, next.MissionId, null, new(null, observation.AcceptedAt, observation.ArrivedAt,
                            observation.CompletedAt, (next.Objectives ?? []).Length, observation.Owner, next.Deaths), current);
                }
                catch (Exception error) when (error is not OperationCanceledException)
                {
                    IdentityGateJournal.Changed("contract-records", $"code=write exception={IdentityGateJournal.Type(error)}");
                }
                runs[data.MissionId] = next; changed = true; queued |= next.Pending is not null;
                if (live && liveCompletion is not null && next.Pending is { } completion)
                    (liveCompletions ??= []).Add(completion);
            }
        }
        if (changed)
        {
            PruneAbandonedSieges(runs);
            lease.Save(new(runs.Values.ToArray()), current);
        }
        if (current()) { _broken.Remove(owner); _damaged.Remove(owner); }
        if (liveCompletions is not null)
            foreach (var completion in liveCompletions)
            {
                if (!current()) break;
                if (runs[completion.MissionId].Pending == completion)
                    liveCompletion?.Invoke(completion);
            }
        return queued;
    }

    private void ObserveHistory(BridgeAccountContext owner, FleetEvent evidence, Run run,
        Func<bool> current, bool live, long? revision)
    {
        if (_historyFailed) return;
        Exception? authorityError = null;
        bool HistoryCurrent()
        {
            try { return current(); }
            catch (Exception error) { authorityError = error; throw; }
        }
        try { history?.Observe(owner, evidence, run, HistoryCurrent, live, revision); }
        catch (Exception error) when (!ReferenceEquals(error, authorityError))
        {
            _historyFailed = true;
            HistoryFaults++;
            IdentityGateJournal.Changed("contract-history", $"code=observe exception={IdentityGateJournal.Type(error)}");
        }
    }

    // Only a phase state from the mission stream identifies the siege. A localized
    // "objective complete" HUD title cannot substitute for that state.
    private static bool IsOrisonPhase(ContractLogEvidence data) =>
        data.ObjectiveId == ContractAchievementPolicy.OrisonPhase && data.Text is null;

    private Run Objective(Run run, ContractLogEvidence data, DateTimeOffset at)
    {
        if (data.State == "COMPLETED" && data.Text is { } text &&
            ContractAchievementPolicy.IsHyperionArrival(text) && run.HyperionArrival is null)
            run = run with { HyperionArrival = at };
        if (data.ObjectiveId is null) return run;
        var goals = (run.Objectives ?? []).ToDictionary(o => o.Id);
        var goal = goals.GetValueOrDefault(data.ObjectiveId) ?? new(data.ObjectiveId, at, false, false, null);
        var travel = !run.TravelClosed && _rules(run.Contract)?.IsTravel(data.Text) == true;
        var completedAt = data.State == "COMPLETED" ? goal.CompletedAt ?? at : goal.CompletedAt;
        var updated = goal with { Created = goal.Created || data.Created, Travel = goal.Travel || travel, CompletedAt = completedAt,
            Text = goal.Text ?? (data.Text is { Length: <= 160 } ? data.Text.TrimEnd(' ', ':', '：') : null) };
        var closed = run.TravelClosed || data.Created && data.Text is not null && !travel;
        if (updated == goal && goals.ContainsKey(goal.Id) && closed == run.TravelClosed) return run;
        goals[goal.Id] = updated;
        var arrived = goals.Values.Where(g => g.Travel && g.CompletedAt is not null).Select(g => g.CompletedAt).Min();
        return run with { Objectives = goals.Values.ToArray(), ArrivedAt = run.ArrivedAt ?? arrived,
            TravelClosed = closed };
    }

    // The clock starts when the thermal exhaust diagnostic is done. It is the second objective the
    // game creates on arrival, which also identifies it where its text is not known. A run where it
    // was not seen keeps the earlier start at the facility.
    private static DateTimeOffset? HyperionStart(Run run)
    {
        var goals = run.Objectives ?? [];
        var exhaust = goals.FirstOrDefault(g => g.Text == "获取热力排放口的诊断数据");
        if (exhaust is null && run.HyperionArrival is { } arrival)
        {
            var created = goals.Where(g => g.Created && g.At >= arrival).OrderBy(g => g.At).Take(2).ToArray();
            // Only when the first one came with the arrival itself, so no objective was missed.
            if (created.Length == 2 && created[0].At - arrival <= TimeSpan.FromSeconds(5)) exhaust = created[1];
        }
        return exhaust?.CompletedAt ?? run.HyperionArrival;
    }

    private Run End(Run run, string? outcome, DateTimeOffset at)
    {
        if (outcome is null) return run;
        var next = run with { Outcome = outcome, EndedAt = at, Siege = outcome == "ABANDONED" ? run.Siege : null };
        if (outcome != "COMPLETED") return next;
        var goals = run.Objectives ?? [];
        var required = _rules(run.Contract)?.RequiredStages ?? [];
        var complete = run.ReadingPeriod == _readingPeriod && !run.Gap &&
            goals.Any(o => o.Created) &&
            required.All(stage => goals.Any(o => o.Text is not null && stage.Texts.Contains(o.Text, StringComparer.OrdinalIgnoreCase) &&
                o.Created && (!stage.RequireCompleted || o.CompletedAt is not null)));
        // Gauntlet has no arrival milestone. Objective states do not gate the award.
        var arrivedAt = ContractAchievementPolicy.GauntletAward(run.Contract) is not null ? null :
            ContractAchievementPolicy.IsHyperion(run.Contract) ? HyperionStart(run) : run.ArrivedAt;
        var observation = new ContractObservation(1, run.HandleHash, run.MissionId,
            ContractObservation.IsValidContract(run.Contract) ? run.Contract! : "unknown", run.DefinitionId,
            "completed", run.Owner, complete, run.Deaths, run.AcceptedAt!.Value, arrivedAt, at);
        return observation.IsValid ? next with { Pending = observation } : next;
    }
}
