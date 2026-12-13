using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

// PollId holds the event id when Event is set. Poll keys keep their original shape and storage keys.
internal readonly record struct ActivityReminderKey(string ScopeType, string ScopeId, string PollId, bool Event = false);
// For a schedule, LocalClose is the local start, and Start is the server start time that a reschedule changes.
internal sealed record ActivityReminderPoll(ActivityReminderKey Key, DateTimeOffset LocalClose, long RequestedAt,
    TimeSpan RemainingAtRequest, bool CanRemind, DateTimeOffset? Start = null, string? Title = null)
{
    internal TimeSpan Remaining(TimeProvider clock) => RemainingAtRequest - clock.GetElapsedTime(RequestedAt);
    internal TimeSpan Lead => Key.Event ? TimeSpan.FromMinutes(30) : TimeSpan.FromHours(1);
}

internal sealed record ActivityReminderDelivery(ActivityReminderPoll Poll, Func<bool> IsCurrent);

internal sealed class ActivityReminderSession(string root, object gate, TimeProvider clock,
    Func<ActivityReminderDelivery, CancellationToken, Task> present, Func<bool>? eventsEnabled = null) : IDisposable
{
    private sealed record Owner(BridgeAccountContext Context, long Generation, Func<bool> Current,
        Func<CancellationToken, Task<ActivityReminderPoll[]>> Read, CancellationTokenSource Lifetime);
    private sealed record Receipt(bool Enabled, bool Attempted, DateTimeOffset? RemindedAt = null, DateTimeOffset? RemindedStart = null);
    private readonly ActivityReminderJournal _journal = new(root);
    private readonly Dictionary<ActivityReminderKey, ActivityReminderPoll> _visible = [];
    private readonly Dictionary<ActivityReminderKey, DateTimeOffset?> _due = [];
    // A schedule is skipped only for the start time it had when skipped, so a reschedule is planned again.
    private readonly Dictionary<ActivityReminderKey, DateTimeOffset?> _skipped = [];
    private readonly Dictionary<ActivityReminderKey, ActivityReminderPoll> _deliveries = [];
    private ITimer? _timer;
    private Owner? _owner;
    private long _snapshot;
    private bool _busy;
    private bool _disposed;

    internal void Observe(BridgeAccountContext context, long generation, ActivityReminderPoll[] rows, Func<bool> current,
        Func<CancellationToken, Task<ActivityReminderPoll[]>> read)
    {
        lock (gate)
        {
            if (_disposed || !current()) return;
            _owner ??= new(context, generation, current, read, new());
            ++_snapshot;
            UpdateVisibility(rows);
            ArmLocked();
        }
    }

    private void UpdateVisibility(ActivityReminderPoll[] rows)
    {
        _visible.Clear();
        foreach (var row in rows) _visible[row.Key] = row;
        foreach (var key in _deliveries.Keys.ToArray())
            if (!_visible.TryGetValue(key, out var row) || !row.CanRemind ||
                key.Event && _deliveries[key].Start != row.Start) _deliveries.Remove(key);
    }

    internal bool IsVisible(BridgeAccountContext context, long generation, ActivityReminderKey key) =>
        Matches(context, generation) && _visible.ContainsKey(key);

    internal bool? ReadPreference(BridgeAccountContext context, long generation, ActivityReminderKey key) =>
        IsVisible(context, generation, key) ? _journal.Read(StorageKey(context, key)).Enabled : null;

    internal (bool Enabled, DateTimeOffset? RemindedAt)? ReadReminder(BridgeAccountContext context, long generation,
        ActivityReminderKey key)
    {
        lock (gate)
        {
            if (!IsVisible(context, generation, key)) return null;
            var state = _journal.Read(StorageKey(context, key));
            return (state.Enabled, Reminded(state, _visible[key]) ? state.RemindedAt : null);
        }
    }

    internal bool EventsEnabled() => eventsEnabled?.Invoke() != false;

    internal void RefreshSchedule()
    {
        lock (gate) ArmLocked();
    }

    private static bool Reminded(Receipt state, ActivityReminderPoll row) =>
        state.Attempted && (!row.Key.Event || state.RemindedStart == row.Start);

    private bool Skipped(ActivityReminderPoll row) =>
        _skipped.TryGetValue(row.Key, out var start) && (!row.Key.Event || start == row.Start);

    internal bool? SavePreference(BridgeAccountContext context, long generation, ActivityReminderKey key, bool enabled)
    {
        lock (gate)
        {
            if (!IsVisible(context, generation, key)) return null;
            var storageKey = StorageKey(context, key);
            var state = _journal.Read(storageKey);
            bool Current() => IsVisible(context, generation, key);
            if (!Current()) return null;
            if (!_journal.TryWrite(storageKey, state with { Enabled = enabled }, Current))
                throw new AccountBridgeHostException("activities.reminderUnavailable");
            if (!enabled) _deliveries.Remove(key);
            ArmLocked();
            return enabled;
        }
    }

    internal void RevokeOrganization(string type, string id)
    {
        lock (gate)
        {
            ++_snapshot;
            var ids = type == "COMMUNITY" ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;
            bool MatchesOrganization(ActivityReminderKey key) => key.ScopeType == type && ids.Equals(key.ScopeId, id);
            foreach (var key in _visible.Keys.Where(MatchesOrganization).ToArray())
                _visible.Remove(key);
            foreach (var key in _deliveries.Keys.Where(MatchesOrganization).ToArray())
                _deliveries.Remove(key);
            if (_visible.Count == 0) ReleaseTimer();
            else ArmLocked();
        }
    }

    internal void Invalidate(ActivityReminderKey key, BridgeAccountContext context, long generation)
    {
        lock (gate)
        {
            if (!Matches(context, generation)) return;
            ++_snapshot;
            _visible.Remove(key);
            _deliveries.Remove(key);
            _skipped[key] = null;
            ArmLocked();
        }
    }

    private bool Matches(BridgeAccountContext context, long generation) =>
        _owner is { } owner && Owns(owner) && owner.Context == context && owner.Generation == generation;

    private bool Owns(Owner owner) => ReferenceEquals(_owner, owner) && owner.Current();

    private IEnumerable<ActivityReminderPoll> Eligible(Owner owner) =>
        _visible.Values.Where(row => row.CanRemind && !_due.ContainsKey(row.Key) && !Skipped(row) &&
            row.Remaining(clock) > TimeSpan.Zero && (!row.Key.Event || EventsEnabled()) &&
            _journal.Read(StorageKey(owner.Context, row.Key)) is { Enabled: true } state && !Reminded(state, row));

    private void ArmLocked()
    {
        if (_disposed) return;
        TimeSpan? next = null;
        if (!_busy && _owner is { } owner && Owns(owner))
            next = Eligible(owner).Select(row => (TimeSpan?)(row.Remaining(clock) - row.Lead)).Min();

        if (next is { } delay)
        {
            _timer ??= clock.CreateTimer(_ => _ = ProcessDueAsync(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            _timer.Change(delay <= TimeSpan.Zero ? TimeSpan.Zero : delay, Timeout.InfiniteTimeSpan);
        }
        else
            _timer?.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
    }

    private async Task ProcessDueAsync()
    {
        Owner owner;
        CancellationToken token;
        ActivityReminderPoll[] due;
        long snapshot;
        lock (gate)
        {
            if (_busy || _owner is not { } candidate || !Owns(candidate)) return;
            due = Eligible(candidate).Where(row => row.Remaining(clock) <= row.Lead).ToArray();
            if (due.Length == 0) { ArmLocked(); return; }
            owner = candidate;
            token = owner.Lifetime.Token;
            snapshot = _snapshot;
            _busy = true;
            foreach (var row in due) _due.Add(row.Key, row.Start);
        }

        try
        {
            var rows = await owner.Read(token).ConfigureAwait(false);
            lock (gate)
            {
                if (!Owns(owner) || snapshot != _snapshot) return;
                UpdateVisibility(rows);
            }
            foreach (var row in due)
                await PresentAsync(owner, snapshot, row.Key, token).ConfigureAwait(false);
        }
        catch (Exception error) when (ReadFailed(error)) { }
        finally
        {
            lock (gate)
            {
                if (ReferenceEquals(owner, _owner))
                {
                    foreach (var row in due)
                    {
                        _due.Remove(row.Key);
                        if (!row.Key.Event || EventsEnabled()) _skipped[row.Key] = row.Start;
                    }
                }
                _busy = false;
                ArmLocked();
            }
        }
    }

    private Task PresentAsync(Owner owner, long snapshot, ActivityReminderKey key, CancellationToken token)
    {
        var storageKey = StorageKey(owner.Context, key);
        long enqueued;
        ActivityReminderPoll poll;
        bool Current()
        {
            lock (gate)
                return Owns(owner) && _deliveries.TryGetValue(key, out var queued) && ReferenceEquals(queued, poll) &&
                    _visible.TryGetValue(key, out var visible) && visible.CanRemind && visible.Remaining(clock) > TimeSpan.Zero &&
                    poll.Remaining(clock) > TimeSpan.Zero && clock.GetElapsedTime(enqueued) < TimeSpan.FromSeconds(30) &&
                    (!key.Event || visible.Start == poll.Start && EventsEnabled()) && _journal.Read(storageKey).Enabled;
        }
        lock (gate)
        {
            if (!Owns(owner) || _snapshot != snapshot || !_visible.TryGetValue(key, out var confirmed) ||
                !confirmed.CanRemind) return Task.CompletedTask;
            var remaining = confirmed.Remaining(clock);
            if (remaining <= TimeSpan.Zero || remaining > confirmed.Lead || key.Event && !EventsEnabled())
                return Task.CompletedTask;
            var state = _journal.Read(storageKey);
            bool CanCommit() => Owns(owner) && confirmed.Remaining(clock) > TimeSpan.Zero;
            if (!state.Enabled || Reminded(state, confirmed) || !_journal.TryWrite(storageKey,
                    state with { Attempted = true, RemindedAt = clock.GetUtcNow(), RemindedStart = confirmed.Start }, CanCommit))
                return Task.CompletedTask;
            poll = confirmed;
            enqueued = clock.GetTimestamp();
            _deliveries[key] = poll;
        }
        return present(new(poll, Current), token);
    }

    private static bool ReadFailed(Exception error) => error is AccountBridgeHostException or BridgeProtocolException or
        OperationCanceledException or HttpRequestException or IOException or UnauthorizedAccessException or JsonException;

    internal void Reset(bool keepSkipped = false, bool releaseTimer = false)
    {
        lock (gate)
        {
            var prior = _owner;
            _owner = null;
            ++_snapshot;
            if (keepSkipped) foreach (var (key, start) in _due) _skipped[key] = start;
            else _skipped.Clear();
            _visible.Clear();
            _due.Clear();
            _deliveries.Clear();
            if (releaseTimer) ReleaseTimer();
            else _timer?.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            if (prior is not null) _ = CancelAsync(prior.Lifetime);
        }
    }

    private static async Task CancelAsync(CancellationTokenSource lifetime)
    {
        try { await lifetime.CancelAsync().ConfigureAwait(false); }
        finally { lifetime.Dispose(); }
    }

    private void ReleaseTimer()
    {
        _timer?.Dispose();
        _timer = null;
    }

    public void Dispose()
    {
        lock (gate)
        {
            if (_disposed) return;
            _disposed = true;
            Reset(releaseTimer: true);
        }
    }

    private static string StorageKey(BridgeAccountContext context, ActivityReminderKey key) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(key.Event
            ? JsonSerializer.Serialize(new { context, key.ScopeType, key.ScopeId, EventId = key.PollId, Kind = "event" })
            : JsonSerializer.Serialize(new { context, key.ScopeType, key.ScopeId, key.PollId }))));

    private sealed class ActivityReminderJournal(string root)
    {
        private readonly string _path = Path.Combine(root, "activity-poll-reminders.v1.json");
        private Dictionary<string, Receipt>? _rows;

        internal Receipt Read(string key) => Rows()?.GetValueOrDefault(key) ?? new(true, false);

        internal bool TryWrite(string key, Receipt receipt, Func<bool> current)
        {
            if (!current() || Rows() is not { } rows) return false;
            var next = new Dictionary<string, Receipt>(rows, StringComparer.Ordinal) { [key] = receipt };
            var temp = _path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                Directory.CreateDirectory(root);
                File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(next));
                if (!current()) return false;
                File.Move(temp, _path, overwrite: true);
                _rows = next;
                return true;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
            finally
            {
                try { File.Delete(temp); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
            }
        }

        private Dictionary<string, Receipt>? Rows()
        {
            if (_rows is not null) return _rows;
            try { return _rows = JsonSerializer.Deserialize<Dictionary<string, Receipt>>(File.ReadAllBytes(_path)); }
            catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return _rows = []; }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException) { return null; }
        }
    }
}
