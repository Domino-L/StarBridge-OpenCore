using StarBridge.Core.Events;

namespace StarBridge.HostRuntime.Support;

/// <summary>Already-presented local fields only; never retain FleetEvent.SourceLine,
/// GEID, vehicle instance ID or authentication data in the pending queue.</summary>
public sealed record LocalGameEventRecord(string Category, string EventType, string Title, string Detail,
    StarBridge.Core.Events.LifeEventContext LifeContext = StarBridge.Core.Events.LifeEventContext.Unknown,
    string? DisplayValue = null, string? DisplayPlayer = null);

/// <summary>Called under the existing GameLogRuntime lock. No timer, parser, file reader
/// or store of its own. Initial/recovery reads establish state but never append history.</summary>
public sealed class GameLogJournalBatch(LocalGameEventJournal journal, TimeProvider? time = null)
{
    private readonly Queue<LocalGameEventRecord> _pending = new();
    private readonly TimeProvider _clock = time ?? TimeProvider.System;
    // Work on a fork until the complete read passes the same identity and
    // clear-revision checks as ordinary rows. Reset discards only tentative work.
    private DriverCrashMerge _accepted = new();
    private DriverCrashMerge _working = new();
    private bool _boundary;
    private bool _following;
    private bool _continuing;
    private long _clearRevision;
    private readonly Queue<EndEvidence> _ends = new();

    internal void EndEvidenceRow(EndEvidence row)
    {
        if (!_following && row.Signal != EndSignal.Boundary) return;
        if (_ends.Count == LocalGameEventJournal.MaximumEntries) _ends.Dequeue();
        _ends.Enqueue(row);
    }

    internal void ExpireEnd() => journal.ExpireEnd(_clock.GetUtcNow());

    public void BeginRead()
    {
        if (!_continuing)
        {
            _pending.Clear();
            _ends.Clear();
            var revision = journal.ClearRevision;
            _working = _accepted.Copy();
            if (_boundary || revision != _clearRevision) EndTrip();
            _clearRevision = revision;
        }
        _working.Expire(_clock.GetUtcNow(), Enqueue);
    }

    public void Reset()
    {
        _following = false;
        _continuing = false;
        _pending.Clear();
        _ends.Clear();
        _boundary = true;
        _working = _accepted.Copy();
        EndTrip();
    }

    internal void EndTrip()
    {
        _working.Drain(Enqueue);
        _working = new();
    }

    internal void Collision(FleetEvent e, DateTimeOffset at, string ship)
    {
        if (_following) _working.Start(e, at, ship, _clock.GetUtcNow(), Enqueue);
    }

    internal void Destroyed(string line, DateTimeOffset at, string? self)
    {
        if (!_following) return;
        _working.Expire(_clock.GetUtcNow(), Enqueue);
        _working.Destroyed(line, at, self, Enqueue);
    }

    internal void Record(FleetEvent e, LocalGameEventRecord entry, Func<string?, string> location)
    {
        _working.Expire(_clock.GetUtcNow(), Enqueue);
        _working.Record(e, entry, location, Add);
    }

    public void Add(LocalGameEventRecord entry)
    {
        if (!_following || string.IsNullOrWhiteSpace(entry.Title)) return;
        Enqueue(entry);
    }

    private void Enqueue(LocalGameEventRecord entry)
    {
        if (_pending.Count == LocalGameEventJournal.MaximumEntries) _pending.Dequeue();
        _pending.Enqueue(entry with
        {
            Category = LocalGameEventJournal.NormalizeText(entry.Category, 32, "other"),
            EventType = LocalGameEventJournal.NormalizeText(entry.EventType, 80, "Unknown"),
            Title = LocalGameEventJournal.NormalizeText(entry.Title, 180, "未命名事件"),
            Detail = LocalGameEventJournal.NormalizeText(entry.Detail, 500, ""),
            DisplayPlayer = string.IsNullOrWhiteSpace(entry.DisplayPlayer) ? null :
                LocalGameEventJournal.NormalizeText(entry.DisplayPlayer, 80, "")
        });
    }

    // The caller checks the *completed* read's identity and current account generation.
    // An unreadable/ambiguous/incomplete batch is discarded, not partially committed.
    public void Complete(Func<bool> current, bool incomplete = false, Func<bool>? cleanQuit = null)
    {
        if (incomplete)
        {
            if (!current()) Reset();
            else _continuing = true;
            return;
        }
        try
        {
            if (!current())
            {
                // A clean quit invalidates live presence. Only its ending evidence
                // may commit, with the same verified owner and clear revision.
                if (cleanQuit?.Invoke() == true)
                    journal.CommitEnds(_ends, _clock.GetUtcNow(), _clearRevision);
                Reset();
                return;
            }
            if (_clearRevision != journal.ClearRevision) { _boundary = true; return; }
            _working.Expire(_clock.GetUtcNow(), Enqueue);
            foreach (var entry in _pending)
            {
                if (!current()) { Reset(); return; }
                journal.Append(entry.Category, entry.EventType, entry.Title, entry.Detail,
                    expectedClearRevision: _clearRevision, canAppend: current, lifeContext: entry.LifeContext,
                    displayValue: entry.DisplayValue, displayPlayer: entry.DisplayPlayer);
            }
            if (_clearRevision != journal.ClearRevision) { _boundary = true; return; }
            if (!current()) { Reset(); return; }
            journal.CommitEnds(_ends, _clock.GetUtcNow(), _clearRevision);
            _accepted = _working;
            _boundary = false;
            _following = true;
        }
        finally { _pending.Clear(); _ends.Clear(); _continuing = false; }
    }
}
