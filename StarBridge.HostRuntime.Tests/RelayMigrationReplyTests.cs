using System.Net;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Events;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

/// The agreed 410 of the services that move to 0.8.0 on the cutover day.
internal static class RelayMigrationReplyTests
{
    private const string CommunitiesBody =
        """{"status":"retired","code":"communities.retired","error":"社区组织已迁到新版本，请更新星海舰桥。"}""";
    private const string FleetBody =
        """{"status":"retired","code":"officialFleet.retired","error":"主舰队已迁到新版本，请更新星海舰桥。"}""";
    private static readonly Uri Origin = new("https://relay.example.invalid/");
    private static readonly DateTimeOffset Joined = new(2026, 9, 1, 0, 0, 0, TimeSpan.Zero);

    internal static async Task RecognizesOnlyAgreedReply()
    {
        foreach (var (path, body, feature, other) in new[] {
            ("/api/fleets/directory", CommunitiesBody, RelayFeature.Organizations, RelayFeature.OfficialFleet),
            ("/api/official-fleets/overview", FleetBody, RelayFeature.OfficialFleet, RelayFeature.Organizations) })
        {
            var policy = new RelayServicePolicy();
            using var relay = new Relay(_ => Reply(410, body));
            using var http = Client(relay, policy);
            await Moved(() => http.GetAsync(path));
            Check(policy.Migrated(feature) && !policy.Migrated(other), "each service stops for itself: " + path);
            Check(policy.Modes.Values.All(mode => mode == "normal"), "signed modes are not changed");
        }
        // A dedicated route that names the other service does not follow the agreement.
        foreach (var (path, body) in new[] { ("/api/fleets/directory", FleetBody), ("/api/official-fleets/overview", CommunitiesBody) })
        {
            var policy = new RelayServicePolicy();
            using var relay = new Relay(_ => Reply(410, body));
            using var http = Client(relay, policy);
            using var response = await http.GetAsync(path);
            Check(response.StatusCode == HttpStatusCode.Gone && policy.MigratedServices is null, "neither service stops: " + path);
        }
        foreach (var (status, body) in new (int, string?)[] {
            (410, null), (410, ""), (410, "{}"), (410, "not json"), (410, "[]"), (410, "\"communities.retired\""),
            (410, """{"status":"retired","code":"fleet.broadcasts.java_owner","error":"x"}"""),
            (410, """{"status":"retired","error":"communities.retired"}"""), (410, """{"code":410}"""),
            (410, """{"code":"communities.retired","error":"PAD"}""".Replace("PAD", new string('x', 5000))),
            (200, CommunitiesBody), (401, CommunitiesBody), (403, CommunitiesBody), (404, CommunitiesBody),
            (409, CommunitiesBody), (500, CommunitiesBody), (503, CommunitiesBody) })
        {
            var policy = new RelayServicePolicy();
            using var relay = new Relay(_ => Reply(status, body));
            using var http = Client(relay, policy);
            for (var i = 0; i < 2; i++)
            {
                using var response = await http.GetAsync("/api/fleets/directory");
                Check((int)response.StatusCode == status, "status is handed on");
                var text = await response.Content.ReadAsStringAsync();
                Check(body is null || body.Length > 4096 && text.Length > 4096 || text == body, "body stays readable");
                Check(body is null || response.Content.Headers.ContentType?.MediaType == "application/json", "content type is kept");
            }
            Check(relay.Paths.Count == 2 && policy.MigratedServices is null, $"{status} {body} is an ordinary answer");
        }
    }

    internal static Task OfflineIsNotMigration() => Ordinary(_ => throw new HttpRequestException("offline"));
    internal static Task TimeoutIsNotMigration() => Ordinary(_ => throw new TaskCanceledException("timeout"));
    internal static Task Status503IsNotMigration() => Ordinary(_ => Reply(503, "{\"error\":\"busy\"}"));
    internal static Task Plain410IsNotMigration() => Ordinary(_ => Reply(410, null));

    private static async Task Ordinary(Func<HttpRequestMessage, HttpResponseMessage> answer)
    {
        await WithCurrent(async policy =>
        {
            using var relay = new Relay(answer);
            using var client = new CommunityClient(Origin, relay);
            for (var i = 0; i < 2; i++)
            {
                try { await client.ReadAsync("bearer", new("mine", "", null, null), "account:1", default); throw new Exception("read must fail"); }
                catch (AccountBridgeHostException error) { Check(error.Code != "service.retired", "ordinary failure keeps its own code"); }
                catch (Exception error) when (error is HttpRequestException or OperationCanceledException) { }
            }
            Check(relay.Paths.Count >= 2 && policy.MigratedServices is null, "the server is still asked and no update is demanded");
        });
    }

