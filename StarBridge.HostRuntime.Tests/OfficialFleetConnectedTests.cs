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

// r54 connected members (contracts/official-fleet/connected-members-v1.json).
// Main fleet activity cards from the HK list are not wired yet (TODO 75 is not
// in this base), so the card cases of the brief are not covered here.
internal static partial class OfficialFleetConnectedTests
{
    private static readonly BridgeAccountContext OwnerA = new("integration", "fixture-scm", "owner-a");
    private static readonly BridgeAccountContext OwnerB = new("integration", "fixture-scm", "owner-b");
    private const string Epoch30 = "scm-observed-membership-row-v1:30";
    private const long SampleSeq = 1764000000000000;
    private const string Epoch31 = "scm-observed-membership-row-v1:31";
    private const PlayerSharedStateFields AllLive = PlayerSharedStateFields.Presence | PlayerSharedStateFields.Server |
        PlayerSharedStateFields.Ship | PlayerSharedStateFields.Location;

    private static JsonNode Contract()
    {
        const string sample = "contracts/official-fleet/connected-members-v1.json";
        return JsonNode.Parse(RestrictedSamples.ReadFile(Path.Combine(HostTestSource.Root, sample), sample))!;
    }

    private static GameLogSessionSnapshot Game(string server = "us-east-1", string location = "Area18", string state = "confirmed") =>
        new(new("connected", "US", server), new(state, location), new("confirmed", "carrack", "Carrack"));

