using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using static StarBridge.HostRuntime.Achievements.ContractAchievementStore;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class ContractRunTracker
{
    // Catch-up is submitted at EOF. A persisted checkpoint needs overlap, not
    // process-start coverage. A replay of the start itself also proves coverage.
    private bool ResumeSieges(Dictionary<string, Run> runs, string handle,
        IReadOnlyList<(FleetEvent Event, bool Live)> events, DateTimeOffset? from, DateTimeOffset? through, bool damaged)
    {
        var changed = false;
        HashSet<string>? starts = null;
        foreach (var (id, run) in runs.ToArray())
        {
            if (run.HandleHash != handle || run.Outcome is not (null or "ABANDONED")) continue;
            var s = run.Siege;
            if (s is null && run.OrisonCandidate && run.AcceptedAt is { } accepted)
                s = new(run.ReadingPeriod, accepted, run.LastDeathAt ?? run.ArrivedAt ?? accepted,
                    run.ArrivedAt, run.LastDeathAt, run.Deaths, run.Dead, Incomplete: run.Gap);
            if (s is null) continue;
            if (s.Period != _readingPeriod && (events.Count != 0 || through is not null))
            {
                if (starts is null)
                {
                    starts = [];
                    foreach (var (e, live) in events)
                    {
                        if (live || e.Timestamp is not { Offset.Ticks: 0 } at) continue;
                        if (from is null || at < from) from = at;
                        if (through is null || at > through) through = at;
                        if (e.Contract is { OrisonStart: true } data) starts.Add(data.MissionId);
                    }
                }
                var covered = starts.Contains(id) || from <= s.LastAt && through >= s.LastAt;
                s = s with { Period = _readingPeriod, Incomplete = s.Incomplete || !covered };
            }
            if (damaged) s = s with { Incomplete = true };
            if (run.Siege == s) continue;
            runs[id] = run with { Siege = s };
            changed = true;
        }
        return changed;
    }

    private static SiegeEvidence ReturnToSiege(SiegeEvidence s, DateTimeOffset at)
    {
        if (s.DisconnectedAt is not { } last || at < last) return s;
        return s with { DisconnectedAt = null, LastAt = at,
            LostDeathless = s.LostDeathless || at - last > TimeSpan.FromMinutes(10) };
    }

    private static bool ObserveSiegeLife(Dictionary<string, Run> runs, string handle, FleetEventType type,
        DateTimeOffset at, bool live)
    {
        var changed = false;
        foreach (var (id, run) in runs.ToArray())
        {
            if (run.HandleHash != handle || run.Siege is not { Away: false, LocalEnd: null } s ||
                at < s.FirstAt || !live && at < s.LastAt) continue;
            var next = type switch
            {
                FleetEventType.OrisonEvidenceLost => s with { Incomplete = true },
                FleetEventType.OrisonSessionEnded => s with {
                    DisconnectedAt = s.DisconnectedAt ?? at, LostDeathless = s.LostDeathless || s.Downed,
                    Downed = false, Dead = false },
                FleetEventType.OrisonInstanceEntered => ReturnToSiege(s, at),
                FleetEventType.PlayerDowned => s with { Downed = true },
                FleetEventType.PlayerRevived => s with { Downed = false },
                FleetEventType.PlayerDied or FleetEventType.PlayerRespawned when
                    s.DeathAt is null || at > s.DeathAt => s with {
                        Deaths = s.Deaths + (s.Dead ? 0 : 1), DeathAt = at,
                        Dead = type == FleetEventType.PlayerDied, Downed = false },
                _ => s
            };
            if (next == s) continue;
            if (at > next.LastAt) next = next with { LastAt = at };
            runs[id] = run.OrisonCandidate
                ? run with { Siege = next, Deaths = next.Deaths, LastDeathAt = next.DeathAt, Dead = next.Dead }
                : run with { Siege = next };
            changed = true;
        }
        return changed;
    }

    // No title matching. A real definition uses only the ordinary live acceptance
    // fields. Until then keep the extra facts independently, including before start.
    private Run TrackSiege(Run run, FleetEventType type, ContractLogEvidence data, DateTimeOffset at, bool live,
        bool ownershipCovered)
    {
        if (run.Outcome is not (null or "ABANDONED") || run.Confirmed ||
            run.Contract is not (null or ContractAchievementPolicy.Orison)) return run;
        if (type == FleetEventType.ContractDefined && (live || !run.OrisonCandidate))
        {
            // A real template takes precedence over a coincident HUD notice.
            if (run.OrisonCandidate && run.Siege is { } prior)
                return run with { Siege = null, OrisonCandidate = false, Contract = null, ArrivedAt = null,
                    AcceptedAt = prior.OrdinaryAccept, Owner = prior.OrdinaryOwner && !run.Shared };
            return run with { Siege = null };
        }
        var phase = type == FleetEventType.ContractObjective && IsOrisonPhase(data);
        var start = type == FleetEventType.ContractObjective && data.OrisonStart;
        var accept = type == FleetEventType.ContractAccepted;
        var abandon = type == FleetEventType.ContractEnded && data is { PlayerEnd: true, State: "ABANDONED" };
        if (run.Siege is null && !(phase || start || accept || abandon)) return run;
        if (!live && type == FleetEventType.ContractEnded && !abandon)
        {
            // A historical failure can close a siege. A historical success is
            // never either half of a grant. Drop ordinary replay-only scratch data.
            if (run.OrisonCandidate || run.Siege is { Start: not null } or { ReplayPhase: true })
                return data.State is "FAILED" or "WITHDRAWN" or "DEACTIVATED"
                    ? run with { Outcome = data.State, EndedAt = at, Siege = null } : run;
            if (run.AcceptedAt is null && run.Siege?.AbandonedAt is null) return run with { Siege = null };
        }
        var s = run.Siege ?? new SiegeEvidence(run.ReadingPeriod, run.AcceptedAt ?? at, at,
            DeathAt: run.LastDeathAt, Deaths: run.Deaths, Dead: run.Dead);
        if (live && accept && !run.Historical && s.OrdinaryAccept is null)
            s = s with { OrdinaryAccept = at, OrdinaryOwner = ownershipCovered && !run.Shared && !run.Gap &&
                run.ReadingPeriod == _readingPeriod };
        if (at < s.FirstAt && (start || accept)) s = s with { FirstAt = at };
        if (start && (s.Start is null || at < s.Start)) s = s with { Start = at };
        if (phase && !live) s = s with { ReplayPhase = true };
        if (abandon && (s.AbandonedAt is null || at > s.AbandonedAt))
            s = at < s.LastAt ? s with { AbandonedAt = at } :
                s with { AbandonedAt = at, Away = true, LocalEnd = null, PhaseComplete = false,
                    Downed = false, Dead = false, DisconnectedAt = null };
        if (accept || start || phase)
        {
            if (accept) s = ReturnToSiege(s, at);
            if (s.Away && at > s.AbandonedAt) s = s with { Away = false };
        }
        if (at > s.LastAt) s = s with { LastAt = at };
        // A previously anonymous mid-join can have an ordinary Abandon tombstone.
        // Only positive siege evidence may reopen it, never a repeated acceptance.
        if (live && (phase || start))
            return run with { Siege = s, OrisonCandidate = true, Outcome = null, EndedAt = null,
                Contract = ContractAchievementPolicy.Orison, AcceptedAt = s.FirstAt, ArrivedAt = s.Start, Owner = false,
                Deaths = s.Deaths, LastDeathAt = s.DeathAt, Dead = s.Dead };
        return run with { Siege = s };
    }

    private Run ObserveOrison(Run run, FleetEventType type, ContractLogEvidence data, DateTimeOffset at, bool live)
    {
        if (!live || run.Siege is not { } s) return run;
        if (type == FleetEventType.ContractEnded && data.State is "FAILED" or "WITHDRAWN" or "DEACTIVATED")
            return run with { Outcome = data.State, EndedAt = at, Siege = null };
        if (s.Away) return run;
        if (type == FleetEventType.ContractObjective && IsOrisonPhase(data) && data.State == "COMPLETED")
        {
            s = s with { PhaseComplete = true };
            run = Objective(run, data, at);
        }
        else if (type == FleetEventType.ContractEnded && data is { PlayerEnd: true, State: "COMPLETED" })
            s = s with { LocalEnd = s.LocalEnd ?? at };
        else return run;

        if (!s.PhaseComplete || s.LocalEnd is not { } end) return run with { Siege = s };
        var arrived = s.Incomplete || s.AbandonedAt is not null || s.Start > end ? null : s.Start;
        // Java evaluates the 90-minute wall clock. Only the upload gets the
        // non-zero death sentinel. Keep the journal and display record factual.
        var uploadedDeaths = arrived is not null && (s.LostDeathless || s.DisconnectedAt is not null)
            ? Math.Max(1, s.Deaths) : s.Deaths;
        var observation = new ContractObservation(1, run.HandleHash, run.MissionId, ContractAchievementPolicy.Orison,
            null, "completed", false, true, uploadedDeaths, s.FirstAt, arrived, end);
        return run with { Contract = ContractAchievementPolicy.Orison, AcceptedAt = s.FirstAt, ArrivedAt = arrived,
            Owner = false, Deaths = s.Deaths, EndedAt = end, Outcome = "COMPLETED", Siege = null,
            Pending = observation.IsValid ? observation : null };
    }

    private static void PruneAbandonedSieges(Dictionary<string, Run> runs)
    {
        foreach (var run in runs.Values.Where(r => (r.OrisonCandidate || r.Siege?.Start is not null) && r.Siege?.Away == true &&
                     r.Outcome is null && r.Pending is null && !r.Confirmed)
                 .OrderByDescending(r => r.Siege!.AbandonedAt).Skip(64).ToArray())
            runs.Remove(run.MissionId);
    }
}
