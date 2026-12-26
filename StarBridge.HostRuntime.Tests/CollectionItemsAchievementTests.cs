using System.Net;
using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;

internal static partial class CityAchievementTests
{
    private sealed partial class Cloud
    {
        internal readonly List<CollectionItemsObservation> Items = [];
        internal HttpStatusCode? ItemsError;
        internal Exception? ItemsFailure;
        private readonly HashSet<string> _heldItems = [];
        public Task<CollectionItemsReceipt> ObserveCollectionItemsAsync(BridgeAccountContext owner, long generation,
            CollectionItemsObservation observation, CancellationToken token)
        {
            Require(observation.IsValid && observation.HandleHash == FirstEntryObservation.HashHandle("Pilot_A"), "item upload identity");
            Items.Add(observation);
            if (ItemsError is { } error) throw new HttpRequestException("synthetic", null, error);
            if (ItemsFailure is not null) throw ItemsFailure;
            Dictionary<string, int> Slots() => CollectionItemPolicy.Cards.Keys.ToDictionary(id => id, id => CollectionItemPolicy.Filled(id, _heldItems));
            string[] Full() => [.. Slots().Where(p => p.Value == CollectionItemPolicy.Cards[p.Key].Count).Select(p => p.Key)];
            var before = Full();
            _heldItems.UnionWith(observation.Classes);
            var full = Full();
            return Task.FromResult(new CollectionItemsReceipt(1, full.ToDictionary(id => id, _ => Now), [.. full.Except(before)],
                Slots().Where(p => p.Value > 0).ToDictionary(p => p.Key, p => p.Value)));
        }
    }

    /// <summary>
    /// The server that is live before the item route exists. Whatever it answers, every other achievement still
    /// uploads, the page reports no failed refresh, the items stay on this computer, and the wait between two tries
    /// grows. Once the route is there the same run sends them and shows the award.
    /// </summary>
    internal static async Task CollectionItemsOldServerRun()
    {
        var hash = FirstEntryObservation.HashHandle("Pilot_A");
        foreach (var (name, failure, waits) in new (string, Exception, int[])[]
        {
            ("404", new HttpRequestException("synthetic", null, HttpStatusCode.NotFound), [4, 8, 16, 30, 60, 120, 240, 300, 300]),
            ("405", new HttpRequestException("synthetic", null, HttpStatusCode.MethodNotAllowed), [4, 8, 16, 30, 60, 120, 240, 300, 300]),
            ("400", new HttpRequestException("synthetic", null, HttpStatusCode.BadRequest), [300, 300]),
            ("403", new HttpRequestException("synthetic", null, HttpStatusCode.Forbidden), [300, 300]),
            ("another body", new StarBridge.HostRuntime.Auth.ScmApiProtocolException("synthetic"), [300, 300]),
            ("500", new HttpRequestException("synthetic", null, HttpStatusCode.InternalServerError), [4, 8, 16, 30, 30]),
        })
        {
            using var h = new Harness();
            var clock = new Clock();
            var published = new HashSet<string>();
            var cloud = h.Remote;
            cloud.ItemsFailure = failure;
            using var runtime = new AchievementRuntime(new(h.Root), cloud, () => h.Current, () => null, _ => { }, clock, false,
                cityStore: new(h.Root), crashStore: new(h.Root), escapeStore: new(h.Root), collectionStore: new(h.Root),
                itemsStore: new(h.Root), confirmed: (_, snapshot, _) => published.UnionWith(snapshot.EarnedAt.Keys),
                seriesEarned: (_, id, _, _) => h.Celebrated.Add(id));
            async Task<System.Text.Json.JsonElement> Page()
            {
                var reply = await runtime.DispatchAsync(BridgeEnvelope.Request("achievements.read", Guid.NewGuid().ToString("N"), 1,
                    new { schemaVersion = 1, localRevision = 0 }, Owner), default);
                Require(reply.Response.Error is null, name + ": the page can be read");
                return reply.Response.Payload;
            }
            foreach (var item in new[] { "harvestable_sunsetberry", "harvestable_heartofthewoods", "harvestable_prota" })
                runtime.ObserveCollectionItem(new(Owner, 1, hash, item));
            runtime.ObserveCrash(new(Owner, 1, new(1, hash, "player-pilot")));
            runtime.ObserveCity(new(Owner, 1, new(1, hash, "lorville", "RequestLocationInventory")));
            await runtime.TickAsync();
            string[] usual = [JourneyAchievementPolicy.FatalCollisionId, JourneyAchievementPolicy.Id("lorville")];
            Require(cloud.Items.Count == 1 && cloud.CrashReports == 1 && cloud.Reports == 1 &&
                usual.All(published.Contains) && usual.All(h.Celebrated.Contains), name + ": the usual achievements upload and show");
            for (var i = 0; i < waits.Length; i++)
            {
                clock.Advance(waits[i] - 1);
                await runtime.TickAsync();
                Require(cloud.Items.Count == i + 1, $"{name}: no second try within {waits[i]} seconds");
                clock.Advance(1);
                await runtime.TickAsync();
                Require(cloud.Items.Count == i + 2, $"{name}: one try after {waits[i]} seconds");
            }
            var page = await Page();
            Require(!page.GetProperty("refreshFailed").GetBoolean() && page.GetProperty("earnedAt").EnumerateObject().Count() == 2,
                name + ": the page reports no failed refresh");
            // Something earned while the route is still missing does not wait for the items.
            runtime.ObserveCollection(new(Owner, 1, hash, null));
            await runtime.TickAsync();
            Require(cloud.Pickups.Count == 1 && h.Celebrated.Last() == CollectionAchievementPolicy.PearlId, name + ": a new achievement still uploads");
            Require(!published.Any(CollectionItemPolicy.IsAward), name + ": nothing is granted locally");

            cloud.ItemsFailure = null;
            clock.Advance(300);
            await runtime.TickAsync();
            Require(cloud.Items.Last().Classes.Length == 3 && published.Contains("collection-wild-gifts") &&
                h.Celebrated.Count == 4 && h.Celebrated.Last() == "collection-wild-gifts", name + ": the kept items are sent and the award is shown");
            var sent = cloud.Items.Count;
            clock.Advance(600);
            await runtime.TickAsync();
            Require(cloud.Items.Count == sent && h.Celebrated.Count == 4, name + ": sent and shown once");
        }
    }

