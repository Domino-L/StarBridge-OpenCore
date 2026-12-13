using System.Net;
using System.Text.Json;
using StarBridge.Core.Organizations;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task OfficialFleetGovernanceCompatibilityAsync()
    {
        using var fixture = new Fixture();
        const string sourceRef = "officialFleet:7";
        var scopeKey = new string('0', 64);
        var rootControls = new[] { "activate", "delegate", "recover" }
            .Select(action => new { action, state = "denied", reason = "notGranted" }).ToArray();
        var decision = new { state = "allowed", reason = "explicitRootDelegation" };
        OrganizationRankPermission[] modernRanks = [new(1, false, false, false, true, false),
            .. OrganizationRankPermissions.Defaults.Select(row => row with { Polls = true, Events = false })];
        foreach (var capabilityIds in new IReadOnlyList<string>[]
        {
            OrganizationCapabilityCatalog.Legacy,
            OrganizationCapabilityCatalog.Version2,
            [.. OrganizationCapabilityCatalog.Version2, .. OrganizationCapabilityCatalog.Activities]
        })
        foreach (var ranks in new IReadOnlyList<OrganizationRankPermission>[] { OrganizationRankPermissions.Defaults, modernRanks })
        {
            var capabilities = capabilityIds.Select(capability => new { capability, state = "allowed", reason = "explicitRootDelegation" }).ToArray();
            fixture.Wire.Reply = request =>
            {
                var path = "/api/official-fleets/governance/context?sourceRef=" + Uri.EscapeDataString(sourceRef);
                ExpectRequest(request, HttpMethod.Get, path);
                Check(request.Headers.GetValues("X-StarBridge-Governance-Capabilities").SequenceEqual(new[] { "2" }),
                    "keep the V2 header for relays that ignore the activity header");
                return Response(new { schemaVersion = 1, sourceRef, scopeKey, policyRevision = 0, capabilities,
                    rootAuthority = new { providerState = "observed", controls = rootControls } });
            };
            var context = Ok(await fixture.DispatchAsync("officialFleet.readGovernanceContext",
                new { schemaVersion = 1, sourceRef, include = new[] { "role", "activitiesV1" } }));
            Check(context.GetProperty("capabilities").GetArrayLength() == capabilityIds.Count, "context accepts the negotiated set");
            var v2 = Ok(await fixture.DispatchAsync("officialFleet.readGovernanceContext",
                new { schemaVersion = 1, sourceRef, include = new[] { "capabilitiesV2" } }));
            Check(v2.GetProperty("capabilities").GetArrayLength() == Math.Min(4, capabilityIds.Count),
                "existing V2 consumers still receive at most four capabilities");

            fixture.Wire.Reply = request =>
            {
                var path = "/api/official-fleets/governance/roles/templates?sourceRef=" + Uri.EscapeDataString(sourceRef) + "&offset=0";
                ExpectRequest(request, HttpMethod.Get, path);
                Check(request.Headers.GetValues("X-StarBridge-Governance-Capabilities").SequenceEqual(new[] { "2" }),
                    "role templates keep the legacy negotiation as well");
                return Response(new
                {
                    schemaVersion = 1, state = "available", sourceRef, scopeKey, authorityBinding = scopeKey,
                    policyRevision = 0, offset = 0, totalCount = 1, nextOffset = (int?)null,
                    access = new { read = decision, create = decision, updateMetadata = decision },
                    creationCapabilities = capabilities,
                    roles = new[] { new { roleKey = "fixture-role", permissionVersion = 1, metadataRevision = 1, enabled = true,
                        permissions = capabilityIds.Select(id => new OrganizationCapabilityPermission(id, true, false)).ToArray(),
                        metadata = (object?)null } }
                });
            };
            var templates = Ok(await fixture.DispatchAsync("officialFleet.readRoleTemplates",
                new { schemaVersion = 1, sourceRef, include = new[] { "policyV2", "activitiesV1" } }));
            Check(templates.GetProperty("creationCapabilities").GetArrayLength() == capabilityIds.Count &&
                templates.GetProperty("roles")[0].GetProperty("permissions").GetArrayLength() == capabilityIds.Count,
                "role templates and individual rights accept all three negotiated sets");
            templates = Ok(await fixture.DispatchAsync("officialFleet.readRoleTemplates",
                new { schemaVersion = 1, sourceRef, include = new[] { "policyV2" } }));
            Check(templates.GetProperty("creationCapabilities").GetArrayLength() == Math.Min(4, capabilityIds.Count) &&
                templates.GetProperty("roles")[0].GetProperty("permissions").GetArrayLength() == Math.Min(4, capabilityIds.Count),
                "V2 role templates preserve the existing projection");

            fixture.Wire.Reply = request =>
            {
                var path = "/api/official-fleets/governance/ranks?sourceRef=" + Uri.EscapeDataString(sourceRef);
                ExpectRequest(request, HttpMethod.Get, path);
                return Response(new { schemaVersion = 1, state = "available", sourceRef, scopeKey, policyRevision = 0, write = decision, rows = ranks });
            };
            var rankPolicy = Ok(await fixture.DispatchAsync("officialFleet.readRankPolicy",
                new { schemaVersion = 1, sourceRef, include = new[] { "activitiesV1" } }));
            Check(rankPolicy.GetProperty("rows").GetArrayLength() == ranks.Count, "four and five ranks both round-trip");

            var writeCalls = 0;
            fixture.Wire.Send = async (request, cancellationToken) =>
            {
                ExpectRequest(request, HttpMethod.Post, "/api/official-fleets/governance/ranks/update",
                    activityVersion: ranks.Count == 5);
                using var data = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(cancellationToken));
                var rows = data.RootElement.GetProperty("rows");
                Check(rows.GetArrayLength() == ranks.Count, "write preserves the negotiated rank shape");
                if (ranks.Count == 5)
                {
                    var leader = rows.EnumerateArray().Single(row => row.GetProperty("rankValue").GetInt32() == 1);
                    Check(leader.GetProperty("polls").GetBoolean() && !leader.GetProperty("events").GetBoolean() &&
                        !leader.GetProperty("announcements").GetBoolean() && !leader.GetProperty("rally").GetBoolean() &&
                        !leader.GetProperty("audit").GetBoolean(), "rank 1 changes only polls and events");
                }
                else Check(rows.EnumerateArray().All(row => !row.TryGetProperty("polls", out _) &&
                    !row.TryGetProperty("events", out _)), "older relay keeps its four-row write");
                writeCalls++;
                return Response(new { schemaVersion = 1, state = "accepted", operationId = "fixture-rank-edit", policyRevision = 1, auditSequence = 1 });
            };
            var edited = ranks.Select(row => row.RankValue == 1 ? row with { Announcements = true, Rally = true, Audit = true } : row);
            var result = Ok(await fixture.DispatchAsync("officialFleet.writeRankPolicy", new
            {
                schemaVersion = 1, sourceRef, operationId = "fixture-rank-edit", expectedPolicyRevision = 0,
                rows = JsonSerializer.SerializeToElement(edited, Json)
            }));
            Check(result.GetProperty("state").GetString() == "accepted" && writeCalls == 1,
                "the relay version is handled in a single write");
        }
    }

    private static async Task DefaultRankReadPreservesFlutter073RowsAsync()
    {
        using var fixture = new Fixture();
        const string sourceRef = "officialFleet:7";
        OrganizationRankPermission[] advancedRows = [new(1, false, false, false, true, false),
            .. OrganizationRankPermissions.Defaults.Select(row => row with { Polls = false, Events = true })];
        var rankResponse = new
        {
            schemaVersion = 1, state = "available", sourceRef, scopeKey = new string('0', 64), policyRevision = 2,
            write = new { state = "allowed", reason = "explicitRootDelegation" },
            rows = advancedRows
        };
        var fiveRows = JsonSerializer.SerializeToElement(rankResponse, Json).GetProperty("rows");
        Check(!AcceptsFlutter073Ranks(fiveRows), "the 0.7.3 parser rejects five rows");
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/official-fleets/governance/ranks?sourceRef=officialFleet%3A7", activityVersion: false);
            return Response(rankResponse);
        };
        var legacy = Ok(await fixture.DispatchAsync("officialFleet.readRankPolicy", new { schemaVersion = 1, sourceRef }));
        var rows = legacy.GetProperty("rows");
        Check(AcceptsFlutter073Ranks(rows) && rows.EnumerateArray().Zip(fiveRows.EnumerateArray().Skip(1)).All(pair =>
            pair.First.EnumerateObject().Select(p => p.Name).ToHashSet().SetEquals(["rankValue", "announcements", "rally", "audit"]) &&
            pair.First.EnumerateObject().All(p => p.Value.GetRawText() == pair.Second.GetProperty(p.Name).GetRawText())),
            "the default projection supplies the same four ranks, flags and values as 0.7.3");

        static bool AcceptsFlutter073Ranks(JsonElement ranks) => ranks.GetArrayLength() == 4 &&
            ranks.EnumerateArray().Select(rank => rank.GetProperty("rankValue").GetInt32()).ToHashSet().SetEquals([2, 3, 4, 5]);
    }
}
