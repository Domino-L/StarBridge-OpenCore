using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task NativeActivityEventPagesAsync()
    {
        const string eventId = "00000000-0000-0001-0000-000000000002";
        const string epoch = "scm-observed-membership-row-v1:123";
        var subject = "scm-v1:" + new string('a', 64);
        var scope = new { scopeType = "OFFICIAL_FLEET", scopeId = NativeFleet };
        var calls = new List<string>();
        var invalidKind = false;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            CheckNativeActivityRequest(request);
            Check(request.Method == HttpMethod.Post, "event pages and names use POST");
            using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var body = document.RootElement;
            var route = request.RequestUri!.AbsolutePath;
            if (route == NativeRoot + "/community-member-names/read")
            {
                Check(body.GetProperty("scope").GetProperty("scopeId").ValueEquals(NativeFleet) &&
                    body.GetProperty("subjects")[0].ValueEquals(subject) &&
                    body.GetProperty("expectedMembershipEpochs").GetProperty(subject).ValueEquals(epoch), "names carry the observed epoch");
                calls.Add("names");
                return Response(new { schemaVersion = 1, scope, complete = true, members = new[]
                    { new { subject, state = "visible", displayName = "Fixture Pilot", validUntil = "2099-01-01T00:00:00Z" } } });
            }
            Check(route == NativeRoot + "/read", "event pagination uses the single native read route");
            var past = body.TryGetProperty("eventHistory", out var history);
            var isPage = past || body.TryGetProperty("eventGoingPage", out _);
            Check(request.Headers.Contains("X-StarBridge-Activities-Features") == !isPage, "only the main read negotiates related days");
            if (past)
            {
                Check(history.GetProperty("scope").GetProperty("scopeId").ValueEquals(NativeFleet) &&
                    !history.TryGetProperty("startsAt", out _), "first history page carries only scope");
                calls.Add("history");
            }
            else if (body.TryGetProperty("eventGoingPage", out var going))
            {
                Check(going.GetProperty("eventId").ValueEquals(eventId) &&
                    going.GetProperty("afterAccountId").ValueEquals("scm-v1:" + new string('0', 64)), "first going page uses native lower bound");
                calls.Add("going");
            }
            else calls.Add("main");
            return Response(new
            {
                schemaVersion = 1, complete = true, organizations = new[] { new
                {
                    scope.scopeType, scope.scopeId, viewerCapabilities = new { canCreatePoll = true, canCreateEvent = true },
                    serverTime = past ? "2030-01-02T00:00:00Z" : "2030-01-01T00:00:00Z",
                    timeZone = "+08:00", polls = Array.Empty<object>(), futurePageField = "fixture value",
                    eventIdentityEpochs = new Dictionary<string, string> { [subject] = epoch }, events = new[] { new
                    {
                        eventId, eventRevision = 2, kind = invalidKind ? "POLL" : "EVENT",
                        title = "Fixture event", startsAt = "2030-01-01T01:00:00Z",
                        signupClosesAt = "2030-01-01T00:30:00Z", status = "SCHEDULED", timeZone = "+08:00",
                        durationMinutes = 75, location = (string?)null, notes = (string?)null, capacity = 2,
                        cancelledAt = (string?)null, fromPoll = false, fromPollId = (string?)null,
                        timeZoneSource = "ORGANIZATION", previousStartsAt = "2030-01-01T01:00:00Z",
                        previousDurationMinutes = 60, cancelledByAccountId = (string?)null, goingCountAtCancellation = (int?)null,
                        goingCount = 1, declinedCount = 1, authorAccountId = subject, goingAccountIds = new[] { subject },
                        goingAccountsComplete = true, viewerResponse = "GOING", signupRevision = 1,
                        canSignup = true, canEdit = false, canCancel = false, canDelete = false
                    } }
                } }
            });
        });
        using var client = new CommunityClient(Origin, wire) { ActivityResourceBaseUri = NativeOrigin };
        var fence = new ActivityRequestFence(new object(), _ => { });
        static void Current() { }
        var mainReply = await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default);
        var mainEvent = mainReply.GetProperty("organizations")[0].GetProperty("events")[0];
        Check(mainEvent.GetProperty("eventId").ValueEquals(eventId) && !mainEvent.TryGetProperty("kind", out _),
            "the main projection accepts and strips the native event kind");
        var historyReply = await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default,
            CommunityClient.ActivityEventHistoryQuery("OFFICIAL_FLEET", NativeFleet, null, null));
        var historyOrganization = historyReply.GetProperty("organizations")[0];
        Check(!historyOrganization.TryGetProperty("futurePageField", out _), "native event history strips unknown organization fields");
        var item = historyOrganization.GetProperty("events")[0];
        Check(item.GetProperty("authorDisplayName").ValueEquals("Fixture Pilot") &&
            item.GetProperty("timeZoneOffsetMinutes").GetInt32() == 480 &&
            item.GetProperty("startsAt").GetDateTimeOffset() < historyOrganization.GetProperty("serverTime").GetDateTimeOffset(),
            "past event page preserves the client projection");
        var goingReply = await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default,
            CommunityClient.ActivityEventGoingQuery("OFFICIAL_FLEET", NativeFleet, eventId, null));
        Check(goingReply.GetProperty("goingDisplayNames")[0].ValueEquals("Fixture Pilot") &&
            !goingReply.GetRawText().Contains(subject, StringComparison.Ordinal) &&
            !historyReply.GetRawText().Contains(subject, StringComparison.Ordinal), "client receives names and no raw account identifiers");
        Check(calls.SequenceEqual(["main", "names", "history", "names", "going", "names"]),
            "event main, pagination and native names calls");
        invalidKind = true;
        try
        {
            await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default);
            throw new InvalidOperationException("A non-event kind cannot enter the schedule projection.");
        }
        catch (AccountBridgeHostException error) when (error.Code == "activities.unavailable" && error.Retryable) { }
    }
}
