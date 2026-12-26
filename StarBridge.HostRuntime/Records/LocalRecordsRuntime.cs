using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime : IDisposable
{
    private readonly string _root;
    private readonly TimeProvider _time;
    private readonly DateTimeOffset _startedAt;
    private readonly bool _upgrade;
    private readonly object _gate;
    private readonly Func<BridgeAccountContext, bool>? _isCurrentOwner;
    private readonly Func<(BridgeAccountContext? Context, long Generation)>? _overlayOwner;
    private ITimer? _timer;
    private bool _active;
    private bool _retired;
    private SetupChoice? _setupChoice;

    private sealed record SetupChoice(BridgeAccountContext Owner, Func<bool> Current, bool Enabled, string? OperationId)
    {
        internal bool Accepted { get; set; }
    }
    private readonly Dictionary<BridgeAccountContext, Entry> _entries = [];
    private bool _disposed;
    // Test seam for a filesystem fault in the choice-write window, under the writer lease.
    // Only Debug builds invoke it; a Release (shipped) build ignores any value, so production cannot trigger it.
    internal Action? ChoiceWriteProbe { get; set; }

    private sealed class Entry(BridgeAccountContext owner, LocalRecordsStore store, RecordsSnapshot data)
    {
        internal BridgeAccountContext Owner { get; } = owner;
        internal LocalHangarSnapshot? LastInventory { get; set; }
        internal LocalRecordsStore Store { get; } = store;
        internal RecordsSnapshot Data { get; set; } = data;
        internal LocalShipRecords? Gameplay { get; set; }
        internal bool GameplayDirty { get; set; }
        internal bool ProjectionsPending { get; set; }
        internal bool Dirty { get; set; }
        internal bool Writable { get; set; }
        internal bool ChoicePersisted { get; set; }
        internal DateTimeOffset? FirstLive { get; set; }
        internal DateTimeOffset? EnabledAt { get; set; }
        internal RoomSession? Room { get; set; }
        internal Dictionary<string, PendingRoom> PendingRooms { get; } = new(StringComparer.Ordinal);
        internal long OverlayEpoch { get; set; }
        internal Dictionary<DateOnly, long> OverlayRemainder { get; } = [];
        internal ImportJob? Import { get; set; }
        internal HashSet<string> PendingTrades { get; } = new(StringComparer.Ordinal);
    }

    private sealed record RoomSession(long Generation, string? Room, DateTimeOffset At);
    private sealed record PendingRoom(long Generation, string? Organization);
    private sealed class ImportJob
    {
        internal readonly CancellationTokenSource Stop = new();
        internal int Done;
        internal int Total;
        internal int DetailedFilesSkipped;
        internal bool Running = true;
        internal string? Refused;
    }

    internal LocalRecordsRuntime(string root, TimeProvider time, bool upgrade, bool active = true,
        object? commitGate = null, Func<BridgeAccountContext, bool>? isCurrentOwner = null,
        Func<(BridgeAccountContext? Context, long Generation)>? overlayOwner = null,
        Action<BridgeAccountContext, Action<LocalHangarSnapshot?>>? withInventory = null)
    {
        _root = root;
        _time = time;
        _startedAt = time.GetUtcNow();
        _upgrade = upgrade;
        _active = active;
        _gate = commitGate ?? new();
        _isCurrentOwner = isCurrentOwner;
        _overlayOwner = overlayOwner;
        _withInventory = withInventory;
    }

    internal void Activate()
    {
        lock (_gate)
        {
            if (_retired) return;
            _active = true;
            Ignore(ApplySetupChoice);
        }
    }

    internal Action<bool>? StageSetupChoice(BridgeAccountContext owner, Func<bool> current, bool enabled,
        bool installed = false, string? operationId = null)
    {
        lock (_gate)
        {
            if (_retired || !current()) return null;
            var setup = new SetupChoice(owner, current, enabled, operationId);
            _setupChoice = setup;
            return accepted =>
            {
                lock (_gate)
                {
                    if (!ReferenceEquals(_setupChoice, setup))
                    {
                        if (accepted) throw new InvalidOperationException();
                        return;
                    }
                    if (!accepted || installed) _setupChoice = null;
                    if (!accepted) return;
                    if (installed)
                        Settings(setup.Owner, false, setup.Enabled, current: setup.Current, firstUse: true,
                            onboardingOperationId: setup.OperationId);
                    else
                    {
                        setup.Accepted = true;
                        ApplySetupChoice();
                    }
                }
            };
        }
    }

    private void ApplySetupChoice()
    {
        if (!_active || _setupChoice is not { Accepted: true } setup) return;
        Settings(setup.Owner, false, setup.Enabled, current: setup.Current, firstUse: true,
            onboardingOperationId: setup.OperationId);
        _setupChoice = null;
    }

    private bool CanUse(BridgeAccountContext owner, Func<bool>? current = null, bool firstUse = false) =>
        !_disposed && !_retired && (_active || firstUse) &&
        _isCurrentOwner?.Invoke(owner) != false && current?.Invoke() != false;

    private void EnsureTimer()
    {
        var interval = TimeSpan.FromMinutes(5);
        _timer ??= _time.CreateTimer(_ => Ignore(Flush), null, interval, interval);
    }

    private DateOnly Today => Date(_time.GetUtcNow(), _time.LocalTimeZone);
    internal static DateOnly Date(DateTimeOffset instant, TimeZoneInfo zone) =>
        DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(instant, zone).DateTime);

    private Entry Get(BridgeAccountContext owner, bool firstUse = false)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (_entries.TryGetValue(owner, out var existing))
        {
            if (existing.Data is { OnboardingOperationId: not null, ChoiceConfirmed: false })
                existing.Store.RefreshOnboardingChoice(existing.Data);
            return existing;
        }
        var store = new LocalRecordsStore(_root, owner);
        var data = store.ReadForInstalledAccount(persistInheritance: !firstUse);
        if (!_upgrade && data.ChoiceConfirmed) data.NoticeShown = true;
        return _entries[owner] = new(owner, store, data);
    }

    private bool Begin(Entry entry, bool settings = false, bool allowChoiceRepair = false, bool firstUse = false)
    {
        if (entry.Data.ReadOnly || !settings && (!entry.Data.Enabled || entry.Data.DetailsUnavailable)) return false;
        if (!entry.Writable)
        {
            entry.Store.Acquire();
            entry.Data = entry.Store.ReadForInstalledAccount(persistInheritance: !firstUse);
            entry.Gameplay = null;
            entry.Writable = true;
            if (!_upgrade && entry.Data.ChoiceConfirmed) entry.Data.NoticeShown = true;
        }
        if (entry.Data.ReadOnly || !(entry.Data.Enabled || settings && (entry.Data.ChoiceConfirmed || allowChoiceRepair)))
            return false;
        if (!settings)
        {
            if (entry.Data.DetailsUnavailable) return false;
            if (!entry.ChoicePersisted)
            {
                entry.Store.EnsureChoice(entry.Data);
                entry.ChoicePersisted = true;
            }
            EnsureTimer();
        }
        return true;
    }

    internal object Settings(BridgeAccountContext owner, bool consent, bool? enabled = null, bool shown = false,
        Func<bool>? current = null, bool firstUse = false, string? onboardingOperationId = null)
    {
        lock (_gate)
        {
            bool Current() => CanUse(owner, current, firstUse);
            if (!Current())
            {
                if (firstUse) throw new InvalidOperationException();
                return new { state = "unavailable" };
            }
            var entry = Get(owner, firstUse);
            var writable = (enabled.HasValue || shown) &&
                Begin(entry, settings: true, allowChoiceRepair: enabled.HasValue, firstUse: firstUse);
            var currentOwner = writable && Current();
            if (firstUse && !currentOwner) throw new InvalidOperationException();
            if (currentOwner)
            {
                var data = entry.Data;
                if (!firstUse || data.Choice is "defaultOn" or "unknown" ||
                    data.InheritedSetupChoice || data.SetupChoiceUnconfirmed)
                {
                    var previous = (data.Choice, data.NoticeShown, data.RecordingSince, data.ChoiceConfirmed,
                        data.SetupChoiceUnconfirmed, data.InheritedSetupChoice, data.OnboardingOperationId);
                    var overlayBoundary = enabled.HasValue && data.Enabled != enabled.Value && _overlayOwner?.Invoke().Context == owner;
                    if (overlayBoundary) CloseOverlaySegment();
                    // Commit accepted data while the old choice is still in effect.
                    if (enabled == false) Ignore(() => Save(entry));
                    if (enabled is { } selected)
                    {
                        data.Choice = selected ? "on" : "off";
                        data.OnboardingOperationId = onboardingOperationId;
                        data.ChoiceConfirmed = onboardingOperationId is null;
                        data.SetupChoiceUnconfirmed = onboardingOperationId is not null;
                        data.InheritedSetupChoice = false;
                        if (selected) data.RecordingSince ??= Today;
                    }
                    if (shown || firstUse) data.NoticeShown = true;
                    try
                    {
#if DEBUG
                        ChoiceWriteProbe?.Invoke();
#endif
                        entry.Store.WriteChoice(data);
                        entry.ChoicePersisted = true;
                    }
                    catch
                    {
                        (data.Choice, data.NoticeShown, data.RecordingSince, data.ChoiceConfirmed,
                            data.SetupChoiceUnconfirmed, data.InheritedSetupChoice, data.OnboardingOperationId) = previous;
                        entry.Writable = false;
                        if (overlayBoundary) StartOverlaySegment();
                        throw;
                    }
                    if (enabled == true && previous.Choice is "off" or "unknown") entry.EnabledAt = _time.GetUtcNow();
                    if (enabled == false)
                    {
                        if (entry.Import is { Running: true } import) import.Stop.Cancel();
                        entry.Room = null;
                        entry.PendingRooms.Clear();
                        entry.PendingTrades.Clear();
                        entry.OverlayEpoch++;
                        entry.OverlayRemainder.Clear();
                    }
                    if (overlayBoundary) StartOverlaySegment();
                }
            }
            var value = entry.Data;
            if (value.SetupChoiceUnconfirmed)
                return new { state = "confirmationRequired", enabled = false, choice = "unknown",
                    noticePending = false, gameplayConsent = consent };
            if (!value.ChoiceConfirmed) return new { state = "unavailable", enabled = false };
            return new { enabled = value.Enabled, choice = value.Choice, noticePending = !value.NoticeShown,
                gameplayConsent = consent, recordingSince = value.RecordingSince };
        }
    }

    private void Observe(BridgeAccountContext owner, Action<Entry> action, Func<bool>? current = null) => Ignore(() =>
    {
        lock (_gate)
        {
            if (!CanUse(owner, current)) return;
            var entry = Get(owner);
            if (Begin(entry) && CanUse(owner, current)) action(entry);
        }
    });

    private void Changed(Entry entry)
    {
        entry.Dirty = true;
        entry.Data.RecordingSince ??= Today;
    }

    private static void Add(RecordsSnapshot data, DateOnly date, string key, long count)
    {
        var day = data.Days.Find(row => row.Date == date);
        if (day is null) data.Days.Add(day = new(date, new(StringComparer.Ordinal)));
        day.Counts[key] = day.Counts.GetValueOrDefault(key) + count;
    }

    internal void Sample(BridgeAccountContext owner, DateTimeOffset start, DateTimeOffset end, long seconds, bool ended, Func<bool>? current = null) =>
        Observe(owner, entry =>
        {
            if (seconds > 0 && !(entry.EnabledAt is { } enabledAt && start < enabledAt))
            {
                var zone = _time.LocalTimeZone;
                entry.FirstLive ??= start;
                entry.Data.FirstLiveDay ??= Date(start, zone);
                foreach (var part in Split(start, end, seconds, zone)) Add(entry.Data, part.Date, "playtime", part.Seconds);
                Changed(entry);
            }
            if (ended) Save(entry);
        }, current);

    // Cumulative rounding allocates the same whole seconds as the source interval.
    internal static IEnumerable<(DateOnly Date, long Seconds)> Split(DateTimeOffset start, DateTimeOffset end,
        long seconds, TimeZoneInfo zone)
    {
        if (start >= end || seconds <= 0) yield break;
        var total = (end - start).Ticks;
        long used = 0;
        var cursor = start;
        while (cursor < end)
        {
            var date = Date(cursor, zone);
            var midnight = date.AddDays(1).ToDateTime(TimeOnly.MinValue);
            while (zone.IsInvalidTime(midnight)) midnight = midnight.AddMinutes(1);
            var offset = zone.IsAmbiguousTime(midnight) ? zone.GetAmbiguousTimeOffsets(midnight).Max() : zone.GetUtcOffset(midnight);
            var next = new DateTimeOffset(midnight, offset);
            if (next <= cursor || next > end) next = end;
            var allocated = (long)Math.Round((next - start).Ticks / (double)total * seconds, MidpointRounding.AwayFromZero);
            if (allocated > used) yield return (date, allocated - used);
            used = allocated;
            cursor = next;
        }
    }

    internal void Count(BridgeAccountContext owner, string key, string? organization = null, string? receipt = null, Func<bool>? current = null) =>
        Observe(owner, entry =>
        {
            var date = Today;
            if (receipt is not null)
            {
                var digest = entry.Store.Digest(key is "tradesBuy" or "tradesSell" ? "trade" : key, receipt);
                if (entry.Data.Receipts.Any(row => row.Digest == digest)) return;
                entry.Data.Receipts.Add(new(date, digest));
            }
            Add(entry.Data, date, key, 1);
            if (organization is not null) Add(entry.Data, date, key + ":" + organization, 1);
            Changed(entry);
        }, current);

    internal void ObserveTrade(BridgeAccountContext owner, string id, string role, bool complete, bool pending,
        DateTimeOffset? completedAt, Func<bool>? current = null) => Observe(owner, entry =>
    {
        var digest = entry.Store.Digest("trade", id);
        if (pending)
        {
            if (entry.PendingTrades.Count >= 20_000) entry.PendingTrades.Clear();
            entry.PendingTrades.Add(digest);
            return;
        }
        var transition = entry.PendingTrades.Remove(digest);
        if (!complete || !transition && !(completedAt >= (entry.EnabledAt ?? _startedAt)) ||
            entry.Data.Receipts.Any(row => row.Digest == digest)) return;
        var date = Today;
        entry.Data.Receipts.Add(new(date, digest));
        Add(entry.Data, date, role == "buyer" ? "tradesBuy" : "tradesSell", 1);
        Changed(entry);
    }, current);

    internal void Room(BridgeAccountContext owner, long generation, string? room, string? organization,
        string? action = null, bool end = false, bool heartbeat = false, Func<bool>? current = null) => Observe(owner, entry =>
    {
        if (action == "pending")
        {
            if (room is not null) entry.PendingRooms[room] = new(generation, organization);
            return;
        }

        var now = _time.GetUtcNow();
        var previous = entry.Room;
        var same = previous?.Generation == generation && room is not null &&
            (previous.Room is null || previous.Room == room);
        if (!end && action is null && room is not null && entry.PendingRooms.TryGetValue(room, out var pending) &&
            pending.Generation == generation)
        {
            action = "roomsJoined";
            organization = pending.Organization;
        }
        if (action is not null || end) entry.PendingRooms.Clear();
        var advanced = previous?.Generation == generation && (!same || action is not null || end || heartbeat) &&
            AddRoomTime(entry, previous.At, now);
        if (action is not null && !same)
        {
            Add(entry.Data, Today, action, 1);
            if (organization is not null) Add(entry.Data, Today, action + ":" + organization, 1);
            Changed(entry);
        }
        if (!same || action is not null || end || heartbeat)
            entry.Room = !end && (same || action is not null) ? new(generation, room, now) : null;

        // A confirmed renewal is a durable crash checkpoint. Directory
        // observations and duplicate commands use the ordinary flush cadence.
        if (heartbeat && room is not null && advanced) entry.Store.WriteRoomCheckpoint(entry.Data);
    }, current);

    private bool AddRoomTime(Entry entry, DateTimeOffset start, DateTimeOffset end)
    {
        var changed = false;
        foreach (var part in Split(start, end, (long)(end - start).TotalSeconds, _time.LocalTimeZone))
        {
            Add(entry.Data, part.Date, "roomSecondsEstimate", part.Seconds);
            changed = true;
        }
        if (changed) Changed(entry);
        return changed;
    }

    internal void OwnerChanged(BridgeAccountContext? owner, long generation)
    {
        lock (_gate)
        {
            CloseOverlaySegment();
            if (_setupChoice is { } setup && (setup.Owner != owner || !setup.Current())) _setupChoice = null;
            foreach (var (account, entry) in _entries.ToArray())
            {
                if (account == owner) continue;
                RetireEntry(entry, save: true);
                _entries.Remove(account);
            }
        }
    }

    internal void Stop()
    {
        lock (_gate)
        {
            _overlaySegment = null;
            _overlayOpen = false;
            _active = false;
            _retired = true;
            _setupChoice = null;
            _timer?.Dispose();
            _timer = null;
            foreach (var entry in _entries.Values) RetireEntry(entry, save: true);
            _entries.Clear();
        }
    }

    private void RetireEntry(Entry entry, bool save)
    {
        if (entry.Import is { Running: true } import) import.Stop.Cancel();
        entry.OverlayEpoch++;
        if (save) Ignore(() =>
        {
            if (entry.Room is { } room) AddRoomTime(entry, room.At, _time.GetUtcNow());
            Save(entry);
        });
        entry.Store.Dispose();
    }

    internal void Organizations(BridgeAccountContext owner, IEnumerable<string> ids, Func<bool>? currentOwner = null) => Observe(owner, entry =>
    {
        var current = ids.Where(ValidId).Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray();
        var before = entry.Data.Organizations;
        if (before is not null && before.SequenceEqual(current)) return;
        var date = Today;
        foreach (var id in current.Except(before ?? [], StringComparer.Ordinal))
            entry.Data.OrganizationHistory.Add(new(date, id, before is null ? "existing" : "joined"));
        foreach (var id in (before ?? []).Except(current, StringComparer.Ordinal))
            entry.Data.OrganizationHistory.Add(new(date, id, "left"));
        entry.Data.Organizations = current;
        Changed(entry);
    }, currentOwner);

    internal void Achievements(BridgeAccountContext owner, IEnumerable<EarnedRecord> earned, Func<bool>? current = null) => Observe(owner, entry =>
    {
        var seen = entry.Data.Achievements.Select((row, index) => (row, index))
            .ToDictionary(pair => (pair.row.Source, pair.row.Achievement), pair => pair.index);
        foreach (var row in earned)
        {
            if (!ValidId(row.Achievement)) continue;
            if (seen.TryGetValue((row.Source, row.Achievement), out var index))
            {
                // A date is only ever moved earlier: a late grant must not hide the day the contract was done.
                if (row.Date is not { } date || entry.Data.Achievements[index].Date is { } kept && kept <= date) continue;
                entry.Data.Achievements[index] = row;
            }
            else
            {
                seen.Add((row.Source, row.Achievement), entry.Data.Achievements.Count);
                entry.Data.Achievements.Add(row);
            }
            Changed(entry);
        }
    }, current);

    internal static bool ValidId(string value) => value.Length is > 0 and <= 128 &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.' or ':');

    internal void Flush()
    {
        lock (_gate)
            foreach (var (owner, entry) in _entries)
                if (CanUse(owner)) Ignore(() => Save(entry));
    }

    private void Save(Entry entry)
    {
        if (!entry.Writable || !entry.Data.Enabled || entry.Data.ReadOnly || entry.Data.DetailsUnavailable) return;
        try
        {
            if (!entry.Dirty) return;
            entry.Data.Trim(Today);
            entry.Store.Write(entry.Data);
            entry.Dirty = false;
        }
        finally { Ignore(() => SaveGameplay(entry)); }
    }

    internal static void Ignore(Action action)
    {
        try { action(); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException or
            InvalidOperationException or ArgumentException or System.Text.Json.JsonException or OperationCanceledException) { }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed) return;
            Stop();
            _disposed = true;
        }
    }
}
