using System.Collections.Concurrent;
using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.LegacyRelay;
using StarBridge.NativeBridge;

// CX-0751-SCM-BLOCK: SCM answers with a redirect to an interception page.
internal static class ScmBlockTests
{
    private const string BlockHost = "block.example.invalid";
    private static readonly Uri Origin = new("https://scm.flowcld.com/");
    private static readonly Uri Resource = new(Origin, "app-api/starbridge/v1/me?secret=query-value");
    private static readonly ScmOAuthOptions Options = new("fixture", new(Origin, "/oauth/authorize"),
        new(Origin, "/token"), new(Origin, "/me"), "fixture-client", "fixture-resource",
        "openid offline_access", "/callback");

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }

    internal static HttpResponseMessage Blocked(int status = 302,
        string location = "https://" + BlockHost + "/static/webblock.html?d=scm.flowcld.com")
    {
        var response = new HttpResponseMessage((HttpStatusCode)status);
        response.Headers.TryAddWithoutValidation("Location", location);
        return response;
    }

    private static HttpResponseMessage Status(int status) =>
        new((HttpStatusCode)status) { Content = new StringContent("{}") };

    internal sealed class Script(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> reply)
        : HttpMessageHandler
    {
        internal Script(Func<HttpRequestMessage, HttpResponseMessage> reply) : this((r, _) => Task.FromResult(reply(r))) { }
        internal readonly ConcurrentQueue<Uri> Sent = new();
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Sent.Enqueue(request.RequestUri!);
            return reply(request, token);
        }
    }

    private sealed class Fixture
    {
        internal readonly CelebrationTestClock Clock = new();
        internal Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> Reply =
            (_, _) => Task.FromResult(Blocked());
        internal readonly Script Handler;
        internal readonly ScmHttpClient Http;
        internal double Jitter = 0.5;
        internal int Sent => Handler.Sent.Count;

        internal Fixture()
        {
            Handler = new((request, token) => Reply(request, token));
            Http = new(Handler, new ScmBlockGate { Clock = Clock, Jitter = () => Jitter });
        }

        internal async Task<HttpStatusCode> Get(Uri? uri = null, CancellationToken token = default, HttpMethod? method = null)
        {
            using var request = new HttpRequestMessage(method ?? HttpMethod.Get, uri ?? Resource);
            using var response = await Http.SendAsync(request, "token-value", token);
            return response.StatusCode;
        }

        internal async Task<ScmUpstreamBlockedException> ExpectBlocked(Uri? uri = null, HttpMethod? method = null)
        {
            try { await Get(uri, method: method); }
            catch (ScmUpstreamBlockedException error) { return error; }
            throw new InvalidOperationException("Expected a blocked upstream.");
        }

        internal void Advance(double seconds) => Clock.Advance(TimeSpan.FromSeconds(seconds));

        // The cooldown must stay closed until exactly this many seconds have passed.
        internal async Task Cooldown(double seconds)
        {
            var sent = Sent;
            Advance(seconds - 0.01);
            await ExpectBlocked();
            Check(Sent == sent, $"no request before {seconds}s");
            Advance(0.01);
        }
    }

    private static async Task InLogRoot(Func<Func<string[]>, Task> run)
    {
        var directory = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, "scm-block-tests", Guid.NewGuid().ToString("N")));
        try
        {
            using var root = HostDataRoot.PushPreparedTestRoot(directory.FullName);
            var path = Path.Combine(directory.FullName, "scm-auth-diagnostics.log");
            await run(() => File.Exists(path) ? File.ReadAllLines(path) : []);
        }
        finally { directory.Delete(recursive: true); }
    }

    internal static async Task Detects()
    {
        foreach (var status in new[] { 301, 302, 303, 307, 308 })
        {
            var f = new Fixture { Reply = (_, _) => Task.FromResult(Blocked(status)) };
            var error = await f.ExpectBlocked();
            Check(error.RedirectHost == BlockHost && error.StatusCode == HttpStatusCode.ServiceUnavailable, "blocked " + status);
            Check(!ScmRouteState.TransportFailure(error), "never counted as a transport failure");
            Check(f.Handler.Sent.All(uri => uri.Host == Origin.Host), "redirect target must never be contacted");
        }
        var post = new Fixture();
        using var request = new HttpRequestMessage(HttpMethod.Post, Options.TokenEndpoint);
        try { await post.Http.SendAsync(request); throw new InvalidOperationException("Expected a blocked POST."); }
        catch (ScmUpstreamBlockedException) { }
    }

    internal static async Task OrdinaryRedirects()
    {
        foreach (var location in new[] { "https://scm.flowcld.com/other", "https://SCM.flowcld.com./other",
            "https://flowcld.xyz/", "/relative", "relative?x=1", null })
        {
            var f = new Fixture
            {
                Reply = (_, _) => Task.FromResult(location is null ? new HttpResponseMessage(HttpStatusCode.Found) : Blocked(302, location))
            };
            for (var i = 0; i < 2; i++)
                Check(await f.Get() == HttpStatusCode.Found, "ordinary redirect stays a response: " + location);
            Check(f.Sent == 2, "ordinary redirect never cools down");
        }
        var ok = new Fixture { Reply = (_, _) => { var r = Blocked(); r.StatusCode = HttpStatusCode.Created; return Task.FromResult(r); } };
        Check(await ok.Get() == HttpStatusCode.Created, "only redirects are inspected");
    }

    internal static async Task SingleTrial()
    {
        var f = new Fixture();
        await f.ExpectBlocked();
        for (var i = 0; i < 50; i++) Check((await f.ExpectBlocked()).RedirectHost == BlockHost, "same redirect host");
        Check(f.Sent == 1, "nothing is sent while cooling");
        f.Advance(15);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Reply = async (_, ct) => { await release.Task.WaitAsync(ct); return Blocked(); };
        var calls = Enumerable.Range(0, 20).Select(_ => Task.Run(() => f.ExpectBlocked())).ToArray();
        // The trial is claimed before its log line and its request, so the others may return first.
        await CelebrationTestClock.Until(() => calls.Count(call => call.IsCompleted) == 19 && f.Sent >= 2);
        Check(f.Sent == 2, "one trial only");
        release.SetResult();
        await Task.WhenAll(calls);
        Check(f.Sent == 2, "one trial after release");
    }

    // Requests that were already in flight report the same block, not a longer one.
    internal static async Task ParallelBlocksShareOneStep()
    {
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var f = new Fixture { Reply = async (_, ct) => { await release.Task.WaitAsync(ct); return Blocked(); } };
        var calls = Enumerable.Range(0, 8).Select(_ => f.ExpectBlocked()).ToArray();
        Check(f.Sent == 8, "all in flight before the first answer");
        release.SetResult();
        await Task.WhenAll(calls);
        await f.Cooldown(15);
        await f.ExpectBlocked();
        Check(f.Sent == 9, "first step only");
    }

    internal static async Task Backoff()
    {
        var f = new Fixture();
        await f.ExpectBlocked();
        foreach (var seconds in new[] { 15, 30, 60, 60, 60 })
        {
            await f.Cooldown(seconds);
            await f.ExpectBlocked();
        }
        Check(f.Sent == 6, "one request per step");
        foreach (var status in new[] { 401, 200, 500 })
        {
            f.Advance(60);
            f.Reply = (_, _) => Task.FromResult(Status(status));
            Check(await f.Get() == (HttpStatusCode)status && await f.Get() == (HttpStatusCode)status, "cleared by " + status);
            f.Reply = (_, _) => Task.FromResult(Blocked());
            await f.ExpectBlocked();
            await f.Cooldown(15);
            await f.ExpectBlocked();
        }
        foreach (var (jitter, first, cap) in new[] { (0d, 12d, 48d), (1d, 18d, 60d) })
        {
            var j = new Fixture { Jitter = jitter };
            await j.ExpectBlocked();
            await j.Cooldown(first);
            for (var i = 0; i < 3; i++) { await j.ExpectBlocked(); j.Advance(60); }
            await j.ExpectBlocked();
            await j.Cooldown(cap);
            await j.ExpectBlocked();
        }
    }

    internal static async Task TrialRelease()
    {
        var f = new Fixture();
        await f.ExpectBlocked();
        f.Advance(15);
        // Cancelled trial.
        f.Reply = async (_, ct) => { await Task.Delay(Timeout.Infinite, ct); return Status(200); };
        using var cancel = new CancellationTokenSource();
        var trial = f.Get(token: cancel.Token);
        await CelebrationTestClock.Until(() => f.Sent == 2);
        cancel.Cancel();
        try { await trial; throw new InvalidOperationException("Expected cancellation."); }
        catch (OperationCanceledException) { }
        // It proved nothing, so the next request is the trial, without another wait.
        // Network lost: the same step again.
        f.Reply = (_, _) => throw new HttpRequestException("Synthetic outage.");
        try { await f.Get(); throw new InvalidOperationException("Expected an outage."); }
        catch (HttpRequestException error) when (error is not ScmUpstreamBlockedException) { }
        f.Reply = (_, _) => Task.FromResult(Blocked());
        await f.Cooldown(15);
        await f.ExpectBlocked();
        await f.Cooldown(30);
        f.Reply = (_, _) => Task.FromResult(Status(200));
        Check(await f.Get() == HttpStatusCode.OK && f.Sent == 5, "slot is never leaked");
    }

    // The 12-22 outage: every GET was redirected, every PUT and POST succeeded.
    internal static async Task OnlyReadsBlocked()
    {
        var f = new Fixture { Reply = (r, _) => Task.FromResult(r.Method == HttpMethod.Get ? Blocked() : Status(200)) };
        await f.ExpectBlocked();
        foreach (var seconds in new[] { 15, 30, 60, 60 })
        {
            foreach (var method in new[] { HttpMethod.Put, HttpMethod.Post, HttpMethod.Delete })
                Check(await f.Get(method: method) == HttpStatusCode.OK, "writes still go out: " + method);
            var sent = f.Sent;
            await f.ExpectBlocked(method: HttpMethod.Head);
            Check(f.Sent == sent, "HEAD is a read");
            // A successful write neither reopens the reads nor restarts their steps.
            await f.Cooldown(seconds);
            await f.ExpectBlocked();
            Check(f.Sent == sent + 1, "one read per step");
        }
    }

    internal static async Task OnlyWritesBlocked()
    {
        var f = new Fixture { Reply = (r, _) => Task.FromResult(r.Method == HttpMethod.Get ? Status(200) : Blocked()) };
        await f.ExpectBlocked(method: HttpMethod.Post);
        Check(await f.Get() == HttpStatusCode.OK, "reads still go out");
        await f.ExpectBlocked(method: HttpMethod.Put);
        Check(f.Sent == 2, "a successful read does not reopen the writes");
    }

    private sealed class TrackedContent : StringContent
    {
        internal bool Disposed;
        internal TrackedContent() : base("") { }
        protected override void Dispose(bool disposing) { Disposed = true; base.Dispose(disposing); }
    }

    // Uri.IdnHost throws for this host although the address itself parses.
    internal static async Task MalformedRedirect()
    {
        var f = new Fixture();
        await f.ExpectBlocked();
        f.Advance(15);
        var content = new TrackedContent();
        f.Reply = (_, _) =>
        {
            var response = Blocked(302, "https://xn--\u00e9.example.invalid/");
            response.Content = content;
            return Task.FromResult(response);
        };
        await f.ExpectBlocked();
        Check(content.Disposed, "the response is released");
        f.Reply = (_, _) => Task.FromResult(Status(200));
        await f.Cooldown(30);
        Check(await f.Get() == HttpStatusCode.OK && f.Sent == 3, "the trial slot is never stuck");
    }

    internal static async Task IndependentOrigins()
    {
        var f = new Fixture { Reply = (r, _) => Task.FromResult(r.RequestUri!.Host == Origin.Host ? Blocked() : Status(200)) };
        await f.ExpectBlocked();
        await f.ExpectBlocked();
        Check(await f.Get(new("https://flowcld.xyz/app-api/x")) == HttpStatusCode.OK, "other origin still sends");
        Check(f.Sent == 2, "only the blocked origin is held back");
    }

    internal static Task Diagnostics() => InLogRoot(async lines =>
    {
        var f = new Fixture();
        await f.ExpectBlocked();
        for (var i = 0; i < 50; i++) await f.ExpectBlocked();
        string[] Of(string outcome) => lines().Where(line => line.Contains($"step=http-response outcome={outcome} ", StringComparison.Ordinal)).ToArray();
        Check(Of("blocked").Length == 1 && Of("blocked-suppressed").Length == 0, "local failures are silent");
        Check(Of("blocked")[0].EndsWith("outcome=blocked method=GET status=302 host=scm.flowcld.com redirectHost=" +
            BlockHost + " waitSeconds=15", StringComparison.Ordinal), "blocked fields");
        f.Advance(15);
        f.Reply = (_, _) => Task.FromResult(Status(200));
        await f.Get();
        Check(Of("blocked-suppressed") is [var summary] &&
            summary.EndsWith("host=scm.flowcld.com count=50", StringComparison.Ordinal), "one summary");
        var all = string.Join('\n', lines());
        foreach (var secret in new[] { "webblock", "app-api", "query-value", "token-value", "static" })
            Check(!all.Contains(secret, StringComparison.Ordinal), "log leaks " + secret);

        var hostile = new Fixture { Reply = (_, _) => Task.FromResult(Blocked(302, "https://" + new string('a', 60) + "." + new string('b', 60) + "_x.invalid/")) };
        await hostile.ExpectBlocked();
        var host = Of("blocked")[^1].Split("redirectHost=")[1].Split(' ')[0];
        Check(host.Length <= 100 && host.All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-'), "bounded host");
    });

    private sealed class Vault(string? stored = null) : ITokenVault
    {
        internal int Saves, Deletes;
        public void SaveRefreshToken(string accountKey, string refreshToken) { Saves++; stored = refreshToken; }
        public string? LoadRefreshToken(string accountKey) => stored;
        public string? LoadActiveAccountKey() => stored is null ? null : "fixture:subject";
        public void DeleteRefreshToken(string accountKey) => Deletes++;
    }

    private sealed class NoMigration : ILegacyMigrationCredentialStore
    {
        public LegacyMigrationCredential? Load() => null;
        public void Save(LegacyMigrationCredential credential) => throw new InvalidOperationException("Unexpected save.");
        public void Delete() => throw new InvalidOperationException("Unexpected delete.");
    }

    private sealed class NoRelay : ILegacyRelayAccountPort
    {
        public Task<LegacyRelayAccessState> EstablishAsync(ScmOAuthSession session, string expectedLegacyAccountId,
            CancellationToken cancellationToken) => throw new InvalidOperationException("Unexpected relay request.");
        public Task<LegacyRelayProfileReadResult> ReadOwnProfileAsync(ScmOAuthSession session, string expectedLegacyAccountId,
            CancellationToken cancellationToken) => throw new InvalidOperationException("Unexpected relay request.");
        public void Reset() { }
    }

    private static async Task<AccountBridgeHostException> HostError(Func<Task> action)
    {
        try { await action(); }
        catch (AccountBridgeHostException error) { return error; }
        throw new InvalidOperationException("Expected a stable Host error.");
    }

    // Ten minutes of the real owner-link read, every three seconds.
    internal static Task OwnerLinkTraffic() => InLogRoot(async lines =>
    {
        foreach (var jitter in new[] { 0d, 0.5, 1d })
        {
            var f = new Fixture { Jitter = jitter };
            var vault = new Vault();
            var oauth = new OAuthPkceClient(f.Http, vault, Options);
            using var legacy = new HttpClient(f.Handler, disposeHandler: false);
            var links = new IdentityLinkClient(f.Http, legacy, Options, () => Origin);
            var coordinator = new ScmAccountCompatibilityCoordinator(
                new IdentityLinkCoordinator(oauth, links, new NoMigration()), links, new NoMigration());
            var session = new ScmOAuthSession("fixture", "subject", "Fixture", "token-value", DateTimeOffset.UtcNow.AddHours(1), []);
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(HostDataRoot.CurrentRoot, "profile")),
                "fixture", () => null, initialSession: session, compatibilityReader: new(coordinator, new NoRelay()));
            var context = host.CurrentContext!;
            var before = lines().Count(line => line.Contains("step=owner-compat", StringComparison.Ordinal));
            for (var i = 0; i < 200; i++)
            {
                var error = await HostError(() => host.GetCompatibilityStateAsync(context, default));
                Check(error.Code == AccountBridgeStableErrors.ScmUnreachable && error.Retryable, "blocked owner link: " + error.Code);
                f.Advance(3);
            }
            var reads = f.Handler.Sent.Count(uri => uri.AbsolutePath.EndsWith("/identity-link", StringComparison.Ordinal));
            Check(reads > 1 && f.Sent <= 16, $"bounded traffic: {f.Sent}");
            Check(lines().Count(line => line.Contains("step=owner-compat", StringComparison.Ordinal)) - before == reads,
                "owner-link failures are logged once per real response");
            Check(host.CurrentContext == context && vault.Deletes == 0, "blocking never signs out");
        }
    });

    private static HttpResponseMessage Json(object body) =>
        new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(body)) };

    private static readonly ScmOAuthSession WriterSession = new("fixture", "subject", "Fixture", "synthetic-access",
        DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "profile.write", "trade.read", "trade.write"]);

    private static async Task<Exception> Fails(Func<Task> run)
    {
        try { await run(); }
        catch (Exception error) { return error; }
        throw new InvalidOperationException("Expected a failure.");
    }

    // Presence PUT and the retried-after-401 path: whatever happens to the reads
    // around a write, SCM receives that write once.
    internal static async Task PresenceWriteSentOnce()
    {
        var (writes, refreshes) = (0, 0);
        bool blockReads = true, blockWrites = false, reject = false;
        var f = new Fixture
        {
            Reply = async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                    return blockReads ? Blocked() : Json(new { subject = "subject", capabilities = WriterSession.Capabilities });
                if (request.RequestUri == Options.TokenEndpoint)
                {
                    refreshes++;
                    return Json(new { access_token = "synthetic-new", refresh_token = "synthetic-rotated", expires_in = 3600 });
                }
                Check(request.Method == HttpMethod.Put && request.RequestUri == Options.PresenceStatusEndpoint, "presence route");
                writes++;
                if (blockWrites) return Blocked();
                if (reject) return new(HttpStatusCode.Unauthorized);
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                return Json(new { signInStatus = body.RootElement.GetProperty("status").GetInt32() });
            }
        };
        var vault = new Vault("synthetic-refresh");
        var oauth = new OAuthPkceClient(f.Http, vault, Options);
        for (var status = 1; status <= 3; status++)
        {
            var saved = await oauth.UpdatePresenceStatusAsync(WriterSession, status, default);
            Check(saved.Status.SignInStatus == status, "a write succeeds while reads are blocked");
            // The read that follows is blocked; the finished write is not repeated.
            Check(ScmUpstreamBlockedException.Find(await Fails(() => oauth.RefreshIdentityAsync(WriterSession, default))) is not null,
                "the following read is blocked");
            Check(writes == status, "sent once: " + writes);
        }

        // The first PUT gets 401, the refresh works, the identity read is blocked.
        reject = true;
        writes = 0;
        Check(await Fails(() => oauth.UpdatePresenceStatusAsync(WriterSession, 1, default)) is HttpRequestException, "temporary failure");
        Check(writes == 1 && refreshes == 1 && vault.Deletes == 0, $"not replayed: writes={writes} refreshes={refreshes}");

        // The write itself is blocked: no automatic second attempt, and repeats stay local.
        var blocked = new Fixture { Reply = f.Reply };
        (blockWrites, reject, writes) = (true, false, 0);
        oauth = new OAuthPkceClient(blocked.Http, new Vault("synthetic-refresh"), Options);
        for (var i = 0; i < 3; i++)
            Check(await Fails(() => oauth.UpdatePresenceStatusAsync(WriterSession, 1, default)) is ScmUpstreamBlockedException, "blocked write");
        blocked.Advance(60);
        Check(writes == 1, "a blocked write is not sent again: " + writes);
    }

    // This write is confirmed by a read-back, which is what gets blocked.
    internal static async Task TradeProfileWriteSentOnce()
    {
        var writes = 0;
        bool blockWrites = false, blockAfterWrite = true;
        var row = new
        {
            tradeTime = "[1,1,1,1,1,1,1]", tradeStartTime = "20:00", tradeEndTime = "22:00",
            timezoneId = 1, userMobile = "original"
        };
        var changes = BridgePayload.From(new { userMobile = "submitted" });
        HttpResponseMessage Reply(HttpRequestMessage request)
        {
            // The background copy of the trade window is a different write.
            if (request.RequestUri!.AbsolutePath.EndsWith("/trade-window", StringComparison.Ordinal)) return new(HttpStatusCode.NoContent);
            if (request.Method == HttpMethod.Get)
                return blockAfterWrite && writes > 0 ? Blocked() : Json(new { code = 0, data = row });
            Check(request.Method == HttpMethod.Put && request.RequestUri.AbsolutePath == "/app-api/member/user/update", "trade profile route");
            writes++;
            return blockWrites ? Blocked() : Json(new { code = 0, data = true });
        }
        var f = new Fixture { Reply = (request, _) => Task.FromResult(Reply(request)) };
        var oauth = new OAuthPkceClient(f.Http, new Vault(), Options);
        Check(await Fails(() => oauth.TradeProfileAsync(WriterSession, true, changes, () => true, default))
            is AccountBridgeHostException { Code: "trade_profile.unknown" }, "the result is unknown, not failed");
        Check(writes == 1, "sent once: " + writes);
        blockAfterWrite = false;
        f.Advance(15);
        await oauth.TradeProfileAsync(WriterSession, false, default, () => true, default);
        Check(writes == 1, "the later read does not repeat it: " + writes);

        var second = new Fixture { Reply = f.Reply };
        (blockWrites, writes) = (true, 0);
        oauth = new OAuthPkceClient(second.Http, new Vault(), Options);
        var result = await oauth.TradeProfileAsync(WriterSession, true, changes, () => true, default);
        Check(BridgePayload.From(result.Data).GetProperty("requiresReview").GetBoolean(), "a blocked write asks for a review");
        Check(writes == 1, "a blocked write is not sent again: " + writes);
    }

    // A blocked refresh on the domestic route already meant "start overseas next time".
    // The brake must not lose that, nor write it again for every held-back refresh.
    internal static Task DomesticRefreshRecordedOnce() => InLogRoot(async _ =>
    {
        foreach (var source in new[] { "region-api", "runtime-domestic" })
        foreach (var held in new[] { false, true })
        {
            var path = Path.Combine(HostDataRoot.CurrentRoot, source + held, "scm-route-state.json");
            var now = DateTimeOffset.UtcNow;
            var domestic = ScmWebsiteRouting.DomesticRoot;
            var state = new ScmRouteState(path, () => now);
            Check(state.StartupFallback(true) is null, "automatic route");
            state.SetActive(new ScmRegionRoute(domestic, domestic, source, now, IsCN: true));
            var f = new Fixture();
            var vault = new Vault("fixture-refresh");
            var oauth = new OAuthPkceClient(f.Http, vault, Options) { RouteState = state, SessionClock = f.Clock, RestoreBackoffRandom = () => 0.5 };
            async Task Restore()
            {
                try { await oauth.TryRestoreSessionAsync(default); }
                catch (HttpRequestException) { return; }
                throw new InvalidOperationException("Expected a blocked refresh.");
            }
            void Advance(double seconds) { f.Advance(seconds); now = now.AddSeconds(seconds); }

            // Another write received the real answer; the refresh only meets the brake.
            if (held) await f.ExpectBlocked(method: HttpMethod.Post);
            await Restore();
            Check(f.Sent == 1 && state.Inspect().RestartRequired && File.Exists(path), $"recorded: {source} held={held}");
            var recorded = File.ReadAllText(path);
            var revision = state.Capture()!.Revision;
            for (var i = 0; i < 100; i++) { Advance(3); await Restore(); }
            Check(f.Sent is > 1 and <= 8, $"braked: {f.Sent}");
            Check(File.ReadAllText(path) == recorded && state.Capture()!.Revision == revision, "one outage is recorded once");
            Check(new ScmRouteState(path, () => now).StartupFallback(true) == "fallback-login", "the next start goes overseas");
            state.LoginSucceeded();
            Check(!File.Exists(path), "a recovery ends the outage");
            Advance(61);
            await Restore();
            Check(File.Exists(path) && vault.Deletes == 0, "the next outage is recorded again");
        }
    });

    internal static Task LoginWhileCooling() => InLogRoot(async _ =>
    {
        var f = new Fixture();
        var opened = 0;
        var browser = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var vault = new Vault();
        var oauth = new OAuthPkceClient(f.Http, vault, Options,
            authorizationBrowser: _ => { Interlocked.Increment(ref opened); browser.TrySetResult(); });
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(HostDataRoot.CurrentRoot, "profile")),
            "fixture", () => null, deferBusinessStartup: true);
        await f.ExpectBlocked();
        for (var i = 0; i < 3; i++)
        {
            var error = await HostError(() => host.LoginAsync(default).WaitAsync(TimeSpan.FromSeconds(5)));
            Check(error.Code == AccountBridgeStableErrors.ScmUnreachable && error.Retryable, "login reports the block: " + error.Code);
        }
        Check(opened == 0 && f.Sent == 1, "no browser and no request while cooling");
        f.Advance(15);
        using var cancel = new CancellationTokenSource();
        var login = host.LoginAsync(cancel.Token);
        await browser.Task.WaitAsync(TimeSpan.FromSeconds(5));
        cancel.Cancel();
        try { await login; throw new InvalidOperationException("Expected cancellation."); }
        catch (OperationCanceledException) { }
        Check(opened == 1 && vault.Saves == 0 && vault.Deletes == 0, "login works again after the cooldown");
    });

    internal static Task LoginExchangeBlocked() => InLogRoot(async _ =>
    {
        var f = new Fixture();
        var opened = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
        var vault = new Vault();
        var oauth = new OAuthPkceClient(f.Http, vault, Options, authorizationBrowser: uri => opened.TrySetResult(uri));
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(HostDataRoot.CurrentRoot, "profile")),
            "fixture", () => null, deferBusinessStartup: true);
        var login = host.LoginAsync(default);
        var query = (await opened.Task.WaitAsync(TimeSpan.FromSeconds(5))).Query.TrimStart('?').Split('&')
            .Select(item => item.Split('=', 2)).ToDictionary(pair => pair[0], pair => Uri.UnescapeDataString(pair[1]));
        var callback = new Uri(query["redirect_uri"] + "?state=" + Uri.EscapeDataString(query["state"]) + "&code=fixture-code");
        Check(callback.IsLoopback, "Only loopback HTTP is permitted.");
        using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false });
        using var response = await http.GetAsync(callback);
        var error = await HostError(() => login.WaitAsync(TimeSpan.FromSeconds(10)));
        Check(error.Code == AccountBridgeStableErrors.ScmUnreachable && error.Retryable, "exchange reports the block: " + error.Code);
        Check(f.Handler.Sent.Count(uri => uri == Options.TokenEndpoint) == 1 && f.Sent == 1, "the code is never replayed");
        Check(vault.Saves == 0 && vault.Deletes == 0, "blocking never touches credentials");
    });
}
