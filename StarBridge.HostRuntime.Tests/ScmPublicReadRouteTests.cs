using System.Net;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Catalog;
using StarBridge.HostRuntime.Tools;
using StarBridge.NativeBridge;

internal static class ScmPublicReadRouteTests
{
    private const string Domestic = "flowcld.xyz";
    private const string Overseas = "scm.flowcld.com";
    private static readonly Uri DefaultBase = new("https://" + Overseas + "/");
    private static readonly Uri LocalBase = new("https://" + Domestic + "/");
    private static readonly JsonElement Input = JsonSerializer.SerializeToElement(new { keyword = "query-marker" });

    internal static async Task Run()
    {
        var passed = 0;
        async Task Test(string name, Func<Task> run)
        {
            using var isolation = HostDataRoot.PushPreparedTestRoot(Path.Combine(Path.GetTempPath(), "sb-public-" + Guid.NewGuid().ToString("N")));
            await run();
            Console.WriteLine("PASS " + name);
            passed++;
        }
        foreach (var reader in new[] { "catalog", "exec-hangar" })
        {
            await Test(reader + " active route changes", () => Routes(reader));
            foreach (var failure in new[] { "404", "503", "599", "transport", "timeout", "body" })
                await Test(reader + " fallback " + failure, () => Fallback(reader, failure));
            foreach (var failure in new[] { "429", "400", "403", "302", "code", "json", "size" })
                await Test(reader + " final " + failure, () => Final(reader, failure));
            await Test(reader + " sticky window and recovery", () => Sticky(reader));
            await Test(reader + " invalid recovery response", () => InvalidRecovery(reader));
            await Test(reader + " both hosts fail", () => BothFail(reader));
            await Test(reader + " cancellation", () => Cancellation(reader));
            await Test(reader + " concurrent failures", () => Concurrent(reader));
        }
        await Test("catalog active binding before login and on route replacement", Binding);
        await Test("catalog shared read, quota and cache", Shared);
        await Test("catalog stalled domestic attempt reserves time for fallback", Stall);
        Console.WriteLine($"Public read route: {passed} passed, 0 failed (synthetic transport only)");
    }

    private static async Task Routes(string reader)
    {
        using var f = new Fixture(reader);
        f.DomesticBase = null;
        Check(await f.Read() == Overseas);
        f.Advance(1);
        f.DomesticBase = LocalBase;
        Check(await f.Read() == Domestic);
        f.Advance(1);
        f.DomesticBase = null;
        Check(await f.Read() == Overseas);
        f.Handler.CheckHosts(Overseas, Domestic, Overseas);
        Check(Lines().Length == 0);
    }

