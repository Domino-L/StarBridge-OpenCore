using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Organizations;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

/// Display gate only. Mutations still pass the existing authorization policy.
internal static class OfficialFleetRoleEditProjection
{
    internal static JsonElement Apply(object page, JsonElement? management)
    {
        // Materialize exactly the released Bridge shape before adding fields.
        // Default serialization here would turn omitted optionals into nulls.
        var result = JsonNode.Parse(BridgePayload.From(page).GetRawText())!.AsObject();
        foreach (var member in result["members"]!.AsArray())
        {
            var row = member!.AsObject();
            var reason = Reason(row["isSelf"]?.GetValue<bool>() == true,
                row["officialRankValue"]?.GetValue<int>(), management);
            row["officialFleetRoleEditable"] = reason is null;
            if (reason is not null) row["officialFleetRoleEditReason"] = reason;
        }
        return JsonSerializer.SerializeToElement(result, BridgeProtocol.JsonOptions);
    }

    internal static string? Reason(bool self, int? rank, JsonElement? management)
    {
        if (self) return "self";
        if (rank == 1) return "fixedRank";
        if (management is not { } decision) return "noManagementPermission";
        var reason = decision.GetProperty("reason").GetString();
        if (reason == OrganizationRankAuthority.StaleReason || reason is "rankExpired" or "membershipExpired")
            return "evidenceStale";
        if (decision.GetProperty("state").GetString() == "allowed") return null;
        return reason switch
        {
            "verifiedLeaderRequired" or "rootNotEligible" => "rankInsufficient",
            "rootActivationNotCurrent" => "managementInactive",
            _ => "noManagementPermission"
        };
    }
}
