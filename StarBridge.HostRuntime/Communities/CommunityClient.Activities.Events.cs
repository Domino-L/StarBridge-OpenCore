using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    internal const string ActivityEventHistorySuffix = "/events/history";
    internal const string ActivityEventGoingSuffix = "/events/going";
    private const int MainReadEvents = 30;
    private const int HistoryEvents = 50;
    private const int RowGoingNames = 3;
    private const int PageGoingNames = 100;

    // Old relays ignore this header; a relay with schedules enabled only returns them when it is present.
    internal static void RequestActivityEvents(HttpRequestMessage request) =>
        request.Headers.Add("X-StarBridge-Activities-Events", "1");

    // Java schedule IDs are canonical UUIDs, like poll IDs. Nothing account-shaped (no ':' at all) passes.
    internal static bool ActivityEventId(string? value) => ActivityPollId(value);

    internal static bool ActivityEventCursor(string? value) =>
        value is { Length: > 0 and <= 512 } && value == value.Trim() && !value.Any(char.IsControl);

    // The relay encrypts the going-list cursor (Java uses an account ID): 12-byte nonce + 16-byte tag + the
    // 71-byte "scm-v1:<64 hex>" subject = 99 bytes = exactly 132 Base64URL characters. Only that shape is
    // forwarded; anything else (a raw or merely encoded account ID included) rejects the whole reply.
    internal const int GoingCursorLength = 132;

    internal static bool ActivityGoingCursor(string? value)
    {
        if (value is not { Length: GoingCursorLength } ||
            !value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_')) return false;
        try { return Convert.FromBase64String(value.Replace('-', '+').Replace('_', '/')).Length == 99; }
        catch (FormatException) { return false; }
    }

    // True only for the relay's JSON {"code":"ACTIVITY_EVENT_NOT_FOUND",...}; an unmapped route (schedules off)
    // or anything unreadable counts as "schedules unavailable".
    private static async Task<bool> EventPageNotFoundAsync(HttpResponseMessage response, CancellationToken token)
    {
        try
        {
            if (response.Content.Headers.ContentLength is > 4096) return false;
            var bytes = await response.Content.ReadAsByteArrayAsync(token);
            if (bytes.Length is 0 or > 4096) return false;
            using var body = JsonDocument.Parse(bytes);
            return body.RootElement.ValueKind == JsonValueKind.Object &&
                body.RootElement.TryGetProperty("code", out var code) && code.ValueKind == JsonValueKind.String &&
                code.ValueEquals("ACTIVITY_EVENT_NOT_FOUND");
        }
        catch (Exception error) when (error is JsonException or HttpRequestException or IOException) { return false; }
    }

    internal static string ActivityEventHistoryQuery(string type, string id, DateTimeOffset? startsAt, string? eventId) =>
        ActivityEventHistorySuffix + "?scopeType=" + Uri.EscapeDataString(type) + "&scopeId=" + Uri.EscapeDataString(id) +
        (startsAt is { } time && eventId is not null
            ? "&startsAt=" + Uri.EscapeDataString(time.UtcDateTime.ToString("O", CultureInfo.InvariantCulture)) +
                "&eventId=" + Uri.EscapeDataString(eventId)
            : "");

    internal static string ActivityEventGoingQuery(string type, string id, string eventId, string? afterAccountId) =>
        ActivityEventGoingSuffix + "?scopeType=" + Uri.EscapeDataString(type) + "&scopeId=" + Uri.EscapeDataString(id) +
        "&eventId=" + Uri.EscapeDataString(eventId) +
        (afterAccountId is null ? "" : "&afterAccountId=" + Uri.EscapeDataString(afterAccountId));

    internal static void ValidateActivityEventCommand(string action, JsonElement command)
    {
        if (command.ValueKind != JsonValueKind.Object || command.GetRawText().Length > 16 * 1024) throw Invalid();
        switch (action)
        {
            case "create" when command.TryGetProperty("fromPollId", out _):
                RequireActivityFields(command, ["fromPollId", "fromOptionId", "timeZone"],
                    ["location", "notes", "capacity", "signupClosesAt", "overrides", "timeZoneSource"]);
                if (!ActivityPollId(Text(command, "fromPollId", 36)) || !ActivityEventCursor(Text(command, "fromOptionId", 512)))
                    throw Invalid();
                if (command.TryGetProperty("overrides", out var overrides))
                {
                    RequireActivityFields(overrides, [], ["title", "startsAt", "signupClosesAt", "durationMinutes"]);
                    if (!overrides.EnumerateObject().Any()) throw Invalid();
                    EventDetails(overrides, nullable: false);
                }
                EventDetails(command, nullable: true);
                return;
            case "create":
                RequireActivityFields(command, ["title", "startsAt", "timeZone"],
                    ["durationMinutes", "location", "notes", "capacity", "signupClosesAt", "timeZoneSource"]);
                EventDetails(command, nullable: true);
                return;
            case "signup":
                RequireActivityFields(command, ["eventId", "response", "expectedSignupRevision"], []);
                var revision = command.GetProperty("expectedSignupRevision");
                if (Text(command, "response", 16) is not ("GOING" or "DECLINED") ||
                    revision.ValueKind != JsonValueKind.Null && !PositiveRevision(revision)) throw Invalid();
                break;
            case "update":
                RequireActivityFields(command, ["eventId", "expectedEventRevision"],
                    ["title", "startsAt", "durationMinutes", "location", "notes", "capacity", "signupClosesAt"]);
                if (command.EnumerateObject().Count() < 3) throw Invalid();
                EventDetails(command, nullable: true);
                break;
            case "cancel" or "delete":
                RequireActivityFields(command, ["eventId", "expectedEventRevision"], []);
                break;
            default: throw Invalid();
        }
        if (!ActivityEventId(Text(command, "eventId", 128)) ||
            action != "signup" && !PositiveRevision(command.GetProperty("expectedEventRevision"))) throw Invalid();
    }

    // Field checks shared by direct creation, conversion overrides and updates. Absent fields are fine.
    private static void EventDetails(JsonElement command, bool nullable)
    {
        bool Null(string key) => command.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.Null;
        if (command.TryGetProperty("title", out _))
        {
            var title = Text(command, "title", 800).Trim();
            if (title.Length == 0 || title.EnumerateRunes().Count() > 200) throw Invalid();
        }
        if (command.TryGetProperty("timeZone", out _) && string.IsNullOrWhiteSpace(Text(command, "timeZone", 128))) throw Invalid();
        // Creation only (the field lists allow it nowhere else): which zone the compose window used.
        if (command.TryGetProperty("timeZoneSource", out _) &&
            Text(command, "timeZoneSource", 16) is not ("ORGANIZATION" or "CREATOR")) throw Invalid();
        foreach (var key in new[] { "startsAt", "signupClosesAt" })
            if (command.TryGetProperty(key, out _) && !ActivityUtc(command, key)) throw Invalid();
        foreach (var (key, min, max) in new[] { ("durationMinutes", 1, 4320), ("capacity", 1, 100_000) })
        {
            if (!command.TryGetProperty(key, out var value) || nullable && value.ValueKind == JsonValueKind.Null) continue;
            if (value.ValueKind != JsonValueKind.Number || !value.TryGetInt32(out var number) || number < min || number > max)
                throw Invalid();
        }
        foreach (var (key, max) in new[] { ("location", 1000), ("notes", 8000) })
        {
            if (!command.TryGetProperty(key, out _) || nullable && Null(key)) continue;
            if (string.IsNullOrWhiteSpace(Text(command, key, max, multiline: key == "notes"))) throw Invalid();
        }
    }

    internal Task<JsonElement> WriteActivityEventAsync(string bearer, string action, string type, string id,
        string operationId, JsonElement command, Action current, ActivityRequestFence fence, CancellationToken token) =>
        SendActivitiesAsync(bearer, (ActivityResourceBaseUri is null ? ActivitiesPath : NativeActivitiesPath) + "/events/" + action,
            new { schemaVersion = 1, scope = new { scopeType = type, scopeId = id }, operationId, command }, current, fence, token,
            row =>
            {
                var signup = action == "signup";
                RequireActivityFields(row, ["schemaVersion", "scope", "operationId", "eventId", "eventRevision", "status",
                    .. signup ? new[] { "signupRevision" } : []], []);
                var scope = row.GetProperty("scope");
                RequireActivityFields(scope, ["scopeType", "scopeId"], []);
                var eventId = Text(row, "eventId", 128);
                var revision = row.GetProperty("eventRevision");
                var status = action switch { "cancel" => "CANCELLED", "delete" => "DELETED", _ => "SCHEDULED" };
                if (Text(row, "operationId", 128) != operationId || Text(scope, "scopeType", 16) != type ||
                    Text(scope, "scopeId", 256) != id || !ActivityEventId(eventId) || !PositiveRevision(revision) ||
                    (action == "create" ? revision.GetInt64() != 1 : !command.GetProperty("eventId").ValueEquals(eventId)) ||
                    signup && !PositiveRevision(row.GetProperty("signupRevision")) ||
                    Text(row, "status", 16) != status) throw Invalid();
            }, pollWrite: true, eventWrite: true);

    private static void ValidateActivityFeatures(JsonElement row)
    {
        if (!row.TryGetProperty("features", out _)) return;
        foreach (var feature in Rows(row, "features", 8))
            if (feature.ValueKind != JsonValueKind.String || !ActivityEventCursor(feature.GetString()) ||
                feature.GetString()!.Length > 64) throw Invalid();
    }

    // Organization fields added by the schedule header. Shared by the main read and the past-schedule page.
    private static void ValidateActivityEventOrganization(JsonElement organization, int maximum, bool allowProfileReferences)
    {
        if (organization.TryGetProperty("timeZone", out var zone) && zone.ValueKind != JsonValueKind.Null &&
            string.IsNullOrWhiteSpace(Text(organization, "timeZone", 128))) throw Invalid();
        if (organization.TryGetProperty("timeZoneOffsetMinutes", out var offset) && offset.ValueKind != JsonValueKind.Null &&
            !ActivityOffset(offset)) throw Invalid();
        var events = Rows(organization, "events", maximum);
        if (events.Length > 0) _ = organization.GetProperty("serverTime").GetDateTimeOffset();
        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in events)
        {
            ValidateActivityEventRow(row, allowProfileReferences);
            if (!ids.Add(row.GetProperty("eventId").GetString()!)) throw Invalid();
        }
        if (organization.TryGetProperty("nextEventHistory", out var cursor) && cursor.ValueKind != JsonValueKind.Null)
        {
            RequireActivityFields(cursor, ["startsAt", "eventId"], []);
            if (!ActivityUtc(cursor, "startsAt") || !ActivityEventId(Text(cursor, "eventId", 128))) throw Invalid();
        }
    }

    private static readonly string[] EventRequired =
    [
        "eventId", "eventRevision", "title", "startsAt", "signupClosesAt", "status", "timeZone", "timeZoneSource",
        "timeZoneOffsetMinutes", "goingCount", "declinedCount", "goingDisplayNames", "goingAccountsComplete",
        "goingNamesComplete", "viewerResponse", "canSignup", "canEdit", "canCancel", "canDelete"
    ];

    private static readonly string[] EventOptional =
    [
        "durationMinutes", "location", "notes", "capacity", "authorDisplayName", "nextGoingAfter", "signupRevision",
        "previousStartsAt", "previousDurationMinutes", "cancelledByDisplayName", "cancelledAt", "goingCountAtCancellation",
        "fromPollId", "authorRef", "cancelledByRef"
    ];

    private static void ValidateActivityEventRow(JsonElement row, bool allowProfileReferences)
    {
        RequireActivityFields(row, EventRequired, EventOptional);
        ValidateActivityProfileReference(row, "authorRef", "authorDisplayName", allowProfileReferences);
        ValidateActivityProfileReference(row, "cancelledByRef", "cancelledByDisplayName", allowProfileReferences);
        bool Present(string key) => row.TryGetProperty(key, out var value) && value.ValueKind != JsonValueKind.Null;
        int? Count(string key, int min)
        {
            if (!Present(key)) return null;
            var value = row.GetProperty(key);
            return value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var number) && number >= min
                ? number : throw Invalid();
        }
        if (!ActivityEventId(Text(row, "eventId", 128)) || !PositiveRevision(row.GetProperty("eventRevision")) ||
            string.IsNullOrWhiteSpace(Text(row, "title", 800)) || !ActivityUtc(row, "startsAt") ||
            !ActivityUtc(row, "signupClosesAt") || Text(row, "status", 16) is not ("SCHEDULED" or "CANCELLED") ||
            string.IsNullOrWhiteSpace(Text(row, "timeZone", 128)) ||
            Text(row, "timeZoneSource", 16) is not ("ORGANIZATION" or "CREATOR") ||
            !ActivityOffset(row.GetProperty("timeZoneOffsetMinutes")) ||
            row.GetProperty("viewerResponse") is { ValueKind: not JsonValueKind.Null } response &&
                response.GetString() is not ("GOING" or "DECLINED") ||
            Present("signupRevision") && !PositiveRevision(row.GetProperty("signupRevision")) ||
            Present("fromPollId") && !ActivityPollId(Text(row, "fromPollId", 36)) ||
            Present("nextGoingAfter") && !ActivityGoingCursor(Text(row, "nextGoingAfter", 512)))
            throw Invalid();
        _ = Count("goingCount", 0) ?? throw Invalid();
        _ = Count("declinedCount", 0) ?? throw Invalid();
        _ = Count("durationMinutes", 1);
        _ = Count("previousDurationMinutes", 1);
        _ = Count("capacity", 1);
        _ = Count("goingCountAtCancellation", 0);
        foreach (var key in new[] { "previousStartsAt", "cancelledAt" })
            if (Present(key) && !ActivityUtc(row, key)) throw Invalid();
        foreach (var (key, max) in new[] { ("location", 1000), ("notes", 8000), ("authorDisplayName", 512), ("cancelledByDisplayName", 512) })
            if (Present(key)) _ = Text(row, key, max, multiline: key == "notes");
        foreach (var key in new[] { "goingAccountsComplete", "goingNamesComplete", "canSignup", "canEdit", "canCancel", "canDelete" })
            _ = OfficialRoleFlag(row.GetProperty(key));
        ActivityDisplayNames(row, RowGoingNames);
    }

    private static void ValidateActivityProfileReference(JsonElement row, string field, string displayName, bool allowed)
    {
        if (!row.TryGetProperty(field, out var value)) return;
        if (!allowed || value.ValueKind != JsonValueKind.String || value.GetString() is not { Length: 64 } reference ||
            reference.AsSpan().IndexOfAnyExcept("0123456789abcdef") >= 0 ||
            !row.TryGetProperty(displayName, out var name) || name.ValueKind != JsonValueKind.String ||
            string.IsNullOrWhiteSpace(name.GetString())) throw Invalid();
    }

    private static void ActivityDisplayNames(JsonElement row, int maximum)
    {
        foreach (var name in Rows(row, "goingDisplayNames", maximum))
            if (name.ValueKind != JsonValueKind.String || string.IsNullOrWhiteSpace(name.GetString()) ||
                name.GetString()!.Length > 512 || name.GetString()!.Any(char.IsControl)) throw Invalid();
    }

    private static bool ActivityOffset(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var minutes) && minutes is >= -18 * 60 and <= 18 * 60;

    private static void ValidateActivityEventHistory(JsonElement row, bool native)
    {
        RequireActivityFields(row, ["schemaVersion", "complete", "organizations"], ["activitySource"]);
        _ = OfficialRoleFlag(row.GetProperty("complete"));
        foreach (var organization in Rows(row, "organizations", 1))
        {
            RequireActivityFields(organization, ["scopeType", "scopeId", "serverTime", "events", "nextEventHistory"],
                ["timeZone", "timeZoneOffsetMinutes"]);
            if (Text(organization, "scopeType", 16) is not ("OFFICIAL_FLEET" or "COMMUNITY") ||
                string.IsNullOrWhiteSpace(Text(organization, "scopeId", 256))) throw Invalid();
            // An empty page may come without a time (older relay builds); any listed schedule needs one, which
            // ValidateActivityEventOrganization enforces.
            if (organization.GetProperty("serverTime").ValueKind != JsonValueKind.Null)
                _ = organization.GetProperty("serverTime").GetDateTimeOffset();
            ValidateActivityEventOrganization(organization, HistoryEvents,
                native && organization.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET"));
        }
    }

    private static void ValidateActivityEventGoing(JsonElement row)
    {
        RequireActivityFields(row, ["schemaVersion", "scopeType", "scopeId", "eventId", "goingDisplayNames",
            "goingAccountsComplete", "goingNamesComplete", "nextGoingAfter"], ["activitySource"]);
        if (Text(row, "scopeType", 16) is not ("OFFICIAL_FLEET" or "COMMUNITY") ||
            string.IsNullOrWhiteSpace(Text(row, "scopeId", 256)) || !ActivityEventId(Text(row, "eventId", 128)) ||
            row.GetProperty("nextGoingAfter") is { ValueKind: not JsonValueKind.Null } &&
                !ActivityGoingCursor(Text(row, "nextGoingAfter", 512))) throw Invalid();
        _ = OfficialRoleFlag(row.GetProperty("goingAccountsComplete"));
        _ = OfficialRoleFlag(row.GetProperty("goingNamesComplete"));
        ActivityDisplayNames(row, PageGoingNames);
    }
}
