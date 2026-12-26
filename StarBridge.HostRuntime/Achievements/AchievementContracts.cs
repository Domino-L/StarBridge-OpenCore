using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

public sealed record FirstEntryObservation(int SchemaVersion, string HandleHash, string Channel, string ServerState = "connected")
{
    public static string HashHandle(string handle) => Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes(handle.Trim().ToLowerInvariant()))).ToLowerInvariant();
    [JsonIgnore]
    public bool IsValid => SchemaVersion == 1 && HandleHash is { Length: 64 } &&
        HandleHash.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f') &&
        StarBridge.Core.Achievements.FirstEntryAchievementPolicy.CanUnlock(true, true, Channel, ServerState);
}
internal sealed record FirstEntryEvidence(BridgeAccountContext Owner, long Generation, FirstEntryObservation Observation);
public sealed record AchievementSnapshot(int SchemaVersion, Dictionary<string, DateTimeOffset> EarnedAt,
    Dictionary<string, int>? Progress = null)
{
    // Run counts (veteran x/5) arrive in their own field: 0.7.3.x rejects any progress key it does not know.
    // Never written when empty: 0.7.3.x local stores reject unknown members on rollback.
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public Dictionary<string, int>? ContractProgress { get; init; }
    // Online only. OfflineAccountStore copies the legacy fields and omits this null member.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? CompletedContracts { get; init; }
    internal AchievementSnapshot WithContractProgress() =>
        ContractProgress is not { Count: > 0 } ? this :
            this with { Progress = MergeProgress(Progress, ContractProgress), ContractProgress = null };
    internal static Dictionary<string, int>? MergeProgress(Dictionary<string, int>? progress, Dictionary<string, int>? counts)
    {
        if (counts is not { Count: > 0 }) return progress;
        var merged = new Dictionary<string, int>(progress ?? []);
        foreach (var (key, value) in counts) merged[key] = value;
        return merged;
    }
    internal AchievementSnapshot MergeConfirmed(AchievementSnapshot next, bool completeRead = false)
    {
        var earned = new Dictionary<string, DateTimeOffset>(next.EarnedAt);
        foreach (var entry in EarnedAt) earned[entry.Key] = entry.Value;
        Dictionary<string, int>? progress = Progress is null && next.Progress is null ? null : new(Progress ?? []);
        if (next.Progress is not null)
            foreach (var entry in next.Progress)
                progress![entry.Key] = Math.Max(progress.GetValueOrDefault(entry.Key), entry.Value);
        // A complete read can return to unknown. Within this refresh a partial or replayed
        // receipt must not erase a count already confirmed by the server.
        var merged = new AchievementSnapshot(1, earned, progress)
        {
            CompletedContracts = completeRead || CompletedContracts is null ? next.CompletedContracts
                : Math.Max(CompletedContracts.Value, next.CompletedContracts ?? 0)
        };
        merged.Validate();
        return merged;
    }

    public void Validate()
    {
        if (SchemaVersion != 1 || CompletedContracts < 0 || EarnedAt is null || EarnedAt.Count > 256 || EarnedAt.Any(p =>
            p.Key.Length is < 1 or > 64 || p.Key.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '-')) ||
            p.Value <= DateTimeOffset.UnixEpoch || p.Value > DateTimeOffset.UtcNow.AddMinutes(5)))
            throw new InvalidDataException("Invalid achievement response.");
        if (Progress is not null && (Progress.Count > 8 || Progress.Any(p =>
            (!Core.Achievements.HangarAchievementPolicy.Ids.Contains(p.Key) && p.Key != Core.Achievements.JourneyAchievementPolicy.StantonId &&
                p.Key != Core.Achievements.CollectionAchievementPolicy.GunsId &&
                !Core.Achievements.ContractAchievementPolicy.HasProgress(p.Key)) ||
            p.Value is < 0 or > 10000 || p.Key == Core.Achievements.JourneyAchievementPolicy.StantonId && p.Value > 4 ||
            p.Key == Core.Achievements.CollectionAchievementPolicy.GunsId && p.Value > Core.Achievements.CollectionAchievementPolicy.Target ||
            p.Key == "hangar-paths" && p.Value > 6))) throw new InvalidDataException("Invalid achievement progress.");
        foreach (var id in Core.Achievements.HangarAchievementPolicy.Ids)
        {
            var gap = false;
            for (var rank = 1; rank <= 5; rank++)
            {
                if (!EarnedAt.ContainsKey($"{id}-{rank}")) { gap = true; continue; }
                if (gap || Progress is not null && Progress.TryGetValue(id, out var peak) &&
                    peak < Core.Achievements.HangarAchievementPolicy.Thresholds(id)[rank - 1])
                    throw new InvalidDataException("Inconsistent achievement ranks.");
            }
        }
    }
}
public sealed record AchievementReceipt(int SchemaVersion, Dictionary<string, DateTimeOffset> EarnedAt, bool NewlyEarned,
    Dictionary<string, int>? Progress = null)
{
    public int? CompletedContracts { get; init; }
    [JsonIgnore]
    public AchievementSnapshot Snapshot => new(SchemaVersion, EarnedAt, Progress) { CompletedContracts = CompletedContracts };
}
public sealed record HangarAchievementReceipt(int SchemaVersion, Dictionary<string, DateTimeOffset> EarnedAt,
    Dictionary<string, int> Progress, string[] NewlyEarned)
{
    public int? CompletedContracts { get; init; }
    public AchievementSnapshot Snapshot => new(SchemaVersion, EarnedAt, Progress) { CompletedContracts = CompletedContracts };
    public void Validate()
    {
        Snapshot.Validate();
        if (NewlyEarned is null || NewlyEarned.Length > 15 || NewlyEarned.Distinct().Count() != NewlyEarned.Length ||
            NewlyEarned.Any(id => !EarnedAt.ContainsKey(id) || !Core.Achievements.HangarAchievementPolicy.Ids.Any(series =>
                Enumerable.Range(1, 5).Any(rank => id == $"{series}-{rank}")))) throw new InvalidDataException();
    }
}
internal interface IAchievementRemote
{
    Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg);
    Task<TsgSwiftLeaderboard> ReadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
    Task<LeaderboardConsent> ReadLeaderboardConsentAsync(BridgeAccountContext owner, long generation, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
    Task<LeaderboardConsent> WriteLeaderboardConsentAsync(BridgeAccountContext owner, long generation, bool optIn, CancellationToken token, SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
    Task<AchievementRarity?> ReadRarityAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
        Task.FromResult<AchievementRarity?>(null);
    Task<ContractAchievementReceipt> ObserveContractAsync(BridgeAccountContext owner, long generation,
        ContractObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation, CancellationToken token);
    Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation, FirstEntryObservation observation, CancellationToken token);
    Task<AchievementReceipt> ObserveCrashAsync(BridgeAccountContext owner, long generation,
        CrashObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<AchievementReceipt> ObserveCollectionAsync(BridgeAccountContext owner, long generation,
        CollectionObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<AchievementReceipt> ObserveEscapeAsync(BridgeAccountContext owner, long generation,
        EscapeObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<AchievementReceipt> ObserveFirstDeathAsync(BridgeAccountContext owner, long generation,
        FirstDeathObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<AchievementReceipt> ObserveLastDrinkAsync(BridgeAccountContext owner, long generation,
        LastDrinkObservation observation, CancellationToken token, Func<bool>? allowed = null) => throw new NotSupportedException();
    Task<CollectionItemsReceipt> ObserveCollectionItemsAsync(BridgeAccountContext owner, long generation,
        CollectionItemsObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<CityAchievementReceipt> ObserveCityAsync(BridgeAccountContext owner, long generation,
        CityObservation observation, CancellationToken token) => throw new NotSupportedException();
    Task<HangarAchievementReceipt> ObserveHangarAsync(BridgeAccountContext owner, long generation,
        HangarAchievementObservation observation, CancellationToken token) => throw new NotSupportedException();
}
