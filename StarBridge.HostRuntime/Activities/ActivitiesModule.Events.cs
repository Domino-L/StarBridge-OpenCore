using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed partial class ActivitiesModule
    {
        private const int RememberedEventLimit = 512;
        // Rows already projected to this attachment. A going-list page carries names only and is shown inside its row.
        private readonly Dictionary<(ActivityOrganization Organization, string EventId), JsonElement> _activityEventRows = [];

        private static string ActivityEventHistoryCursor(JsonElement cursor, string type, string id)
        {
            if (cursor.ValueKind != JsonValueKind.Object) throw InvalidActivitiesRequest();
            if (!cursor.EnumerateObject().Any()) return CommunityClient.ActivityEventHistoryQuery(type, id, null, null);
            if (cursor.EnumerateObject().Count() != 2 ||
                !cursor.TryGetProperty("startsAt", out var startsAt) || startsAt.ValueKind != JsonValueKind.String ||
                !startsAt.GetString()!.EndsWith('Z') || !startsAt.TryGetDateTimeOffset(out var time) ||
                !cursor.TryGetProperty("eventId", out var eventId) || eventId.ValueKind != JsonValueKind.String ||
                !CommunityClient.ActivityEventId(eventId.GetString()))
                throw InvalidActivitiesRequest();
            return CommunityClient.ActivityEventHistoryQuery(type, id, time, eventId.GetString());
        }

        private static string ActivityEventGoingCursor(JsonElement cursor, string type, string id)
        {
            if (cursor.ValueKind != JsonValueKind.Object ||
                cursor.EnumerateObject().Any(field => !field.NameEquals("eventId") && !field.NameEquals("afterAccountId")) ||
                !cursor.TryGetProperty("eventId", out var eventId) || eventId.ValueKind != JsonValueKind.String ||
                !CommunityClient.ActivityEventId(eventId.GetString()))
                throw InvalidActivitiesRequest();
            string? after = null;
            if (cursor.TryGetProperty("afterAccountId", out var next))
            {
                if (next.ValueKind != JsonValueKind.String || !CommunityClient.ActivityGoingCursor(next.GetString()))
                    throw InvalidActivitiesRequest();
                after = next.GetString();
            }
            return CommunityClient.ActivityEventGoingQuery(type, id, eventId.GetString()!, after);
        }

        private static bool IsActivityEventGoing(string? history) =>
            history?.StartsWith(CommunityClient.ActivityEventGoingSuffix + "?", StringComparison.Ordinal) == true;

        private static bool ActivityEventGoingMatches(JsonElement going, string history, ActivityOrganization organization)
        {
            var eventId = going.GetProperty("eventId").GetString()!;
            var marker = "&eventId=" + Uri.EscapeDataString(eventId);
            var at = history.IndexOf(marker, StringComparison.Ordinal);
            return ActivityOrganization.From(going) == organization && at > 0 &&
                (at + marker.Length == history.Length || history[at + marker.Length] == '&');
        }

        // Held under the activity gate after the page passed its authority and sequence checks.
        private void RememberActivityEvents(JsonElement read)
        {
            foreach (var organization in read.GetProperty("organizations").EnumerateArray())
            {
                if (!organization.TryGetProperty("events", out var events)) continue;
                var scope = ActivityOrganization.From(organization);
                foreach (var row in events.EnumerateArray())
                {
                    if (_activityEventRows.Count >= RememberedEventLimit) _activityEventRows.Clear();
                    _activityEventRows[(scope, row.GetProperty("eventId").GetString()!)] = row.Clone();
                }
            }
        }

        // The client reads every schedule row through one shape, so the page is returned inside its known row.
        private JsonElement WrapActivityEventGoing(JsonElement going)
        {
            var organization = ActivityOrganization.From(going);
            var eventId = going.GetProperty("eventId").GetString()!;
            var events = new JsonArray();
            if (_activityEventRows.TryGetValue((organization, eventId), out var known))
            {
                var row = JsonNode.Parse(known.GetRawText())!.AsObject();
                foreach (var field in new[] { "goingDisplayNames", "goingAccountsComplete", "goingNamesComplete" })
                    row[field] = JsonNode.Parse(going.GetProperty(field).GetRawText());
                row.Remove("nextGoingAfter");
                if (going.GetProperty("nextGoingAfter").ValueKind == JsonValueKind.String)
                    row["nextGoingAfter"] = going.GetProperty("nextGoingAfter").GetString();
                events.Add(row);
            }
            var page = new JsonObject
            {
                ["schemaVersion"] = 1, ["complete"] = true,
                ["activitySource"] = going.GetProperty("activitySource").GetString(),
                ["organizations"] = new JsonArray(new JsonObject
                {
                    ["scopeType"] = organization.Type, ["scopeId"] = organization.Id, ["events"] = events
                })
            };
            return JsonSerializer.SerializeToElement(page);
        }

        private void ForgetActivityEvents() => _activityEventRows.Clear();

        private async Task<object> ResolveActivityEventNotificationAsync(BridgeAccountContext context, long generation,
            RelayRequestSession session, ActivityNoticeTarget target, string eventId, Action current, CancellationToken token)
        {
            object Result(string status) => new
            {
                schemaVersion = 1, status, scopeType = target.Organization.Type, scopeId = target.Organization.Id, eventId
            };
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
            budget.CancelAfter(TimeSpan.FromSeconds(12));
            var seen = new HashSet<string>(StringComparer.Ordinal);
            string? history = null;
            try
            {
                do
                {
                    current();
                    var page = await ReadActivitiesAsync(context, generation, session, current, budget.Token,
                        history, target.Organization, requireLatest: true);
                    current();
                    // Without the schedule feature the relay cannot show the row, whatever its state.
                    if (history is null && !ActivityEventsFeature(page)) return Result("eventVisibilityUnavailable");
                    var organization = page.GetProperty("organizations").EnumerateArray()
                        .FirstOrDefault(row => ActivityOrganizationMatches(row, target.Organization.Type, target.Organization.Id));
                    var complete = page.GetProperty("complete").GetBoolean();
                    if (organization.ValueKind == JsonValueKind.Undefined)
                        return Result(complete ? "organizationUnavailable" : "eventVisibilityUnavailable");
                    var row = organization.GetProperty("events").EnumerateArray()
                        .FirstOrDefault(row => row.GetProperty("eventId").ValueEquals(eventId));
                    if (row.ValueKind != JsonValueKind.Undefined)
                    {
                        if (!SafeActivityNoticeEvent(row)) return Result("eventVisibilityUnavailable");
                        // A notice opens the details only; it never carries a going-list cursor.
                        var shown = JsonSerializer.SerializeToNode(row)!.AsObject();
                        shown.Remove("nextGoingAfter");
                        return new
                        {
                            schemaVersion = 1, status = "available", scopeType = target.Organization.Type,
                            scopeId = target.Organization.Id, eventId, @event = shown
                        };
                    }
                    if (history is null) history = CommunityClient.ActivityEventHistoryQuery(target.Organization.Type,
                        target.Organization.Id, null, null);
                    else if (!organization.TryGetProperty("nextEventHistory", out var cursor) || cursor.ValueKind == JsonValueKind.Null)
                        return Result(complete ? "eventUnavailable" : "eventVisibilityUnavailable");
                    else history = ActivityEventHistoryCursor(cursor, target.Organization.Type, target.Organization.Id);
                } while (seen.Add(history));
                return Result("eventVisibilityUnavailable");
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                current();
                return Result("readTimeout");
            }
            catch (AccountBridgeHostException error) when (error.Code == "activities.readBudgetExceeded")
            {
                current();
                return Result("readBudgetExceeded");
            }
            catch (AccountBridgeHostException error) when (error.Code is ActivityBridgeErrors.EventsUnavailable ||
                error.Code == ActivitiesClosed && error.HttpStatus is null && _activityGlobalBlock is null)
            {
                current();
                return Result("eventVisibilityUnavailable");
            }
        }

        private static bool SafeActivityNoticeEvent(JsonElement row)
        {
            // Relay attendee cursors are encrypted base64url. Reject a row with a raw or unrecognized cursor.
            if (row.TryGetProperty("nextGoingAfter", out var cursor) && cursor.ValueKind == JsonValueKind.String &&
                !Communities.CommunityClient.ActivityGoingCursor(cursor.GetString())) return false;

            foreach (var field in row.EnumerateObject())
            {
                if (field.Value.ValueKind != JsonValueKind.String) continue;
                var text = field.Value.GetString()!;
                if (ContainsAccountIdPrefix(text)) return false;
                if (field.Name is "title" or "location" or "notes" or "authorDisplayName" or "cancelledByDisplayName" &&
                    LooksLikeAccountId(text))
                    return false;
            }

            return !row.GetProperty("goingDisplayNames").EnumerateArray().Any(name => LooksLikeAccountId(name.GetString()!));
        }

        private static bool LooksLikeAccountId(string value)
        {
            value = value.Trim();
            return ContainsAccountIdPrefix(value) || value.Length > 0 && value.All(char.IsAsciiDigit) ||
                Guid.TryParse(value, out _) || value.Length == 64 && value.All(char.IsAsciiHexDigit);
        }

        private static bool ContainsAccountIdPrefix(string value) =>
            value.Contains("account:", StringComparison.OrdinalIgnoreCase) ||
            value.Contains("scm-v1:", StringComparison.OrdinalIgnoreCase);

        private static bool ActivityEventsFeature(JsonElement read) =>
            read.TryGetProperty("features", out var features) &&
            features.EnumerateArray().Any(feature => feature.ValueEquals("events"));
    }
}
