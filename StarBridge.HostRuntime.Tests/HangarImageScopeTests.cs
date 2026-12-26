using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Reflection;
using System.Text.Json;
using StarBridge.Core.Hangar;
using StarBridge.Core.Identity;
using StarBridge.Core.Presence;
using StarBridge.Core.Profiles;
using StarBridge.Core.ShipMedia;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.LegacyRelay;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

internal static class HangarImageScopeTests
{
    internal static async Task CatalogScopePersistsAndFiltersPublication()
    {
        using var fixture = new Fixture();
        var response = await fixture.Set("catalog");
        Response(response, "catalog", "done");
        Check(fixture.Forgotten.SequenceEqual([fixture.ShipId]), "Choosing catalog-only forgets the ship's shared image.");
        Check(fixture.Relay.List.SequenceEqual([fixture.Key(fixture.ShipId)]) && fixture.Relay.Deleted.SequenceEqual([Fixture.TargetMedia]),
            "Only the selected current instance and its media reach the relay.");
        var saved = fixture.Snapshot;
        Check(saved.Ships[0].ImageScope == "catalog" && saved.Ships[1].ImageScope is null, "Scope belongs to one local instance.");
        var inventory = await fixture.Send("inventory", new { schemaVersion = 1 });
        var rows = inventory.Payload.GetProperty("ships");
        Check(rows[0].GetProperty("imageScope").GetString() == "catalog" && !rows[1].TryGetProperty("imageScope", out _),
            "Only configured inventory rows report scope.");
        var reread = fixture.Store.Save(fixture.Owner.Account, saved.Revision, "complete", Fixture.Observed, false, false);
        Check(reread.Ships[0].Id == fixture.ShipId && reread.Ships[0].ImageScope == "catalog", "A complete scan preserves scope and identity.");
        var former = fixture.Store.Save(fixture.Owner.Account, reread.Revision, "former", [Fixture.Observed[1]], false, false);
        Check(former.FormerShips!.Single().ImageScope == "catalog", "A former ship keeps its last scope.");
        // 0.7.3 rejects the whole backup over an unknown field: the scope stays out of it.
        var backup = HangarArchive.Serialize(HangarArchive.FromSnapshot(former));
        Check(!System.Text.Encoding.UTF8.GetString(backup).Contains("imageScope", StringComparison.OrdinalIgnoreCase),
            "The backup carries no image scope.");
        using var history = JsonDocument.Parse(backup);
        var restored = fixture.Store.RestoreFromArchive(fixture.Owner.Account with { Subject = "restored" },
            HangarArchive.Parse(history.RootElement), "restore");
        Check(restored?.FormerShips?.Single() is { ImageScope: null } restoredShip && restoredShip.Id == fixture.ShipId,
            "Backup restore keeps the instance and leaves its scope to the relay list.");

        var published = CommunityHangarPublication.Build(saved);
        var receipt = Fixture.Media(published[0].Id, Fixture.TargetMedia, published[0].Code);
        Check(CommunityHangarPublication.WithImages(saved, Fixture.MediaOwner, [receipt])[0].ImageMediaId is null,
            "An earlier valid receipt cannot attach catalog-only media.");
        string? Read(string id) => id == fixture.ShipId ? throw new Exception("Catalog-only image was read.") : null;
        var community = await HangarImagePublication.PrepareAsync(saved, Fixture.MediaOwner, Read,
            (_, _) => throw new Exception("Unexpected upload."), () => { }, default);
        var grants = await HangarImagePublication.PrepareSelectedAsync(saved, [fixture.ShipId], Fixture.MediaOwner, Read,
            (_, _) => throw new Exception("Unexpected official upload."), () => { }, () => { }, default);
        Check(community.Length == saved.Ships.Count && community.All(s => s.ImageMediaId is null) && grants.Length == 0,
            "Both publications retain inventory and omit catalog-only images.");
    }

    internal static async Task OwnScopePublishesAgain()
    {
        using var fixture = new Fixture();
        Response(await fixture.Set("catalog"), "catalog", "done");
        Response(await fixture.Set("own"), null, "done");
        Check(fixture.Forgotten.Count == 1, "Switching back to own image never re-adds a shared image by itself.");
        Check(fixture.Relay.List.Length == 0 && fixture.Snapshot.Ships[0].ImageScope is null && fixture.Relay.Deleted.Count == 1,
            "Own scope clears the relay list and the local field without deleting another image.");
        var reads = 0;
        var published = await HangarImagePublication.PrepareAsync(fixture.Snapshot, Fixture.MediaOwner,
            id => id == fixture.ShipId ? "data:image/png;base64,AA==" : null,
            (request, _) =>
            {
                reads++;
                return Task.FromResult(Fixture.Media(request.ShipInstanceId, Fixture.TargetMedia, request.ShipCode));
            }, () => { }, default);
        Check(reads == 1 && published[0].ImageMediaId == Fixture.TargetMedia, "The next publication can upload again.");
    }

