using static StarBridge.HostRuntime.Presence.ContractNotificationLines;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogIdentityReader
{
    private bool _contractNotificationHasMiddle;
    private long _contractNotificationStart;

    private bool ObserveContractNotification(string line, GameProcessSession? process, DateTimeOffset now)
    {
        try
        {
            if (_contractNotification is not null)
            {
                var continuation = ClassifyContinuation(_contractNotification, _contractNotificationHasMiddle, line, out var body);
                if (continuation == Continuation.Interrupted)
                { _contractNotification = null; InterruptContracts(); }
                else
                {
                    _contractNotification += " " + body;
                    if (_contractNotification.Length > MaximumLength)
                    { _contractNotification = null; InterruptContracts(); return true; }
                    if (continuation == Continuation.Middle) _contractNotificationHasMiddle = true;
                    else
                    {
                        var combined = _contractNotification; _contractNotification = null;
                        var lastStart = _lineStart;
                        try
                        {
                            _lineStart = _contractNotificationStart;
                            Observe(combined, process, now, _contractNotificationLive);
                        }
                        finally { _lineStart = lastStart; }
                    }
                    return true;
                }
            }
            if (IsIncompleteContractNotification(line))
            {
                _contractNotification = line;
                _contractNotificationStart = _lineStart;
                _contractNotificationHasMiddle = false;
                _contractNotificationLive = process is not null && _following && _lineStart >= _liveFrom;
                return true;
            }
            return false;
        }
        catch (Exception error)
        {
            var pending = _contractNotification;
            _contractNotification = null;
            _session?.ReportContractFault(error, pending ?? line);
            if (pending is not null) _session?.ReportContractFault(error, line);
            return true;
        }
    }

}
