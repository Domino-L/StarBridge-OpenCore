using System.Net;
using System.Text;
using System.Text.Json;
using StarBridge.Core.Identity;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Auth;

/// <summary>The achievement read sample shared with Flutter and the server tests.</summary>
internal static class AchievementReadContractTests
{
    private sealed class Vault : ITokenVault
    {
        public void SaveRefreshToken(string a, string b) => throw new Exception("Unexpected credential write");
        public string? LoadRefreshToken(string a) => null;
        public string? LoadActiveAccountKey() => null;
        public void DeleteRefreshToken(string a) => throw new Exception("Unexpected credential delete");
    }
    private sealed class Handler(string body, HttpStatusCode status = HttpStatusCode.OK) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(new HttpResponseMessage(status)
            { Content = new StringContent(body, Encoding.UTF8, "application/json") });
    }
    private static void Require(bool value, string message) { if (!value) throw new InvalidOperationException(message); }

    private static string SamplePath() =>
        Path.Combine(HostTestSource.Root, "contracts", "achievements", "read-response.json");

    private static async Task<AchievementSnapshot> Read(string body, HttpStatusCode status = HttpStatusCode.OK)
    {
        using var handler = new Handler(body, status);
        var http = new ScmHttpClient(handler);
        var options = new ScmOAuthOptions("fixture-scm", new("http://127.0.0.1:3000/"), new("http://127.0.0.1:18080/"),
            new("http://127.0.0.1:18082/"), "starbridge-desktop", "starbridge-api",
            "profile.read presence.write game_identity.read", "/oauth/callback");
        var session = new ScmOAuthSession("fixture-scm", "synthetic-contract", "Synthetic", "synthetic-access",
            DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "presence.write", "game_identity.read"],
            GameIdentityHandle: "Pilot_A", GameIdentityStatus: ScmGameIdentityStatus.Verified);
        var root = Path.Combine(Path.GetTempPath(), "sb-ach-contract-" + Guid.NewGuid().ToString("N"));
        try
        {
            using var host = new ScmAccountBridgeHost(new OAuthPkceClient(http, new Vault(), options),
                new ScmProfileCacheStore(root), "fixture", () => null, initialSession: session, initialGeneration: 1);
            var remote = (IAchievementRemote)host;
            return await remote.ReadAchievementsAsync(host.CurrentContext!, 1, default);
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    // The complete-response switch is opt-in: a reader that does not pass it keeps
    // accepting any 2xx exactly as before (shared OAuthPkceClient path).
    private static async Task<long?> ReadReputationWithoutSwitch(HttpStatusCode status)
    {
        using var handler = new Handler("{\"subject\":\"synthetic-contract\",\"reputation\":5}", status);
        var http = new ScmHttpClient(handler);
        var options = new ScmOAuthOptions("fixture-scm", new("http://127.0.0.1:3000/"), new("http://127.0.0.1:18080/"),
            new("http://127.0.0.1:18082/"), "starbridge-desktop", "starbridge-api",
            "profile.read presence.write game_identity.read", "/oauth/callback");
        var session = new ScmOAuthSession("fixture-scm", "synthetic-contract", "Synthetic", "synthetic-access",
            DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "presence.write", "game_identity.read"],
            GameIdentityHandle: "Pilot_A", GameIdentityStatus: ScmGameIdentityStatus.Verified);
        var client = new OAuthPkceClient(http, new Vault(), options);
        return (await client.ReadMarketplaceReputationAsync(session, default)).Point;
    }

    internal static async Task Run()
    {
        using var sample = JsonDocument.Parse(await File.ReadAllTextAsync(SamplePath()));
        var released = sample.RootElement.GetProperty("releasedClientProgress");
        var releasedKeys = released.GetProperty("keys").EnumerateArray().Select(key => key.GetString()!).ToHashSet();
        var maximum = released.GetProperty("maximumKeys").GetInt32();
        foreach (var name in new[] { "empty", "withoutCities", "withCities", "withStations", "withContracts" })
        {
            var expected = sample.RootElement.GetProperty(name);
            var snapshot = await Read(expected.GetRawText());
            var earned = expected.GetProperty("earnedAt").EnumerateObject().ToArray();
            Require(snapshot.EarnedAt.Count == earned.Length && earned.All(p =>
                snapshot.EarnedAt.TryGetValue(p.Name, out var at) && at == p.Value.GetDateTimeOffset()),
                $"{name}: every sampled award and its time are decoded");
            if (!expected.TryGetProperty("progress", out var progressValue))
            {
                Require(snapshot.Progress is null, "station markers require no new progress keys");
                continue;
            }
            var progress = progressValue.EnumerateObject().ToArray();
            Require(snapshot.Progress is { } read && read.Count == progress.Length &&
                progress.All(p => read.GetValueOrDefault(p.Name, -1) == p.Value.GetInt32()), $"{name}: progress is decoded");
            // A released client must read every account shape that has never reported a city.
            if (name != "withCities")
                Require(progress.Length <= maximum && progress.All(p => releasedKeys.Contains(p.Name)),
                    $"{name}: the sample stays inside the released client's rule");
        }
        foreach (var key in new[] { "journey-levski", "journey-pyro-majors", "journey-pyro-all", "journey-grimhex", "journey-station-rr-p2-l4", "contract-tsg-swift" })
        {
            var body = JsonSerializer.Serialize(new { schemaVersion = 1, earnedAt = new Dictionary<string, string>(), progress = new Dictionary<string, int> { [key] = 1 } });
            try { await Read(body); throw new Exception("new progress key admitted: " + key); }
            catch (InvalidDataException) { }
        }
        // R1 P1-3: a well-formed partial body must never read as the complete collection
        // (it would become the own-celebration baseline).
        foreach (var status in new[] { HttpStatusCode.PartialContent, HttpStatusCode.NonAuthoritativeInformation })
        {
            var partial = false;
            try { await Read(sample.RootElement.GetProperty("withCities").GetRawText(), status); }
            catch (Exception) { partial = true; }
            Require(partial, $"HTTP {(int)status} collection is rejected as incomplete");
        }
        Require(await ReadReputationWithoutSwitch(HttpStatusCode.PartialContent) == 5 &&
            await ReadReputationWithoutSwitch(HttpStatusCode.OK) == 5,
            "Readers without the complete-response switch still accept 206 as before");
        Console.WriteLine("PASS achievement read contract: 5 samples, 6 rejected progress keys, 2 rejected partial statuses, other readers unchanged");
    }
}
