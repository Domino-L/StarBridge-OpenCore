using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

/// <summary>A harvested item by its lower-case game class, listed on a card or not.</summary>
internal sealed record CollectionItemEvidence(BridgeAccountContext Owner, long Generation, string HandleHash, string Item);

/// <summary>Every listed item this account has held so far. The server keeps the union and decides the awards.</summary>
public sealed record CollectionItemsObservation(int SchemaVersion, string HandleHash, string Evidence, string[] Classes)
{
    internal const string Collected = "collected-items";
    internal bool IsValid => SchemaVersion == 1 && Evidence == Collected && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') &&
        Classes is { Length: > 0 } && Classes.Length <= CollectionItemPolicy.Classes.Count &&
        Classes.All(CollectionItemPolicy.Classes.Contains) && Classes.Distinct().Count() == Classes.Length;
}

public sealed record CollectionItemsReceipt(int SchemaVersion, Dictionary<string, DateTimeOffset> EarnedAt,
    string[] NewlyEarned, Dictionary<string, int> Progress)
{
    // The slots are the server's. The pickup set is ours, so the snapshot carries awards only.
    internal AchievementSnapshot Snapshot => new(1, EarnedAt);

    internal void Validate(CollectionItemsObservation sent)
    {
        if (SchemaVersion != 1 || EarnedAt is null || NewlyEarned is null || Progress is null)
            throw new InvalidDataException("Invalid collection receipt.");
        Snapshot.Validate();
        if (!EarnedAt.Keys.All(CollectionItemPolicy.IsAward) || !NewlyEarned.All(EarnedAt.ContainsKey) ||
            NewlyEarned.Distinct().Count() != NewlyEarned.Length ||
            Progress.Any(p => !CollectionItemPolicy.Cards.TryGetValue(p.Key, out var slots) || p.Value < 1 || p.Value > slots.Count))
            throw new InvalidDataException("Inconsistent collection receipt.");
        // The server must have kept at least what was sent, and awarded each card it reports as full.
        foreach (var (card, slots) in CollectionItemPolicy.Cards)
        {
            var kept = Progress.GetValueOrDefault(card);
            if (kept < CollectionItemPolicy.Filled(card, sent.Classes) || kept == slots.Count && !EarnedAt.ContainsKey(card))
                throw new InvalidDataException("Missing collection acknowledgement.");
        }
    }
}
