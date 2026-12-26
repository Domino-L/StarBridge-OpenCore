namespace StarBridge.HostRuntime.Support;

internal enum EndSignal { Disconnect, Popup, Menu, Quit, Boundary }

internal readonly record struct EndEvidence(EndSignal Signal, DateTimeOffset At,
    bool Connected = false, int? Code = null, string? Kind = null);

// Only accepted reads reach this state. Process and log sampling have different
// locks, so the journal owns the single pending end and serializes its consumption.
public sealed partial class LocalGameEventJournal
{
    private sealed record PendingEnd(EndEvidence Evidence, long Revision, bool Quit = false);
    private readonly object _endLock = new();
    private PendingEnd? _end;
    private static readonly TimeSpan EndWindow = TimeSpan.FromSeconds(30);

    internal void CommitEnds(IEnumerable<EndEvidence> rows, DateTimeOffset now, long revision)
    {
        lock (_endLock)
        {
            if (revision != ClearRevision) return;
            if (_end?.Revision != revision) _end = null;
            foreach (var row in rows)
            {
                if (row.Signal == EndSignal.Boundary ||
                    (_end is { } previous && row.At - previous.Evidence.At > EndWindow))
                    FinishLeave();

                if (row.Signal == EndSignal.Boundary) continue;
                if (_end is not { } pending)
                {
                    if (row.Connected && row.Signal != EndSignal.Quit)
                        _end = new(row, revision);
                    continue;
                }
                var first = pending.Evidence;
                if ((row.At - first.At).Duration() > EndWindow) continue;
                if (row.Signal == EndSignal.Quit && row.At >= first.At)
                    _end = pending with { Quit = true };
                // A channel row supersedes a provisional popup/menu. A paired
                // row can clarify the cause but never move the disconnect time.
                if (row.Signal == EndSignal.Popup && first.Signal == EndSignal.Menu)
                    _end = pending with { Evidence = row with { At = first.At } };
                if (row.Signal != EndSignal.Disconnect) continue;
                if (first.Signal != EndSignal.Disconnect)
                    _end = pending with { Evidence = row };
                else if (first.Code is null || (first.Code == row.Code && first.Kind == "unknown"))
                    _end = pending with { Evidence = row with { At = first.At } };
            }
            ExpireEnd(now);
        }
    }

    internal void ExpireEnd(DateTimeOffset now)
    {
        lock (_endLock)
        {
            if (_end is { } pending && now - pending.Evidence.At >= EndWindow)
                FinishLeave();
        }
    }

    private void FinishLeave()
    {
        if (_end is not { } pending) return;
        _end = null;
        var row = pending.Evidence;
        Append(LocalGameEventCategories.Server, "ServerLeft", "已离开游戏服务器", "服务器标识已清空",
            row.At, expectedClearRevision: pending.Revision, reasonCode: row.Code, reasonKind: row.Kind);
    }

    internal void RecordProcess(bool running, DateTimeOffset now, long? revision)
    {
        lock (_endLock)
        {
            EndEvidence? reason = null;
            if (!running && _end is { Quit: true } pending && pending.Revision == revision &&
                now >= pending.Evidence.At && now - pending.Evidence.At <= EndWindow)
            {
                reason = pending.Evidence;
                _end = null;
            }
            else if (!running) FinishLeave();
            var entry = LocalGameEventPresentation.Process(running);
            Append(entry.Category, entry.EventType, entry.Title, entry.Detail,
                now, expectedClearRevision: revision, reasonCode: reason?.Code, reasonKind: reason?.Kind);
        }
    }
}
