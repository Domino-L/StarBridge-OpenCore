namespace StarBridge.Core.Events;

public sealed record FleetEvent(
    FleetEventType Type,
    string Player,
    string? Ship = null,
    string? Location = null,
    string? CombatState = null,
    string? NetworkState = null,
    DateTimeOffset? Timestamp = null,
    string? SourceLine = null,
    string? PlayerId = null,
    string? ShipOwner = null,
    string? ShipInstanceId = null,
    string? NavigationTarget = null,
    int LocationEvidenceScore = 0,
    string? LocationEvidence = null,
    DateTimeOffset? NavigationTargetSelectedAt = null,
    string? NavigationOriginLocation = null,
    LifeEventContext LifeContext = LifeEventContext.Unknown,
    ContractLogEvidence? Contract = null)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public string? GunClass { get; init; }
    // Language-independent class of a hand pickup that is not a gun (drinks).
    [System.Text.Json.Serialization.JsonIgnore]
    public string? ItemClass { get; init; }
    // Lower-case classes of harvested items in one hand receipt or inventory move, listed on a card or not.
    [System.Text.Json.Serialization.JsonIgnore]
    public IReadOnlyList<string>? Harvested { get; init; }
    [System.Text.Json.Serialization.JsonIgnore]
    public InjuryPart Parts { get; init; }
    [System.Text.Json.Serialization.JsonIgnore]
    public string? NotificationId { get; init; }

    // Exact local instance name before display-name normalization.
    [System.Text.Json.Serialization.JsonIgnore]
    public string? Vehicle { get; init; }
}
