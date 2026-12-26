using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Achievements;
using StarBridge.NativeBridge;

internal static class OwnAchievementSeenTests
{
    private static readonly BridgeAccountContext Account = new("fixture", "scm", "own-celebration-a");
    private static readonly DateTimeOffset At = DateTimeOffset.UnixEpoch.AddDays(10);
    private const string First = FirstEntryAchievementPolicy.Id;
    private const string Journey = JourneyAchievementPolicy.PyroMajorsId;

    internal static async Task Run()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-own-seen-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cases = new Action<Fixture>[]
            {
                Baseline, PreBaselineReceipt, FreshDwell, ReconcileDeduplication, UnknownKeys, LateSink,
                Restart, AccountSwitch, MultiRankReceipt, CorruptFile,
                HeldAcknowledgementRetry, HeldAcknowledgementShutdown, HeldDrainRetry, LostReceiptReconciled,
                ReconciledMultiRank, LaterSingleRank, TwentySingleCards
            };
            foreach (var test in cases)
            {
                using var f = new Fixture(Path.Combine(root, test.Method.Name));
                test(f);
                Console.WriteLine("PASS own celebration: " + test.Method.Name);
            }
            using var offline = new Fixture(Path.Combine(root, "offline"));
            await OfflineAndIncomplete(offline);
            Console.WriteLine("PASS own celebration: offline read, incomplete read and confirmed snapshot");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private static void Baseline(Fixture f)
    {
        f.Attach();
        f.Confirm(First, "hangar-home-1", "hangar-home-2");
        Check(f.State.Baseline && f.State.Seen.Length == 3 && f.State.Pending.Length == 0 && f.Sink.Cards.Count == 0,
            "The first confirmed collection baselines history without cards");
    }

    private static void PreBaselineReceipt(Fixture f)
    {
        f.Delivery.FirstEntryEarned(1, At);
        f.Confirm(First, Journey);
        Check(f.State.Seen.SequenceEqual([Journey]) && f.State.Pending.Single().Key == First,
            "Baseline is the first collection minus pending receipts");
        f.Attach();
        Check(f.Sink.Cards.Single().Receipt == "own:" + First && f.Sink.Cards.Single().Backlog, "Live receipt survives baseline");
    }

    private static void FreshDwell(Fixture f)
    {
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        var card = f.Sink.Cards.Single();
        var before = File.ReadAllBytes(f.File);
        Check(!card.Backlog && card.TryAcceptReceipt() && File.ReadAllBytes(f.File).SequenceEqual(before),
            "Receipt acceptance is read-only");
        card.MarkPresented();
        card.MarkPresented();
        Check(!card.TryAcceptReceipt() && f.State.Pending.Length == 0 && f.State.Seen.SequenceEqual([First]),
            "Completed presentation moves a key atomically from pending to seen");
    }

    private static void ReconcileDeduplication(Fixture f)
    {
        f.Attach(); f.Confirm();
        f.Delivery.FirstEntryEarned(1, At);
        f.Confirm(First, Journey);
        f.Confirm(First, Journey);
        f.Delivery.SeriesEarned(1, Journey, 0, At.AddDays(1));
        Check(f.Sink.Cards.Select(c => c.Receipt).SequenceEqual(["own:" + First, "own:" + Journey]) &&
            f.Sink.Cards[1].Backlog && f.State.Pending.Length == 2,
            "Confirmed and freshly earned receipts in either order use one per-key admission");
    }

    private static void UnknownKeys(Fixture f)
    {
        f.Attach(); f.Confirm();
        f.Confirm("first-entry-1", "future-achievement", "journey-station-rr-p2-l4", Journey);
        Check(f.Sink.Cards.Single().AchievementId == Journey && f.State.Pending.Single().Key == Journey &&
            f.State.Seen.SequenceEqual(["first-entry-1", "future-achievement", "journey-station-rr-p2-l4"]),
            "Unknown and hidden keys are recorded without cards");
    }

