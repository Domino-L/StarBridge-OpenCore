using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

internal static class OfficialFleetRoleEditProjectionTests
{
    internal static Task ReasonsAndCompatibility()
    {
        JsonElement Decision(string state, string reason) =>
            JsonSerializer.SerializeToElement(new { state, reason });
        var allowed = Decision("allowed", "explicitRootDelegation");
        var cases = new (bool Self, int? Rank, JsonElement? Decision, string? Reason)[]
        {
            (true, 3, allowed, "self"),
            (false, 1, allowed, "fixedRank"),
            (false, 3, Decision("denied", "verifiedLeaderRequired"), "rankInsufficient"),
            (false, 3, Decision("denied", "rootNotEligible"), "rankInsufficient"),
            (false, 3, Decision("unavailable", "membershipEvidenceStale"), "evidenceStale"),
            (false, 3, Decision("denied", "notGranted"), "noManagementPermission"),
            (false, 3, Decision("denied", "rootActivationNotCurrent"), "managementInactive"),
            (false, 3, null, "noManagementPermission"),
            (false, 3, allowed, null),
        };
        foreach (var item in cases)
        {
            var page = JsonSerializer.SerializeToElement(new { schemaVersion = 1,
                members = new[] { new { memberRef = "fixture", isSelf = item.Self, officialRankValue = item.Rank } } });
            var row = OfficialFleetRoleEditProjection.Apply(page, item.Decision).GetProperty("members")[0];
            Check(row.GetProperty("officialFleetRoleEditable").GetBoolean() == (item.Reason is null), "editable follows policy");
            Check(item.Reason is null
                ? !row.TryGetProperty("officialFleetRoleEditReason", out _)
                : row.GetProperty("officialFleetRoleEditReason").GetString() == item.Reason, "stable reason projection, omitted when editable");
            Check(row.GetProperty("memberRef").GetString() == "fixture", "existing row preserved");
            Check(!page.GetProperty("members")[0].TryGetProperty("officialFleetRoleEditable", out _), "input unchanged");
        }
        PreservesReleasedWireShape(allowed);
        Console.WriteLine("PASS role edit reasons (9 cases) and released wire shape compatibility");
        return Task.CompletedTask;
    }

    private static void PreservesReleasedWireShape(JsonElement allowed)
    {
        // Exercise the real read-model -> Bridge serialization seam, including
        // optional fields that the released serializer omits (notably isSelf).
        using var data = JsonDocument.Parse("""
            {"list":[{"userId":7,"nickname":"Fixture","joinTime":null}],"total":1}
            """);
        var model = OfficialFleetReadModel.Members(data.RootElement, "officialFleet:7", 1, 50, "", _ => "fixture");
        var before = BridgePayload.From(model);
        foreach (var decision in new[] { allowed, JsonSerializer.SerializeToElement(new { state = "denied", reason = "notGranted" }) })
        {
            var projected = OfficialFleetRoleEditProjection.Apply(model, decision);
            var after = JsonNode.Parse(projected.GetRawText())!.AsObject();
            foreach (var node in after["members"]!.AsArray())
            {
                var row = node!.AsObject();
                Check(row.Remove("officialFleetRoleEditable"), "new editable field present");
                if (decision.GetProperty("state").GetString() == "allowed")
                    Check(!row.ContainsKey("officialFleetRoleEditReason"), "editable reason omitted");
                else
                    Check(row.Remove("officialFleetRoleEditReason"), "denied reason present");
            }
            Check(after.ToJsonString(BridgeProtocol.JsonOptions) == before.GetRawText(),
                "Except for the two new fields, released JSON is byte-for-byte identical");
            Check(!projected.GetProperty("members")[0].TryGetProperty("isSelf", out _), "absent isSelf stays absent");
        }
    }

    private static void Check(bool condition, string message)
    { if (!condition) throw new InvalidOperationException(message); }
}
