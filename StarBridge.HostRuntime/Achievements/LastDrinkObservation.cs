using System.Text.Json.Serialization;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

public sealed record LastDrinkObservation(int SchemaVersion, string HandleHash, string Evidence)
{
    [JsonIgnore]
    public bool IsValid => SchemaVersion == 1 && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') && Evidence == "drink-then-liftoff";

    internal static void ValidateReceipt(AchievementReceipt receipt)
    {
        receipt.Snapshot.Validate();
        if (!receipt.EarnedAt.ContainsKey(JourneyAchievementPolicy.LastDrinkId))
            throw new InvalidDataException("Missing last drink acknowledgement.");
    }
}

internal sealed record LastDrinkEvidence(BridgeAccountContext Owner, long Generation, LastDrinkObservation Observation);