    internal static async Task ReadsAndWritesStop()
    {
        await WithCurrent(async policy =>
        {
            // The read works, the write meets the reply; then every read stops too.
            using var relay = new Relay(request => request.Method == HttpMethod.Post ? Reply(410, CommunitiesBody) : Directory());
            using var client = new CommunityClient(Origin, relay);
            var target = (await client.ReadAsync("bearer", new("discover", "", null, null), "account:1", default)).Items.Single().TargetRef;
            var result = await client.ExecuteAsync("bearer", JsonSerializer.SerializeToElement(
                new { schemaVersion = 1, action = "join", targetRef = target }), "account:1", () => { }, default);
            Check(result.Status != "accepted" && policy.Migrated(RelayFeature.Organizations), "a write is recognized");
            var sent = relay.Paths.Count;
            for (var i = 0; i < 3; i++)
                await Moved(() => client.ReadAsync("bearer", new("mine", "", null, null), "account:1", default));
            Check(relay.Paths.Count == sent, "no further request reaches the server");
        });
        await WithCurrent(async policy =>
        {
            using var relay = new Relay(_ => Reply(410, CommunitiesBody));
            using var client = new CommunityClient(Origin, relay);
            await Moved(() => client.ReadAsync("bearer", new("mine", "", null, null), "account:1", default));
            Check(policy.Migrated(RelayFeature.Organizations), "a read is recognized");
        });
    }

    internal static async Task OtherServicesContinue()
    {
        var policy = new RelayServicePolicy();
        using var relay = new Relay(request => request.RequestUri!.AbsolutePath == "/api/fleets/directory"
            ? Reply(410, CommunitiesBody) : Reply(200, "{}"));
        using var http = Client(relay, policy);
        await Moved(() => http.GetAsync("/api/fleets/directory"));
        foreach (var path in new[] { "/api/party-rooms", "/api/party-rooms/chat", "/api/chat/features", "/api/friends",
            "/api/friends/chat/messages", "/api/auth/session", "/api/players/realtime-scoped", "/api/realtime/v1/ticket",
            "/api/privacy/events", "/api/notifications", "/api/ship-media/fixture", "/api/official-fleets/overview",
            "/api/organizations/activities", "/api/organizations/activities/notifications/read",
            "/api/fleets/broadcasts", "/api/profile/me/hangar-snapshot" })
        {
            using var response = await http.GetAsync(path);
            Check(response.IsSuccessStatusCode && relay.Paths[^1] == path, "still sent: " + path);
        }
        foreach (var path in new[] { "/api/fleets", "/api/fleets/workspace", "/api/fleets/notification-sources",
            "/api/privacy/community-scopes", "/api/privacy/community-members/read",
            "/api/organizations/activities/community-permissions" })
            await Moved(() => http.GetAsync(path));

        // A shared address names who moved in the code and stays open itself.
        policy = new RelayServicePolicy();
        using var shared = new Relay(request => request.Method == HttpMethod.Post ? Reply(410, CommunitiesBody) : Reply(200, "{}"));
        using var both = Client(shared, policy);
        await Moved(() => both.PostAsync("/api/organizations/activities/polls/vote", new StringContent("{}")));
        Check(policy.Migrated(RelayFeature.Organizations) && !policy.Migrated(RelayFeature.OfficialFleet), "code decides on a shared address");
        using var fleet = await both.GetAsync("/api/organizations/activities");
        Check(fleet.IsSuccessStatusCode, "main fleet activities stay readable");
    }

