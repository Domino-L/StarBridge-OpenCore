using System.Net;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Auth;

internal static partial class OrganizationActivitiesBridgeTests
{
    internal static async Task NativeActivityProfileReferencesAsync()
    {
        const long memberId = 101;
        const string prefix = "/app-api/starbridge/v1/";
        var subject = "scm-v1:" + new string('a', 64);
        var sourceRef = "officialFleet:" + NativeFleet;
        var fleet = new ScmBootstrapFleet(long.Parse(NativeFleet), NativeCode, "Fixture fleet", null, true, "Officer", 4, []);
        string[] capabilities = ["profile.read", "organizations.read"];
        var profileReads = 0;
        var identityReads = 0;
        using var scmWire = new WireHandler
        {
            Reply = request =>
            {
                var path = Uri.UnescapeDataString(request.RequestUri!.AbsolutePath);
                switch (path)
                {
                    case prefix + "bootstrap":
                        return Response(new ScmBootstrapSnapshot(new("fixture-owner", "Fixture", null, false), new(false, null),
                            [fleet], fleet, 0, 1, new() { ["fleets"] = 1 }, DateTimeOffset.UtcNow, capabilities));
                    case "/app-api/member/organization/member/page":
                        return Response(new { code = 0, data = new { total = 1, list = new[] { new { userId = memberId, nickname = "Fixture" } } } });
                    case prefix + "official-fleet/member-identities":
                        identityReads++;
                        return Response(new { schemaVersion = 1, sourceRef, members = new[] {
                            new { memberId, state = "visible", businessSubjectId = subject, callsign = "Fixture Author" } } });
                    case prefix + "business-identity":
                    case string facts when facts == prefix + "personal-profile/account-facts/" + subject:
                        return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
                }
                Check(path == prefix + "personal-profile/visitor/" + subject, "the emitted reference resolves the verified member");
                profileReads++;
                var response = Response(new PersonalProfileDocumentContract(3, "fixture-public-profile", true, 1, DateTimeOffset.UtcNow,
                    new("Fixture Author", ""), PersonalProfileContentContract.Empty, null, Visibility: "public"));
                response.Headers.Add("X-StarBridge-Profile-Subject", subject);
                return response;
            }
        };
        using var fixture = new Fixture(scmWire: scmWire, scmScopes: capabilities, nativeActivities: true);
        var includeSubject = true;
        var scope = new { scopeType = "OFFICIAL_FLEET", scopeId = NativeFleet };
        fixture.Wire.Send = async (request, token) =>
        {
            CheckNativeActivityRequest(request);
            if (request.RequestUri!.AbsolutePath == NativeRoot + "/community-member-names/read")
                return Response(new { schemaVersion = 1, scope, members = new[] {
                    new { subject, displayName = "Fixture Author", validUntil = "2099-01-01T00:00:00Z" } } });
            Check(request.RequestUri.AbsolutePath == NativeRoot + "/read", "native activity read");
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var past = body.RootElement.TryGetProperty("eventHistory", out _);
            var item = EventRow(PollTime.AddHours(past ? -1 : 1), status: "CANCELLED");
            item["kind"] = "EVENT";
            item["cancelledByDisplayName"] = "Fixture Author";
            var poll = new Dictionary<string, object?>
            {
                ["pollId"] = PollId, ["pollRevision"] = 1, ["status"] = "OPEN", ["closesAt"] = PollTime.AddHours(1),
                ["viewerHasVoted"] = false, ["canVote"] = true, ["authorDisplayName"] = "Fixture Author"
            };
            if (includeSubject)
            {
                item["authorAccountId"] = subject;
                item["cancelledByAccountId"] = subject;
                poll["authorAccountId"] = subject;
            }
            item["authorRef"] = item["cancelledByRef"] = poll["authorRef"] = new string('0', 64);
            return Response(new { schemaVersion = 1, complete = true, organizations = new[] { new {
                scope.scopeType, scope.scopeId, serverTime = PollTime, viewerCapabilities = new { canCreatePoll = true, canCreateEvent = true },
                polls = new[] { poll }, events = new[] { item } } } });
        };

        var scopeRef = await fixture.OpenAsync("OFFICIAL_FLEET", NativeFleet);
        async Task<JsonElement> ReadRows(bool history = false)
        {
            object request = history ? new { schemaVersion = 1, scopeRef, eventHistory = new { } } : new { schemaVersion = 1, scopeRef };
            var reply = Ok(await fixture.DispatchAsync(Read, request));
            Check(!reply.GetRawText().Contains(subject, StringComparison.Ordinal) &&
                !reply.GetRawText().Contains("authorAccountId", StringComparison.Ordinal) &&
                !reply.GetRawText().Contains("cancelledByAccountId", StringComparison.Ordinal), "raw subjects stay inside the host");
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            return reply.GetProperty("organizations")[0];
        }

        var cold = await ReadRows();
        CheckNoActivityProfileReferences(cold);
        Check(identityReads == 0, "activity reads do not query the member identity directory");
        var roster = Ok(await fixture.DispatchAsync("officialFleet.getMembers",
            new { schemaVersion = 1, sourceRef, search = "", filter = "all", pageNumber = 1, pageSize = 25 }));
        var issued = roster.GetProperty("members")[0].GetProperty("profileTargetRef").GetString();
        var rows = await ReadRows();
        var schedule = rows.GetProperty("events")[0];
        var reference = schedule.GetProperty("authorRef").GetString();
        Check(reference is { Length: 64 } && reference == issued &&
            schedule.GetProperty("authorDisplayName").ValueEquals("Fixture Author") &&
            schedule.GetProperty("cancelledByRef").ValueEquals(reference) &&
            rows.GetProperty("polls")[0].GetProperty("authorRef").ValueEquals(reference), "all three fields use the registered fleet reference");
        var history = (await ReadRows(history: true)).GetProperty("events")[0];
        Check(history.GetProperty("authorRef").ValueEquals(reference) &&
            history.GetProperty("cancelledByRef").ValueEquals(reference), "event history carries the same registered reference");
        _ = Ok(await fixture.DispatchAsync("users.profile", new { schemaVersion = 1, source = "officialFleet", reference, contextRef = sourceRef }));
        Check(profileReads == 1 && identityReads == 3, "profile reads revalidate fleet linkage before and after the visitor read");

        includeSubject = false;
        CheckNoActivityProfileReferences(await ReadRows());
    }

    internal static async Task RelayActivityProfileReferencesAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.OpenAsync();
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            var item = EventRow(PollTime.AddHours(1), status: "CANCELLED");
            item["cancelledByDisplayName"] = "Fixture Canceller";
            return Response(new { schemaVersion = 1, complete = true, features = new[] { "events" },
                organizations = new[] { new {
                    scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = PollTime,
                    viewerCapabilities = new { canCreatePoll = true, canCreateEvent = true },
                    polls = new[] { new { pollId = PollId, pollRevision = 1, status = "OPEN", closesAt = PollTime.AddHours(1),
                        viewerHasVoted = false, canVote = true, authorDisplayName = "Fixture Author" } },
                    events = new[] { item } } } });
        };
        var reply = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        var row = reply.GetProperty("organizations")[0];
        Check(row.GetProperty("events")[0].GetProperty("cancelledByDisplayName").ValueEquals("Fixture Canceller"),
            "relay still returns its display names");
        CheckNoActivityProfileReferences(row);
    }

    private static void CheckNoActivityProfileReferences(JsonElement organization)
    {
        var item = organization.GetProperty("events")[0];
        Check(!item.TryGetProperty("authorRef", out _) && !item.TryGetProperty("cancelledByRef", out _) &&
            !organization.GetProperty("polls")[0].TryGetProperty("authorRef", out _),
            "no author or cancellation references without the required host mapping");
    }
}
