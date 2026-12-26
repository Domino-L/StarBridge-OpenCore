using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Achievements;
using StarBridge.Core.Identity;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

// The "One for the Road" upload lane end to end: an observation enters the durable
// outbox, travels through the real account host and OAuth client to
// observations/last-drink, is confirmed by the receipt and never sent again, and a
// failing upload backs off like the other lanes. Everything ends in memory.
internal static class LastDrinkUploadTests
{
    private const string Route = "/app-api/starbridge/v1/achievements/observations/last-drink";
    private static readonly BridgeAccountContext Owner = new("test", "fixture-scm", "synthetic-last-drink");
    private static readonly string Handle = FirstEntryObservation.HashHandle("Pilot_A");

    private sealed class Vault : ITokenVault
    {
        public void SaveRefreshToken(string a, string b) => throw new Exception("No credential persistence in this fixture");
        public string? LoadRefreshToken(string a) => null;
        public string? LoadActiveAccountKey() => null;
        public void DeleteRefreshToken(string a) => throw new Exception("No credential deletion in this fixture");
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-12-20T12:00:00Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal readonly List<string> Bodies = [];
        internal HttpStatusCode Status = HttpStatusCode.OK;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.Method == HttpMethod.Get)
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(new { schemaVersion = 1, earnedAt = new Dictionary<string, string>() }) };
            Require(request.Method == HttpMethod.Post && request.RequestUri!.AbsolutePath == Route, "last drink route");
            Require(request.Headers.Authorization?.Parameter == "synthetic-access", "existing authenticated transport");
            Bodies.Add(await request.Content!.ReadAsStringAsync(token));
            if (Status != HttpStatusCode.OK) return new(Status);
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(new
            {
                schemaVersion = 1,
                earnedAt = new Dictionary<string, string> { [JourneyAchievementPolicy.LastDrinkId] = "2026-12-20T12:00:01Z" },
                newlyEarned = true
            }) };
        }
    }

    private sealed class Rig : IDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "sb-last-drink-" + Guid.NewGuid().ToString("N"));
        internal readonly Handler Http = new();
        internal readonly Clock Time = new();
        internal readonly List<string> Celebrated = [];
        internal readonly ScmAccountBridgeHost Host;
        internal Rig()
        {
            Directory.CreateDirectory(Root);
            var options = new ScmOAuthOptions("fixture-scm", new("http://127.0.0.1:3000/"), new("http://127.0.0.1:18080/"),
                new("http://127.0.0.1:18082/"), "starbridge-desktop", "starbridge-api",
                "profile.read presence.write game_identity.read", "/oauth/callback");
            var session = new ScmOAuthSession("fixture-scm", "synthetic-last-drink", "Synthetic", "synthetic-access",
                DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "presence.write", "game_identity.read"],
                GameIdentityHandle: "Pilot_A", GameIdentityStatus: ScmGameIdentityStatus.Verified);
            Host = new ScmAccountBridgeHost(new OAuthPkceClient(new ScmHttpClient(Http), new Vault(), options),
                new ScmProfileCacheStore(Root), "fixture", () => null, initialSession: session, initialGeneration: 1);
        }
        internal BridgeAccountContext Account => Host.CurrentContext!;
        internal AchievementRuntime Runtime() => new(new(Root), Host, () => (Account, 1), () => null, _ => { }, Time, false,
            seriesEarned: (_, id, _, _) => Celebrated.Add(id), lastDrinkStore: new(Root));
        internal LastDrinkEvidence Evidence() => new(Account, 1, new(1, Handle, "drink-then-liftoff"));
        internal LastDrinkAchievementOutbox.State State()
        {
            using var lease = new LastDrinkAchievementOutbox(Root).Open(Account);
            return lease.Read();
        }
        public void Dispose()
        {
            Host.Dispose();
            try { Directory.Delete(Root, true); } catch (IOException) { }
        }
    }

    private static void Require(bool condition, string message) { if (!condition) throw new Exception(message); }

    internal static (string Name, Func<Task> Run)[] Cases =>
    [
        ("last drink uploads once and is never resent", UploadOnce),
        ("last drink transient failure backs off then recovers", Transient),
        ("last drink 404 and 405 use the route deadlines", MissingRoute),
        ("last drink pending survives restart", Restart),
        ("last drink invalid evidence never reaches HTTP", Invalid)
    ];

    internal static async Task Run()
    {
        foreach (var test in Cases)
        {
            try { await test.Run(); }
            catch (Exception error) { throw new Exception(test.Name + ": " + error.Message, error); }
        }
    }

    private static async Task UploadOnce()
    {
        using var rig = new Rig();
        using var runtime = rig.Runtime();
        runtime.ObserveLastDrink(rig.Evidence());
        Require(rig.State() is { Pending: not null, Confirmed: false }, "observation entered the outbox");
        Require(rig.Http.Bodies.Count == 0, "nothing sent before the tick");
        await runtime.TickAsync();
        Require(rig.Http.Bodies.Count == 1, "one POST to observations/last-drink");
        using (var payload = JsonDocument.Parse(rig.Http.Bodies[0]))
        {
            var sent = payload.RootElement;
            Require(sent.EnumerateObject().Count() == 3 && sent.GetProperty("schemaVersion").GetInt32() == 1 &&
                sent.GetProperty("handleHash").GetString() == Handle &&
                sent.GetProperty("evidence").GetString() == "drink-then-liftoff", "minimal payload");
        }
        Require(rig.State() is { Pending: null, Confirmed: true, Backoff: null }, "receipt confirmed the outbox");
        Require(rig.Celebrated.SequenceEqual([JourneyAchievementPolicy.LastDrinkId]), "celebrated exactly once");
        rig.Time.Now = rig.Time.Now.AddSeconds(400);
        await runtime.TickAsync();
        runtime.ObserveLastDrink(rig.Evidence());
        rig.Time.Now = rig.Time.Now.AddSeconds(400);
        await runtime.TickAsync();
        Require(rig.Http.Bodies.Count == 1 && rig.State().Confirmed && rig.Celebrated.Count == 1,
            "a confirmed last drink is not resent or celebrated again");
    }

    private static async Task Transient()
    {
        using var rig = new Rig();
        using var runtime = rig.Runtime();
        runtime.ObserveLastDrink(rig.Evidence());
        rig.Http.Status = HttpStatusCode.ServiceUnavailable;
        var failure = new HttpRequestException("synthetic", null, HttpStatusCode.ServiceUnavailable);
        for (var attempt = 1; attempt <= 2; attempt++)
        {
            await runtime.TickAsync();
            var seconds = AchievementObservationRetry.DelaySeconds(failure, attempt);
            Require(rig.Http.Bodies.Count == attempt && rig.State() is { Pending: not null, Backoff: { } backoff } &&
                backoff.Failures == attempt && backoff.Kind == LastDrinkAchievementOutbox.Rejection.Transient &&
                backoff.NextAttemptUtc == rig.Time.Now.AddSeconds(seconds) && rig.Celebrated.Count == 0,
                "failure " + attempt + " backs off once with the shared delay");
            rig.Time.Now = rig.Time.Now.AddSeconds(seconds - 1);
            await runtime.TickAsync(true);
            Require(rig.Http.Bodies.Count == attempt, "no early retry after failure " + attempt);
            rig.Time.Now = rig.Time.Now.AddSeconds(1);
        }
        rig.Http.Status = HttpStatusCode.OK;
        await runtime.TickAsync();
        Require(rig.Http.Bodies.Count == 3 && rig.State() is { Pending: null, Confirmed: true, Backoff: null } &&
            rig.Celebrated.Count == 1, "recovery confirms and celebrates once");
    }

    private static async Task MissingRoute()
    {
        using var rig = new Rig();
        using var runtime = rig.Runtime();
        runtime.ObserveLastDrink(rig.Evidence());
        var attempt = 0;
        foreach (var code in new[] { HttpStatusCode.NotFound, HttpStatusCode.MethodNotAllowed })
        {
            rig.Http.Status = code;
            await runtime.TickAsync();
            var seconds = AchievementObservationRetry.RouteDelaySeconds(++attempt);
            Require(rig.Http.Bodies.Count == attempt && rig.State() is { Pending: not null, Backoff: { } backoff } &&
                backoff.Kind == LastDrinkAchievementOutbox.Rejection.MissingEndpoint &&
                backoff.NextAttemptUtc == rig.Time.Now.AddSeconds(seconds) && rig.Celebrated.Count == 0,
                "missing route deadline for " + (int)code);
            rig.Time.Now = rig.Time.Now.AddSeconds(seconds - 1);
            await runtime.TickAsync(true);
            Require(rig.Http.Bodies.Count == attempt, "no early retry for " + (int)code);
            rig.Time.Now = rig.Time.Now.AddSeconds(1);
        }
        rig.Http.Status = HttpStatusCode.OK;
        await runtime.TickAsync();
        Require(rig.State() is { Pending: null, Confirmed: true } && rig.Http.Bodies.Count == 3, "route recovery");
    }

    private static async Task Restart()
    {
        using var rig = new Rig();
        using (var first = rig.Runtime()) first.ObserveLastDrink(rig.Evidence());
        Require(rig.State().Pending is not null, "pending survives shutdown");
        using var next = rig.Runtime();
        await next.TickAsync();
        Require(rig.State().Confirmed && rig.Http.Bodies.Count == 1, "restart uploads the pending drink");
    }

    private static async Task Invalid()
    {
        using var rig = new Rig();
        var remote = (IAchievementRemote)rig.Host;
        foreach (var bad in new LastDrinkObservation[] { new(1, Handle, "unknown"), new(2, Handle, "drink-then-liftoff"), new(1, "x", "drink-then-liftoff") })
        {
            try { await remote.ObserveLastDrinkAsync(rig.Account, 1, bad, default); throw new Exception("invalid evidence admitted"); }
            catch (ArgumentException) { }
        }
        using var runtime = rig.Runtime();
        runtime.ObserveLastDrink(new(rig.Account, 1, new(1, "x", "drink-then-liftoff")));
        await runtime.TickAsync();
        Require(rig.Http.Bodies.Count == 0 && rig.State().Pending is null, "invalid evidence is dropped before HTTP");
    }
}
