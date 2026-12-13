using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        private delegate Task<JsonElement> ActivityWriteTransport(CommunityClient client, string bearer, ActivitiesScope scope,
            Action current, ActivityRequestFence fence, CancellationToken token);

        // pollId or eventId names the existing target for failure handling. A create has neither.
        private sealed record ActivityWriteIntent(string OperationId, ActivityWriteTransport Send, string? PollId, string? EventId,
            bool InvalidatesReminder, bool Event);

        public Task<object> WriteActivityPollAsync(BridgeAccountContext context, JsonElement payload,
            string action, CancellationToken token)
        {
            CheckActivitiesFields(payload, ["scopeRef", "command"], "operationId");
            if (action is not ("create" or "ballot" or "end" or "delete")) throw InvalidActivitiesRequest();
            var command = payload.GetProperty("command");
            try { CommunityClient.ValidateActivityPollCommand(action, command); }
            catch (Exception error) when (error is AccountBridgeHostException or InvalidOperationException or KeyNotFoundException)
            { throw InvalidActivitiesRequest(); }
            var operationId = payload.TryGetProperty("operationId", out _) ? ActivityOperationId(payload) : Guid.NewGuid().ToString("N");
            return WriteActivityAsync(context, payload, new(operationId,
                (client, bearer, scope, current, fence, ct) => client.WriteActivityPollAsync(bearer, action, scope.Type, scope.Id,
                    operationId, command, current, fence, ct),
                command.TryGetProperty("pollId", out var pollId) ? pollId.GetString() : null, null,
                InvalidatesReminder: action != "create", Event: false), token);
        }

        public Task<object> WriteActivityEventAsync(BridgeAccountContext context, JsonElement payload,
            string action, CancellationToken token)
        {
            CheckActivitiesFields(payload, ["scopeRef", "command", "operationId"]);
            if (action is not ("create" or "signup" or "update" or "cancel" or "delete")) throw InvalidActivitiesRequest();
            var command = payload.GetProperty("command");
            try { CommunityClient.ValidateActivityEventCommand(action, command); }
            catch (Exception error) when (error is AccountBridgeHostException or InvalidOperationException or KeyNotFoundException)
            { throw InvalidActivitiesRequest(); }
            var operationId = ActivityOperationId(payload);
            return WriteActivityAsync(context, payload, new(operationId,
                (client, bearer, scope, current, fence, ct) => client.WriteActivityEventAsync(bearer, action, scope.Type, scope.Id,
                    operationId, command, current, fence, ct),
                null, command.TryGetProperty("eventId", out var eventId) ? eventId.GetString() : null,
                InvalidatesReminder: action != "create", Event: true), token);
        }

        private static string ActivityOperationId(JsonElement payload)
        {
            var operationId = ActivitiesText(payload, "operationId", 128);
            if (operationId.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or '_'))) throw InvalidActivitiesRequest();
            return operationId;
        }

        private async Task<object> WriteActivityAsync(BridgeAccountContext context, JsonElement payload, ActivityWriteIntent intent,
            CancellationToken token)
        {
            var generation = host.Generation;
            RequireActivitiesOwner(context, generation);
            var scope = RequireActivitiesScope(context, generation, payload);
            var (connection, _) = CaptureActivityRequest(scope);
            var session = await host.ReadDirectRelaySessionAsync(context, token);
            if (session.Scm is null) throw new AccountBridgeHostException("activities.unauthenticated");
            var client = host._communities ?? throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
            void TransportOwner() => RequireActivityTransportOwner(context, generation, connection, session);
            void Current() => RequireCurrentActivitiesScope(scope, session, connection);
            var fence = ActivityOutboundFence(scope.Organization, Current);

            JsonElement receipt;
            try
            {
                token.ThrowIfCancellationRequested();
                Current();
                // Once handed to the HTTP transport, only its receipt or a later read can prove the outcome.
                receipt = await intent.Send(client, session.AccessToken, scope, TransportOwner, fence, token);
            }
            catch (AccountBridgeHostException error)
            {
                if (client.ActivityResourceBaseUri is not null && (error.Code == ActivityBridgeErrors.ResultUnknown ||
                    ActivityBridgeErrors.ReadDetails(error)?.NativeWriteReplayed == true) &&
                    !token.IsCancellationRequested)
                {
                    try
                    {
                        await ReadActivitiesAsync(scope.Owner, scope.Generation, session, Current, token,
                            organization: scope.Organization, afterNativeWrite: true);
                    }
                    catch (AccountBridgeHostException) { Current(); }
                }
                ObserveScopedActivityFailure(scope, session, TransportOwner, error, intent.PollId, intent.EventId);
                if (GlobalFailure(error, mainRead: false) is null) Current();
                if (error.Code is ActivityBridgeErrors.ResultUnknown or ActivityBridgeErrors.NotStarted or
                    ActivityBridgeErrors.RolledBack or ActivityBridgeErrors.RateLimited)
                    ActivityBridgeErrors.Details(error).OperationId = intent.OperationId;
                throw;
            }
            catch
            {
                Current();
                throw;
            }

            Current();
            lock (_activitiesScopeGate)
            {
                Current();
                _activityReadApplied = _activityReadSequence;
                if (intent.InvalidatesReminder && ActivityBlock(scope.Organization) is null)
                    _activityReminders?.Invalidate(intent.Event
                        ? new(scope.Type, scope.Id, receipt.GetProperty("eventId").GetString()!, Event: true)
                        : new(scope.Type, scope.Id, receipt.GetProperty("pollId").GetString()!), context, generation);
            }
            host.PublishActivityInboxChanged(generation, host.InboxPushHealthy);

            JsonElement? activities = null;
            string? refreshError = null;
            int? retryAfterSeconds = null;
            try
            {
                var read = await ReadActivitiesAsync(scope.Owner, scope.Generation, session, Current, token,
                    organization: scope.Organization, afterNativeWrite: client.ActivityResourceBaseUri is not null);
                Current();
                var rows = read.GetProperty("organizations").EnumerateArray()
                    .Where(row => ActivityOrganizationMatches(row, scope.Type, scope.Id)).ToArray();
                activities = read.TryGetProperty("features", out var features)
                    ? BridgePayload.From(new { schemaVersion = 1, complete = read.GetProperty("complete").GetBoolean(), features, organizations = rows })
                    : BridgePayload.From(new { schemaVersion = 1, complete = read.GetProperty("complete").GetBoolean(), organizations = rows });
            }
            catch (AccountBridgeHostException error)
            {
                refreshError = error.Code;
                retryAfterSeconds = ActivityBridgeErrors.ReadDetails(error)?.RetryAfterSeconds;
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { refreshError = "activities.unavailable"; }
            Current();
            if (!intent.Event) return new { schemaVersion = 1, receipt, activities, refreshError, retryAfterSeconds };
            // The client reads the schedule receipt at the top level, beside the refreshed projection.
            var reply = new Dictionary<string, object?>(StringComparer.Ordinal)
            {
                ["schemaVersion"] = 1, ["receipt"] = receipt, ["operationId"] = intent.OperationId,
                ["eventId"] = receipt.GetProperty("eventId").GetString(), ["eventRevision"] = receipt.GetProperty("eventRevision").GetInt64(),
                ["status"] = receipt.GetProperty("status").GetString(), ["activities"] = activities,
                ["refreshError"] = refreshError, ["retryAfterSeconds"] = retryAfterSeconds
            };
            if (receipt.TryGetProperty("signupRevision", out var signup)) reply["signupRevision"] = signup.GetInt64();
            return reply;
        }

        internal static bool ActivityOrganizationMatches(JsonElement row, string type, string id) =>
            row.GetProperty("scopeType").ValueEquals(type) && row.GetProperty("scopeId").ValueEquals(id);
    }
}