    internal static async Task CollectionItemsRun()
    {
        const string end = "[Team_CoreGameplayFeatures][Inventory]\n";
        static string Hand(string item, string hand = "left") => Stamp + "[Notice] <AttachmentReceived> Player[Pilot_A] " +
            $"Attachment[{item}_777, {item}, 42] Status[persistent] Port[weapon_attach_hand_{hand}] Elapsed[0.125] " + end;
        static string Move(string item, string type = "Move") => Stamp + "[Notice] <InventoryManagement> New request[7] Player[Pilot_A] " +
            $"Type[{type}] SourceInventory[Backpack_1] TargetInventory[Location_2] ItemClass[{item}] StoredEntity[Item_3] LocallyDetached[No] " + end;
        const string berry = "Harvestable_SunsetBerry", heart = "Harvestable_HeartoftheWoods", prota = "Harvestable_Prota";
        using var h = new Harness(history: Hand(berry) + Move(heart));
        var clock = new Clock();
        var published = new HashSet<string>();
        AchievementRuntime Create() => new(new(h.Root), h.Remote, () => h.Current, () => null, _ => { },
            clock, false, itemsStore: new(h.Root), confirmed: (_, snapshot, _) => published.UnionWith(snapshot.EarnedAt.Keys), seriesEarned: (_, id, _, _) => h.Celebrated.Add(id));
        var sent = h.Remote.Items;
        using (var first = Create())
        {
            void Receive(CollectionItemEvidence evidence) => first.ObserveCollectionItem(evidence);
            h.Game.ItemCollected += Receive;
            h.Select();
            h.Game.Sample();
            h.Append(Hand(berry).Replace("Pilot_A", "Other_Pilot") + Move(heart).Replace("Pilot_A", "Other_Pilot") + Move(prota, "Drop"));
            await first.TickAsync(true);
            Require(sent.Count == 0, "history, another player and a drop do not count");
            h.Append(Hand(berry) + Move(heart));
            await first.TickAsync(true);
            Require(sent.Count == 1 && sent[0].Classes.ToHashSet().SetEquals([berry.ToLowerInvariant(), heart.ToLowerInvariant()]) &&
                h.Celebrated.Count == 0, "left hand and a move, no award yet");
            h.Append(Hand(berry, "right") + Move(heart, "Stack") + Move("Harvestable_Mineral_1H_Janalite"));
            await first.TickAsync(true);
            Require(sent.Count == 1, "known and unlisted items are not sent");
            h.Remote.ItemsError = HttpStatusCode.NotFound;
            h.Append(Move($"[{prota}] [Harvestable_Ore_1H_DolivineOre] "));
            await first.TickAsync(true);
            Require(sent.Count == 2 && sent[1].Classes.Contains("harvestable_mineral_1h_dolivine") && h.Celebrated.Count == 0,
                "another spelling is sent as the listed class, an old server grants nothing");
            h.Game.ItemCollected -= Receive;
        }
        h.Remote.ItemsError = null;
        clock.Advance(6 * 60 * 60);
        using (var next = Create())
        {
            await next.TickAsync(true);
            Require(sent.Count == 3 && sent[2].Classes.Length == 4 && h.Celebrated.SequenceEqual(["collection-wild-gifts"]), "sent again after a restart");
        }

        // A name the table did not know when it was picked up is credited once a later build lists it.
        var store = new CollectionItemsOutbox(h.Root);
        using (var names = store.OpenNames(Owner))
        {
            var kept = names.Read();
            Require(kept.Classes.SequenceEqual(["harvestable_mineral_1h_janalite"]), "unlisted harvest kept by name");
            names.Save(kept with { Classes = [.. kept.Classes, "harvestable_ore_1h_glacosite", "harvestable_mineral_1h_feynmaline",
                "harvestable_mineral_1h_beradom", "harvestable_mineral_1h_hadanite", "harvestable_mineral_1h_aphorite"] }, () => true);
        }
        using (var corrected = Create())
        {
            await corrected.TickAsync(true);
            Require(sent.Count == 4 && sent[3].Classes.Contains("harvestable_mineral_1h_glacosite"), "corrected name credited without a new pickup");
            await corrected.TickAsync(true);
            Require(sent.Count == 4, "credited once");
            Require(published.Contains("collection-more-power") && published.Contains("collection-rock-breaker") &&
                h.Celebrated.SequenceEqual(["collection-wild-gifts"]), "awards of a corrected name are published but never shown as live cards");
        }
        using (var again = Create())
        {
            await again.TickAsync(true);
            Require(sent.Count == 4 && h.Celebrated.Count == 1, "a restart credits nothing twice");
        }
        using (var names = store.OpenNames(Owner))
            Require(names.Read().Classes.SequenceEqual(["harvestable_mineral_1h_janalite"]), "credited name leaves the list");
        using (var other = store.OpenNames(Owner with { Subject = "synthetic-other" }))
            Require(other.Read().Classes.Length == 0, "isolated account");

        // A locked file holds the pickup back; another account in between neither takes nor loses it.
        using (var blocked = Create())
        {
            var other = Owner with { Subject = "synthetic-other" };
            var before = sent.Count;
            using (store.OpenNames(Owner))
                blocked.ObserveCollectionItem(new(Owner, 1, FirstEntryObservation.HashHandle("Pilot_A"), "harvestable_decari"));
            h.Current = (other, 2);
            await blocked.TickAsync(true);
            Require(sent.Count == before, "the other account sends nothing");
            h.Current = (Owner, 3);
            await blocked.TickAsync(true);
            Require(sent.Count == before + 1 && sent.Last().Classes.Contains("harvestable_decari"), "kept for its own account");
            h.Current = (Owner, 1);
        }

        var many = Enumerable.Range(0, 400).Select(i => $"harvestable_synthetic_{i:000}").ToArray();
        using (var full = Create())
        {
            foreach (var name in many) full.ObserveCollectionItem(new(Owner, 1, FirstEntryObservation.HashHandle("Pilot_A"), name));
            full.ObserveCollectionItem(new(Owner, 1, FirstEntryObservation.HashHandle("Pilot_A"), "harvestable_pingala"));
            await full.TickAsync(true);
        }
        using (var names = store.OpenNames(Owner))
            Require(names.Read().Classes is { Length: > 100 and < 400 } list &&
                list.SequenceEqual([.. new[] { "harvestable_mineral_1h_janalite" }, .. many.Take(list.Length - 1)]) &&
                sent.Last().Classes.Contains("harvestable_pingala"), "a full name list keeps the oldest and drops the newest, listed items still count");
        Require(Directory.GetFiles(Path.Combine(h.Root, CollectionItemsOutbox.NamesDirectory), "*.json") is [var file] &&
            !File.ReadAllText(file).Contains("Pilot_A") && !File.ReadAllText(file).Contains("Backpack"), "names file holds classes and a digest only");
    }
}
