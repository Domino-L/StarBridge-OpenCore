using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using Result = StarBridge.HostRuntime.Communities.CommunityClient.HangarDefaultResult;

internal static class HangarSharingDefaultsAndInventoryTests
{
    private static readonly JsonElement Open = JsonSerializer.SerializeToElement(new { schemaVersion = 1 });
    private static readonly string EmptyVersion = new('a', 64);
    private static readonly string SavedVersion = new('b', 64);
    private static readonly string Revision = new('c', 32);
    private const string Scope = "test-account";
    private const string SnapshotPath = "/api/profile/me/hangar-snapshot";
    private const string OfficialPath = "/api/official-fleets/hangar-sharing";
    private const string CommunityPath = "/api/fleets/hangar-sharing";
    private static object Target(int epoch) => new { authorityNamespace = "https://issuer.invalid",
        organizationId = 7, sid = "ASTER", membershipEpoch = $"scm-observed-membership-row-v1:{epoch}" };
    private static LocalHangarSnapshot Scan() => new(1, DateTimeOffset.UnixEpoch, "test",
        [new("local-a", "pledge-a", "Arrow", "", "", DateTimeOffset.UnixEpoch, "fixture.png"),
         new("local-b", "pledge-b", "Carrack", "", "", DateTimeOffset.UnixEpoch, null)]);

    internal static async Task DefaultsPreserveChoicesAndPublishOnce()
    {
        using var relay = new Relay();
        using var client = new CommunityClient(new Uri("https://relay.invalid"), relay);
        var scan = Scan();
        var choice = ShipKeyGate.Choice.Wait;
        LocalHangarSnapshot Local() => ShipKeyGate.Publishable(choice, scan);
        Task<Result> Community() => client.InitializeCommunityHangarAsync("fixture", Scope, () => { }, Local, default);
        async Task<Result> Official(Func<string, bool>? done = null) =>
            (await client.InitializeOfficialHangarAsync("fixture", Scope, () => { }, Local, done ?? (_ => false), default)).Result;

        Check(await Community() == Result.Retry && await Official() == Result.Retry && relay.Writes == 0,
            "a local inventory that cannot be published sends no write");
        choice = ShipKeyGate.Choice.LocalIds;
        scan = scan with { Partial = true };
        Check(await Community() == Result.Retry && await Official() == Result.Retry && relay.Writes == 0,
            "partial scan sends no write");
        scan = scan with { Partial = false };
        relay.Explicit = true;
        Check(await Community() == Result.Existing && relay.Writes == 0, "explicit community opt-out remains untouched");
        relay.Explicit = false;
        foreach (var strategy in new[] { "notShared", "operationOnly", "organizationPool" })
        {
            relay.Strategy = strategy;
            Check(await Official() == Result.Existing && relay.Writes == 0, "saved official strategy is preserved");
        }
        relay.OldEpoch = true;
        Check(await Official() == Result.Existing && relay.Writes == 0, "old epoch intent prevents a new grant");
        relay.Strategy = null;
        relay.OldEpoch = false;

        Check(await Community() == Result.Applied && relay.Writes == 1 &&
            relay.CommunityTargets.SequenceEqual(["ALPHA", "BETA"]) &&
            relay.Published.Select(ship => ship.Id).SequenceEqual(["local-a", "local-b"]),
            "community first write publishes all joined targets under local IDs on an unsupported relay");
        Check(await Official() == Result.Applied && relay.Writes == 2 &&
            relay.OfficialRefs.SequenceEqual(["local-a", "local-b"]) && relay.SnapshotGets == 0,
            "first official write selects all in-inventory refs without reading an inventory snapshot");
        Check(await Community() == Result.Existing && await Official() == Result.Existing && relay.Writes == 2,
            "another device or a future login can observe both records without replay");
        var opened = JsonSerializer.SerializeToElement(await client.ReadOfficialHangarSharingAsync(
            "fixture", Open, Scope, () => { }, Local, default));
        Check(opened.GetProperty("serverInventory").GetString() == "synced" && relay.SnapshotGets == 1,
            "the first official settings open after a default publication is synced");
        relay.Explicit = false;
        relay.CommunityTargets = [];
        relay.Strategy = null;
        relay.OfficialRefs = [];
        relay.Conflict = true;
        Check(await Community() == Result.Existing && await Official() == Result.Existing && relay.Writes == 4,
            "each 409 rereads the competing explicit opt-out instead of replaying");
        Check(relay.Strategy == "notShared" && relay.CommunityTargets.Length == 0, "conflicting opt-outs are kept");
    }

