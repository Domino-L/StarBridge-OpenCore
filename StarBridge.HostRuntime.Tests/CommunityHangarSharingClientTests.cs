using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.Core.ShipMedia;

internal static class CommunityHangarSharingClientTests
{
    internal static Task Verify() => VerifyCore(false);
    internal static Task VerifyMembershipChanged() => VerifyCore(true);

    private static async Task VerifyCore(bool verifyMembershipOnly)
    {
        var scanTime = DateTimeOffset.UtcNow.AddDays(-1);
        var scan = new LocalHangarSnapshot(1, scanTime, "local-operation", [new("ship-one", "private-pledge", "Arrow", "private-liner", "private-purchase", scanTime, "C:/private/image.png")]);
        var publicationJson = JsonSerializer.Serialize(CommunityHangarPublication.Build(scan));
        Check(!publicationJson.Contains("private") && !publicationJson.Contains("local-operation"), "publication omits local account, purchase and custom image metadata");
        Check(CommunityHangarPublication.Build(scan with { Ships = [] }).Length == 0, "confirmed complete empty scan may clear published inventory");
        foreach (var incomplete in new[] { scan with { Revision = 0 }, scan with { SavedAt = null }, scan with { Partial = true } }) {
            try { CommunityHangarPublication.Build(incomplete); throw new InvalidOperationException("incomplete scan accepted"); }
            catch (LocalHangarStoreException) { }
        }
        var version = new string('a', 64);
        string[] selected = ["A"];
        var mode = "ok";
        var writes = 0;
        var gets = 0;
        JsonElement outgoing = default;
        CommunityClient? client = null;
        using var handler = new Handler(async request =>
        {
            Check(request.Headers.Authorization?.Parameter == "fixture-bearer", "only current bearer is forwarded");
            if (request.RequestUri!.AbsolutePath == "/api/fleets/directory")
            {
                Check(request.Method == HttpMethod.Get && request.RequestUri.Query.Contains("view=mine"), "only joined directory is read");
                if (mode == "invalidate") client!.InvalidateHangarEdits();
                var second = request.RequestUri.Query.Contains("after=");
                return Reply(new { schemaVersion = 1, membershipModelVersion = 2, view = "mine", query = "",
                    next = second ? null : "page-two", items = new[] { new { code = second ? "B" : "A",
                    name = second ? "Org B" : "Org A", description = "", language = "", activeTime = "", memberCount = 1,
                    relationship = "member", joinMode = "direct", actions = Array.Empty<string>() } } });
            }
            var publish = request.RequestUri.PathAndQuery == "/api/fleets/hangar-sharing/publish";
            Check(publish || request.RequestUri.PathAndQuery == "/api/fleets/hangar-sharing", "no legacy full-player publication");
            if (request.Method == HttpMethod.Get)
            {
                gets++;
                if (mode == "unsupported") return new(HttpStatusCode.NotFound);
                if (mode == "read-offline") throw new HttpRequestException("fixture private transport details");
                if (mode == "malformed") return Reply(new { schemaVersion = 1, version, selectedCodes = selected });
                if (mode == "changed-read") version = Guid.NewGuid().ToString("N") + new string('a', 32);
                return Reply(new { schemaVersion = 1, version, usesExplicitTargets = true, selectedCodes = selected });
            }
            Check(request.Method == HttpMethod.Put, "writes use exact PUT contract");
            writes++;
            outgoing = await request.Content!.ReadFromJsonAsync<JsonElement>();
            Check(outgoing.EnumerateObject().Count() == (publish ? 4 : 3), "no account IDs or realtime fields in write");
            if (mode == "conflict") return new(HttpStatusCode.Conflict);
            // An older relay refuses a publication whose image is no longer this owner's public image.
            if (mode == "refuse-images" && publish && outgoing.GetProperty("ships").EnumerateArray().Any(ship => ship.TryGetProperty("imageMediaId", out _)))
                return new(HttpStatusCode.Forbidden);
            if (mode == "drop") throw new HttpRequestException("lost fixture reply");
            if (mode == "redirect") return new(HttpStatusCode.Redirect);
            if (mode == "oversized") return new(HttpStatusCode.OK) { Content = new StringContent(new string(' ', 20000)) };
            selected = outgoing.GetProperty("selectedCodes").EnumerateArray().Select(x => x.GetString()!).ToArray();
            if (mode != "same-version") version = Guid.NewGuid().ToString("N") + new string('a', 32);
            if (publish) return Reply(new { schemaVersion = 1, publishedShips = mode == "wrong-count" ? 99 : outgoing.GetProperty("ships").GetArrayLength(),
                sharing = new { schemaVersion = 1, version, usesExplicitTargets = true, selectedCodes = selected } });
            return Reply(new { schemaVersion = 1, version, usesExplicitTargets = true,
                selectedCodes = mode == "wrong-targets" ? new[] { "C" } : selected });
        });
        using (client = new CommunityClient(new Uri("https://sharing.invalid"), handler))
        {
            var read = await Read();
            Check(writes == 0 && gets == 2 && read.GetProperty("options").GetArrayLength() == 2, "read pages all memberships without writes");
            var options = read.GetProperty("options").EnumerateArray().ToArray();
            if (verifyMembershipOnly)
            {
                var joinedAt = DateTimeOffset.Parse("2026-10-01T00:00:00Z");
                var refs = options.Select(row => row.GetProperty("targetRef").GetString()).ToArray();
                JsonElement JoinedCommand(JsonElement editor, string?[] references) => JsonSerializer.SerializeToElement(new
                {
                    schemaVersion = 1, editRef = editor.GetProperty("editRef").GetString(),
                    selectedRefs = references, membershipRef = references[1], joinedAt
                });
                var currentJoinedAt = joinedAt;
                var membershipReads = 0;
                Task<bool> Membership(string code, DateTimeOffset expected, CancellationToken _)
                {
                    membershipReads++;
                    Check(code == "B" && expected == joinedAt, "membership read uses editor code and expected join time");
                    return Task.FromResult(expected == currentJoinedAt);
                }
                var rejected = await client.SaveHangarSharingAsync("fixture-bearer", JoinedCommand(read, refs),
                    "owner:1", () => { }, default, () =>
                    {
                        currentJoinedAt = joinedAt.AddDays(1);
                        return [];
                    }, membershipCurrent: Membership);
                Check(rejected is { Status: "rejected", Error: "membershipChanged" } && writes == 0 && membershipReads == 1,
                    "a rejoin during save preparation must be rejected before PUT");
                currentJoinedAt = joinedAt;
                read = await Read();
                refs = read.GetProperty("options").EnumerateArray().Select(row => row.GetProperty("targetRef").GetString()).ToArray();
                var accepted = await client.SaveHangarSharingAsync("fixture-bearer", JoinedCommand(read, refs),
                    "owner:1", () => { }, default, membershipCurrent: Membership);
                Check(accepted.Status == "accepted" && writes == 1 && membershipReads == 2,
                    "the same membership can save without sending joinedAt to the relay");
                return;
            }
            Check(options[0].GetProperty("communityCode").GetString() == "A" &&
                options[1].GetProperty("communityCode").GetString() == "B",
                "join prompt matches authoritative codes, never duplicate display names");
            Check(options[0].GetProperty("selected").GetBoolean() && !options[1].GetProperty("selected").GetBoolean(), "new membership is not auto selected");
            var command = Command(read, options.Select(o => o.GetProperty("targetRef").GetString()!).ToArray());
            Check((await client.SaveHangarSharingAsync("fixture-bearer", command, "other-account", () => { }, default)).Status == "rejected" && writes == 0,
                "another account cannot save the editor");
            var saved = await client.SaveHangarSharingAsync("fixture-bearer", command, "owner:1", () => { }, default);
            Check(saved.Status == "accepted" && writes == 1 && selected.SequenceEqual(["A", "B"]), "selected refs resolve to exact server codes");
            Check(outgoing.GetProperty("version").GetString() == new string('a', 64), "Host captured version, not caller input");
            Check((await client.SaveHangarSharingAsync("fixture-bearer", command, "owner:1", () => { }, default)).Status == "rejected" && writes == 1,
                "consumed editor cannot replay");
            foreach (var failure in new[] { "conflict", "drop", "redirect", "oversized", "same-version", "wrong-targets" })
            {
                mode = "ok";
                read = await Read();
                mode = failure;
                var before = writes;
                var result = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, []), "owner:1", () => { }, default);
                Check(result.Status == (failure == "conflict" ? "rejected" : "unknown"), "failed/unverified save is not success: " + failure);
                var attempts = failure == "conflict" ? 2 : 1;
                Check(writes == before + attempts, "only a certain reduction conflict permits one retry: " + failure);
                Check((await client.SaveHangarSharingAsync("fixture-bearer", Command(read, []), "owner:1", () => { }, default)).Status == "rejected" && writes == before + attempts,
                    "uncertain write requires fresh read: " + failure);
            }
            mode = "ok";
            selected = ["A"];
            read = await Read();
            mode = "conflict";
            var beforeExpansion = writes;
            var expansion = await client.SaveHangarSharingAsync("fixture-bearer", Command(read,
                read.GetProperty("options").EnumerateArray().Select(row => row.GetProperty("targetRef").GetString()!).ToArray()),
                "owner:1", () => { }, default);
            Check(expansion is { Status: "rejected", Error: "refreshRequired" } && writes == beforeExpansion + 1,
                "expansion conflict still requires explicit confirmation without retry");
            foreach (var (failure, error) in new[] { ("unsupported", "communities.hangarSharingUnavailable"), ("read-offline", "communities.unavailable"), ("malformed", "communities.dataInvalid"),
                ("changed-read", "communities.refreshRequired"), ("invalidate", "communities.refreshRequired") })
            {
                mode = failure;
                var before = writes;
                try { await Read(); throw new InvalidOperationException("expected " + error); }
                catch (AccountBridgeHostException e) when (e.Code == error) { }
                Check(writes == before, "failed reads cannot create consent");
            }
            mode = "ok";
            var inventoryReads = 0;
            CommunityPublishedShip[] Inventory() { inventoryReads++; return [new("one", "arrow", "Arrow", DateTimeOffset.UtcNow.AddDays(-1)), new("two", "arrow", "Arrow", DateTimeOffset.UtcNow.AddDays(-1))]; }
            read = await Read();
            var all = read.GetProperty("options").EnumerateArray().Select(r => r.GetProperty("targetRef").GetString()!).ToArray();
            var publication = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, all), "owner:1", () => { }, default, Inventory);
            Check(publication.Status == "accepted" && inventoryReads == 1 && outgoing.GetProperty("ships").GetArrayLength() == 2,
                "explicit publication includes distinct owned instances and verifies response count");
            read = await Read();
            all = read.GetProperty("options").EnumerateArray().Select(r => r.GetProperty("targetRef").GetString()!).ToArray();
            publication = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, all[..1]), "owner:1", () => { }, default, Inventory);
            Check(publication.Status == "accepted" && inventoryReads == 1 && !outgoing.TryGetProperty("ships", out _), "narrowing does not require or republish local inventory");
            read = await Read();
            all = read.GetProperty("options").EnumerateArray().Select(r => r.GetProperty("targetRef").GetString()!).ToArray();
            var beforeUnavailable = writes;
            publication = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, all), "owner:1", () => { }, default,
                () => throw new LocalHangarStoreException("hangar.unavailable", "fixture"));
            Check(publication.Status == "rejected" && publication.Error == "localHangarRequired" && writes == beforeUnavailable, "missing complete local inventory rejects before network write");
            mode = "wrong-count";
            publication = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, all), "owner:1", () => { }, default, Inventory);
            Check(publication.Status == "unknown", "mismatched publication acknowledgement is not success");
            mode = "ok";
            read = await Read();
            var recoveryCommand = JsonSerializer.SerializeToElement(new { schemaVersion = 1,
                editRef = read.GetProperty("editRef").GetString(), selectedRefs = read.GetProperty("options").EnumerateArray()
                    .Select(row => row.GetProperty("targetRef").GetString()!).ToArray(), inventoryMode = "saved" });
            var recovery = await client.SaveHangarSharingAsync("fixture-bearer", recoveryCommand, "owner:1", () => { }, default,
                () => throw new LocalHangarStoreException("hangar.unavailable", "uninitialized local inventory"));
            Check(recovery.Status == "accepted" && !outgoing.TryGetProperty("ships", out _),
                "explicit saved-inventory choice works without reading or uploading an uninitialized local inventory");
            read = await Read();
            JsonElement AutoCommand(JsonElement editor) => JsonSerializer.SerializeToElement(new { schemaVersion = 1,
                editRef = editor.GetProperty("editRef").GetString(), selectedRefs = editor.GetProperty("options").EnumerateArray()
                    .Select(row => row.GetProperty("targetRef").GetString()!).ToArray(), inventoryMode = "auto" });
            var automatic = await client.SaveHangarSharingAsync("fixture-bearer", AutoCommand(read), "owner:1", () => { }, default, Inventory);
            Check(automatic.Status == "accepted" && outgoing.GetProperty("ships").GetArrayLength() == 2,
                "default auto mode publishes complete local inventory without a user toggle");
            read = await Read();
            automatic = await client.SaveHangarSharingAsync("fixture-bearer", AutoCommand(read), "owner:1", () => { }, default,
                () => CommunityHangarPublication.Build(scan with { Partial = true }));
            Check(automatic.Status == "accepted" && !outgoing.TryGetProperty("ships", out _),
                "default mode keeps remote inventory when the local scan is incomplete");
            selected = ["A"];
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, Inventory, default);
            Check(automatic.Status == "accepted" && selected.SequenceEqual(["A"]) && outgoing.GetProperty("ships").GetArrayLength() == 2,
                "a saved import updates only the existing explicit audience, not all memberships");
            var beforeAutomatic = writes;
            selected = [];
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, Inventory, default);
            Check(automatic.Status == "accepted" && writes == beforeAutomatic, "import cannot enable withdrawn sharing");
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { },
                () => CommunityHangarPublication.Build(scan with { Revision = 0 }), default);
            Check(automatic.Status == "rejected" && writes == beforeAutomatic, "uninitialized inventory cannot be automatically published");
            selected = ["A"];
            mode = "read-offline";
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, Inventory, default);
            Check(automatic.Status == "rejected" && automatic.Error == "unavailable" && writes == beforeAutomatic,
                "offline consent read is safely retryable without sending inventory");
            mode = "unsupported";
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, Inventory, default);
            Check(automatic.Status == "rejected" && automatic.Error != "unavailable" && writes == beforeAutomatic,
                "missing capability is not retried as an outage");
            mode = "drop";
            automatic = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, Inventory, default);
            Check(automatic.Status == "unknown" && writes == beforeAutomatic + 1, "uncertain automatic update is never blindly replayed");
            mode = "ok";
            var scanForKeys = new LocalHangarSnapshot(2, DateTimeOffset.UtcNow, "op",
                [new LocalHangarShip(Guid.NewGuid().ToString("N"), "pledge-9", "Arrow", "Anvil", null, DateTimeOffset.UtcNow.AddDays(-1))]);
            CommunityPublishedShip[] LocalInventory() => CommunityHangarPublication.Build(scanForKeys);
            var instanceId = scanForKeys.Ships.Single().Id;
            selected = ["A"];
            read = await Read();
            var targets = read.GetProperty("options").EnumerateArray().Select(row => row.GetProperty("targetRef").GetString()!).ToArray();
            var localSave = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, targets), "owner:1", () => { }, default, LocalInventory);
            Check(localSave.Status == "accepted" && outgoing.GetProperty("ships")[0].GetProperty("id").GetString() == instanceId,
                "Community save sends the local instance ID.");
            var localUpdate = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, LocalInventory, default);
            Check(localUpdate.Status == "accepted" && outgoing.GetProperty("ships")[0].GetProperty("id").GetString() == instanceId,
                "Community automatic republishing sends the same local instance ID.");
            // Shared images ride along: a publication that uploads nothing (automatic, or a save with "上传新图片"
            // unticked) carries the image shared earlier, so an older relay that rebuilds the hangar from it keeps it.
            {
                var sharedShip = scanForKeys.Ships[0];
                var sharedMedia = new string('d', 32);
                ShipMediaSummaryContract Mine(string instance, string code = "arrow") =>
                    new(sharedMedia, instance, code, "Arrow", "owner", "", "image/png", 1, 1, 1, DateTimeOffset.UnixEpoch);
                var remembered = new Dictionary<string, string> { [sharedShip.Id] = sharedMedia };
                var plain = CommunityHangarPublication.Build(ShipKeyGate.Publishable(ShipKeyGate.Choice.LocalIds, scanForKeys));
                var (carried, valid, attached) = HangarSharedImageCarry.Attach(plain, scanForKeys, ShipKeyGate.Choice.LocalIds,
                    remembered, [Mine(plain[0].Id, plain[0].Code)], "owner");
                Check(attached && carried[0].ImageMediaId == sharedMedia && valid.SequenceEqual(remembered),
                    "a remembered image still bound to the ship is carried");

                Check(!HangarSharedImageCarry.Attach(plain, scanForKeys, ShipKeyGate.Choice.LocalIds, remembered, [], "owner").Attached &&
                    HangarSharedImageCarry.Attach(plain, scanForKeys, ShipKeyGate.Choice.LocalIds, remembered, [], "owner").Valid.Count == 0,
                    "an image no longer in this owner's list is not carried and is forgotten");

                // 1. The automatic publication carries it.
                selected = ["A"];
                var beforeCarry = writes;
                var rejectedCarry = false;
                var automaticCarry = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, () => carried, default, () => rejectedCarry = true);
                Check(automaticCarry.Status == "accepted" && writes == beforeCarry + 1 && !rejectedCarry &&
                    outgoing.GetProperty("ships")[0].GetProperty("imageMediaId").GetString() == sharedMedia,
                    "the automatic publication carries the image shared earlier");

                // 2. A save with "上传新图片" unticked carries it.
                string[] AllRefs(JsonElement editor) =>
                    editor.GetProperty("options").EnumerateArray().Select(r => r.GetProperty("targetRef").GetString()!).ToArray();
                read = await Read();
                var manualCarry = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, AllRefs(read)), "owner:1", () => { }, default,
                    () => carried, null, () => rejectedCarry = true);
                Check(manualCarry.Status == "accepted" && writes == beforeCarry + 2 && !rejectedCarry &&
                    outgoing.GetProperty("ships")[0].GetProperty("imageMediaId").GetString() == sharedMedia,
                    "a save without uploads carries the image shared earlier");

                // 3. The image was removed meanwhile: the relay refuses; the same version goes once more without images.
                mode = "refuse-images";
                rejectedCarry = false;
                automaticCarry = await client.UpdateSharedHangarAsync("fixture-bearer", () => { }, () => carried, default, () => rejectedCarry = true);
                Check(automaticCarry.Status == "accepted" && rejectedCarry && writes == beforeCarry + 4 &&
                    !outgoing.GetProperty("ships")[0].TryGetProperty("imageMediaId", out _),
                    "a refused carried image is dropped and the publication is sent once more without it");
                read = await Read();
                rejectedCarry = false;
                manualCarry = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, AllRefs(read)), "owner:1", () => { }, default,
                    () => carried, null, () => rejectedCarry = true);
                Check(manualCarry.Status == "accepted" && rejectedCarry && writes == beforeCarry + 6 &&
                    !outgoing.GetProperty("ships")[0].TryGetProperty("imageMediaId", out _),
                    "a save without uploads also resends once without the refused image");
                read = await Read();
                manualCarry = await client.SaveHangarSharingAsync("fixture-bearer", Command(read, AllRefs(read)), "owner:1", () => { }, default,
                    () => carried, null, null);
                Check(manualCarry.Status == "rejected" && manualCarry.Error == "notAllowed" && writes == beforeCarry + 7,
                    "uploaded images are never silently dropped: only carried ones are retried");
                mode = "ok";

                // 4. A catalog-only ship never carries its image and forgets it.
                var catalogScan = scanForKeys with { Ships = [sharedShip with { ImageScope = "catalog" }] };
                var catalogShips = CommunityHangarPublication.Build(ShipKeyGate.Publishable(ShipKeyGate.Choice.LocalIds, catalogScan));
                var catalogCarry = HangarSharedImageCarry.Attach(catalogShips, catalogScan, ShipKeyGate.Choice.LocalIds, remembered,
                    [Mine(catalogShips[0].Id, catalogShips[0].Code)], "owner");
                Check(!catalogCarry.Attached && catalogCarry.Ships[0].ImageMediaId is null && catalogCarry.Valid.Count == 0,
                    "a catalog-only ship carries no image and its remembered image is forgotten");
                Check(HangarSharedImageCarry.Record([catalogShips[0] with { ImageMediaId = sharedMedia }], catalogScan, ShipKeyGate.Choice.LocalIds).Count == 0,
                    "a save with uploads never records an image for a catalog-only ship");

                // The store: per account, forget on "只用图鉴图".
                var storeRoot = Directory.CreateTempSubdirectory("sb-shared-images-").FullName;
                try
                {
                    var account = new StarBridge.NativeBridge.BridgeAccountContext("test", "issuer", "owner");
                    var store = new HangarSharedImageStore(storeRoot);
                    store.Write(account, remembered);
                    Check(new HangarSharedImageStore(storeRoot).Read(account).SequenceEqual(remembered) &&
                        store.Read(account with { Subject = "someone-else" }).Count == 0, "remembered images are kept per account");
                    store.Forget(account, sharedShip.Id);
                    Check(store.Read(account).Count == 0, "setting a ship to catalog-only forgets its shared image");
                }
                finally { Directory.Delete(storeRoot, true); }
            }
            read = await Read();
            client.InvalidateHangarEdits();
            Check((await client.SaveHangarSharingAsync("fixture-bearer", Command(read, []), "owner:1", () => { }, default)).Status == "rejected",
                "invalidated editor cannot write");
            foreach (var body in new[] { new { schemaVersion = 1, editRef = new string('a', 32), selectedRefs = new[] { "A" } } })
            {
                try { CommunityClient.ParseHangarSharingSave(JsonSerializer.SerializeToElement(body)); throw new InvalidOperationException("raw code accepted"); }
                catch (AccountBridgeHostException e) when (e.Code == "communities.dataInvalid") { }
            }
        }
        async Task<JsonElement> Read() => JsonSerializer.SerializeToElement(await client!.ReadHangarSharingAsync(
            "fixture-bearer", JsonSerializer.SerializeToElement(new { schemaVersion = 1 }), "owner:1", () => { }, default));
    }
    private static JsonElement Command(JsonElement read, string[] refs) => JsonSerializer.SerializeToElement(new
        { schemaVersion = 1, editRef = read.GetProperty("editRef").GetString(), selectedRefs = refs });
    private static HttpResponseMessage Reply(object body) => new(HttpStatusCode.OK) { Content = JsonContent.Create(body) };
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
    private sealed class Handler(Func<HttpRequestMessage, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => send(request);
    }
}
