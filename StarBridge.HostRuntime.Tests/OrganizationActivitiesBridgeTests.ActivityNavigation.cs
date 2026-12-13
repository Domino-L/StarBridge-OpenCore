using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.Core.TrustSafety;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task CommunityPermissionPagesReadBackConflictsAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var writes = 0;
        var reads = 0;
        fixture.Wire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Get)
            {
                var requested = reads++ == 0 ? 0 : 100;
                ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity&memberOffset=" + requested);
                var members = Enumerable.Range(requested, requested == 0 ? 100 : 1)
                    .Select(i => new { memberId = "account:fixture-" + i, displayName = "Fixture member " + i }).ToArray();
                return Response(new
                {
                    schemaVersion = 1, code = CommunityCode, revision = "1", fingerprint = "fixture-new-fingerprint",
                    roleKeys = Array.Empty<string>(), memberOverrides = Array.Empty<object>(), editableRoleKeys = Array.Empty<string>(),
                    editableMemberIds = Enumerable.Range(0, 101).Select(i => "account:fixture-" + i),
                    editableMembers = members, nextMemberOffset = requested == 0 ? 100 : (int?)null
                });
            }
            writes++;
            ExpectRequest(request, HttpMethod.Post, CommunityPermissionsPath);
            using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            Check(doc.RootElement.GetProperty("memberOffset").GetInt32() == 100, "save addresses the intended member page");
            var edit = doc.RootElement.GetProperty("activityPermissions");
            Check(edit.GetProperty("expectedRevision").ValueEquals("0") &&
                edit.GetProperty("expectedFingerprint").ValueEquals("fixture-original"), "save keeps the original concurrency pair");
            return writes == 1 ? Response(new { code = "ACTIVITY_PERMISSIONS_CONFLICT" }, HttpStatusCode.Conflict) :
                Response(new { code = "ACTIVITY_WRITE_RESULT_UNKNOWN" }, HttpStatusCode.ServiceUnavailable);
        };

        var first = Ok(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef, memberOffset = 0 }));
        Check(first.GetProperty("editableMembers").GetArrayLength() == 100 &&
            first.GetProperty("nextMemberOffset").GetInt32() == 100 && first.GetProperty("editableMemberIds").GetArrayLength() == 101,
            "paging clips the display rows only");
        foreach (var code in new[] { "ACTIVITY_PERMISSIONS_CONFLICT", "ACTIVITY_WRITE_RESULT_UNKNOWN" })
        {
            var reply = await fixture.DispatchAsync(SavePermissions, new
            {
                schemaVersion = 1, scopeRef, memberOffset = 100, activityPermissions = new
                {
                    expectedRevision = "0", expectedFingerprint = "fixture-original", roleKeys = Array.Empty<string>(),
                    memberOverrides = new[] { new { memberId = "account:fixture-100", allowed = false } }
                }
            });
            Check(reply.Error?.Code == code && reply.Payload.GetProperty("activityPermissions")
                .GetProperty("editableMembers")[0].GetProperty("memberId").ValueEquals("account:fixture-100"),
                "read-back preserves the write error and provides its current page");
        }
        Check(writes == 2 && reads == 3, "each user intent sends one write and one read-back");
    }

    private static async Task CommunityPermissionFullSaveReadsBackFailuresAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        foreach (var (status, code) in new[]
        {
            (HttpStatusCode.Conflict, "ACTIVITY_PERMISSIONS_CONFLICT"),
            (HttpStatusCode.ServiceUnavailable, "ACTIVITY_WRITE_RESULT_UNKNOWN")
        })
        {
            var reads = 0;
            var writes = 0;
            fixture.Wire.Reply = request =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                    reads++;
                    return Response(Projection("current revision", "current fingerprint"));
                }
                ExpectRequest(request, HttpMethod.Post, CommunityPermissionsPath);
                writes++;
                return Response(new { code }, status);
            };
            var result = await fixture.DispatchAsync(SavePermissions,
                new { schemaVersion = 1, scopeRef, activityPermissions = Edit("old revision", "old fingerprint") });
            Check(result.Error?.Code == code && result.Payload.GetProperty("activityPermissions")
                .GetProperty("revision").ValueEquals("current revision") && writes == 1 && reads == 1,
                "the full save retains the error and reads back the original unpaged scope");
        }
    }

    private static NotificationInboxContract FixtureActivityInbox() => new(
        [new("activity:fixture", "activities", "normal", "Fixture title", "", PollTime, null, "Open",
            "organization_activities", "COMMUNITY:" + CommunityCode, "organization_activity", PollId)], 1, 0, PollTime);

    private static async Task ActivityNotificationResolvesPollAndVisibilityAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        Check(new[] { CreatePoll, SubmitBallot, EndPoll, DeletePoll, ReadReminder, SetReminder,
                "notificationInbox.resolveActivity" }.All(AccountBridgeRuntime.AdvertisedCapabilities.Contains),
            "Host advertises the activity navigation and poll methods");
        await fixture.AttachAsync();
        var state = "available";
        fixture.Wire.Reply = request =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications")
            {
                ExpectRequest(request, HttpMethod.Get, "/api/notifications");
                return Response(FixtureActivityInbox());
            }
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            return Response(PollActivityRead(false, visible: state == "available", member: state != "organizationUnavailable",
                complete: state != "visibilityUnavailable"));
        };
        await using var pipe = await ActivityPipe.StartAsync(fixture);
        var item = Ok(await pipe.RoundTripAsync("notificationInbox.read", new { schemaVersion = 1 })).GetProperty("items")[0];
        Check(item.GetProperty("pollId").ValueEquals(PollId) && item.GetProperty("actionEntityId").ValueEquals("COMMUNITY:" + CommunityCode),
            "the production route carries an authorized poll ID and its composite organization");
        var count = 0;
        foreach (var wanted in new[] { "available", "pollUnavailable", "visibilityUnavailable", "organizationUnavailable" })
        {
            if (count++ == 2) fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            state = wanted;
            var result = Ok(await pipe.RoundTripAsync("notificationInbox.resolveActivity", new
            {
                schemaVersion = 1, reference = item.GetProperty("reference").GetString()
            }));
            Check(result.GetProperty("pollId").ValueEquals(PollId) && result.GetProperty("status").ValueEquals(wanted),
                "click resolves the current visibility of the original poll through the pipe");
            if (wanted != "pollUnavailable") continue;
            // The first two clicks spent this minute's reads; a third is throttled.
            var throttled = Ok(await pipe.RoundTripAsync("notificationInbox.resolveActivity", new
            {
                schemaVersion = 1, reference = item.GetProperty("reference").GetString()
            }));
            Check(throttled.GetProperty("status").ValueEquals("readBudgetExceeded"),
                "a throttled click names the throttle instead of claiming the poll is invisible");
        }
    }
}
