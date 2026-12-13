using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;

internal static partial class OfficialFleetAnnouncementManagementClientTests
{
    private static readonly Uri ActivityOrigin = new("https://activity.example.invalid/");
    private const string DaysRoot = "/app-api/starbridge/v1/activities/announcement-days/";

    internal static async Task AnnouncementDaysWritesAsync()
    {
        foreach (var (action, native, clear, includeReceipt, remoteStatus, expected) in new[]
        {
            ("publish", true, false, true, HttpStatusCode.OK, "saved"),
            ("publish", true, false, false, HttpStatusCode.OK, "saved"),
            ("edit", true, false, true, HttpStatusCode.OK, "saved"),
            ("publish", true, false, true, HttpStatusCode.Forbidden, "failed"),
            ("edit", true, true, false, HttpStatusCode.OK, "cleared"),
            ("withdraw", true, true, false, HttpStatusCode.OK, "unchanged"),
            ("withdraw", true, true, false, HttpStatusCode.ServiceUnavailable, "unchanged"),
            ("edit", false, false, true, HttpStatusCode.OK, "unchanged"),
            ("withdraw", false, true, false, HttpStatusCode.OK, "unchanged")
        })
        {
            using var scene = new Driver(native: native);
            scene.Handler.IncludeItemReceipt = includeReceipt;
            scene.Handler.DayStatus = remoteStatus;
            var intent = scene.Intent(await scene.Open(), Guid.NewGuid().ToString("N"), action);
            var request = JsonNode.Parse(intent.GetRawText())!.AsObject();
            if (action != "withdraw") request["relatedDays"] = clear ? null : new JsonObject
            {
                ["startsOn"] = "2030-03-01", ["endsOn"] = "2030-03-02", ["label"] = "Fixture label"
            };
            intent = JsonSerializer.SerializeToElement(request);
            var receipt = await scene.Send(intent);
            Check(Status(receipt) == "accepted" && receipt.GetProperty("relatedDays").ValueEquals(expected),
                "Announcement success is independent of the related dates result");
            Check(scene.Handler.Last is { } posted && !posted.TryGetProperty("relatedDays", out _),
                "The existing announcement command does not contain activity dates");
            if (native)
            {
                var (path, body) = scene.Handler.DayWrites.Single();
                Check(path == DaysRoot + (clear ? "clear" : "save") &&
                    body.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET") && body.GetProperty("scopeId").ValueEquals("7") &&
                    body.GetProperty("announcementId").ValueEquals(action == "publish" ? "new-item" : "private-item"),
                    "Related dates mutation is addressed to the committed announcement");
                Check(clear ? body.EnumerateObject().Count() == 3 :
                    body.GetProperty("itemRevision").ValueEquals("2") && body.GetProperty("startsOn").ValueEquals("2030-03-01") &&
                    body.GetProperty("endsOn").ValueEquals("2030-03-02") && body.GetProperty("label").ValueEquals("Fixture label"),
                    "Related dates payload uses the new item revision or clear shape");
            }
            var delivered = await scene.Send(intent);
            // The days' result is not journaled: 0.7.3 rejects unknown journal fields
            // after a rollback, so a redelivery reports the days as unchanged.
            Check(Status(delivered) == "accepted" && delivered.GetProperty("relatedDays").ValueEquals("unchanged") &&
                scene.Handler.Posts == 1 && scene.Handler.DayWrites.Count == (native ? 1 : 0),
                "Redelivery preserves the confirmed result without replaying either write");
        }
        using (var scene = new Driver(native: true))
        {
            var intent = scene.Intent(await scene.Open(), Guid.NewGuid().ToString("N"));
            var request = JsonNode.Parse(intent.GetRawText())!.AsObject();
            request["relatedDays"] = new JsonObject { ["startsOn"] = "2030-02-30", ["endsOn"] = null, ["label"] = null };
            await Failure(() => scene.Send(JsonSerializer.SerializeToElement(request)));
            Check(scene.Handler.Posts == 0 && scene.Handler.DayWrites.Count == 0, "Malformed dates are rejected before a write");
            Check((await scene.Send(intent)).GetProperty("relatedDays").ValueEquals("unchanged") &&
                scene.Handler.Posts == 1 && scene.Handler.DayWrites.Count == 0, "Omitting relatedDays preserves the original write");
        }
    }
}
