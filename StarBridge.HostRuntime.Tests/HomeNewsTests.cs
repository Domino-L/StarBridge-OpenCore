using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static class HomeNewsTests
{
    private static readonly Uri Api = new("https://api.example.test/base/");
    private const string Zh = "https://tieba.baidu.com/p/123";
    private const string En = "https://www.robertsspaceindustries.com/comm-link/123";
    private const string Date = "2026-12-01T02:00:00Z";

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-12-01T03:04:00Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal readonly List<string> Calls = [];
        internal string? Body;
        internal Action? DuringRead;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Require(request.Method == HttpMethod.Get && request.Content is null);
            Calls.Add(request.RequestUri!.AbsoluteUri);
            DuringRead?.Invoke();
            return Task.FromResult(Body is null ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
                : new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(Body) });
        }
    }

    private static object Story(string id, string link = Zh, string title = "News", string kind = "weekly", string date = Date)
        => new { id, link, title, kind, date };

    private static string Feed(params object[] items) =>
        JsonSerializer.Serialize(new { state = "stale", fetchedAt = Date, items });

    private static void Require(bool condition)
    {
        if (!condition) throw new InvalidOperationException("Unexpected game news result.");
    }

    private static async Task<JsonElement> Call(HomeNewsBridgeDispatcher owner, string name, object payload, bool error = false)
    {
        Require(FlutterRequestRoutingTests.Owner(name) == "_homeNews");
        var result = await owner.DispatchAsync(BridgeEnvelope.Request(name, "news", 1, payload));
        Require(result.Response.Status == (error ? BridgeResponseStatuses.Error : BridgeResponseStatuses.Ok));
        return result.Response.Payload;
    }

    private static Task<JsonElement> Read(HomeNewsBridgeDispatcher owner, string lang = "zh") =>
        Call(owner, "home.news", new { lang });

    private static async Task<bool> Open(HomeNewsBridgeDispatcher owner, string id)
    {
        var payload = await Call(owner, "home.openNews", new { id });
        Require(payload.GetProperty("schemaVersion").GetInt32() == 1);
        return payload.GetProperty("opened").GetBoolean();
    }

    internal static async Task Projection()
    {
        var handler = new Handler();
        var opened = new List<Uri>();
        using var owner = new HomeNewsBridgeDispatcher(Api, new(() => true), () => 1, handler, openPublicPage: opened.Add);
        foreach (var lang in new[] { "", "EN", "fr", "zh&x=1" })
            await Call(owner, "home.news", new { lang }, error: true);
        Require(handler.Calls.Count == 0);
        handler.Body = Feed(
            42, Story(""), Story("x-y"), Story("汉"), Story(new string('a', 41)),
            Story("bad1", title: "line\nbreak"), Story("bad2", title: new string('x', 121)),
            Story("bad3", kind: "Patch"), Story("bad4", kind: new string('a', 41)),
            Story("bad5", date: "invalid"), Story("bad6", "http://tieba.baidu.com/"),
            Story("bad7", "https://tieba.baidu.com.example.test/"), Story("bad8", "https://other.example.test/"),
            Story("A1", title: new string('a', 120), kind: "patch-notes"), Story("A1", En),
            Story("B2", "https://news.citizenwiki.cn/"), Story("C3", En), Story("D4", "https://robertsspaceindustries.com/"));
        var payload = await Read(owner);
        Require(payload.GetProperty("state").GetString() == "stale" && payload.GetProperty("fetchedAt").GetString() == Date);
        var items = payload.GetProperty("items").EnumerateArray().ToList();
        Require(items.Select(i => i.GetProperty("id").GetString()).SequenceEqual(new[] { "A1", "B2", "C3", "D4" }));
        Require(items.All(i => i.EnumerateObject().Count() == 4 && !i.TryGetProperty("link", out _) &&
            i.GetProperty("date").GetString() == Date && i.GetProperty("title").GetString()!.Length > 0 &&
            i.GetProperty("kind").GetString()!.Length > 0));
        Require(!await Open(owner, "bad7") && !await Open(owner, "bad8") && !await Open(owner, "unknown"));
        Require(await Open(owner, "A1") && opened.Single().AbsoluteUri == Zh);
        handler.Body = Feed(Enumerable.Range(0, 10).Select(i => Story("n" + i)).ToArray());
        Require((await Read(owner, "en")).GetProperty("items").GetArrayLength() == 8 && !await Open(owner, "n8"));
    }

    internal static async Task Editions()
    {
        var handler = new Handler { Body = Feed(Story("shared"), Story("old")) };
        var clock = new Clock();
        Uri? opened = null;
        using var owner = new HomeNewsBridgeDispatcher(Api, new(() => true), () => 1, handler, clock,
            openPublicPage: uri => opened = uri);
        await Read(owner);
        handler.Body = Feed(Story("shared", En), Story("english", En));
        await Read(owner, "en");
        const string path = "https://api.example.test/base/public-api/starbridge/v1/home/news?lang=";
        Require(handler.Calls.SequenceEqual(new[] { path + "zh", path + "en" }));
        Require(await Open(owner, "shared") && opened?.AbsoluteUri == En);
        clock.Now = clock.Now.AddSeconds(299);
        await Read(owner);
        Require(handler.Calls.Count == 2 && await Open(owner, "shared") && opened?.AbsoluteUri == Zh);
        clock.Now = clock.Now.AddSeconds(1);
        handler.Body = Feed(Story("fresh"));
        await Read(owner);
        Require(handler.Calls.Count == 3 && !await Open(owner, "old") && await Open(owner, "fresh"));
        Require(await Open(owner, "english") && opened?.AbsoluteUri == En);
        handler.Body = null;
        var kept = await Read(owner, "en");
        Require(kept.GetProperty("state").GetString() == "stale" && kept.GetProperty("items").GetArrayLength() == 2);
        Require(handler.Calls.Count == 4 && await Open(owner, "english"));
        clock.Now = clock.Now.AddHours(6);
        Require((await Read(owner, "en")).GetProperty("state").GetString() == "unavailable");
        Require(!await Open(owner, "english"));
    }

    internal static async Task Admission()
    {
        var handler = new Handler { Body = Feed(Story("story")) };
        var online = true;
        long generation = 1;
        var opened = new List<Uri>();
        using var disabled = new HomeNewsBridgeDispatcher(null, new(() => true), () => 1, handler, openPublicPage: opened.Add);
        Require((await Read(disabled)).GetProperty("state").GetString() == "unavailable");
        using var owner = new HomeNewsBridgeDispatcher(Api, new(() => online), () => generation, handler, openPublicPage: opened.Add);
        await Call(owner, "home.openNewsSource", new { lang = "fr" }, error: true);
        await Call(owner, "home.openNewsSource", new { lang = "en", link = Zh }, error: true);
        await Call(owner, "home.openNews", new { id = "story", link = En }, error: true);
        Require(!await Open(owner, "story") && opened.Count == 0);
        foreach (var lang in new[] { "zh", "en" })
            Require((await Call(owner, "home.openNewsSource", new { lang })).GetProperty("opened").GetBoolean());
        Require(opened.Select(uri => uri.AbsoluteUri).SequenceEqual(new[] {
            "https://news.citizenwiki.cn/", "https://robertsspaceindustries.com/comm-link" }));
        online = false;
        Require((await Read(owner)).GetProperty("state").GetString() == "offline" && handler.Calls.Count == 0);
        Require(!(await Call(owner, "home.openNewsSource", new { lang = "zh" })).GetProperty("opened").GetBoolean());
        online = true;
        handler.DuringRead = () => generation++;
        await Call(owner, "home.news", new { lang = "zh" }, error: true);
        generation = 1;
        Require(!await Open(owner, "story") && opened.Count == 2);
    }
}
