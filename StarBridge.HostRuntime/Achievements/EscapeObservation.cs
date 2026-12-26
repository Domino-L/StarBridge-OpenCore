using System.Text.Json.Serialization;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

public sealed record EscapeObservation(int SchemaVersion, string HandleHash, string Evidence)
{
    [JsonIgnore]
    public bool IsValid => SchemaVersion == 1 && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') && Evidence == "medbed-t1x3";

    internal static void ValidateReceipt(AchievementReceipt receipt)
    {
        receipt.Snapshot.Validate();
        if (!receipt.EarnedAt.ContainsKey(JourneyAchievementPolicy.NarrowEscapeId))
            throw new InvalidDataException("Missing escape acknowledgement.");
    }
}

internal sealed record EscapeEvidence(BridgeAccountContext Owner, long Generation, EscapeObservation Observation);
