using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    public Task<object> GetOfficialFleetRuntimeMembersAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        ObserveOfficialMembers("official-runtime-members", context, payload, () => WithFleetNavigationFailureAsync(context, Generation,
            use => ReadOfficialFleetRuntimeMembersCoreAsync(context, payload, false, use, token)));
    public Task<object> WaitOfficialFleetRuntimeActivityAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
        WithFleetNavigationFailureAsync(context, Generation, use => ReadOfficialFleetRuntimeMembersCoreAsync(context, payload, true, use, token));
    private async Task<object> ReadOfficialFleetRuntimeMembersCoreAsync(BridgeAccountContext context, JsonElement payload, bool wait, FleetNavigationRead use, CancellationToken token,
        Action<string, bool>? overlayIdentity = null, Action<DateTimeOffset?>? overlayDeadline = null)
    {
        if (!OfficialRealtimeEnabled) throw new AccountBridgeHostException("official_fleet.runtime_unavailable");
        var generation = Generation;
        var sequence = !wait ? Interlocked.Increment(ref _playerActivitySequence) : 0;
        try {
            if (payload.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "sourceRef" or "search" or "filter" or "pageNumber" or "pageSize")) ||
                payload.GetProperty("schemaVersion").GetInt32() != 2 || payload.GetProperty("filter").GetString() != "all") throw OfficialFleetReadModel.Invalid();
            var source = payload.GetProperty("sourceRef").GetString(); var search = payload.GetProperty("search").GetString();
            var page = payload.GetProperty("pageNumber").GetInt32(); var size = payload.GetProperty("pageSize").GetInt32();
            if (source is null || search is null || search.Length > 128 || search.Any(char.IsControl) || page is < 1 or > 100000 || size is not (25 or 50 or 100)) throw OfficialFleetReadModel.Invalid();
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.OwnerFence);
            RequireFleetReadOwner(context, generation);
            using var data = await ReadOfficialFleetMemberPageSourceAsync(context, generation, source, search, page, size, use, token);
            var ids = data.RootElement.GetProperty("list").EnumerateArray().Select(r => OfficialFleetPublicId.Read(r.GetProperty("userId"))).ToArray();

            void NavigationCurrent() => RequireFleetNavigationCurrent(context, generation, use);
            var observations = await ReadFleetIdentityObservationsAsync(context, generation, source, ids, token, NavigationCurrent);
            void Current() {
                AccountReadTiming.Checkpoint(MemberReadCheckpoint.OwnerFence);
                NavigationCurrent();
                OfficialFleetMemberIdentityObservation.EnsureCurrent(observations.Values, _oauth.OfficialFleetIdentityObservationClock);
            }
            Current();
            string? viewer = null;
            if (!wait && observations.Values.Any(row => row.Identity.HasBusinessIdentity))
            {
                // Confirm G1 before the optional viewer lookup. Refresh only if that lookup
                // used up the roster's observation window.
                viewer = await FindOfficialFleetViewerAsync(context, generation, use, token);
                NavigationCurrent();
                var now = _oauth.OfficialFleetIdentityObservationClock.GetUtcNow();
                if (observations.Values.Any(row => !row.Identity.IsUnavailable &&
                    OfficialFleetServerClock.IsExpired(row.IdentityValidUntilUtc, now)))
                    observations = await ReadFleetIdentityObservationsAsync(context, generation, source, ids, token, NavigationCurrent);
                Current();
            }
            var identities = observations.ToDictionary(p => p.Key, p => p.Value.Identity);
            var subjects = identities.Values.Where(row => row.CanMatchRealtime).Select(row => row.BusinessSubjectId!).Distinct(StringComparer.Ordinal).ToArray();
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.Relay);
            var writer = _privacyWriter ?? throw new AccountBridgeHostException("official_fleet.runtime_unavailable");
            var session = RequireRelaySession(context);
            if (wait) {
                var activity = await SendRelayRequestAsync(session, async (active, ct) => {
                    try {
                        Current(); var changed = await writer.WaitOfficialRuntimeAsync(active.AccessToken, source, subjects, ct,
                            () => RequireFleetNavigationCurrent(context, generation, use));
                        RequireFleetNavigationCurrent(context, generation, use); return changed;
                    } catch { RequireFleetNavigationCurrent(context, generation, use); throw; }
                }, token);
                RequireFleetNavigationCurrent(context, generation, use); RequireSameRelaySession(RequireRelaySession(context), activity.ActiveSession);
                CommitSharingSession(session, activity.ActiveSession);
                // The wait returns no identities/fields. End it with a new real
                // G1 observation; only the non-wait data path keeps the first deadline.
                var finalIdentity = await ReadFleetIdentityObservationsAsync(context, generation, source, ids, token,
                    () => RequireFleetNavigationCurrent(context, generation, use));
                void HintCurrent() { RequireFleetNavigationCurrent(context, generation, use);
                    OfficialFleetMemberIdentityObservation.EnsureCurrent(finalIdentity.Values, _oauth.OfficialFleetIdentityObservationClock); }
                HintCurrent();
                var hint = JsonSerializer.SerializeToElement(new { schemaVersion = 2, sourceRef = source, changed = activity.Result });
                HintCurrent(); return hint;
            }
            var result = await SendRelayRequestAsync(session, async (active, ct) => {
                try {
                    Current(); var value = await writer.ReadOfficialRuntimeAsync(active.AccessToken, source, subjects, ct, Current);
                    Current(); return value;
                } catch { RequireFleetNavigationCurrent(context, generation, use); throw; }
            }, token);
            Current(); RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
            CommitSharingSession(session, result.ActiveSession); Current();
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.Materialize);
            var self = SelectOfficialFleetSelf(identities, viewer);
            var node = JsonSerializer.SerializeToNode(OfficialFleetReadModel.Members(data.RootElement, source, page, size, search,
                id => OfficialFleetMemberReference(generation, source, id), identities, self))!.AsObject();
            node["schemaVersion"] = 2;
            node["runtimeCapabilities"] = JsonSerializer.SerializeToNode(new { presence = true, server = true, ship = true, location = true, onlineCount = false, inGameCount = false });
            var refs = identities.Values.ToDictionary(row => OfficialFleetMemberReference(generation, source, row.MemberId));
            foreach (var memberNode in node["members"]!.AsArray()) {
                var member = memberNode!.AsObject(); var identity = refs[member["memberRef"]!.GetValue<string>()];
                // The directory already supplies empty runtime cells for an unverified row.
                if (identity.IsUnavailable) continue;
                var live = identity.CanMatchRealtime ? result.Result[identity.BusinessSubjectId!] :
                    new OfficialRealtimeMemberWire("", "offline", new("notInGame", null, null), new("notInGame", null, null), new("notInGame", null, null), false, null);
                if (identity.CanMatchRealtime)
                    member["runtimePersonKey"] = OfficialFleetRuntimePersonKey(generation, source, identity.BusinessSubjectId!);
                member["presence"] = live.Presence;
                member["lastOnlineDays"] = Support.LastOnlineDays.Resolve(Support.LastOnlineDays.ParseHour(live.LastOnlineHour), null, DateTimeOffset.UtcNow);
                member["server"] = JsonSerializer.SerializeToNode(live.Server, LocalPrivacyStore.Json);
                member["ship"] = JsonSerializer.SerializeToNode(live.Ship, LocalPrivacyStore.Json);
                member["location"] = JsonSerializer.SerializeToNode(live.Location, LocalPrivacyStore.Json);
                member["arrivalPending"] = live.ArrivalPending; member["arrivalTargetCode"] = live.ArrivalTargetCode;
                member["serverRegion"] = live.ServerRegion; member["hasServerSession"] = live.HasServerSession;
                member["locationHiddenReason"] = live.LocationHiddenReason;
            }
            var materialized = JsonSerializer.SerializeToElement(node); Current();
            if (overlayIdentity is not null)
                foreach (var (reference, identity) in refs)
                    if (identity.CanMatchRealtime && identity.BusinessSubjectId is { } subject)
                        overlayIdentity(reference, subject == viewer);
            if (overlayDeadline is not null)
                overlayDeadline(observations.Values.Where(row => row.Identity.CanMatchRealtime)
                    .Select(row => (DateTimeOffset?)row.IdentityValidUntilUtc).Min());
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.OwnerFence);
            RememberFleetProfileTargets(context, generation, source, use.Epoch, identities); Current();
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.Materialize);
            // TODO 75 (scheduler 11-23, option 甲): publish main fleet activity only from a read that
            // already covers the whole fleet (no search, first page, every member on it). Partial pages
            // are never published: the tracker drops absent members, and another source (an organization
            // row, for example) could then speak for them. The only extra request is a one-time cached
            // business-identity read for the viewer key when none is cached yet.
            var total = node["totalCount"]!.GetValue<int>();
            if (search.Length == 0 && page == 1 && total <= size && identities.Count == total && ObservePlayerActivity() &&
                ConnectedFleetActivity?.Owns(new(context, generation), source) != true)
                _ = ObserveOfficialFleetPlayerActivityAsync(context, generation, source, sequence, use, identities, result.Result, Current, token);
            return materialized;
        } catch (Exception error) {
            OfficialMemberReadObservation.Failure(error);
            if (error is OperationCanceledException && token.IsCancellationRequested) throw;
            if (error is AccountBridgeHostException { HttpStatus: { } status })
                throw OfficialFleetReadFailures.FromStatus(status);
            if (error is AccountBridgeHostException) throw;
            if (error is Auth.ScmApiAuthenticationException)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
            if (error is HttpRequestException or IOException or InvalidOperationException or JsonException or
                InvalidDataException or KeyNotFoundException or FormatException or OperationCanceledException or OverflowException or TimeoutException)
                throw OfficialFleetReadFailures.FromException(error, token);
            throw;
        }
    }

    // Restored from 0.7.4 #67/#68 (17b5a425 removed it pending TODO 75). Raw subject ids stay in Host:
    // PublishPlayerActivity turns them into per-scope opaque keys, the same keys friends use, so one
    // person still gets one card (friends first).
    private async Task ObserveOfficialFleetPlayerActivityAsync(BridgeAccountContext context, long generation,
        string source, long sequence, FleetNavigationRead use, IReadOnlyDictionary<long, OfficialFleetMemberIdentity> identities,
        IReadOnlyDictionary<string, OfficialRealtimeMemberWire> live, Action currentRead, CancellationToken token)
    {
        try
        {
            // Use the same Java-verified viewer key as the identity-only page.
            // The optional lookup never delays the member page or counts a name as self.
            var participant = Volatile.Read(ref _participantIdentity);
            string viewer;
            if (participant is not null && participant.Owner == context && participant.Generation == generation)
                viewer = participant.SubjectId;
            else
            {
                await FindOfficialFleetSelfAsync(context, generation, identities, use, token).ConfigureAwait(false);
                lock (_fleetViewerGate)
                {
                    if (_fleetViewer is not { } known || known.Generation != generation || known.Subject != context.Subject) return;
                    viewer = known.BusinessSubjectId;
                }
            }
            token.ThrowIfCancellationRequested();
            currentRead();
            if (ConnectedFleetActivity?.Owns(new(context, generation), source) == true) return;
            var policy = NotificationPolicyStore.OfficialFleet(source);
            var observedAt = _oauth.SessionClock.GetTimestamp();
            bool ScopeCurrent()
            {
                try
                {
                    RequireFleetNavigationCurrent(context, generation, use);
                    return OfficialRealtimeEnabled && ConnectedFleetActivity?.Owns(new(context, generation), source) != true &&
                        _oauth.SessionClock.GetElapsedTime(observedAt) < TimeSpan.FromSeconds(45);
                }
                catch { return false; }
            }
            var members = identities.Values.Where(row => row.HasBusinessIdentity && row.BusinessSubjectId != viewer)
                .Select(row => new PlayerActivitySourceMember(row.BusinessSubjectId!, row.Callsign!, "",
                    live[row.BusinessSubjectId!].Presence, true, row.AvatarImageData, [policy]))
                .ToArray();
            // The relay collapses private/unavailable presence to offline. An offline row is a
            // baseline only (TODO 75 R1 P2-1): it lets a later online edge fire, while the
            // activity runtime never turns a main-fleet-only offline edge into a card.
            PublishPlayerActivity(context, generation, sequence, new("officialFleet", true, members, ScopeCurrent));
        }
        catch { /* Optional activity cannot fail the directory. */ }
    }
}
