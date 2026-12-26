using System.Text.Json.Serialization;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

public sealed record CrashObservation(int SchemaVersion, string HandleHash, string Evidence)
{
    [JsonIgnore]
    public bool IsValid => SchemaVersion == 1 && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') && Evidence == "player-pilot";

    internal static void ValidateReceipt(AchievementReceipt receipt)
    {
        receipt.Snapshot.Validate();
        if (!receipt.EarnedAt.ContainsKey(JourneyAchievementPolicy.FatalCollisionId))
            throw new InvalidDataException("Missing collision acknowledgement.");
    }
}

internal sealed record CrashEvidence(BridgeAccountContext Owner, long Generation, CrashObservation Observation);