    // D98 R1 P1: a default write replaces the account's single published list, so the client reads that
    // list first and leaves another route's published ships (and their custom images) untouched.
    internal static async Task DefaultsNeverReplaceAnotherRoutesPublishedList()
    {
        using var relay = new Relay();
        using var client = new CommunityClient(new Uri("https://relay.invalid"), relay);
        var scan = Scan();
        LocalHangarSnapshot Local() => ShipKeyGate.Publishable(ShipKeyGate.Choice.LocalIds, scan);
        Result? Guard(CommunityClient.PublishedHangarBaseline baseline) => baseline switch
        {
            CommunityClient.PublishedHangarBaseline.Empty or CommunityClient.PublishedHangarBaseline.OwnPlain => null,
            CommunityClient.PublishedHangarBaseline.Unknown => Result.Retry,
            _ => Result.Existing
        };
        Task<Result> Community() => client.InitializeCommunityHangarAsync("fixture", Scope, () => { }, Local, default,
            publishedGuard: Guard);
        async Task<Result> Official() => (await client.InitializeOfficialHangarAsync("fixture", Scope, () => { }, Local,
            _ => false, default, publishedGuard: Guard)).Result;
        var plain = CommunityHangarPublication.Build(Local());
        CommunityPublishedShip[] withImage = [plain[0] with { ImageMediaId = "custom-image" }, plain[1]];

        relay.Explicit = true;
        relay.CommunityTargets = ["ALPHA"];
        relay.Published = withImage;
        Check(await Official() == Result.Existing && relay.Writes == 0 && ReferenceEquals(relay.Published, withImage),
            "community ships with a custom image and no official choice: no official default, images unchanged");
        relay.Explicit = false;
        relay.CommunityTargets = [];
        relay.Strategy = "organizationPool";
        relay.OfficialRefs = ["local-a"];
        Check(await Community() == Result.Existing && relay.Writes == 0 && ReferenceEquals(relay.Published, withImage),
            "official ships with a custom image and no community choice: no community default, images unchanged");
        relay.Strategy = null;
        relay.OfficialRefs = [];
        CommunityPublishedShip[] foreign = [plain[0], plain[1] with { Id = "other-device-ship" }];
        relay.Published = foreign;
        Check(await Community() == Result.Existing && await Official() == Result.Existing && relay.Writes == 0 &&
            ReferenceEquals(relay.Published, foreign),
            "a plain list holding another device's ship (or from the older realtime path) blocks both defaults");
        // 11-24 widened rule: community saved without images, every published ship is this computer's.
        relay.Explicit = true;
        relay.CommunityTargets = ["ALPHA"];
        relay.Published = plain;
        Check(await Official() == Result.Applied && relay.Writes == 1,
            "community saved without images and only this computer's ships: the main fleet default follows");
        relay.Strategy = null;
        relay.OfficialRefs = [];
        relay.Published = [plain[0] with { ImageMediaId = "custom-image" }, plain[1]];
        Check(await Official() == Result.Existing && relay.Writes == 1, "own ships with a custom image still block");
        relay.Published = foreign;
        Check(await Official() == Result.Existing && relay.Writes == 1, "one foreign ship still blocks");
        relay.Explicit = false;
        relay.CommunityTargets = [];
        relay.Writes = 0;
        relay.SnapshotMode = "500";
        Check(await Community() == Result.Retry && await Official() == Result.Retry && relay.Writes == 0,
            "an unreadable list writes nothing");
        relay.SnapshotMode = "unavailable";
        relay.Published = [];
        Check(await Community() == Result.Applied && relay.Writes == 1, "an account with nothing published gets the default");
        relay.SnapshotMode = "available";
        Check(await Official() == Result.Applied && relay.Writes == 2,
            "the other route follows: the list the community default wrote holds only this computer's ships");
    }

