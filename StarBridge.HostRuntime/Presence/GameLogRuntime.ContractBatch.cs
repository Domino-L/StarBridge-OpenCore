using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.ContractBatchStore;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogRuntime
{
    private ContractBatchStore? _heldStore;
    private (BridgeAccountContext? Context, long Generation)? _checkedSlot;
    private Batch? _held;

    private void CheckHeldSlot((BridgeAccountContext? Context, long Generation) slot)
    {
        if (_heldStore == null) return;
        var now = _time.GetUtcNow();
        if (_checkedSlot == slot && (_held == null ||
            now >= _held.Since && now - _held.Since < TimeSpan.FromMinutes(30))) return;
        _checkedSlot = null;
        _held = null;
        try
        {
            if (_heldStore.DiscardOthers(slot.Context) && slot.Context is { IsComplete: true } owner)
            {
                using var lease = _heldStore.Open(owner);
                _held = lease.Read(slot.Generation, now);
            }
            _checkedSlot = slot;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException)
        {
            IdentityGateJournal.Changed("contract-held-storage", "code=unavailable");
        }
    }

    private void RejectHeld(string reason)
    {
        if (_held == null || _checkedSlot?.Context is not { } owner) return;
        using var lease = _heldStore!.Open(owner);
        lease.Clear(reason);
        _held = null;
    }

    private void HoldContracts(ContractBinding binding, CancellationToken token)
    {
        var now = _time.GetUtcNow();
        var additions = _contractEvents.Where(pair => pair.Live && pair.Event.Timestamp is { Offset.Ticks: 0 })
            .Select(pair => Evidence.From(pair.Event)).ToArray();
        if (additions.Length > 0 || _held != null && _contractGapThrough > _held.GapThrough.GetValueOrDefault())
        {
            using var lease = _heldStore!.Open(binding.Owner);
            var prior = lease.Read(binding.Generation, now);
            if (prior != null && prior.HandleHash != binding.HandleHash)
            {
                lease.Clear("handle");
                _held = null;
                BreakContractReading("handle_mismatch");
                return;
            }
            var batch = new Batch(ContractAchievementStore.OwnerHash(binding.Owner), binding.Generation,
                binding.HandleHash, prior?.Since ?? now, _reader.ContractOwnershipCovered && (prior?.Covered ?? true),
                prior?.Revision ?? _contractHistoryRevision, Later(prior?.GapThrough, _contractGapThrough),
                [.. prior?.Events ?? [], .. additions], prior?.Truncated ?? false);
            _held = batch.Events.Length == 0 ? null : lease.Save(batch, () =>
                !token.IsCancellationRequested && !_disposed && AccountSlotCurrent() && _owner == (binding.Owner, binding.Generation));
        }
        _contractEvents.Clear();
        _orisonEventCount = 0;
        _contractLogEvents.Clear();
    }

    private static DateTimeOffset? Later(DateTimeOffset? a, DateTimeOffset? b) =>
        a == null || b > a ? b : a;

    // Convert before the startup replay can mark a live acceptance historical.
    // Keep the lock until the tracker has committed the ordinary outbox.
    private void RecoverContracts(ContractBinding binding, string expected, CancellationToken token)
    {
        if (_held == null) return;
        bool Current() => !token.IsCancellationRequested && !_disposed && AccountSlotCurrent() &&
            _owner == (binding.Owner, binding.Generation) && _settings?.Channel == "LIVE" &&
            expected.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase);
        bool queued;
        using (var lease = _heldStore!.Open(binding.Owner))
        {
            _held = lease.Read(binding.Generation, _time.GetUtcNow());
            if (_held == null) return;
            if (_held.HandleHash != binding.HandleHash)
            {
                lease.Clear("handle");
                _held = null;
                return;
            }
            if (!Current()) throw new OperationCanceledException();
            var events = _held.Events.Select(e => (e.Restore(), true)).ToArray();
            try { _missionRecords?.Observe(binding.Owner, events, Current, _reader.ContractPlayerId); }
            catch (Exception) { /* Display records are independent of achievement evidence. */ }
            // A discarded prefix could have contained death or sharing evidence.
            if (_held.Truncated) _contractTracker!.Break(binding.Owner);
            queued = _contractTracker!.Observe(binding.Owner, FirstEntryObservation.HashHandle(expected),
                events, Current, _held.Covered, historyRevision: _held.Revision,
                gapThrough: Later(_held.GapThrough, _contractGapThrough));
            if (!Current()) throw new OperationCanceledException();
            lease.Clear();
            _held = null;
        }
        if (queued && Current()) ContractQueued?.Invoke();
    }
}
