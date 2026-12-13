using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    private readonly Action<BridgeAccountContext, Action<LocalHangarSnapshot?>>? _withInventory;

    private void WithInventory(Entry entry, Action<LocalHangarSnapshot?> commit)
    {
        if (_withInventory is null) commit(entry.LastInventory);
        else _withInventory(entry.Owner, commit);
    }

    internal void Gameplay(BridgeAccountContext owner, IReadOnlyList<GameplayRecordChange> changes,
        LocalHangarSnapshot? hangar, Func<bool> current, bool ended)
    {
        if (changes.Count == 0 && !ended) return;
        Observe(owner, entry =>
        {
            entry.LastInventory = hangar;
            Ignore(() => WithInventory(entry, latest =>
                AddGameplay(entry, changes, latest, _time.LocalTimeZone, "live", entry.EnabledAt)));
            if (ended) Save(entry);
        }, current);
    }

    private void AddGameplay(Entry entry, IEnumerable<GameplayRecordChange> changes, LocalHangarSnapshot? hangar,
        TimeZoneInfo zone, string source, DateTimeOffset? after = null, CancellationToken token = default)
    {
        var records = LoadGameplay(entry);
        var oldest = records.ReceiptBoundary(Today);
        foreach (var change in changes)
        {
            token.ThrowIfCancellationRequested();
            if (after is { } enabled && (change.Since ?? change.At) < enabled) continue;
            if (records.Apply(entry.Store, change, hangar, zone, source, deferAssignment: true, oldest: oldest))
            {
                entry.GameplayDirty = true;
                Changed(entry);
            }
        }
    }

    private void SaveGameplay(Entry entry, LocalHangarSnapshot? lockedInventory = null)
    {
        if (entry.Gameplay is not { } records) return;
        void Commit(LocalHangarSnapshot? inventory)
        {
            if (entry.Import?.Running != true) entry.GameplayDirty |= records.IssueLabels();
            var automatic = records.ReconcileAssignments(inventory);
            if (!entry.GameplayDirty && automatic.Count == 0) return;
            try
            {
                records.TrimGameplay(Today);
                entry.Store.WriteShips(records);
            }
            catch
            {
                foreach (var reference in automatic) records.Assignments.Remove(reference);
                throw;
            }
            entry.GameplayDirty = false;
            entry.ProjectionsPending = true;
        }
        if (lockedInventory is not null) Commit(lockedInventory);
        else WithInventory(entry, Commit);
        if (entry.ProjectionsPending)
        {
            entry.Store.RepairGameplayProjections(records);
            entry.ProjectionsPending = false;
        }
    }

    private static LocalShipRecords LoadGameplay(Entry entry)
    {
        if (entry.Gameplay is not null) return entry.Gameplay;
        var records = entry.Store.ReadShips();
        entry.ProjectionsPending = entry.Store.HasShips;
        entry.GameplayDirty |= records.NormalizeStoredPlaces();
        return entry.Gameplay = records;
    }

    private void RefreshGameplay(Entry entry, LocalHangarSnapshot? lockedInventory = null)
    {
        if (!Begin(entry)) return;
        LoadGameplay(entry);
        SaveGameplay(entry, lockedInventory);
    }

    private static int? Nonzero(int count) => count == 0 ? null : count;
}