    private static void LateSink(Fixture f)
    {
        f.Delivery.SeriesEarned(1, Journey, 0, At.AddDays(1));
        f.Delivery.FirstEntryEarned(1, At);
        Check(f.State.Pending.Length == 2 && f.Sink.Cards.Count == 0, "Pending is saved before native composition");
        f.Attach(); f.Attach();
        Check(f.Sink.Cards.Select(c => c.AchievementId).SequenceEqual([First, Journey]) && f.Sink.Cards.All(c => c.Backlog),
            "Late composition drains oldest-first exactly once");
    }

    private static void Restart(Fixture f)
    {
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        f.Delivery.SeriesEarned(1, Journey, 0, At);
        f.Sink.Cards[0].MarkPresented();
        f.Rebuild();
        var card = f.Sink.Cards.Single();
        Check(card.AchievementId == Journey && card.Backlog && card.EarnedAt == At, "Only unfinished legacy-time cards survive restart");
        card.MarkPresented(); f.Rebuild(); f.Confirm(First, Journey);
        Check(f.Sink.Cards.Count == 0 && f.State.Pending.Length == 0, "Completed cards stay seen through restart and baseline");
    }

    private static void AccountSwitch(Fixture f)
    {
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        var stale = f.Sink.Cards.Single();
        f.Owner = (Account with { Subject = "own-celebration-b" }, 2);
        f.Delivery.Invalidate(2);
        f.Delivery.FirstEntryEarned(1, At);
        Check(f.Sink.Cards.Count == 0 && !stale.IsCurrent() && !stale.TryAcceptReceipt(), "The new account never receives the previous account's pending keys");
        f.Owner = (Account, 3);
        f.Delivery.Invalidate(3);
        Check(f.Sink.Cards.Single().Backlog && f.Sink.Cards.Single().Generation == 3, "Account return drains pending without a server read");
        f.Sink.Cards[0].MarkPresented();
        f.Owner = (Account, 4); f.Delivery.Invalidate(4);
        Check(f.Sink.Cards.Count == 0, "Account return excludes completed keys");
    }

    private static void MultiRankReceipt(Fixture f)
    {
        f.Attach(); f.Confirm();
        f.Delivery.SeriesEarned(1, "hangar-home", 3, At, lowerTiers: ["hangar-home-1", "hangar-home-2"]);
        f.Confirm("hangar-home-1", "hangar-home-2", "hangar-home-3");
        Check(f.Sink.Cards.Single().Receipt == "own:hangar-home-3" && f.Sink.Cards.Single().Rank == 3 &&
            f.State.Seen.SequenceEqual(["hangar-home-1", "hangar-home-2"]) && f.State.Pending.Single().Key == "hangar-home-3",
            "One multi-level grant queues its highest rank and acknowledges the suppressed ranks");
    }

    private static void CorruptFile(Fixture f)
    {
        f.Confirm();
        var path = f.File;
        File.WriteAllText(path, """{"baseline":true,"seen":[],"seen":[],"pending":[]}""");
        var before = File.ReadAllBytes(path);
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        f.Sink.Cards.Single().MarkPresented();
        f.Confirm(First);
        Check(File.ReadAllBytes(path).SequenceEqual(before) && f.Sink.Cards.Single().Receipt == "own:" + First,
            "Storage failure still allows a live card and preserves unreadable bytes");
    }

    // R1 P1-1: a completed dwell whose write is blocked is retried by the host.
    private static void HeldAcknowledgementRetry(Fixture f)
    {
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        f.Delivery.SeriesEarned(1, Journey, 0, At.AddMinutes(1));
        using (f.Hold()) f.Sink.Cards[0].MarkPresented();
        Check(f.Scheduled.Count == 1, "A blocked completion schedules a host-side retry");
        f.Delivery.Invalidate(1);
        Check(f.Sink.Cards.Single().AchievementId == Journey, "A card awaiting its completion write is never re-queued");
        f.RunScheduled();
        Check(f.State.Seen.SequenceEqual([First]) && f.State.Pending.Single().Key == Journey && f.Scheduled.Count == 0,
            "The retry records the completed card once the file is free");
    }

