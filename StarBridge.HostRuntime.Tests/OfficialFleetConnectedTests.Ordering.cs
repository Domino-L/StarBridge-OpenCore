using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

// r54 connected members, contract rev3 ordering (seq, tombstone, 409, DELETE retry)
// and the R2 entry/transport cases. Split from OfficialFleetConnectedTests.cs.
internal static partial class OfficialFleetConnectedTests
{
    // HK without r54 answers 404: stop quietly (one diagnostic at most, no
    // periodic retry); one more try only when the conditions change.
    internal static async Task Quiet404()
    {
        var (reporter, transport, clock, state) = Reporter();
        state.Want = new(OwnerA, 1, Report(), "choice-1");
        for (var i = 0; i < 4; i++) transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Unsupported, 404));
        await reporter.EvaluateAsync();
        for (var i = 0; i < 5; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT"]) && reporter.Unsupported, "404: no periodic retry");
        // Visibility/sharing closed and open again: one more try, then quiet again.
        state.Want = null; await reporter.EvaluateAsync();
        state.Want = new(OwnerA, 1, Report(), "choice-1");
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT"]), "conditions changed: exactly one more try, then quiet");
        // A newly saved choice is a change too.
        state.Want = new(OwnerA, 1, Report(), "choice-2");
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "PUT"]), "new saved choice: one more try");
        // So is another session generation.
        state.Want = new(OwnerA, 2, Report(), "choice-2");
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "PUT", "PUT"]) && !transport.Deletes.Any(),
            "new generation: one more try; never a DELETE after 404");
        Check(transport.Diagnostics.Count(d => d.Contains("404", StringComparison.Ordinal)) == 1 &&
            transport.Diagnostics.All(d => !d.Contains("owner", StringComparison.Ordinal)), "at most one diagnostic, without identity");
        // Watcher: list/activity 404 is quiet the same way; a new consumer after none tries once more.
        var watchClock = new Clock();
        var watchTransport = new FakeTransport { List = () => new(OfficialFleetConnectedStatus.Unsupported, 404) };
        var diagnostics = new List<string>();
        using var watcher = new OfficialFleetConnectedWatcher(() => true, () => new(OwnerA, 1), _ => "officialFleet:7", watchTransport,
            _ => { }, watchClock, start: false) { Diagnostic = diagnostics.Add };
        var consumer = watcher.Subscribe(_ => { });
        for (var i = 0; i < 4; i++) { await watcher.PollOnceAsync(); watchClock.Now += TimeSpan.FromMinutes(2); }
        Check(watchTransport.CallsNow().SequenceEqual(["LIST"]) && watcher.Unsupported, "watcher 404: no periodic retry");
        consumer.Dispose(); await watcher.PollOnceAsync();
        consumer = watcher.Subscribe(_ => { });
        for (var i = 0; i < 3; i++) { await watcher.PollOnceAsync(); watchClock.Now += TimeSpan.FromMinutes(2); }
        consumer.Dispose();
        Check(watchTransport.CallsNow().SequenceEqual(["LIST", "LIST"]) && diagnostics.Count(d => d.Contains("404", StringComparison.Ordinal)) == 1,
            "a new consumer after none: one more try, still quiet, one diagnostic");
    }

    // rev3 "late PUT after withdraw": the DELETE seq is larger than every PUT
    // already sent; a PUT HK commits late is refused (409) and never retried.
    internal static async Task DeleteSeqFollowsEveryPutAndLatePutIsSuperseded()
    {
        var (reporter, transport, clock, state) = Reporter();
        await reporter.EvaluateAsync();
        clock.Now += TimeSpan.FromSeconds(61);
        var release = new TaskCompletionSource<OfficialFleetConnectedResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        transport.Hold = release.Task;
        var evaluation = Task.Run(() => reporter.EvaluateAsync());
        await Until(() => transport.CallsNow().SequenceEqual(["PUT", "PUT"]), "second PUT on the wire");
        state.Want = null;
        var withdrawal = reporter.WithdrawNowAsync();
        await Until(() => transport.CallsNow().Length == 3, "DELETE sent while that PUT is on the wire");
        release.SetResult(new(OfficialFleetConnectedStatus.Superseded, 409)); // HK got the DELETE first.
        await withdrawal.WaitAsync(TimeSpan.FromSeconds(5));
        await evaluation.WaitAsync(TimeSpan.FromSeconds(5));
        transport.Hold = null;
        Check(transport.Deletes.Count == 2 && transport.Deletes.All(d => d.Seq == transport.Deletes[0].Seq && d.Owner == OwnerA) &&
            transport.PutSeqs.All(seq => seq < transport.Deletes[0].Seq) && transport.PutSeqs[0] < transport.PutSeqs[1],
            "the DELETE seq is larger than every PUT already sent; the one follow-up repeats it");
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().Count(c => c == "PUT") == 2, "the superseded PUT is never retried");
        state.Want = new(OwnerA, 1, Report());
        await reporter.EvaluateAsync();
        Check(transport.PutSeqs[^1] > transport.Deletes[0].Seq, "sharing again: the new PUT's seq is larger than the DELETE");
        // A plain 409 answer is "nothing to do": no retry until the cadence or a change.
        var (quiet, quietTransport, quietClock, _) = Reporter();
        quietTransport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Superseded, 409));
        await quiet.EvaluateAsync();
        quietClock.Now += TimeSpan.FromSeconds(5); await quiet.EvaluateAsync();
        quietClock.Now += TimeSpan.FromSeconds(20); await quiet.EvaluateAsync();
        Check(quietTransport.CallsNow().SequenceEqual(["PUT"]) && quietTransport.Diagnostics.Count == 0, "409: not retried and not an error");
        quietClock.Now += TimeSpan.FromSeconds(40); await quiet.EvaluateAsync();
        Check(quietTransport.CallsNow().SequenceEqual(["PUT", "PUT"]) && quietTransport.PutSeqs[1] > quietTransport.PutSeqs[0],
            "the next cadence report takes a newer seq");
        // Real transport: 409 OFFICIAL_FLEET_CONNECTED_SUPERSEDED is classified as Superseded.
        using var handler = new Wire();
        handler.Reply = _ => Json(HttpStatusCode.Conflict, "{\"code\":\"OFFICIAL_FLEET_CONNECTED_SUPERSEDED\"}");
        var superseded = (await OAuth(handler).ReportOfficialFleetConnectedAsync(Session(), Report(), default, _ => 5)).Result;
        Check(superseded is { Status: OfficialFleetConnectedStatus.Superseded, HttpStatus: 409 } && handler.Requests.Count == 1,
            "409 SUPERSEDED: one request, no retry");
    }

    // rev3 "restart after withdraw" and "clock went back": the seq kept on disk
    // never goes back across a restart, and a clock moved back gives last + 1.
    internal static Task SeqSurvivesRestartAndClockGoingBack()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-r54-seq-" + Guid.NewGuid().ToString("N"));
        try
        {
            var clock = new Clock();
            var seq = OfficialFleetConnectedSeq.ForDataRoot(root, clock);
            var first = seq.Next(OwnerA);
            Check(first == clock.Now.ToUnixTimeMilliseconds() * 1000, "time based: Unix ms x 1000");
            var sameMs = seq.Next(OwnerA);
            Check(sameMs == first + 1, "a second seq in the same millisecond counts up");
            clock.Now -= TimeSpan.FromMinutes(10);
            var back = seq.Next(OwnerA);
            Check(back == sameMs + 1, "clock moved back: last + 1");
            Check(seq.Next(OwnerB) == clock.Now.ToUnixTimeMilliseconds() * 1000, "another account has its own sequence");
            var path = seq.PathFor(OwnerA)!;
            var text = File.ReadAllText(path);
            Check(text == back.ToString(System.Globalization.CultureInfo.InvariantCulture) && text.All(char.IsAsciiDigit),
                "the file holds only the number");
            Check(Path.GetFileName(path) == StarBridge.HostRuntime.Privacy.LocalPrivacyStore.OwnerHash(OwnerA) + ".seq" &&
                !path.Contains(OwnerA.Subject, StringComparison.Ordinal), "the file name is the owner hash only");
            Check(Directory.GetFiles(Path.GetDirectoryName(path)!).All(f => f.EndsWith(".seq", StringComparison.Ordinal)), "no temporary file left");
            // Restart (new instance) with the clock still behind: never below the last sent seq.
            var restarted = OfficialFleetConnectedSeq.ForDataRoot(root, clock);
            Check(restarted.Next(OwnerA) == back + 1, "after a restart the seq continues above the last one sent");
            // Clock ahead again: time based again.
            clock.Now += TimeSpan.FromHours(1);
            Check(restarted.Next(OwnerA) == clock.Now.ToUnixTimeMilliseconds() * 1000, "clock passed the last seq: time based again");
            // An unreadable file falls back to the time.
            File.WriteAllText(path, "not-a-number");
            Check(OfficialFleetConnectedSeq.ForDataRoot(root, clock).Next(OwnerA) == clock.Now.ToUnixTimeMilliseconds() * 1000,
                "unreadable file: time based");
            Check(OfficialFleetConnectedSeq.IsSeq(1) && OfficialFleetConnectedSeq.IsSeq(9007199254740991) &&
                !OfficialFleetConnectedSeq.IsSeq(0) && !OfficialFleetConnectedSeq.IsSeq(9007199254740992), "contract seq range");
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
        return Task.CompletedTask;
    }

    // rev3 latePut: a PUT times out after 30 s and is never replayed with its seq;
    // a resend re-samples and takes a new, larger seq.
    internal static async Task PutTimeoutResendsWithANewSeq()
    {
        var (reporter, transport, clock, _) = Reporter();
        transport.FailAfterSend = new TaskCanceledException("synthetic PUT timeout");
        await reporter.EvaluateAsync();
        clock.Now += TimeSpan.FromSeconds(5);
        await reporter.EvaluateAsync();
        Check(transport.PutSeqs.Count == 2 && transport.PutSeqs[1] > transport.PutSeqs[0], "the resend after a timeout uses a new, larger seq");
        // Real OAuth transport: the request is cut at the configured timeout; the next call takes a new seq.
        using var handler = new Wire();
        var calls = 0;
        handler.ReplyAsync = async (seen, token) =>
        {
            if (Interlocked.Increment(ref calls) == 1) await Task.Delay(Timeout.InfiniteTimeSpan, token);
            return Json(HttpStatusCode.OK, "{\"schemaVersion\":1,\"accepted\":true,\"leaseSeconds\":150,\"nextReportSeconds\":60}");
        };
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new Vault(), Options()) { OfficialFleetConnectedPutTimeout = TimeSpan.FromMilliseconds(300) };
        Check(oauth.OfficialFleetConnectedPutTimeout == TimeSpan.FromMilliseconds(300) &&
            new OAuthPkceClient(new ScmHttpClient(handler), new Vault(), Options()).OfficialFleetConnectedPutTimeout == TimeSpan.FromSeconds(30),
            "production PUT timeout is 30 s");
        var seqs = new OfficialFleetConnectedSeq(null, new Clock());
        var timedOut = false;
        try { await oauth.ReportOfficialFleetConnectedAsync(Session(), Report(), default, _ => seqs.Next(OwnerA)); }
        catch (OperationCanceledException) { timedOut = true; }
        Check(timedOut, "the PUT is cut at its timeout");
        var resent = await oauth.ReportOfficialFleetConnectedAsync(Session(), Report(), default, _ => seqs.Next(OwnerA));
        var bodies = handler.Requests.Select(r => JsonNode.Parse(r.Body!)!["seq"]!.GetValue<long>()).ToArray();
        Check(resent.Result.Status == OfficialFleetConnectedStatus.Accepted && bodies.Length == 2 && bodies[1] > bodies[0],
            "the resend carries a new, larger seq, never the timed-out one");
    }

    // rev3 deleteRetry and the real OAuth 401 path: a DELETE that gets 401 is
    // refreshed and retried exactly once with the same seq; a PUT retried after
    // a refresh is checked again before it is sent.
    internal static async Task OAuthRefreshPathsRecheckAndRetryOnce()
    {
        using var handler = new RefreshWire();
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new RefreshVault(), Options());
        handler.DeleteUnauthorizedFor = "synthetic-access";
        var deleted = await oauth.WithdrawOfficialFleetConnectedAsync(Session(), SampleSeq + 9, default);
        var deletes = handler.Connected.Where(r => r.Method == "DELETE").ToArray();
        Check(deleted.Status == 204 && deletes.Length == 2 && deletes.All(r => r.Query == "?seq=" + (SampleSeq + 9)) &&
            deletes[0].Bearer == "synthetic-access" && deletes[1].Bearer == "synthetic-rotated" && handler.Refreshes == 1,
            "DELETE 401: one refresh, one retry, same seq");
        handler.Connected.Clear();
        handler.DeleteUnauthorizedFor = "*";
        try { await oauth.WithdrawOfficialFleetConnectedAsync(Session() with { AccessToken = "synthetic-other" }, SampleSeq + 10, default); }
        catch (ScmApiAuthenticationException) { /* A refused refresh ends the attempt too. */ }
        Check(handler.Connected.Count(r => r.Method == "DELETE") is 1 or 2 &&
            handler.Connected.Where(r => r.Method == "DELETE").All(r => r.Query == "?seq=" + (SampleSeq + 10)),
            "a second 401 is not retried again; every attempt keeps the same seq");
        // PUT: 401, refresh, then the conditions closed before the retry: not sent.
        using var putHandler = new RefreshWire { PutUnauthorizedFor = "synthetic-access" };
        var putClient = new OAuthPkceClient(new ScmHttpClient(putHandler), new RefreshVault(), Options());
        var admissions = 0;
        var put = await putClient.ReportOfficialFleetConnectedAsync(Session(), Report(), default,
            _ => Interlocked.Increment(ref admissions) == 1 ? 10 : null);
        Check(put.Result.Status == OfficialFleetConnectedStatus.NotSent && admissions == 2 &&
            putHandler.Connected.Count(r => r.Method == "PUT") == 1, "the retry after the refresh is checked again and not sent");
    }

    // R2: withdrawal targets per account; one follow-up per in-flight attempt;
    // a cancellation-aware PUT double; 403 stop state kept per account.
    internal static async Task PerAccountWithdrawalAndOneFollowUp()
    {
        {
            var (reporter, transport, _, state) = Reporter();
            await reporter.EvaluateAsync();
            state.Want = new(OwnerB, 1, Report());
            await reporter.EvaluateAsync();
            await reporter.WithdrawNowAsync();
            Check(transport.Deletes.Select(d => d.Owner).SequenceEqual([OwnerA, OwnerB]) && transport.Targets.Select(t => t.Owner).SequenceEqual([OwnerA, OwnerB]),
                "each account is withdrawn as itself, A before B reports, B on its own withdrawal");
            Check(transport.Deletes[0].Seq > transport.PutSeqs[0] && transport.Deletes[1].Seq > transport.PutSeqs[1], "each DELETE follows its own account's PUT");
        }
        {
            // Two withdrawals racing one PUT on the wire: one follow-up in total. The PUT double honours cancellation.
            var (reporter, transport, _, state) = Reporter();
            var release = new TaskCompletionSource<OfficialFleetConnectedResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            transport.Hold = release.Task; transport.HoldHonorsCancellation = true;
            var evaluation = Task.Run(() => reporter.EvaluateAsync());
            await Until(() => transport.CallsNow().SequenceEqual(["PUT"]), "PUT on the wire");
            state.Want = null;
            var first = reporter.WithdrawNowAsync();
            var second = reporter.WithdrawNowAsync();
            await Task.WhenAll(first, second).WaitAsync(TimeSpan.FromSeconds(5));
            await evaluation.WaitAsync(TimeSpan.FromSeconds(5));
            Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE", "DELETE"]) && transport.Deletes[0].Seq == transport.Deletes[1].Seq &&
                transport.Deletes[0].Seq > transport.PutSeqs[0], "cancelled local wait: one DELETE and one follow-up with the same, larger seq");
        }
        {
            // 403 for A, B reports, back to A with the same choice: A stays stopped.
            var (reporter, transport, clock, state) = Reporter();
            state.Want = new(OwnerA, 1, Report(), "choice-a");
            transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Refused, 403));
            await reporter.EvaluateAsync();
            state.Want = new(OwnerB, 1, Report(), "choice-b");
            await reporter.EvaluateAsync();
            state.Want = new(OwnerA, 2, Report(), "choice-a");
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.Targets.Count(t => t.Owner == OwnerA) == 1 && transport.Targets.Count(t => t.Owner == OwnerB) == 1,
                "403 stop state survives switching accounts and back");
        }
    }

    // R2 P2: the real Bridge entries through DispatchCoreAsync, and none of them
    // sends a connected request while the capability is off.
    internal static async Task RealBridgeEntriesWithdrawOrNot()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-r54-entries-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            async Task Dispatch(AccountBridgeRuntime runtime, ScmAccountBridgeHost host, string name, object payload)
            {
                try { await runtime.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), host.Generation, payload, host.CurrentContext)); }
                catch (Exception error) when (error is not OutOfMemoryException) { /* Only the r54 hook matters here. */ }
            }
            object RoomOnly() => new { schemaVersion = 1, expectedRevision = 0L, operationId = Guid.NewGuid().ToString("N"),
                settings = new { publicationEnabled = true, fleet = new { fields = 0, administratorsCanView = false, allMembersCanView = false, visibilityGroupIds = Array.Empty<string>() },
                    room = new { fields = 1, allMembersCanView = true } } };
            {
                using var handler = new Wire();
                var host = new ScmAccountBridgeHost(OAuth(handler), new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
                    initialSession: Session());
                using var runtime = new AccountBridgeRuntime(host, privacy: new StarBridge.HostRuntime.Privacy.LocalPrivacyStore(Path.Combine(root, "on")));
                var transport = new FakeTransport();
                var state = new State { Want = new(host.CurrentContext!, host.Generation, Report()) };
                Check(runtime.ConfigureOfficialFleetConnected(new Clock(), start: false, desired: () => state.Want, transport: transport),
                    "built with a test source");
                var reporter = runtime.OfficialFleetConnectedReporter!;
                await reporter.EvaluateAsync();
                await Dispatch(runtime, host, "privacy.localSave", RoomOnly());
                await Task.Delay(200);
                Check(transport.CallsNow().SequenceEqual(["PUT"]), "a room-only local save (no officialFleet field) withdraws nothing");
                foreach (var (name, payload) in new (string, object)[] {
                    ("presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "invisible" }),
                    ("privacy.officialFleetSave", new { schemaVersion = 1, contextRef = "c", expectedRevision = 0L, operationId = Guid.NewGuid().ToString("N"), fields = 2 }),
                    ("privacy.stopPublication", new { schemaVersion = 1 }) })
                {
                    var deletes = transport.Deletes.Count;
                    await reporter.EvaluateAsync(); // Report again after the previous case.
                    var puts = transport.PutSeqs.Count;
                    await Dispatch(runtime, host, name, payload);
                    await Until(() => transport.Deletes.Count == deletes + 1, name + ": DELETE through the real dispatch");
                    Check(transport.PutSeqs.Count == puts, name + ": no PUT admitted meanwhile");
                }
                Check(handler.Requests.All(r => !r.Path.Contains("/official-fleet/connected", StringComparison.Ordinal)),
                    "the test source replaced the HTTP transport");
            }
            {
                using var handler = new Wire();
                var host = new ScmAccountBridgeHost(OAuth(handler), new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
                    initialSession: Session());
                using var runtime = new AccountBridgeRuntime(host, privacy: new StarBridge.HostRuntime.Privacy.LocalPrivacyStore(Path.Combine(root, "hk404")));
                // HK without r54: the real HTTP transport gets 404 (the Wire's default answer).
                var clock = new Clock();
                var state = new State { Want = new(host.CurrentContext!, host.Generation, Report()) };
                Check(runtime.ConfigureOfficialFleetConnected(clock, start: false, desired: () => state.Want), "built with the real transport");
                var reporter = runtime.OfficialFleetConnectedReporter!;
                await reporter.EvaluateAsync();
                Check(reporter.Unsupported, "HK answered 404");
                await Dispatch(runtime, host, "privacy.localSave", RoomOnly());
                await Dispatch(runtime, host, "presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "invisible" });
                await Dispatch(runtime, host, "privacy.officialFleetSave", new { schemaVersion = 1, contextRef = "c", expectedRevision = 0L, operationId = Guid.NewGuid().ToString("N"), fields = 2 });
                await Dispatch(runtime, host, "privacy.stopPublication", new { schemaVersion = 1 });
                await Task.Delay(200);
                for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
                var connected = handler.Requests.Where(r => r.Path.Contains("/official-fleet/connected", StringComparison.Ordinal)).ToArray();
                Check(connected.Length == 1 && connected[0].Method == "PUT",
                    "HK 404: the entries and the cadence stay quiet (no DELETE, no repeated PUT)");
            }
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
    }

    private sealed class RefreshVault : ITokenVault
    {
        public void SaveRefreshToken(string a, string b) { }
        public string? LoadRefreshToken(string a) => "synthetic-refresh";
        public string? LoadActiveAccountKey() => "fixture-scm:fixture-owner";
        public void DeleteRefreshToken(string a) { }
    }

    // Token refresh plus /me, as the existing OAuth fixtures answer them.
    private sealed class RefreshWire : HttpMessageHandler
    {
        internal readonly List<Seen> Connected = [];
        internal string? DeleteUnauthorizedFor, PutUnauthorizedFor;
        internal int Refreshes;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri!.Host == "127.0.0.1", "fixture never reaches external hosts");
            var path = request.RequestUri.AbsolutePath;
            if (path == "/open-api/oauth2/token")
            {
                Refreshes++;
                return new(HttpStatusCode.OK) { Content = System.Net.Http.Json.JsonContent.Create(new { access_token = "synthetic-rotated",
                    refresh_token = "synthetic-rotated-refresh", expires_in = 3600, token_type = "Bearer" }) };
            }
            if (path == "/app-api/starbridge/v1/me")
                return new(HttpStatusCode.OK) { Content = System.Net.Http.Json.JsonContent.Create(new { subject = "fixture-owner", displayName = "Pilot",
                    capabilities = new[] { "profile.read", "organizations.read" },
                    gameIdentity = new { status = "UNVERIFIED", handle = (string?)null, normalizedHandle = (string?)null, verified = false } }) };
            if (!path.StartsWith("/app-api/starbridge/v1/official-fleet/connected", StringComparison.Ordinal)) return new(HttpStatusCode.NotFound);
            var bearer = request.Headers.Authorization?.Parameter;
            var seen = new Seen(request.Method.Method, path, request.RequestUri.Query, bearer,
                request.Content is null ? null : await request.Content.ReadAsStringAsync(token));
            lock (Connected) Connected.Add(seen);
            if (seen.Method == "DELETE")
                return new(DeleteUnauthorizedFor is "*" || DeleteUnauthorizedFor == bearer ? HttpStatusCode.Unauthorized : HttpStatusCode.NoContent);
            if (PutUnauthorizedFor == bearer) return new(HttpStatusCode.Unauthorized);
            return Json(HttpStatusCode.OK, "{\"schemaVersion\":1,\"accepted\":true,\"leaseSeconds\":150,\"nextReportSeconds\":60}");
        }
    }
}
