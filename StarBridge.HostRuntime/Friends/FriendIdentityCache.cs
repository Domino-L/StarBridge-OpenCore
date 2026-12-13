namespace StarBridge.HostRuntime.Friends;

/// Hong Kong friend-identity results (a friend's callsign and game ID as that
/// friend shares them now) for one account scope, kept for two minutes so a
/// friends refresh every 10 seconds no longer asks once per friend each time.
/// Only successful reads are kept, including "hidden" results; an entry is
/// replaced whole by the next read and dropped whole when it expires, so a
/// field the friend has since hidden never survives. A new friend ID is read
/// at once. Another account scope, sign-out or an account change empties it.
internal sealed class FriendIdentityCache(TimeProvider? time = null)
{
    internal static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private const int MaxEntries = 2000;
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly object _gate = new();
    private readonly Dictionary<string, (long Stored, FriendView View)> _entries = new(StringComparer.Ordinal);
    private string? _scope;
    private long _epoch;

    internal void Clear()
    {
        lock (_gate) { _entries.Clear(); _scope = null; _epoch++; }
    }

    internal async Task<FriendView> ReadAsync(string scope, string id,
        Func<string, CancellationToken, Task<FriendView>> read, CancellationToken token)
    {
        long epoch;
        lock (_gate)
        {
            if (_scope != scope) { _entries.Clear(); _scope = scope; _epoch++; }
            epoch = _epoch;
            if (_entries.TryGetValue(id, out var entry))
            {
                if (_time.GetElapsedTime(entry.Stored) < Lifetime) return entry.View;
                _entries.Remove(id);
            }
        }
        // A failed read throws here and stores nothing.
        var view = await read(id, token).ConfigureAwait(false);
        lock (_gate)
        {
            // A read that finished after a clear or an account change is never kept.
            if (_epoch == epoch && _scope == scope && view.AccountId == id)
            {
                if (_entries.Count >= MaxEntries && !_entries.ContainsKey(id)) _entries.Clear();
                _entries[id] = (_time.GetTimestamp(), view);
            }
        }
        return view;
    }
}
