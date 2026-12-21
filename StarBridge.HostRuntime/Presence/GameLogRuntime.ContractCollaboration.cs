using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogRuntime
{
    internal void ConfigureContractCollaboration(ContractCollaborationNotices notices,
        ILocalGameOverlayEventSink? overlay, ContractParticipantName? resolveName = null)
    {
        lock (_sync) _session.ContractCollaboration?.Configure(notices, overlay, resolveName);
    }

    private void CompleteContractCollaboration(bool confirmed, CancellationToken token)
    {
        if (_session.ContractCollaboration is not { } notifier || !confirmed ||
            _settings?.Enabled != true || _reader.ContractPlayerId is null ||
            !_recordingAllowed() || _owner.Context is not { } context) return;
        var owner = _owner;
        bool Current() => !_disposed && !token.IsCancellationRequested && _recordingAllowed() &&
            !AccountSlotBlocked && _current() == owner;
        if (!Current()) return;
        notifier.Flush(context, Current, _missionRecords);
        FlushContractLog(context, Current);
    }

    // A skipped sample may have hidden an incoming share: mark it before breaking the read.
    private void ContractReadInterrupted()
    {
        var (missions, identified) = _reader.TakeDamagedContractLine();
        _session.ContractCollaboration?.ObserveReadInterruption(missions, identified);
        BreakContractReading(_reader.ReplacingGameSession ? "read_break" : "damaged");
    }
}
