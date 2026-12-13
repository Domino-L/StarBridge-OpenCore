using System.Collections.Immutable;
using System.Net;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        internal const string ActivitiesClosed = "activities.unavailable";
        internal const string ActivitiesUnsupported = "activities.upgradeRequired";
        internal const string ActivitiesAccountInvalid = "activities.unauthenticated";
        internal const string ActivitiesOrganizationRevoked = "activities.scopeRequired";

        internal readonly record struct ActivityOrganization(string Type, string Id)
        {
            internal static ActivityOrganization From(JsonElement row) =>
                new(row.GetProperty("scopeType").GetString()!, row.GetProperty("scopeId").GetString()!);

            internal static StringComparer IdComparer(string type) =>
                type == "COMMUNITY" ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;

            public bool Equals(ActivityOrganization other) =>
                Type == other.Type && IdComparer(Type).Equals(Id, other.Id);

            public override int GetHashCode() =>
                HashCode.Combine(Type, Id is null ? 0 : IdComparer(Type).GetHashCode(Id));
        }

        private readonly record struct ActivityRevocation(long Revision, bool Denied);

        // Writes are serialized by _activitiesScopeGate. The handshake only reads
        // the published state and never waits for this lock or for the reminder journal.
        private volatile string? _activityGlobalBlock;
        private volatile ImmutableDictionary<ActivityOrganization, ActivityRevocation> _activityOrganizationBlocks =
            ImmutableDictionary<ActivityOrganization, ActivityRevocation>.Empty;
        private readonly HashSet<ActivityOrganization> _activityKnownOrganizations = [];
        private long _activityAuthorityRevision;
        private long _activityGlobalRevision;
        private string? ActivityBlock(ActivityOrganization? organization)
        {
            if (_activityGlobalBlock is { } block) return block;
            return organization is { } key && _activityOrganizationBlocks.TryGetValue(key, out var revoked) && revoked.Denied
                ? ActivitiesOrganizationRevoked : null;
        }

        private void RequireActivityOutbound(ActivityOrganization? organization)
        {
            if (ActivityBlock(organization) is { } error) throw new AccountBridgeHostException(error);
        }

        private void RequireActivityProjection(long revision, IEnumerable<ActivityOrganization> organizations)
        {
            if (ActivityProjectionBlock(revision, organizations) is { } error) throw new AccountBridgeHostException(error);
        }

        private string? ActivityProjectionBlock(long revision, IEnumerable<ActivityOrganization> organizations)
        {
            if (_activityGlobalBlock is { } blocked) return blocked;
            if (revision < _activityGlobalRevision) return "activities.staleScope";
            var revoked = _activityOrganizationBlocks;
            return organizations.Any(key => revoked.TryGetValue(key, out var state) && (state.Denied || state.Revision > revision))
                ? ActivitiesOrganizationRevoked : null;
        }

        private void BlockActivityAccount(string error)
        {
            if (_attachmentToken.IsCancellationRequested) return;
            RecordActivityGlobalBlock(error);
            endpoint.Detach(error);
        }

        internal void RecordActivityGlobalBlock(string error)
        {
            _activityGlobalBlock = error;
            _activityGlobalRevision = ++_activityAuthorityRevision;
        }

        internal static string? GlobalFailure(AccountBridgeHostException error, bool mainRead) =>
            error.HttpStatus == HttpStatusCode.Unauthorized ? ActivitiesAccountInvalid :
            error.HttpStatus == HttpStatusCode.NotFound && (mainRead || error.Code == ActivitiesUnsupported) ? ActivitiesUnsupported :
            error.Code == "ACTIVITIES_UNAVAILABLE" || mainRead && error.HttpStatus == HttpStatusCode.ServiceUnavailable
                ? ActivitiesClosed : null;

        private void RevokeActivityOrganization(ActivityOrganization organization)
        {
            if (_activityOrganizationBlocks.TryGetValue(organization, out var existing) && existing.Denied) return;
            _activityOrganizationBlocks = _activityOrganizationBlocks.SetItem(organization, new(++_activityAuthorityRevision, true));
            _activityReminders?.RevokeOrganization(organization.Type, organization.Id);
        }

        private void ObserveActivityAuthorityFailure(AccountBridgeHostException error, ActivityOrganization? organization,
            RelayRequestSession session, bool mainRead = false)
        {
            var block = GlobalFailure(error, mainRead);
            if (block is ActivitiesUnsupported or ActivitiesClosed) endpoint.RecordRelayAvailability(_connection, session, block);
            else if (block is not null) BlockActivityAccount(block);
            else if (mainRead && ActivityBridgeErrors.ReadDetails(error)?.ScopeDenied == true)
            {
                if (organization is { } key) RevokeActivityOrganization(key);
                else foreach (var known in _activityKnownOrganizations) RevokeActivityOrganization(known);
            }
        }

        private void ObserveScopedActivityFailure(ActivitiesScope scope, RelayRequestSession session, Action transportOwner,
            AccountBridgeHostException error, string? pollId = null, string? eventId = null)
        {
            lock (_activitiesScopeGate)
            {
                RequireActivitySessionOwner(scope.Owner, scope.Generation, session);
                if (GlobalFailure(error, mainRead: false) is null) transportOwner();
                ObserveActivityAuthorityFailure(error, scope.Organization, session);
                if (GlobalFailure(error, mainRead: false) is not null) return;
                if (error.Code == "ACTIVITY_POLL_NOT_FOUND" && pollId is not null)
                {
                    _activityReadApplied = _activityReadSequence;
                    _activityReminders?.Invalidate(new(scope.Type, scope.Id, pollId), scope.Owner, scope.Generation);
                    return;
                }
                if (error.Code == ActivityBridgeErrors.EventNotFound && eventId is not null)
                {
                    _activityReadApplied = _activityReadSequence;
                    _activityReminders?.Invalidate(new(scope.Type, scope.Id, eventId, Event: true), scope.Owner, scope.Generation);
                }
            }
        }

        private void ApplyActivityRead(BridgeAccountContext context, long generation, long connection, JsonElement read,
            long revision, long started, long sequence, bool history, bool going, bool confirmation, ActivityOrganization? target,
            Action<JsonElement, long>? applyConfirmation, bool requireLatest)
        {
            var organizations = read.GetProperty("organizations").EnumerateArray().Select(ActivityOrganization.From).ToHashSet();
            var complete = read.GetProperty("complete").GetBoolean();
            if (revision < _activityGlobalRevision) RequireActivityProjection(revision, organizations);
            if (_activityGlobalBlock is { } error) throw new AccountBridgeHostException(error);

            var blocks = _activityOrganizationBlocks;
            if (organizations.Any(organization => blocks.TryGetValue(organization, out var state) && state.Revision > revision))
                throw new AccountBridgeHostException(ActivitiesOrganizationRevoked);

            if (complete && target is { } requested && !organizations.Contains(requested))
                RevokeActivityOrganization(requested);
            if (sequence > _activityReadApplied && complete)
            {
                if (!history)
                {
                    foreach (var known in _activityKnownOrganizations)
                        if (!organizations.Contains(known)) RevokeActivityOrganization(known);
                    // A newer complete first page requested for another organization
                    // can independently confirm restored membership. Keep the tombstone
                    // revision so that responses started before the loss still fail.
                    foreach (var organization in organizations)
                        if (_activityOrganizationBlocks.TryGetValue(organization, out var revoked) &&
                            revoked.Denied && revoked.Revision <= revision)
                            _activityOrganizationBlocks = _activityOrganizationBlocks.SetItem(organization, revoked with { Denied = false });
                }
            }

            RequireActivityProjection(revision, organizations);
            if (sequence <= _activityReadApplied)
            {
                if (confirmation || requireLatest) throw StaleActivitiesScope();
                return;
            }

            _activityReadApplied = sequence;
            _activityKnownOrganizations.UnionWith(organizations);
            if (!going) RememberActivityEvents(read);
            if (history) return;
            if (confirmation) applyConfirmation?.Invoke(read, started);
            else ObserveActivityReminderSnapshot(context, generation, connection, read, started);
        }

        private void PublishActivitiesConnection(BridgeAccountContext context, long generation, long connection, ActivitiesScope? scope)
        {
            if (!IsCurrentActivityRead(context, generation, connection)) return;
            lock (_activitiesScopeGate)
            {
                if (!IsCurrentActivityRead(context, generation, connection)) return;
                ResetRemindersForActivityConnection(connection);
                if (ReferenceEquals(scope, _activitiesScope))
                    Volatile.Write(ref _activitiesInboxScope, scope); // The handshake already wakes the inbox.
                var delivery = new ActivityResponseDelivery(_activitiesScopeGate, connection,
                    () => IsCurrentActivityRead(context, generation, connection), _frames);
                host.ActivityBridgeEvent?.Invoke("organizationActivities.connectionChanged", generation,
                    new { schemaVersion = 1, connectionGeneration = connection }, delivery);
                // A page read that started moments ago, with no hint since,
                // already has everything this connection could have missed.
                if (scope is not null && ReferenceEquals(scope, _activitiesScope) && ActivityBlock(scope.Organization) is null &&
                    !ActivityReadStillFresh())
                {
                    var scoped = NewActivityDelivery(context, generation, connection);
                    host.PublishActivityInvalidated(generation, connection, scope.Reference, scoped.WithCurrent(
                        () => ReferenceEquals(scope, _activitiesScope) && ActivityBlock(scope.Organization) is null));
                }
            }
        }
    }
}
