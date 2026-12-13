namespace StarBridge.HostRuntime.Account;

/// D393/D400: other people's equipped chat bubbles. Flutter names authors by
/// the opaque references it already holds; the Host turns them into SCM Core
/// user ids and never hands those ids back.
internal static class OthersChatBubbles
{
    internal const int MaxRefs = 50;
    internal const int MaxRefLength = 64;
    internal const int MaxIdsPerCall = 50;

    /// Core space author and unified direct peer refs both use lowercase GUIDs.
    internal static bool IsAuthorReference(string reference) =>
        reference.Length == 32 && reference.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
}

/// Successful bubble answers per account scope and Core user id, kept five
/// minutes. "No bubble" is an answer too. Failures are never stored. Another
/// account scope, sign-out or an account change empties it.
internal sealed class OthersChatBubbleCache(TimeProvider? time = null)
{
    internal static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(5);
    private const int MaxEntries = 4000;
    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly object _gate = new();
    private readonly Dictionary<long, (long Stored, (string ItemId, long Version)? Bubble)> _entries = new();
    private string? _scope;
    private long _epoch;

    internal void Clear()
    {
        lock (_gate) { _entries.Clear(); _scope = null; _epoch++; }
    }

    /// Fills <paramref name="found"/> with fresh answers and returns the ids
    /// still to ask, plus the epoch a later <see cref="Store"/> must match.
    internal (long Epoch, List<long> Missing) Read(string scope, IEnumerable<long> ids,
        Dictionary<long, (string ItemId, long Version)?> found)
    {
        lock (_gate)
        {
            if (_scope != scope) { _entries.Clear(); _scope = scope; _epoch++; }
            var missing = new List<long>();
            foreach (var id in ids)
            {
                if (_entries.TryGetValue(id, out var entry))
                {
                    if (_time.GetElapsedTime(entry.Stored) < Lifetime) { found[id] = entry.Bubble; continue; }
                    _entries.Remove(id);
                }
                missing.Add(id);
            }
            return (_epoch, missing);
        }
    }

    internal void Store(string scope, long epoch, IEnumerable<long> asked,
        IReadOnlyDictionary<long, (string ItemId, long Version)> answered)
    {
        lock (_gate)
        {
            // An answer that finished after a clear or an account change is never kept.
            if (_epoch != epoch || _scope != scope) return;
            var now = _time.GetTimestamp();
            foreach (var id in asked)
            {
                if (_entries.Count >= MaxEntries && !_entries.ContainsKey(id)) _entries.Clear();
                _entries[id] = (now, answered.TryGetValue(id, out var bubble) ? bubble : null);
            }
        }
    }
}