    internal static async Task PausedImagesKeepJavaScope()
    {
        using var f = new Fixture();
        var policy = StarBridge.HostRuntime.RelayServicePolicy.Current;
        try
        {
            policy.Apply(FlutterServiceStatusTests.Modes("paused"));
            Response(await f.Set("catalog"), "catalog", "pending");
            Check(f.Snapshot.Ships[0].ImageScope == "catalog" &&
                f.Relay.List.SequenceEqual([f.Key(f.ShipId)]) && f.Relay.JapanRequests == 0,
                "Java accepted catalog scope without relay traffic");
            f.Reopen();
            Check(f.Store.ReadImageScopeWork(f.Owner.Account, () => true)!.DeleteIds.Contains(f.ShipId),
                "old media remains pending across restart");
        }
        finally { policy.Apply(FlutterServiceStatusTests.Modes("normal")); }
    }

    internal static async Task UnavailableRelayAndDeleteRetryOnSave()
    {
        foreach (var failure in new[] { "missing", "forbidden", "offline", "delete" })
        {
            using var fixture = new Fixture();
            fixture.Relay.Failure = failure;
            Response(await fixture.Set("catalog"), "catalog", "pending");
            // An unsupported Hong Kong endpoint still permits deletion of the Japanese upload.
            Check(fixture.Snapshot.Ships[0].ImageScope == "catalog" &&
                fixture.Relay.Deleted.Count == (failure is "missing" or "forbidden" ? 1 : 0),
                "A failed remote operation leaves the local setting and a durable retry.");
            fixture.Reopen();
            fixture.Relay.Failure = "";
            fixture.Relay.Calls.Clear();
            var response = await fixture.SaveInventory();
            await fixture.Settle();
            Check(response.Error is null && fixture.Relay.Calls.FirstOrDefault() == "GET" &&
                fixture.Relay.List.SequenceEqual([fixture.Key(fixture.ShipId)]) && fixture.Relay.Deleted.SequenceEqual([Fixture.TargetMedia]),
                "The next confirmed inventory save retries the pending operation after reopening.");
            fixture.Relay.Calls.Clear();
            await fixture.Send("favorite", new { schemaVersion = 1, shipId = fixture.ShipId, favorite = true,
                operationId = "favorite", expectedRevision = fixture.Snapshot.Revision });
            await fixture.Settle();
            Check(fixture.Relay.Calls.Count == 0, "A later save has no settled work to retry.");
        }
    }

    internal static async Task RevisionConflictRefreshesExactlyOnce()
    {
        foreach (var forceConflict in new[] { false, true })
        {
            using var fixture = new Fixture();
            fixture.Relay.Revision = 7;
            fixture.Relay.Failure = forceConflict ? "conflict" : "";
            Response(await fixture.Set("catalog"), "catalog", forceConflict ? "pending" : "done");
            // Read first, write at the read revision; a conflict reads and merges again exactly once.
            Check(forceConflict
                    ? fixture.Relay.Calls.SequenceEqual(["GET", "PUT", "GET", "PUT"]) && fixture.Relay.ExpectedRevisions.SequenceEqual([7L, 7L]) &&
                      fixture.Relay.List.Length == 0 && fixture.Relay.Deleted.Count == 0
                    : fixture.Relay.Calls.SequenceEqual(["GET", "PUT", "mine", "delete"]) && fixture.Relay.ExpectedRevisions.SequenceEqual([7L]),
                "One conflict allows exactly one further read and write: " + string.Join(",", fixture.Relay.Calls) +
                " / " + string.Join(",", fixture.Relay.ExpectedRevisions) + " conflict=" + forceConflict);
        }
    }