    // R1 P1-1: first card's write blocked, second card already showing, then a normal exit.
    private static void HeldAcknowledgementShutdown(Fixture f)
    {
        f.Attach();
        f.Delivery.FirstEntryEarned(1, At);
        f.Delivery.SeriesEarned(1, Journey, 0, At.AddMinutes(1));
        var hold = f.Hold();
        f.Sink.Cards[0].MarkPresented();
        _ = Task.Run(async () => { await Task.Delay(300); hold.Dispose(); });
        f.Rebuild();
        Check(f.Sink.Cards.Single().AchievementId == Journey, "After restart only the unfinished second card is shown again");
    }

    // R1 P1-2: a held pending file is re-read locally, without an online read.
    private static void HeldDrainRetry(Fixture f)
    {
        f.Delivery.FirstEntryEarned(1, At);
        using (f.Hold()) f.Attach();
        Check(f.Sink.Cards.Count == 0 && f.Scheduled.Count == 1, "An unreadable pending file schedules a local re-read");
        f.RunScheduled();
        f.RunScheduled();
        Check(f.Sink.Cards.Single().AchievementId == First && f.Sink.Cards.Single().Backlog && f.Scheduled.Count == 0,
            "Once readable, the pending card is delivered exactly once");
    }

    // Plan test 4: the server already recorded the award and the retried receipt says "not new".
    private static void LostReceiptReconciled(Fixture f)
    {
        f.Attach(); f.Confirm();
        // NewlyEarned=false: the producer delivers nothing.
        f.Confirm(Journey);
        f.Confirm(Journey);
        Check(f.Sink.Cards.Single().AchievementId == Journey && f.Sink.Cards.Single().Backlog,
            "A lost receipt is celebrated once from the next confirmed collection");
    }

    // R1 P2-1: tiers of one grant found only by reconciliation queue the highest tier.
    private static void ReconciledMultiRank(Fixture f)
    {
        f.Attach(); f.Confirm();
        f.Confirm("hangar-home-1", "hangar-home-2", "hangar-home-3");
        Check(f.Sink.Cards.Single().Rank == 3 && f.State.Pending.Single().Key == "hangar-home-3" &&
            f.State.Seen.SequenceEqual(["hangar-home-1", "hangar-home-2"]), "One reconciled grant shows only its highest tier");
        f.Delivery.SeriesEarned(1, "hangar-paths", 1, At);
        f.ConfirmAt(("hangar-home-1", At), ("hangar-home-2", At), ("hangar-home-3", At), ("hangar-paths-1", At), ("hangar-paths-2", At.AddDays(1)));
        Check(f.State.Pending.Select(p => p.Key).Order().SequenceEqual(["hangar-home-3", "hangar-paths-1", "hangar-paths-2"]),
            "A tier pending from an earlier separate grant is kept");
    }

    // Plan test 7: a later single-level rise shows only the new level.
    private static void LaterSingleRank(Fixture f)
    {
        f.Attach(); f.Confirm();
        f.Delivery.SeriesEarned(1, "hangar-home", 3, At, lowerTiers: ["hangar-home-1", "hangar-home-2"]);
        f.Sink.Cards.Single().MarkPresented();
        f.Delivery.SeriesEarned(1, "hangar-home", 4, At.AddDays(1));
        f.Confirm("hangar-home-1", "hangar-home-2", "hangar-home-3", "hangar-home-4");
        Check(f.Sink.Cards.Select(c => c.Rank).SequenceEqual([3, 4]) && f.State.Pending.Single().Key == "hangar-home-4",
            "Only the newly reached level is celebrated");
    }

    // Plan test 11 (user chose no summary card): twenty pending awards are twenty single cards.
    private static void TwentySingleCards(Fixture f)
    {
        var keys = new[] { First }.Concat(JourneyAchievementPolicy.AwardIds).Concat(ContractAchievementPolicy.AwardIds)
            .Concat(HangarAchievementPolicy.Ids.SelectMany(id => Enumerable.Range(1, 5).Select(r => $"{id}-{r}")))
            .Where(k => OwnAchievementCelebrationStore.Card(k) is not null).Distinct().Take(20).ToArray();
        Check(keys.Length == 20, "Twenty presentable own keys exist");
        f.Confirm();
        f.ConfirmAt(keys.Select((k, i) => (k, At.AddMinutes(i))).ToArray());
        f.Attach();
        Check(f.Sink.Cards.Count == 20 && f.Sink.Cards.All(c => c.SummaryCount == 0 && c.Backlog) &&
            f.Sink.Cards.Select(c => c.Receipt).Distinct().Count() == 20, "Twenty single cards, no summary");
    }

