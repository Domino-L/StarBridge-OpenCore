using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.OfficialFleet;

internal static partial class OfficialFleetReadTests
{
    internal static async Task ConnectedProjectionHostFencesAndBatches()
    {
        using var wire = new Handler();
        using var host = Host(wire);
        var owner = host.CurrentContext!;
        var generation = host.Generation;
        const string source = "officialFleet:7";
        host.ObserveFleetNotificationMembership(owner, generation, source);
        var snapshot = new OfficialFleetConnectedSnapshot(owner, generation, source, 1,
            Enumerable.Range(1, 101).Select(id => new OfficialFleetConnectedMember(id,
                id == 1 ? "inGame" : id == 2 ? "away" : "online", null, null, null)).ToArray());
        var batches = new List<int>();
        var changeSource = false;
        wire.Failure = (request, token) => request.RequestUri!.AbsolutePath ==
            "/app-api/starbridge/v1/official-fleet/member-identities" ? Identities(request, token) : null;
        async Task<HttpResponseMessage> Identities(HttpRequestMessage request, CancellationToken token)
        {
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var ids = body.RootElement.GetProperty("memberIds").EnumerateArray().Select(row => row.GetInt64()).ToArray();
            batches.Add(ids.Length);
            var now = DateTimeOffset.UtcNow;
            if (changeSource) host.ObserveFleetNotificationMembership(owner, generation, "officialFleet:8");
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(new { schemaVersion = 2, sourceRef = source,
                members = ids.Select(id => new { memberId = id, state = "visible",
                    businessSubjectId = "scm-v1:" + id.ToString("x64"), callsign = "Pilot " + id,
                    identityObservedAtUtc = now.ToString("O"), identityValidUntilUtc = now.AddSeconds(5).ToString("O") }).ToArray() }) };
        }
        var result = await host.ProjectConnectedMembersAsync(owner, generation, source, () => snapshot, default);
        Require(result.GetProperty("onlineCount").GetInt32() == 101 &&
            result.GetProperty("inGameCount").GetInt32() == 1 && result.GetProperty("awayCount").GetInt32() == 1 &&
            batches.SequenceEqual([100, 1]), "complete list resolves identities in batches without truncating at 100");
        var priorReads = batches.Count;
        foreach (var stale in new[] { snapshot with { Generation = generation + 1 },
            snapshot with { Owner = owner with { Subject = "other" } }, snapshot with { SourceRef = "officialFleet:8" } })
        {
            var unavailable = await host.ProjectConnectedMembersAsync(owner, generation, source, () => stale, default);
            Require(unavailable.GetProperty("availability").GetString() == "unavailable", "stale snapshot does not project");
        }
        var absent = await host.ProjectConnectedMembersAsync(owner, generation, source, () => null, default);
        Require(absent.GetProperty("availability").GetString() == "unavailable" && batches.Count == priorReads,
            "missing/404 snapshot never looks up former identities");
        changeSource = true;
        await Reject(async () => { await host.ProjectConnectedMembersAsync(owner, generation, source, () => snapshot, default); },
            "membership changed during identity resolution must invalidate the reply");
    }
}