    private static OfficialFleetConnectedReport Report(PlayerSharedStateFields fields = AllLive, bool playing = true, int? rank = null) =>
        OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30, fields, rank, playing, false, Game(), true);

    // 1. The request body has exactly the shape of report.sampleRequest and the
    //    presence value is never "invisible" (nor "offline").
    internal static async Task RequestMatchesContractAndNeverSendsInvisible()
    {
        var contract = Contract();
        Check(contract["routes"]!["report"]!.GetValue<string>() == "PUT /app-api/starbridge/v1/official-fleet/connected/self",
            "contract copy names the report route");
        var sample = contract["report"]!["sampleRequest"]!;
        var built = OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30,
            PlayerSharedStateFields.Presence | PlayerSharedStateFields.Server | PlayerSharedStateFields.Ship, 3, true, false,
            new(new("connected", "US", "us-east-1"), new("unknown"), new("confirmed", "carrack", "Carrack")), true).ToWire(SampleSeq);
        Check(JsonNode.DeepEquals(built, sample), "built report equals report.sampleRequest: " + built.ToJsonString());
        Check(built.Select(p => p.Key).SequenceEqual(sample.AsObject().Select(p => p.Key)),
            "keys in the sampleRequest order (membershipEpoch, then seq, right after sourceRef)");
        Check(sample["seq"]!.GetValue<long>() == SampleSeq, "contract rev3 sample carries seq");
        Check(sample["membershipEpoch"]!.GetValue<string>() == Epoch30, "contract rev2 sample carries the membership epoch");
        foreach (var playing in new[] { false, true })
        foreach (var away in new[] { false, true })
        foreach (var fields in new[] { PlayerSharedStateFields.Presence, AllLive, PlayerSharedStateFields.Presence | PlayerSharedStateFields.Ship })
        {
            var wire = OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30, fields, null, playing, away, Game(), true).ToWire(1);
            var keys = wire.Select(p => p.Key).OrderBy(k => k, StringComparer.Ordinal).ToArray();
            Check(keys.SequenceEqual(sample.AsObject().Select(p => p.Key).OrderBy(k => k, StringComparer.Ordinal)), "every report has the sample keys only");
            var presence = wire["presence"]!.GetValue<string>();
            Check(presence is "online" or "inGame" or "away", "presence is a contract value");
            Check(!wire.ToJsonString().Contains("invisible", StringComparison.OrdinalIgnoreCase) && presence != "offline", "client never sends invisible or offline");
            Check(presence == (playing ? "inGame" : away ? "away" : "online"), "presence maps game/away/online");
        }
        // Real transport: the bytes on the wire are the sample shape.
        using var wireHandler = new Wire();
        var oauth = OAuth(wireHandler);
        var session = Session();
        wireHandler.Reply = _ => Json(HttpStatusCode.OK, contract["report"]!["sampleResponse"]!.ToJsonString());
        var put = await oauth.ReportOfficialFleetConnectedAsync(session, OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30,
            PlayerSharedStateFields.Presence | PlayerSharedStateFields.Server | PlayerSharedStateFields.Ship, 3, true, false,
            new(new("connected", "US", "us-east-1"), new("unknown"), new("confirmed", "carrack", "Carrack")), true), default, _ => SampleSeq);
        var request = wireHandler.Requests.Single();
        Check(request.Method == "PUT" && request.Path == "/app-api/starbridge/v1/official-fleet/connected/self" &&
            request.Bearer == "synthetic-access", "PUT goes to the report route with the user bearer");
        Check(JsonNode.DeepEquals(JsonNode.Parse(request.Body!), sample) &&
            JsonNode.Parse(request.Body!)!.AsObject().Select(p => p.Key).SequenceEqual(sample.AsObject().Select(p => p.Key)),
            "PUT body equals report.sampleRequest, in its key order");
        Check(put.Result is { Status: OfficialFleetConnectedStatus.Accepted, NextReportSeconds: 60 }, "sampleResponse is accepted with its cadence");
        // List and activity samples parse; an "invisible" row is a protocol error, never a status.
        var list = OfficialFleetConnectedList.Parse(JsonDocumentOf(contract["list"]!["sampleResponse"]!), "officialFleet:7");
        Check(list.Version == 42 && list.Members.Count == 2 && list.Members[0] is { MemberId: 1001, Presence: "inGame", Ship: "Carrack" } &&
            list.Members[1] is { MemberId: 1002, Presence: "away", Server: null }, "list sample parses with omitted fields as absent");
        Check(OfficialFleetConnectedList.ParseActivity(JsonDocumentOf(contract["activity"]!["sampleResponse"]!), "officialFleet:7") == 43,
            "activity sample carries only the version");
        var invisible = contract["list"]!["sampleResponse"]!.ToJsonString().Replace("\"away\"", "\"invisible\"");
        Refuses(() => OfficialFleetConnectedList.Parse(JsonDocumentOf(JsonNode.Parse(invisible)!), "officialFleet:7"), "invisible row rejected");
        Refuses(() => OfficialFleetConnectedList.Parse(JsonDocumentOf(contract["list"]!["sampleResponse"]!), "officialFleet:8"), "other fleet rejected");
    }

    // 2. Invisible, sharing off, no consent, sign-out, account switch and a
    //    generation change withdraw at once, and no PUT follows.
    internal static async Task WithdrawsAtOnceAndNeverReportsAfter()
    {
        foreach (var name in new[] { "invisible", "sharing off", "no consent", "sign-out" })
        {
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT"]), name + ": sharing starts with one PUT");
            state.Want = null; // The runtime answers null for each of these conditions.
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), name + ": DELETE at once");
            for (var i = 0; i < 5; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), name + ": no PUT and no repeated DELETE afterwards");
        }
        {
            // Account switch: the old entry is withdrawn before anything else is sent.
            var (reporter, transport, _, state) = Reporter();
            await reporter.EvaluateAsync();
            state.Want = new(OwnerB, 1, Report());
            await reporter.WithdrawNowAsync(); // AccountChanged
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), "account switch: DELETE immediately");
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE", "PUT"]) && transport.Targets[^1].Owner == OwnerB,
                "account switch: only the new account's own report follows the DELETE");
        }
        {
            // Generation change detected by evaluation alone also withdraws first.
            var (reporter, transport, _, state) = Reporter();
            await reporter.EvaluateAsync();
            state.Want = new(OwnerA, 2, Report());
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE", "PUT"]) && transport.Targets[^1].Generation == 2,
                "generation change: DELETE before the new generation reports");
        }
        {
            // Exit paths (sign-out, shutdown) hold the session withdrawn even if
            // the local conditions still look positive.
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            await reporter.WithdrawNowAsync(hold: true);
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), "held exit: no PUT for the same session");
            state.Want = new(OwnerA, 2, Report());
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE", "PUT"]), "held exit ends with a new session");
        }
        {
            // Conditions that close while a PUT is in flight withdraw right after it.
            var (reporter, transport, _, state) = Reporter();
            transport.OnReport = () => state.Want = null;
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), "closed during PUT: DELETE right after it");
        }
        {
            // A failed DELETE is not retried (the lease removes the entry).
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            transport.WithdrawFails = true; state.Want = null;
            await reporter.EvaluateAsync();
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(30); await reporter.EvaluateAsync(); }
            Check(transport.Calls.SequenceEqual(["PUT", "DELETE"]), "failed DELETE is not repeated");
        }
    }

    // 3. No switch (contract "availability"): always built and advertised.
    internal static async Task CapabilityIsAlwaysOn()
    {
        // No switch: every account business runtime with a privacy store gets the
        // reporter, the watcher and the capability, without any configuration value.
        var root = Path.Combine(Path.GetTempPath(), "sb-r54-on-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            using var handler = new Wire();
            var host = new ScmAccountBridgeHost(OAuth(handler), new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
                initialSession: Session());
            using var runtime = new AccountBridgeRuntime(host, privacy: new StarBridge.HostRuntime.Privacy.LocalPrivacyStore(root));
            var clock = new Clock();
            Check(runtime.ConfigureOfficialFleetConnected(clock, start: false) && runtime.OfficialFleetConnectedReporter is not null &&
                runtime.OfficialFleetConnectedWatcher is not null, "always built, no configuration value");
            Check(!runtime.ConfigureOfficialFleetConnected(clock, start: false), "built once");
            Check(runtime.AdditionalHostCapabilities.Contains(OfficialFleetConnectedContract.Capability), "capability always advertised");
            // Without consent and visibility nothing is reported, and without a consumer nothing is polled.
            for (var i = 0; i < 4; i++)
            {
                await runtime.OfficialFleetConnectedReporter!.EvaluateAsync(); await runtime.OfficialFleetConnectedWatcher!.PollOnceAsync();
                clock.Now += TimeSpan.FromSeconds(61);
            }
            Check(runtime.DesiredOfficialFleetConnected() is null &&
                handler.Requests.Count(r => r.Path.Contains("/official-fleet/connected", StringComparison.Ordinal)) == 0,
                "always on still reports only when the sharing conditions hold");
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
        // Without a privacy store there is no consent to mirror: nothing is built.
        using var bareHandler = new Wire();
        var bareHost = new ScmAccountBridgeHost(OAuth(bareHandler), new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
            initialSession: Session());
        using var bare = new AccountBridgeRuntime(bareHost);
        Check(!bare.ConfigureOfficialFleetConnected(start: false) && bare.OfficialFleetConnectedReporter is null &&
            !bare.AdditionalHostCapabilities.Contains(OfficialFleetConnectedContract.Capability), "no privacy store: nothing built");
    }

    // 4. Only the ticked fields are sent; maximumRankValue is copied as saved.
    internal static Task SendsOnlyTickedFieldsAndRank()
    {
        static string[] Fields(OfficialFleetConnectedReport report) => report.Fields.ToArray();
        var presenceOnly = Report(PlayerSharedStateFields.Presence);
        Check(Fields(presenceOnly).SequenceEqual(["presence"]) && presenceOnly is { Server: null, Ship: null, Location: null, Presence: "inGame" },
            "presence only: no server, ship or location even while playing");
        var ship = Report(PlayerSharedStateFields.Presence | PlayerSharedStateFields.Ship);
        Check(Fields(ship).SequenceEqual(["presence", "ship"]) && ship is { Ship: "Carrack", Server: null, Location: null }, "ship only");
        var locationNoServer = Report(PlayerSharedStateFields.Presence | PlayerSharedStateFields.Location);
        Check(Fields(locationNoServer).SequenceEqual(["presence"]) && locationNoServer.Location is null, "location needs server (contract)");
        var all = Report();
        Check(Fields(all).SequenceEqual(["presence", "server", "ship", "location"]) &&
            all is { Server: "us-east-1", Ship: "Carrack", Location: "Area18" }, "all ticked fields while playing");
        var wire = all.ToWire();
        Check(wire["server"]!.GetValue<string>() == "us-east-1", "server travels as listed");
        var lowConfidence = OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30, AllLive, null, true, false, Game(state: "likely"), true);
        Check(lowConfidence.Location is null && lowConfidence.Fields.Contains("location"), "hidden low-confidence location stays null");
        var notPlaying = Report(AllLive, playing: false);
        Check(notPlaying is { Presence: "online", Server: null, Ship: null, Location: null }, "no game facts outside the game");
        var longShard = OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30, AllLive, null, true, false, Game(server: new string('a', 65)), true);
        Check(longShard.Server is null && longShard.Location is null, "server over 64 characters is null; location follows it");
        foreach (var rank in new int?[] { null, 1, 2, 3, 4 })
        {
            var node = Report(rank: rank).ToWire()["maximumRankValue"];
            Check(rank is null ? node is null : node!.GetValue<int>() == rank, "maximumRankValue copied as saved: " + rank);
        }
        Refuses(() => OfficialFleetConnectedReport.Create("officialFleet:7", Epoch30, PlayerSharedStateFields.Ship, null, true, false, Game(), true),
            "a choice without presence never becomes a report");
        Refuses(() => OfficialFleetConnectedReport.Create("officialFleet:0", Epoch30, AllLive, null, true, false, Game(), true), "bad source");
        return Task.CompletedTask;
    }

    // 5. 404 stops for the session; 429 and 503 wait for Retry-After; 400/403 stop until the report changes.
    internal static async Task StopsOn404AndBacksOffOnRetryAfter()
    {
        {
            var (reporter, transport, clock, state) = Reporter();
            transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Unsupported, 404));
            await reporter.EvaluateAsync();
            for (var i = 0; i < 5; i++) { clock.Now += TimeSpan.FromMinutes(2); await reporter.EvaluateAsync(); }
            Check(transport.Calls.SequenceEqual(["PUT"]) && reporter.Unsupported, "404: not supported, no further request this session");
            state.Want = new(OwnerA, 2, Report());
            await reporter.EvaluateAsync();
            Check(transport.Calls.SequenceEqual(["PUT", "PUT"]), "a new session asks again once");
        }
        foreach (var (status, retry, expected) in new (int, TimeSpan?, TimeSpan)[] {
            (429, TimeSpan.FromSeconds(30), TimeSpan.FromSeconds(30)), (503, TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5)),
            (503, null, TimeSpan.FromSeconds(5)) })
        {
            var (reporter, transport, clock, _) = Reporter();
            transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.RetryLater, status, retry));
            var start = clock.Now;
            await reporter.EvaluateAsync();
            clock.Now = start + expected - TimeSpan.FromSeconds(1);
            await reporter.EvaluateAsync();
            Check(transport.Calls.Count(c => c == "PUT") == 1, status + ": no PUT before Retry-After");
            clock.Now = start + expected;
            await reporter.EvaluateAsync();
            Check(transport.Calls.Count(c => c == "PUT") == 2, status + ": PUT again once Retry-After passed");
        }
        foreach (var status in new[] { 400, 403 })
        {
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            clock.Now += TimeSpan.FromSeconds(61);
            transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Refused, status));
            await reporter.EvaluateAsync();
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.Calls.SequenceEqual(["PUT", "PUT", "DELETE"]), status + ": stop and withdraw, no retry while unchanged");
            Check(transport.Diagnostics.Any(d => d == "code=report-refused status=" + status) &&
                transport.Diagnostics.All(d => !d.Contains("owner", StringComparison.Ordinal) && !d.Contains("officialFleet", StringComparison.Ordinal)),
                status + ": one diagnostic without identity");
            // 400 retries on any change of the report; 403 only after a newly saved choice.
            state.Want = new(OwnerA, 1, Report(PlayerSharedStateFields.Presence), status == 403 ? "resaved" : null);
            await reporter.EvaluateAsync();
            Check(transport.Calls.Count(c => c == "PUT") == 3, status + ": retried after the conditions changed");
        }
        // Cadence and coalescing: unchanged reports every nextReportSeconds, changes at most every 10 s.
        {
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            clock.Now += TimeSpan.FromSeconds(30); await reporter.EvaluateAsync();
            Check(transport.Calls.Count == 1, "unchanged report waits for the cadence");
            clock.Now += TimeSpan.FromSeconds(30); await reporter.EvaluateAsync();
            Check(transport.Calls.Count == 2, "unchanged report repeats after 60 s");
            state.Want = new(OwnerA, 1, Report(PlayerSharedStateFields.Presence));
            clock.Now += TimeSpan.FromSeconds(3); await reporter.EvaluateAsync();
            Check(transport.Calls.Count == 2, "a change within 10 s of the last PUT is coalesced (HK limit 6/min)");
            clock.Now += TimeSpan.FromSeconds(7); await reporter.EvaluateAsync();
            Check(transport.Calls.Count == 3 && transport.Sent[^1].Fields.SequenceEqual(["presence"]), "the visible change is sent");
        }
        // Real transport classification and Retry-After parsing.
        using var handler = new Wire();
        var oauth = OAuth(handler);
        foreach (var (code, header, status) in new (HttpStatusCode, int?, OfficialFleetConnectedStatus)[] {
            (HttpStatusCode.NotFound, null, OfficialFleetConnectedStatus.Unsupported),
            ((HttpStatusCode)429, 30, OfficialFleetConnectedStatus.RetryLater),
            (HttpStatusCode.ServiceUnavailable, 5, OfficialFleetConnectedStatus.RetryLater),
            (HttpStatusCode.BadRequest, null, OfficialFleetConnectedStatus.Refused),
            (HttpStatusCode.Forbidden, null, OfficialFleetConnectedStatus.Refused) })
        {
            handler.Reply = _ => {
                var response = Json(code, "{\"code\":\"X\"}");
                if (header is { } seconds) response.Headers.RetryAfter = new(TimeSpan.FromSeconds(seconds));
                return response;
            };
            var result = (await oauth.ReportOfficialFleetConnectedAsync(Session(), Report(), default)).Result;
            Check(result.Status == status && result.HttpStatus == (int)code &&
                (header is null || result.RetryAfter == TimeSpan.FromSeconds(header.Value)), "HTTP " + (int)code + " classified");
        }
        handler.Reply = _ => new(HttpStatusCode.NoContent);
        var before = handler.Requests.Count;
        Check(await oauth.WithdrawOfficialFleetConnectedAsync("synthetic-old", SampleSeq + 7, default) == 204, "DELETE answers 204");
        var delete = handler.Requests[before];
        Check(delete.Method == "DELETE" && delete.Path == "/app-api/starbridge/v1/official-fleet/connected/self" &&
            delete.Query == "?seq=" + (SampleSeq + 7) && delete.Body is null or "" && delete.Bearer == "synthetic-old" &&
            handler.Requests.Count == before + 1, "DELETE carries ?seq=, no body, the given bearer and never refreshes");
    }

    // 6. Long poll: same version reads no list, a new version reads it once, a
    //    disconnect reconnects with exponential backoff (cap 60 s), 404 stops.
    internal static async Task LongPollReadsListOnlyWhenVersionMoves()
    {
        var clock = new Clock();
        var transport = new FakeTransport();
        var published = new List<OfficialFleetConnectedSnapshot?>();
        string? source = "officialFleet:7";
        using var watcher = new OfficialFleetConnectedWatcher(() => true, () => new(OwnerA, 1), _ => source, transport,
            published.Add, clock, start: false);
        using var consumer = watcher.Subscribe(_ => { });
        var version = 42L;
        transport.List = () => new(OfficialFleetConnectedStatus.Accepted, 200, Version: version,
            List: new("officialFleet:7", version, [new(1001, "inGame", null, null, null)]));
        transport.Activity = _ => new(OfficialFleetConnectedStatus.Accepted, 200, Version: version);
        await watcher.PollOnceAsync();
        Check(transport.Calls.SequenceEqual(["LIST"]) && published[^1] is { Version: 42 } first && first.Members.Single().MemberId == 1001,
            "first poll reads the list once and publishes it as the complete source");
        await watcher.PollOnceAsync(); await watcher.PollOnceAsync();
        Check(transport.Calls.SequenceEqual(["LIST", "ACTIVITY after=42 wait=25", "ACTIVITY after=42 wait=25"]),
            "same version: no list read; waits ask for 25 s after the known version");
        version = 43;
        await watcher.PollOnceAsync();
        Check(transport.Calls.Count(c => c == "LIST") == 2 && published[^1] is { Version: 43 }, "new version: list read exactly once");
        transport.Activity = _ => throw new HttpRequestException("synthetic disconnect");
        var waits = new List<TimeSpan>();
        for (var i = 0; i < 8; i++)
        {
            await watcher.PollOnceAsync();
            waits.Add(watcher.CurrentBackoff);
            clock.Now += watcher.CurrentBackoff;
        }
        Check(waits.Select(w => (int)w.TotalSeconds).SequenceEqual([1, 2, 4, 8, 16, 32, 60, 60]), "exponential reconnect backoff capped at 60 s: " +
            string.Join(",", waits.Select(w => (int)w.TotalSeconds)));
        transport.Activity = _ => new(OfficialFleetConnectedStatus.Accepted, 200, Version: 43);
        var calls = transport.Calls.Count;
        await watcher.PollOnceAsync();
        Check(transport.Calls.Count == calls + 1 && transport.Calls[^1] == "ACTIVITY after=43 wait=25", "reconnect resumes after the last version");
        transport.Activity = _ => new(OfficialFleetConnectedStatus.Unsupported, 404);
        await watcher.PollOnceAsync();
        calls = transport.Calls.Count;
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(1); await watcher.PollOnceAsync(); }
        Check(watcher.Unsupported && published[^1] is null && transport.Calls.Count == calls, "404: stop and fall back to the existing path");
        // Unknown fleet: nothing is requested.
        var idle = new FakeTransport();
        using var unknown = new OfficialFleetConnectedWatcher(() => true, () => new(OwnerA, 1), _ => null, idle, _ => { }, clock, start: false);
        using var unknownConsumer = unknown.Subscribe(_ => { });
        await unknown.PollOnceAsync();
        Check(idle.Calls.Count == 0, "no long poll while the user's main fleet is unknown");
        // Real transport routes.
        var listResponse = Contract()["list"]!["sampleResponse"]!.ToJsonString();
        using var handler = new Wire();
        var oauth = OAuth(handler);
        handler.Reply = request => request.Path.EndsWith("/activity", StringComparison.Ordinal)
            ? Json(HttpStatusCode.OK, "{\"schemaVersion\":1,\"sourceRef\":\"officialFleet:7\",\"version\":43}")
            : Json(HttpStatusCode.OK, listResponse);
        var activity = (await oauth.WaitOfficialFleetConnectedActivityAsync(Session(), "officialFleet:7", 42, 25, default)).Result;
        var list = (await oauth.ReadOfficialFleetConnectedListAsync(Session(), "officialFleet:7", default)).Result;
        Check(activity.Version == 43 && list.List!.Members.Count == 2, "real activity and list replies parse");
        Check(handler.Requests[0] is { Method: "GET", Path: "/app-api/starbridge/v1/official-fleet/connected/activity" } a &&
            Uri.UnescapeDataString(a.Query) == "?sourceRef=officialFleet:7&after=42&waitSeconds=25" &&
            handler.Requests[1] is { Method: "GET", Path: "/app-api/starbridge/v1/official-fleet/connected" } l &&
            Uri.UnescapeDataString(l.Query) == "?sourceRef=officialFleet:7",
            "activity and list use the contract routes and parameters");
    }

    // 7. Capability on and main fleet known, but no consumer: zero activity/list
    //    requests on the connected routes. A consumer starts the long poll and
    //    removing it stops the poll again.
    internal static async Task LongPollRunsOnlyWithConsumers()
    {
        // Read before entering the watcher, which handles transport errors internally.
        var listResponse = Contract()["list"]!["sampleResponse"]!.ToJsonString();
        using var handler = new Wire();
        var oauth = OAuth(handler);
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
            initialSession: Session());
        handler.Reply = request => request.Path.EndsWith("/activity", StringComparison.Ordinal)
            ? Json(HttpStatusCode.OK, "{\"schemaVersion\":1,\"sourceRef\":\"officialFleet:7\",\"version\":42}")
            : Json(HttpStatusCode.OK, listResponse);
        var clock = new Clock();
        var published = new List<OfficialFleetConnectedSnapshot?>();
        using var watcher = new OfficialFleetConnectedWatcher(() => true,
            () => new(host.CurrentContext!, host.Generation), _ => "officialFleet:7", host, published.Add, clock, start: false);
        int Connected() => handler.Requests.Count(r => r.Path.StartsWith("/app-api/starbridge/v1/official-fleet/connected", StringComparison.Ordinal));
        for (var i = 0; i < 4; i++) { await watcher.PollOnceAsync(); clock.Now += TimeSpan.FromSeconds(30); }
        Check(!watcher.HasConsumers && Connected() == 0 && published.Count == 0, "no consumer: zero activity/list requests");
        var seen = new List<OfficialFleetConnectedSnapshot?>();
        var subscription = watcher.Subscribe(seen.Add);
        await watcher.PollOnceAsync();
        await watcher.PollOnceAsync();
        var methods = handler.Requests.Where(r => r.Path.StartsWith("/app-api/starbridge/v1/official-fleet/connected", StringComparison.Ordinal))
            .Select(r => r.Path).ToArray();
        Check(methods.SequenceEqual(["/app-api/starbridge/v1/official-fleet/connected", "/app-api/starbridge/v1/official-fleet/connected/activity"]),
            "a consumer starts the long poll: list once, then activity");
        Check(seen.Count == 1 && seen[0] is { Version: 42 } && watcher.Snapshot is not null, "the consumer receives the complete list");
        subscription.Dispose();
        var after = Connected();
        for (var i = 0; i < 4; i++) { await watcher.PollOnceAsync(); clock.Now += TimeSpan.FromSeconds(30); }
        Check(!watcher.HasConsumers && Connected() == after && watcher.Snapshot is null && published[^1] is null,
            "removing the last consumer stops the long poll and drops the snapshot");
        subscription.Dispose();
        Check(!watcher.HasConsumers, "a second dispose is harmless");
    }

    // rev2: membershipEpoch comes from the saved choice; without a valid one
    // nothing is reported (and an entry is withdrawn).
    internal static async Task MembershipEpochGatesReporting()
    {
        static OfficialFleetRealtimeChoice Choice(string? epoch, string operation = "0123456789abcdef0123456789abcdef") =>
            new(new("scm", 7, "BRIDGE", epoch!), AllLive, "initial", operation, 3);
        var valid = AccountBridgeRuntime.ReportForChoice(Choice(Epoch30), true, false, Game(), true);
        Check(valid is { SourceRef: "officialFleet:7", MembershipEpoch: Epoch30 } && valid.ToWire()["membershipEpoch"]!.GetValue<string>() == Epoch30,
            "the saved choice's epoch travels as the exact string");
        foreach (var bad in new string?[] { null, "", "scm-observed-membership-row-v1:0", "scm-observed-membership-row-v1:030",
            "scm-observed-membership-row-v1:12345678901234567890", "scm-observed-membership-row-v2:30", "30", " scm-observed-membership-row-v1:30" })
        {
            Check(AccountBridgeRuntime.ReportForChoice(Choice(bad), true, false, Game(), true) is null, "invalid epoch never reports: " + bad);
            Refuses(() => OfficialFleetConnectedReport.Create("officialFleet:7", bad, AllLive, null, true, false, Game(), true), "Create refuses: " + bad);
        }
        // A choice whose epoch turns invalid (or is missing) withdraws and stays withdrawn.
        var (reporter, transport, clock, state) = Reporter();
        await reporter.EvaluateAsync();
        state.Want = null; // DesiredOfficialFleetConnected answers null via ReportForChoice.
        await reporter.RevalidateAsync();
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "missing or invalid epoch: withdrawn, no PUT");
    }

    // rev2: 403 OFFICIAL_FLEET_CHOICE_STALE stops reporting until the choice is
    // saved again; the new choice reports with its new epoch.
    internal static async Task StaleChoiceWaitsForResave()
    {
        var (reporter, transport, clock, state) = Reporter();
        state.Want = new(OwnerA, 1, Report(), "choice-30");
        await reporter.EvaluateAsync();
        clock.Now += TimeSpan.FromSeconds(61);
        transport.Reports.Enqueue(new(OfficialFleetConnectedStatus.Refused, 403));
        await reporter.EvaluateAsync();
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "DELETE"]), "403: withdrawn and stopped");
        // Visible changes, invisible/visible again and time passing do not retry the same choice.
        state.Want = new(OwnerA, 1, Report(PlayerSharedStateFields.Presence | PlayerSharedStateFields.Ship), "choice-30");
        clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync();
        state.Want = null; await reporter.EvaluateAsync();
        state.Want = new(OwnerA, 1, Report(), "choice-30");
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromMinutes(5); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "DELETE"]), "no PUT until the choice is saved again");
        // The user confirms again: a new choice for the current membership.
        state.Want = new(OwnerA, 1, OfficialFleetConnectedReport.Create("officialFleet:7", Epoch31, AllLive, null, true, false, Game(), true), "choice-31");
        await reporter.EvaluateAsync();
        Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "DELETE", "PUT"]) && transport.Sent[^1].MembershipEpoch == Epoch31 &&
            transport.Sent[^1].ToWire()["membershipEpoch"]!.GetValue<string>() == Epoch31, "re-saved choice reports with the new epoch");
        // The real transport classifies the stale code as a refusal.
        using var handler = new Wire();
        var oauth = OAuth(handler);
        handler.Reply = _ => Json(HttpStatusCode.Forbidden, "{\"code\":\"OFFICIAL_FLEET_CHOICE_STALE\"}");
        var stale = (await oauth.ReportOfficialFleetConnectedAsync(Session(), Report(), default)).Result;
        Check(stale is { Status: OfficialFleetConnectedStatus.Refused, HttpStatus: 403 }, "OFFICIAL_FLEET_CHOICE_STALE is a 403 refusal");
    }

    // Host transport: a report stores its bearer and the withdrawal uses it once.
    internal static async Task HostWithdrawalUsesTheReportBearer()
    {
        using var handler = new Wire();
        var oauth = OAuth(handler);
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.GetTempPath()), "integration", () => null,
            initialSession: Session());
        IOfficialFleetConnectedTransport transport = host;
        handler.Reply = request => request.Method == "PUT"
            ? Json(HttpStatusCode.OK, "{\"schemaVersion\":1,\"accepted\":true,\"leaseSeconds\":150,\"nextReportSeconds\":60}")
            : new HttpResponseMessage(HttpStatusCode.NoContent);
        var owner = host.CurrentContext!;
        await transport.WithdrawAsync(owner, 5, default);
        await transport.WithdrawAsync(OwnerB, 5, default);
        Check(handler.Requests.Count == 0, "no report yet: a withdrawal sends nothing, for any account");
        var refused = await transport.ReportAsync(new(owner, host.Generation), Report(), () => null, default);
        Check(refused.Status == OfficialFleetConnectedStatus.NotSent && handler.Requests.Count == 0, "pre-send check null: nothing sent");
        var result = await transport.ReportAsync(new(owner, host.Generation), Report(), () => 100, default);
        Check(result.Status == OfficialFleetConnectedStatus.Accepted, "host report accepted");
        await transport.WithdrawAsync(OwnerB, 101, default);
        Check(handler.Requests.Count == 1, "another account's withdrawal never uses this account's target");
        await transport.WithdrawAsync(owner, 101, default);
        await transport.WithdrawAsync(owner, 101, default); // The reporter's one follow-up after a PUT on the wire.
        var connected = handler.Requests.Where(r => r.Path.StartsWith("/app-api/starbridge/v1/official-fleet/connected", StringComparison.Ordinal)).ToArray();
        Check(connected.Select(r => r.Method).SequenceEqual(["PUT", "DELETE", "DELETE"]) && connected.All(r => r.Bearer == "synthetic-access") &&
            JsonNode.Parse(connected[0].Body!)!["seq"]!.GetValue<long>() == 100 && connected.Skip(1).All(r => r.Query == "?seq=101"),
            "the PUT carries its seq; both DELETEs use the reporting bearer and the same seq");
    }

    // R1 P1-1: saving settings that close sharing (and a switch to invisible)
    // withdraws at once: no evaluation, no clock advance, not behind a PUT.
    internal static async Task ClosingSharingWithdrawsAtOnce()
    {
        {
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            var suspension = reporter.Suspend(); // privacy.officialFleetSave / stopPublication / presence.set invisible
            await Until(() => transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "DELETE without waiting for the 5 s recheck");
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "no PUT admitted while the save is in progress");
            state.Want = null; // The save closed sharing.
            suspension.Dispose();
            await reporter.RevalidateAsync();
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "no PUT afterwards and no repeated DELETE");
        }
        {
            // A narrowing save (fewer fields, stricter rank) under open conditions: PUT at once, no DELETE,
            // past the 10 s spacing (the PUT replaces the whole entry; viewers never see a false offline).
            var (reporter, transport, _, state) = Reporter();
            await reporter.EvaluateAsync();
            state.Want = new(OwnerA, 1, Report(PlayerSharedStateFields.Presence, rank: 2));
            await reporter.RevalidateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT"]), "narrowed choice: no DELETE");
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT", "PUT"]) && transport.Sent[^1].Fields.SequenceEqual(["presence"]) &&
                transport.Sent[^1].MaximumRankValue == 2, "narrowed choice sent at once as a full replacement");
            // Another main fleet: the old entry is withdrawn first.
            state.Want = new(OwnerA, 1, OfficialFleetConnectedReport.Create("officialFleet:8", Epoch30, AllLive, null, true, false, Game(), true));
            await reporter.RevalidateAsync();
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT", "PUT", "DELETE", "PUT"]) && transport.Sent[^1].SourceRef == "officialFleet:8",
                "fleet change: DELETE before the new fleet's PUT");
        }
        // Entry detection on the actual request payloads.
        BridgeEnvelope Request(string name, object payload) => BridgeEnvelope.Request(name, "fixture", 1, payload, OwnerA);
        Check(AccountBridgeRuntime.ReducesVisibility(Request("presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "invisible" })) &&
            AccountBridgeRuntime.ReducesVisibility(Request("presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "offline" })) &&
            !AccountBridgeRuntime.ReducesVisibility(Request("presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "online" })) &&
            !AccountBridgeRuntime.ReducesVisibility(Request("presence.set", new { schemaVersion = 1, expectedRevision = "r", mode = "inGame" })),
            "invisible/offline switches suspend at once; online/inGame re-sample afterwards");
        object Settings(bool enabled, object? official) => new { schemaVersion = 1, settings = new { publicationEnabled = enabled, officialFleet = official } };
        // privacy.localSave never carries the main fleet choice (LocalPrivacyDispatcher rejects it and keeps the saved
        // one), so only an explicit publicationEnabled=false closes; a missing or null officialFleet is "unchanged".
        Check(AccountBridgeRuntime.ClosesLocalSharing(Request("privacy.localSave", Settings(false, null))) &&
            !AccountBridgeRuntime.ClosesLocalSharing(Request("privacy.localSave", Settings(true, null))) &&
            !AccountBridgeRuntime.ClosesLocalSharing(Request("privacy.localSave", new { schemaVersion = 1, settings = new { publicationEnabled = true } })),
            "a local save that turns publication off suspends at once; one that keeps it on re-samples afterwards");
        Check(AccountBridgeRuntime.ClosesOfficialFleetChoice(Request("privacy.officialFleetSave", new { schemaVersion = 1, fields = 0 })) &&
            AccountBridgeRuntime.ClosesOfficialFleetChoice(Request("privacy.officialFleetSave", new { schemaVersion = 1, fields = 2 })) &&
            !AccountBridgeRuntime.ClosesOfficialFleetChoice(Request("privacy.officialFleetSave", new { schemaVersion = 1, fields = 3, maximumRankValue = 2 })),
            "a main fleet save without presence suspends at once; a field/rank change with presence only re-samples");
    }

    // R1 P1-3: a DELETE is not held behind a PUT on the wire, and one more DELETE
    // follows when that PUT ends (HK may commit it after the first DELETE).
    internal static async Task PutOnTheWireGetsOneFollowUpDelete()
    {
        var (reporter, transport, clock, state) = Reporter();
        var release = new TaskCompletionSource<OfficialFleetConnectedResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        transport.Hold = release.Task;
        var evaluation = Task.Run(() => reporter.EvaluateAsync());
        await Until(() => transport.CallsNow().SequenceEqual(["PUT"]), "PUT is on the wire");
        state.Want = null;
        var withdrawal = reporter.WithdrawNowAsync(); // e.g. AccountChanged or observed invisible
        await Until(() => transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "DELETE sent while the PUT is still in flight");
        await Task.Delay(100);
        Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "follow-up waits for that PUT to end");
        release.SetResult(new(OfficialFleetConnectedStatus.Accepted, 200));
        await withdrawal.WaitAsync(TimeSpan.FromSeconds(5));
        await evaluation.WaitAsync(TimeSpan.FromSeconds(5));
        Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE", "DELETE"]), "exactly one follow-up DELETE after the PUT ended");
        transport.Hold = null;
        for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
        Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE", "DELETE"]), "no further DELETE or PUT");
    }

    // R1 P1-3: the conditions are sampled again right before each actual send,
    // including the send after an OAuth refresh / 401 retry.
    internal static async Task PreSendCheckRefusesClosedConditions()
    {
        {
            var (reporter, transport, clock, state) = Reporter();
            transport.BeforeSend = () => state.Want = null; // Closed while the token was being refreshed.
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().Length == 0, "closed before the send: nothing sent");
            transport.BeforeSend = null;
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.CallsNow().Length == 0, "nothing was sent, so nothing to withdraw");
        }
        {
            var (reporter, transport, _, state) = Reporter();
            transport.BeforeSend = () => state.Want = new(OwnerB, 1, Report()); // Account switched meanwhile.
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().Length == 0, "another account before the send: the old intent is not sent");
            transport.BeforeSend = null;
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT"]) && transport.Targets[^1].Owner == OwnerB, "only the new account's own report");
        }
        {
            // First send answered 401, conditions closed during the refresh: the retry is not sent.
            var (reporter, transport, _, state) = Reporter();
            transport.RetryAfterUnauthorized = () => state.Want = null;
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT(401)"]), "retry after refresh re-checked and not sent");
            await reporter.EvaluateAsync();
            Check(transport.CallsNow().SequenceEqual(["PUT(401)", "DELETE"]), "the first send went out, so it is withdrawn");
        }
        // Real OAuth transport: a false pre-send check sends nothing.
        using var handler = new Wire();
        var oauth = OAuth(handler);
        var skipped = await oauth.ReportOfficialFleetConnectedAsync(Session(), Report(), default, _ => null);
        Check(skipped.Result.Status == OfficialFleetConnectedStatus.NotSent && handler.Requests.Count == 0, "OAuth transport honours the pre-send check");
    }

    // R1 P1-2: exit closes r54 first and waits for the withdrawal on every branch,
    // also when an earlier lane throws or is cancelled.
    internal static async Task ExitWithdrawsEvenWhenEarlierWaitsFail()
    {
        foreach (var failure in new Exception[] { new InvalidOperationException("synthetic lane failure"), new OperationCanceledException() })
        {
            var (reporter, transport, clock, state) = Reporter();
            await reporter.EvaluateAsync();
            var gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            transport.WithdrawGate = gate.Task;
            _ = Task.Run(async () => { await Task.Delay(150); gate.SetResult(); });
            var thrown = false;
            try
            {
                await AccountBridgeRuntime.WithOfficialFleetConnectedExitAsync<bool>(reporter.WithdrawNowAsync(hold: true), async () =>
                {
                    Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "r54 DELETE starts before any other lane is awaited");
                    await Task.Yield();
                    throw failure;
                });
            }
            catch (Exception error) when (failure is OperationCanceledException ? error is OperationCanceledException : error.GetType() == failure.GetType())
            { thrown = true; }
            Check(thrown, "the lane failure still surfaces");
            Check(transport.WithdrawCompleted == 1, failure.GetType().Name + ": the exit waited for the withdrawal to finish");
            transport.WithdrawGate = null;
            for (var i = 0; i < 3; i++) { clock.Now += TimeSpan.FromSeconds(61); await reporter.EvaluateAsync(); }
            Check(transport.CallsNow().SequenceEqual(["PUT", "DELETE"]), "held after exit: no PUT for this session");
        }
    }

    private static async Task Until(Func<bool> condition, string message)
    {
        for (var i = 0; i < 200 && !condition(); i++) await Task.Delay(10);
        Check(condition(), message);
    }

    private static (OfficialFleetConnectedReporter Reporter, FakeTransport Transport, Clock Clock, State State) Reporter()
    {
        var clock = new Clock();
        var transport = new FakeTransport();
        var state = new State { Want = new(OwnerA, 1, Report()) };
        var reporter = new OfficialFleetConnectedReporter(() => true, () => state.Want, transport, clock, start: false)
        { Diagnostic = transport.Diagnostics.Add };
        return (reporter, transport, clock, state);
    }

    private sealed class State { internal OfficialFleetConnectedIntent? Want; }

    private sealed class FakeTransport : IOfficialFleetConnectedTransport
    {
        internal readonly List<string> Calls = [];
        internal readonly List<string> Diagnostics = [];
        internal readonly List<OfficialFleetConnectedReport> Sent = [];
        internal readonly List<OfficialFleetConnectedTarget> Targets = [];
        internal readonly Queue<OfficialFleetConnectedResult> Reports = new();
        internal Func<long, OfficialFleetConnectedResult>? Activity;
        internal Func<OfficialFleetConnectedResult>? List;
        internal Action? OnReport;
        internal Action? BeforeSend;
        internal Action? RetryAfterUnauthorized;
        internal Task<OfficialFleetConnectedResult>? Hold;
        internal bool HoldHonorsCancellation;
        internal Exception? FailAfterSend;
        internal readonly List<long> PutSeqs = [];
        internal readonly List<(BridgeAccountContext Owner, long Seq)> Deletes = [];
        internal Task? WithdrawGate;
        internal int WithdrawCompleted;
        internal bool WithdrawFails;
        internal string[] CallsNow() { lock (Calls) return [.. Calls]; }
        private void Add(string call) { lock (Calls) Calls.Add(call); }
        public async Task<OfficialFleetConnectedResult> ReportAsync(OfficialFleetConnectedTarget target, OfficialFleetConnectedReport report,
            Func<long?> admit, CancellationToken token)
        {
            BeforeSend?.Invoke();
            var seq = admit();
            if (seq is null) return new(OfficialFleetConnectedStatus.NotSent);
            if (RetryAfterUnauthorized is { } refresh)
            {
                // Same order as the OAuth path: send, 401, refresh, check again (new seq), send.
                Add("PUT(401)"); lock (Calls) PutSeqs.Add(seq.Value); refresh();
                seq = admit();
                if (seq is null) return new(OfficialFleetConnectedStatus.NotSent);
            }
            Add("PUT"); lock (Calls) PutSeqs.Add(seq.Value); Sent.Add(report); Targets.Add(target); OnReport?.Invoke();
            if (FailAfterSend is { } failure) { FailAfterSend = null; throw failure; } // e.g. the 30 s PUT timeout
            if (Hold is { } hold) return HoldHonorsCancellation
                ? await hold.WaitAsync(token).ConfigureAwait(false)   // Like HttpClient: cancellation ends the local wait.
                : await hold.ConfigureAwait(false);                   // On the wire; ends only when released.
            return Reports.Count > 0 ? Reports.Dequeue() : new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, 200);
        }
        public async Task WithdrawAsync(BridgeAccountContext owner, long seq, CancellationToken token)
        {
            Add("DELETE"); lock (Calls) Deletes.Add((owner, seq));
            if (WithdrawGate is { } gate) await gate.ConfigureAwait(false);
            if (WithdrawFails) throw new HttpRequestException("synthetic");
            Interlocked.Increment(ref WithdrawCompleted);
        }
        public Task<OfficialFleetConnectedResult> WaitActivityAsync(OfficialFleetConnectedTarget target, string sourceRef, long after,
            int waitSeconds, CancellationToken token, Action<string> reopening)
        {
            Calls.Add($"ACTIVITY after={after} wait={waitSeconds}");
            return Task.FromResult(Activity!(after));
        }
        public Task<OfficialFleetConnectedResult> ReadListAsync(OfficialFleetConnectedTarget target, string sourceRef, CancellationToken token)
        {
            Calls.Add("LIST");
            return Task.FromResult(List!());
        }
    }

    private sealed record Seen(string Method, string Path, string Query, string? Bearer, string? Body);

    private sealed class Wire : HttpMessageHandler
    {
        internal readonly List<Seen> Requests = [];
        internal Func<Seen, HttpResponseMessage> Reply = _ => new(HttpStatusCode.NotFound);
        internal Func<Seen, CancellationToken, Task<HttpResponseMessage>>? ReplyAsync;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri!.Host == "127.0.0.1", "fixture never reaches external hosts");
            var body = request.Content is null ? null : await request.Content.ReadAsStringAsync(token);
            var seen = new Seen(request.Method.Method, request.RequestUri.AbsolutePath, request.RequestUri.Query,
                request.Headers.Authorization?.Parameter, body);
            lock (Requests) Requests.Add(seen);
            return seen.Path.StartsWith("/app-api/starbridge/v1/official-fleet/connected", StringComparison.Ordinal)
                ? ReplyAsync is { } reply ? await reply(seen, token) : Reply(seen) : new HttpResponseMessage(HttpStatusCode.NotFound);
        }
    }

    private static OAuthPkceClient OAuth(HttpMessageHandler handler) => new(new ScmHttpClient(handler), new Vault(), Options());

    private static ScmOAuthOptions Options() => new("fixture-scm", new("http://127.0.0.1:3000/"), new("http://127.0.0.1:18080/"),
        new("http://127.0.0.1:18082/"), "starbridge-desktop", "starbridge-api", "profile.read organizations.read", "/oauth/callback");

    private static ScmOAuthSession Session() => new("fixture-scm", "fixture-owner", "Pilot", "synthetic-access",
        DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "organizations.read"]);

    private static HttpResponseMessage Json(HttpStatusCode status, string body) =>
        new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };

    private static System.Text.Json.JsonElement JsonDocumentOf(JsonNode node) =>
        System.Text.Json.JsonDocument.Parse(node.ToJsonString()).RootElement.Clone();

    private static void Refuses(Action action, string message)
    {
        try { action(); }
        catch (Exception error) when (error is ArgumentException or InvalidDataException or InvalidOperationException or
            KeyNotFoundException or System.Text.Json.JsonException) { return; }
        throw new Exception(message);
    }

    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-11-24T08:00:00Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Vault : ITokenVault
    {
        public void SaveRefreshToken(string a, string b) => throw new Exception("Unexpected credential write");
        public string? LoadRefreshToken(string a) => null;
        public string? LoadActiveAccountKey() => null;
        public void DeleteRefreshToken(string a) => throw new Exception("Unexpected credential deletion");
    }
}
