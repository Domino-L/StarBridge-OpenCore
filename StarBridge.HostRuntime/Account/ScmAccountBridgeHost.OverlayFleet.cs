using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Overlay;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost : IOverlayFleetReader
{
    internal Action<BridgeAccountContext, long, string?>? FleetMembershipObserved { get; set; }
    private sealed record OverlayFleetWait(BridgeAccountContext Owner, long Generation, string Source, int Pages);
    private OverlayFleetWait? _overlayFleetWait;

    async Task<OverlayCommunityTarget?> IOverlayFleetReader.ReadFleetTargetAsync(BridgeAccountContext owner, CancellationToken token)
    {
        var generation = Generation;
        var projection = await GetOfficialFleetIdentityAsync(owner, token).ConfigureAwait(false);
        RequireFleetReadOwner(owner, generation);
        if (projection.State == "notMember") return null;
        var fleet = projection.Fleet ?? throw new AccountBridgeHostException("official_fleet.runtime_unavailable", true);
        return new(OverlayCommunitySource.FleetId, fleet.Name, fleet.SourceRef);
    }

    private static JsonElement OverlayFleetQuery(string source, int page) => JsonSerializer.SerializeToElement(new
    { schemaVersion = 2, sourceRef = source, search = "", filter = "all", pageNumber = page, pageSize = 100 });

    async Task<InformationOverlayCommunityContent> IOverlayFleetReader.ReadFleetContentAsync(BridgeAccountContext owner,
        OverlayCommunityTarget target, Action<InformationOverlayCommunityContent>? rosterReady, bool communication, CancellationToken token)
    {
        var generation = Generation;
        var rows = new List<(InformationOverlayCommunityMember Member, DateTimeOffset? Deadline, int Page)>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        int? total = null;
        var pages = 1;
        for (var page = 1; page <= pages; page++)
        {
            // This is exactly the page's privacy-projected runtime read. No raw
            // roster, profile, local game state or community enriches its fields.
            var selfReferences = new HashSet<string>(StringComparer.Ordinal);
            DateTimeOffset? deadline = null;
            var query = OverlayFleetQuery(target.Reference, page);
            var result = JsonSerializer.SerializeToElement(await ObserveOfficialMembers("official-runtime-members", owner, query,
                () => WithFleetNavigationFailureAsync(owner, generation, use => ReadOfficialFleetRuntimeMembersCoreAsync(
                    owner, query, false, use, token,
                    (reference, self) => { if (self) selfReferences.Add(reference); },
                    until => deadline = until)))
                .ConfigureAwait(false));
            RequireFleetReadOwner(owner, generation);
            var count = result.GetProperty("totalCount").GetInt32();
            var pageCount = result.GetProperty("totalPages").GetInt32();
            if (result.GetProperty("sourceRef").GetString() != target.Reference || total is not null && total != count ||
                pageCount != Math.Max(1, (int)Math.Ceiling(count / 100d)) || pageCount > 128)
                throw new AccountBridgeHostException("overlay.source_changed", true);
            total = count; pages = pageCount;
            foreach (var row in result.GetProperty("members").EnumerateArray())
            {
                var reference = row.GetProperty("memberRef").GetString()!;
                if (!seen.Add(reference)) throw new AccountBridgeHostException("overlay.source_changed", true);
                var member = ProjectOverlayFleetMember(row, OverlaySceneChoiceStore.Hash(owner) + "\n" + target.Reference);
                if (selfReferences.Contains(reference))
                    member = member with { IsSelf = true };
                rows.Add((member, member.RuntimePersonKey is null ? null : deadline, page));
            }
        }
        if (seen.Count != total) throw new AccountBridgeHostException("overlay.source_changed", true);
        RequireFleetReadOwner(owner, generation); token.ThrowIfCancellationRequested();
        Volatile.Write(ref _overlayFleetWait, new(owner, generation, target.Reference, pages));
        var continuity = Guid.NewGuid();
        InformationOverlayCommunityContent CurrentRoster()
        {
            var now = _oauth.OfficialFleetIdentityObservationClock.GetUtcNow();
            bool Expired(DateTimeOffset? deadline) => deadline is { } until && OfficialFleetServerClock.IsExpired(until, now);
            var latest = rows.Where(row => row.Member.RuntimePersonKey is not null)
                .GroupBy(row => row.Member.RuntimePersonKey!, StringComparer.Ordinal)
                .ToDictionary(group => group.Key, group => group.Last(), StringComparer.Ordinal);
            var members = rows.Select(row =>
            {
                if (Expired(row.Deadline)) return ClearOverlayFleetRealtime(row.Member);
                if (row.Member.RuntimePersonKey is not { } key) return row.Member;
                var newer = latest[key];
                if (newer.Page == row.Page) return row.Member;
                if (Expired(newer.Deadline)) return ClearOverlayFleetRealtime(row.Member);
                if (OverlayFleetRealtimeFields(row.Member) == OverlayFleetRealtimeFields(newer.Member)) return row.Member;
                return ClearOverlayFleetRealtime(row.Member, newer.Member.Presence == "Offline" ? "Offline" : "Unknown");
            }).ToArray();
            var viewerPreferenceKey = rows.Where(row => row.Member.IsSelf && row.Deadline is not null && !Expired(row.Deadline))
                .OrderByDescending(row => row.Page).FirstOrDefault().Member?.PreferenceKey;
            return new(OverlayCommunitySource.FleetId, target.Name, Array.AsReadOnly(members))
            { ContinuityId = continuity, SharedFieldsOnly = true, UsesRuntimePersonKeys = true, ViewerPreferenceKey = viewerPreferenceKey };
        }
        var roster = CurrentRoster();
        rosterReady?.Invoke(roster);
        if (!communication) return roster;
        // Only the existing official communication channel. Rally is a separate
        // banner owner and is never read by this source. No attachment detail reads.
        var opened = JsonSerializer.SerializeToElement(await OfficialFleetCommunicationAsync(owner,
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = target.Reference, action = "open" }), token));
        var targetRef = opened.GetProperty("targetRef").GetString();
        var announcements = opened.GetProperty("announcementsAvailable").GetBoolean()
            ? JsonSerializer.SerializeToElement(await OfficialFleetCommunicationAsync(owner, JsonSerializer.SerializeToElement(new
                { schemaVersion = 1, sourceRef = target.Reference, action = "announcements", targetRef, offset = 0 }), token))
            : JsonSerializer.SerializeToElement(new { current = (object?)null });
        // Wait for the same batch author read as the main fleet page. Display
        // names are passed separately from the page's identity proof fields.
        var chatQuery = new Dictionary<string, object?>
        {
            ["schemaVersion"] = 1, ["sourceRef"] = target.Reference, ["action"] = "chat",
            ["targetRef"] = targetRef, ["after"] = 0L, ["before"] = 0L
        };
        if (opened.TryGetProperty("authorIdentitySchemaVersion", out var authorSchema) && authorSchema.GetInt32() == 1)
        {
            chatQuery["authorIdentitySchemaVersion"] = 1;
            chatQuery["observeMessageRefs"] = Array.Empty<string>();
        }
        var chat = opened.GetProperty("chatAvailable").GetBoolean()
            ? await ReadOverlayOfficialFleetChatAsync(owner, JsonSerializer.SerializeToElement(chatQuery), token)
            : new OfficialFleetOverlayChat(JsonSerializer.SerializeToElement(new { latestSequence = 0L, messages = Array.Empty<object>() }));
        RequireFleetReadOwner(owner, generation); token.ThrowIfCancellationRequested();
        return ProjectOverlayFleetCommunication(CurrentRoster(), announcements, chat);
    }

    private static InformationOverlayCommunityMember ClearOverlayFleetRealtime(InformationOverlayCommunityMember member,
        string presence = "Unknown") => member with
    {
        Presence = presence, Ship = "", Location = "", ServerRegion = "",
        ServerShard = null, LocationHiddenReason = null, ArrivalPendingConfirmation = false, ArrivalTargetCode = null
    };

    private static (string Presence, string Ship, string Location, string Region, string? Shard,
        string? HiddenReason, bool ArrivalPending, string? ArrivalTarget) OverlayFleetRealtimeFields(
            InformationOverlayCommunityMember member) =>
        (member.Presence, member.Ship, member.Location, member.ServerRegion, member.ServerShard,
            member.LocationHiddenReason, member.ArrivalPendingConfirmation, member.ArrivalTargetCode);

    internal async Task<OfficialFleetOverlayChat> ReadOverlayOfficialFleetChatAsync(BridgeAccountContext owner,
        JsonElement query, CancellationToken token) =>
        (OfficialFleetOverlayChat)await OfficialFleetCommunicationCoreAsync(owner, query, token, overlayChat: true);

    internal static InformationOverlayCommunityMember ProjectOverlayFleetMember(JsonElement row, string scope)
    {
        string Text(string key) => row.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString()! : "";
        string Cell(string key) => row.TryGetProperty(key, out var value) && value.GetProperty("state").GetString() == "value"
            ? value.GetProperty("value").GetString() ?? "" : "";
        var presence = Text("presence") switch { "inGame" => "InGame", "online" => "AppOnline", "away" => "Away", "offline" => "Offline", _ => "Unknown" };
        // Use the community projection for hidden-location and pending-arrival
        // semantics, after translating only fields authorized by the fleet page.
        var projected = ProjectOverlayMember(JsonSerializer.SerializeToElement(new
        {
            gameName = Text("gameId"), callsign = Text("callsign"), roleTitle = Text("officialRankName"), liveStatus = presence,
            ship = Cell("ship"), location = Cell("location"),
            serverRegion = row.GetProperty("server").GetProperty("state").GetString() == "value" ? Text("serverRegion") : "",
            // The page's server cell carries the shard id when the member shares it.
            serverShard = row.GetProperty("server").GetProperty("state").GetString() == "value" ? Cell("server") : "",
            isSelf = row.TryGetProperty("isSelf", out var self) && self.ValueKind == JsonValueKind.True,
            locationHiddenReason = Text("locationHiddenReason"),
            arrivalPendingConfirmation = row.TryGetProperty("arrivalPending", out var pending) && pending.ValueKind == JsonValueKind.True,
            arrivalTargetCode = Text("arrivalTargetCode"),
            hasServerSession = !row.TryGetProperty("hasServerSession", out var session) || session.ValueKind != JsonValueKind.False
        }));
        return projected with
        {
            PreferenceKey = OverlayMemberIdentity.FromAccountId(scope + "\n" + Text("memberRef")),
            RuntimePersonKey = row.TryGetProperty("runtimePersonKey", out var person) ? person.GetString() : null
        };
    }

    internal static InformationOverlayCommunityContent ProjectOverlayFleetCommunication(InformationOverlayCommunityContent roster,
        JsonElement announcements, JsonElement chat) => ProjectOverlayFleetCommunication(roster, announcements, new OfficialFleetOverlayChat(chat));

    internal static InformationOverlayCommunityContent ProjectOverlayFleetCommunication(InformationOverlayCommunityContent roster,
        JsonElement announcements, OfficialFleetOverlayChat chat)
    {
        static bool IsRallyOrSystem(JsonElement value) =>
            value.TryGetProperty("isSystem", out var system) && system.ValueKind == JsonValueKind.True ||
            new[] { "kind", "type", "sourceType" }.Any(key => value.TryGetProperty(key, out var kind) &&
                kind.ValueKind == JsonValueKind.String && kind.GetString() is { } text && text.Contains("rally", StringComparison.OrdinalIgnoreCase));
        var notice = announcements.GetProperty("current");
        var showNotice = notice.ValueKind == JsonValueKind.Object && !IsRallyOrSystem(notice);
        var messages = chat.Page.GetProperty("messages").EnumerateArray().Where(message => !IsRallyOrSystem(message)).Select(message =>
        {
            var sequence = message.GetProperty("sequence").GetInt64();
            var author = chat.Authors?.GetValueOrDefault(sequence);
            return new InformationOverlayRoomMessage(sequence,
                author?.Callsign ?? "", message.GetProperty("senderGameId").GetString() ?? "",
                message.GetProperty("text").GetString() ?? "", message.GetProperty("createdAt").GetDateTimeOffset(), false)
            {
                IsSelf = message.GetProperty("isSelf").GetBoolean(),
                AuthorValidUntil = null,
                AuthorDisplay = author?.Display ?? "none",
                ReadVisibleFleetAuthors = author is null ? null : chat.ReadVisibleAuthors,
                AttachmentKind = message.TryGetProperty("hasAttachment", out var attachment) && attachment.ValueKind == JsonValueKind.True ? "attachment" : null
            };
        }).ToArray();
        return roster with
        {
            AnnouncementTitle = showNotice ? notice.GetProperty("title").GetString() ?? "" : "",
            AnnouncementText = showNotice ? notice.GetProperty("content").GetString() ?? "" : "",
            LatestChatSequence = chat.Page.GetProperty("latestSequence").GetInt64(), Messages = Array.AsReadOnly(messages)
        };
    }

    async Task<OverlayActivityCursor> IOverlayFleetReader.WaitFleetChangesAsync(BridgeAccountContext owner, long generation,
        OverlayActivityCursor after, CancellationToken token)
    {
        RequireFleetReadOwner(owner, generation);
        var scope = Volatile.Read(ref _overlayFleetWait);
        if (scope is null || scope.Owner != owner || scope.Generation != generation)
            throw new AccountBridgeHostException("official_fleet.runtime_unavailable", true);
        using var pending = CancellationTokenSource.CreateLinkedTokenSource(token);
        var started = System.Diagnostics.Stopwatch.GetTimestamp();
        async Task<bool> Wait(int page)
        {
            var result = JsonSerializer.SerializeToElement(await WaitOfficialFleetRuntimeActivityAsync(owner,
                OverlayFleetQuery(scope.Source, page), pending.Token).ConfigureAwait(false));
            RequireFleetReadOwner(owner, generation);
            return result.GetProperty("changed").GetBoolean();
        }
        var communicationAfter = after.Instance == scope.Source ? after.FleetCommunication ?? new() : new();
        var communicationNext = communicationAfter;
        async Task<bool> WaitCommunication()
        {
            var result = JsonSerializer.SerializeToElement(await WaitOfficialFleetActivityAsync(owner,
                JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = scope.Source,
                    instance = communicationAfter.Instance, version = communicationAfter.Version }), pending.Token).ConfigureAwait(false));
            RequireFleetReadOwner(owner, generation);
            communicationNext = new(result.GetProperty("instance").GetString()!, result.GetProperty("version").GetInt64());
            return communicationNext.Instance != communicationAfter.Instance || communicationNext.Version != communicationAfter.Version;
        }
        // Every displayed member page and the communication channel participate.
        // Quiet member state must not conceal a chat or announcement change.
        var waits = Enumerable.Range(1, scope.Pages).Select(Wait).Append(WaitCommunication()).ToList();
        var changed = false;
        try
        {
            while (waits.Count > 0)
            {
                var completed = await Task.WhenAny(waits).ConfigureAwait(false);
                waits.Remove(completed);
                if (await completed.ConfigureAwait(false)) { changed = true; break; }
            }
        }
        finally
        {
            pending.Cancel();
            try { await Task.WhenAll(waits).ConfigureAwait(false); } catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
        }
        RequireFleetReadOwner(owner, generation);
        // An older/empty-owner server may complete a quiet wait immediately.
        // Keep that case at reconciliation frequency instead of a short poll.
        if (!changed && System.Diagnostics.Stopwatch.GetElapsedTime(started) < TimeSpan.FromSeconds(1))
            await Task.Delay(TimeSpan.FromSeconds(15), token).ConfigureAwait(false);
        RequireFleetReadOwner(owner, generation);
        if (Volatile.Read(ref _overlayFleetWait) != scope)
            throw new AccountBridgeHostException("overlay.source_changed", true);
        return new(scope.Source, changed ? Math.Max(0, after.Version) + 1 : Math.Max(0, after.Version), true)
        { FleetCommunication = communicationNext };
    }
}
