using System.Text.Json.Serialization;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed record CollectionEvidence(BridgeAccountContext Owner, long Generation, string HandleHash, string? Gun);

public sealed record CollectionObservation(int SchemaVersion, string HandleHash, string Evidence,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? Classes = null)
{
    internal const string Pearl = "right-hand-pearl", Guns = "right-hand-guns";
    internal string Endpoint => Evidence == Pearl ? "collection-pearl" : "collection-guns";
    internal string Id => Evidence == Pearl ? CollectionAchievementPolicy.PearlId : CollectionAchievementPolicy.GunsId;
    internal bool IsValid => SchemaVersion == 1 && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') &&
        (Evidence == Pearl && Classes is null || Evidence == Guns &&
            Classes is { Length: > 0 and <= CollectionAchievementPolicy.Target } &&
            Classes.All(CollectionAchievementPolicy.Guns.Contains) && Classes.Distinct().Count() == Classes.Length);

    internal void ValidateReceipt(AchievementReceipt receipt)
    {
        receipt.Snapshot.Validate();
        var earned = receipt.EarnedAt.ContainsKey(Id);
        if (earned && Classes is not null && receipt.Progress?.TryGetValue(Id, out var total) == true &&
            total != CollectionAchievementPolicy.Target)
            throw new InvalidDataException("Inconsistent collection award.");
        if (!earned && (Classes is null || receipt.NewlyEarned ||
            receipt.Progress?.GetValueOrDefault(Id) is not int count ||
            count < Classes.Length || count >= CollectionAchievementPolicy.Target))
            throw new InvalidDataException("Missing collection acknowledgement.");
    }
}
