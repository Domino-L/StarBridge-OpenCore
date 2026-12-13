using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;
using OldStore = StarBridge.HostRuntime.Hangar.Rollback073.Rollback073LocalHangarStore;
using OldShip = StarBridge.HostRuntime.Hangar.Rollback073.LocalHangarShip;

internal static class HangarRollback073Tests
{
    internal static Task Writes073Format()
    {
        using var fixture = new Fixture();
        var snapshot = fixture.Seed();
        var old = fixture.Old.Read(Fixture.Owner);
        Check(old.Revision == snapshot.Revision && old.Ships.Select(ship => ship.Id)
            .SequenceEqual(snapshot.Ships.Select(ship => ship.Id)), "0.7.3 reads the complete inventory.");
        Check(old.Ships[0] is { IsFavorite: true, Nickname: "First ship", Notes: "Local note" },
            "0.7.3 reads favorite, nickname and notes.");
        Check(fixture.Work() is { RelayRevision: 7, Dirty: true } work &&
            work.Intents.Count == 2 && work.DeleteIds.Length == 2 && work.MergedKeys.Count == 1,
            "0.7.4 reopens the pending work.");
        AssertSplit(fixture);
        return Task.CompletedTask;
    }

    internal static Task MigratesInlineFields()
    {
        using var fixture = new Fixture();
        var before = fixture.Seed();
        var work = fixture.Work();
        using var main = JsonDocument.Parse(File.ReadAllBytes(fixture.PathToMain));
        var legacy = new {
            Snapshot = before,
            ExpectedRevision = before.Revision - 1,
            RequestHash = main.RootElement.GetProperty("Data").GetProperty("RequestHash").GetString(),
            PendingImageScopeDeletes = work.DeleteIds,
            ImageScopeIntents = work.Intents,
            ImageScopeRelayRevision = work.RelayRevision,
            ImageScopeKeys = work.MergedKeys
        };
        var integrity = Hash(new { SchemaVersion = 1, OwnerHash = Fixture.OwnerHash, Data = legacy });
        var inline = JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion = 1, OwnerHash = Fixture.OwnerHash, Data = legacy, Integrity = integrity });
        File.Delete(fixture.PathToExtension);
        File.WriteAllBytes(fixture.PathToMain, inline);

        using (new FileStream(fixture.PathToMain + ".lock", FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            Check(Json(fixture.Store.Read(Fixture.Owner)) == Json(before), "A busy migration still returns the inline snapshot.");
            Check(File.ReadAllBytes(fixture.PathToMain).SequenceEqual(inline) && !File.Exists(fixture.PathToExtension),
                "A busy migration leaves the original file in place.");
        }
        Check(Json(fixture.Store.Read(Fixture.Owner)) == Json(before), "Migration returns the same snapshot.");
        Check(Json(new LocalHangarStore(fixture.Root).Read(Fixture.Owner)) == Json(before),
            "A fresh store recovers every migrated ship field.");
        var after = fixture.Work();
        Check(after.DeleteIds.SequenceEqual(work.DeleteIds) && Json(after.Intents) == Json(work.Intents) &&
            after.RelayRevision == work.RelayRevision && Json(after.MergedKeys) == Json(work.MergedKeys),
            "Migration preserves all four sync fields.");
        AssertSplit(fixture);
        Check(fixture.Old.Read(Fixture.Owner).Revision == before.Revision, "0.7.3 reads the migrated main file.");
        return Task.CompletedTask;
    }

    internal static Task ReopensAfter073Write()
    {
        using var fixture = new Fixture();
        var saved = fixture.Seed();
        fixture.ReplaceSecondShip();
        var snapshot = fixture.Store.Read(Fixture.Owner);
        Check(snapshot.Revision == saved.Revision + 1 && snapshot.Ships.Count == 2, "0.7.4 opens a rewritten main file.");
        Check(snapshot.Ships[0] == saved.Ships[0] with { Nickname = "Changed in 0.7.3" },
            "Surviving ID recovers its own extension and retains the new nickname.");
        Check(snapshot.Ships.All(ship => ship.Id != saved.Ships[1].Id) &&
            snapshot.Ships[1] is { Title: "Replacement", OfficialName: null, ImageScope: null },
            "The replacement does not inherit the removed ship's facts.");
        return Task.CompletedTask;
    }

    internal static async Task RetriesPendingWorkAfter073Write()
    {
        using var fixture = new Fixture();
        var snapshot = fixture.Seed();
        var removed = snapshot.Ships[1].Id;
        var retained = snapshot.Ships[0].Id;
        var keys = fixture.TestKey.Map(snapshot).LocalToKey;
        fixture.ReplaceSecondShip();
        var work = fixture.Work();
        Check(work.DeleteIds.ToHashSet().SetEquals([removed, retained]) &&
            work.Intents.Count == 2 && work.Intents[removed] == "catalog" && work.Intents[retained] == "catalog" &&
            work.RelayRevision == 7 && work.MergedKeys[removed] == keys[removed], "The 0.7.3 write preserves unconfirmed work.");

        // This fake transports only local work for the fixed test account.
        var identity = new HangarAccountIdentity(Fixture.Owner, 0, Identity: null!);
        var calls = 0;
        var media = new List<string> { removed, keys[removed], retained, keys[retained] };
        string[] relay = [keys[removed]];
        var sync = new HangarImageScopeSync(fixture.Store, () => identity,
            (_, _) => Task.FromResult(fixture.TestKey),
            (_, outgoing, current, _) =>
            {
                current();
                Check(outgoing.Dirty && outgoing.RelayRevision == 7 && outgoing.Intents.Count == 1 &&
                    outgoing.Intents[keys[retained]] == "catalog", "The surviving ship's intent reaches the relay.");
                Check(outgoing.RemoveIds.SequenceEqual([removed]) &&
                    outgoing.DeleteInstanceIds.Order(StringComparer.Ordinal)
                        .SequenceEqual(new[] { removed, retained, keys[retained] }.Order(StringComparer.Ordinal)),
                    "The replacement's current stable key must not enter either cleanup array.");
                if (++calls == 1) throw new IOException("Synthetic unconfirmed merge");
                media.RemoveAll(id => outgoing.DeleteInstanceIds.Contains(id));
                relay = outgoing.Merge(relay, 7);
                return Task.FromResult(new LocalHangarStore.ImageScopeRemote(8, relay));
            });
        Check(!await sync.TrySyncAsync(identity, default) && fixture.Work().Dirty &&
            fixture.Work().Intents.Count == 2 && fixture.Work().DeleteIds.Length == 2, "Failed sync keeps the queue.");
        Check(await sync.TrySyncAsync(identity, default) && calls == 2, "The queued work is sent again and confirmed.");
        var confirmed = fixture.Work();
        Check(!confirmed.Dirty && confirmed.Intents.Count == 0 && confirmed.DeleteIds.Length == 0 &&
            confirmed.RelayRevision == 8, "Confirmation clears the completed work.");
        var replacement = confirmed.Snapshot.Ships.Single(ship => ship.PledgeKey == "pledge-2");
        Check(replacement.Id != removed && confirmed.MergedKeys[replacement.Id] == keys[removed] &&
            media.SequenceEqual([keys[removed]]) && relay.Contains(keys[removed]),
            "The replacement retains its media and relay list entry.");
        Check(fixture.Old.Read(Fixture.Owner).Ships.Count == 2, "0.7.3 still reads after confirmation.");
    }

    internal static Task RetiredCatalogIntent() => RetiredWork("catalog", pendingOnly: false);
    internal static Task RetiredOwnIntent() => RetiredWork("own", pendingOnly: false);
    internal static Task RetiredPendingDelete() => RetiredWork("catalog", pendingOnly: true);
    internal static Task RetiredCatalogWithoutKey() => RetiredWork("catalog", pendingOnly: false, knownKey: false);

    private static async Task RetiredWork(string scope, bool pendingOnly, bool knownKey = true)
    {
        using var fixture = new Fixture();
        var saved = fixture.Store.Save(Fixture.Owner, 0, "scan",
            [new("retired", 0, "Retired", null, null), new("retained", 0, "Retained", null, null)], false, false);
        var retired = saved.Ships[0].Id;
        var stable = fixture.TestKey.Map(saved).LocalToKey[retired];
        fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "scope", retired, scope, () => true,
            knownKey ? snapshot => fixture.TestKey.Map(snapshot).LocalToKey[retired] : null);
        var enqueued = fixture.Work();
        Check(enqueued.MergedKeys.Count == 0 && enqueued.IntentKeys.Count == (knownKey ? 1 : 0) &&
            (!knownKey || enqueued.IntentKeys[retired] == stable), "The publishing key is persisted at enqueue, before any catalog confirmation.");

        fixture.AmendSidecar(envelope =>
        {
            var latest = envelope["data"]!["latest"]!;
            latest["imageScopeRelayRevision"] = 7;
            if (pendingOnly) latest["imageScopeIntents"] = null;
            else latest["pendingImageScopeDeletes"] = null;
        });
        var old = fixture.Old.Read(Fixture.Owner);
        fixture.Old.ReplaceInventory(Fixture.Owner, [old.Ships[1]]);
        var work = fixture.Work();
        Check(work.Intents.Count == (pendingOnly ? 0 : 1) && work.DeleteIds.Length == (pendingOnly ? 1 : 0),
            "Only the work under test survives the rollback.");

        var requested = 0;
        var deleteRequests = 0;
        LocalHangarStore.ImageScopeKeyedWork? sent = null;
        string[] relay = [stable];
        var media = new List<string> { stable };
        var identity = new HangarAccountIdentity(Fixture.Owner, 0, Identity: null!);
        var sync = new HangarImageScopeSync(new LocalHangarStore(fixture.Root), () => identity,
            (_, _) => Task.FromResult(fixture.TestKey), (_, outgoing, current, _) =>
            {
                current();
                requested++;
                sent = outgoing;
                if (outgoing.DeleteInstanceIds.Length != 0)
                {
                    deleteRequests++;
                    media.RemoveAll(id => outgoing.DeleteInstanceIds.Contains(id));
                }
                relay = outgoing.Merge(relay, 7);
                return Task.FromResult(new LocalHangarStore.ImageScopeRemote(8, relay));
            });
        var synced = await sync.TrySyncAsync(identity, default);
        string[] expectedRemoves = knownKey && !pendingOnly ? [retired, stable] : [];
        string[] expectedDeletes = knownKey && scope == "catalog" ? [retired, stable] : [];
        Check(sent?.RemoveIds.SequenceEqual(expectedRemoves) == true, "The relay removal array matches exactly.");
        Check(sent?.DeleteInstanceIds.SequenceEqual(expectedDeletes) == true, "The media deletion array matches exactly.");
        Check(synced == knownKey, "Only work with known targets is confirmed.");
        Check(requested == 1 && deleteRequests == (knownKey && scope == "catalog" ? 1 : 0), "Unexpected request count.");
        var confirmed = fixture.Work();
        Check(confirmed.RelayRevision == 8 && confirmed.Dirty == !knownKey &&
            confirmed.Intents.Count == (knownKey ? 0 : 1) && confirmed.DeleteIds.Length == 0 &&
            confirmed.IntentKeys.Count == 0, "Only confirmed work leaves the queue.");
        Check(relay.SequenceEqual(knownKey && !pendingOnly ? [] : [stable]) &&
            media.SequenceEqual(knownKey && scope == "catalog" ? [] : [stable]),
            "The fake relay and media store retain exactly the expected entries.");
        if (knownKey)
            Check(await sync.TrySyncAsync(identity, default) && requested == 1, "Confirmation prevents a duplicate request.");
    }

    internal static async Task UnmarkedWithdrawalSurvives073Write()
    {
        using var fixture = new Fixture();
        var saved = fixture.Seed();
        var id = saved.Ships[0].Id;
        var key = fixture.TestKey.Map(saved).LocalToKey[id];
        var own = fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "withdraw", id, "own", () => true);
        // Simulate the persisted state after the primary replace succeeds and the marker write fails.
        fixture.AmendSidecar(envelope => envelope["data"]!["committed"] = false);
        Check(fixture.Old.Read(Fixture.Owner).Revision == own.Revision && fixture.Work().Intents[id] == "own" &&
            !fixture.Work().DeleteIds.Contains(id), "The matching primary records the withdrawal.");
        var old = fixture.Old.Read(Fixture.Owner);
        fixture.Old.ReplaceInventory(Fixture.Owner,
            [old.Ships[0] with { IsFavorite = !old.Ships[0].IsFavorite }, old.Ships[1]]);

        var identity = new HangarAccountIdentity(Fixture.Owner, 0, Identity: null!);
        var store = new LocalHangarStore(fixture.Root);
        var calls = 0;
        LocalHangarStore.ImageScopeKeyedWork? sent = null;
        var sync = new HangarImageScopeSync(store, () => identity,
            (_, _) => Task.FromResult(fixture.TestKey), (_, outgoing, current, _) =>
            {
                current();
                calls++;
                sent = outgoing;
                return Task.FromResult(new LocalHangarStore.ImageScopeRemote(8, []));
            });
        Check(!await sync.TrySyncAsync(identity, default) && calls == 1, "The ambiguous queue stays deferred.");
        Check(sent is not null && !sent.DeleteInstanceIds.Contains(id) && !sent.DeleteInstanceIds.Contains(key) &&
            !sent.RemoveIds.Contains(id) && !sent.RemoveIds.Contains(key) &&
            !sent.Intents.ContainsKey(key) && !sent.CatalogKeys.Contains(key),
            "Uncertain catalog work must not reach the relay or media client.");
        Check(fixture.Work().ReviewIds.Contains(id) && fixture.Work().DeleteIds.Contains(id),
            "The pending work is preserved for a later explicit choice.");
        var current = store.Read(Fixture.Owner);
        Check(current.Ships[0].Id == id && current.Ships[0].IsFavorite != old.Ships[0].IsFavorite,
            "The 0.7.3 favorite edit survives.");
        var reselected = store.SetImageScope(Fixture.Owner, current.Revision, "reselect", id, "own", () => true);
        Check(reselected.Ships[0].ImageScope is null && !fixture.Work().ReviewIds.Contains(id) &&
            !fixture.Work().DeleteIds.Contains(id) && fixture.Work().Intents[id] == "own" &&
            fixture.Work().ReviewIds.Contains(saved.Ships[1].Id),
            "An explicit scope choice resolves only that ship's deferred work.");
    }

    internal static Task UnmarkedCatalogKeepsLatestOnlyWork()
    {
        using var fixture = new Fixture();
        var saved = fixture.Store.Save(Fixture.Owner, 0, "scan",
            [new("retained", 0, "Retained", null, null)], false, false);
        var id = saved.Ships[0].Id;
        fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "catalog", id, "catalog", () => true);
        fixture.AmendSidecar(envelope => envelope["data"]!["committed"] = false);
        var old = fixture.Old.Read(Fixture.Owner);
        fixture.Old.ReplaceInventory(Fixture.Owner, [old.Ships[0] with { IsFavorite = true }]);

        var work = fixture.Work();
        var keyed = HangarImageScopeSync.Keyed(work, fixture.TestKey.Map(work.Snapshot));
        Check(work.Intents[id] == "catalog" && work.DeleteIds.SequenceEqual([id]) && work.ReviewIds.SequenceEqual([id]),
            "Work present only in the staged version waits for review.");
        Check(keyed.Intents.Count == 0 && keyed.CatalogKeys.Length == 0 &&
            keyed.RemoveIds.Length == 0 && keyed.DeleteInstanceIds.Length == 0,
            "A staged-only ambiguous choice sends no actions.");
        return Task.CompletedTask;
    }

    internal static Task RetriesMismatchedReadAfterTwoWrites()
    {
        using var fixture = new Fixture();
        var saved = fixture.Seed();
        var id = saved.Ships[0].Id;
        var writer = new LocalHangarStore(fixture.Root);
        var reads = 0;
        fixture.Store.BeforeReadExtensions = () =>
        {
            if (++reads != 1) return;
            var details = writer.SavePersonalData(Fixture.Owner, saved.Revision, "concurrent-detail", id, "New nickname", null);
            writer.SetImageScope(Fixture.Owner, details.Revision, "concurrent-scope", id, "own", () => true);
        };
        var result = fixture.Store.Read(Fixture.Owner);
        Check(reads == 2 && result.Revision == saved.Revision + 2 &&
            result.Ships[0] is { Nickname: "New nickname", ImageScope: null },
            "After two writes between reads, both parts come from the same latest version.");
        return Task.CompletedTask;
    }

    internal static Task RepairsUnmarkedCommitOnLockedRetry()
    {
        using var fixture = new Fixture();
        var saved = fixture.Seed();
        var id = saved.Ships[0].Id;
        fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "withdraw", id, "own", () => true);
        fixture.AmendSidecar(envelope => envelope["data"]!["committed"] = false);
        fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "withdraw", id, "own", () => true);
        var after = JsonNode.Parse(File.ReadAllText(fixture.PathToExtension))!;
        Check(after["data"]!["committed"]!.GetValue<bool>(), "Even an idempotent locked write repairs a matching marker.");
        fixture.ReplaceSecondShip();
        Check(fixture.Work().Intents[id] == "own" && !fixture.Work().DeleteIds.Contains(id) &&
            fixture.Work().ReviewIds.Length == 0, "The repaired marker keeps the withdrawal authoritative after a rewrite.");
        return Task.CompletedTask;
    }

    internal static Task InterruptedCommitKeepsPreviousWork()
    {
        using var fixture = new Fixture();
        var saved = fixture.Seed();
        var id = saved.Ships[0].Id;
        bool BeforeMain()
        {
            using var extension = JsonDocument.Parse(File.ReadAllBytes(fixture.PathToExtension));
            return extension.RootElement.GetProperty("data").GetProperty("committed").GetBoolean();
        }
        try
        {
            fixture.Store.SetImageScope(Fixture.Owner, saved.Revision, "interrupted-own", id, "own", BeforeMain);
            throw new InvalidOperationException("Expected the staged write to fail before replacing the primary file.");
        }
        catch (LocalHangarStoreException error) when (error.Code == "hangar.account_changed") { }

        Check(fixture.Old.Read(Fixture.Owner).Revision == saved.Revision &&
            fixture.Store.Read(Fixture.Owner).Ships[0].ImageScope == "catalog" && fixture.Work().Intents[id] == "catalog",
            "The previous primary still selects its own extension.");
        fixture.ReplaceSecondShip();
        Check(fixture.Store.Read(Fixture.Owner).Ships[0].ImageScope == "catalog" &&
            fixture.Work().Intents[id] == "catalog" && fixture.Work().ReviewIds.Contains(id),
            "A subsequent old writer preserves the prior extension and pauses the newly ambiguous work.");
        return Task.CompletedTask;
    }

    internal static Task IgnoresInvalidSidecar()
    {
        using var fixture = new Fixture();
        var snapshot = fixture.Seed();
        var original = File.ReadAllText(fixture.PathToExtension);
        foreach (var mutation in new Action<JsonObject>[] {
            envelope => envelope["data"]!["latest"]!["ships"]![snapshot.Ships[0].Id]!["officialName"] = "Tampered",
            envelope => envelope["integrity"] = new string('0', 64),
            envelope => {
                var otherOwner = new string('1', 64);
                envelope["ownerHash"] = otherOwner;
                envelope["integrity"] = Hash(new { schemaVersion = 1, ownerHash = otherOwner, data = envelope["data"] });
            }
        })
        {
            var envelope = JsonNode.Parse(original)!.AsObject();
            mutation(envelope);
            File.WriteAllText(fixture.PathToExtension, envelope.ToJsonString());
            var read = fixture.Store.Read(Fixture.Owner);
            Check(read.Revision == snapshot.Revision && read.Ships[0] is { IsFavorite: true, Nickname: "First ship", Notes: "Local note" } &&
                read.Ships.All(ship => ship.OfficialName is null && ship.ImageScope is null), "Invalid extension leaves the 0.7.3 inventory readable.");
            Check(fixture.Work() is { Dirty: false, RelayRevision: null, MergedKeys.Count: 0 }, "Invalid extension contributes no sync work.");
        }
        return Task.CompletedTask;
    }

    private static void AssertSplit(Fixture fixture)
    {
        var main = File.ReadAllText(fixture.PathToMain);
        var extension = File.ReadAllText(fixture.PathToExtension);
        string[] names = ["officialName", "imageScope", "pendingImageScopeDeletes", "imageScopeIntents", "imageScopeRelayRevision", "imageScopeKeys"];
        foreach (var name in names)
            Check(!main.Contains($"\"{name}\"", StringComparison.OrdinalIgnoreCase) &&
                extension.Contains($"\"{name}\"", StringComparison.Ordinal), "Expected only in the sidecar: " + name);
    }

    private static string Json<T>(T value) => JsonSerializer.Serialize(value);
    private static string Hash<T>(T value) => Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(value)));
    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Fixture : IDisposable
    {
        internal static readonly BridgeAccountContext Owner = new("test", "https://authority.invalid", "rollback-owner");
        internal static string OwnerHash => Hash(new[] { Owner.Environment, Owner.Authority, Owner.Subject });
        internal string Root { get; } = Path.Combine(Path.GetTempPath(), "starbridge-hangar-rollback-" + Guid.NewGuid().ToString("N"));
        internal string PathToMain => Path.Combine(Root, "hangar-local-v1", OwnerHash + ".json");
        internal string PathToExtension => System.IO.Path.ChangeExtension(PathToMain, ".ext-v1.json");
        internal LocalHangarStore Store { get; }
        internal OldStore Old { get; }
        internal ShipKeySecret TestKey { get; } = new(new byte[32]);

        internal Fixture()
        {
            Store = new(Root);
            Old = new(Root);
        }

        internal LocalHangarSnapshot Seed()
        {
            var first = Store.Save(Owner, 0, "scan",
                [new("pledge-1", 0, "First model", null, null, "First Name"),
                 new("pledge-2", 0, "Second model", null, null, "Second Name")], false, false);
            var kept = first.Ships[0].Id;
            var removed = first.Ships[1].Id;
            var favorites = Store.SetFavorite(Owner, first.Revision, "favorite", kept, true);
            var details = Store.SavePersonalData(Owner, favorites.Revision, "detail", kept, "First ship", "Local note");
            var catalog = Store.SetImageScope(Owner, details.Revision, "catalog-before", removed, "catalog", () => true);
            Store.ConfirmImageScopeWork(Owner, Work(), [removed], 7, TestKey.Map(catalog).LocalToKey, () => true);
            var next = Store.SetImageScope(Owner, catalog.Revision, "catalog-again", removed, "catalog", () => true);
            return Store.SetImageScope(Owner, next.Revision, "catalog-kept", kept, "catalog", () => true);
        }

        internal LocalHangarStore.ImageScopeWork Work() => Store.ReadImageScopeWork(Owner, () => true)!;

        internal void AmendSidecar(Action<JsonObject> amend)
        {
            var envelope = JsonNode.Parse(File.ReadAllText(PathToExtension))!.AsObject();
            amend(envelope);
            envelope["integrity"] = Hash(new { schemaVersion = 1, ownerHash = OwnerHash, data = envelope["data"] });
            File.WriteAllText(PathToExtension, envelope.ToJsonString());
        }

        internal void ReplaceSecondShip()
        {
            var snapshot = Old.Read(Owner);
            Old.ReplaceInventory(Owner,
                [snapshot.Ships[0] with { Nickname = "Changed in 0.7.3" },
                 new OldShip(Guid.NewGuid().ToString("N"), "pledge-2", "Replacement", null, null, snapshot.SavedAt!.Value)]);
        }

        public void Dispose()
        {
            if (Directory.Exists(Root)) Directory.Delete(Root, recursive: true);
        }
    }
}
