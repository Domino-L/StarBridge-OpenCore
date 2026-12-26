using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Updates;

internal static class FlutterServiceStatusTests
{
    internal static FlutterServiceStatus Modes(string mode, string? normal = null) =>
        new(1, "0.7.5.1", 1, "2026-12-17T00:00:00Z", "2026-12-18T00:00:00Z",
            Enum.GetValues<RelayFeature>().Select(f => JsonNamingPolicy.CamelCase.ConvertName(f.ToString()))
                .Select(name => new ServiceRule(name, name == normal ? "normal" : mode, "relay")).ToArray(),
            "fixture", "");

    internal static async Task CorruptCacheRecovery()
    {
        var root = Directory.CreateTempSubdirectory("sb-status-recovery-");
        try
        {
            using var rsa = RSA.Create(2048);
            var keys = new Dictionary<string,string> { ["fixture"] = rsa.ToXmlString(false) };
            ServiceStatusStore Store() => new(root.FullName, "0.7.5.1", keys);
            var candidate = Modes("normal") with { Sequence = 10 };
            int requests = 0;
            using var http = new HttpClient(new Handler(_ =>
            {
                requests++;
                var signature = rsa.SignData(Encoding.UTF8.GetBytes(candidate.Payload()),
                    HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
                var bytes = JsonSerializer.SerializeToUtf8Bytes(candidate with { Signature = Convert.ToBase64String(signature) },
                    new JsonSerializerOptions(JsonSerializerDefaults.Web));
                return new(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
            }));
            Task<FlutterServiceStatus?> Refresh() => Store().RefreshAsync(http,
                [new("jp", "https://fixture.invalid/release/v3.json")], null,
                () => DateTimeOffset.Parse("2026-12-17T01:00:00Z"), default, () => { });
            Check(Store().Restore() is null && (await Refresh())?.Sequence == 10, "empty cache admits signed status");
            var folder = AutoUpdateDirectories.Open(root.FullName, false)!.Root.Path;
            var main = Path.Combine(folder, "service-status-0.7.5.1.json");
            var highest = Path.Combine(folder, "highest-seq-service-status-0.7.5.1.json");
            File.WriteAllText(main, "{");
            candidate = Modes("retired") with { Sequence = 9 };
            Check((await Refresh())?.Sequence == 10 && requests == 2, "truncation cannot lower the signed floor");
            candidate = candidate with { Sequence = 11, IssuedAt = "2026-12-16T00:00:00Z" };
            Check((await Refresh())?.Sequence == 10, "earlier issuedAt rejected");
            File.WriteAllText(main, File.ReadAllText(highest).Replace("normal", "paused"));
            candidate = Modes("retired") with { Sequence = 11 };
            var policy = new RelayServicePolicy();
            policy.Apply(await Refresh());
            Check(requests == 4 && policy.AllBlocked && Store().Restore()?.Sequence == 11, "signed retirement repairs cache");
            int sends = 0;
            using var guarded = new HttpClient(new RelayServicePolicy.Guard(new Handler(_ =>
            {
                sends++;
                return new(HttpStatusCode.OK);
            }), policy));
            try { using var response = await guarded.GetAsync("https://fixture.invalid/api/future"); }
            catch (AccountBridgeHostException e) when (e.Code == "service.retired") { }
            Check(sends == 0, "recovered policy covers unclassified relay routes");
            File.WriteAllText(highest, "invalid");
            Check(Store().Restore()?.Sequence == 11, "primary independently restored");
            File.WriteAllText(main, "{}");
            Check(Store().Restore() is null, "no trusted copy");
            candidate = Modes("paused") with { Sequence = 12 };
            Check((await Refresh())?.Sequence == 12 && requests == 5, "two corrupt copies allow repair");
        }
        finally { root.Delete(true); }
    }

    // Sign-in, session and account support follow only an explicit account entry or a full retirement.
    internal static Task AccountIsolation()
    {
        var policy = RelayServicePolicy.Current;
        string[] paths = ["/api/auth/session", "/api/session/refresh", "/api/trust-safety/x", "/api/appeals",
            "/api/support/daily", "/api/achievements/ideas", "/api/profiles/me"];
        FlutterServiceStatus Legacy(string mode) => Modes(mode) with {
            Services = Modes(mode).Services.Where(r => r.Feature != "account").ToArray() };
        try
        {
            policy.Apply(Legacy("paused"));
            Check(policy.Modes["account"] == "normal", "missing account entry means not suspended");
            foreach (var path in paths)
            {
                policy.RequirePath(path, false);
                Check(RelayServicePolicy.Features(path) is [RelayFeature.Account], "account route " + path);
            }
            Check(RelayServicePolicy.Features("/api/players/realtime") is [RelayFeature.Presence], "player realtime stays presence");
            policy.Apply(Modes("normal", null) with { Services = Modes("normal").Services
                .Select(r => r.Feature == "presence" ? r with { Mode = "paused" } : r).ToArray() });
            foreach (var path in paths) policy.RequirePath(path, false);
            // The community client keeps its organization check, then follows the account entry too.
            FlutterServiceStatus With(string feature) => Modes("normal") with { Services = Modes("normal").Services
                .Select(r => r.Feature == feature ? r with { Mode = "paused" } : r).ToArray() };
            policy.Apply(With("account"));
            Check(Throws(() => policy.RequirePath("/api/auth/session", true)) == "service.paused", "community session follows account pause");
            policy.Apply(With("organizations"));
            Check(Throws(() => policy.RequirePath("/api/auth/session", true)) == "service.paused", "community session follows organization pause");
            Check(policy.PathBlocked("/api/auth/session") == false, "organization pause leaves plain session open");
            policy.Apply(With("presence"));
            Check(!policy.PathBlocked("/api/auth/session", true) && !policy.PathBlocked("/api/auth/session"), "presence pause leaves session open");
            policy.Apply(Legacy("retired"));
            foreach (var path in paths)
                Check(Throws(() => policy.RequirePath(path, false)) == "service.retired", "full retirement closes " + path);
            policy.Apply(Modes("normal") with { Services = Modes("normal").Services
                .Select(r => r.Feature == "account" ? r with { Mode = "paused" } : r).ToArray() });
            foreach (var path in paths)
                Check(Throws(() => policy.RequirePath(path, false)) == "service.paused", "explicit account pause closes " + path);
        }
        finally { policy.Apply(Modes("normal")); }
        return Task.CompletedTask;
    }

    private static string? Throws(Action action)
    {
        try { action(); return null; }
        catch (AccountBridgeHostException e) { return e.Code; }
    }

    internal static async Task StatsAndFeedback()
    {
        var policy = RelayServicePolicy.Current;
        try
        {
            policy.Apply(Modes("retired"));
            var calls = new List<Uri>();
            using var dispatcher = new StarBridge.HostRuntime.Support.HelpSupportBridgeDispatcher(
                new Uri("https://relay.invalid/"), () => 1, new Handler(request =>
                {
                    calls.Add(request.RequestUri!);
                    return new(HttpStatusCode.OK) { Content = new StringContent("""{"sent":true}""") };
                }), readFeedback: () => (new Uri("https://java.invalid/"), null)) { TickCount = () => 1000 };
            var stats = StarBridge.NativeBridge.BridgeEnvelope.Request("helpSupport.stats", "stats", 1, new { schemaVersion = 1 });
            var blocked = await dispatcher.DispatchAsync(stats);
            Check(calls.Count == 0 && blocked.Response.Error?.Code == "helpSupport.unavailable", "stats blocked locally");
            var reply = await dispatcher.DispatchAsync(StarBridge.NativeBridge.BridgeEnvelope.Request(
                "helpSupport.feedback", "feedback", 1, new { schemaVersion = 1, contact = "", message = "fixture" }));
            Check(calls.Single().AbsoluteUri == "https://java.invalid/app-api/starbridge/v1/feedback" &&
                reply.Response.Payload.GetProperty("sent").GetBoolean(), "Java feedback remains independent");
            policy.Apply(Modes("paused", "shipImages"));
            await dispatcher.DispatchAsync(stats);
            Check(calls.Count == 2 && calls.Last().AbsolutePath == "/api/app-stats", "one normal service allows stats");
        }
        finally { policy.Apply(Modes("normal")); }
    }

    internal static async Task Verify()
    {
        var root = Directory.CreateTempSubdirectory("sb-status-");
        try
        {
            using var rsa = RSA.Create(2048);
            var keys = new Dictionary<string,string> { ["fixture"] = rsa.ToXmlString(false) };
            var now = DateTimeOffset.Parse("2026-12-17T01:00:00Z");
            var initial = new FlutterServiceStatus(1, "0.7.5.1", 10, "2026-12-17T00:00:00Z",
                "2026-12-18T00:00:00Z", [
                    new("friends","paused","relay"), new("organizations","retired","relay"),
                    new("officialFleet","paused","relay"), new("presence","paused","relay"),
                    new("notifications","retired","relay"), new("shipImages","paused","relay"),
                    new("updates","retired","relay") ], "fixture", "");
            byte[] Sign(FlutterServiceStatus status)
            {
                var signature = rsa.SignData(Encoding.UTF8.GetBytes(status.Payload()), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
                return JsonSerializer.SerializeToUtf8Bytes(status with { Signature = Convert.ToBase64String(signature) },
                    new JsonSerializerOptions(JsonSerializerDefaults.Web));
            }
            ServiceStatusStore Store() => new(root.FullName, "0.7.5.1+42", keys);
            byte[]? body = Sign(initial);
            var requests = 0;
            using var http = new HttpClient(new Handler(request =>
            {
                requests++;
                Check(request.RequestUri!.PathAndQuery == "/release/" + FlutterServiceStatus.StatusFile, "fixed mirror resource");
                if (request.RequestUri.Host == "first.invalid") throw new TaskCanceledException();
                return body is null ? new(HttpStatusCode.NotFound) : new(HttpStatusCode.OK) { Content = new ByteArrayContent(body) };
            }));
            Task<FlutterServiceStatus?> Read() => Store().RefreshAsync(http, [
                new("jp", "https://first.invalid/release/v3.json?source=fixture"),
                new("hk", "https://second.invalid/release/v3.json") ], null, () => now, default, () => {});
            var policy = new RelayServicePolicy();
            policy.Apply(await Read());
            Check(requests == 2 && policy.GatewayBlocked && Store().Restore()?.Sequence == 10, "verified and persisted");
            Check(new ServiceStatusStore(root.FullName, "0.7.5.2", keys).Restore() is null, "version scoped");
            var newer = initial with { Sequence = 11 };
            var reset = newer with { Services = initial.Services.Take(6).Select(x => x with { Mode = "normal" }).ToArray() };
            var invalid = Sign(reset);
            invalid = Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(invalid).Replace("normal", "paused"));
            foreach (var rejected in new byte[]?[] {
                null, invalid,
                Sign(reset with { IssuedAt = "2026-12-17T02:00:00Z" }),
                Sign(reset with { Services = [..reset.Services, reset.Services[0]] }),
                Sign(reset with { Sequence = 9 }), Sign(reset with { Sequence = 10 }),
                Sign(reset with { IssuedAt = "2026-12-16T00:00:00Z" }),
                Sign(reset with { ExpiresAt = "2026-12-17T00:30:00Z" }),
                Sign(reset with { Version = "0.7.5.2" }),
                Sign(reset with { Services = [..reset.Services.Skip(1), new("other","normal","relay")] }),
                Sign(reset with { Services = [..reset.Services.Skip(1), new("friends","normal","unknown")] }),
                Sign(reset with { Services = [..reset.Services.Skip(1), new("friends","normal","https://other.invalid")] })
            })
            {
                body = rejected;
                policy.Apply(await Read());
                Check(policy.Blocked(RelayFeature.Friends) && Store().Restore()?.Sequence == 10, "invalid data leaves snapshot untouched");
            }
            var sends = 0;
            Func<HttpResponseMessage> reply = () => new(HttpStatusCode.OK);
            using var transport = new HttpClient(new RelayServicePolicy.Guard(new Handler(request =>
            {
                sends++;
                return reply();
            }), policy)) { BaseAddress = new Uri("https://fixture.invalid") };
            async Task Denied(string path, string code)
            {
                try { using var response = await transport.GetAsync(path); }
                catch (AccountBridgeHostException e) when (e.Code == code && !e.Retryable) { return; }
                throw new Exception("expected local refusal");
            }
            foreach (var path in new[] { "/api/friends", "/api/social/activity", "/api/players/realtime",
                "/api/privacy/events", "/api/official-fleets/governance", "/api/ship-media/mine" })
                for (var i = 0; i < 3; i++) await Denied(path, "service.paused");
            await Denied("/api/fleets/applications", "service.retired");
            await Denied("/api/notifications/read", "service.retired");
            Check(sends == 0, "no retries on wire");
            await Denied("/api/app-stats", "service.paused");
            await Denied("/api/app-stats/heartbeat", "service.paused");
            await Denied("/api/app-stats/v2/heartbeat", "service.paused");
            Check(sends == 0, "mixed retirement and suspension block all stats");
            foreach (var path in new[] { "/release/v3.json", "/api/starbridge/v1/achievements",
                "/api/starbridge/v1/points", "/api/starbridge/v1/social/friends/dm" })
            {
                using var response = await transport.GetAsync(path);
                Check(response.IsSuccessStatusCode, "independent transport");
            }
            now = now.AddDays(2);
            body = null;
            var restarted = new RelayServicePolicy();
            restarted.Apply(Store().Restore());
            Check(restarted.Blocked(RelayFeature.Notifications), "expiry never silently reopens on restart");
            body = Sign(reset with { IssuedAt = "2026-12-19T00:00:00Z", ExpiresAt = "2026-12-20T00:00:00Z" });
            policy.Apply(await Read());
            Check(!policy.GatewayBlocked && Store().Restore()?.Sequence == 11, "higher normal reopens");
            async Task RetryImmediately(int before)
            {
                reply = () => new(HttpStatusCode.OK);
                using var retry = await transport.GetAsync("/api/friends");
                Check(retry.IsSuccessStatusCode && sends == before + 2 && !policy.Blocked(RelayFeature.Friends),
                    "each request reaches the handler once, including the immediate retry");
            }
            foreach (var status in new[] { HttpStatusCode.BadGateway, HttpStatusCode.ServiceUnavailable, HttpStatusCode.GatewayTimeout })
            {
                var before = sends;
                reply = () => new(status);
                using var response = await transport.GetAsync("/api/social/activity");
                Check(response.StatusCode == status, "original failure reaches caller");
                await RetryImmediately(before);
            }
            foreach (var failure in new Exception[] { new TaskCanceledException(), new HttpRequestException(), new IOException() })
            {
                var before = sends;
                reply = () => throw failure;
                try { using var response = await transport.GetAsync("/api/friends"); throw new Exception("expected transport failure"); }
                catch (Exception error) when (ReferenceEquals(error, failure)) { }
                await RetryImmediately(before);
            }
        }
        finally { root.Delete(true); }
    }

    private static void Check(bool ok, string label)
    {
        if (!ok) throw new InvalidOperationException(label);
    }

    private sealed class Handler(Func<HttpRequestMessage,HttpResponseMessage> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(send(request));
    }
}
