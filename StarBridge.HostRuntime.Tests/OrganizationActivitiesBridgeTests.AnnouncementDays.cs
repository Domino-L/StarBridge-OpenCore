using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private sealed class AnnouncementDaysClock : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private static async Task AnnouncementDaysReadAsync()
    {
        var clock = new AnnouncementDaysClock();
        var state = HttpStatusCode.OK;
        var reads = 0;
        var activitySends = 0;
        var scopeCode = "OFFICIALFLEET:" + NativeFleet;
        var day = new { announcementId = "confirmed", itemRevision = "7", startsOn = "2028-02-29", endsOn = (string?)null, label = (string?)null };
        object? days = null;
        var withdrawn = false;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/official-fleets/announcements/read")
            {
                reads++;
                if (state == HttpStatusCode.RequestTimeout) throw new OperationCanceledException("Synthetic verification timeout.");
                Check(request.RequestUri.Host == Origin.Host && request.Headers.Authorization?.Parameter == FixtureBearer &&
                    !request.Headers.Contains("X-StarBridge-Activities-Features"), "verification uses the official announcement path and bearer");
                using var command = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Check(command.RootElement.GetProperty("offset").GetInt32() == 0 &&
                    command.RootElement.GetProperty("fleetCode").ValueEquals(scopeCode), "verification takes the first page of the same fleet");
                const string timestamp = "2028-01-01T00:00:00Z";
                var author = new { accountId = "synthetic-author", callsign = "", gameId = "", roleTitle = "", roleColor = "#9DAAB3" };
                var item = new { id = "confirmed", title = "Verified title", content = "", fleetCode = scopeCode,
                    state = withdrawn ? "withdrawn" : "published", revision = 7, publishedAt = timestamp,
                    updatedAt = timestamp, archivedAt = (string?)null, withdrawnAt = withdrawn ? timestamp : null,
                    author, lastEditor = author };
                var wrapper = new { announcement = item, authorHasAvatar = false, lastEditorHasAvatar = false };
                return Response(new { schemaVersion = 2, sourceRef = "officialFleet:" + NativeFleet,
                    page = new { schemaVersion = 1, membershipModelVersion = 2, fleetCode = scopeCode, revision = 7,
                        offset = 0, current = withdrawn ? null : wrapper, history = withdrawn ? new[] { wrapper } : [],
                        totalHistoryCount = withdrawn ? 1 : 0, next = (int?)null, refreshedAt = timestamp } }, state);
            }
            CheckNativeActivityRequest(request);
            Check(request.Headers.GetValues("X-StarBridge-Activities-Features").Single() == "announcement-days", "announcement days header");
            var root = JsonSerializer.SerializeToNode(NativeActivityReadBody())!;
            if (days is not null) root["organizations"]![0]!["announcementDays"] = JsonSerializer.SerializeToNode(days);
            return Response(root);
        });
        using var client = new CommunityClient(Origin, wire, clock) { ActivityResourceBaseUri = NativeOrigin };
        var fence = new ActivityRequestFence(new object(), _ => activitySends++);
        async Task<JsonElement> ReadOrganization()
        {
            var result = await client.ReadOrganizationActivitiesAsync(FixtureBearer, () => { }, fence, default);
            return result.GetProperty("organizations")[0];
        }
        Check(!(await ReadOrganization()).TryGetProperty("announcementDays", out _) && reads == 0, "old activity server fields are unchanged");
        foreach (var invalid in new object[]
        {
            new[] { day, day with { startsOn = "2027-02-29" } },
            new[] { day with { endsOn = "2028-02-28" } }, new[] { day with { label = "invalid\nlabel" } },
            new[] { day with { label = new string('x', 41) } }, new[] { day with { itemRevision = "" } },
            new[] { day with { announcementId = new string('x', 129) } }, Enumerable.Repeat(day, 51).ToArray(), "not an array"
        })
        {
            days = invalid;
            Check(!(await ReadOrganization()).TryGetProperty("announcementDays", out _) && reads == 0, "invalid days do not fail the page or trigger verification");
        }
        days = new[] { day, day with { itemRevision = "6" }, day with { announcementId = "missing" } };
        var activitySendsBefore = activitySends;
        var verified = (await ReadOrganization()).GetProperty("announcementDays").EnumerateArray().Single();
        Check(verified.GetProperty("announcementId").ValueEquals("confirmed") &&
            verified.GetProperty("title").ValueEquals("Verified title") && !verified.TryGetProperty("itemRevision", out _) &&
            !verified.TryGetProperty("author", out _) && activitySends == activitySendsBefore + 1,
            "only matching published revision reaches client with title and without spending another activity slot");
        clock.Now += TimeSpan.FromSeconds(59);
        Check((await ReadOrganization()).GetProperty("announcementDays").GetArrayLength() == 1 && reads == 1,
            "verification is reused within the minute");
        clock.Now += TimeSpan.FromSeconds(1);
        state = HttpStatusCode.Forbidden;
        Check((await ReadOrganization()).GetProperty("announcementDays").GetArrayLength() == 0 && reads == 2,
            "expired titles are cleared on verification denial");
        Check((await ReadOrganization()).GetProperty("announcementDays").GetArrayLength() == 0 && reads == 2,
            "verification denial is coalesced too");
        clock.Now += TimeSpan.FromMinutes(1);
        state = HttpStatusCode.OK;
        withdrawn = true;
        Check((await ReadOrganization()).GetProperty("announcementDays").GetArrayLength() == 0 && reads == 3,
            "withdrawn announcement in history is not displayed");
        clock.Now += TimeSpan.FromMinutes(1);
        state = HttpStatusCode.RequestTimeout;
        Check((await ReadOrganization()).GetProperty("announcementDays").GetArrayLength() == 0 && reads == 4,
            "verification timeout leaves the activity read available without dates");
    }

    private static async Task AnnouncementDaysUnknownOrganizationFieldsAsync()
    {
        foreach (var native in new[] { false, true })
        {
            var invalid = false;
            using var wire = new NativeActivityWire((request, _) =>
            {
                if (!native) Check(!request.Headers.Contains("X-StarBridge-Activities-Features"), "relay reads do not opt in");
                var root = JsonSerializer.SerializeToNode(NativeActivityReadBody())!;
                var organization = root["organizations"]![0]!.AsObject();
                organization["futurePrivateField"] = new JsonObject { ["futureValue"] = "synthetic-private-value" };
                if (invalid) organization["viewerCapabilities"] = "wrong type";
                return Task.FromResult(Response(root));
            });
            using var client = new CommunityClient(Origin, wire) { ActivityResourceBaseUri = native ? NativeOrigin : null };
            var fence = new ActivityRequestFence(new object(), _ => { });
            foreach (var query in new string?[] { null,
                CommunityClient.ActivityHistoryQuery("OFFICIAL_FLEET", NativeFleet, DateTimeOffset.UnixEpoch, PollId) })
            {
                var result = await client.ReadOrganizationActivitiesAsync(FixtureBearer, () => { }, fence, default, query);
                Check(!result.GetProperty("organizations")[0].TryGetProperty("futurePrivateField", out _), "unknown organization field stripped");
            }
            invalid = true;
            try
            {
                await client.ReadOrganizationActivitiesAsync(FixtureBearer, () => { }, fence, default);
                throw new InvalidOperationException("A required field with the wrong type must fail the read.");
            }
            catch (AccountBridgeHostException error) when (error.Code == "activities.unavailable" && error.Retryable) { }
        }
    }

    internal static async Task AnnouncementDaysCapabilitiesAsync()
    {
        foreach (var native in new[] { false, true })
        {
            using var fixture = new Fixture(nativeActivities: native);
            using var lifecycle = new HostBridgeDispatcher("announcement-days-fixture",
                additionalCapabilities: () => fixture.Runtime.AdditionalHostCapabilities);
            var hello = (await lifecycle.DispatchAsync(BridgeEnvelope.Request("host.hello", "announcement-days-hello", 0,
                new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
            Check(hello.Status == BridgeResponseStatuses.Ok &&
                hello.Payload.GetProperty("hostCapabilities").EnumerateArray()
                    .Any(value => value.ValueEquals(CommunityClient.AnnouncementDaysCapability)) == native,
                "hello advertises announcement days exactly for a native activity resource");
        }
    }
}