    internal static async Task ManualRetryReopens()
    {
        var policy = new RelayServicePolicy();
        var changes = 0;
        policy.MigrationChanged += () => changes++;
        Func<HttpResponseMessage> answer = () => Reply(410, CommunitiesBody);
        using var relay = new Relay(_ => answer());
        using var http = Client(relay, policy);
        await Moved(() => http.GetAsync("/api/fleets"));
        policy.AllowMigratedRetry();
        await Moved(() => http.GetAsync("/api/fleets"));
        await Moved(() => http.GetAsync("/api/fleets"));
        Check(relay.Paths.Count == 2 && changes == 1, "the agreed answer ends the retry");
        policy.AllowMigratedRetry();
        answer = () => Reply(503, null);
        using (await http.GetAsync("/api/fleets/notification-sources")) { }
        Check(relay.Paths.Count == 3 && policy.Migrated(RelayFeature.Organizations), "an outage proves nothing");
        answer = () => Reply(401, null);
        using (await http.GetAsync("/api/fleets")) { }
        // The moved service still says "no organization" here; the page must not take that for a return.
        answer = () => Reply(200, "{}");
        using (await http.GetAsync("/api/fleets/membership")) { }
        using (await http.GetAsync("/api/privacy/community-scopes")) { }
        Check(relay.Paths.Count == 6 && policy.Migrated(RelayFeature.Organizations) && changes == 1, "an empty membership is not a return");
        answer = () => Reply(200, "[]");
        using (await http.GetAsync("/api/fleets")) { }
        using (await http.GetAsync("/api/fleets/workspace")) { }
        Check(relay.Paths.Count == 8 && policy.MigratedServices is null && changes == 2, "another request's outage leaves the retry to the page, which reopens the service");

        answer = () => Reply(410, CommunitiesBody);
        await Moved(() => http.GetAsync("/api/fleets"));
        policy.ForgetMigrated();
        answer = () => Reply(200, "[]");
        using var next = await http.GetAsync("/api/fleets");
        Check(next.IsSuccessStatusCode && policy.MigratedServices is null, "another account reads for itself");
    }

    internal static async Task LateAnswersChangeNothing()
    {
        foreach (var account in new[] { false, true })
        {
            var policy = new RelayServicePolicy();
            using var relay = new HeldRelay();
            using var http = Client(relay, policy);
            async Task<Task> Sent(string path)
            {
                var task = http.GetAsync(path);
                await relay.Received.WaitAsync(TimeSpan.FromSeconds(10));
                return task;
            }
            var first = await Sent("/api/fleets");
            var late = await Sent("/api/fleets/workspace");
            var lateShared = await Sent("/api/organizations/activities");
            relay.Answer("/api/fleets", Reply(410, CommunitiesBody));
            await Moved(async () => { await first; return 0; });
            policy.AllowMigratedRetry();
            if (account)
            {
                // The former account's retry succeeds only after the new account met the reply.
                var former = await Sent("/api/fleets/directory");
                policy.ForgetMigrated();
                Check(policy.MigratedServices is null, "the new account starts open");
                relay.Answer("/api/fleets/workspace", Reply(410, CommunitiesBody));
                await Moved(async () => { await late; return 0; });
                Check(policy.MigratedServices is null, "the former account's reply does not stop the new one");
                var own = await Sent("/api/fleets");
                relay.Answer("/api/fleets", Reply(410, CommunitiesBody));
                await Moved(async () => { await own; return 0; });
                relay.Answer("/api/fleets/directory", Reply(200, "[]"));
                await former;
                Check(policy.Migrated(RelayFeature.Organizations), "the former account's success does not reopen it");
            }
            else
            {
                var retry = await Sent("/api/fleets");
                relay.Answer("/api/fleets", Reply(200, "[]"));
                await retry;
                Check(policy.MigratedServices is null, "the retry reopened the service");
                relay.Answer("/api/fleets/workspace", Reply(410, CommunitiesBody));
                await Moved(async () => { await late; return 0; });
                Check(policy.MigratedServices is null, "an answer from before the retry does not stop it again");
            }
            var before = policy.Migrated(RelayFeature.Organizations);
            relay.Answer("/api/organizations/activities", Reply(410, CommunitiesBody));
            await Moved(async () => { await lateShared; return 0; });
            Check(policy.Migrated(RelayFeature.Organizations) == before, "a late shared answer changes nothing either");
        }
    }

