using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class OfficialStatusTests
{
    private static readonly Uri Api = new("https://api.example.test/base/");

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-12-01T03:04:00Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal int Calls;
        internal string? Body;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            Require(request.Method == HttpMethod.Get &&
                request.RequestUri?.AbsoluteUri == "https://api.example.test/base/public-api/starbridge/v1/home/official-status");
            if (Body == "timeout") throw new TaskCanceledException();
            return Task.FromResult(Body is null ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
                : new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(Body) });
        }
    }

    private static void Require(bool condition)
    {
        if (!condition) throw new InvalidOperationException("Unexpected official status projection.");
    }

    private static async Task<JsonElement> Fetch(IBridgeRequestDispatcher owner)
    {
        var result = await owner.DispatchAsync(BridgeEnvelope.Request("home.officialStatus", "status", 1, new { }));
        Require(result.Response.Status == BridgeResponseStatuses.Ok);
        return result.Response.Payload;
    }

    internal static async Task Parse()
    {
        var handler = new Handler();
        var clock = new Clock();
        using var reader = new OfficialStatusBridgeDispatcher(Api, new(() => true), () => 1, handler, clock);
        foreach (var (input, expected) in new[] {
            ("operational", "operational"), ("degraded", "degraded"), ("disrupted", "disrupted"),
            ("down", "down"), ("maintenance", "maintenance"), ("incident", "incident"),
            ("unknown", "unknown"), ("notice", "unknown"), ("other", "unknown") })
        {
            handler.Body = $$"""
                {"state":"stale","updatedAt":"2026-12-01T03:02:00Z","fetchedAt":"2026-12-01T03:03:00Z","issues":[],
                 "services":[{"key":"platform","status":"{{input}}"},{"key":"extra","status":"down"},
                  {"key":"persistentUniverse"},{"key":"arenaCommander","status":"down"}]}
                """;
            var result = await Fetch(reader);
            var rows = result.GetProperty("services");
            Require(rows.GetArrayLength() == 3 && !result.TryGetProperty("issues", out _));
            Require(result.GetProperty("state").GetString() == "stale" &&
                result.GetProperty("fetchedAt").GetString() == "2026-12-01T03:03:00Z");
            Require(rows[0].GetProperty("key").GetString() == "platform" && rows[0].GetProperty("status").GetString() == expected);
            Require(rows[1].GetProperty("key").GetString() == "persistentUniverse" && rows[1].GetProperty("status").GetString() == "unknown");
            Require(rows[2].GetProperty("key").GetString() == "arenaCommander" && rows[2].GetProperty("status").GetString() == "down");
            Require(result.GetProperty("updatedAt").GetString() == "2026-12-01T03:02:00Z");
            clock.Now = clock.Now.AddMinutes(2);
        }
    }

    internal static async Task CacheAndFailure()
    {
        var handler = new Handler();
        using var disabled = new OfficialStatusBridgeDispatcher(null, new(() => true), () => 1, handler);
        Require((await Fetch(disabled)).GetProperty("state").GetString() == "unavailable" && handler.Calls == 0);
        var clock = new Clock();
        var online = true;
        using var reader = new OfficialStatusBridgeDispatcher(Api, new(() => online), () => 1, handler, clock);
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
        handler.Body = "timeout";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
        handler.Body = """{"state":"ok","fetchedAt":"2026-12-01T02:00:00Z","services":[{"key":"persistentUniverse","status":"degraded"}]}""";
        var first = await Fetch(reader);
        Require(first.GetProperty("services")[0].GetProperty("status").GetString() == "degraded");
        clock.Now = clock.Now.AddSeconds(119);
        Require((await Fetch(reader)).GetRawText() == first.GetRawText() && handler.Calls == 3);
        clock.Now = clock.Now.AddSeconds(1);
        handler.Body = "{";
        var stale = await Fetch(reader);
        Require(handler.Calls == 4 && stale.GetProperty("state").GetString() == "stale" &&
            stale.GetProperty("services").GetRawText() == first.GetProperty("services").GetRawText() &&
            stale.GetProperty("fetchedAt").GetString() == "2026-12-01T02:00:00Z");
        handler.Body = """{"state":"ok","services":[]}""";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "ok" && handler.Calls == 5);
        online = false;
        Require((await Fetch(reader)).GetProperty("state").GetString() == "offline" && handler.Calls == 5);
        online = true;
        clock.Now = clock.Now.AddMinutes(2);
        handler.Body = null;
        Require((await Fetch(reader)).GetProperty("state").GetString() == "stale");
        handler.Body = """{"state":"unavailable"}""";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
        handler.Body = new string(' ', 256 * 1024) + """{"state":"ok","services":[]}""";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
    }

    internal static async Task StatusLink()
    {
        Uri? opened = null;
        using var links = new HelpSupportBridgeDispatcher(null, () => 1, openPublicPage: uri => opened = uri);
        var result = await links.DispatchAsync(BridgeEnvelope.Request("helpSupport.openRsiStatus", "url", 1, new { schemaVersion = 1 }));
        Require(result.Response.Payload.GetProperty("opened").GetBoolean() &&
            opened?.AbsoluteUri == "https://status.robertsspaceindustries.com/");
    }
}
