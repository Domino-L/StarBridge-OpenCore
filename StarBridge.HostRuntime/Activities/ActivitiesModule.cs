using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private const string NativeCommunityScopeUnsupported = "ACTIVITIES_SCOPE_UNSUPPORTED";

    private sealed partial class ActivitiesModule
    {
        internal sealed record ActivitiesScope(BridgeAccountContext Owner, long Generation, string Reference, string Type, string Id)
        {
            internal ActivityOrganization Organization => new(Type, Id);
        }

        private readonly object _activitiesScopeGate;
        private ActivitiesScope? _activitiesScope;

        private readonly ScmAccountBridgeHost host;
        private readonly ActivitiesEndpoint endpoint;
        private readonly CancellationTokenSource _attachmentLifetime;
        private readonly CancellationToken _attachmentToken;

        internal ActivitiesModule(ScmAccountBridgeHost host, ActivitiesEndpoint endpoint, ActivitiesScope scope,
            ActivityConnectionSnapshot connection, long initialConnection, CancellationTokenSource attachmentLifetime,
            ActivityFrameDrain frames, Queue<long> probeBudget)
        {
            this.host = host;
            this.endpoint = endpoint;
            _activitiesScopeGate = endpoint.Gate;
            _activitiesScope = scope;
            _attachmentLifetime = attachmentLifetime;
            _attachmentToken = attachmentLifetime.Token;
            _owner = new(scope.Owner, scope.Generation, initialConnection);
            _connection = connection;
            _frames = frames;
            _activityClock = host._activityTimeProvider;
            _activityReadBudget = probeBudget;
            _activityReadSequence = _activityReadApplied = 1;
        }

        internal bool HasScope(ActivitiesScope scope) => ReferenceEquals(scope, _activitiesScope);
        internal bool IsAttached => IsActivitiesOwner(_owner.Context, _owner.SessionGeneration);
        internal bool CanReadInbox(BridgeAccountContext context, long generation) => IsActivitiesOwner(context, generation) &&
            _activityGlobalBlock is null && !_activityOrganizationBlocks.Values.Any(state => state.Denied);
        internal CancellationToken Lifetime => _attachmentToken;

        internal void ApplyFirstProjection(ActivitiesScope scope, JsonElement projection, long started)
        {
            if (host._activityReminderConfiguration is { } configuration)
            {
                _activityReminderBusinessCurrent = configuration.Current;
                _activityReminders = new(configuration.Root, _activitiesScopeGate, _activityClock, configuration.Present,
                    configuration.EventRemindersEnabled);
            }
            _activityKnownOrganizations.UnionWith(projection.GetProperty("organizations")
                .EnumerateArray().Select(ActivityOrganization.From));
            RememberActivityEvents(projection);
            _activitiesInboxScope = scope;
            RecordActivityMainRead(started);
            ObserveActivityReminderSnapshot(scope.Owner, scope.Generation, _owner.InitialConnection, projection, started);
        }

        internal void Retire()
        {
            CancelActivityEpoch(_attachmentLifetime);
            AdvanceActivitiesSelection();
            _activityOrganizationBlocks = _activityOrganizationBlocks.Clear();
            _activityKnownOrganizations.Clear();
            ForgetActivityEvents();
            _activitiesScope = null;
            _activitiesInboxScope = null;
            Volatile.Write(ref _activityInboxLease, null);
            _activityReminders?.Dispose();
            _activityReminders = null;
        }

        internal static (string? Reference, string? Type, string? Id, bool OpenIntent) ParseRegistration(JsonElement payload)
        {
            if (payload.ValueKind != JsonValueKind.Object) throw InvalidActivitiesRequest();
            var close = payload.TryGetProperty("scopeRef", out _);
            CheckActivitiesFields(payload, close ? ["scopeRef"] : ["scopeType", "scopeId"], close ? null : "openIntent");
            var hasIntent = payload.TryGetProperty("openIntent", out var intent);
            if (hasIntent && intent.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                throw InvalidActivitiesRequest();
            if (close) return (ActivitiesText(payload, "scopeRef", 32), null, null, false);
            var type = ActivitiesText(payload, "scopeType", 16);
            var id = ActivitiesText(payload, "scopeId", 256);
            if (type is not ("OFFICIAL_FLEET" or "COMMUNITY") || id != id.Trim()) throw InvalidActivitiesRequest();
            return (null, type, id, hasIntent && intent.GetBoolean());
        }

        internal object SetOrganizationActivitiesScope(BridgeAccountContext context, long generation, JsonElement payload)
        {
            var (reference, type, id, _) = ParseRegistration(payload);
            lock (_activitiesScopeGate)
            {
                RequireActivitiesOwner(context, generation);
                if (reference is not null)
                {
                    _ = RequireActivitiesScope(context, generation, payload);
                    Volatile.Write(ref _activitiesScope, null);
                    AdvanceActivitiesSelection();
                    return new { schemaVersion = 1, closed = true, connectionGeneration = ActivityConnectionGeneration };
                }
                var scope = new ActivitiesScope(context, generation, Guid.NewGuid().ToString("N"), type!, id!);
                Volatile.Write(ref _activitiesScope, scope);
                AdvanceActivitiesSelection();
                return new { schemaVersion = 1, scopeRef = scope.Reference, connectionGeneration = ActivityConnectionGeneration };
            }
        }

        public Task<object> ReadOrganizationActivitiesAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
            SendOrganizationActivitiesAsync(context, payload, token, community: false, save: false);

        public Task<object> ReadCommunityActivityPermissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
            SendOrganizationActivitiesAsync(context, payload, token, community: true, save: false);

        public Task<object> SaveCommunityActivityPermissionsAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token) =>
            SendOrganizationActivitiesAsync(context, payload, token, community: true, save: true);

        private async Task<object> SendOrganizationActivitiesAsync(BridgeAccountContext context, JsonElement payload,
            CancellationToken token, bool community, bool save)
        {
            var fields = save ? new[] { "scopeRef", "activityPermissions" } : new[] { "scopeRef" };
            if (community) CheckActivitiesFields(payload, fields, "memberOffset");
            else _ = CheckActivityReadFields(payload);
            var generation = host.Generation;
            RequireActivitiesOwner(context, generation);
            var scope = RequireActivitiesScope(context, generation, payload);
            var client = host._communities ?? throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
            var native = client.ActivityResourceBaseUri is not null;
            // D342: native activities serve the main fleet only. A community page
            // or permission request is refused here, before it takes a read slot
            // or reaches the resource server.
            if (native && scope.Type == "COMMUNITY")
                throw new AccountBridgeHostException(NativeCommunityScopeUnsupported);
            if (community && !native && scope.Type != "COMMUNITY") throw InvalidActivitiesRequest();
            var offset = community ? ActivityMemberOffset(payload) : null;
            var history = community ? null : ActivityHistory(payload, scope.Type, scope.Id);
            var (connection, revision) = CaptureActivityRequest(scope);
            JsonElement? permissions = null;
            if (save)
            {
                permissions = payload.GetProperty("activityPermissions");
                try { CommunityClient.ValidateActivityPermissions(permissions.Value, editing: true, fingerprintOptional: native); }
                catch (Exception error) when (error is AccountBridgeHostException or InvalidOperationException or KeyNotFoundException)
                { throw InvalidActivitiesRequest(); }
            }
            var permissionCode = community && native && scope.Type == "OFFICIAL_FLEET"
                ? await ResolveActivityFleetCodeAsync(scope, token).ConfigureAwait(false) : scope.Id;
            var session = await host.ReadDirectRelaySessionAsync(context, token).ConfigureAwait(false);
            if ((!community || native) && session.Scm is null) throw new AccountBridgeHostException("activities.unauthenticated");
            void TransportOwner() => RequireActivityTransportOwner(context, generation, connection, session);
            void Current()
            {
                RequireCurrentActivitiesScope(scope, session, connection);
                token.ThrowIfCancellationRequested();
            }
            var fence = ActivityOutboundFence(scope.Organization, Current);
            try
            {
                Current();
                if (!community)
                {
                    // Each page read sends its own request: a read asked for
                    // while another is on the wire may be after newer data.
                    var read = await ReadActivitiesAsync(scope.Owner, scope.Generation, session, Current, token,
                        history, scope.Organization);
                    Current();
                    if (history is null)
                    {
                        RefreshInboxForActivitiesPage(scope);
                    }
                    return read;
                }
                var result = await client.EditCommunityActivityPermissionsAsync(session.AccessToken, permissionCode, permissions,
                    TransportOwner, fence, token, offset);
                Current();
                lock (_activitiesScopeGate)
                {
                    RequireActivityProjection(revision, [scope.Organization]);
                    _activityKnownOrganizations.Add(scope.Organization);
                }
                return result;
            }
            catch (AccountBridgeHostException error) when (save &&
                (native ? ActivityBridgeErrors.ReadDetails(error)?.NativeWriteReplayed == true :
                    error.HttpStatus == System.Net.HttpStatusCode.Conflict ||
                    error.Code is "ACTIVITY_PERMISSIONS_CONFLICT" or "AMBIGUOUS" or ActivityBridgeErrors.ResultUnknown))
            {
                Current();
                try
                {
                    var readBack = await client.EditCommunityActivityPermissionsAsync(
                        session.AccessToken, permissionCode, null, TransportOwner, fence, token, offset);
                    lock (_activitiesScopeGate) RequireActivityProjection(revision, [scope.Organization]);
                    ActivityBridgeErrors.Details(error).PermissionsReadBack = readBack;
                }
                catch (AccountBridgeHostException failure)
                {
                    ObserveScopedActivityFailure(scope, session, TransportOwner, failure);
                    lock (_activitiesScopeGate)
                        if (!native && ActivityBlock(scope.Organization) is { } blocked && error.Code != ActivityBridgeErrors.ResultUnknown)
                            throw new AccountBridgeHostException(blocked);
                }
                Current();
                throw;
            }
            catch (AccountBridgeHostException error)
            {
                if (community) ObserveScopedActivityFailure(scope, session, TransportOwner, error);
                if (GlobalFailure(error, mainRead: !community) is null) RequireCurrentActivitiesScope(scope, session, connection);
                throw;
            }
            catch
            {
                // Failed replies can disclose old authority just as a successful reply can disclose old data.
                RequireCurrentActivitiesScope(scope, session, connection);
                throw;
            }
        }

        private async Task<string> ResolveActivityFleetCodeAsync(ActivitiesScope scope, CancellationToken token)
        {
            var sourceRef = "officialFleet:" + scope.Id;
            if (Volatile.Read(ref host._fleetPublicSource) is { } known &&
                known.Owner == scope.Owner && known.Generation == scope.Generation && known.SourceRef == sourceRef)
                return known.Sid;

            // The activity scope contains the SCM numeric fleet ID. The grant route uses its SID.
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
            budget.CancelAfter(TimeSpan.FromSeconds(10));
            var identity = await host.GetOfficialFleetIdentityAsync(scope.Owner, budget.Token).ConfigureAwait(false);
            return identity.Fleet is { } fleet && fleet.SourceRef == sourceRef
                ? fleet.Sid : throw new AccountBridgeHostException(ActivitiesOrganizationRevoked);
        }

        private (long Connection, long Revision) CaptureActivityRequest(ActivitiesScope scope)
        {
            lock (_activitiesScopeGate)
            {
                RequireActivitiesOwner(scope.Owner, scope.Generation);
                if (!ReferenceEquals(scope, _activitiesScope)) throw StaleActivitiesScope();
                RequireActivityOutbound(scope.Organization);
                return (ActivityConnectionGeneration, _activityAuthorityRevision);
            }
        }

        private ActivityRequestFence ActivityOutboundFence(ActivityOrganization? organization, Action current) =>
            new(_activitiesScopeGate, _ => { current(); RequireActivityOutbound(organization); });

        private void RequireActivityTransportOwner(BridgeAccountContext owner, long generation, long connection,
            RelayRequestSession session)
        {
            RequireActivitySessionOwner(owner, generation, session);
            if (connection != ActivityConnectionGeneration) throw StaleActivitiesScope();
        }

        private void RequireActivitySessionOwner(BridgeAccountContext owner, long generation, RelayRequestSession session)
        {
            RequireActivitiesOwner(owner, generation);
            RequireSameRelaySession(session, host.RequireRelaySession(owner));
        }

        private void RequireCurrentActivitiesScope(ActivitiesScope scope, RelayRequestSession session, long connection)
        {
            RequireActivityTransportOwner(scope.Owner, scope.Generation, connection, session);
            if (!ReferenceEquals(scope, Volatile.Read(ref _activitiesScope))) throw StaleActivitiesScope();
        }

        private void RefreshInboxForActivitiesPage(ActivitiesScope scope)
        {
            lock (_activitiesScopeGate)
            {
                if (!ReferenceEquals(scope, _activitiesScope) || ReferenceEquals(scope, Volatile.Read(ref _activitiesInboxScope)) ||
                    ActivityBlock(scope.Organization) is not null) return;
                Volatile.Write(ref _activitiesInboxScope, scope);
            }
            host.PublishActivityInboxChanged(scope.Generation, host.InboxPushHealthy);
        }

        private static int? ActivityMemberOffset(JsonElement payload)
        {
            if (!payload.TryGetProperty("memberOffset", out var value)) return null;
            if (value.ValueKind != JsonValueKind.Number || !value.TryGetInt32(out var offset) || offset < 0)
                throw InvalidActivitiesRequest();
            return offset;
        }

        private static string? ActivityHistory(JsonElement payload, string type, string id)
        {
            if (payload.TryGetProperty("eventHistory", out var events)) return ActivityEventHistoryCursor(events, type, id);
            if (payload.TryGetProperty("eventGoingPage", out var going)) return ActivityEventGoingCursor(going, type, id);
            if (!payload.TryGetProperty("pollHistory", out var cursor)) return null;
            return ActivityHistoryCursor(cursor, type, id);
        }

        // The main read may name a focused schedule; the relay main read has no such filter, so it is checked and not sent.
        internal static string? CheckActivityReadFields(JsonElement payload)
        {
            CheckActivitiesFields(payload, ["scopeRef"], ["pollHistory", "eventHistory", "eventGoingPage", "eventId"]);
            string[] pages = ["pollHistory", "eventHistory", "eventGoingPage"];
            var present = pages.Where(page => payload.TryGetProperty(page, out _)).ToArray();
            if (present.Length > 1 || present.Length == 1 && payload.TryGetProperty("eventId", out _) ||
                payload.TryGetProperty("eventId", out var focus) &&
                (focus.ValueKind != JsonValueKind.String || !CommunityClient.ActivityEventId(focus.GetString())))
                throw InvalidActivitiesRequest();
            return present.SingleOrDefault();
        }

        private static string ActivityHistoryCursor(JsonElement cursor, string type, string id)
        {
            if (cursor.ValueKind != JsonValueKind.Object || cursor.EnumerateObject().Count() != 2 ||
                !cursor.TryGetProperty("createdAt", out var createdAt) || createdAt.ValueKind != JsonValueKind.String ||
                !createdAt.TryGetDateTimeOffset(out var time) || !cursor.TryGetProperty("pollId", out var pollId) ||
                pollId.ValueKind != JsonValueKind.String || !CommunityClient.ActivityPollId(pollId.GetString()))
                throw InvalidActivitiesRequest();
            return CommunityClient.ActivityHistoryQuery(type, id, time, pollId.GetString()!);
        }

        private ActivitiesScope RequireActivitiesScope(BridgeAccountContext context, long generation, JsonElement payload)
        {
            var reference = ActivitiesText(payload, "scopeRef", 32);
            var scope = Volatile.Read(ref _activitiesScope);
            if (scope is null || scope.Owner != context || scope.Generation != generation || scope.Reference != reference)
                throw StaleActivitiesScope();
            return scope;
        }

        private void RequireActivitiesOwner(BridgeAccountContext context, long generation)
        {
            if (host._disposed || generation != host.Generation || host.CurrentContext != context)
                throw new BridgeStaleGenerationException(generation, host.Generation);
            if (host._credentialTemporarilyUnavailable || host._reauthorizationRequired) throw host.MissingSessionError();
            if (!IsActivitiesOwner(context, generation))
                throw new AccountBridgeHostException(_activityGlobalBlock ?? "activities.staleScope");
        }

        private bool IsActivitiesOwner(BridgeAccountContext context, long generation)
        {
            var connection = _connection.Current;
            return _owner.Context == context && _owner.SessionGeneration == generation &&
                connection.Generation >= _owner.InitialConnection && ReferenceEquals(connection.Module, this) &&
                !_frames.IsRetired && !host._disposed && host.Generation == generation && host.CurrentContext == context &&
                !host._credentialTemporarilyUnavailable && !host._reauthorizationRequired;
        }

        internal static void CheckActivitiesFields(JsonElement body, string[] fields, string? optional = null) =>
            CheckActivitiesFields(body, fields, optional is null ? [] : [optional]);

        internal static void CheckActivitiesFields(JsonElement body, string[] fields, string[] optional)
        {
            if (body.ValueKind != JsonValueKind.Object) throw InvalidActivitiesRequest();
            var names = body.EnumerateObject().Select(p => p.Name).ToArray();
            if (names.Distinct(StringComparer.Ordinal).Count() != names.Length || !names.Contains("schemaVersion") ||
                fields.Any(field => !names.Contains(field)) ||
                names.Any(name => name != "schemaVersion" && !optional.Contains(name) && !fields.Contains(name)))
                throw InvalidActivitiesRequest();
        }

        internal static string ActivitiesText(JsonElement payload, string field, int max)
        {
            if (!payload.TryGetProperty(field, out var value) || value.ValueKind != JsonValueKind.String || value.GetString() is not { } text ||
                string.IsNullOrWhiteSpace(text) || text.Length > max || text.Any(char.IsControl)) throw InvalidActivitiesRequest();
            return text;
        }

        private static AccountBridgeHostException InvalidActivitiesRequest() => new("activities.invalidRequest");
        internal static AccountBridgeHostException StaleActivitiesScope() => new("activities.staleScope");
    }
}
