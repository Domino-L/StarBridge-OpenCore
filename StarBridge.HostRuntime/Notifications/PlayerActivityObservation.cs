namespace StarBridge.HostRuntime.Notifications;

/// <summary>Read-only, authenticated observation; never a membership write or a notification itself.</summary>
public sealed record PlayerActivityObservation(long Generation, string Scope, string Source,
    string SourceKey, long Sequence, bool IsComplete, PlayerActivityObservedMember[] Members,
    Func<bool> IsCurrent)
{
    internal bool ConnectedFleet { get; init; }
    internal bool EstablishFleetBaseline { get; init; }
}

public sealed record PlayerActivityObservedMember(string MemberKey, string Callsign, string GameId,
    string Presence, bool IsSelf, bool AllowsPresenceEvents, string? AvatarImageData = null, string[]? PolicySources = null,
    PlayerActivityOrganization[]? Organizations = null)
{
    internal string? PersonId { get; init; }
}

public sealed record PlayerActivityOrganization(string PolicySource, string Name, string Code = "", int MemberCount = 0)
{
    internal string Id => PolicySource["organization:".Length..];
}

// Raw identities stay inside Host and never enter the Bridge payload.
internal sealed record PlayerActivitySourceMember(string AccountId, string Callsign, string GameId,
    string Presence, bool AllowsPresenceEvents, string? AvatarImageData = null, string[]? PolicySources = null,
    PlayerActivityOrganization[]? Organizations = null);
internal sealed record PlayerActivitySourceSnapshot(string Source, bool IsComplete,
    PlayerActivitySourceMember[] Members, Func<bool>? IsCurrent = null, string? Feed = null)
{
    internal bool ConnectedFleet { get; init; }
    internal bool EstablishFleetBaseline { get; init; }
}
