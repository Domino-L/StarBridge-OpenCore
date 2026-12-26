using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Support;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogRuntime
{
    internal Func<string, FleetEvent?>? EventParser { set => _session.EventParser = value; }
    private bool _contractReadFaulted;
    private ContractRunTracker? _contractTracker;
    private sealed record PendingAttach(BridgeAccountContext Authentication, long Generation,
        GameLogIdentityReader.AttachPoint Point);
    private PendingAttach? _pendingAttach;

    private void CapturePendingAttach(GameplayContinuity state)
    {
        if (_contractTracker is null || _pendingAttach is not null || _stopped ||
            state.Authentication is not { } authentication) return;
        try
        {
            if (GameLogIdentityReader.CaptureAttachPoint(_probe()) is { } point)
                _pendingAttach = new(authentication, state.Generation, point);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or
            GameplayTimeException or ArgumentException or NotSupportedException)
        {
            // No trustworthy boundary. Keep the normal historical startup policy.
        }
    }
    private void ContractStep(Action action)
    {
        if (_contractReadFaulted) return;
        try { action(); IdentityGateJournal.Changed("gamelog-contract", "code=ok"); }
        catch (Exception error) { ContractReadFault(error, ""); }
    }
    private void ContractReadFault(Exception error, string line)
    {
        // Changed, not Event: a persistent fault would otherwise log every 0.5 s sample.
        IdentityGateJournal.Changed("gamelog-contract", $"code=contract exception={IdentityGateJournal.Type(error)}");
        if (_owner.Context is { } owner)
        {
            foreach (var (e, _) in _contractEvents)
                if (e.Contract is { } data) _contractUncertain.Add((owner, data.MissionId));
        }
        _session.ContractCollaboration?.MarkSampleGap();
        QuarantineContractLine(line);
        _contractReadFaulted = true;
        BreakContractReading("read_fault");
    }
    private void QuarantineContractLine(string line)
    {
        // Parsing may have failed before emitting an event. Quarantine GUIDs on
        // the bounded failed/skipped lines without logging any contents.
        for (var i = 0; i + 36 <= line.Length; i++)
            if (Guid.TryParseExact(line.AsSpan(i, 36), "D", out var id))
            {
                var mission = id.ToString("D");
                _session.ContractCollaboration?.Quarantine(mission);
                if (_owner.Context is { } owner) _contractUncertain.Add((owner, mission));
                i += 35;
            }
    }
    private LocalContractHistory? _contractHistory;
    private LocalMissionRecords? _missionRecords;
    private bool _contractEvidenceSubscribed;
    private void SubscribeContractEvidence()
    {
        if (_contractEvidenceSubscribed) return;
        // Only contract evidence (including deaths) uses the pending owner's
        // append boundary. Other consumers retain the ordinary EOF gate.
        _session.ContractEvidence += (e, live) => AddContractEvidence(e, live || _reader.AppendedDuringAttach);
        _session.OrisonEvidence += AddContractEvidence;
        _reader.ContractSessionEnded += AddSessionEnd;
        _session.ContractLogEvidenceRead += (e, live) =>
        {
            // A startup replay only marks the acceptance, so a later repeated notice is not
            // written as a new acceptance at the wrong time.
            if (e.Type == FleetEventType.ContractAccepted && e.Contract is { } accepted &&
                (live ? _contractLogReplayed.Contains(accepted.MissionId)
                    : _contractLogReplayed.Count < 8192 && _contractLogReplayed.Add(accepted.MissionId))) return;
            if (_contractHistory is not null && _settings?.Channel == "LIVE" && _contractLogEvents.Count < 1024)
                _contractLogEvents.Add((e, live, _contractHistoryRevision));
        };
        _contractEvidenceSubscribed = true;
    }
    internal void ConfigureMissionRecords(LocalMissionRecords records)
    {
        lock (_sync) { _missionRecords = records; SubscribeContractEvidence(); }
    }
    private void ObserveMissionRecords(BridgeAccountContext owner, Func<bool> current)
    {
        try { _missionRecords?.Observe(owner, _contractEvents, current, _reader.ContractPlayerId); }
        catch (Exception) { /* Mission storage never changes the existing evidence consumers. */ }
    }
    private long _contractHistoryRevision;
    private int _contractHistoryFaultsAtSample;
    private readonly List<(FleetEvent Event, bool Live, long Revision)> _contractLogEvents = [];
    private readonly HashSet<string> _contractLogReplayed = new(StringComparer.Ordinal);
    // Runs after the record path, so its richer row (duration, arrival) wins; the history
    // deduplicates by mission and only fills what that path did not receive.
    private void FlushContractLog(BridgeAccountContext owner, Func<bool> current)
    {
        // A display-history fault stops this sample's whole history batch: the record
        // path already hit it, so these lines are not offered to the same store again.
        if ((_contractTracker?.HistoryFaults ?? 0) != _contractHistoryFaultsAtSample)
        { _contractLogEvents.Clear(); return; }
        try
        {
            foreach (var (e, live, revision) in _contractLogEvents)
                if (e.Contract is { } data)
                    _contractHistory?.Observe(owner, e, new(data.MissionId, "", Guid.Empty), current, live, revision);
        }
        catch (Exception error)
        {
            IdentityGateJournal.Changed("contract-history", $"code=observe exception={IdentityGateJournal.Type(error)}");
        }
        _contractLogEvents.Clear();
    }
    private readonly List<(FleetEvent Event, bool Live)> _contractEvents = [];
    // Ordinary contracts discard the batch on a broken line. Keep the intact
    // prefix private to siege adjudication until the same source passes attribution.
    private readonly List<(FleetEvent Event, bool Live)> _interruptedSiegeEvents = [];
    private readonly Dictionary<(string Reason, int Count), DateTimeOffset> _contractDropTimes = [];
    private readonly HashSet<(BridgeAccountContext Owner, string Mission)> _contractUncertain = [];
    // Only a previously verified binding can admit newly sampled live evidence.
    private sealed record ContractBinding(BridgeAccountContext Owner, long Generation, string HandleHash);
    private ContractBinding? _contractBinding;
    private DateTimeOffset? _contractSampleAt;
    // A multiline notice keeps its first timestamp and can finish after a batch drains.
    // Retain the latest cutoff for the reader's lifetime, including across clock rollback.
    private DateTimeOffset? _contractGapThrough;
    private CancellationToken _contractReadToken;
    internal event Action? ContractQueued;

    internal void ConfigureContracts(ContractAchievementStore store, ContractRecordStore? records = null,
        LocalContractHistory? history = null, Func<ContractObservation, string?>? missingPrerequisite = null)
    {
        lock (_sync) {
            SubscribeContractEvidence();
            _contractHistory = history;
            _heldStore = new(store);
            _checkedSlot = null;
            _held = null;
            _contractTracker = new(store, records: records, history: history, liveCompletion: observation =>
            {
                var owner = _owner;
                if (_session.ContractCollaboration is { } notifier &&
                    missingPrerequisite?.Invoke(observation) is { } required)
                    _ = notifier.PresentGauntletPrerequisiteAsync(required,
                        () => !_disposed && _recordingAllowed() && !AccountSlotBlocked && _current() == owner);
            });
            _contractSampleAt = null;
            DiscardContractEvents("reconfigured");
            _contractLogEvents.Clear();
        }
    }
    private void ContractHeartbeat()
    {
        var now = _time.GetUtcNow();
        // This is a reader heartbeat, never a Game.log silence timeout. Game restarts and
        // quiet logs are permitted while the Host's existing 500 ms sampler keeps running.
        if (_contractSampleAt is { } before && (now < before || now - before > TimeSpan.FromSeconds(10)))
        {
            _session.ContractCollaboration?.InvalidateTiming();
            _contractTracker?.Break(_owner.Context, damaged: false);
            if (_contractGapThrough is null || before > _contractGapThrough)
                _contractGapThrough = before;
        }
        _contractSampleAt = now;
    }
    private void DiscardContractEvents(string reason)
    {
        _contractBinding = null;
        if (reason == "damaged" && _contractTracker is not null)
            _interruptedSiegeEvents.AddRange(_contractEvents.Take(8192 - _interruptedSiegeEvents.Count));
        else _interruptedSiegeEvents.Clear();
        // The display queue can contain lines even when no achievement event was admitted.
        if (reason is "handle_mismatch" or "source_rejected" or "read_rejected" or "source_reset")
            _contractLogEvents.Clear();
        var count = _contractEvents.Count - _orisonEventCount;
        _contractEvents.Clear();
        _orisonEventCount = 0;
        if (count == 0) return;
        var key = (reason, count);
        var now = _time.GetUtcNow();
        if (!_contractDropTimes.TryGetValue(key, out var last) || now < last || now - last >= TimeSpan.FromMinutes(1))
        {
            _contractDropTimes[key] = now;
            IdentityGateJournal.Event("gamelog-contract-drop", $"code={reason} count={count}");
        }
    }
    private void BreakContractReading(string reason = "read_break")
    {
        try { _contractTracker?.Break(_owner.Context, damaged: reason is "damaged" or "read_fault"); }
        catch (Exception error) { IdentityGateJournal.Changed("gamelog-contract", $"code=break exception={IdentityGateJournal.Type(error)}"); }
        finally { DiscardContractEvents(reason); }
    }
    private int _orisonEventCount;
    private void AddContractEvidence(FleetEvent e, bool live)
    {
        if (_contractTracker is null && _missionRecords is null) return;
        if (_settings?.Channel != "LIVE")
        {
            IdentityGateJournal.Changed("gamelog-contract-drop", "code=channel");
            return;
        }
        if (_contractReadFaulted)
        {
            if (_owner.Context is { } faultOwner && e.Contract is { } uncertain)
                _contractUncertain.Add((faultOwner, uncertain.MissionId));
            return;
        }
        if (e.Type is FleetEventType.OrisonSessionEnded or FleetEventType.OrisonInstanceEntered or FleetEventType.OrisonEvidenceLost
            or FleetEventType.PlayerDowned or FleetEventType.PlayerRevived)
        {
            if (_contractTracker is null) return;
            if (_orisonEventCount >= 8192) { _contractTracker.Break(_owner.Context); return; }
            _orisonEventCount++;
        }
        else if (_contractEvents.Count - _orisonEventCount >= 8192)
        {
            if (_owner.Context is { } overflowOwner && e.Contract is { } overflow)
                _contractUncertain.Add((overflowOwner, overflow.MissionId));
            ContractReadFault(new InvalidDataException(), "");
            return;
        }
        _contractEvents.Add((e, live && !(e.Contract is { } data && _owner.Context is { } owner &&
            _contractUncertain.Contains((owner, data.MissionId)))));
    }
    private void AddSessionEnd(DateTimeOffset at, bool live) =>
        AddContractEvidence(new(FleetEventType.OrisonSessionEnded, "LocalPlayer", Timestamp: at), live);

    private void CompleteContractSource(string? handle, bool complete, bool ownershipCovered)
    {
        if (!_checkingUnknownProcess)
        {
            if (complete && _reader.LastContractTimestamp is { } last) AddSessionEnd(last, true);
            ContractStep(() => PersistContractSource(handle, complete, ownershipCovered, continuationOnly: true));
        }
    }

    private void PersistContractSource(string? handle, bool complete, bool ownershipCovered, bool continuationOnly)
    {
        var owner = _owner;
        var expected = _verifiedHandle();
        var readToken = _contractReadToken;
        bool Current() => !readToken.IsCancellationRequested && !_disposed && AccountSlotCurrent() &&
            _owner == owner && string.Equals(expected, _verifiedHandle(), StringComparison.OrdinalIgnoreCase);
        if (_held is not null || !complete || handle is null || expected is null || !expected.Equals(handle, StringComparison.OrdinalIgnoreCase) ||
            !Current() || _settings?.Channel != "LIVE" || _error is not null || owner.Context is null)
        { BreakContractReading("source_rejected"); return; }
        try
        {
            ObserveMissionRecords(owner.Context, Current);
            var queued = _contractTracker?.Observe(owner.Context, FirstEntryObservation.HashHandle(expected),
                _contractEvents, Current, ownershipCovered, continuationOnly, _contractHistoryRevision, _contractGapThrough,
                _reader.ReplayFrom, _reader.ReplayThrough, _interruptedSiegeEvents) == true;
            _interruptedSiegeEvents.Clear();
            _contractEvents.Clear(); _orisonEventCount = 0;
            if (queued && Current()) ContractQueued?.Invoke();
        }
        catch (Exception error) { ContractReadFault(error, ""); }
    }
    private void CompleteContractRead(CancellationToken token, string? expected)
    {
        if (_contractTracker is null && _missionRecords is null) { DiscardContractEvents("no_consumer"); return; }
        // A fully consumed SystemQuit is a normal session end, not an observation gap.
        // The identity is only used to finish this private batch; presence stays offline.
        if (_observation.State == "waiting" && _reader.CleanlyEndedContractHandle is { } endedHandle)
        { PersistContractSource(endedHandle, true, _reader.ContractOwnershipCovered, continuationOnly: false); return; }
        if (_contractTracker is not null && !token.IsCancellationRequested && AccountSlotCurrent() &&
            !_reader.IdentityInvalidated && _error is null && _settings?.Channel == "LIVE" &&
            _owner.Context is { } bound && _observation is { State: "identified", Handle: { } observed })
        {
            var binding = new ContractBinding(bound, _owner.Generation, IdentityHash(observed));
            if (_held != null && (_held.HandleHash != binding.HandleHash ||
                expected != null && !expected.Equals(observed, StringComparison.OrdinalIgnoreCase)))
            {
                RejectHeld("handle");
                BreakContractReading("handle_mismatch");
                return;
            }
            if (expected is null && binding == _contractBinding)
            {
                HoldContracts(binding, token);
                return;
            }
            if (expected is not null && expected.Equals(observed, StringComparison.OrdinalIgnoreCase))
            {
                _contractBinding = binding;
                RecoverContracts(binding, expected, token);
            }
            else _contractBinding = null;
        }
        else if (_reader.IdentityInvalidated && _held != null)
        { RejectHeld("handle"); BreakContractReading("read_rejected"); return; }
        else _contractBinding = null;
        if (token.IsCancellationRequested || !AccountSlotCurrent() || _reader.IdentityInvalidated ||
            _error is not null || expected is null || _settings?.Channel != "LIVE" ||
            _observation.State is not ("identified" or "reading" or "notRunning"))
        { BreakContractReading("read_rejected"); return; }
        if (_observation.State == "reading") return; // Bounded identity catch-up has not finished.
        var owner = _owner;
        if (owner.Context is null) return;
        if (_contractEvents.Count == 0 && _contractTracker?.NeedsFlush(owner.Context) != true)
        {
            if (!expected.Equals(_observation.Handle, StringComparison.OrdinalIgnoreCase))
                _contractLogEvents.Clear();
            return;
        }
        bool Current() => !token.IsCancellationRequested && !_disposed && AccountSlotCurrent() &&
            _owner == owner && string.Equals(expected, _verifiedHandle(), StringComparison.OrdinalIgnoreCase);
        if (_observation.State == "notRunning") { DiscardContractEvents("not_running"); return; }
        if (!expected.Equals(_observation.Handle, StringComparison.OrdinalIgnoreCase))
        { BreakContractReading("handle_mismatch"); return; }
        var hash = FirstEntryObservation.HashHandle(expected);
        // Persist even a no-event heartbeat after a gap to invalidate active complete-run claims.
        try
        {
            ObserveMissionRecords(owner.Context, Current);
            var queued = _contractTracker?.Observe(owner.Context, hash, _contractEvents, Current, _reader.ContractOwnershipCovered,
                historyRevision: _contractHistoryRevision, gapThrough: _contractGapThrough,
                replayFrom: _reader.ReplayFrom, replayThrough: _reader.ReplayThrough,
                interrupted: _interruptedSiegeEvents) == true;
            _interruptedSiegeEvents.Clear();
            _contractEvents.Clear(); _orisonEventCount = 0;
            if (queued && Current()) ContractQueued?.Invoke();
        }
        catch (Exception error) { ContractReadFault(error, ""); }
    }
}
