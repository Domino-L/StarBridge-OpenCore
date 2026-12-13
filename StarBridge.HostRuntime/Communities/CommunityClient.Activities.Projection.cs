using System.Globalization;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private readonly object _nativeCursorGate = new();
    private readonly Dictionary<(string ScopeId, string EventId, string Reference), string> _nativeGoingCursors = new();
    private readonly Queue<(string ScopeId, string EventId, string Reference)> _nativeGoingCursorOrder = new();
    private const string NativeActivityNamesPath = NativeActivitiesPath + "/community-member-names/read";

    internal static bool IsNativeActivityNamesRequest(HttpRequestMessage request) =>
        request.RequestUri!.AbsolutePath.EndsWith("/" + NativeActivityNamesPath, StringComparison.Ordinal);

    private string NativeGoingCursor(string scopeId, string eventId, string? reference)
    {
        if (reference is null) return "scm-v1:" + new string('0', 64);
        lock (_nativeCursorGate)
            return _nativeGoingCursors.TryGetValue((scopeId, eventId, reference), out var value) ? value : throw Invalid();
    }

    private string? ProjectNativeGoingCursor(string scopeId, string eventId, string? account)
    {
        if (account is null) return null;
        var key = (scopeId, eventId, Guid.NewGuid().ToString("N"));
        lock (_nativeCursorGate)
        {
            if (_nativeGoingCursors.Count >= 2048)
                _nativeGoingCursors.Remove(_nativeGoingCursorOrder.Dequeue());
            _nativeGoingCursors.Add(key, account);
            _nativeGoingCursorOrder.Enqueue(key);
        }
        return key.Item3;
    }

    private static JsonElement ProjectActivityOrganizationFields(JsonElement row, bool native, bool eventPage, bool announcementDays)
    {
        if (row.ValueKind != JsonValueKind.Object || !row.TryGetProperty("organizations", out var organizations) ||
            organizations.ValueKind != JsonValueKind.Array) return row;

        var output = new JsonObject();
        foreach (var field in row.EnumerateObject())
            output.Add(field.Name, field.NameEquals("organizations") ? null : JsonNode.Parse(field.Value.GetRawText()));
        var projected = new JsonArray();
        foreach (var organization in organizations.EnumerateArray())
        {
            if (organization.ValueKind != JsonValueKind.Object) throw Invalid();
            var fields = new JsonObject();
            var daysSeen = false;
            foreach (var field in organization.EnumerateObject())
            {
                var known = field.Name is "scopeType" or "scopeId" or "serverTime" or "events" or "nextEventHistory" or
                    "timeZone" or "timeZoneOffsetMinutes" ||
                    (!eventPage || native) && field.Name is ("viewerCapabilities" or "polls" or "nextPollHistory") ||
                    native && field.Name is ("pollIdentityEpochs" or "eventIdentityEpochs");
                if (known)
                    fields.Add(field.Name, JsonNode.Parse(field.Value.GetRawText()));
                else if (field.NameEquals(AnnouncementDaysField))
                {
                    if (announcementDays && !daysSeen) fields.Add(field.Name, JsonNode.Parse(field.Value.GetRawText()));
                    else fields.Remove(field.Name);
                    daysSeen = true;
                }
                else System.Diagnostics.Trace.TraceInformation("Ignored activities organization field {0}", JsonSerializer.Serialize(field.Name));
            }
            projected.Add(fields);
        }
        output["organizations"] = projected;
        return JsonSerializer.SerializeToElement(output);
    }

    private async Task<JsonElement> ProjectNativeActivityReadAsync(JsonElement raw, string bearer, object body,
        ActivityRequestFence fence, Action current, CancellationToken token, Func<string, string, string?>? profileReference)
    {
        var request = (Dictionary<string, object>)body;
        var history = request.ContainsKey("eventHistory");
        var going = request.TryGetValue("eventGoingPage", out var page) ? (Dictionary<string, object>)page : null;
        var row = JsonNode.Parse(raw.GetRawText())!.AsObject();
        var organizations = row["organizations"]!.AsArray();
        if (organizations.Count > 1) throw Invalid();
        JsonObject? goingPage = null;
        foreach (var node in organizations)
        {
            var organization = node!.AsObject();
            var scopeId = organization["scopeId"]!.GetValue<string>();
            if (organization["scopeType"]!.GetValue<string>() != "OFFICIAL_FLEET") throw Invalid();
            var polls = organization["polls"]!.AsArray();
            var events = organization["events"]!.AsArray();
            var pollEpochs = organization["pollIdentityEpochs"] as JsonObject;
            var eventEpochs = organization["eventIdentityEpochs"] as JsonObject;
            var zone = organization["timeZone"]?.GetValue<string>();
            organization.Remove("pollIdentityEpochs");
            organization.Remove("eventIdentityEpochs");
            var pollSubjects = new HashSet<string>(StringComparer.Ordinal);
            var eventSubjects = new HashSet<string>(StringComparer.Ordinal);
            void Add(HashSet<string> all, JsonNode? subject)
            {
                if (subject is not null) all.Add(subject.GetValue<string>());
            }
            foreach (var nodePoll in polls)
            {
                var poll = nodePoll!.AsObject();
                Add(pollSubjects, poll["authorAccountId"]);
                if (poll["visibility"]?.GetValue<string>() != "NAMES") continue;
                foreach (var option in poll["options"]!.AsArray())
                    foreach (var subject in option?["voterAccountIds"] as JsonArray ?? []) Add(pollSubjects, subject);
            }
            foreach (var nodeEvent in events)
            {
                var item = nodeEvent!.AsObject();
                if (item["kind"]?.GetValue<string>() != "EVENT") throw new JsonException("Invalid native activity event kind.");
                item.Remove("kind");
                Add(eventSubjects, item["authorAccountId"]);
                Add(eventSubjects, item["cancelledByAccountId"]);
                foreach (var subject in (item["goingAccountIds"] as JsonArray ?? []).Take(going is null ? RowGoingNames : PageGoingNames))
                    Add(eventSubjects, subject);
            }
            var pollNames = await ReadNativeActivityNamesAsync(bearer, scopeId, pollSubjects, pollEpochs, fence, current, token);
            var eventNames = await ReadNativeActivityNamesAsync(bearer, scopeId, eventSubjects, eventEpochs, fence, current, token);
            string? Reference(string subject) => going is null ? profileReference?.Invoke(scopeId, subject) : null;
            foreach (var nodePoll in polls) ProjectNativePoll(nodePoll!.AsObject(), pollNames, Reference);
            foreach (var nodeEvent in events)
            {
                var item = nodeEvent!.AsObject();
                ProjectNativeEvent(item, scopeId, zone, eventNames, going is not null, Reference);
                if (going is not null && item["eventId"]!.GetValue<string>() == (string)going["eventId"])
                {
                    goingPage = new JsonObject
                    {
                        ["schemaVersion"] = 1, ["scopeType"] = "OFFICIAL_FLEET", ["scopeId"] = scopeId,
                        ["eventId"] = item["eventId"]!.DeepClone(),
                        ["goingDisplayNames"] = item["goingDisplayNames"]!.DeepClone(),
                        ["goingAccountsComplete"] = item["goingAccountsComplete"]!.DeepClone(),
                        ["goingNamesComplete"] = item["goingNamesComplete"]!.DeepClone(),
                        ["nextGoingAfter"] = item["nextGoingAfter"]?.DeepClone()
                    };
                }
            }
            if (history)
            {
                organization.Remove("viewerCapabilities");
                organization.Remove("polls");
                organization.Remove("nextPollHistory");
                if (!organization.ContainsKey("nextEventHistory")) organization["nextEventHistory"] = null;
                if (!organization.ContainsKey("serverTime")) organization["serverTime"] = null;
            }
            if (zone is not null && organization["serverTime"] is { } time)
                organization["timeZoneOffsetMinutes"] = NativeZoneOffset(zone, time.GetValue<string>());
        }
        if (going is not null && goingPage is null)
            throw new AccountBridgeHostException(ActivityBridgeErrors.EventNotFound);
        if (!history && going is null) row["features"] = new JsonArray("events");
        return JsonSerializer.SerializeToElement(goingPage ?? row);
    }

    private static void ProjectNativePoll(JsonObject poll, Dictionary<string, string> names, Func<string, string?> profileReference)
    {
        MoveNativeActivityName(poll, "authorAccountId", "authorDisplayName", "authorRef", names, profileReference);
        if (poll["options"] is not JsonArray options) return;
        var showNames = poll["visibility"]?.GetValue<string>() == "NAMES";
        foreach (var node in options)
        {
            var option = node!.AsObject();
            var subjects = option["voterAccountIds"] as JsonArray;
            option.Remove("voterAccountIds");
            if (!showNames) continue;
            var visible = NativeActivityNames(subjects ?? [], names);
            option["voterDisplayNames"] = JsonSerializer.SerializeToNode(visible);
            option["voterAccountsComplete"] = subjects is not null && visible.Length == subjects.Count &&
                option["voterAccountsComplete"]?.GetValue<bool>() == true;
        }
    }

    private void ProjectNativeEvent(JsonObject row, string scopeId, string? organizationZone, Dictionary<string, string> names,
        bool page, Func<string, string?> profileReference)
    {
        MoveNativeActivityName(row, "authorAccountId", "authorDisplayName", "authorRef", names, profileReference);
        MoveNativeActivityName(row, "cancelledByAccountId", "cancelledByDisplayName", "cancelledByRef", names, profileReference);
        row.Remove("fromPoll");
        var ids = row["goingAccountIds"]?.AsArray() ?? [];
        row.Remove("goingAccountIds");
        var limit = page ? PageGoingNames : RowGoingNames;
        var shown = ids.Take(limit).ToArray();
        var visible = NativeActivityNames(shown, names);
        var after = ids.Count > limit ? shown[^1]!.GetValue<string>() : row["nextGoingAfter"]?.GetValue<string>();
        row["nextGoingAfter"] = ProjectNativeGoingCursor(scopeId, row["eventId"]!.GetValue<string>(), after);
        row["goingDisplayNames"] = JsonSerializer.SerializeToNode(visible);
        row["goingAccountsComplete"] = after is null && row["goingAccountsComplete"]?.GetValue<bool>() == true;
        row["goingNamesComplete"] = visible.Length == shown.Length;
        var zone = row["timeZone"]!.GetValue<string>();
        row["timeZoneSource"] ??= zone == organizationZone ? "ORGANIZATION" : "CREATOR";
        row["timeZoneOffsetMinutes"] = NativeZoneOffset(zone, row["startsAt"]!.GetValue<string>());
    }

    private static int? NativeZoneOffset(string zone, string instant)
    {
        if (zone.Length == 6 && zone[0] is '+' or '-' &&
            TimeSpan.TryParseExact(zone[1..], @"hh\:mm", CultureInfo.InvariantCulture, out var offset))
            return (zone[0] == '-' ? -1 : 1) * (int)offset.TotalMinutes;
        return TimeZoneInfo.TryFindSystemTimeZoneById(zone, out var timeZone) &&
            DateTimeOffset.TryParse(instant, CultureInfo.InvariantCulture, DateTimeStyles.None, out var time)
            ? (int)timeZone.GetUtcOffset(time).TotalMinutes : null;
    }

    private static void MoveNativeActivityName(JsonObject row, string input, string output, string referenceField,
        Dictionary<string, string> names, Func<string, string?> profileReference)
    {
        row.Remove(referenceField);
        if (row[input]?.GetValue<string>() is { } subject && names.TryGetValue(subject, out var name))
        {
            row[output] = name;
            if (profileReference(subject) is { } reference) row[referenceField] = reference;
        }
        row.Remove(input);
    }

    private static string[] NativeActivityNames(IEnumerable<JsonNode?> subjects, Dictionary<string, string> names) =>
        subjects.Select(subject => subject is null ? null : names.GetValueOrDefault(subject.GetValue<string>())).OfType<string>().ToArray();

    private async Task<Dictionary<string, string>> ReadNativeActivityNamesAsync(string bearer, string scopeId,
        HashSet<string> subjects, JsonObject? epochs, ActivityRequestFence fence, Action current, CancellationToken token)
    {
        var names = new Dictionary<string, string>(StringComparer.Ordinal);
        var scope = new { scopeType = "OFFICIAL_FLEET", scopeId };
        foreach (var group in subjects.GroupBy(id => epochs?[id] is not null))
        foreach (var batch in group.Take(600).Chunk(100))
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(ActivityResourceBaseUri!,
                NativeActivityNamesPath));
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
            request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true, NoStore = true };
            var body = new Dictionary<string, object> { ["schemaVersion"] = 1, ["scope"] = scope, ["subjects"] = batch };
            if (group.Key)
                body["expectedMembershipEpochs"] = batch.ToDictionary(id => id, id => epochs![id]!.GetValue<string>());
            request.Content = JsonContent.Create(body);
            try
            {
                using var response = await fence.SendAsync(_http, request, token);
                if (!response.IsSuccessStatusCode) continue;
                var reply = await ReadOfficialHangarJson(response, token);
                current();
                var replyScope = reply.GetProperty("scope");
                if (reply.GetProperty("schemaVersion").GetInt32() != 1 ||
                    !replyScope.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET") ||
                    !replyScope.GetProperty("scopeId").ValueEquals(scopeId)) continue;
                foreach (var member in Rows(reply, "members", 100))
                {
                    var subject = member.GetProperty("subject").GetString();
                    var name = member.GetProperty("displayName").GetString();
                    if (subject is null || !batch.Contains(subject, StringComparer.Ordinal) ||
                        string.IsNullOrWhiteSpace(name) || name.Length > 512 || name.Any(char.IsControl) ||
                        member.GetProperty("validUntil").GetDateTimeOffset() <= _targetClock.GetUtcNow()) continue;
                    names.TryAdd(subject, name);
                }
            }
            catch (Exception error) when (error is HttpRequestException or IOException or JsonException or
                InvalidOperationException or FormatException or KeyNotFoundException) { }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { break; }
        }
        current();
        return names;
    }
}