    private static async Task OfflineAndIncomplete(Fixture f)
    {
        f.Attach();
        var remote = new CollectionRemote();
        using var runtime = new AchievementRuntime(new(f.Root), remote, () => f.Owner, () => null, _ => { }, startTimer: false,
            cached: (_, _) => new(Snapshot(First), At), reconcileCelebrations: f.Delivery.ObserveConfirmed);
        await runtime.TickAsync(force: true);
        Check(!f.State.Baseline && f.Sink.Cards.Count == 0, "Offline cached display cannot establish a baseline");
        remote.Collection = new(0, new());
        await runtime.TickAsync(force: true);
        Check(!f.State.Baseline, "An invalid collection cannot establish a baseline");
        remote.Collection = Snapshot(Journey);
        await runtime.TickAsync(force: true);
        Check(f.State.Seen.SequenceEqual([Journey]) && f.State.Baseline && f.Sink.Cards.Count == 0,
            "Only the valid complete collection participates in first reconciliation");
        remote.Collection = Snapshot(First, Journey);
        await runtime.TickAsync(force: true);
        Check(f.Sink.Cards.Single().Receipt == "own:" + First, "The previously cached key becomes pending on confirmed reconciliation");
    }

    private static AchievementSnapshot Snapshot(params string[] keys) => new(1, keys.ToDictionary(k => k, _ => At));
    private static void Check(bool value, string message)
    {
        if (!value) throw new InvalidOperationException(message);
    }

    private sealed class CollectionRemote : IAchievementRemote
    {
        internal AchievementSnapshot? Collection { get; set; }
        public Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
            Collection is { } value ? Task.FromResult(value) : Task.FromException<AchievementSnapshot>(new IOException("Synthetic offline"));
        public Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token,
            SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
        public Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation,
            FirstEntryObservation observation, CancellationToken token) => throw new NotSupportedException();
    }

    private sealed class Fixture : IDisposable
    {
        internal Fixture(string root)
        {
            Root = root;
            Store = new(root);
            Delivery = Create();
        }
        internal string Root { get; }
        internal BridgeAccountContext AccountContext => Owner.Context!;
        internal (BridgeAccountContext? Context, long Generation) Owner = (Account, 1);
        internal OwnAchievementCelebrationStore Store { get; }
        internal OwnAchievementCelebrationStore.State State => Store.Read(AccountContext);
        internal string File => Directory.GetFiles(Root, "*.json", SearchOption.AllDirectories).Single();
        internal Sink Sink { get; } = new();
        internal AchievementCelebrationDelivery Delivery { get; private set; }
        internal void Attach() => Delivery.Configure(Sink);
        internal void Confirm(params string[] keys) => Delivery.ObserveConfirmed(AccountContext, Snapshot(keys), () => true);
        internal void ConfirmAt(params (string Key, DateTimeOffset At)[] awards) =>
            Delivery.ObserveConfirmed(AccountContext, new(1, awards.ToDictionary(a => a.Key, a => a.At)), () => true);
        internal readonly List<Action> Scheduled = [];
        internal void RunScheduled()
        {
            var due = Scheduled.ToArray(); Scheduled.Clear();
            foreach (var action in due) action();
        }
        internal FileStream Hold() => new(File, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
        internal void Rebuild()
        {
            Delivery.Dispose();
            Delivery = Create();
            Attach();
        }
        private AchievementCelebrationDelivery Create() => new(() => Owner, ownStore: new(Root),
            schedule: (_, action) => { Scheduled.Add(action); return new Cancel(() => Scheduled.Remove(action)); });
        private sealed class Cancel(Action cancel) : IDisposable { public void Dispose() => cancel(); }
        public void Dispose() => Delivery.Dispose();
    }

    private sealed class Sink : IAchievementCelebrationSink
    {
        internal readonly List<AchievementCelebration> Cards = [];
        public void Submit(AchievementCelebration notice)
        {
            if (notice.TryAcceptReceipt()) Cards.Add(notice);
        }
        public void Clear() => Cards.Clear();
    }
}
