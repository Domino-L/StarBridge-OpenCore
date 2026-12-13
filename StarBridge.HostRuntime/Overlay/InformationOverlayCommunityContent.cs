namespace StarBridge.HostRuntime.Overlay;

/// <summary>Only already-authorized workspace fields cross into the renderer.</summary>
public sealed record InformationOverlayCommunityMember(
    string GameId, string Callsign, string Role, string Presence,
    string Ship, string Location, string ServerRegion, bool IsSelf)
{
    public string? PreferenceKey { get; init; }
    [System.Text.Json.Serialization.JsonIgnore]
    public string? RuntimePersonKey { get; init; }
    // The full public shard id, present only when the member shares their server.
    public string? ServerShard { get; init; }
    public string? LocationHiddenReason { get; init; }
    public bool ArrivalPendingConfirmation { get; init; }
    public string? ArrivalTargetCode { get; init; }
}

public sealed record InformationOverlayCommunityContent(
    string Code, string Name, IReadOnlyList<InformationOverlayCommunityMember> Members)
{
    public Guid ContinuityId { get; init; } = Guid.NewGuid();
    // A fleet privacy projection is complete, including the viewer's own row.
    // Native must not enrich it with local Game.log/profile observations.
    public bool SharedFieldsOnly { get; init; }
    [System.Text.Json.Serialization.JsonIgnore]
    public bool UsesRuntimePersonKeys { get; init; }
    // Source-scoped preference key backed by the Host's viewer identity check.
    [System.Text.Json.Serialization.JsonIgnore]
    public string? ViewerPreferenceKey { get; init; }
    public string AnnouncementTitle { get; init; } = "";
    public string AnnouncementText { get; init; } = "";
    public long LatestChatSequence { get; init; }
    private readonly IReadOnlyList<InformationOverlayRoomMessage> _messages = [];
    public IReadOnlyList<InformationOverlayRoomMessage> Messages
    {
        get
        {
            // A fleet row can survive later page merges. Recheck each batch at
            // publication, including any earlier rows kept by the overlay source.
            Dictionary<Func<IReadOnlySet<long>>, IReadOnlySet<long>>? visibleByBatch = null;
            InformationOverlayRoomMessage[]? redacted = null;
            for (var i = 0; i < _messages.Count; i++)
            {
                var message = _messages[i];
                if (message.ReadVisibleFleetAuthors is not { } read) continue;
                visibleByBatch ??= new();
                if (!visibleByBatch.TryGetValue(read, out var visible))
                    visibleByBatch.Add(read, visible = read());
                if (visible.Contains(message.Sequence)) continue;
                redacted ??= _messages.ToArray();
                redacted[i] = message with
                {
                    SenderCallsign = "", SenderGameId = "", AuthorDisplay = "none", ReadVisibleFleetAuthors = null
                };
            }
            return redacted is null ? _messages : Array.AsReadOnly(redacted);
        }
        init => _messages = value;
    }

    internal InformationOverlayCommunityContent WithoutExpiredChatAuthors(DateTimeOffset now)
    {
        bool Expired(InformationOverlayRoomMessage message) => message.AuthorValidUntil is { } until && now >= until &&
            (message.SenderCallsign.Length > 0 || message.SenderGameId.Length > 0);
        var messages = Messages;
        return !messages.Any(Expired) ? this : this with
        {
            Messages = Array.AsReadOnly(messages.Select(message => Expired(message)
                ? message with { SenderCallsign = "", SenderGameId = "" } : message).ToArray())
        };
    }
}

internal sealed record OverlayCommunityTarget(string Code, string Name, string Reference);

internal interface IOverlayCommunityReader
{
    Task<IReadOnlyList<OverlayCommunityTarget>> ReadTargetsAsync(
        StarBridge.NativeBridge.BridgeAccountContext owner, CancellationToken token);
    Task<InformationOverlayCommunityContent> ReadContentAsync(
        StarBridge.NativeBridge.BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token);
    // A complete, freshly authorized roster may be delivered before optional
    // communication reads. The callback never grants a lease to old chat data.
    Task<InformationOverlayCommunityContent> ReadContentAsync(
        StarBridge.NativeBridge.BridgeAccountContext owner, OverlayCommunityTarget target,
        Action<InformationOverlayCommunityContent> rosterReady, CancellationToken token) =>
        ReadContentAsync(owner, target, token);
    // Idle preparation needs the authorized roster, not chat history or notices.
    Task<InformationOverlayCommunityContent> ReadRosterAsync(
        StarBridge.NativeBridge.BridgeAccountContext owner, OverlayCommunityTarget target, CancellationToken token) =>
        ReadContentAsync(owner, target, token);
}

internal sealed record OverlayActivityCursor(string Instance = "", long Version = -1, bool PresenceEvents = false)
{
    // The fleet wake version combines two independent held waits. Keep the
    // communication server cursor separately; member wakes must not advance it.
    internal OverlayActivityCursor? FleetCommunication { get; init; }
}

internal interface IOverlayCommunityChangeReader
{
    Task<OverlayActivityCursor> WaitForChangesAsync(StarBridge.NativeBridge.BridgeAccountContext owner,
        long generation, OverlayActivityCursor after, CancellationToken token);
}
