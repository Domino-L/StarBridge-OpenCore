using System.Net;
using System.Text;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Marketplace;

internal static partial class RtRouteTests
{
    private sealed class Reply(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
            => send(request, token);
    }

    private static async Task ReadMarket(ScmMarketplaceReader reader, CancellationToken token = default)
    {
        try { await reader.ReadAsync("timezones", 0, "", 0, 0, 1, token); }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException) { }
    }

    internal static async Task MarketBurst()
    {
        using var r = new Run();
        await r.Start();
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        using var reader = new ScmMarketplaceReader(null, new Reply(async (_, ct) =>
        {
            if (Interlocked.Increment(ref calls) == 3) release.SetResult();
            await release.Task.WaitAsync(ct);
            throw new HttpRequestException();
        }), r.State);
        await Task.WhenAll(Enumerable.Range(0, 3).Select(_ => ReadMarket(reader)));
        await r.Fail(1);
        Check(r.Probes.Count == 0 && !r.State.IsDomestic, "one burst plus one event");
        await r.Fail(1);
        Check(r.State.IsDomestic && calls == 3, "burst counted exactly once");
    }

    internal static async Task SuccessBreaksStreak()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail(2);
        using var reader = new ScmMarketplaceReader(null, new Reply((_, _) =>
            Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            { Content = new StringContent("""{"code":0,"data":[]}""") })), r.State);
        await reader.ReadAsync("timezones", 0, "", 0, 0, 1, default);
        await r.Fail(2);
        Check(r.Probes.Count == 0, "market success resets streak");
        r.State.RuntimeSuccess(r.State.Capture()!);
        await r.Fail(2);
        Check(r.Probes.Count == 0, "ack resets streak");
    }

    internal static async Task SuccessDuringProbe()
    {
        using var r = new Run { Pending = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        await r.Start();
        var pending = r.Fail();
        await r.Started.Task.WaitAsync(TimeSpan.FromSeconds(2));
        r.State.RuntimeSuccess(r.State.Capture()!);
        r.Pending.SetResult(true);
        await pending;
        Check(r.Probes.Count == 1 && r.Changes == 0, "success supersedes probe");
    }

    internal static async Task RecoveredRoute()
    {
        using var r = new Run { Recovered = true };
        await r.Start();
        await r.Fail();
        Check(r.Changes == 0 && r.Probes.SequenceEqual(new[] { Domestic, Overseas }), "overseas recovered");
        r.Now = r.Now.AddMinutes(5);
        r.Recovered = false;
        await r.Fail();
        r.Recovered = true;
        r.Now = r.Now.AddMinutes(5);
        await r.Fail();
        Check(r.State.IsDomestic && r.Changes == 1 &&
            r.Probes.TakeLast(2).SequenceEqual(new[] { Overseas, Domestic }), "domestic recovered");
    }

    private sealed class BrokenBody : MemoryStream
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken token = default)
            => ValueTask.FromException<int>(new IOException());
    }

    internal static Task MarketDeadline() => MarketError(false, false);
    internal static Task CallerCancel() => MarketError(true, false);
    internal static Task BodyFailure() => MarketError(false, true);

    private static async Task MarketError(bool cancel, bool body)
    {
        using var r = new Run();
        await r.Start();
        using var caller = new CancellationTokenSource();
        var sent = false;
        using var reader = new ScmMarketplaceReader(null, new Reply(async (_, ct) =>
        {
            sent = true;
            if (body) return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(new BrokenBody()) };
            if (cancel) caller.Cancel();
            await Task.Delay(Timeout.Infinite, ct);
            throw new InvalidOperationException();
        }), r.State) { ReadTimeout = TimeSpan.FromMilliseconds(cancel ? 2000 : 100) };
        await ReadMarket(reader, caller.Token);
        await r.Fail(2);
        Check(sent && r.State.IsDomestic == !cancel, "transport attribution");
    }

    internal static async Task StaleLogin()
    {
        using var r = new Run();
        await r.Start();
        var login = r.State.Capture()!;
        await r.Fail();
        Check(!r.State.LoginNetworkFailed(login) && !r.State.Inspect().RestartRequired, "late login");
        await r.Start();
        Check(!r.State.IsDomestic && r.Regions == 2, "late login did not schedule fallback");
    }

    internal static async Task StaleRevision()
    {
        using var r = new Run();
        await r.Start();
        await r.Fail();
        var old = r.State.Capture()!;
        r.State.SaveMode("overseas");
        r.State.SaveMode("auto");
        Check(!r.State.LoginNetworkFailed(old) && !r.State.Inspect().RestartRequired, "same route, different revision");
        for (var i = 0; i < 3; i++)
        {
            r.Now = r.Now.AddSeconds(3);
            await r.State.RuntimeFailureAsync(old);
        }
        Check(r.Changes == 1, "stale resource ignored");
    }

    private const string TicketPath = "/app-api/starbridge/v1/ws-ticket";

    private static HttpClient TicketReply(HttpStatusCode status, string body, string media = "application/json",
        bool redirected = false) =>
        new(new Reply((request, _) =>
        {
            Check(request.Method == HttpMethod.Post && request.RequestUri == new Uri(Domestic, TicketPath) &&
                !request.Headers.Contains("Authorization") && !request.Headers.Contains("Cookie") &&
                request.Content is null, "anonymous empty ticket POST");
            return Task.FromResult(new HttpResponseMessage(status)
            {
                RequestMessage = redirected ? new(HttpMethod.Post, new Uri(Overseas, TicketPath)) : request,
                Content = new StringContent(body, Encoding.UTF8, media)
            });
        }));

    internal static async Task StrictProbe()
    {
        const string valid = """{"timestamp":"…","status":401,"error":"Unauthorized","path":"/app-api/starbridge/v1/ws-ticket"}""";
        const string json = "application/json";
        var requests = new List<(HttpMethod, Uri?)>();
        using var domestic = new HttpClient(new Reply((request, _) =>
        {
            requests.Add((request.Method, request.RequestUri));
            var region = request.RequestUri == new Uri(Domestic, "/app-api/region");
            return Task.FromResult(new HttpResponseMessage(region ? HttpStatusCode.OK : HttpStatusCode.Unauthorized)
            {
                RequestMessage = request,
                Content = new StringContent(region ? """{"code":401,"msg":"账号未登录"}""" : valid, Encoding.UTF8, json)
            });
        }));
        var reachable = await new ScmRegionRouter(domestic).StrictProbeAsync(Domestic, default);
        Check(requests.Count == 1 && requests[0] == (HttpMethod.Post, new Uri(Domestic, TicketPath)),
            "probe ticket only, never region");
        Check(reachable, "Spring unauthorized response");

        foreach (var (code, body, media, redirect, expected) in new[]
        {
            (401, "{}", json, false, true), (401, valid, "application/problem+json", false, true),
            (200, valid, json, false, false), (403, "<html>blocked</html>", "text/html", false, false),
            (502, valid, json, false, false), (302, valid, json, false, false),
            (401, valid, json, true, false), (401, "{}", "text/html", false, false),
            (401, "<html/>", json, false, false), (401, "[]", json, false, false),
            (401, """{"status":500}""", json, false, false), (401, """{"status":"401"}""", json, false, false),
            (401, "{}".PadRight(16384), json, false, true), (401, "{}".PadRight(16385), json, false, false)
        })
        {
            using var http = TicketReply((HttpStatusCode)code, body, media, redirect);
            Check(await new ScmRegionRouter(http).StrictProbeAsync(Domestic, default) == expected,
                $"ticket {code} {media} redirect={redirect} length={body.Length}");
        }
        foreach (var error in new Exception[] { new TaskCanceledException(), new System.Security.Authentication.AuthenticationException() })
        {
            using var http = new HttpClient(new Reply((_, _) => throw error));
            Check(!await new ScmRegionRouter(http).StrictProbeAsync(Overseas, default), error.GetType().Name);
        }
        using var insecure = new HttpClient(new Reply((_, _) => throw new Exception("HTTP request sent")));
        Check(!await new ScmRegionRouter(insecure).StrictProbeAsync(new Uri("http://example.invalid/"), default),
            "HTTPS required");
    }
}
