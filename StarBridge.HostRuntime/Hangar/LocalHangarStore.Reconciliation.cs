using StarBridge.Core.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>Display-only local IDs; opaque pledge identifiers never leave Host.</summary>
public sealed record LocalHangarRemovalGroup(string GroupId, int RequiredCount, IReadOnlyList<string> ShipIds);

public sealed partial class LocalHangarStore
{
    public IReadOnlyList<LocalHangarRemovalGroup> PreviewRemovals(BridgeAccountContext owner, long expectedRevision,
        IReadOnlyList<CollectedHangarShip> observations, bool partial) =>
        PreviewRemovals(owner, expectedRevision, observations, partial, out _);

    internal IReadOnlyList<LocalHangarRemovalGroup> PreviewRemovals(BridgeAccountContext owner, long expectedRevision,
        IReadOnlyList<CollectedHangarShip> observations, bool partial, out bool movesToFormer)
    {
        var current = Read(owner);
        if (expectedRevision != current.Revision)
            throw new LocalHangarStoreException("hangar.revision_conflict", "Read the current inventory before reviewing removals.");
        return RemovalGroups(current, observations, partial, out movesToFormer);
    }

    private static IReadOnlyList<LocalHangarRemovalGroup> RemovalGroups(LocalHangarSnapshot current,
        IReadOnlyList<CollectedHangarShip> observations, bool partial, out bool movesToFormer)
    {
        movesToFormer = false;
        if (partial) return [];
        var counts = observations.GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner)).ToDictionary(g => g.Key, g => g.Count());
        var reductions = current.Ships.GroupBy(s => MatchKey(s.PledgeKey, s.Title, s.Liner))
            .Where(g => counts.GetValueOrDefault(g.Key) < g.Count()).ToArray();
        movesToFormer = reductions.Length != 0;
        return reductions
            // If none remain, there is no choice: the whole group left. Single
            // instances also have an unambiguous transition, as before.
            .Where(g => counts.GetValueOrDefault(g.Key) > 0)
            .Select(g => new LocalHangarRemovalGroup(g.First().Id, g.Count() - counts[g.Key],
                Array.AsReadOnly(g.Select(s => s.Id).ToArray()))).ToArray();
    }
}
