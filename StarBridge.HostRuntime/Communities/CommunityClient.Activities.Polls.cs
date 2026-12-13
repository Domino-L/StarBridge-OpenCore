using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    internal static bool ActivityPollId(string? value) =>
        Guid.TryParseExact(value, "D", out var id) && id.ToString("D") == value;

    internal static string ActivityHistoryQuery(string type, string id, DateTimeOffset createdAt, string pollId) =>
        "?scopeType=" + Uri.EscapeDataString(type) + "&scopeId=" + Uri.EscapeDataString(id) +
        "&createdAt=" + Uri.EscapeDataString(createdAt.UtcDateTime.ToString("O", CultureInfo.InvariantCulture)) +
        "&pollId=" + Uri.EscapeDataString(pollId);

    internal static void ValidateActivityPollCommand(string action, JsonElement command)
    {
        if (command.GetRawText().Length > 16 * 1024) throw Invalid();
        if (action == "create")
        {
            RequireActivityFields(command, ["kind", "title", "closesAt", "options"], ["selectionMode", "visibility"]);
            var kind = Text(command, "kind", 16);
            var options = Rows(command, "options", 6);
            if (kind is not ("STANDARD" or "SCHEDULE") || options.Length < 2 ||
                string.IsNullOrWhiteSpace(Text(command, "title", 400)) ||
                !ActivityUtc(command, "closesAt") ||
                command.TryGetProperty("selectionMode", out var mode) && mode.GetString() is not ("SINGLE" or "MULTIPLE") ||
                command.TryGetProperty("visibility", out var visibility) && visibility.GetString() is not ("COUNTS_ONLY" or "NAMES"))
                throw Invalid();
            foreach (var option in options)
            {
                if (kind == "STANDARD")
                {
                    RequireActivityFields(option, ["label"], []);
                    if (string.IsNullOrWhiteSpace(Text(option, "label", 400))) throw Invalid();
                }
                else
                {
                    RequireActivityFields(option, ["startsAt", "endsAt", "timeZone"], []);
                    if (!ActivityUtc(option, "startsAt") || !ActivityUtc(option, "endsAt") ||
                        string.IsNullOrWhiteSpace(Text(option, "timeZone", 128))) throw Invalid();
                }
            }
            return;
        }

        var ballot = action == "ballot";
        RequireActivityFields(command, ballot ? ["pollId", "optionIds", "expectedBallotRevision"] :
            ["pollId", "expectedPollRevision"], []);
        if (!ActivityPollId(Text(command, "pollId", 36))) throw Invalid();
        if (ballot)
        {
            var revision = command.GetProperty("expectedBallotRevision");
            var choices = Rows(command, "optionIds", 6);
            if ((revision.ValueKind != JsonValueKind.Null && !PositiveRevision(revision)) ||
                choices.Length == 0 || choices.Any(option => option.ValueKind != JsonValueKind.String ||
                    string.IsNullOrWhiteSpace(option.GetString()) || option.GetString()!.Length > 128) ||
                choices.Select(option => option.GetString()).Distinct(StringComparer.Ordinal).Count() != choices.Length)
                throw Invalid();
        }
        else if (!PositiveRevision(command.GetProperty("expectedPollRevision"))) throw Invalid();
    }

    internal Task<JsonElement> WriteActivityPollAsync(string bearer, string action, string type, string id,
        string operationId, JsonElement command, Action current, ActivityRequestFence fence, CancellationToken token) =>
        SendActivitiesAsync(bearer, (ActivityResourceBaseUri is null ? ActivitiesPath : NativeActivitiesPath) + "/polls/" + action,
            new { schemaVersion = 1, scope = new { scopeType = type, scopeId = id }, operationId, command }, current, fence, token,
            row =>
            {
                RequireActivityFields(row, ["schemaVersion", "scope", "operationId", "pollId", "pollRevision", "status"],
                    ["ballotRevision"]);
                var scope = row.GetProperty("scope");
                RequireActivityFields(scope, ["scopeType", "scopeId"], []);
                var pollId = Text(row, "pollId", 36);
                var revision = row.GetProperty("pollRevision");
                var ballot = row.TryGetProperty("ballotRevision", out var version) ? version : default;
                var status = action switch { "end" => "ENDED", "delete" => "DELETED", _ => "OPEN" };
                if (Text(row, "operationId", 128) != operationId || Text(scope, "scopeType", 16) != type ||
                    Text(scope, "scopeId", 256) != id || !ActivityPollId(pollId) || !PositiveRevision(revision) ||
                    (action == "create" ? revision.GetInt64() != 1 : !command.GetProperty("pollId").ValueEquals(pollId)) ||
                    (action == "ballot" ? !PositiveRevision(ballot) :
                        ballot.ValueKind is not (JsonValueKind.Null or JsonValueKind.Undefined)) ||
                    Text(row, "status", 16) != status) throw Invalid();
            }, pollWrite: true);

    private static void ValidateActivityRead(JsonElement row, bool native)
    {
        RequireActivityFields(row, ["schemaVersion", "complete", "organizations"], ["features", "activitySource"]);
        _ = OfficialRoleFlag(row.GetProperty("complete"));
        ValidateActivityFeatures(row);
        var seen = new HashSet<(string, string)>();
        foreach (var organization in Rows(row, "organizations", 8192))
        {
            RequireActivityFields(organization, ["scopeType", "scopeId", "viewerCapabilities", "polls", "events"],
                ["serverTime", "nextPollHistory", "timeZone", "timeZoneOffsetMinutes", "nextEventHistory", "announcementDays"]);
            var type = Text(organization, "scopeType", 16);
            var id = Text(organization, "scopeId", 256);
            if (type is not ("OFFICIAL_FLEET" or "COMMUNITY") || string.IsNullOrWhiteSpace(id) || !seen.Add((type, id)))
                throw Invalid();
            var permissions = organization.GetProperty("viewerCapabilities");
            RequireOfficialAnnouncementObject(permissions, "canCreatePoll", "canCreateEvent");
            _ = OfficialRoleFlag(permissions.GetProperty("canCreatePoll"));
            _ = OfficialRoleFlag(permissions.GetProperty("canCreateEvent"));
            var allowProfileReferences = native && type == "OFFICIAL_FLEET";
            ValidateActivityEventOrganization(organization, MainReadEvents, allowProfileReferences);
            var polls = Rows(organization, "polls", 60);
            if (polls.Length > 0) _ = organization.GetProperty("serverTime").GetDateTimeOffset();
            var pollIds = new HashSet<string>(StringComparer.Ordinal);
            foreach (var poll in polls)
            {
                ValidateActivityProfileReference(poll, "authorRef", "authorDisplayName", allowProfileReferences);
                if (poll.TryGetProperty("cancelledByRef", out _) || poll.TryGetProperty("authorAccountId", out _)) throw Invalid();
                var pollId = Text(poll, "pollId", 36);
                if (!ActivityPollId(pollId) || !pollIds.Add(pollId) ||
                    !PositiveRevision(poll.GetProperty("pollRevision")) ||
                    Text(poll, "status", 16) is not ("OPEN" or "CLOSED" or "ENDED"))
                    throw Invalid();
                _ = poll.GetProperty("closesAt").GetDateTimeOffset();
                _ = OfficialRoleFlag(poll.GetProperty("viewerHasVoted"));
                _ = OfficialRoleFlag(poll.GetProperty("canVote"));
                if (poll.TryGetProperty("convertedEventId", out var converted) && converted.ValueKind != JsonValueKind.Null &&
                    !ActivityEventId(converted.GetString())) throw Invalid();
            }
            if (organization.TryGetProperty("nextPollHistory", out var cursor) && cursor.ValueKind != JsonValueKind.Null)
            {
                RequireActivityFields(cursor, ["createdAt", "pollId"], []);
                _ = cursor.GetProperty("createdAt").GetDateTimeOffset();
                if (!ActivityPollId(Text(cursor, "pollId", 36))) throw Invalid();
            }
        }
    }

    private static bool PositiveRevision(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out var revision) && revision > 0;

    private static bool ActivityUtc(JsonElement row, string key)
    {
        var value = row.GetProperty(key);
        return value.ValueKind == JsonValueKind.String && value.GetString()!.EndsWith('Z') && value.TryGetDateTimeOffset(out _);
    }

    private static void RequireActivityFields(JsonElement row, string[] required, string[] optional)
    {
        if (row.ValueKind != JsonValueKind.Object) throw Invalid();
        var fields = row.EnumerateObject().Select(field => field.Name).ToArray();
        if (fields.Distinct(StringComparer.Ordinal).Count() != fields.Length ||
            required.Any(field => !fields.Contains(field)) ||
            fields.Any(field => !required.Contains(field) && !optional.Contains(field))) throw Invalid();
    }
}
