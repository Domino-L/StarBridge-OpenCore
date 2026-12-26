namespace StarBridge.HostRuntime.Account;

using System.Text.Json;
using System.Net.Http;
using StarBridge.HostRuntime.Auth;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        private sealed record ActivityInboxLease(InboxLease Ordinary, BridgeAccountContext Owner, long Generation, DateTimeOffset Expires, Dictionary<string, string> Ids,
            Dictionary<string, ActivityNoticeTarget> ActivityTargets, Dictionary<string, ActivityOrganization> ActivityOrganizations,
            long ActivityRevision, long ActivityConnection, Dictionary<string, string> ActivityNoticeKeys);
        private ActivityInboxLease? _activityInboxLease;
        internal async Task<(object Payload, ActivityResponseDelivery? Delivery)> ReadNotificationInboxProjectionAsync(
            BridgeAccountContext context, JsonElement payload, CancellationToken token)
        {
            var allowScmCache = AccountSafetyRequest.InboxRead(payload, out var scmPage);
            var requestedSources = AccountSafetyRequest.RequestsInboxSources(payload);
            var hallInbox = host.HallInboxConnection;
            if (host._credentialTemporarilyUnavailable && !host._reauthorizationRequired)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
            if (host._reauthorizationRequired)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
            var session = host.RequireRelaySession(context);
            var generation = host.Generation;
            var client = host._accountSafety ?? throw new AccountBridgeHostException("notificationInbox.unavailable");
            var connection = ActivityConnectionGeneration;
            var negotiatedActivities = false;
            long activityRevision = 0;
            bool CanAugment() => IsCurrentActivityRead(context, generation, connection) &&
                _activityGlobalBlock is null && !_activityOrganizationBlocks.Values.Any(state => state.Denied);
            var activityFence = new ActivityRequestFence(_activitiesScopeGate, request =>
            {
                // The legacy inbox has no organization filter. When part of its
                // activity augmentation is denied, keep the ordinary read.
                negotiatedActivities = CanAugment();
                if (negotiatedActivities)
                {
                    activityRevision = _activityAuthorityRevision;
                    if (!client.UsesNativeActivities)
                    {
                        Communities.CommunityClient.RequestActivitiesVersion(request);
                        Communities.CommunityClient.RequestActivityEvents(request);
                    }
                }
                else if (client.UsesNativeActivities) throw StaleActivitiesScope();
            });
            var kinds = new Dictionary<string, ActivityNoticeKind>(StringComparer.Ordinal);
            async Task<NotificationInboxContract> ReadRelayInboxAsync(RelayRequestSession active, CancellationToken ct)
            {
                try { return await client.ReadActivitiesInboxAsync(active.AccessToken, ct,
                    CanAugment() && (!client.UsesNativeActivities || active.Scm is not null) ? activityFence : null,
                    kinds, context, () => (_activitiesScopeGate, activityRevision, connection)); }
                catch (AccountBridgeHostException error) when (negotiatedActivities && error.HttpStatus == System.Net.HttpStatusCode.Unauthorized)
                {
                    lock (_activitiesScopeGate)
                    {
                        RequireActivitySessionOwner(context, generation, active);
                        BlockActivityAccount(ActivitiesAccountInvalid);
                    }
                    throw;
                }
            }
            var result = await host.SendRelayRequestAsync(session, ReadRelayInboxAsync, token);
            token.ThrowIfCancellationRequested();
            if (host._disposed || generation != host.Generation) throw new BridgeStaleGenerationException(generation, host.Generation);
            RequireSameRelaySession(host.RequireRelaySession(context), result.ActiveSession);
            host._session = result.ActiveSession.Scm;
            bool Current() => !host._disposed && generation == host.Generation && host.CurrentContext == context &&
                !host._reauthorizationRequired && !host._credentialTemporarilyUnavailable;
            var merged = await host.MergeInboxAsync(result.Result.Items.ToArray(), result.ActiveSession.Scm,
                payload, scmPage, context, generation, Current, allowScmCache, token);
            token.ThrowIfCancellationRequested();
            if (!Current()) throw new BridgeStaleGenerationException(generation, host.Generation);
            RequireSameRelaySession(host.RequireRelaySession(context), result.ActiveSession);
            var ids = new Dictionary<string, string>();
            var activityTargets = new Dictionary<string, ActivityNoticeTarget>();
            var activityOrganizations = new Dictionary<string, ActivityOrganization>();
            var activityNoticeKeys = new Dictionary<string, string>(StringComparer.Ordinal);
            var rows = merged.Rows;
            var activities = negotiatedActivities
                ? rows.Select(row => ActivityNotificationScope(row.Item)).OfType<ActivityOrganization>().Distinct().ToArray() : [];
            var pushHealthy = host.InboxPushHealthy;
            if (activities.Length == 0)
                return (Project(includeActivities: false).Full, null);

            lock (_activitiesScopeGate)
            {
                if (!Current()) throw new BridgeStaleGenerationException(generation, host.Generation);
                bool ActivityCurrent() => Current() && IsCurrentActivityRead(context, generation, connection) &&
                    ActivityProjectionBlock(activityRevision, activities) is null;
                if (!ActivityCurrent()) return (Project(includeActivities: false).Full, null);
                var (full, ordinary) = Project(includeActivities: true);
                var delivery = new ActivityResponseDelivery(_activitiesScopeGate, connection, ActivityCurrent, _frames,
                    fallback: response => response with { Payload = BridgePayload.From(ordinary) }, fallbackCurrent: Current);
                return (full, delivery);
            }

            (object Full, object Ordinary) Project(bool includeActivities)
            {
                var items = new List<object>();
                var ordinary = new List<object>();
                var ordinaryIds = new Dictionary<string, string>();
                var unread = 0;
                var ordinaryUnread = 0;
                foreach (var (x, fromScm) in rows)
                {
                    var organization = includeActivities ? ActivityNotificationScope(x) : null;
                    if (x.Category == "activities" && organization is null) continue;
                    var reference = Guid.NewGuid().ToString("N");
                    ids.Add(reference, x.NotificationId);
                    var eventKey = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                        System.Text.Encoding.UTF8.GetBytes(JsonSerializer.Serialize(context) + "\n" + x.NotificationId))).ToLowerInvariant();
                    var read = x.ReadAt is not null;
                    if (!read) unread++;
                    if (organization is { } scope)
                    {
                        var kind = fromScm ? null : kinds.TryGetValue(x.NotificationId, out var known) ? known : (ActivityNoticeKind?)null;
                        if (kind is { IsKnown: false })
                        {
                            // A kind this Host cannot target must not be guessed as a poll.
                            ids.Remove(reference);
                            if (!read) unread--;
                            continue;
                        }
                        activityOrganizations.Add(reference, scope);
                        if (kind?.NoticeKey is { } noticeKey) activityNoticeKeys[x.NotificationId] = noticeKey;
                        _activityKnownOrganizations.Add(scope);
                        if (kind is { IsEvent: true } schedule)
                        {
                            var eventId = schedule.EventId ?? x.SourceId;
                            if (!Communities.CommunityClient.ActivityEventId(eventId))
                            {
                                // A schedule notice without a canonical schedule ID is dropped, never echoed.
                                ids.Remove(reference);
                                if (!read) unread--;
                                continue;
                            }
                            activityTargets.Add(reference, new(scope, null, eventId));
                            items.Add(new { reference, eventKey, x.Category, x.Priority, x.Title, x.Body, x.CreatedAt,
                                x.ActionEntityId, eventId, activityKind = schedule.Kind, read, x.ActionTarget, x.ActionLabel,
                                x.IsAvailable, x.GroupCount });
                            continue;
                        }
                        var pollId = Communities.CommunityClient.ActivityPollId(x.SourceId) ? x.SourceId : null;
                        if (pollId is not null) activityTargets.Add(reference, new(scope, pollId, null));
                        items.Add(new { reference, eventKey, x.Category, x.Priority, x.Title, x.Body, x.CreatedAt,
                            x.ActionEntityId, pollId, read, x.ActionTarget, x.ActionLabel, x.IsAvailable, x.GroupCount });
                    }
                    else
                    {
                        var item = new { reference, eventKey, x.Category, x.Priority, x.Title, x.Body, x.CreatedAt,
                            read, x.ActionTarget, x.ActionLabel, x.IsAvailable, x.GroupCount,
                            ActionEntityId = InboxTradeReference(x, fromScm) };
                        items.Add(item);
                        ordinary.Add(item);
                        ordinaryIds.Add(reference, x.NotificationId);
                        if (!read) ordinaryUnread++;
                    }
                }
                var ordinaryLease = new InboxLease(context, generation, DateTimeOffset.UtcNow.AddMinutes(10), ordinaryIds);
                Volatile.Write(ref host._inboxLease, ordinaryLease);
                if (includeActivities)
                    Volatile.Write(ref _activityInboxLease, new(ordinaryLease, context, generation, ordinaryLease.Expires,
                        ids, activityTargets, activityOrganizations, activityRevision, connection, activityNoticeKeys));
                object Payload(List<object> visible, int unreadCount) =>
                    new { schemaVersion = 1, items = visible, unreadCount, result.Result.UpdatedAt, scmPushHealthy = pushHealthy,
                        hallInboxReady = requestedSources ? host.HallInboxReady(hallInbox, result.ActiveSession.Scm, merged) : null,
                        sources = requestedSources ? merged.Sources with {
                            Relay = merged.Sources.Relay with { Count = client.UsesNativeActivities ? ordinary.Count - merged.Sources.Scm.Count : visible.Count - merged.Sources.Scm.Count }
                        } : null };
                return (Payload(items, unread), Payload(ordinary, ordinaryUnread));
            }
        }

        internal Task<object>? TryMarkNotificationInboxReadAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
        {
            // Hold the published references across detachment. The ordinary lease has its own lifetime.
            var lease = Volatile.Read(ref _activityInboxLease);
            if (lease is null || lease.Owner != context || !ReferenceEquals(lease.Ordinary, Volatile.Read(ref host._inboxLease)))
                return null;
            host.BeforeActivityInboxMarkRead?.Invoke();
            return MarkNotificationInboxReadAsync(context, payload, lease, token);
        }

        private async Task<object> MarkNotificationInboxReadAsync(BridgeAccountContext context, JsonElement payload,
            ActivityInboxLease lease, CancellationToken token)
        {
            var (refs, detailed) = InboxMarkRequest(payload);
            var ordinaryLease = lease.Ordinary;
            var session = await host.ReadDirectRelaySessionAsync(context, token).ConfigureAwait(false);
            void CurrentSession()
            {
                token.ThrowIfCancellationRequested();
                if (host._credentialTemporarilyUnavailable && !host._reauthorizationRequired)
                    throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
                if (host._reauthorizationRequired)
                    throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
                if (host._disposed || host.CurrentContext != context || ordinaryLease.Owner != context || ordinaryLease.Generation != host.Generation)
                    throw new AccountBridgeHostException("notificationInbox.stale");
                RequireSameRelaySession(host.RequireRelaySession(context), session);
            }
            void CurrentOrdinary()
            {
                CurrentSession();
                if (ordinaryLease.Expires <= DateTimeOffset.UtcNow || !ReferenceEquals(ordinaryLease, Volatile.Read(ref host._inboxLease)))
                    throw new AccountBridgeHostException("notificationInbox.stale");
            }
            CurrentOrdinary();
            if (refs.Any(x => !lease.Ids.ContainsKey(x)))
                throw new AccountBridgeHostException("notificationInbox.invalid_request");
            var client = host._accountSafety ?? throw new AccountBridgeHostException("notificationInbox.unavailable");
            var sources = refs.Where(ordinaryLease.Ids.ContainsKey)
                .Select(reference => (Reference: reference, Id: ordinaryLease.Ids[reference]))
                .Where(row => !IsActivityInboxId(row.Id)).ToArray();
            var confirmed = new HashSet<string>(StringComparer.Ordinal);
            var localOnly = new HashSet<string>(StringComparer.Ordinal);
            var anyConfirmed = false;
            try
            {
                var continueBatch = await host.MarkOrdinaryInboxAsync(client, session, sources, CurrentOrdinary,
                    token, detailed, confirmed, localOnly, () => anyConfirmed = true);
                if (!continueBatch && !detailed) return InboxMarkResult(refs, confirmed, localOnly, detailed);
                CurrentOrdinary();
                try
                {
                    var activityFailure = await MarkActivityInboxBatchAsync(client, context, session, lease, refs,
                        CurrentOrdinary, CurrentSession, token, detailed, localOnly, () => anyConfirmed = true, reference => {
                            confirmed.Add(reference);
                            anyConfirmed = true;
                        });
                    if (activityFailure is not null) throw activityFailure;
                }
                catch (Exception error) when (detailed && anyConfirmed &&
                    InboxScmFailure(error) && !token.IsCancellationRequested)
                {
                    CurrentSession();
                }
                CurrentSession();
                return InboxMarkResult(refs, confirmed, localOnly, detailed);
            }
            finally
            {
                // A successful prefix is permanent, even when a later write fails or the caller exits.
                // The single event wakes the existing readers; its revision forbids healthy-cache reuse.
                if (anyConfirmed) host.ObserveInboxReadChanged(ordinaryLease.Generation);
            }
        }
    }
}
