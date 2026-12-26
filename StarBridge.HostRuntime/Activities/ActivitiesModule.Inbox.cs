using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        // Exactly one of PollId and EventId is set.
        private sealed record ActivityNoticeTarget(ActivityOrganization Organization, string? PollId, string? EventId);

        private static ActivityOrganization? ActivityNotificationScope(NotificationItemContract item)
        {
            if (item is not { Category: "activities", ActionTarget: "organization_activities",
                    SourceType: "organization_activity", IsAvailable: true, ActionEntityId: { } entity }) return null;
            var colon = entity.IndexOf(':');
            if (colon < 0) return null;
            var type = entity[..colon];
            var id = entity[(colon + 1)..];
            return type is "OFFICIAL_FLEET" or "COMMUNITY" && id.Length is > 0 and <= 256 &&
                id == id.Trim() && !id.Any(char.IsControl) ? new(type, id) : null;
        }

        private static bool IsActivityInboxId(string id) => id.Trim().StartsWith("activity:", StringComparison.OrdinalIgnoreCase);

        private async Task<AccountBridgeHostException?> MarkActivityInboxBatchAsync(AccountSafetyClient client,
            BridgeAccountContext context, RelayRequestSession session, ActivityInboxLease lease, string[] references, Action current,
            Action currentSession, CancellationToken token, bool detailed, HashSet<string> localOnly,
            Action anyConfirmed, Action<string> confirmed)
        {
            if (!references.Any(reference => IsActivityInboxId(lease.Ids[reference]))) return null;
            var eligible = new List<(string Reference, string Id, ActivityOrganization Organization)>();
            AccountBridgeHostException? denied = null;
            var connection = ActivityConnectionGeneration;
            lock (_activitiesScopeGate)
            {
                if (!IsActivitiesOwner(context, lease.Generation) ||
                    !ReferenceEquals(lease, _activityInboxLease))
                    return new(_activityGlobalBlock ?? "activities.staleScope");
                foreach (var reference in references)
                {
                    var id = lease.Ids[reference];
                    if (!IsActivityInboxId(id)) continue;
                    var hasOrganization = lease.ActivityOrganizations.TryGetValue(reference, out var organization);
                    var block = ActivityBlock(hasOrganization ? organization : null) ??
                        (hasOrganization ? ActivityProjectionBlock(lease.ActivityRevision, [organization]) : null);
                    if (!hasOrganization || block is not null)
                        denied ??= new(block ?? ActivitiesOrganizationRevoked);
                    else if (lease.ActivityConnection != connection)
                        denied ??= StaleActivitiesScope();
                    else eligible.Add((reference, id, organization));
                }
            }
            if (eligible.Count == 0) return denied;

            var organizations = eligible.Select(item => item.Organization).Distinct().ToArray();
            void ConfirmActivityOwner()
            {
                currentSession();
                lock (_activitiesScopeGate)
                {
                    RequireActivityTransportOwner(context, lease.Generation, connection, session);
                    RequireActivityProjection(lease.ActivityRevision, organizations);
                }
            }
            void CurrentActivity()
            {
                current();
                lock (_activitiesScopeGate)
                {
                    if (!ReferenceEquals(lease, _activityInboxLease)) throw StaleActivitiesScope();
                    ConfirmActivityOwner();
                }
            }
            if (!client.UsesNativeActivities && NotificationsBlocked)
            {
                CurrentActivity();
                foreach (var row in eligible) localOnly.Add(row.Reference);
                return denied;
            }
            var fence = new ActivityRequestFence(_activitiesScopeGate, _ => CurrentActivity());
            using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(token, _attachmentToken);
            try
            {
                var updated = await client.MarkActivityInboxReadAsync(session.AccessToken, eligible.Select(item => item.Id).ToArray(),
                    CurrentActivity, lifetime.Token, fence, context, lease.ActivityNoticeKeys,
                    (_activitiesScopeGate, lease.ActivityRevision, connection), ConfirmActivityOwner);
                if (updated > 0 || !detailed) anyConfirmed();
                HashSet<string>? readIds = null;
                if (detailed && updated != eligible.Count)
                {
                    var readFence = new ActivityRequestFence(_activitiesScopeGate, request =>
                    {
                        CurrentActivity();
                        Communities.CommunityClient.RequestActivitiesVersion(request);
                        Communities.CommunityClient.RequestActivityEvents(request);
                    });
                    var inbox = await client.ReadActivitiesInboxAsync(session.AccessToken, lifetime.Token, readFence);
                    CurrentActivity();
                    readIds = InboxReadIds(inbox);
                }
                foreach (var item in eligible)
                    if (readIds is null || readIds.Contains(item.Id)) confirmed(item.Reference);
            }
            catch (AccountBridgeHostException error) when (error.Code.StartsWith("activities.", StringComparison.Ordinal) ||
                error.Code == "ACTIVITIES_UNAVAILABLE")
            {
                lock (_activitiesScopeGate)
                {
                    var block = GlobalFailure(error, mainRead: false);
                    if (block is ActivitiesUnsupported or ActivitiesClosed)
                        endpoint.RecordRelayAvailability(_connection, session, block);
                    else if (block is not null && IsActivitiesOwner(context, lease.Generation))
                    {
                        RequireActivitySessionOwner(context, lease.Generation, session);
                        BlockActivityAccount(block);
                    }
                }
                return error;
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested && _attachmentToken.IsCancellationRequested)
            {
                current();
                return new(_activityGlobalBlock ?? "activities.staleScope");
            }
            return denied;
        }

        public async Task<object> ResolveActivityNotificationAsync(BridgeAccountContext context, JsonElement payload,
            CancellationToken token)
        {
            CheckActivitiesFields(payload, ["reference"]);
            var reference = ActivitiesText(payload, "reference", 32);
            var generation = host.Generation;
            var connection = ActivityConnectionGeneration;
            var selection = Interlocked.Read(ref _activitiesSelection);
            RequireActivitiesOwner(context, generation);
            var lease = Volatile.Read(ref _activityInboxLease);
            if (lease is null || lease.Owner != context || lease.Generation != generation || lease.Expires <= DateTimeOffset.UtcNow ||
                !lease.ActivityTargets.TryGetValue(reference, out var target))
                throw new AccountBridgeHostException("notificationInbox.stale");
            lock (_activitiesScopeGate)
            {
                RequireActivityProjection(lease.ActivityRevision, [target.Organization]);
                if (lease.ActivityConnection != connection) throw StaleActivitiesScope();
            }

            var session = await host.ReadDirectRelaySessionAsync(context, token);
            if (session.Scm is null) throw new AccountBridgeHostException("activities.unauthenticated");
            void Current()
            {
                token.ThrowIfCancellationRequested();
                RequireActivitiesOwner(context, generation);
                if (selection != Interlocked.Read(ref _activitiesSelection) ||
                    connection != ActivityConnectionGeneration) throw StaleActivitiesScope();
                RequireSameRelaySession(session, host.RequireRelaySession(context));
                if (lease.Expires <= DateTimeOffset.UtcNow) throw new AccountBridgeHostException("notificationInbox.stale");
            }

            if (target.EventId is { } eventId)
                return await ResolveActivityEventNotificationAsync(context, generation, session, target, eventId, Current, token);
            object Result(string status) => new { schemaVersion = 1, status, scopeType = target.Organization.Type, scopeId = target.Organization.Id, pollId = target.PollId };
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
            budget.CancelAfter(TimeSpan.FromSeconds(12));
            var seen = new HashSet<string>(StringComparer.Ordinal);
            string? history = null;
            try
            {
                do
                {
                    Current();
                    var page = await ReadActivitiesAsync(context, generation, session, Current, budget.Token,
                        history, target.Organization);
                    Current();
                    var organization = page.GetProperty("organizations").EnumerateArray()
                        .FirstOrDefault(row => ActivityOrganizationMatches(row, target.Organization.Type, target.Organization.Id));
                    var complete = page.GetProperty("complete").GetBoolean();
                    if (organization.ValueKind == JsonValueKind.Undefined)
                        return Result(complete ? "organizationUnavailable" : "visibilityUnavailable");
                    if (organization.GetProperty("polls").EnumerateArray().Any(poll => poll.GetProperty("pollId").ValueEquals(target.PollId!)))
                        return Result("available");
                    if (!organization.TryGetProperty("nextPollHistory", out var cursor) || cursor.ValueKind == JsonValueKind.Null)
                        return Result(complete ? "pollUnavailable" : "visibilityUnavailable");
                    history = ActivityHistoryCursor(cursor, target.Organization.Type, target.Organization.Id);
                } while (seen.Add(history));
                return Result("visibilityUnavailable");
            }
            // The real reason reaches the user: a slow or throttled read is not
            // the same as a poll they cannot see.
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                Current();
                return Result("readTimeout");
            }
            catch (AccountBridgeHostException error) when (error.Code == "activities.readBudgetExceeded")
            {
                Current();
                return Result("readBudgetExceeded");
            }
            catch (AccountBridgeHostException error) when (
                error.Code == ActivitiesClosed && error.HttpStatus is null && _activityGlobalBlock is null)
            {
                Current();
                return Result("visibilityUnavailable");
            }
        }
    }
}