    // The old desktop client takes 410 on its fleet upload for a disbanded fleet, so the moved
    // service answers that one request with 405 and the same body. It neither opens nor closes the page.
    internal static async Task RefusedUploadChangesNothing()
    {
        var policy = new RelayServicePolicy();
        var changes = 0;
        policy.MigrationChanged += () => changes++;
        var answer = 410;
        using var relay = new Relay(request => Reply(request.Method == HttpMethod.Post ? 405 : answer, CommunitiesBody));
        using var http = Client(relay, policy);
        async Task Upload(int requests, bool moved, string message)
        {
            using var response = await http.PostAsync("/api/fleets", new StringContent("{}"));
            Check(response.StatusCode == HttpStatusCode.MethodNotAllowed && relay.Paths.Count == requests &&
                policy.Migrated(RelayFeature.Organizations) == moved && changes == (moved ? 1 : 0), message);
        }
        await Upload(1, false, "the refused upload does not open the page");
        await Moved(() => http.GetAsync("/api/fleets"));
        await Moved(() => http.PostAsync("/api/fleets", new StringContent("{}")));
        Check(relay.Paths.Count == 2 && changes == 1, "the page is open and the upload is not sent");
        policy.AllowMigratedRetry();
        await Upload(3, true, "the refused upload is not a return either");
        await Moved(() => http.GetAsync("/api/fleets"));
        Check(relay.Paths.Count == 4 && policy.Migrated(RelayFeature.Organizations) && changes == 1, "and leaves the retry to the page");
    }

    internal static async Task RetryRoundsAreSeparate()
    {
        // Two requests of one retry: the agreed answer ends it, the slower success does not reopen.
        var policy = new RelayServicePolicy();
        using var relay = new HeldRelay();
        using var http = Client(relay, policy);
        async Task<Task> Sent(string path)
        {
            var task = http.GetAsync(path);
            await relay.Received.WaitAsync(TimeSpan.FromSeconds(10));
            return task;
        }
        async Task Stop(Task sent, string path, string body)
        {
            relay.Answer(path, Reply(410, body));
            await Moved(async () => { await sent; return 0; });
        }
        const string fleet = "/api/official-fleets/overview";
        await Stop(await Sent("/api/fleets"), "/api/fleets", CommunitiesBody);
        await Stop(await Sent(fleet), fleet, FleetBody);
        policy.AllowMigratedRetry();
        var fast = await Sent("/api/fleets");
        var slow = await Sent("/api/fleets/workspace");
        await Stop(fast, "/api/fleets", CommunitiesBody);
        relay.Answer("/api/fleets/workspace", Reply(200, "[]"));
        await slow;
        Check(policy.Migrated(RelayFeature.Organizations), "a slower success does not reopen");

        // One service returns while the other one is still being asked: both answers count.
        policy.AllowMigratedRetry();
        var community = await Sent("/api/fleets");
        var other = await Sent(fleet);
        relay.Answer("/api/fleets", Reply(200, "[]"));
        await community;
        Check(!policy.Migrated(RelayFeature.Organizations) && policy.Migrated(RelayFeature.OfficialFleet), "each service for itself");
        await Stop(other, fleet, FleetBody);
        await Moved(() => http.GetAsync(fleet));

        // A shared address that names the service ends the retry as well.
        policy.AllowMigratedRetry();
        const string shared = "/api/organizations/activities";
        await Stop(await Sent(shared), shared, FleetBody);
        await Moved(() => http.GetAsync(fleet));
        Check(!policy.Migrated(RelayFeature.Organizations), "and only that service");
    }

    internal static async Task SignedOutReplyIsQuiet()
    {
        var policy = new RelayServicePolicy();
        using var relay = new Relay(_ => Reply(410, CommunitiesBody));
        using var http = new HttpClient(new RelayServicePolicy.Guard(relay, policy, unavailableAsNetworkError: true)) { BaseAddress = Origin };
        for (var i = 0; i < 2; i++)
        {
            try { using var response = await http.GetAsync("/api/fleets"); throw new Exception("must be unavailable"); }
            catch (HttpRequestException error) when (error.Message == "service.retired" && error.StatusCode is null) { }
        }
        Check(relay.Paths.Count == 1, "sign-in clients see an outage, never a lost sign-in, and do not repeat it");
    }