    internal static async Task OfficialInventoryUsesPublishedKeysAndCachedObservation()
    {
        using var relay = new Relay { Strategy = "organizationPool" };
        var clock = new Clock();
        using var client = new CommunityClient(new Uri("https://relay.invalid"), relay, targetClock: clock);
        var scan = Scan();
        // Plan 乙: Japan sees local IDs, so the projection is the scan itself (the same gate the saves use).
        var choice = ShipKeyGate.Choice.LocalIds;
        LocalHangarSnapshot Local() => ShipKeyGate.Publishable(choice, scan);
        relay.Published = CommunityHangarPublication.Build(Local());
        var initial = relay.Published;
        async Task<JsonElement> Read(bool refresh = false, bool ready = true) => JsonSerializer.SerializeToElement(
            await client.ReadOfficialHangarSharingAsync("fixture",
                refresh ? JsonSerializer.SerializeToElement(new { schemaVersion = 1, inventoryRefresh = true }) : Open,
                Scope, () => { }, Local, default, inventoryReady: ready));
        async Task<string?> State(bool refresh = false, bool ready = true) =>
            (await Read(refresh, ready)).GetProperty("serverInventory").GetString();

        Check(relay.SnapshotGets == 0, "construction does not start background reads");
        var draft = await Read();
        Check(draft.GetProperty("serverInventory").GetString() == "synced" && relay.SnapshotGets == 1 &&
            !draft.GetRawText().Contains(initial[0].Id), "projected local IDs compare without escaping the Host");
        Check(await State() == "synced" && relay.SnapshotGets == 1, "two opens share a 60 second read");
        var edited = JsonSerializer.SerializeToElement(new { schemaVersion = 1, inventoryEditRef = (await Read()).GetProperty("editRef").GetString() });
        var unedited = scan;
        scan = scan with { Ships = scan.Ships.Take(1).ToArray() };
        var recheck = JsonSerializer.SerializeToElement(client.RecheckOfficialInventory(edited, Scope, () => { }, Local));
        Check(recheck.GetProperty("serverInventory").GetString() == "notSynced" && relay.SnapshotGets == 1,
            "local changes compare cached remote inventory without refreshing it");
        scan = unedited;
        clock.Now += TimeSpan.FromSeconds(60);
        recheck = JsonSerializer.SerializeToElement(client.RecheckOfficialInventory(edited, Scope, () => { }, Local));
        Check(recheck.GetProperty("serverInventory").GetString() == "synced" && relay.SnapshotGets == 1,
            "an open editor can recompare the last observation after the reopen freshness window");
        Check(await State() == "synced" && relay.SnapshotGets == 2, "expired cache reads again");
        Check(await State(true) == "synced" && relay.SnapshotGets == 3, "explicit refresh bypasses cache");
        // R1 P1: refresh on an open editor re-reads only the snapshot (bypassing the cache), never the sharing read.
        var held = (await Read()).GetProperty("editRef").GetString();
        var (sharingReads, snapshotReads) = (relay.OfficialGets, relay.SnapshotGets);
        var forced = JsonSerializer.SerializeToElement(await client.RefreshOfficialInventoryAsync("fixture",
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, inventoryEditRef = held, inventoryRefresh = true }),
            Scope, () => { }, Local, default));
        Check(forced.GetProperty("serverInventory").GetString() == "synced" && relay.SnapshotGets == snapshotReads + 1 &&
            relay.OfficialGets == sharingReads && relay.Writes == 0, "editor refresh re-reads only the hangar snapshot");
        forced = JsonSerializer.SerializeToElement(await client.RefreshOfficialInventoryAsync("fixture",
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, inventoryEditRef = new string('f', 32), inventoryRefresh = true }),
            Scope, () => { }, Local, default));
        Check(forced.GetProperty("serverInventory").GetString() == "unknown" && relay.SnapshotGets == snapshotReads + 1,
            "an unknown edit never reads the snapshot");

        foreach (var rows in new CommunityPublishedShip[][] {
            [.. initial, initial[0] with { Id = "extra" }], [initial[0]],
            [initial[0] with { Id = "renamed-instance" }, initial[1]], [initial[0] with { Code = "different-model" }, initial[1]],
            [initial[0], initial[0]], [initial[0] with { Id = " " }, initial[1]],
            // A list published under other IDs (for example stable keys from a test relay) is a different ship set.
            [initial[0] with { Id = new string('a', 32) }, initial[1] with { Id = new string('b', 32) }]
        })
        {
            relay.Published = rows;
            Check(await State(true) == "notSynced", "ship set mismatch, duplicate, invalid or foreign instance ID");
        }
        relay.Published = [initial[1], initial[0] with { DisplayName = "new name", ImageMediaId = "another-image" }];
        Check(await State(true) == "synced", "ignores order, names and images");
        foreach (var state in new[] { "unavailable", "ambiguous", "needs-review" })
        {
            relay.SnapshotMode = state;
            Check(await State(true) == "notSynced", $"explicit {state} snapshot is not synced");
        }
        foreach (var failure in new[] { "401", "403", "404", "500", "malformed", "offline", "timeout" })
        {
            relay.SnapshotMode = failure;
            Check(await State(true) == "unknown", $"optional {failure} failure leaves the settings usable");
        }
        relay.SnapshotMode = "available";
        var reads = relay.SnapshotGets;
        // Plan 乙 has no ship-key wait; a caller whose inventory is not ready still never reads the snapshot.
        Check(await State(true, false) == "unknown" && relay.SnapshotGets == reads, "an inventory that is not ready never reads the snapshot");
        scan = scan with { Partial = true };
        Check(await State(true) == "unknown" && relay.SnapshotGets == reads, "incomplete local inventory never reads the snapshot");
        scan = unedited;
        relay.Published = CommunityHangarPublication.Build(scan);
        Check(await State(true) == "synced", "unsupported relay uses the same local IDs as manual save");
        relay.Published = [];
        Check(await State(true) == "notSynced", "the page observes the previously saved inventory");
        relay.Published = CommunityHangarPublication.Build(scan);
        reads = relay.SnapshotGets;
        await ScmAccountBridgeHost.RefreshOfficialInventoryAfterSaveAsync(client, new("accepted"), "fixture", Scope,
            JsonSerializer.SerializeToElement(new { strategy = "organizationPool" }), () => { }, Local, default);
        Check(await State() == "synced" && relay.SnapshotGets == reads + 1, "accepted save refreshes the cached snapshot once");
        reads = relay.SnapshotGets;
        foreach (var strategy in new string?[] { null, "notShared", "operationOnly" })
        {
            relay.Strategy = strategy;
            Check(await State(true) == "notApplicable" && relay.SnapshotGets == reads, "non-publishing intent never reads the snapshot");
        }
        Check(relay.Writes == 0, "inventory checks use only GET");
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.UnixEpoch;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Relay : HttpMessageHandler
    {
        internal bool Explicit, OldEpoch, Conflict;
        internal string? Strategy;
        internal string SnapshotMode = "available";
        internal string[] CommunityTargets = [], OfficialRefs = [];
        internal CommunityPublishedShip[] Published = [];
        internal int Writes, SnapshotGets, OfficialGets;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (request.Method == HttpMethod.Get)
                return path switch
                {
                    SnapshotPath => Snapshot(),
                    CommunityPath => CommunityChoice(),
                    OfficialPath => CountedOfficialChoice(),
                    OfficialPath + "/intents" => IntentPage(),
                    "/api/fleets/directory" => Reply(new { schemaVersion = 1, membershipModelVersion = 2,
                        view = "mine", query = "", items = new[] { "ALPHA", "BETA" }.Select(code => new {
                            code, name = code, description = "", language = "", activeTime = "", memberCount = 1,
                            relationship = "member", joinMode = "direct", actions = Array.Empty<string>() }) }),
                    _ => throw new InvalidOperationException("Unexpected test GET.")
                };
            Check(request.Method == HttpMethod.Put && (path == CommunityPath + "/publish" || path == OfficialPath + "/publish"),
                "defaults use the established publish routes");
            Writes++;
            var body = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
            Check(body.GetProperty("version").GetString() == EmptyVersion, "defaults use freshly read versions");
            var ships = body.GetProperty("ships");
            Check(ships.EnumerateArray().All(row => !row.TryGetProperty("imageMediaId", out _)), "default publication is catalog-only");
            if (path == CommunityPath + "/publish")
            {
                Explicit = true;
                CommunityTargets = Conflict ? [] : Strings(body, "selectedCodes");
                if (!Conflict)
                    Published = ships.Deserialize<CommunityPublishedShip[]>(new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
                return Conflict ? new(HttpStatusCode.Conflict) : Reply(new
                {
                    schemaVersion = 1, publishedShips = ships.GetArrayLength(), sharing = CommunityView()
                });
            }
            Strategy = Conflict ? "notShared" : body.GetProperty("strategy").GetString();
            OfficialRefs = Conflict ? [] : Strings(body, "instanceRefs");
            if (Conflict) return new(HttpStatusCode.Conflict);
            Published = ships.Deserialize<CommunityPublishedShip[]>(new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
            return OfficialChoice();
        }

        private object CommunityView() => new { schemaVersion = 1, version = Explicit ? SavedVersion : EmptyVersion,
            usesExplicitTargets = Explicit, selectedCodes = CommunityTargets };
        private HttpResponseMessage CommunityChoice() => Reply(CommunityView());
        private HttpResponseMessage CountedOfficialChoice() { OfficialGets++; return OfficialChoice(); }
        private HttpResponseMessage OfficialChoice() => Reply(new { schemaVersion = 1, target = Target(2),
            intentRevision = OldEpoch || Strategy is null ? null : Revision,
            sharing = new { state = OldEpoch || Strategy is null ? "selectionRequired" : "available",
                version = OldEpoch || Strategy is null ? EmptyVersion : SavedVersion, strategy = OldEpoch ? null : Strategy,
                instanceRefs = OldEpoch ? [] : OfficialRefs } });
        private HttpResponseMessage IntentPage() => Reply(new { schemaVersion = 1, intents = new {
            state = "available", totalCount = Strategy is null ? 0 : 1, offset = 0, limit = 20, hasMore = false,
            items = Strategy is null ? [] : new[] { new { target = Target(OldEpoch ? 1 : 2), revision = Revision,
                strategy = Strategy, selectedCount = OfficialRefs.Length, instanceRefs = Array.Empty<string>() } } } });

        private HttpResponseMessage Snapshot()
        {
            SnapshotGets++;
            if (int.TryParse(SnapshotMode, out var status)) return new((HttpStatusCode)status);
            if (SnapshotMode == "offline") throw new HttpRequestException();
            if (SnapshotMode == "timeout") throw new TaskCanceledException();
            if (SnapshotMode == "malformed") return new(HttpStatusCode.OK) { Content = new StringContent("{") };
            return Reply(new { schemaVersion = 1, state = SnapshotMode, ships = Published.Select(ship => new {
                instanceId = ship.Id, fields = new { code = ship.Code, displayName = ship.DisplayName, imageMediaId = ship.ImageMediaId }
            }) });
        }

        private static string[] Strings(JsonElement body, string name) =>
            body.GetProperty(name).EnumerateArray().Select(value => value.GetString()!).ToArray();
        private static HttpResponseMessage Reply(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
    }

    private static void Check(bool pass, string detail)
    {
        if (!pass) throw new InvalidOperationException(detail);
    }
}