    private static async Task Fallback(string reader, string failure)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = failure;
        Check(await f.Read() == Overseas);
        f.Handler.CheckHosts(Domestic, Overseas);
        Check(f.Handler.Requests[0].PathAndQuery == f.Handler.Requests[1].PathAndQuery);
        var reason = failure switch
        {
            "transport" => "exceptionType=HttpRequestException",
            "timeout" => "exceptionType=TaskCanceledException",
            "body" => "exceptionType=IOException",
            _ => "status=" + failure
        };
        Check(Lines().Single().EndsWith($"outcome=fallback reader={reader} from={Domestic} to={Overseas} {reason}"));
    }

    private static async Task Final(string reader, string failure)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = failure;
        try { await f.Read(); throw new InvalidOperationException("Expected final error"); }
        catch (CatalogReadException e) when (reader == "catalog")
        { Check(e.Code == (failure == "429" ? "catalog.rate_limited" : "catalog.unavailable")); }
        catch (HttpRequestException e) when (reader == "exec-hangar")
        { Check(((int?)e.StatusCode)?.ToString() == failure); }
        catch (InvalidDataException) when (reader == "exec-hangar" && failure is "code" or "size") { }
        catch (JsonException) when (reader == "exec-hangar" && failure == "json") { }
        f.Handler.CheckHosts(Domestic);
        Check(Lines().Length == 0);
    }

    private static async Task Sticky(string reader)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = "503";
        Check(await f.Read() == Overseas);
        f.Handler.Failure = null;
        f.Advance(599);
        Check(await f.Read() == Overseas && Lines().Length == 1);
        f.Advance(1);
        Check(await f.Read() == Domestic);
        f.Advance(1);
        Check(await f.Read() == Domestic);
        f.Handler.CheckHosts(Domestic, Overseas, Overseas, Domestic, Domestic);
        var lines = Lines();
        Check(lines.Length == 2 && lines[1].EndsWith($"outcome=domestic-ok reader={reader} from={Overseas} to={Domestic} status=200"));
    }

    private static async Task Cancellation(string reader)
    {
        using var f = new Fixture(reader);
        using var stop = new CancellationTokenSource();
        f.Handler.BeforeFailure = stop.Cancel;
        f.Handler.Failure = "transport";
        try { await f.Read(stop.Token); throw new InvalidOperationException("Expected cancellation"); }
        catch (OperationCanceledException) { }
        f.Handler.CheckHosts(Domestic);
        Check(Lines().Length == 0);
    }

    private static async Task InvalidRecovery(string reader)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = "404";
        Check(await f.Read() == Overseas);
        f.Advance(600);
        f.Handler.Failure = "json";
        try { await f.Read(); throw new InvalidOperationException("Expected invalid data"); }
        catch (CatalogReadException e) when (reader == "catalog" && e.Code == "catalog.unavailable") { }
        catch (JsonException) when (reader == "exec-hangar") { }
        Check(Lines().Length == 1);
        f.Advance(1);
        f.Handler.Failure = null;
        Check(await f.Read() == Domestic);
        f.Handler.CheckHosts(Domestic, Overseas, Domestic, Domestic);
        Check(Lines().Length == 2 && Lines()[1].Contains("outcome=domestic-ok"));
    }

    private static async Task BothFail(string reader)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = "404";
        f.Handler.OverseasFailure = HttpStatusCode.ServiceUnavailable;
        try { await f.Read(); throw new InvalidOperationException("Expected overseas failure"); }
        catch (CatalogReadException e) when (reader == "catalog" && e.Code == "catalog.unavailable") { }
        catch (HttpRequestException e) when (reader == "exec-hangar" && e.StatusCode == HttpStatusCode.ServiceUnavailable) { }
        f.Handler.CheckHosts(Domestic, Overseas);
        f.Advance(1);
        f.Handler.OverseasFailure = null;
        Check(await f.Read() == Overseas);
        f.Handler.CheckHosts(Domestic, Overseas, Overseas);
        Check(Lines().Length == 1);
    }

    private static async Task Concurrent(string reader)
    {
        using var f = new Fixture(reader);
        f.Handler.Failure = "404";
        f.Handler.Hold = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = f.Read();
        f.Advance(1);
        var second = f.Read();
        f.Handler.CheckHosts(Domestic, Domestic);
        f.Handler.Hold.SetResult();
        Check((await Task.WhenAll(first, second)).All(h => h == Overseas));
        f.Handler.CheckHosts(Domestic, Domestic, Overseas, Overseas);
        Check(Lines().Length == 1);
    }

    private static async Task Binding()
    {
        using var owner = new AccountBridgeRuntime(DispatchProxy.Create<IAccountBridgeHost, ScmCatalogReaderTests.CatalogHost>());
        await using var binding = new NativeAccountRuntimeBinding(owner);
        var handler = new Handler();
        var clock = new Clock();
        using var bridge = new CatalogBridgeDispatcher(DefaultBase, new(() => true), () => binding.Generation, handler,
            clock, domesticBase: binding.PublicDomesticApiBase);
        async Task Page()
        {
            clock.Seconds++;
            var request = BridgeEnvelope.Request("missions.page", Guid.NewGuid().ToString("N"), binding.Generation,
                new { schemaVersion = 1, refresh = true });
            Check((await bridge.DispatchAsync(request)).Response.Status == "ok");
        }
        await Page();
        owner.RouteState = new(Path.Combine(HostDataRoot.CurrentRoot, "route.json"));
        owner.RouteState.SetActive(ScmRegionRouter.ForcedDomestic());
        await Page();
        owner.RouteState.SetActive(ScmRegionRouter.ForcedDomestic() with { Source = "region-api" });
        await Page();
        owner.RouteState.SetActive(new(DefaultBase, DefaultBase, "user-overseas", DateTimeOffset.UnixEpoch));
        await Page();
        handler.CheckHosts(Overseas, Domestic, Domestic, Overseas);
    }

    private static async Task Shared()
    {
        var handler = new Handler { Failure = "503", Hold = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        using var r = new ScmCatalogReader(DefaultBase, handler, new Clock(), domesticBase: () => LocalBase);
        using var stop = new CancellationTokenSource();
        var first = r.ReadAsync("missions.page", Input, stop.Token);
        var second = r.ReadAsync("missions.page", Input);
        stop.Cancel();
        handler.Hold.SetResult();
        try { await first; throw new InvalidOperationException("Cancelled waiter completed"); }
        catch (OperationCanceledException) { }
        await second;
        await r.ReadAsync("missions.page", Input);
        try { await r.ReadAsync("blueprints.page", Input); throw new InvalidOperationException("Expected quota"); }
        catch (CatalogReadException e) when (e.Code == "catalog.rate_limited") { }
        handler.CheckHosts(Domestic, Overseas);
        Check(Lines().Length == 1);
    }

    private static async Task Stall()
    {
        var handler = new Handler { Hold = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        using var r = new ScmCatalogReader(DefaultBase, handler, new Clock(), domesticBase: () => LocalBase)
            { Timeout = TimeSpan.FromSeconds(1) };
        await r.ReadAsync("missions.page", Input);
        handler.CheckHosts(Domestic, Overseas);
        Check(Lines().Length == 1);
    }

    private static string[] Lines()
    {
        var path = Path.Combine(HostDataRoot.CurrentRoot, "scm-auth-diagnostics.log");
        var lines = File.Exists(path) ? File.ReadAllLines(path).Where(s => s.Contains("step=public-read-route ")).ToArray() : [];
        Check(lines.All(s => !s.Contains("marker") && !s.Contains('/') && !s.Contains('?')));
        return lines;
    }

    private static void Check(bool condition, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!condition) throw new InvalidOperationException("Public route regression at line " + line);
    }

    private sealed class Clock : TimeProvider
    {
        internal long Seconds;
        public override long GetTimestamp() => Seconds;
        public override long TimestampFrequency => 1;
    }

    private sealed class Fixture : IDisposable
    {
        private readonly Clock _clock = new();
        internal readonly Handler Handler = new();
        internal Uri? DomesticBase = LocalBase;
        private readonly ScmCatalogReader? _catalog;
        private readonly ExecHangarConfigClient? _config;
        internal Fixture(string reader)
        {
            if (reader == "catalog") _catalog = new(DefaultBase, Handler, _clock, domesticBase: () => DomesticBase);
            else _config = new(DefaultBase, Handler, () => DomesticBase, _clock);
        }
        internal void Advance(int seconds) => _clock.Seconds += seconds;
        internal async Task<string> Read(CancellationToken token = default)
        {
            if (_catalog is null) return (await _config!.FetchAsync(token)).Version;
            var input = JsonSerializer.SerializeToElement(new { keyword = "query-marker", pageNo = 1 + _clock.Seconds });
            var page = await _catalog.ReadAsync("blueprints.page", input, token);
            return page.GetProperty("data").GetProperty("total").GetInt32() == 1 ? Domestic : Overseas;
        }
        public void Dispose() { _catalog?.Dispose(); _config?.Dispose(); }
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal readonly List<Uri> Requests = [];
        internal string? Failure;
        internal HttpStatusCode? OverseasFailure;
        internal Action? BeforeFailure;
        internal TaskCompletionSource? Hold;
        internal void CheckHosts(params string[] expected) => Check(Requests.Select(u => u.Host).SequenceEqual(expected));

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var uri = request.RequestUri!;
            Check(request.Method == HttpMethod.Get && uri.Scheme == "https" && request.Headers.Authorization is null &&
                !request.Headers.Contains("Cookie") && uri.UserInfo.Length == 0);
            lock (Requests) Requests.Add(uri);
            var config = uri.AbsolutePath == "/app-api/system/exec-hangar/config";
            if (uri.Host == Domestic)
            {
                if (Hold is not null) await Hold.Task.WaitAsync(token);
                BeforeFailure?.Invoke();
                switch (Failure)
                {
                    case "transport": throw new HttpRequestException("exception-marker");
                    case "timeout": throw new TaskCanceledException("timeout-marker");
                    case "body": return new(HttpStatusCode.OK) { Content = new StreamContent(new BrokenStream()) };
                    case "code": return Json("""{"code":500,"data":null}""");
                    case "json": return Json("{invalid");
                    case "size": return Json(new string(' ', (config ? 32768 : 1024 * 1024) + 1));
                }
                if (int.TryParse(Failure, out var status)) return new((HttpStatusCode)status);
            }
            else if (OverseasFailure is { } error) return new(error);
            return config
                ? Json($$"""{"code":0,"data":{"version":"{{uri.Host}}","lastModified":"test","initialOpenTime":"2026-09-16T13:05:05.639-06:00","cycleDriftMs":350,"designOnlineMin":65,"designOfflineMin":120,"cycleNumberOffset":1,"stale":false} }""")
                : Json($$"""{"code":0,"data":{"list":[],"total":{{(uri.Host == Domestic ? 1 : 2)}}} }""");
        }
        private static HttpResponseMessage Json(string body) => new(HttpStatusCode.OK) { Content = new StringContent(body) };
    }

    private sealed class BrokenStream : MemoryStream
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            throw new IOException("body-marker");
    }
}
