using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private const string ActivitiesPath = "/api/organizations/activities";
    private const string ActivityPermissionsPath = ActivitiesPath + "/community-permissions";
    internal const string NativeActivitiesPath = "app-api/starbridge/v1/activities";
    internal Auth.ScmRouteState? ActivityRoute { get; init; }
    private readonly Uri? _activityRoot;
    internal bool UsesNativeActivities => ActivityRoute is not null || _activityRoot is not null;
    internal Uri? ActivityResourceBaseUri { get => ActivityRoute?.Resolved.Options.ResourceServerBaseUri ?? _activityRoot; init => _activityRoot = value; }

    internal static void RequestActivitiesVersion(HttpRequestMessage request) =>
        request.Headers.Add("X-StarBridge-Activities-Version", "1");

    // historyQuery is a poll history query ("?..."), or a schedule page path from ActivityEvent*Query.
    internal async Task<JsonElement> ReadOrganizationActivitiesAsync(string bearer, Action current, ActivityRequestFence fence, CancellationToken token,
        string? historyQuery = null, string? communityId = null, Func<string, string, string?>? profileReference = null)
    {
        if (ActivityRoute is not null) await ActivityRoute.WaitAsync(token).ConfigureAwait(false);
        var native = ActivityResourceBaseUri is not null;
        Action<JsonElement>? page = historyQuery switch
        {
            not null when historyQuery.StartsWith(ActivityEventHistorySuffix + "?", StringComparison.Ordinal) =>
                response => ValidateActivityEventHistory(response, native),
            not null when historyQuery.StartsWith(ActivityEventGoingSuffix + "?", StringComparison.Ordinal) => ValidateActivityEventGoing,
            _ => null
        };
        var main = historyQuery is null;
        var row = await SendActivitiesAsync(bearer, native ? NativeActivitiesPath + "/read" : ActivitiesPath + historyQuery,
            native ? NativeActivityRead(historyQuery, communityId) : null, current, fence, token,
            page ?? (response => ValidateActivityRead(response, native)),
            mainRead: page is null, eventPage: page is not null, nativeRead: native,
            activityRead: true, announcementDays: main, profileReference: profileReference);
        if (main) row = await ProjectAnnouncementDaysAsync(row, bearer, current, token);
        current();
        return row;
    }

    internal async Task<JsonElement> EditCommunityActivityPermissionsAsync(string bearer, string code, JsonElement? permissions,
        Action current, ActivityRequestFence fence, CancellationToken token, int? memberOffset = null)
    {
        if (ActivityRoute is not null) await ActivityRoute.WaitAsync(token).ConfigureAwait(false);
        var resource = ActivityResourceBaseUri is null ? ActivityPermissionsPath : NativeActivitiesPath + "/fleet-permissions";
        var path = permissions is null ? resource + (ActivityResourceBaseUri is null ? "" : "/read")
            + "?code=" + Uri.EscapeDataString(code) +
            (memberOffset is { } offset ? FormattableString.Invariant($"&memberOffset={offset}") : "")
            : resource + (ActivityResourceBaseUri is null ? "" : "/save");
        object? content = permissions is not { } update ? null : memberOffset is { } page
            ? new { fleetCode = code, activityPermissions = update, memberOffset = page }
            : new { fleetCode = code, activityPermissions = update };
        var replayed = false;
        void Validate(JsonElement row)
        {
            RequireActivityFields(row, ["schemaVersion", "code", "revision", "fingerprint", "roleKeys",
                "memberOverrides", "editableRoleKeys", "editableMemberIds"], ["editableMembers", "nextMemberOffset"]);
            if (!string.Equals(Text(row, "code", 256), code, StringComparison.OrdinalIgnoreCase)) throw Invalid();
            ValidateActivityPermissions(row, editing: false);
            RequireActivityStrings(row, "editableRoleKeys", 128);
            RequireActivityStrings(row, "editableMemberIds", 512);
            // Stage 0 replies have no display projection or pagination.
            if (memberOffset is null && !row.TryGetProperty("editableMembers", out _) &&
                !row.TryGetProperty("nextMemberOffset", out _)) return;
            var ids = row.GetProperty("editableMemberIds").EnumerateArray().Select(id => id.GetString()).ToHashSet();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (var member in Rows(row, "editableMembers", 100))
            {
                RequireOfficialAnnouncementObject(member, "memberId", "displayName");
                var id = Text(member, "memberId", 512);
                if (!ids.Contains(id) || !seen.Add(id) || string.IsNullOrWhiteSpace(Text(member, "displayName", 512)))
                    throw Invalid();
            }
            var next = row.GetProperty("nextMemberOffset");
            if (next.ValueKind != JsonValueKind.Null && (next.ValueKind != JsonValueKind.Number ||
                !next.TryGetInt32(out var nextOffset) || seen.Count == 0 ||
                (long)(memberOffset ?? 0) + seen.Count != nextOffset)) throw Invalid();
        }
        JsonElement receipt;
        try
        {
            receipt = await SendActivitiesAsync(bearer, path, content, current, fence, token, Validate,
                community: true, replaying: () => replayed = true);
        }
        catch (AccountBridgeHostException error) when (replayed && error.HttpStatus == HttpStatusCode.Conflict)
        {
            try
            {
                var readBack = await EditCommunityActivityPermissionsAsync(bearer, code, null, current, fence, token, memberOffset);
                current();
                if (MatchesNativePermissionUpdate(permissions!.Value, readBack)) return readBack;
            }
            catch (AccountBridgeHostException failure) when
                (failure.HttpStatus is not (HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden))
            {
                current();
            }
            throw new AccountBridgeHostException(ActivityBridgeErrors.ResultUnknown);
        }
        if (!replayed) return receipt;
        try
        {
            return await EditCommunityActivityPermissionsAsync(bearer, code, null, current, fence, token, memberOffset);
        }
        catch (AccountBridgeHostException error) when (error.Retryable || error.HttpStatus == HttpStatusCode.ServiceUnavailable)
        {
            // A valid save receipt still proves the write if the follow-up read is temporarily unavailable.
            current();
            return receipt;
        }
    }

    private static bool MatchesNativePermissionUpdate(JsonElement update, JsonElement readBack)
    {
        static IEnumerable<string?> Roles(JsonElement row) =>
            row.GetProperty("roleKeys").EnumerateArray().Select(role => role.GetString());
        static IEnumerable<(string? MemberId, bool Allowed)> Members(JsonElement row) =>
            row.GetProperty("memberOverrides").EnumerateArray().Select(member =>
                (member.GetProperty("memberId").GetString(), member.GetProperty("allowed").GetBoolean()));

        return long.TryParse(update.GetProperty("expectedRevision").GetString(), NumberStyles.None,
                CultureInfo.InvariantCulture, out var expected) && expected < long.MaxValue &&
            readBack.GetProperty("revision").ValueEquals((expected + 1).ToString(CultureInfo.InvariantCulture)) &&
            Roles(update).ToHashSet(StringComparer.Ordinal).SetEquals(Roles(readBack)) &&
            Members(update).ToHashSet().SetEquals(Members(readBack));
    }

    internal static void ValidateActivityPermissions(JsonElement row, bool editing, bool fingerprintOptional = false)
    {
        var revision = editing ? "expectedRevision" : "revision";
        var fingerprint = editing ? "expectedFingerprint" : "fingerprint";
        if (editing && fingerprintOptional)
            RequireActivityFields(row, [revision, "roleKeys", "memberOverrides"], [fingerprint]);
        else if (editing) RequireOfficialAnnouncementObject(row, revision, fingerprint, "roleKeys", "memberOverrides");
        // The resource server owns the interpretation of both values.
        if (row.GetProperty(revision).ValueKind != JsonValueKind.String ||
            row.TryGetProperty(fingerprint, out var fingerprintValue) && fingerprintValue.ValueKind != JsonValueKind.String) throw Invalid();
        RequireActivityStrings(row, "roleKeys", 128);
        foreach (var member in Rows(row, "memberOverrides", 8192))
        {
            RequireOfficialAnnouncementObject(member, "memberId", "allowed");
            if (string.IsNullOrWhiteSpace(Text(member, "memberId", 512))) throw Invalid();
            _ = OfficialRoleFlag(member.GetProperty("allowed"));
        }
    }

    private static void RequireActivityStrings(JsonElement row, string field, int maxLength)
    {
        foreach (var value in Rows(row, field, 8192))
            if (value.ValueKind != JsonValueKind.String || value.GetString() is not { } key ||
                string.IsNullOrWhiteSpace(key) || key.Length > maxLength || key.Any(char.IsControl)) throw Invalid();
    }

    private async Task<JsonElement> SendActivitiesAsync(string bearer, string path, object? content, Action current,
        ActivityRequestFence fence, CancellationToken token, Action<JsonElement> validate,
        bool community = false, bool pollWrite = false, bool mainRead = false, bool eventWrite = false, bool eventPage = false,
        bool nativeRead = false, Action? replaying = null, bool activityRead = false, bool announcementDays = false,
        Func<string, string, string?>? profileReference = null)
    {
        if (ActivityRoute is not null) await ActivityRoute.WaitAsync(token).ConfigureAwait(false);
        var write = content is not null && !nativeRead;
        if (!write) return await SendActivityAttemptAsync(bearer, path, content, current, fence, token, validate,
            community, pollWrite, mainRead, eventWrite, eventPage, write, activityRead, announcementDays, profileReference);
        if (!await _write.WaitAsync(0, token)) throw new AccountBridgeHostException("communities.busy");
        try
        {
            try
            {
                return await SendActivityAttemptAsync(bearer, path, content, current, fence, token, validate,
                    community, pollWrite, mainRead, eventWrite, eventPage, write);
            }
            catch (AccountBridgeHostException error) when (ActivityResourceBaseUri is not null &&
                error.Code == ActivityBridgeErrors.ResultUnknown && !token.IsCancellationRequested)
            {
                current();
                replaying?.Invoke();
                try
                {
                    return await SendActivityAttemptAsync(bearer, path, content, current, fence, token, validate,
                        community, pollWrite, mainRead, eventWrite, eventPage, write);
                }
                catch (AccountBridgeHostException replay) when (replay.HttpStatus is not null ||
                    replay.Code == ActivityBridgeErrors.ResultUnknown)
                {
                    ActivityBridgeErrors.Details(replay).NativeWriteReplayed = true;
                    throw;
                }
            }
        }
        finally { _write.Release(); }
    }

    private async Task<JsonElement> SendActivityAttemptAsync(string bearer, string path, object? content, Action current,
        ActivityRequestFence fence, CancellationToken token, Action<JsonElement> validate,
        bool community, bool pollWrite, bool mainRead, bool eventWrite, bool eventPage, bool write,
        bool activityRead = false, bool announcementDays = false,
        Func<string, string, string?>? profileReference = null)
    {
        using var request = new HttpRequestMessage(content is null ? HttpMethod.Get : HttpMethod.Post,
            new Uri(ActivityResourceBaseUri ?? _origin, path));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        if (ActivityResourceBaseUri is null)
        {
            RequestActivitiesVersion(request);
            RequestActivityEvents(request);
        }
        else
        {
            request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true, NoStore = true };
            if (announcementDays) request.Headers.Add("X-StarBridge-Activities-Features", "announcement-days");
        }
        if (content is not null) request.Content = JsonContent.Create(content);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(ActivityResourceBaseUri is null ? 12 : 10));
        var dispatched = false;
        try
        {
            var pending = fence.SendAsync(_http, request, deadline.Token);
            dispatched = true;
            using var response = await pending;
            // A schedule page route can be unmapped while polls stay available. It must not close activities.
            // The relay's own "no such schedule" answer is a different 404 and only ends that page.
            if (eventPage && response.StatusCode == HttpStatusCode.NotFound)
                throw await EventPageNotFoundAsync(response, deadline.Token)
                    ? new AccountBridgeHostException(ActivityBridgeErrors.EventNotFound)
                    : new AccountBridgeHostException(ActivityBridgeErrors.EventsUnavailable, retryable: true);
            // The activity read status establishes availability even if the scope was replaced while waiting.
            if (mainRead && response.StatusCode is HttpStatusCode.NotFound or HttpStatusCode.ServiceUnavailable)
                throw new AccountBridgeHostException(response.StatusCode == HttpStatusCode.NotFound
                    ? "activities.upgradeRequired" : "activities.unavailable", httpStatus: response.StatusCode);
            if (response.StatusCode != HttpStatusCode.OK)
                throw await ActivitiesFailureAsync(response, community, write, pollWrite, deadline.Token, eventWrite);
            current();
            JsonElement row;
            try
            {
                row = await ReadOfficialHangarJson(response, deadline.Token);
                if (!mainRead) _ = Number(row, "schemaVersion", 1, 1);
            }
            catch (Exception error) when (error is JsonException or AccountBridgeHostException or KeyNotFoundException or
                InvalidOperationException or FormatException or OverflowException)
            {
                if (write) throw new AccountBridgeHostException(ActivityBridgeErrors.ResultUnknown);
                throw new AccountBridgeHostException(community ? "communities.dataInvalid" : "activities.unavailable", retryable: true);
            }
            if (mainRead && row.ValueKind == JsonValueKind.Object &&
                (!row.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                    !version.TryGetInt32(out var schema) || schema != 1))
                throw new AccountBridgeHostException("activities.upgradeRequired", httpStatus: HttpStatusCode.NotFound);
            try
            {
                if (activityRead)
                    row = ProjectActivityOrganizationFields(row, native: content is not null, eventPage, announcementDays);
                if (!write && ActivityResourceBaseUri is not null && content is not null)
                    row = await ProjectNativeActivityReadAsync(row, bearer, content, fence, current, deadline.Token, profileReference);
                if (activityRead && row.ValueKind == JsonValueKind.Object)
                {
                    var output = JsonObject.Create(row)!;
                    output["activitySource"] = ActivityResourceBaseUri is null ? "relay" : "native";
                    row = JsonSerializer.SerializeToElement(output);
                }
            }
            catch (Exception error) when (error is JsonException or KeyNotFoundException or InvalidOperationException or
                ArgumentException or FormatException or OverflowException)
            { throw new AccountBridgeHostException("activities.unavailable", retryable: true); }
            try { validate(row); }
            catch (Exception error) when (error is JsonException or AccountBridgeHostException or KeyNotFoundException or
                InvalidOperationException or ArgumentException or FormatException or OverflowException)
            {
                if (write) throw new AccountBridgeHostException(ActivityBridgeErrors.ResultUnknown);
                throw new AccountBridgeHostException(community ? "communities.dataInvalid" : "activities.unavailable", retryable: true);
            }
            current();
            return row;
        }
        catch (Exception error) when (dispatched && (error is HttpRequestException or IOException ||
            error is OperationCanceledException && (write || !token.IsCancellationRequested)))
        {
            throw new AccountBridgeHostException(write ? ActivityBridgeErrors.ResultUnknown :
                community ? "communities.unavailable" : "activities.unavailable", retryable: !write);
        }
    }

    private static async Task<AccountBridgeHostException> ActivitiesFailureAsync(HttpResponseMessage response,
        bool community, bool write, bool pollWrite, CancellationToken token, bool eventWrite = false)
    {
        string? code = null;
        if ((int)response.StatusCode is 400 or 403 or 404 or 409 or 429 or 503 ||
            pollWrite && response.StatusCode == HttpStatusCode.Unauthorized)
        {
            try
            {
                var error = await ReadOfficialHangarJson(response, token, 4096);
                if (error.ValueKind == JsonValueKind.Object && error.TryGetProperty("code", out var value) &&
                    value.ValueKind == JsonValueKind.String && error.EnumerateObject().Count(field => field.NameEquals("code")) == 1)
                    code = value.GetString();
            }
            catch (Exception error) when (error is JsonException or AccountBridgeHostException) { }
        }
        var status = response.StatusCode;
        if (status == HttpStatusCode.Conflict &&
            code is "ACTIVITIES_SCOPE_UNSUPPORTED" or "ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT")
            return new AccountBridgeHostException(code, httpStatus: status);
        if ((pollWrite && (eventWrite ? ActivityBridgeErrors.IsRelayEventError(status, code) : ActivityBridgeErrors.IsRelayPollError(status, code))) ||
            (community && status == HttpStatusCode.ServiceUnavailable && code == "ACTIVITIES_UNAVAILABLE") ||
            (write && status == HttpStatusCode.ServiceUnavailable && code is ActivityBridgeErrors.ResultUnknown or
                ActivityBridgeErrors.NotStarted or ActivityBridgeErrors.RolledBack or "ACTIVITIES_UNAVAILABLE" or
                "ACTIVITY_AUTHORITY_UNAVAILABLE"))
        {
            var delay = response.Headers.RetryAfter?.Delta;
            var failure = new AccountBridgeHostException(code!, retryable: code == ActivityBridgeErrors.RateLimited, httpStatus: status);
            if (status == HttpStatusCode.TooManyRequests && delay is { TotalSeconds: >= 0 and <= int.MaxValue })
                ActivityBridgeErrors.Details(failure).RetryAfterSeconds = (int)delay.Value.TotalSeconds;
            return failure;
        }
        // An unmapped schedule route rejects before any write; polls and the rest of activities stay open.
        if (eventWrite && status == HttpStatusCode.NotFound) return new AccountBridgeHostException(ActivityBridgeErrors.EventsUnavailable);
        if ((pollWrite && status != HttpStatusCode.NotFound) ||
            (write && ((int)status >= 500 || (int)status < 400)))
            return new AccountBridgeHostException(ActivityBridgeErrors.ResultUnknown, httpStatus: status);
        var bridgeCode = (community, response.StatusCode, code) switch
        {
            (false, HttpStatusCode.BadRequest, "ACTIVITIES_INVALID_REQUEST") => "activities.invalidRequest",
            (false, HttpStatusCode.Unauthorized, _) => "activities.unauthenticated",
            (false, HttpStatusCode.Forbidden, _) => "activities.scopeRequired",
            (false, HttpStatusCode.NotFound, _) => "activities.upgradeRequired",
            (false, HttpStatusCode.ServiceUnavailable, "ACTIVITIES_UNAVAILABLE") => "activities.unavailable",
            (false, _, _) => "activities.unavailable",
            (true, HttpStatusCode.Conflict, "ACTIVITY_PERMISSIONS_CONFLICT" or "AMBIGUOUS") => code!,
            (true, HttpStatusCode.BadRequest, "ACTIVITY_ROLE_NOT_EDITABLE") => code!,
            (true, HttpStatusCode.BadRequest, _) => "communities.dataInvalid",
            (true, HttpStatusCode.Unauthorized, _) => "communities.identityUnavailable",
            (true, HttpStatusCode.Forbidden, _) => "communities.notAllowed",
            (true, HttpStatusCode.NotFound, _) => "activities.upgradeRequired",
            (true, HttpStatusCode.Conflict, _) => "communities.refreshRequired",
            _ => "communities.unavailable"
        };
        var result = new AccountBridgeHostException(bridgeCode, httpStatus: status);
        if (status == HttpStatusCode.Forbidden && code == "ACTIVITIES_SCOPE_REQUIRED")
            ActivityBridgeErrors.Details(result).ScopeDenied = true;
        return result;
    }
}
