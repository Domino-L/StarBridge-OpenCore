using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class HelpSupportTests
{
    internal static async Task OpenRsiCitizen()
    {
        const string capability = "helpSupport.openRsiCitizen";
        BridgeEnvelope Open(object payload, long epoch = 2) => BridgeEnvelope.Request(
            capability, Guid.NewGuid().ToString(), epoch, payload);

        var destinations = new List<Uri>();
        using var dispatcher = new HelpSupportBridgeDispatcher(null, () => 2, openRsiCitizen: destinations.Add);
        foreach (var handle in new[] { "A", "Pilot_42-alpha", new string('z', 60) })
        {
            var result = (await dispatcher.DispatchAsync(Open(new { schemaVersion = 1, handle }))).Response;
            Check(result.Status == "ok" && result.Payload.GetProperty("schemaVersion").GetInt32() == 1 &&
                result.Payload.GetProperty("opened").GetBoolean(), "citizen page launch confirmed");
            Check(destinations.Last().AbsoluteUri == "https://robertsspaceindustries.com/citizens/" + handle,
                "citizen page uses fixed RSI origin and exact handle");
        }
        foreach (var handle in new[] { "", new string('a', 61), "A/B", "A?B", "A.B", "A B", "公民", "https://example.com" })
            Check((await dispatcher.DispatchAsync(Open(new { schemaVersion = 1, handle }))).Response.Error?.Code ==
                "helpSupport.invalid", "invalid citizen handle is rejected");
        foreach (var payload in new object[] { new { schemaVersion = 1, handle = "Pilot", extra = true },
            new { schemaVersion = 1 }, new { schemaVersion = 2, handle = "Pilot" },
            new { schemaVersion = "1", handle = "Pilot" }, new { schemaVersion = 1, handle = 7 } })
            Check((await dispatcher.DispatchAsync(Open(payload))).Response.Error?.Code == "helpSupport.invalid",
                "citizen command accepts only schema 1 and a handle");
        var valid = new { schemaVersion = 1, handle = "Pilot" };
        Check((await dispatcher.DispatchAsync(Open(valid, 1))).Response.Error?.Code == "helpSupport.unavailable",
            "stale citizen command cannot launch a browser");
        using var offline = new HelpSupportBridgeDispatcher(null, () => 2,
            network: new StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission(() => false), openRsiCitizen: destinations.Add);
        Check((await offline.DispatchAsync(Open(valid))).Response.Error?.Code == "helpSupport.offline",
            "offline citizen command cannot launch a browser");
        Check(destinations.Count == 3, "only valid current online requests launched a browser");
        Check(HelpSupportBridgeDispatcher.Capabilities.Contains(capability), "citizen command is advertised");
        using var host = new StarBridge.HostRuntime.HostBridgeDispatcher("citizen-test", () => 2,
            capabilities: ["host.lifecycle", .. HelpSupportBridgeDispatcher.Capabilities],
            additionalCapabilities: () => ["personalProfile.readUnlocks"]);
        var hello = (await host.DispatchAsync(BridgeEnvelope.Request("host.hello", "citizen-hello", 2,
            new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
        var capabilities = hello.Payload.GetProperty("hostCapabilities").EnumerateArray().Select(item => item.GetString()).ToArray();
        Check(capabilities.Contains(capability) && capabilities.Contains("personalProfile.readUnlocks"),
            "hello includes the static citizen command alongside dynamic account capabilities");
    }

    internal static async Task RunAll()
    {
        var opened = 0;
        using (var links = new HelpSupportBridgeDispatcher(null, () => 2, openScm: () => opened++))
        {
            BridgeEnvelope Link(object payload, long generation = 2) => BridgeEnvelope.Request(
                "helpSupport.openScm", Guid.NewGuid().ToString(), generation, payload);
            var ok = (await links.DispatchAsync(Link(new { schemaVersion = 1 }))).Response;
            Check(ok.Status == "ok" && opened == 1, "SCM website opens without login or service origin");
            await links.DispatchAsync(Link(new { schemaVersion = 1, url = "https://untrusted.example" }));
            await links.DispatchAsync(Link(new { schemaVersion = 1 }, 1));
            Check(opened == 1, "custom URLs and stale requests cannot launch browser");
        }
        var destinations = new List<Uri>();
        using (var website = new HelpSupportBridgeDispatcher(null, () => 2, openRsiOrganization: destinations.Add))
        {
            BridgeEnvelope Link(object payload, long epoch = 2) => BridgeEnvelope.Request(
                "helpSupport.openRsiOrganization", Guid.NewGuid().ToString(), epoch, payload);
            foreach (var sid in new[] { "ASTER", "A", "0123456789" })
            {
                var result = (await website.DispatchAsync(Link(new { schemaVersion = 1, sid }))).Response;
                Check(result.Status == "ok" && result.Payload.GetProperty("opened").GetBoolean(), "RSI launcher confirmed");
                Check(destinations.Last().AbsoluteUri == "https://robertsspaceindustries.com/orgs/" + sid, "fixed official origin and path");
            }
            foreach (var sid in new[] { "", "lower", "ABCDEFGHIJK", "../ASTER", "ASTER?x=1", "ASTER#x", "ASTER/", "A%2FB", "Ａ", "A\n", "A\\B", "https://evil.example" })
                Check((await website.DispatchAsync(Link(new { schemaVersion = 1, sid }))).Response.Status == "error", "invalid SID stays local");
            await website.DispatchAsync(Link(new { schemaVersion = 1, sid = "ASTER", url = "https://evil.example" }));
            await website.DispatchAsync(Link(new { schemaVersion = 1, sid = 1 }));
            await website.DispatchAsync(Link(new { schemaVersion = 1, sid = "ASTER" }, 1));
            await website.DispatchAsync(Link(new { schemaVersion = 1, sid = "ASTER" }) with
                { AccountContext = new BridgeAccountContext("synthetic", "test", "viewer") });
            using var cancelled = new CancellationTokenSource(); cancelled.Cancel();
            await website.DispatchAsync(Link(new { schemaVersion = 1, sid = "ASTER" }), cancelled.Token);
            Check(destinations.Count == 3, "stale, malformed, account and cancelled requests do not open browser");
        }
        using (var offline = new HelpSupportBridgeDispatcher(null, () => 2,
            network: new StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission(() => false), openRsiOrganization: destinations.Add))
        {
            var result = await offline.DispatchAsync(BridgeEnvelope.Request("helpSupport.openRsiOrganization", Guid.NewGuid().ToString(), 2,
                new { schemaVersion = 1, sid = "ASTER" }));
            Check(result.Response.Status == "error" && destinations.Count == 3, "explicit offline does not launch external browser");
        }
        Check(HelpSupportBridgeDispatcher.Capabilities.Contains("helpSupport.openRsiOrganization"), "only actual callable is advertised");
        // SCM users change their avatar on the RSI profile settings page (fixed URL).
        var profilePages = new List<Uri>();
        using (var rsiProfile = new HelpSupportBridgeDispatcher(null, () => 2, openRsiOrganization: profilePages.Add))
        {
            BridgeEnvelope Open(object payload, long epoch = 2) => BridgeEnvelope.Request(
                "helpSupport.openRsiProfileSettings", Guid.NewGuid().ToString(), epoch, payload);
            var profileOpened = (await rsiProfile.DispatchAsync(Open(new { schemaVersion = 1 }))).Response;
            Check(profileOpened.Status == "ok" && profilePages.Single().AbsoluteUri == "https://robertsspaceindustries.com/en/account/settings/profile",
                "RSI profile settings opens the fixed official page");
            Check((await rsiProfile.DispatchAsync(Open(new { schemaVersion = 1, url = "https://evil.example" }))).Response.Status == "error" &&
                (await rsiProfile.DispatchAsync(Open(new { schemaVersion = 1 }, 1))).Response.Status == "error" &&
                profilePages.Count == 1, "no caller URL and no stale request opens a page");
        }
        using (var offlineProfile = new HelpSupportBridgeDispatcher(null, () => 2,
            network: new StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission(() => false), openRsiOrganization: profilePages.Add))
            Check((await offlineProfile.DispatchAsync(BridgeEnvelope.Request("helpSupport.openRsiProfileSettings", Guid.NewGuid().ToString(), 2,
                new { schemaVersion = 1 }))).Response.Status == "error" && profilePages.Count == 1, "explicit offline does not open RSI");
        Check(HelpSupportBridgeDispatcher.Capabilities.Contains("helpSupport.openRsiProfileSettings"), "RSI profile settings is advertised");
        // Our GitHub and website (user 11-16): fixed addresses, never a caller URL.
        var publicPages = new List<Uri>();
        using (var pages = new HelpSupportBridgeDispatcher(null, () => 2, openPublicPage: publicPages.Add))
        {
            BridgeEnvelope Open(string name, object payload, long epoch = 2) => BridgeEnvelope.Request(
                name, Guid.NewGuid().ToString(), epoch, payload);
            var github = (await pages.DispatchAsync(Open("helpSupport.openGitHub", new { schemaVersion = 1 }))).Response;
            var site = (await pages.DispatchAsync(Open("helpSupport.openWebsite", new { schemaVersion = 1 }))).Response;
            Check(github.Status == "ok" && site.Status == "ok" && github.Payload.GetProperty("opened").GetBoolean() &&
                site.Payload.GetProperty("opened").GetBoolean() &&
                publicPages.Select(page => page.AbsoluteUri).SequenceEqual(
                    ["https://github.com/Domino-L/StarBridge-OpenCore", "https://scstarbridge.com/"]),
                "GitHub and website open their fixed public addresses");
            foreach (var name in new[] { "helpSupport.openGitHub", "helpSupport.openWebsite" })
            {
                async Task<string?> Code(BridgeEnvelope request, CancellationToken token = default) =>
                    (await pages.DispatchAsync(request, token)).Response.Error?.Code;
                Check(await Code(Open(name, new { schemaVersion = 1, url = "https://evil.example" })) == "helpSupport.invalid",
                    "public page ignores caller URL");
                Check(await Code(Open(name, new { schemaVersion = 2 })) == "helpSupport.invalid", "public page needs schema 1");
                Check(await Code(Open(name, new { schemaVersion = 1 }) with
                    { AccountContext = new BridgeAccountContext("synthetic", "test", "viewer") }) == "helpSupport.invalid",
                    "public page refuses account context");
                Check(await Code(Open(name, new { schemaVersion = 1 }, 1)) == "helpSupport.unavailable",
                    "stale public page request stays closed");
                using var cancelled = new CancellationTokenSource(); cancelled.Cancel();
                Check(await Code(Open(name, new { schemaVersion = 1 }), cancelled.Token) == "helpSupport.unavailable",
                    "cancelled public page request stays closed");
            }
            foreach (var variant in new[] { "helpSupport.opengithub", "helpSupport.OpenWebsite", " helpSupport.openWebsite",
                "helpSupport.openWebsite ", "helpSupport.openGitHub/x" })
                Check((await pages.DispatchAsync(Open(variant, new { schemaVersion = 1 }))).Response.Status == "error",
                    "command name variants are not public pages");
            Check(publicPages.Count == 2, "rejected public page requests open nothing");
        }
        foreach (var name in new[] { "helpSupport.openGitHub", "helpSupport.openWebsite" })
        {
            using (var offlinePages = new HelpSupportBridgeDispatcher(null, () => 2,
                network: new StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission(() => false), openPublicPage: publicPages.Add))
                Check((await offlinePages.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString(), 2,
                    new { schemaVersion = 1 }))).Response.Error?.Code == "helpSupport.offline" && publicPages.Count == 2,
                    "explicit offline does not open our pages");
            var disposedPages = new HelpSupportBridgeDispatcher(null, () => 2, openPublicPage: publicPages.Add);
            disposedPages.Dispose();
            Check((await disposedPages.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString(), 2,
                new { schemaVersion = 1 }))).Response.Error?.Code == "helpSupport.unavailable" && publicPages.Count == 2,
                "disposed dispatcher does not open our pages");
        }
        Check(HelpSupportBridgeDispatcher.Capabilities.Contains("helpSupport.openGitHub") &&
            HelpSupportBridgeDispatcher.Capabilities.Contains("helpSupport.openWebsite"), "GitHub and website are advertised");
        var handler = new Transport();
        long generation = 2;
        long ticks = 0;
        var capability = new AppStatsHeartbeatRuntime.RelayCapability();
        Check(capability.Protocol is null, "relay capability starts unknown");
        using var dispatcher = new HelpSupportBridgeDispatcher(new Uri("https://support.example/"), () => generation, handler,
            appStatsCapability: capability, readFeedback: () => (new Uri("https://java.invalid/"), null)) { TickCount = () => ticks += 16000 };
        BridgeEnvelope Request(string name, object? payload = null) => BridgeEnvelope.Request(name, Guid.NewGuid().ToString(), generation, payload ?? new { schemaVersion = 1 });
        var history = (await dispatcher.DispatchAsync(Request("helpSupport.history"))).Response;
        Check(history.Status == "ok" && history.Payload.GetProperty("edition").GetString() == "starbridge", "embedded product history");
        Check(history.Payload.GetProperty("entries").GetArrayLength() > 0 && handler.Calls == 0, "history is offline");
        var releases = history.Payload.GetProperty("entries").EnumerateArray().ToArray();
        var major = releases.Single(e => e.GetProperty("version").GetString() == "0.7.0");
        Check(major.GetProperty("highlights").GetArrayLength() >= 15 &&
            major.GetProperty("summary").GetString()!.Contains("0.6.6"), "0.7 summarizes the full user-facing upgrade");
        Check(!releases.Any(e => e.GetRawText().Contains("Flutter") || e.GetRawText().Contains("WPF")),
            "release history does not split the product by implementation framework");
        var stats = (await dispatcher.DispatchAsync(Request("helpSupport.stats"))).Response;
        Check(stats.Status == "ok" && stats.Payload.GetProperty("fleetCount").GetInt64() == 3, "stats project real fleet count");
        Check(!handler.HadCredentials && handler.LastMethod == HttpMethod.Get, "stats do not publish telemetry or identity");
        var invalid = await dispatcher.DispatchAsync(Request("helpSupport.feedback", new { schemaVersion = 1, contact = "", message = " " }));
        Check(invalid.Response.Status == "error" && handler.Calls == 1, "invalid feedback stays local");
        var feedback = new { schemaVersion = 1, contact = "synthetic", message = "test only" };
        var sent = await dispatcher.DispatchAsync(Request("helpSupport.feedback", feedback));
        Check(sent.Response.Status == "ok" && handler.Calls == 2 && handler.LastMethod == HttpMethod.Post, "single send");
        using var body = JsonDocument.Parse(handler.LastBody!);
        Check(body.RootElement.EnumerateObject().Count() == 2 && !handler.HadCredentials, "no implicit account or logs");
        ticks -= 16000;
        Check((await dispatcher.DispatchAsync(Request("helpSupport.feedback", feedback))).Response.Error?.Code ==
            "helpSupport.rateLimited" && handler.Calls == 2, "burst stays local");
        handler.Fail = true;
        var failed = await dispatcher.DispatchAsync(Request("helpSupport.feedback", feedback));
        Check(failed.Response.Status == "error" && handler.Calls == 3, "uncertain send not retried");
        var stale = Request("helpSupport.stats") with { SessionGeneration = 1 };
        Check((await dispatcher.DispatchAsync(stale)).Response.Status == "error" && handler.Calls == 3, "stale request rejected");
        handler.Fail = false;
        foreach (var raw in new string?[] { null, "null", "0", "42", "-1", "\"invalid\"", "1.5" })
        {
            handler.AccountCountJson = raw;
            var result = (await dispatcher.DispatchAsync(Request("helpSupport.stats"))).Response;
            Check(result.Status == "ok" && result.Payload.GetProperty("fleetCount").GetInt64() == 3,
                "optional account count must not break existing stats");
            var expected = raw == "0" ? (long?)0 : raw == "42" ? 42 : null;
            var hasCount = result.Payload.TryGetProperty("registeredAccountCount", out var value) && value.ValueKind != JsonValueKind.Null;
            Check(expected.HasValue ? hasCount && value.GetInt64() == expected : !hasCount,
                "missing or invalid count is unknown, valid zero remains zero");
            handler.ScmUserCountJson = raw;
            result = (await dispatcher.DispatchAsync(Request("helpSupport.stats"))).Response;
            var hasUsers = result.Payload.TryGetProperty("scmUserCount", out var users) && users.ValueKind != JsonValueKind.Null;
            Check(result.Status == "ok" && (expected.HasValue ? hasUsers && users.GetInt64() == expected : !hasUsers),
                "SCM user count follows the same unknown/zero rule");
            handler.ScmUserCountJson = null;
        }
        foreach (var (accounts, users) in new (string?, string?)[] { ("5", "9"), (null, "9"), ("5", null) })
        {
            handler.AccountCountJson = accounts; handler.ScmUserCountJson = users;
            var both = (await dispatcher.DispatchAsync(Request("helpSupport.stats"))).Response.Payload;
            long? Read(string key) => both.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetInt64() : null;
            Check(Read("registeredAccountCount") == (accounts is null ? null : 5) && Read("scmUserCount") == (users is null ? null : 9),
                "account and SCM user counts are read from their own fields");
        }
        handler.AccountCountJson = null; handler.ScmUserCountJson = null;
        Check(capability.Protocol == 1, "old GET records legacy capability");
        handler.ProtocolJson = "2";
        await dispatcher.DispatchAsync(Request("helpSupport.stats"));
        Check(capability.Protocol == 2, "home stats GET upgrades shared heartbeat capability");
        handler.ProtocolJson = null;
        await dispatcher.DispatchAsync(Request("helpSupport.stats"));
        Check(capability.Protocol == 1, "old GET revokes shared modern capability");
        await FeedbackReceiptsAsync();
        await ExpiredSessionFeedbackAsync();
        await ColdStartEndpointAsync();
        Console.WriteLine("PASS help support offline history, stats, feedback validation and no implicit upload/retry");
    }
    internal static async Task LocalPublicEndpoints(StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission network, string root)
    {
        var origin = new Uri("https://support.invalid/");
        var help = new Transport();
        var stats = new Transport();
        using var support = new HelpSupportBridgeDispatcher(origin, () => 1, help, network: network,
            readFeedback: () => (new Uri("https://java.invalid/"), null));
        using var heartbeat = new AppStatsHeartbeatRuntime(origin, null, network, null, TimeProvider.System, root, stats);
        BridgeEnvelope Request(string name, object body) => BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 1, body);

        Check((await support.DispatchAsync(Request("helpSupport.stats", new { schemaVersion = 1 }))).Response.Status == "ok",
            "Confirmed signed-out device can read usage statistics");
        Check((await support.DispatchAsync(Request("helpSupport.feedback",
            new { schemaVersion = 1, contact = "", message = "synthetic public feedback" }))).Response.Status == "ok",
            "Confirmed signed-out device can send feedback");
        await heartbeat.HeartbeatAsync();
        Check(help.Calls == 2 && stats.Calls == 0 && !help.HadCredentials,
            "Signed-out public stats and feedback stay anonymous; heartbeat stays silent");
        var probe = new PublicProbeTransport();
        var health = await DiagnosticConnectionProbe.CheckAsync(origin, default, probe, network);
        Check(health.State == ApplicationSupportStates.Healthy && probe.Anonymous,
            "Confirmed signed-out device can probe anonymously");
    }

    private sealed class PublicProbeTransport : HttpMessageHandler
    {
        internal bool Anonymous;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Anonymous = request.Headers.Authorization is null && !request.Headers.Contains("Cookie");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{}") });
        }
    }

    private static async Task FeedbackReceiptsAsync()
    {
        var relay = new Uri("https://relay.invalid/");
        var java = new Uri("https://resource.invalid/");
        var handler = new Transport();
        string? scm = null;
        long ticks = 0;
        using var dispatcher = new HelpSupportBridgeDispatcher(relay, () => 1, handler,
            readFeedback: () => (java, scm)) { TickCount = () => ticks += 16000 };
        async Task<BridgeEnvelope> Send()
        {
            var before = handler.Calls;
            var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request("helpSupport.feedback",
                Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, contact = "", message = "test" }));
            Check(handler.Calls == before + 1 && handler.LastMethod == HttpMethod.Post &&
                handler.LastUri == new Uri(java, "app-api/starbridge/v1/feedback"), "one Java POST per submission");
            Check(!handler.LastUri!.AbsolutePath.Contains("public-api", StringComparison.OrdinalIgnoreCase),
                "feedback is never sent to /public-api (Hong Kong does not forward it to Java)");
            return result.Response;
        }

        Check((await Send()).Status == "ok" && !handler.HadCredentials, "anonymous submission");
        scm = "synthetic-first";
        Check((await Send()).Payload.GetProperty("sent").GetBoolean() && handler.Authorization == "Bearer " + scm,
            "current SCM bearer only");
        scm = "synthetic-next";
        java = new Uri("https://other-resource.invalid/");
        Check((await Send()).Status == "ok" && handler.Authorization == "Bearer " + scm, "fresh identity and region");
        await dispatcher.DispatchAsync(BridgeEnvelope.Request("helpSupport.stats", Guid.NewGuid().ToString("N"), 1,
            new { schemaVersion = 1 }));
        Check(handler.LastMethod == HttpMethod.Get && handler.LastUri == new Uri(relay, "api/app-stats") &&
            handler.Authorization is null, "relay stats remain anonymous");
        scm = null;
        Check((await Send()).Status == "ok" && handler.Authorization is null, "no cached identity after logout");
        const string valid = """{"sent":true}""";
        foreach (var raw in new[] { "", "<html>ok</html>", "{", "[]", "null", "{}", """{"sent":false}""",
            """{"sent":"true"}""", """{"sent":1}""", """{"code":500,"data":{"sent":true}}""",
            """{"code":500,"sent":true}""", valid.PadRight(16385) })
        {
            handler.Receipt = raw;
            Check((await Send()).Error?.Code == "helpSupport.unconfirmed", "invalid receipt stays unconfirmed");
        }
        handler.Receipt = valid.PadRight(16384);
        handler.Status = HttpStatusCode.Created;
        Check((await Send()).Status == "ok", "exact receipt limit");
        handler.Receipt = valid;
        handler.Status = HttpStatusCode.NoContent;
        Check((await Send()).Error?.Code == "helpSupport.unconfirmed", "204 never confirms");
        handler.Status = HttpStatusCode.TooManyRequests;
        Check((await Send()).Error?.Code == "helpSupport.rateLimited", "rate limit");
        scm = "synthetic-current";
        handler.Status = HttpStatusCode.Unauthorized;
        Check((await Send()).Error?.Code == "helpSupport.rejected", "no anonymous retry");
        handler.Status = HttpStatusCode.OK;
        handler.Timeout = true;
        Check((await Send()).Error?.Code == "helpSupport.unconfirmed", "timeout retains draft");

        var oldHost = new LocalAccountTestHost();
        using var account = new StarBridge.HostRuntime.AccountBridgeRuntime(oldHost);
        var anonymous = new Transport();
        using var fallback = new HelpSupportBridgeDispatcher(relay, () => 1, anonymous,
            readFeedback: () => (account.SupportResourceBaseUri ?? java, account.SupportFeedbackBearer));
        var submitted = await fallback.DispatchAsync(BridgeEnvelope.Request("helpSupport.feedback",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, contact = "", message = "test" }));
        Check(account.HasSignedInAccount && submitted.Response.Status == "ok" && !anonymous.HadCredentials &&
            anonymous.LastUri == new Uri(java, "app-api/starbridge/v1/feedback") && oldHost.NetworkCalls == 0,
            "a signed-in relay owner never supplies credentials to the public Java fallback");
        Check(!anonymous.LastUri!.AbsolutePath.Contains("public-api", StringComparison.OrdinalIgnoreCase),
            "the fallback feedback route is /app-api, not /public-api");

        var relayOnly = new Transport();
        using var legacy = new HelpSupportBridgeDispatcher(relay, () => 1, relayOnly);
        var missing = await legacy.DispatchAsync(BridgeEnvelope.Request("helpSupport.feedback",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, contact = "", message = "test" }));
        Check(missing.Response.Status == "error" && relayOnly.Calls == 0, "no fallback to Japan");
        Console.WriteLine("PASS Java feedback routing, identity, strict receipts, timeout and no retries");
    }

    private sealed class FeedbackClock(DateTimeOffset now) : TimeProvider
    {
        internal DateTimeOffset Now = now;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private static async Task ExpiredSessionFeedbackAsync()
    {
        var session = HangarStableKeyTests.Session() with { ExpiresAt = DateTimeOffset.UnixEpoch.AddDays(1) };
        var clock = new FeedbackClock(session.ExpiresAt.AddTicks(-1));
        using var auth = new Transport();
        var oauth = new OAuthPkceClient(new ScmHttpClient(auth), new HangarStableKeyTests.NoVault(),
            HangarStableKeyTests.Options()) { SessionClock = clock };
        using var account = new StarBridge.HostRuntime.AccountBridgeRuntime(new ScmAccountBridgeHost(
            oauth, new ScmProfileCacheStore(), "test", () => null, session, 1));
        Check(account.HasSignedInAccount && account.SupportFeedbackBearer is not null, "active session before expiry");

        clock.Now = session.ExpiresAt;
        var feedback = new Transport();
        using var dispatcher = new HelpSupportBridgeDispatcher(null, () => 1, feedback,
            readFeedback: () => (account.SupportResourceBaseUri, account.SupportFeedbackBearer));
        var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request("helpSupport.feedback",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, contact = "test", message = "feedback" }));
        Check(account.HasSignedInAccount && result.Response.Status == "ok" && feedback.Calls == 1 &&
            feedback.LastMethod == HttpMethod.Post && feedback.Authorization is null && auth.Calls == 0,
            "expired signed-in session submits once anonymously without refresh");
    }

    private static async Task ColdStartEndpointAsync()
    {
        var online = false;
        Uri? origin = null;
        long generation = 2;
        var network = new StarBridge.HostRuntime.Lifecycle.DeviceNetworkAdmission(() => online);
        var support = new Transport();
        var stats = new Transport();
        using var dispatcher = new HelpSupportBridgeDispatcher(null, () => generation, support,
            network: network, readOrigin: () => origin, readFeedback: () => (new Uri("https://java.invalid/"), null));
        var root = Path.Combine(Path.GetTempPath(), "starbridge-support-endpoint", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            using var heartbeat = new AppStatsHeartbeatRuntime(null, null, network,
                "0.7.4", TimeProvider.System, root, stats, readOrigin: () => origin,
                usageScope: () => online ? generation : null);
            async Task<BridgeEnvelope> Send(string name, object payload) =>
                (await dispatcher.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), generation, payload))).Response;
            var query = new { schemaVersion = 1 };
            var feedback = new { schemaVersion = 1, contact = "", message = "synthetic feedback" };
            Check((await Send("helpSupport.stats", query)).Error?.Code == "helpSupport.offline", "cold start remains isolated");
            await heartbeat.HeartbeatAsync();
            Check(support.Calls == 0 && stats.Calls == 0, "cold start issues no HTTP work");

            origin = new Uri("https://help-after-login.invalid/");
            online = true;
            generation++;
            Check((await Send("helpSupport.stats", query)).Status == "ok", "stats use the installed origin");
            Check((await Send("helpSupport.feedback", feedback)).Status == "ok", "feedback uses the installed origin");
            await heartbeat.HeartbeatAsync();
            Check(support.Calls == 2 && stats.Calls == 1 &&
                support.LastUri?.Host == "java.invalid" && stats.LastUri == new Uri(origin, "api/app-stats/v2/heartbeat") &&
                !support.HadCredentials && !stats.HadCredentials, "feedback stays on Java while heartbeat uses the live relay");

            online = false;
            generation++;
            Check((await Send("helpSupport.feedback", feedback)).Error?.Code == "helpSupport.offline", "logout stops feedback");
            await heartbeat.HeartbeatAsync();
            Check(support.Calls == 2 && stats.Calls == 1, "retained origin cannot grant network admission");
            Console.WriteLine("PASS help support and heartbeat acquire the relay origin after cold start");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static void Check(bool value, string label) { if (!value) throw new Exception(label); }
    private sealed class Transport : HttpMessageHandler
    {
        internal int Calls;
        internal bool Fail, HadCredentials, Timeout;
        internal string? Authorization;
        internal HttpStatusCode Status = HttpStatusCode.OK;
        internal string Receipt = """{"sent":true}""";
        internal HttpMethod? LastMethod;
        internal Uri? LastUri;
        internal string? LastBody;
        internal string? AccountCountJson;
        internal string? ScmUserCountJson;
        internal string? ProtocolJson;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++; LastMethod = request.Method; LastUri = request.RequestUri;
            Authorization = request.Headers.Authorization?.ToString();
            if (Timeout) throw new TaskCanceledException();
            HadCredentials |= request.Headers.Authorization != null || request.Headers.Contains("X-StarBridge-Key");
            if (request.Content != null) LastBody = await request.Content.ReadAsStringAsync(token);
            if (Fail) throw new HttpRequestException("synthetic transport loss");
            return new(Status) { Content = new StringContent(request.Method == HttpMethod.Get
                ? "{\"downloadCount\":5,\"onlineUserCount\":2,\"fleetCount\":3,\"overlayUsageSeconds\":3600,\"updatedAt\":\"2026-09-15T12:00:00Z\"" +
                    (AccountCountJson is null ? "" : ",\"registeredAccountCount\":" + AccountCountJson) + (ScmUserCountJson is null ? "" : ",\"scmUserCount\":" + ScmUserCountJson) + (ProtocolJson is null ? "" : ",\"heartbeatProtocol\":" + ProtocolJson) + "}" : Receipt) };
        }
    }
}
