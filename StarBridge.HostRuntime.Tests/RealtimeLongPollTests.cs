using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Realtime;
using StarBridge.NativeBridge;

internal static partial class OfficialFleetConnectedTests
{
    private const string PollSource = "officialFleet:7";
    private const string PollInstance = "abcdef0123456789abcdef0123456789";
    private enum PollCase { Reset, ChangedAfterReset, Twice, Timeout, Heartbeat, Cancel, Hide, Unauthorized = 401, Forbidden = 403,
        Missing = 404, Limited = 429, Unavailable = 503 }

    private static IOException ResetRead() => new("synthetic interrupted read",
        new SocketException((int)SocketError.ConnectionReset));

    private sealed class PollHandler(PollCase scenario, Action cancel, Action hide) : HttpMessageHandler
    {
        internal readonly List<string> Paths = [];
        internal int Lists;
        private sealed class BrokenBody : MemoryStream
        {
            public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
                ValueTask.FromException<int>(ResetRead());
        }
        internal Func<bool>? Available;
        internal bool StaleDuringRetry;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var uri = request.RequestUri!;
            if (uri.AbsolutePath.EndsWith("/connected", StringComparison.Ordinal))
            {
                Lists++;
                // The fresh list read follows an accepted wait, so the list is readable again here.
                return Ok(new { schemaVersion = 1, sourceRef = PollSource, version = Lists == 1 ? 42 : 43, members = Array.Empty<object>() });
            }
            if (!uri.AbsolutePath.EndsWith("/activity", StringComparison.Ordinal))
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            Paths.Add(request.Method.Method + " " + uri.PathAndQuery);
            if (Paths.Count > 1) StaleDuringRetry |= Available?.Invoke() == true;
            if ((int)scenario >= 400) return Task.FromResult(new HttpResponseMessage((HttpStatusCode)scenario));
            if (scenario == PollCase.Cancel) { cancel(); token.ThrowIfCancellationRequested(); }
            if (scenario == PollCase.Hide) { hide(); throw ResetRead(); }
            if (scenario == PollCase.ChangedAfterReset && Paths.Count == 1)
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(new BrokenBody()) });
            if (scenario == PollCase.Twice || scenario == PollCase.Reset && Paths.Count == 1) throw ResetRead();
            if (scenario == PollCase.Timeout && Paths.Count == 1)
                throw new TaskCanceledException("client deadline", new TimeoutException());
            if (uri.AbsolutePath.EndsWith("/connected/activity", StringComparison.Ordinal))
                return Ok(new { schemaVersion = 1, sourceRef = PollSource, version = scenario == PollCase.ChangedAfterReset ? 43 : 42 });
            var version = scenario == PollCase.Heartbeat ? 42 : 43;
            return uri.AbsolutePath == "/api/official-fleets/activity"
                ? Ok(new { sourceRef = PollSource, instanceId = PollInstance, version, serverTime = "2026-01-01T00:00:00Z" })
                : Ok(new { instanceId = PollInstance, version });
        }

        private static Task<HttpResponseMessage> Ok(object payload) =>
            Task.FromResult(Json(HttpStatusCode.OK, JsonSerializer.Serialize(payload)));

        internal void Verify(string path, List<string> retries)
        {
            var retried = scenario is PollCase.Reset or PollCase.ChangedAfterReset or PollCase.Twice or PollCase.Timeout;
            Check(Paths.Count == (retried ? 2 : 1) && Paths.All(p => p == "GET " + path),
                scenario + " exact wait count, route and cursor");
            var reason = scenario == PollCase.Timeout ? "ReadTimeout" : "ConnectionReset";
            Check(retried ? retries.SequenceEqual(["retry=1 reason=" + reason]) : retries.Count == 0,
                scenario + " only a fixed retry category, no URL, owner or cursor");
        }
    }

    internal static Task LongPollSocial() => RelayPolls("social");
    internal static Task LongPollCommunity() => RelayPolls("fleets");
    internal static Task LongPollOfficial() => RelayPolls("official-fleets");

    private static async Task RelayPolls(string resource)
    {
        var official = resource == "official-fleets";
        var prefix = official ? "sourceRef=officialFleet%3A7&" : "";
        var path = $"/api/{resource}/activity?{prefix}instance={PollInstance}&after=42&waitSeconds={(official ? 25 : 8)}";
        foreach (var scenario in Enum.GetValues<PollCase>())
        {
            using var caller = new CancellationTokenSource();
            using var page = CancellationTokenSource.CreateLinkedTokenSource(caller.Token);
            using var handler = new PollHandler(scenario, caller.Cancel, page.Cancel);
            var retries = new List<string>();
            void Log(string kind, string value) => retries.Add(RealtimeGatewayJournal.Format(kind, value));
            var origin = new Uri("https://fixture.invalid/");
            using var friends = new FriendsReader(origin, handler) { RealtimeDiagnostic = Log };
            using var community = new CommunityClient(origin, handler) { ActivityDiagnostic = Log };
            try
            {
                var result = official
                    ? await community.WaitOfficialActivityAsync("fixture", BridgePayload.From(new
                        { schemaVersion = 1, sourceRef = PollSource, instance = PollInstance, version = 42 }), () => { }, page.Token)
                    : await friends.WaitActivityAsync("fixture", BridgePayload.From(new
                        { schemaVersion = 1, instance = PollInstance, version = 42 }), page.Token, resource == "fleets");
                Check((scenario is PollCase.Reset or PollCase.ChangedAfterReset or PollCase.Timeout or PollCase.Heartbeat) &&
                    BridgePayload.From(result).GetProperty("version").GetInt64() == (scenario == PollCase.Heartbeat ? 42 : 43),
                    scenario + " cursor reply");
            }
            catch (IOException) when (scenario == PollCase.Twice) { }
            catch (OperationCanceledException) when (scenario is PollCase.Cancel or PollCase.Hide) { }
            catch (AccountBridgeHostException error) when ((int)scenario >= 400)
            {
                var expected = (official, scenario) switch
                {
                    (true, PollCase.Unauthorized) => "communities.identityUnavailable",
                    (true, PollCase.Forbidden) => "communities.notAllowed",
                    (true, _) => "communities.unavailable",
                    (false, PollCase.Unauthorized) => "friends.identity_unavailable",
                    _ => "friends.read_unavailable"
                };
                Check(error.Code == expected, "unchanged activity status mapping");
            }
            handler.Verify(path, retries);
        }
    }

    internal static async Task LongPollConnected()
    {
        const string path = "/app-api/starbridge/v1/official-fleet/connected/activity?sourceRef=officialFleet%3A7&after=42&waitSeconds=25";
        foreach (var scenario in Enum.GetValues<PollCase>())
        {
            using var caller = new CancellationTokenSource();
            IDisposable? subscription = null;
            using var handler = new PollHandler(scenario, caller.Cancel, () => subscription!.Dispose());
            using var host = new ScmAccountBridgeHost(OAuth(handler), new ScmProfileCacheStore(Path.GetTempPath()),
                "integration", () => null, initialSession: Session());
            var retries = new List<string>();
            var published = 0;
            using var watcher = new OfficialFleetConnectedWatcher(() => true, () => new(host.CurrentContext!, host.Generation),
                _ => PollSource, host, snapshot => { if (snapshot != null) published++; }, new Clock(), start: false)
            {
                Diagnostic = line => { if (line.Contains("retry=")) retries.Add(line); }
            };
            using var consumer = watcher.Subscribe(_ => { });
            subscription = consumer;
            handler.Available = () => watcher.ClientSnapshot != null;
            await watcher.PollOnceAsync();
            Check(watcher.ClientSnapshot?.Version == 42, "initial list");
            try
            {
                var delay = await watcher.PollOnceAsync(caller.Token);
                Check(scenario != PollCase.Cancel, "caller cancellation must propagate");
                if (scenario is PollCase.Reset or PollCase.Timeout or PollCase.Heartbeat)
                    Check(delay == OfficialFleetConnectedWatcher.SameVersionPause && watcher.ClientSnapshot?.Version == 42,
                        "same version resumes without republishing");
            }
            catch (OperationCanceledException) when (scenario == PollCase.Cancel) { }
            handler.Verify(path, retries);
            var changed = scenario == PollCase.ChangedAfterReset;
            Check(!handler.StaleDuringRetry && handler.Lists == (changed ? 2 : 1) && published == handler.Lists,
                "no stale read or duplicate list");
            if (changed) Check(watcher.ClientSnapshot?.Version == 43, "fresh list replaces the baseline");
            if (scenario == PollCase.Unauthorized) continue; // Existing session recovery owns 401.
            var seconds = scenario switch
            {
                PollCase.Twice => 1,
                PollCase.Forbidden => 60,
                PollCase.Limited or PollCase.Unavailable => 5,
                _ => 0
            };
            Check(watcher.CurrentBackoff == TimeSpan.FromSeconds(seconds) &&
                watcher.Unsupported == (scenario == PollCase.Missing), scenario + " original watcher backoff");
            if (scenario is PollCase.Twice or PollCase.Hide)
                Check(watcher.ClientSnapshot is null, "failed or hidden list unavailable");
        }
    }

    internal static async Task LongPollClassification()
    {
        (Exception Error, string? Reason)[] cases =
        [
            (new HttpRequestException(HttpRequestError.ConnectionError), "ConnectionError"),
            (new HttpRequestException(HttpRequestError.ResponseEnded), "ResponseEnded"),
            (new HttpRequestException(HttpRequestError.SecureConnectionError), "SecureConnectionError"),
            (new HttpRequestException("nested", ResetRead()), "ConnectionReset"),
            (new IOException("read", new SocketException((int)SocketError.ConnectionAborted)), "ConnectionAborted"),
            (new IOException("read", new SocketException((int)SocketError.TimedOut)), "TimedOut"),
            (new IOException("read", new SocketException((int)SocketError.ConnectionRefused)), null),
            (new HttpRequestException(HttpRequestError.NameResolutionError), null),
            (new HttpRequestException("unknown"), null),
            (new HttpRequestException("status", ResetRead(), HttpStatusCode.Forbidden), null),
            (new OperationCanceledException(), null),
            (new JsonException(), null)
        ];
        foreach (var (error, expected) in cases)
        {
            var calls = 0;
            var log = new List<string>();
            var retry = new LongPollRetry(log.Add);
            try
            {
                await retry.ReadAsync<int>(_ => ++calls == 1 ? throw error : Task.FromResult(42), default, TimeSpan.FromSeconds(1));
                Check(expected != null && calls == 2 && log.Single() == expected, "classified transport failure");
            }
            catch (Exception actual) when (ReferenceEquals(error, actual) && expected == null)
            {
                Check(calls == 1 && log.Count == 0, "non-retryable failure");
            }
        }

        var attempts = 0;
        var reasons = new List<string>();
        var shared = new LongPollRetry(reasons.Add);
        await shared.ReadAsync(async ct =>
        {
            if (++attempts == 1) await Task.Delay(Timeout.Infinite, ct);
            return 42;
        }, default, TimeSpan.FromMilliseconds(30));
        Check(attempts == 2 && reasons.SequenceEqual(["ReadTimeout"]), "client deadline gets one new attempt");
        try
        {
            await shared.ReadAsync<int>(_ => { attempts++; throw ResetRead(); }, default, TimeSpan.FromSeconds(1));
            throw new Exception("expected failure");
        }
        catch (IOException) { Check(attempts == 3 && reasons.Count == 1, "no second allowance after fallback"); }
    }
}
