using System.Net;
using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static class ProfileSaluteTests
{
    private static readonly string Target = "scm-v1:" + new string('a', 64);
    private static readonly object Payload = new { businessSubjectId = Target };

    internal static async Task Created()
    {
        using var fixture = new Fixture();
        var response = await fixture.Send();
        Check(AccountBridgeRuntime.AdvertisedCapabilities.Contains("personalProfile.salute"), "missing capability");
        CheckResult(response, false);
        Check(fixture.Transport.Calls == 1 && fixture.Transport.ValidRequest, "expected one authenticated, bodyless POST with escaped target");
    }

    internal static async Task AlreadyToday()
    {
        using var fixture = new Fixture();
        CheckResult(await fixture.Send(), false);
        fixture.Transport.Body = """{"alreadyToday":true}""";
        CheckResult(await fixture.Send(), true);
        Check(fixture.Transport.Calls == 2, "each request must reach the service once");
    }

    internal static async Task Error(HttpStatusCode status, string code)
    {
        using var fixture = new Fixture();
        fixture.Transport.Status = status;
        fixture.Transport.Body = "";
        CheckError(await fixture.Send(), code);
        Check(fixture.Transport.Calls == 1, "HTTP error replayed");
    }

    internal static async Task TransportFailure(Exception failure)
    {
        using var fixture = new Fixture();
        fixture.Transport.Failure = failure;
        CheckError(await fixture.Send(), "profile.visitor_unavailable");
        Check(fixture.Transport.Calls == 1, "transport failure replayed");
    }

    internal static async Task SignedOut()
    {
        using var fixture = new Fixture(signedIn: false);
        CheckError(await fixture.Send(), "account.reauthorization_required");
        Check(fixture.Transport.Calls == 0, "signed out request sent");
    }

    internal static async Task ContextGuards()
    {
        using var fixture = new Fixture();
        CheckError(await fixture.Send(context: null), BridgeErrorCodes.AccountContextRequired);
        CheckError(await fixture.Send(context: fixture.Context with { Subject = "other" }), BridgeErrorCodes.AccountContextRequired);
        CheckError(await fixture.Send(fixture.Context, generation: 6), BridgeErrorCodes.StaleGeneration);
        Check(fixture.Transport.Calls == 0, "invalid context reached transport");
    }

    internal static async Task StaleReplies()
    {
        foreach (var status in new[] { HttpStatusCode.OK, HttpStatusCode.Unauthorized })
        {
            using var fixture = new Fixture();
            fixture.Transport.Status = status;
            fixture.Transport.BeforeReply = () => typeof(ScmAccountBridgeHost)
                .GetField("_generation", BindingFlags.Instance | BindingFlags.NonPublic)!
                .SetValue(fixture.Host, fixture.Host.Generation + 1);
            CheckError(await fixture.Send(), BridgeErrorCodes.StaleGeneration);
            Check(fixture.Transport.Calls == 1, "stale request replayed");
        }
    }

    internal static async Task CallerCancellation()
    {
        using var fixture = new Fixture();
        using var cancellation = new CancellationTokenSource();
        fixture.Transport.BeforeReply = cancellation.Cancel;
        var result = await fixture.Send(fixture.Context, token: cancellation.Token);
        Check(result.Status == BridgeResponseStatuses.Cancelled && fixture.Transport.Calls == 1, "caller cancellation lost");
    }

    internal static async Task InvalidTargets()
    {
        using var fixture = new Fixture();
        foreach (var payload in new object[] {
            new { }, new { businessSubjectId = 1 }, new { businessSubjectId = Target, extra = true },
            new { businessSubjectId = Target[..^1] }, new { businessSubjectId = Target[..^1] + "A" },
            new { businessSubjectId = "scm-v2:" + Target[7..] }, new { businessSubjectId = Target + "/../" },
            new { businessSubjectId = "" }
        })
            CheckError(await fixture.Send(fixture.Context, payload), BridgeErrorCodes.InvalidEnvelope);
        Check(fixture.Transport.Calls == 0, "invalid subject reached transport");
    }

    internal static async Task InvalidResult()
    {
        using var fixture = new Fixture();
        foreach (var body in new[] { "{}", """{"alreadyToday":"false"}""", "invalid" })
        {
            fixture.Transport.Body = body;
            CheckError(await fixture.Send(), "profile.visitor_unavailable");
        }
        Check(fixture.Transport.Calls == 3, "malformed result replayed");
    }

    private static void CheckResult(BridgeEnvelope response, bool expected) =>
        Check(response.Status == BridgeResponseStatuses.Ok && response.Payload.EnumerateObject().Count() == 1 &&
            response.Payload.GetProperty("alreadyToday").GetBoolean() == expected, "unexpected salute result");

    private static void CheckError(BridgeEnvelope response, string code) =>
        Check(response.Status == BridgeResponseStatuses.Error && response.Error?.Code == code,
            $"expected {code}, received {response.Error?.Code ?? response.Status}");

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Fixture : IDisposable
    {
        internal Transport Transport { get; } = new();
        internal ScmAccountBridgeHost Host { get; }
        internal BridgeAccountContext Context { get; }
        private readonly CompositeBridgeDispatcher _dispatcher;

        internal Fixture(bool signedIn = true)
        {
            var uri = new Uri("https://fixture.invalid/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(Transport), new HangarStableKeyTests.NoVault(),
                new ScmOAuthOptions("fixture", uri, uri, uri, "fixture", "fixture", "profile.read profile.write", "/callback"));
            Host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(HostDataRoot.CurrentRoot), "fixture", () => null,
                initialSession: signedIn ? new ScmOAuthSession("fixture", "owner", "Synthetic", "fixture",
                    DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "profile.write"]) : null, initialGeneration: 7);
            Context = Host.CurrentContext ?? new BridgeAccountContext("fixture", "fixture", "owner");
            _dispatcher = new CompositeBridgeDispatcher(new HostBridgeDispatcher("host"),
                new AccountBridgeRuntime(Host), new HostBridgeDispatcher("preferences"));
        }

        internal Task<BridgeEnvelope> Send() => Send(Context);

        internal async Task<BridgeEnvelope> Send(BridgeAccountContext? context, object? payload = null,
            long generation = 7, CancellationToken token = default)
        {
            var request = BridgeEnvelope.Request("personalProfile.salute", Guid.NewGuid().ToString("N"),
                generation, payload ?? Payload, context);
            return (await _dispatcher.DispatchAsync(request, token)).Response;
        }

        public void Dispose() => _dispatcher.Dispose();
    }

    private sealed class Transport : HttpMessageHandler
    {
        internal int Calls;
        internal bool ValidRequest;
        internal HttpStatusCode Status = HttpStatusCode.OK;
        internal string Body = """{"alreadyToday":false}""";
        internal Exception? Failure;
        internal Action? BeforeReply;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Calls++;
            ValidRequest = request.Method == HttpMethod.Post && request.Content is null &&
                request.Headers.Authorization?.Scheme == "Bearer" &&
                request.RequestUri!.PathAndQuery == "/app-api/starbridge/v1/personal-profile/visitor/scm-v1%3A" + Target[7..] + "/salute";
            BeforeReply?.Invoke();
            if (Failure is not null) throw Failure;
            return Task.FromResult(new HttpResponseMessage(Status) { Content = new StringContent(Body) });
        }
    }
}
