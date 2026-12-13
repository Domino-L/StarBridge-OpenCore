using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        private ActivityReminderSession? _activityReminders;
        private TimeProvider _activityClock = TimeProvider.System;
        private Func<bool>? _activityReminderBusinessCurrent;
        private long _activityReadSequence;
        private long _activityReadApplied;
        private readonly Queue<long> _activityReadBudget;

        internal void RefreshActivityReminderSchedule() => _activityReminders?.RefreshSchedule();

        private async Task<JsonElement> ReadActivitiesAsync(BridgeAccountContext context, long generation,
            RelayRequestSession session, Action current, CancellationToken token, string? history = null,
            ActivityOrganization? organization = null, bool confirmation = false,
            Action<JsonElement, long>? applyConfirmation = null, bool requireLatest = false, bool afterNativeWrite = false)
        {
            using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(token, _attachmentToken);
            token = lifetime.Token;
            var client = host._communities ?? throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
            var connection = ActivityConnectionGeneration;
            long started = 0, sequence = 0, revision = 0;
            var fence = new ActivityRequestFence(_activitiesScopeGate, request =>
            {
                CheckTransportOwner();
                current();
                RequireActivityOutbound(organization);
                if (CommunityClient.IsNativeActivityNamesRequest(request)) return;
                started = _activityClock.GetTimestamp();
                if (!afterNativeWrite) TakeActivityReadSlot(_activityReadBudget, _activityClock, started);
                sequence = ++_activityReadSequence;
                revision = _activityAuthorityRevision;
            });

            void CheckTransportOwner()
            {
                token.ThrowIfCancellationRequested();
                RequireActivityTransportOwner(context, generation, connection, session);
            }

            try
            {
                var read = await client.ReadOrganizationActivitiesAsync(session.AccessToken, CheckTransportOwner, fence, token, history,
                    organization is { Type: "COMMUNITY" } community ? community.Id : null,
                    (id, subject) => host.FindActivityAuthorProfileReference(context, generation, id, subject));
                var going = IsActivityEventGoing(history);
                if (going && (organization is not { } goingScope || !ActivityEventGoingMatches(read, history!, goingScope)))
                    throw new AccountBridgeHostException(ActivitiesClosed, retryable: true);
                if (!going && history is not null && organization is { } historyScope &&
                    read.GetProperty("organizations").EnumerateArray()
                        .Any(row => !ActivityOrganizationMatches(row, historyScope.Type, historyScope.Id)))
                    throw new AccountBridgeHostException(ActivitiesClosed, retryable: true);
                lock (_activitiesScopeGate)
                {
                    CheckTransportOwner();
                    current();
                    if (going) read = WrapActivityEventGoing(read);
                    ApplyActivityRead(context, generation, connection, read, revision, started, sequence,
                        history is not null, going, confirmation, organization, applyConfirmation, requireLatest);
                    if (history is null && !afterNativeWrite) RecordActivityMainRead(started);
                }
                return read;
            }
            catch (AccountBridgeHostException error) when (error.HttpStatus is not null)
            {
                lock (_activitiesScopeGate)
                {
                    RequireActivitySessionOwner(context, generation, session);
                    if (GlobalFailure(error, mainRead: true) is not null || connection == ActivityConnectionGeneration)
                        ObserveActivityAuthorityFailure(error, organization, session, mainRead: true);
                }
                throw;
            }
        }

        private bool IsCurrentActivityRead(BridgeAccountContext context, long generation, long connection) =>
            IsActivitiesOwner(context, generation) && ActivityConnectionGeneration == connection;

        private long _activityReminderConnection;

        private void ResetRemindersForActivityConnection(long connection)
        {
            if (_activityReminderConnection == connection) return;
            _activityReminderConnection = connection;
            _activityReminders?.Reset(keepSkipped: true);
        }

        private void ObserveActivityReminderSnapshot(BridgeAccountContext context, long generation, long connection,
            JsonElement read, long started)
        {
            if (_activityReminders is not { } scheduler || _activityReminderBusinessCurrent?.Invoke() != true) return;
            ResetRemindersForActivityConnection(connection);
            // The versioned activity response confirms access. Realtime v1
            // ready/resumed alone does not grant activity or membership access.
            var rows = ReadActivityReminderPolls(read, started);
            if (rows.Length == 0) { scheduler.Reset(keepSkipped: true); return; }

            bool IsCurrent() => _activityGlobalBlock is null && IsCurrentActivityRead(context, generation, connection) && host.GameplayTimeContext == context &&
                _activityReminderBusinessCurrent?.Invoke() == true;
            scheduler.Observe(context, generation, rows, IsCurrent, async token =>
            {
                void CheckOwner()
                {
                    token.ThrowIfCancellationRequested();
                    if (!IsCurrent()) throw new OperationCanceledException(token);
                }
                CheckOwner();
                var session = await host.ReadDirectRelaySessionAsync(context, token);
                if (session.Scm is null) throw new OperationCanceledException(token);
                void Current()
                {
                    CheckOwner();
                    RequireSameRelaySession(session, host.RequireRelaySession(context));
                }
                var requested = _activityClock.GetTimestamp();
                var confirmed = await ReadActivitiesAsync(context, generation, session, Current, token, confirmation: true);
                Current();
                return ReadActivityReminderPolls(confirmed, requested);
            });
        }

        private ActivityReminderPoll[] ReadActivityReminderPolls(JsonElement read, long started)
        {
            var now = _activityClock.GetUtcNow();
            var elapsed = _activityClock.GetElapsedTime(started);
            var result = new List<ActivityReminderPoll>();
            foreach (var organization in read.GetProperty("organizations").EnumerateArray())
            {
                var polls = organization.GetProperty("polls");
                var events = organization.GetProperty("events");
                if (polls.GetArrayLength() == 0 && events.GetArrayLength() == 0) continue;
                var serverTime = organization.GetProperty("serverTime").GetDateTimeOffset();
                var scopeType = organization.GetProperty("scopeType").GetString()!;
                var scopeId = organization.GetProperty("scopeId").GetString()!;
                foreach (var row in events.EnumerateArray())
                {
                    // Only a viewer going to a scheduled, not yet started event is reminded, once, 30 minutes before.
                    var start = row.GetProperty("startsAt").GetDateTimeOffset();
                    var untilStart = start - serverTime;
                    var canRemind = untilStart > elapsed && untilStart <= TimeSpan.FromDays(7) &&
                        row.GetProperty("status").ValueEquals("SCHEDULED") &&
                        row.GetProperty("viewerResponse") is { ValueKind: JsonValueKind.String } response && response.ValueEquals("GOING");
                    result.Add(new(new(scopeType, scopeId, row.GetProperty("eventId").GetString()!, Event: true),
                        canRemind ? now + (untilStart - elapsed) : now, started, untilStart, canRemind, start,
                        row.GetProperty("title").GetString()));
                }
                foreach (var poll in polls.EnumerateArray())
                {
                    var remainingAtRequest = poll.GetProperty("closesAt").GetDateTimeOffset() - serverTime;
                    var canRemind = remainingAtRequest > elapsed && remainingAtRequest <= TimeSpan.FromDays(7) &&
                        poll.GetProperty("status").ValueEquals("OPEN") && !poll.GetProperty("viewerHasVoted").GetBoolean() &&
                        poll.GetProperty("canVote").GetBoolean();
                    result.Add(new(new(scopeType, scopeId, poll.GetProperty("pollId").GetString()!),
                        canRemind ? now + (remainingAtRequest - elapsed) : now, started, remainingAtRequest, canRemind));
                }
            }
            return result.ToArray();
        }

        public async Task<object> ActivityReminderAsync(BridgeAccountContext context, JsonElement payload, bool save,
            CancellationToken token)
        {
            var schedule = payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("kind", out var kind) &&
                kind.ValueKind == JsonValueKind.String && kind.ValueEquals("event");
            string[] required = [.. save ? new[] { "enabled" } : [], "scopeRef", schedule ? "eventId" : "pollId"];
            // A schedule write may carry the client's operation ID; the preference is local and idempotent.
            CheckActivitiesFields(payload, required, schedule ? (save ? ["kind", "operationId"] : ["kind"]) : ["kind"]);
            if (payload.TryGetProperty("kind", out kind) &&
                (kind.ValueKind != JsonValueKind.String || !kind.ValueEquals(schedule ? "event" : "poll")))
                throw InvalidActivitiesRequest();
            var operationId = payload.TryGetProperty("operationId", out _) ? ActivityOperationId(payload) : null;
            var generation = host.Generation;
            RequireActivitiesOwner(context, generation);
            var scope = RequireActivitiesScope(context, generation, payload);
            var connection = ActivityConnectionGeneration;
            var pollId = schedule ? ActivitiesText(payload, "eventId", 128) : ActivitiesText(payload, "pollId", 36);
            if (schedule ? !Communities.CommunityClient.ActivityEventId(pollId) : !Communities.CommunityClient.ActivityPollId(pollId))
                throw InvalidActivitiesRequest();
            bool? enabled = null;
            if (save)
            {
                var value = payload.GetProperty("enabled");
                if (value.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw InvalidActivitiesRequest();
                enabled = value.GetBoolean();
            }
            var key = new ActivityReminderKey(scope.Type, scope.Id, pollId, schedule);
            bool? preference = null;
            DateTimeOffset? remindedAt = null;
            lock (_activitiesScopeGate)
            {
                RequireActivitiesOwner(context, generation);
                if (!ReferenceEquals(scope, _activitiesScope) || !IsCurrentActivityRead(context, generation, connection))
                    throw StaleActivitiesScope();
                if (!save && _activityReminders?.ReadReminder(context, generation, key) is { } state)
                    (preference, remindedAt) = (state.Enabled, state.RemindedAt);
                else if (ActivityBlock(scope.Organization) is not null ||
                    _activityReminders?.IsVisible(context, generation, key) != true) throw ReminderUnavailable();
            }
            if (enabled is { } valueToSave)
            {
                var session = await host.ReadDirectRelaySessionAsync(context, token);
                if (session.Scm is null) throw ReminderUnavailable();
                void Current() => RequireCurrentActivitiesScope(scope, session, connection);
                try
                {
                    await ReadActivitiesAsync(context, generation, session, Current, token, organization: scope.Organization,
                        confirmation: true,
                        applyConfirmation: (read, started) =>
                        {
                            if (ReadActivityReminderPolls(read, started).Any(row => row.Key == key))
                                preference = _activityReminders?.SavePreference(context, generation, key, valueToSave);
                            else _activityReminders?.Invalidate(key, context, generation);
                        });
                }
                catch (AccountBridgeHostException error) when (error.HttpStatus is not null ||
                    error.Code is ActivitiesClosed or ActivitiesUnsupported or ActivitiesAccountInvalid or ActivitiesOrganizationRevoked)
                { throw ReminderUnavailable(); }
                if (preference is null) throw ReminderUnavailable();
                lock (_activitiesScopeGate)
                    remindedAt = _activityReminders?.ReadReminder(context, generation, key)?.RemindedAt;
            }
            if (!schedule)
                return new
                {
                    schemaVersion = 1, pollId, enabled = preference ?? true, available = preference is not null,
                    delivery = "clientRunningOnly"
                };
            // The settings switch is read on every call; when it is off no schedule reminder is presented.
            var globalEnabled = _activityReminders?.EventsEnabled() ?? host._activityReminderConfiguration?.EventRemindersEnabled() ?? true;
            var reply = new Dictionary<string, object?>(StringComparer.Ordinal)
            {
                ["schemaVersion"] = 1, ["kind"] = "event", ["eventId"] = pollId, ["enabled"] = preference ?? true,
                ["available"] = preference is not null, ["globalEnabled"] = globalEnabled, ["delivery"] = "clientRunningOnly"
            };
            if (remindedAt is { } reminded)
                reply["remindedAt"] = reminded.UtcDateTime.ToString("O", System.Globalization.CultureInfo.InvariantCulture);
            if (operationId is not null) reply["operationId"] = operationId;
            return reply;
        }

        private static AccountBridgeHostException ReminderUnavailable() => new("activities.reminderUnavailable");

    }
}
