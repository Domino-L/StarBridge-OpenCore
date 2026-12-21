using System.Text.Json;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private async Task<JsonElement> ProjectOfficialFleetRoleEditAsync(BridgeAccountContext context,
        object page, string sourceRef, CancellationToken token)
    {
        JsonElement? decision = null;
        try
        {
            // The existing ranks read exposes EvaluateManagement's write gate,
            // including activation, verified rank and evidence freshness.
            var body = JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef });
            if (await OfficialFleetGovernanceManagementAsync(context, body, "readRankPolicy", token) is JsonElement policy)
                decision = policy.GetProperty("write").Clone();
        }
        catch (AccountBridgeHostException error) when (error.Code == "membershipEvidenceStale")
        {
            decision = JsonSerializer.SerializeToElement(new { state = "unavailable", reason = "membershipEvidenceStale" });
        }
        catch (AccountBridgeHostException) { /* Failed authority read grants no editing. */ }
        catch (BridgeStaleGenerationException) { throw; }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException or
            InvalidOperationException or KeyNotFoundException or FormatException) { }
        return OfficialFleetRoleEditProjection.Apply(page, decision);
    }
}
