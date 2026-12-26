namespace StarBridge.Core.Events;

// Objective IDs can include phase_/pickup_/dropoff_ prefixes. They are scoped to MissionId.
public sealed record ContractLogEvidence(string MissionId, string? ObjectiveId = null,
    string? Contract = null, string? DefinitionId = null, string? State = null,
    bool Created = false, string? Text = null, string? PlayerId = null, bool ObjectiveUpserted = false)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public string? TextMarkup { get; init; }

    // Keep provenance after the Host removes SourceLine from evidence.
    public bool PlayerEnd { get; init; }
    public bool OrisonStart { get; init; }
}
