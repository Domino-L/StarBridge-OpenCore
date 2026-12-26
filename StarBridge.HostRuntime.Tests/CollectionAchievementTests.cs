using System.Net;
using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;

internal static partial class CityAchievementTests
{
    private sealed partial class Cloud
    {
        internal readonly List<CollectionObservation> Pickups = [];
        internal HttpStatusCode? GunsError;
        public Task<AchievementReceipt> ObserveCollectionAsync(BridgeAccountContext owner, long generation,
            CollectionObservation observation, CancellationToken token)
        {
            Require(observation.IsValid && observation.HandleHash == FirstEntryObservation.HashHandle("Pilot_A"), "identity");
            Pickups.Add(observation);
            if (observation.Classes is not null && GunsError is { } error)
                throw new HttpRequestException("synthetic", null, error);
            var award = observation.Classes is null or { Length: 48 };
            return Task.FromResult(new AchievementReceipt(1, award ? new() { [observation.Id] = Now } : new(), award,
                observation.Classes is { } classes ? new() { [observation.Id] = classes.Length } : null));
        }
    }

    internal static async Task CollectionRun()
    {
        static string Row(string item) => Stamp + "[Notice] <AttachmentReceived> Player[Pilot_A] " +
            $"Attachment[{item}_777, {item}, 42] Status[persistent] Port[weapon_attach_hand_right] " +
            "Elapsed[0.125] [Team_CoreGameplayFeatures][Inventory]\n";
        var guns = CollectionAchievementPolicy.Guns;
        var pearl = Row("Carryable_2H_FL_Vlk_Pearl_Irradiated_Super_01");
        using var h = new Harness(history: pearl + Row(guns[0]));
        var clock = new Clock();
        var store = new CollectionAchievementOutbox(h.Root);
        AchievementRuntime Create() => new(new(h.Root), h.Remote, () => h.Current, () => null, _ => { },
            clock, false, collectionStore: store, seriesEarned: (_, id, rank, _) => h.Celebrated.Add(id));
        var reports = h.Remote.Pickups;
        using (var first = Create())
        {
            void Receive(CollectionEvidence evidence) => first.ObserveCollection(evidence);
            h.Game.CollectionPickup += Receive;
            h.Select();
            h.Game.Sample();
            var both = pearl + Row(guns[0]);
            h.Append(both.Replace("Pilot_A", "Other_Pilot") + both.Replace("weapon_attach_hand_right", "inventory_pocket") +
                Row("volt_rifle_energy_01_mag") + Row("none_special_ballistic_01_rocket") + Row("unknown") +
                pearl[..^12] + "\n" + Row(guns[1])[..^12] + "\n" + pearl[45..]);
            await first.TickAsync(true);
            Require(reports.Count == 0, "history, non-owner, pockets, ammo, unknown and fragmented rows");
            h.Append(pearl + pearl);
            await first.TickAsync(true);
            Require(reports.Single().Classes is null && h.Celebrated.Single() == CollectionAchievementPolicy.PearlId, "pearl");
            h.Append(pearl + Row(guns[1]));
            await first.TickAsync(true);
            h.Append(Row(guns[1] + "_black_gold01"));
            await first.TickAsync(true);
            Require(reports.Count == 2 && reports.Last().Classes!.SequenceEqual([guns[1]]), "one base class");
            h.Remote.GunsError = HttpStatusCode.NotFound;
            h.Append(Row(guns[0]));
            await first.TickAsync(true);
            Require(reports.Count == 3 && reports.Last().Classes!.Length == 2, "second class");
            h.Game.CollectionPickup -= Receive;
        }
        using var next = Create();
        h.Game.CollectionPickup += evidence => next.ObserveCollection(evidence);
        h.Append(Row(guns[2]));
        clock.Advance(3);
        await next.TickAsync(true);
        Require(reports.Count == 3, "restart and additions respect 404");
        h.Remote.GunsError = HttpStatusCode.MethodNotAllowed;
        clock.Advance(1);
        await next.TickAsync(true);
        Require(reports.Count == 4 && reports.Last().Classes!.Length == 3, "restart retained classes");
        h.Append(string.Concat(guns.Skip(3).Reverse().Select(Row)));
        clock.Advance(7);
        await next.TickAsync(true);
        Require(reports.Count == 4, "405 doubles delay");
        clock.Advance(1);
        var attempts = reports.Count;
        foreach (var delay in new[] { 16, 30, 60, 120, 240, 300, 300 })
        {
            await next.TickAsync(true);
            attempts++;
            clock.Advance(delay - 1);
            await next.TickAsync(true);
            Require(reports.Count == attempts && h.Celebrated.Count == 1, "five minute cap and no local grant");
            clock.Advance(1);
        }
        h.Remote.GunsError = null;
        await next.TickAsync(true);
        Require(reports.Count == attempts + 1 && reports.Last().Classes!.ToHashSet().SetEquals(guns) &&
            h.Celebrated.SequenceEqual([CollectionAchievementPolicy.PearlId, CollectionAchievementPolicy.GunsId]), "48 server grant");
        using (var other = store.Open(Owner with { Subject = "synthetic-other" }, CollectionObservation.Guns))
            Require(other.Read().Latest is null, "isolated account");
        File.WriteAllText(Directory.GetFiles(Path.Combine(h.Root, "achievements-collection-guns-v1"), "*.json").Single(), "{");
        h.Append(Row(guns[4]));
        await next.TickAsync(true);
        Require(reports.Count == attempts + 2 && reports.Last().Classes!.SequenceEqual([guns[4]]), "corrupt file rebuilt");
    }
}
