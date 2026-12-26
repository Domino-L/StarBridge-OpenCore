using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class ContractAchievementTests
{
    // No sockets, DNS, credentials or session setup. Inspect the final request in memory.
    private sealed class TotalTransport : HttpMessageHandler
    {
        internal bool Expected;
        internal int Seen;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var present = request.Headers.TryGetValues("X-StarBridge-Achievement-Sets", out var values);
            Require(present == Expected && (!present || values!.SequenceEqual(["contract-totals,contract-orison,collected-items"])),
                "achievement set header on " + request.RequestUri!.AbsolutePath);
            Seen++;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK));
        }
    }

    private static async Task TotalHeaders()
    {
        var sink = new TotalTransport();
        using var client = new HttpMessageInvoker(new ScmHttpHandler { InnerHandler = sink });
        async Task Check(string host, HttpMethod method, string path, bool expected)
        {
            sink.Expected = expected;
            var before = sink.Seen;
            using var request = new HttpRequestMessage(method, $"https://{host}/app-api/starbridge/v1/{path}");
            using var response = await client.SendAsync(request, default);
            Require(sink.Seen == before + 1, "one in-memory send");
        }
        foreach (var (method, route) in new[] {
            (HttpMethod.Get, "achievements"), (HttpMethod.Get, "achievements/rarity"),
            (HttpMethod.Post, "achievements/observations/first-entry"), (HttpMethod.Post, "achievements/observations/city"),
            (HttpMethod.Post, "achievements/observations/contract"), (HttpMethod.Post, "achievements/observations/hangar"),
            (HttpMethod.Get, "personal-profile"), (HttpMethod.Patch, "personal-profile"),
            (HttpMethod.Patch, "personal-profile/presentation"), (HttpMethod.Get, "personal-profile/visitor/example"),
            (HttpMethod.Post, "personal-profile/visitor/scm-member"), (HttpMethod.Post, "personal-profile/visitor-legacy"),
            (HttpMethod.Get, "points/entries?limit=20&before=1") })
        {
            await Check("java.example.test", method, route, true);
            foreach (var host in new[] { "scm.flowcld.com", "FLOWCLD.xyz", "img.cdn.flowcld.top." })
                await Check(host, method, route, true); // our Java is reached through these origins
        }
        foreach (var route in new[] { "achievements/scm", "achievements/leaderboards/tsg-swift",
            "points/catalog", "me", "personal-profile/visitor/example/salute" })
            await Check("java.example.test", HttpMethod.Get, route, false);
    }

    private static Task TotalResponses()
    {
        var json = new JsonSerializerOptions(JsonSerializerDefaults.Web) {
            UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow };
        T Decode<T>(string fields) => JsonSerializer.Deserialize<T>(
            """{"schemaVersion":1,"earnedAt":{"contract-total-10":"2026-10-01T00:00:00Z"},"progress":{}""" + fields + "}", json)!;
        var old = Decode<AchievementSnapshot>("");
        old.Validate();
        Require(old.CompletedContracts is null, "old read remains unknown");
        var read = Decode<AchievementSnapshot>(",\"completedContracts\":12,\"contractProgress\":{\"contract-tsg-veteran\":3}")
            .WithContractProgress();
        read.Validate();
        Require(read.CompletedContracts == 12 && read.Progress?["contract-tsg-veteran"] == 3, "both counters survive a read");
        foreach (var extra in new[] { "", ",\"completedContracts\":0", ",\"completedContracts\":13" })
        {
            int? expected = extra.Length == 0 ? null : extra.EndsWith('0') ? 0 : 13;
            var entry = Decode<AchievementReceipt>(",\"newlyEarned\":false" + extra);
            var city = Decode<CityAchievementReceipt>(",\"newlyEarned\":[]" + extra);
            var hangar = Decode<HangarAchievementReceipt>(",\"newlyEarned\":[]" + extra);
            var contract = Decode<ContractAchievementReceipt>(",\"newlyEarned\":[\"contract-total-10\"]" + extra);
            entry.Snapshot.Validate(); city.Validate(); hangar.Validate(); contract.Validate();
            foreach (var snapshot in new[] { entry.Snapshot, city.Snapshot, hangar.Snapshot, contract.Snapshot })
            {
                Require(snapshot.CompletedContracts == expected && snapshot.EarnedAt.ContainsKey("contract-total-10"),
                    "receipt retains grants and optional count");
                Require(read.MergeConfirmed(snapshot).CompletedContracts == (expected == 13 ? 13 : 12),
                    "partial or replayed receipt keeps confirmed count");
            }
        }
        string[] seven = ["contract-first", "contract-tsg-lead", "contract-tsg-complete", "contract-tsg-deathless",
            "contract-tsg-swift", "contract-tsg-veteran", "contract-total-10"];
        new ContractAchievementReceipt(1, seven.ToDictionary(id => id, _ => Ended), seven).Validate();
        try { (read with { CompletedContracts = -1 }).Validate(); throw new Exception("negative total admitted"); }
        catch (InvalidDataException) { }
        return Task.CompletedTask;
    }

    private static async Task TotalBridge()
    {
        var root = Root();
        var cloud = new Cloud { CompletedContracts = 10 };
        cloud.Earned["contract-total-10"] = Ended;
        var changes = 0;
        using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 1), () => null,
            _ => changes++, startTimer: false);
        var request = BridgeEnvelope.Request("achievements.read", "totals", 1, new { schemaVersion = 1 }, Owner);
        var payload = (await runtime.DispatchAsync(request, default)).Response.Payload;
        Require(payload.GetProperty("completedContracts").GetInt32() == 10 &&
            payload.GetProperty("earnedAt").TryGetProperty("contract-total-10", out _), "bridge count and grant");
        var before = changes;
        cloud.CompletedContracts = 11;
        await runtime.TickAsync(true);
        Require(changes == before + 1, "counter-only change invalidates Flutter");
        cloud.CompletedContracts = null;
        await runtime.TickAsync(true);
        payload = (await runtime.DispatchAsync(request, default)).Response.Payload;
        Require(!payload.TryGetProperty("completedContracts", out var count) || count.ValueKind == JsonValueKind.Null,
            "complete legacy read clears the count");

        var store = new OfflineAccountStore(root);
        store.Observe(Owner, "Fixture", () => true);
        store.ObserveAchievements(Owner, new(1, cloud.Earned) { CompletedContracts = 11 }, () => true);
        var cached = store.ReadSelectedAchievements(Owner, () => true)?.Collection;
        Require(cached is { CompletedContracts: null } && cached.EarnedAt.ContainsKey("contract-total-10") &&
            !JsonSerializer.Serialize(cached, new JsonSerializerOptions(JsonSerializerDefaults.Web)).Contains("completedContracts"),
            "offline display retains grants without adding a field to the strict local schema");
    }
}