    internal static Task UnsetScopeKeepsLegacyBytesAndPublicProjection()
    {
        using var fixture = new Fixture();
        var saved = fixture.Snapshot;
        var owner = fixture.Owner.Account;
        var observations = Fixture.Observed;
        var ownerHash = Hash(new[] { owner.Environment, owner.Authority, owner.Subject });
        var data = new
        {
            Snapshot = new { saved.Revision, saved.SavedAt, saved.OperationId,
                Ships = saved.Ships.Select(s => new { s.Id, s.PledgeKey, s.Title, s.Liner, s.AcquiredText, s.AddedAt, s.CustomImagePath, s.CustomImageCrop }),
                saved.Partial, saved.InventorySavedAt },
            ExpectedRevision = 0L,
            RequestHash = Hash(new { partial = false, confirmEmpty = false,
                observations = observations.Select(s => JsonSerializer.Serialize(new { s.PledgeKey, s.Title, s.Liner, s.AcquiredText }))
                    .OrderBy(value => value, StringComparer.Ordinal).ToArray() })
        };
        var integrity = Hash(new { SchemaVersion = 1, OwnerHash = ownerHash, Data = data });
        var expected = JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion = 1, OwnerHash = ownerHash, Data = data, Integrity = integrity });
        var path = Directory.GetFiles(Path.Combine(fixture.Root, "hangar-local-v1"), "*.json").Single();
        Check(expected.SequenceEqual(File.ReadAllBytes(path)), "Unset scope preserves the pre-change file bytes and integrity.");

        var web = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var archive = new { schemaVersion = 1, saved.Partial,
            Ships = saved.Ships.Select(s => new { s.Id, s.PledgeKey, s.Title, s.Liner, s.AcquiredText, s.AddedAt }), saved.InventorySavedAt };
        Check(JsonSerializer.SerializeToUtf8Bytes(archive, web).SequenceEqual(HangarArchive.Serialize(HangarArchive.FromSnapshot(saved))),
            "Unset scope preserves the backup bytes.");

        var request = BridgeEnvelope.Request("hangarReader.inventory", "inventory", fixture.Owner.Generation, new { schemaVersion = 1 }, owner);
        var former = false;
        var total = saved.Ships.Count;
        var expectedPayload = BridgeEnvelope.Response(request, new { schemaVersion = 1, saved.Revision, saved.SavedAt,
            inventorySavedAt = saved.InventorySavedAt ?? saved.SavedAt, saved.OperationId, saved.Partial, total, former,
            formerTotal = 0, nextOffset = (int?)null, ships = saved.Ships.Select(HangarShipNames.PresentSaved).ToArray() }).Payload;
        Check(expectedPayload.GetRawText() == HangarReaderDispatcher.InventoryView(request, saved, 0).Response.Payload.GetRawText(),
            "Unset scope preserves the bridge payload bytes.");

        var scoped = fixture.Store.SetImageScope(owner, saved.Revision, "private", fixture.ShipId, "catalog", () => true);
        var published = CommunityHangarPublication.Build(scoped)[0];
        var profile = new PersonalProfileDocumentContract(1, "fixture", true, 1, DateTimeOffset.UnixEpoch,
            new("Fixture", "Fixture"), PersonalProfileContentContract.Empty, FleetAffiliation: null,
            Hangar: new([new(published.Code, published.DisplayName, published.AddedAt)]));
        foreach (var editable in new[] { false, true })
        {
            var profileRequest = BridgeEnvelope.Request(editable ? "personalProfile.getSelf" : "users.profile", "profile", 1);
            var payload = AccountBridgeDispatcher.ToPersonalProfileResponse(profileRequest, profile, editable).Payload;
            Check(!payload.GetRawText().Contains("imageScope", StringComparison.Ordinal), "Visitor and personal page exclude image scope.");
        }
        Check(!JsonSerializer.Serialize(published, web).Contains("imageScope", StringComparison.Ordinal), "Publication excludes image scope.");
        return Task.CompletedTask;
    }

    private static readonly CollectedHangarShip[] ThreeShips =
        [new("synthetic-1", 0, "Test Ship", "Test Builder", null), new("synthetic-2", 0, "Test Ship", "Test Builder", null),
         new("synthetic-3", 0, "Test Ship", "Test Builder", null)];

    /// <summary>
    /// Two computers of one account share the relay list. Each sends only its own changes, so neither erases the
    /// other's choices, and the merged list comes back to both. A write in between (409) is read and merged again.
    /// </summary>
    internal static async Task TwoComputersMergeTheirLists()
    {
        using var a = new Fixture(ThreeShips);
        using var b = new Fixture(a);
        var (x, y, z) = (a.Ids[0], a.Ids[1], a.Ids[2]);
        var (kx, ky, kz) = (a.Key(x), a.Key(y), a.Key(z));
        Check(b.Key(x) == kx && new[] { kx, ky, kz }.Distinct().Count() == 3, "Both computers derive the same distinct stable keys.");
        Check(b.Ids.SequenceEqual(a.Ids), "The restored computer shares the instance IDs.");

        Response(await a.Set(x, "catalog"), "catalog", "done");
        Check(a.Relay.List.SequenceEqual([kx]), "Computer A puts X on the list (as its stable key).");
        var setY = await b.Set(y, "catalog");
        Response(setY, "catalog", "done");
        Check(a.Relay.List.Order().SequenceEqual(new[] { kx, ky }.Order()),
            "Computer B adds Y without removing A's X: the list is [X, Y].");
        Check(b.Catalog.Order().SequenceEqual(new[] { x, y }.Order()) && b.Changes == 1,
            "B shows A's choice for X too, and tells the page its hangar changed.");
        Check(setY.Payload.GetProperty("revision").GetInt64() == b.Snapshot.Revision,
            "The reply carries B's current local revision after a merge that changed the hangar.");

        // A removes X while B adds Z; A's write lands between B's read and B's write.
        a.Relay.Calls.Clear();
        a.Relay.BeforePut = async () => Response(await a.Set(x, "own"), null, "done");
        Response(await b.Set(z, "catalog"), "catalog", "done");
        Check(a.Relay.List.Order().SequenceEqual(new[] { ky, kz }.Order()),
            "A's removal of X and B's addition of Z both survive: the list is [Y, Z].");
        Check(a.Relay.Calls.Count(call => call == "PUT") == 3 && a.Relay.Calls.Count(call => call == "GET") == 3,
            "B's conflicting write was read and merged again once.");
        Check(b.Catalog.Order().SequenceEqual(new[] { y, z }.Order()), "B now shows X as its own image again.");
        a.Reopen(); // a new session merges the account's list once
        await a.ReadHangar();
        Check(a.Catalog.Order().SequenceEqual(new[] { y, z }.Order()), "A picks up B's Y and Z in its next session.");
    }

    /// <summary>
    /// R2 P1: the relay took a merge that this computer could not confirm (a failed delete, a lost reply). The next
    /// choice for the same ship must win, in both directions, instead of being undone by the stale state.
    /// </summary>
    internal static async Task UnconfirmedMergeKeepsTheLatestChoice()
    {
        using (var fixture = new Fixture())
        {
            fixture.Relay.Failure = "delete";
            Response(await fixture.Set("catalog"), "catalog", "pending");
            Check(fixture.Relay.List.SequenceEqual([fixture.Key(fixture.ShipId)]), "The relay took X before the delete failed.");
            fixture.Relay.Failure = "";
            Response(await fixture.Set("own"), null, "done");
            Check(fixture.Snapshot.Ships[0].ImageScope is null && fixture.Relay.List.Length == 0,
                "Switching back to own after a failed delete stays own and leaves the list.");
        }
        using (var fixture = new Fixture())
        {
            Response(await fixture.Set("catalog"), "catalog", "done");
            fixture.Relay.Failure = "afterput";
            Response(await fixture.Set("own"), null, "pending");
            Check(fixture.Relay.List.Length == 0, "The relay took the removal before the reply was lost.");
            fixture.Relay.Failure = "";
            Response(await fixture.Set("catalog"), "catalog", "done");
            Check(fixture.Snapshot.Ships[0].ImageScope == "catalog" && fixture.Relay.List.SequenceEqual([fixture.Key(fixture.ShipId)]),
                "Choosing catalog again after a lost reply stays catalog and is back on the list.");
        }
    }

    /// <summary>
    /// A relay list that went back in revision (lost, for example by a rollback) never clears the choices here: they
    /// are offered again. Without the account's ship key nothing is merged; the choice stays pending until it is back.
    /// </summary>
    internal static async Task LostRelayListAndMissingKeyKeepLocalChoices()
    {
        using var fixture = new Fixture();
        Response(await fixture.Set("catalog"), "catalog", "done");
        var key = fixture.Key(fixture.ShipId);
        fixture.Relay.List = [];
        fixture.Relay.Revision = 0;
        fixture.Reopen();
        await fixture.ReadHangar();
        Check(fixture.Snapshot.Ships[0].ImageScope == "catalog" && fixture.Relay.List.SequenceEqual([key]),
            "A relay list that went back in revision gets this computer's choices again; nothing is cleared here.");

        fixture.NoKey = true;
        fixture.Relay.Calls.Clear();
        Response(await fixture.Set("own"), null, "pending");
        Check(fixture.Relay.Calls.Count == 0 && fixture.Snapshot.Ships[0].ImageScope is null && fixture.Relay.List.SequenceEqual([key]),
            "Without the ship key nothing reaches the relay and the local choice stays.");
        fixture.NoKey = false;
        await fixture.Settle();
        Check(fixture.Relay.List.Length == 0, "The pending choice is merged once the key is available.");
    }

    /// <summary>
    /// Review P1: a ship's stable key can change (a new account secret, a pledge that gained or lost ships). The
    /// setting is offered again under the new key, the old key leaves the list, and nothing is cleared here.
    /// </summary>
    internal static async Task KeyChangesKeepCatalogChoices()
    {
        using var fixture = new Fixture();
        Response(await fixture.Set("catalog"), "catalog", "done");
        var oldKey = fixture.Key(fixture.ShipId);
        fixture.CurrentSecret = new ShipKeySecret(Enumerable.Range(40, 32).Select(i => (byte)i).ToArray());
        fixture.Reopen();
        await fixture.ReadHangar();
        var newKey = fixture.Key(fixture.ShipId);
        Check(newKey != oldKey && fixture.Snapshot.Ships[0].ImageScope == "catalog" && fixture.Relay.List.SequenceEqual([newKey]),
            "A new secret moves the setting to the new key and keeps it here.");

        // The pledge gains a ship: the key now includes the model; the setting follows.
        var saved = fixture.Snapshot;
        var grown = fixture.Store.Save(fixture.Owner.Account, saved.Revision, "grown",
            [.. Fixture.Observed, new CollectedHangarShip(Fixture.Observed[0].PledgeKey, 1, "Other Ship", "Test Builder", null)], false, false);
        Check(grown.Ships.Single(ship => ship.Id == fixture.ShipId).ImageScope == "catalog", "The rescan keeps the local setting.");
        fixture.Reopen();
        await fixture.ReadHangar();
        var grownKey = fixture.Key(fixture.ShipId);
        Check(grownKey != newKey && fixture.Snapshot.Ships.Single(ship => ship.Id == fixture.ShipId).ImageScope == "catalog" &&
            fixture.Relay.List.SequenceEqual([grownKey]), "A pledge that gained a ship moves the setting to the new key.");
    }

    /// <summary>The inventory tells Flutter to show the setting only once this computer keeps the account's ship key.</summary>
    internal static async Task InventoryFlagsSupportOnlyWithAKey()
    {
        using var fixture = new Fixture();
        fixture.Supported = false;
        var first = await fixture.Send("inventory", new { schemaVersion = 1 });
        Check(!first.Payload.TryGetProperty("imageScopeSupported", out _), "Without a key the inventory carries no flag.");
        fixture.Supported = true;
        var second = await fixture.Send("inventory", new { schemaVersion = 1 });
        Check(second.Payload.GetProperty("imageScopeSupported").GetBoolean() &&
            second.Payload.GetProperty("ships").GetArrayLength() == first.Payload.GetProperty("ships").GetArrayLength(),
            "With a key the first page says so and is otherwise unchanged.");
        await fixture.Settle();
    }

    internal static async Task HongKongScopeAndJapanPublicationUseTheirOwnIds()
    {
        using var fixture = new Fixture { Supported = null };
        await fixture.ReadHangar();
        Response(await fixture.Set("catalog"), "catalog", "done");
        var key = fixture.Key(fixture.ShipId);
        Check(fixture.Relay.List.SequenceEqual([key]) && key != fixture.ShipId &&
            fixture.Relay.Deleted.SequenceEqual([Fixture.TargetMedia]),
            "Hong Kong receives the stable key and Japan deletes the selected upload.");
        Check(await fixture.Publish() == HangarPublicationOutcome.Complete && fixture.Relay.Published.Order(StringComparer.Ordinal).SequenceEqual(fixture.Ids.Order(StringComparer.Ordinal)),
            "The Japanese publication contains the local instance IDs.");
        var inventory = await fixture.Send("inventory", new { schemaVersion = 1 });
        Check(inventory.Payload.GetProperty("imageScopeSupported").GetBoolean(), "A Hong Kong key enables the inventory flag.");
        await fixture.Settle();
    }

    internal static async Task UnsupportedKeyLeavesPublicationAvailable()
    {
        foreach (var status in new HttpStatusCode?[] { HttpStatusCode.NotFound, HttpStatusCode.Forbidden, null })
        {
            using var fixture = new Fixture(legacy: status is null) { Supported = null };
            fixture.Relay.KeyStatus = status ?? HttpStatusCode.OK;
            await fixture.ReadHangar();
            var inventory = await fixture.Send("inventory", new { schemaVersion = 1 });
            Check(!inventory.Payload.TryGetProperty("imageScopeSupported", out _) && !await fixture.Settle() &&
                fixture.Relay.Calls.Count == 0 && fixture.Relay.List.Length == 0 &&
                (status is null ? fixture.Relay.KeyReads == 0 : fixture.Relay.KeyReads > 0),
                "A missing or forbidden SCM key disables the inventory flag and prevents list sync.");
            var keyReads = fixture.Relay.KeyReads;
            Check(await fixture.Publish() == HangarPublicationOutcome.Complete && fixture.Relay.Published.Order(StringComparer.Ordinal).SequenceEqual(fixture.Ids.Order(StringComparer.Ordinal)) &&
                fixture.Relay.KeyReads == keyReads, "Japan publishes local IDs without consulting the key endpoint.");
        }
    }

    /// <summary>Someone who never used the setting gets no new fields in the local file from the session merge.</summary>
    internal static async Task NeverUsedSettingLeavesTheFileUntouched()
    {
        using var fixture = new Fixture();
        var path = Directory.GetFiles(Path.Combine(fixture.Root, "hangar-local-v1"), "*.json").Single();
        var before = File.ReadAllBytes(path);
        await fixture.ReadHangar();
        Check(fixture.Relay.Calls.Contains("GET") && before.SequenceEqual(File.ReadAllBytes(path)),
            "The session merge read the list and left the file byte-for-byte unchanged.");
    }

    /// <summary>
    /// The backup has no scope: a restored computer reads the relay list on its first hangar read. When the relay
    /// cannot be read, the local hangar stays exactly as it is.
    /// </summary>
    internal static async Task RestoreReadsTheRelayListAndKeepsLocalWhenUnreadable()
    {
        using var a = new Fixture(ThreeShips);
        Response(await a.Set(a.Ids[0], "catalog"), "catalog", "done");
        using var b = new Fixture(a);
        Check(b.Catalog.Length == 0, "The backup restores no scope.");
        await b.ReadHangar();
        Check(b.Catalog.SequenceEqual([a.Ids[0]]) && b.Changes == 1, "The first hangar read applies the relay list.");
        var directory = Path.Combine(b.Root, "hangar-local-v1");
        var before = Directory.GetFiles(directory, "*.json").Order(StringComparer.Ordinal)
            .ToDictionary(path => path, File.ReadAllBytes, StringComparer.Ordinal);
        Check(before.Count == 2, "The restored scope has both primary and extension files.");
        a.Relay.Calls.Clear();
        await b.ReadHangar();
        Check(a.Relay.Calls.Count == 0, "Later reads in the same session do not ask the relay again.");

        foreach (var failure in new[] { "offline", "missing" })
        {
            b.Reopen();
            a.Relay.Failure = failure;
            await b.ReadHangar();
            Check(b.Catalog.SequenceEqual([a.Ids[0]]) &&
                Directory.GetFiles(directory, "*.json").Order(StringComparer.Ordinal).SequenceEqual(before.Keys) &&
                before.All(file => file.Value.SequenceEqual(File.ReadAllBytes(file.Key))),
                "An unreadable relay (" + failure + ") leaves the local hangar unchanged.");
        }
        a.Relay.Failure = "";
        b.Reopen();
        a.Relay.List = [];
        await b.ReadHangar();
        Check(b.Catalog.Length == 0, "A list emptied on another computer clears the choice here on the next session.");
    }

    private static string Hash<T>(T value) => Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(value)));

    private static void Response(BridgeEnvelope response, string? scope, string sync) =>
        Check(response.Error is null && response.Payload.GetProperty("schemaVersion").GetInt32() == 1 &&
            response.Payload.GetProperty("imageScope").GetString() == scope &&
            response.Payload.GetProperty("sync").GetString() == sync &&
            response.Payload.TryGetProperty("revision", out var revision) && revision.GetInt64() > 0,
            "Expected bridge response " + scope + "/" + sync + " with the new local revision");

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }

    private sealed class Fixture : IDisposable
    {
        internal const string MediaOwner = "fixture-owner";
        internal const string TargetMedia = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        internal const string OtherMedia = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        internal static readonly CollectedHangarShip[] Observed =
            [new("synthetic-1", 0, "Test Ship", "Test Builder", null), new("synthetic-2", 0, "Test Ship", "Test Builder", null)];
        private static readonly Uri Japan = new("https://japan.example.invalid/");
        private readonly LegacyPasswordLoginClient? _legacyLogin;
        private ScmAccountBridgeHost? _host;
        private HttpMessageHandler? _scmTransport;
        private HangarReaderDispatcher _reader = null!;
        private HangarImageScopeSync _sync = null!;
        internal string Root { get; } = Directory.CreateTempSubdirectory("sb-image-scope-").FullName;
        internal HangarAccountIdentity Owner { get; }
        internal LocalHangarStore Store { get; private set; }
        internal RelayHandler Relay { get; }
        internal string ShipId { get; }
        internal int Changes;
        internal bool NoKey;
        internal bool? Supported = true;
        internal readonly List<string> Forgotten = [];
        internal LocalHangarSnapshot Snapshot => Store.Read(Owner.Account);
        internal string[] Ids => Snapshot.Ships.Select(ship => ship.Id).ToArray();
        internal static readonly ShipKeySecret Secret = new(Enumerable.Range(1, 32).Select(i => (byte)i).ToArray());
        /// <summary>The stable key used in the Hong Kong list.</summary>
        internal string Key(string localId) => CurrentSecret.Map(Snapshot).LocalToKey[localId];
        internal ShipKeySecret CurrentSecret = Secret;
        internal string[] Catalog => Snapshot.Ships.Where(ship => ship.ImageScope == "catalog").Select(ship => ship.Id).ToArray();

        internal Fixture(CollectedHangarShip[]? observed = null, bool legacy = false)
        {
            if (legacy) _legacyLogin = new LegacyPasswordLoginClient(Japan, null!, new RejectLogin());
            Owner = new(new("development", _legacyLogin?.AuthorityId ?? "fixture-issuer", "fixture-subject"), 7,
                new(ScmGameIdentityStatus.Verified, "Pilot_Alpha", "pilot_alpha"));
            Store = new(Root);
            var seeded = Store.Save(Owner.Account, 0, "seed", observed ?? Observed, false, false);
            ShipId = seeded.Ships[0].Id;
            Relay = new(ShipId, seeded.Ships[1].Id, () => CurrentSecret);
            Reopen();
        }

        /// <summary>A second computer of the same account, restored from the first one's backup (same IDs).</summary>
        internal Fixture(Fixture first)
        {
            Owner = first.Owner;
            Store = new(Root);
            using var backup = JsonDocument.Parse(HangarArchive.Serialize(HangarArchive.FromSnapshot(first.Snapshot)));
            Check(Store.RestoreFromArchive(Owner.Account, HangarArchive.Parse(backup.RootElement), "restore") is not null,
                "Second computer restored from the backup.");
            ShipId = first.ShipId;
            Relay = first.Relay;
            Reopen();
        }

        internal Task<BridgeEnvelope> Set(string shipId, string scope) => Send("imageScope", new
        {
            schemaVersion = 1, shipId, scope, expectedRevision = Snapshot.Revision, operationId = Guid.NewGuid().ToString("N")
        });

        /// <summary>The first hangar read of a session, then waits for the merge it starts.</summary>
        internal async Task ReadHangar()
        {
            Check((await Send("inventory", new { schemaVersion = 1 })).Error is null, "Inventory read failed.");
            await Settle();
        }

        internal void Reopen()
        {
            CloseSession();
            Store = new(Root);
            _scmTransport = new Forward(Relay);
            var media = new HangarMediaClient(Japan, new Forward(Relay));
            var communities = new CommunityClient(Japan, new Forward(Relay));
            var oauth = new OAuthPkceClient(new ScmHttpClient(_scmTransport), new HangarStableKeyTests.NoVault(), HangarStableKeyTests.Options());
            var compatibility = new CompatibleOwner();
            var host = _host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Root), Owner.Account.Environment, () => null,
                initialSession: _legacyLogin is null ? HangarStableKeyTests.Session() : null, initialGeneration: Owner.Generation,
                communities: communities, compatibilityReader: new S2CompatibilityReader(compatibility, compatibility),
                legacyPasswordLogin: _legacyLogin, hangarMedia: media);
            if (_legacyLogin is not null)
                typeof(ScmAccountBridgeHost).GetField("_legacySession", BindingFlags.Instance | BindingFlags.NonPublic)!
                    .SetValue(host, new LegacyMigrationCredential(Owner.Account.Subject, null, "legacy-fixture", DateTimeOffset.UtcNow));
            host.ConfigureShipKeys(new ShipKeyStore(Root));
            var privacy = new LocalPrivacyStore(Root);
            var settings = privacy.Read(Owner.Account);
            if (settings.Revision == 0)
            {
                settings = privacy.Save(Owner.Account, 0, Guid.NewGuid().ToString("N"),
                    new(true, new(0, false, false, []), new(PlayerSharedStateFields.Presence, true)), () => true);
                privacy.SetPublicationConsent(Owner.Account, settings.Revision, true, () => true);
            }
            host.ConfigureSharedPublicationAuthorization((owner, generation) =>
                    owner == Owner.Account && generation == Owner.Generation, (_, _) => false, privacy);
            host.ConfigureHangarSharingSource(_ => Snapshot);
            _reader = new(() => Owner, Store)
            {
                ImageScopeSupported = owner => Supported ?? host.HasShipKey(owner),
                CatalogImageChosen = (_, ship) => Forgotten.Add(ship)
            };
            _sync = new(Store, () => Owner, (owner, token) => NoKey
                    ? Task.FromException<ShipKeySecret>(new AccountBridgeHostException(ShipKeyGate.UnavailableCode, retryable: true))
                    : host.RequireShipKeyAsync(owner, token), host.SyncHangarImageScopeAsync, _ => Changes++);
        }

        internal Task<HangarPublicationOutcome> Publish() =>
            _host!.UpdateSharedHangarAfterSaveAsync(Owner.Account, Owner.Generation, Snapshot.Revision, default);

        // Waits for a background retry started by a non-imageScope write: the sync gate is
        // taken synchronously by that call, so this returns after it finishes.
        internal Task<bool> Settle() => _sync.TrySyncAsync(Owner, default);

        internal async Task<BridgeEnvelope> Send(string action, object body) =>
            (await _reader.DispatchAsync(BridgeEnvelope.Request("hangarReader." + action, Guid.NewGuid().ToString("N"),
                Owner.Generation, body, Owner.Account), _sync, default)).Response;

        internal Task<BridgeEnvelope> Set(string scope) => Send("imageScope", new
        {
            schemaVersion = 1, shipId = ShipId, scope, expectedRevision = Snapshot.Revision, operationId = Guid.NewGuid().ToString("N")
        });

        internal async Task<BridgeEnvelope> SaveInventory()
        {
            using var source = new HangarLockedScanTests.Harness();
            var begin = await Send("begin", new { schemaVersion = 1 });
            var operation = begin.Payload.GetProperty("operationId").GetString();
            async Task Observe(string action, System.Text.Json.Nodes.JsonObject body)
            {
                body["schemaVersion"] = 1;
                body["operationId"] = operation;
                Check((await Send(action, body)).Error is null, "Synthetic scan observation failed.");
            }
            await Observe("verify", source.Initial());
            foreach (var (page, document) in new[] { (1, 1), (1, 1), (2, 2), (2, 2), (1, 3), (1, 3) })
                await Observe("observe", source.Page(page, document));
            return await Send("save", new { schemaVersion = 1, operationId = operation, expectedRevision = Snapshot.Revision, confirmEmpty = false });
        }

        internal static ShipMediaSummaryContract Media(string instance, string id, string code) =>
            new(id, instance, code, "Test Ship", MediaOwner, "", "image/png", 1, 1, 1, DateTimeOffset.UnixEpoch);

        private void CloseSession()
        {
            _reader?.Dispose();
            _host?.Dispose();
            _scmTransport?.Dispose();
        }

        public void Dispose()
        {
            CloseSession();
            Directory.Delete(Root, true);
        }
    }

    private sealed class CompatibleOwner : IAccountCompatibilityCoordinator, ILegacyRelayAccountPort
    {
        public Task<AccountBridgeCompatibilityProjection> ReadAsync(ScmOAuthSession session, CancellationToken token) =>
            Task.FromResult(new AccountBridgeCompatibilityProjection("linked", "ready", false, true, [], Fixture.MediaOwner));

        public Task<LegacyRelayAccessState> EstablishAsync(ScmOAuthSession session, string expectedLegacyAccountId, CancellationToken token) =>
            Task.FromResult(LegacyRelayAccessState.Ready);

        public Task<AccountBridgeCompatibilityProjection> LinkExistingAsync(ScmOAuthSession session,
            LegacyIdentityLinkPasswordCredential? credential, CancellationToken token) => throw new NotSupportedException();

        public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(ScmOAuthSession session,
            CancellationToken token) => throw new NotSupportedException();

        public Task<LegacyRelayProfileReadResult> ReadOwnProfileAsync(ScmOAuthSession session,
            string expectedLegacyAccountId, CancellationToken token) => throw new NotSupportedException();

        public void Reset() { }
    }

    private sealed class RejectLogin : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new InvalidOperationException("The installed legacy fixture does not make login requests.");
    }

    /// <summary>Lets a second client use the same fixture relay without owning (disposing) it.</summary>
    private sealed class Forward(RelayHandler relay) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            relay.Handle(request, token);
    }

    private sealed class RelayHandler(string target, string other, Func<ShipKeySecret> currentKey) : HttpMessageHandler
    {
        /// <summary>Runs once before the next PUT is handled: another computer writing in between.</summary>
        internal Func<Task>? BeforePut;

        internal Task<HttpResponseMessage> Handle(HttpRequestMessage request, CancellationToken token) => SendAsync(request, token);

        internal readonly List<string> Calls = [];
        internal readonly List<long> ExpectedRevisions = [];
        internal readonly List<string> Deleted = [];
        internal string Failure = "";
        internal long Revision;
        internal string[] List = [];
        internal string[] Published = [];
        internal HttpStatusCode KeyStatus = HttpStatusCode.OK;
        internal int KeyReads, JapanRequests;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/app-api/starbridge/v1/ship-key")
            {
                Check(request.Method == HttpMethod.Get && request.RequestUri.Host == "resource.example.invalid" &&
                    request.Headers.Authorization?.Parameter == "fixture", "Hong Kong issues keys with the SCM bearer.");
                KeyReads++;
                return KeyStatus == HttpStatusCode.OK
                    ? Json(new { schemaVersion = 1, key = Convert.ToBase64String(currentKey().Key) })
                    : new HttpResponseMessage(KeyStatus);
            }
            if (path == "/app-api/starbridge/v1/ship-image-scope")
            {
                Check(request.RequestUri.Host == "resource.example.invalid" && request.Headers.Authorization?.Parameter == "fixture",
                    "Hong Kong owns the image scope list.");
                Calls.Add(request.Method.Method);
                if (Failure == "forbidden") return new(HttpStatusCode.Forbidden);
                if (Failure == "missing") return new(HttpStatusCode.NotFound);
                if (Failure == "offline") throw new HttpRequestException("Fixture outage.");
                if (request.Method == HttpMethod.Get) return Json(new { schemaVersion = 1, revision = Revision, catalogImageOnlyInstanceIds = List });
                Check(request.Method == HttpMethod.Put, "Unexpected image-scope method.");
                if (BeforePut is { } before) { BeforePut = null; await before(); }
                using var body = JsonDocument.Parse(await request.Content!.ReadAsByteArrayAsync(token));
                var payload = body.RootElement;
                Check(payload.EnumerateObject().Select(p => p.Name).SequenceEqual(["schemaVersion", "revision", "catalogImageOnlyInstanceIds"]) &&
                    payload.GetProperty("schemaVersion").GetInt32() == 1, "Relay PUT has the exact schema.");
                var expected = payload.GetProperty("revision").GetInt64();
                ExpectedRevisions.Add(expected);
                if (expected != Revision || Failure == "conflict") return new(HttpStatusCode.Conflict);
                List = payload.GetProperty("catalogImageOnlyInstanceIds").Deserialize<string[]>()!;
                ++Revision;
                // The relay took the list but the reply never arrived.
                if (Failure == "afterput") return new(HttpStatusCode.ServiceUnavailable);
                return Json(new { schemaVersion = 1, revision = Revision, catalogImageOnlyInstanceIds = List });
            }
            JapanRequests++;
            Check(request.RequestUri.Host == "japan.example.invalid" &&
                request.Headers.Authorization?.Parameter is "fixture" or "legacy-fixture", "Japan handles publication and media.");
            var consent = new { schemaVersion = 1, version = new string('a', 64), usesExplicitTargets = true, selectedCodes = new[] { "A" } };
            if (request.Method == HttpMethod.Get && path == "/api/fleets/hangar-sharing") return Json(consent);
            if (request.Method == HttpMethod.Put && path == "/api/fleets/hangar-sharing/publish")
            {
                using var body = JsonDocument.Parse(await request.Content!.ReadAsByteArrayAsync(token));
                Published = body.RootElement.GetProperty("ships").EnumerateArray()
                    .Select(ship => ship.GetProperty("id").GetString()!).ToArray();
                return Json(new { schemaVersion = 1, publishedShips = Published.Length,
                    sharing = consent with { version = new string('b', 64) } });
            }
            if (request.Method == HttpMethod.Get && path == "/api/ship-media/mine")
            {
                Calls.Add("mine");
                var items = new[] { Fixture.Media(target, Fixture.TargetMedia, "test"), Fixture.Media(other, Fixture.OtherMedia, "test") };
                return Json(new ShipMediaCatalogContract(items.Where(row => !Deleted.Contains(row.MediaId)).ToArray(), DateTimeOffset.UnixEpoch));
            }
            var deleted = path["/api/ship-media/".Length..];
            Check(request.Method == HttpMethod.Delete && path.StartsWith("/api/ship-media/", StringComparison.Ordinal) &&
                deleted is Fixture.TargetMedia or Fixture.OtherMedia, "Delete must target a fixture instance's media.");
            Calls.Add("delete");
            if (Failure == "delete") return new(HttpStatusCode.ServiceUnavailable);
            Deleted.Add(deleted);
            return new(HttpStatusCode.NoContent);
        }

        private static HttpResponseMessage Json(object body) => new(HttpStatusCode.OK) { Content = JsonContent.Create(body) };
    }
}
