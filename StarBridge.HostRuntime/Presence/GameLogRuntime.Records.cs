using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogRuntime
{
    private LocalRecordsRuntime? _detailedRecords;
    private readonly List<GameplayRecordChange> _detailedChanges = [];

    internal void ConfigureDetailedRecords(LocalRecordsRuntime records)
    {
        lock (_sync)
        {
            _detailedRecords = records;
            _reader.DetailedRecords = new(change =>
            {
                if (_detailedChanges.Count < 32_768) _detailedChanges.Add(change);
            }, _time.LocalTimeZone);
            _reader.SourceReset += _detailedChanges.Clear;
        }
    }

    private void CompleteDetailedRecords(CancellationToken token, string? expected)
    {
        if (_detailedRecords is not { } records) return;
        var owner = _owner;
        var ended = _observation.State == "waiting" && _reader.CleanlyEndedContractHandle is not null;
        if (_observation.State == "reading" && _error is null && AccountSlotCurrent() &&
            !_reader.IdentityInvalidated && !token.IsCancellationRequested) return;
        var handle = ended ? _reader.CleanlyEndedContractHandle : _observation.Handle;
        bool Current() => !token.IsCancellationRequested && !_disposed && !_stopped &&
            _settings is { Enabled: true, Channel: "LIVE" } && _error is null &&
            (ended || _observation.State == "identified") &&
            _owner == owner && AccountSlotCurrent() && _recordingAllowed() && !_reader.IdentityInvalidated &&
            _reader.DetailedOwnerMatches(handle) &&
            expected is not null && string.Equals(expected, handle, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(expected, _verifiedHandle(), StringComparison.OrdinalIgnoreCase);
        try
        {
            if (owner.Context is not { } account || !Current() || !records.Enabled(account))
            {
                _reader.DetailedRecords?.DropOccupancy();
                return;
            }
            if (_detailedChanges.Count == 0 && !ended) return;
            records.Gameplay(account, _detailedChanges, null, Current, ended);
        }
        catch (Exception) { /* Detailed records cannot change other Game.log consumers. */ }
        finally { _detailedChanges.Clear(); }
    }
}