    internal static async Task FriendsAndRoomsKeepSharing()
    {
        await WithCurrent(async policy =>
        {
            JsonObject? sent = null;
            using var relay = new Relay(request =>
            {
                if (request.Method == HttpMethod.Get) return Reply(410, CommunitiesBody);
                sent = JsonNode.Parse(request.Content!.ReadAsStringAsync().GetAwaiter().GetResult())!.AsObject();
                var receipt = new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(sent) };
                receipt.Headers.Add("X-StarBridge-Realtime-Version", "3");
                return receipt;
            });
            using var writer = new PrivacyRelayWriter(Origin, relay);
            var owner = new BridgeAccountContext("test", "privacy.invalid", "fixture-owner");
            var input = new PrivacyPublicationInput(owner, 1, "Fixture_Handle", true, "LIVE", GameLogSessionSnapshot.Empty);
            var payload = PrivacyPublicationPayload.Build(input, LocalPrivacySettings.EditorDefaults with
            {
                Room = new(CommunityRealtimeScope.SupportedFields, true),
                Communities = [new("A", Joined, CommunityRealtimeScope.SupportedFields, false, true, [], null)]
            }, false);
            for (var i = 0; i < 2; i++)
            {
                sent = null;
                await writer.SendAsync("fixture", payload, default);
                Check(sent?["communities"] is JsonArray { Count: 0 } && sent["state"]!["roomMembersCanView"]!.GetValue<bool>(),
                    "rooms are published without any community");
            }
            Check(relay.Paths.Count(path => path == "/api/privacy/community-scopes") == 1, "the membership is asked once");
            policy.AllowMigratedRetry();
            await writer.SendAsync("fixture", payload, default);
            Check(relay.Paths.Count(path => path == "/api/privacy/community-scopes") == 1 && policy.Migrated(RelayFeature.Organizations),
                "publishing does not use the page's retry");
            policy.ForgetMigrated();
            await Moved(() => writer.ReadCommunityTargetsAsync("fixture", default));
            try { await writer.ReadSharingMembershipsAsync("fixture", default); throw new Exception("must fail"); }
            catch (AccountBridgeHostException error) { Check(error.Code == "service.retired", "not reported as a changed membership"); }
        });
    }

    internal static async Task ActivitySharingStillCloses()
    {
        await WithCurrent(async policy =>
        {
            SharedEventPreferences? stored = null;
            using var relay = new Relay(request =>
            {
                if (request.RequestUri!.AbsolutePath != "/api/privacy/events") return Reply(410, CommunitiesBody);
                using var body = JsonDocument.Parse(request.Content!.ReadAsStringAsync().GetAwaiter().GetResult());
                stored = body.RootElement.GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json);
                return new(HttpStatusCode.OK)
                {
                    Content = JsonContent.Create(new EventSharingRemoteSnapshot(1, body.RootElement.GetProperty("expectedRevision").GetInt64() + 1,
                        body.RootElement.GetProperty("operationId").GetString(), DateTimeOffset.UtcNow,
                        body.RootElement.GetProperty("publicationEnabled").GetBoolean(), stored), options: LocalPrivacyStore.Json)
                };
            });
            using (var http = Client(relay, policy)) await Moved(() => http.GetAsync("/api/fleets"));
            relay.Paths.Clear();
            using var writer = new PrivacyRelayWriter(Origin, relay);
            var all = new SharedEventChoice(true, SharedActivityEventTypes.All);
            foreach (var (room, enabled) in new[] { (all with { Enabled = false }, false), (all with { Enabled = false }, true), (all, true) })
            {
                var saved = await writer.SaveEventsAsync("fixture", 4, Guid.NewGuid().ToString("N"), enabled,
                    new(room, [new("A", Joined, all)]), () => { }, default);
                Check(saved.PublicationEnabled == room.Enabled && stored!.Room == room && stored.Communities.Length == 0,
                    "the room choice is saved without the moved community");
            }
            Check(relay.Paths.Count == 3, "no membership is asked for");
        });
    }

    internal static async Task FleetSharingLaneIsQuiet()
    {
        await WithCurrent(async policy =>
        {
            var owner = new BridgeAccountContext("test", "fixture.invalid", "synthetic-owner");
            var input = new PrivacyPublicationInput(owner, 1, "Fixture", true, "LIVE", GameLogSessionSnapshot.Empty, AppPresenceConfirmed: true);
            var root = System.IO.Directory.CreateTempSubdirectory("sb-moved-lane-").FullName;
            try
            {
                var store = new LocalPrivacyStore(root);
                store.Save(owner, 0, Guid.NewGuid().ToString("N"), new(true, new(0, false, false, []),
                    new(CommunityRealtimeScope.SupportedFields, true), [],
                    OfficialFleet: new(new("fixture", 1, "SYNTHETIC", "scm-observed-membership-row-v1:1"),
                        CommunityRealtimeScope.SupportedFields, "initial", Guid.NewGuid().ToString("N"))), () => true);
                var back = false;
                using var relay = new Relay(_ => back ? Reply(200, "{}") : Reply(410, FleetBody));
                using var http = Client(relay, policy);
                var clears = 0;
                int official = 0, ordinary = 0;
                var mode = PlayerPresenceVisibilityMode.Online;
                using var publisher = new PrivacyPublicationPair(store, () => input, async (_, body, token) =>
                {
                    if (!body.TryGetProperty("officialFleet", out var _)) { ordinary++; return; }
                    official++;
                    if (back && body.GetProperty("liveStatus").GetString() is not ("InGame" or "AppOnline" or "Away")) clears++;
                    using var response = await http.PostAsync("/api/official-fleets/realtime/publish", null, token);
                }, startTimer: false, visibility: () => mode);
                await publisher.ApplyAsync(owner, 1, 1, default);
                Check(publisher.Status is { State: "applied", ErrorCode: null } && publisher.OfficialStatus.State == "inactive",
                    "ordinary sharing stays applied without an error");
                var before = official;
                await publisher.TickAsync();
                Check(official == before && relay.Paths.Count == 1, "the main fleet is not published again");
                var changed = await publisher.ChangeVisibilityAsync(owner, 1,
                    _ => { mode = PlayerPresenceVisibilityMode.Invisible; return Task.CompletedTask; }, default);
                Check(changed && official == before, "going invisible succeeds without the main fleet");
                Check(store.Read(owner) is { Revision: 1, Settings.OfficialFleet: not null }, "the saved choice is untouched");
                // Something may have been published before the service moved: the withdrawal is still owed.
                back = true;
                policy.AllowMigratedRetry();
                using (await http.GetAsync("/api/official-fleets/overview")) { }
                Check(!policy.Migrated(RelayFeature.OfficialFleet), "the main fleet answers again");
                await publisher.TickAsync();
                Check(official == before + 1 && clears == 1 && publisher.OfficialStatus.State == "withdrawn",
                    "the withdrawal is sent first, once the service is back");
                await publisher.TickAsync();
                Check(official == before + 1, "and only once");

                // Hidden and online again while the service is away: nothing is owed any more.
                Task Show(PlayerPresenceVisibilityMode value) => publisher.ChangeVisibilityAsync(owner, 1,
                    _ => { mode = value; return Task.CompletedTask; }, default);
                await Show(PlayerPresenceVisibilityMode.Online);
                back = false;
                await Moved(() => http.GetAsync("/api/official-fleets/overview"));
                await Show(PlayerPresenceVisibilityMode.Invisible);
                Check(publisher.OfficialClearPending, "a withdrawal is owed while hidden");
                await Show(PlayerPresenceVisibilityMode.Online);
                Check(!publisher.OfficialClearPending, "online again, it is not");

                // The service is back first, and the user is online again before the withdrawal went out.
                await Show(PlayerPresenceVisibilityMode.Invisible);
                back = true;
                policy.AllowMigratedRetry();
                using (await http.GetAsync("/api/official-fleets/overview")) { }
                Check(publisher.OfficialClearPending && !policy.Migrated(RelayFeature.OfficialFleet), "still owed");
                await Show(PlayerPresenceVisibilityMode.Online);
                await publisher.TickAsync();
                Check(!publisher.OfficialClearPending && publisher.OfficialStatus.State == "applied", "the publication replaces it");
            }
            finally { System.IO.Directory.Delete(root, true); }
        });
    }

    internal static async Task ClientIsTold()
    {
        await WithCurrent(async policy =>
        {
            var root = System.IO.Directory.CreateTempSubdirectory("sb-moved-state-").FullName;
            try
            {
                await using (var scheduler = new AutoUpdateScheduler(root, "0.7.5.1", "windows-x64", [],
                    new Dictionary<string, string>(), new DeviceNetworkAdmission(() => false), new Relay(_ => throw new HttpRequestException()),
                    new Relay(_ => throw new HttpRequestException()), _ => new NoSource(), () => false,
                    () => throw new Exception("no process reads"), () => long.MaxValue,
                    (_, _, _) => Task.CompletedTask, diagnostic: _ => { }))
                {
                    using var dispatcher = new FlutterUpdateBridgeDispatcher(null, () => "0.7.5.1", () => 0, null, null, scheduler,
                        (generation, payload) => BridgeEnvelope.Event(FlutterUpdateBridgeDispatcher.AutoChangedEventName, generation, 0, payload));
                    var told = new TaskCompletionSource<BridgeEnvelope>(TaskCreationOptions.RunContinuationsAsynchronously);
                    dispatcher.EventReady += envelope => told.TrySetResult(envelope);
                    async Task<BridgeEnvelope> Request(string name, object payload) => (await dispatcher.DispatchAsync(
                        BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 0, payload))).Response;
                    var state = await Request(FlutterUpdateBridgeDispatcher.AutoStateRequestName, new { schemaVersion = 1 });
                    Check(!state.Payload.TryGetProperty("migratedServices", out _), "ordinary state has no extra field");
                    using var relay = new Relay(_ => Reply(410, CommunitiesBody));
                    using var http = Client(relay, policy);
                    await Moved(() => http.GetAsync("/api/fleets"));
                    var pushed = await told.Task.WaitAsync(TimeSpan.FromSeconds(10));
                    Check(pushed.Payload.GetProperty("migratedServices").EnumerateArray().Single().GetString() == "organizations", "the client is told at once");
                    await Request(FlutterUpdateBridgeDispatcher.RequestName, new { schemaVersion = 1, automatic = true });
                    await Moved(() => http.GetAsync("/api/fleets"));
                    Check(relay.Paths.Count == 1, "an automatic check is not a retry");
                    await Request(FlutterUpdateBridgeDispatcher.RequestName, new { schemaVersion = 1 });
                    await Moved(() => http.GetAsync("/api/fleets"));
                    Check(relay.Paths.Count == 2, "a check by hand allows one retry");
                }
            }
            finally { System.IO.Directory.Delete(root, true); }
        });
    }

    private static async Task WithCurrent(Func<RelayServicePolicy, Task> work)
    {
        RelayServicePolicy.Current.ForgetMigrated();
        try { await work(RelayServicePolicy.Current); }
        finally { RelayServicePolicy.Current.ForgetMigrated(); }
    }

    private static HttpClient Client(HttpMessageHandler relay, RelayServicePolicy policy) =>
        new(new RelayServicePolicy.Guard(relay, policy)) { BaseAddress = Origin };

    private static async Task Moved<T>(Func<Task<T>> send)
    {
        try { await send(); }
        catch (AccountBridgeHostException error) when (error.Code == "service.retired") { return; }
        throw new Exception("expected the moved service");
    }

    private static HttpResponseMessage Reply(int status, string? body)
    {
        var response = new HttpResponseMessage((HttpStatusCode)status);
        // Like the relay: JSON without a Content-Length.
        if (body is not null) response.Content = new ChunkedJson(body);
        return response;
    }

    private static HttpResponseMessage Directory() => Reply(200, JsonSerializer.Serialize(new
    {
        schemaVersion = 1, membershipModelVersion = 2, view = "discover", query = "", next = (string?)null,
        items = new[] { new { code = "A", name = "Organization A", description = "", language = "", activeTime = "", memberCount = 1,
            relationship = "none", joinMode = "direct", actions = new[] { "join" } } }
    }));

    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }

    private sealed class ChunkedJson : HttpContent
    {
        private readonly byte[] _bytes;
        internal ChunkedJson(string body) { _bytes = Encoding.UTF8.GetBytes(body); Headers.ContentType = new("application/json"); }
        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context) => stream.WriteAsync(_bytes).AsTask();
        protected override bool TryComputeLength(out long length) { length = 0; return false; }
    }

    private sealed class Relay(Func<HttpRequestMessage, HttpResponseMessage> answer) : HttpMessageHandler
    {
        internal List<string> Paths { get; } = [];
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Paths.Add(request.RequestUri!.AbsolutePath);
            var response = answer(request);
            response.RequestMessage = request;
            return Task.FromResult(response);
        }
    }

    private sealed class HeldRelay : HttpMessageHandler
    {
        private readonly Dictionary<string, TaskCompletionSource<HttpResponseMessage>> _held = [];
        internal SemaphoreSlim Received { get; } = new(0);
        internal void Answer(string path, HttpResponseMessage response) { _held.Remove(path, out var held); held!.SetResult(response); }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var held = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            _held.Add(request.RequestUri!.AbsolutePath, held);
            Received.Release();
            return held.Task;
        }
    }

    private sealed class NoSource : IApplicationUpdateSource
    {
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellationToken) => throw new HttpRequestException();
        public void Dispose() { }
    }
}
