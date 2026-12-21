using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class OfficialStatusTests
{
    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-12-01T03:04:00Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal int Calls;
        internal string? Body = """{"systems":[]}""";
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            Require(request.Method == HttpMethod.Get &&
                request.RequestUri?.AbsoluteUri == "https://status.robertsspaceindustries.com/index.json" &&
                request.Headers.UserAgent.ToString() == "StarBridge-Status/1.0");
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
        using var reader = new OfficialStatusBridgeDispatcher(new(() => true), () => 1, handler, clock);
        foreach (var (input, expected) in new[] {
            (" Operational ", "operational"), ("DEGRADED", "degraded"), ("disrupted", "disrupted"),
            ("down", "down"), ("maintenance", "maintenance"), ("Notice", "maintenance"), ("other", "unknown") })
        {
            handler.Body = $$"""
                {"buildDate":"2026-12-01","buildTime":"03:02","buildTimezone":"utc","version":"ignored",
                 "systems":[{"name":"ARENA commander","status":"down"},{"name":"extra","status":"down"},
                 {"name":" PlaTFOrm ","status":"{{input}}"}]}
                """;
            var result = await Fetch(reader);
            var rows = result.GetProperty("services");
            Require(rows.GetArrayLength() == 3 && !result.TryGetProperty("version", out _));
            Require(rows[0].GetProperty("key").GetString() == "platform" && rows[0].GetProperty("status").GetString() == expected);
            Require(rows[1].GetProperty("key").GetString() == "persistentUniverse" && rows[1].GetProperty("status").GetString() == "unknown");
            Require(rows[2].GetProperty("key").GetString() == "arenaCommander" && rows[2].GetProperty("status").GetString() == "down");
            Require(result.GetProperty("updatedAt").GetString() == "2026-12-01T03:02:00Z");
            clock.Now = clock.Now.AddMinutes(2);
        }
    }

    internal static async Task CacheAndFailure()
    {
        var handler = new Handler { Body = null };
        var clock = new Clock();
        var online = true;
        using var reader = new OfficialStatusBridgeDispatcher(new(() => online), () => 1, handler, clock);
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
        handler.Body = "timeout";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "unavailable");
        handler.Body = """{"systems":[{"name":"Persistent Universe","status":"degraded"}]}""";
        var first = await Fetch(reader);
        Require(first.GetProperty("updatedAt").ValueKind == JsonValueKind.Null);
        Require(first.GetProperty("services")[1].GetProperty("status").GetString() == "degraded");
        clock.Now = clock.Now.AddSeconds(119);
        Require((await Fetch(reader)).GetRawText() == first.GetRawText() && handler.Calls == 3);
        clock.Now = clock.Now.AddSeconds(1);
        handler.Body = "{";
        var stale = await Fetch(reader);
        Require(handler.Calls == 4 && stale.GetProperty("state").GetString() == "stale" &&
            stale.GetProperty("services").GetRawText() == first.GetProperty("services").GetRawText() &&
            stale.GetProperty("fetchedAt").GetDateTimeOffset() == clock.Now.AddSeconds(-120));
        handler.Body = """{"systems":[]}""";
        Require((await Fetch(reader)).GetProperty("state").GetString() == "ok" && handler.Calls == 5);
        online = false;
        Require((await Fetch(reader)).GetProperty("state").GetString() == "offline" && handler.Calls == 5);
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
