using System.Diagnostics;
using StarBridge.HostRuntime.Notifications;

// 0.7.3 (user 11-06: "合成一张"): within 60 s the third member onward is shown on one card.
internal static class PlayerActivityGroupTests
{
    private sealed class Sink : IDesktopNotificationSink {
        internal readonly List<DesktopNotification> Seen = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token) {
            lock (Seen) Seen.Add(notification);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    internal static async Task Run()
    {
        var root = Path.Combine(Path.GetTempPath(), "player-activity-group-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        var hold = PlayerActivityRuntime.GroupHold;
        var settle = PlayerActivityRuntime.OfflineSettle;
        PlayerActivityRuntime.GroupHold = TimeSpan.FromMilliseconds(150);
        PlayerActivityRuntime.OfflineSettle = TimeSpan.FromMilliseconds(50);
        try {
            File.WriteAllText(Path.Combine(root, "notification.settings.json"), "{\"NotificationCooldownSeconds\":0}");
            var prefs = new PlayerActivityPreferencesStore(root);
            prefs.Save(new(Enabled: true, Scope: 7, Offline: true, StoppedGame: true), prefs.Read().Revision);
            var sink = new Sink();
            using var runtime = new PlayerActivityRuntime(root, () => 1, sink, () => new(true, true, false, false));
            var names = new[] { "Alpha", "Bravo", "Charlie", "Delta", "Echo" };
            long sequence = 0;
            Task Observe(params string[] online) => runtime.ObserveAsync(new(1, "scope", "friends", "friends", ++sequence, true,
                names.Select(name => new PlayerActivityObservedMember(name.ToLowerInvariant(), name, name.ToLowerInvariant(),
                    online.Contains(name) ? "online" : "offline", false, true)).ToArray(), () => true));
            int Count() { lock (sink.Seen) return sink.Seen.Count; }
            DesktopNotification Last() { lock (sink.Seen) return sink.Seen[^1]; }
            string Describe()
            {
                lock (sink.Seen) return string.Join(" | ", sink.Seen.Select(notice => notice.Activity is { } a
                    ? $"{a.Kind}:{(a.GroupNames is { } g ? "[" + string.Join(",", g) + "]" : a.Callsign)}:online={a.OnlineNow}/{a.Tracked}"
                    : "test"));
            }
            void See(bool value, string message) => Check(value, message + "; seen: " + Describe());
            bool AnyCard(Func<PlayerActivityNotificationContent, bool> match)
            {
                lock (sink.Seen) return sink.Seen.Any(notice => notice.Activity is { } a && match(a));
            }
            // #78: wait for the expected card itself, then a quiet period long enough for any
            // extra (split) card to surface, instead of racing fixed 150/50 ms holds.
            async Task Arrive(Func<bool> expected)
            {
                await WaitFor(expected);
                await Task.Delay(PlayerActivityRuntime.GroupHold + PlayerActivityRuntime.OfflineSettle + TimeSpan.FromMilliseconds(100));
            }

            await Observe();
            await Observe("Alpha", "Bravo", "Charlie");
            See(Count() == 0, "three members coming online together are held for one card");
            await Arrive(() => AnyCard(a => a.Kind == "Online" && a.GroupNames?.Length == 3));
            See(Count() == 1, "the held members arrive as one card");
            var group = Last().Activity!;
            See(group.Kind == "Online" && group.GroupNames!.SequenceEqual(new[] { "Alpha", "Bravo", "Charlie" }),
                "the grouped card names each member once");
            See(group.OnlineNow == 3 && group.Tracked == 5, "the grouped card counts online members: 3/5");
            See(group.MemberKey is null && group.AvatarImageData is null, "a grouped card carries no single member identity");
            See(Last().IsCurrent(), "a grouped card stays current while its members stay online");
            var grouped = Last();
            await Observe("Alpha", "Bravo");
            See(!grouped.IsCurrent(), "a grouped card naming someone who left again is no longer current");

            lock (sink.Seen) sink.Seen.Clear(); runtime.Reset();
            await Observe();
            await Observe("Alpha");
            await Observe("Alpha", "Bravo");
            See(Count() == 2 && sink.Seen.All(notice => notice.Activity!.GroupNames is null),
                "the first two members within a minute keep their own cards");
            await Observe("Alpha", "Bravo", "Charlie");
            await Observe("Alpha", "Bravo", "Charlie", "Delta");
            See(Count() == 2, "from the third member on, arrivals are held");
            await Arrive(() => AnyCard(a => a.GroupNames?.SequenceEqual(new[] { "Charlie", "Delta" }) == true));
            See(Count() == 3 && Last().Activity!.GroupNames!.SequenceEqual(new[] { "Charlie", "Delta" }),
                "later arrivals join one card; cards already shown are not repeated");
            await Observe("Alpha", "Bravo", "Charlie", "Delta", "Echo");
            await Arrive(() => AnyCard(a => a.GroupNames is null && a.Callsign == "Echo"));
            See(Count() == 4 && Last().Activity!.GroupNames is null && Last().Activity!.Callsign == "Echo",
                "a single held member still gets an ordinary card");

            lock (sink.Seen) sink.Seen.Clear();
            await Observe("Delta", "Echo");
            See(Count() == 0, "three members going offline together are held too");
            await Arrive(() => AnyCard(a => a.Kind == "Offline"));
            See(Count() == 1 && Last().Activity!.Kind == "Offline" && Last().Activity!.GroupNames?.Length == 3 &&
                Last().Activity!.OnlineNow == 2, "going offline follows the same rule");

            lock (sink.Seen) sink.Seen.Clear(); runtime.Reset();
            await Observe();
            await Observe("Alpha", "Bravo", "Charlie");
            await Observe();
            await Arrive(() => AnyCard(a => a.Kind == "Offline"));
            See(Count() == 1 && Last().Activity!.Kind == "Offline",
                "members who left again before the card was shown get only the offline card");

            lock (sink.Seen) sink.Seen.Clear(); runtime.Reset();
            await Observe();
            await Observe("Alpha", "Bravo", "Charlie");
            runtime.Reset();
            // Observe the whole delivery interval; zero is already true immediately after reset.
            var quiet = Stopwatch.StartNew();
            do
            {
                See(Count() == 0, "a reset (account or settings change) discards the held card");
                await Task.Delay(10);
            } while (quiet.Elapsed < TimeSpan.FromMilliseconds(500));
            See(Count() == 0, "a reset (account or settings change) discards the held card");

            lock (sink.Seen) sink.Seen.Clear(); runtime.Reset();
            await Observe();
            await Observe("Alpha", "Bravo");
            See(Count() == 2, "two members together keep two cards");
            await PolicyChangeDuringHold();
            Console.WriteLine("PASS 0.7.3 activity cards: the third member onward within a minute shares one card");
        } finally {
            PlayerActivityRuntime.GroupHold = hold;
            PlayerActivityRuntime.OfflineSettle = settle;
            Directory.Delete(root, true);
        }
    }

    // A notification policy change while a card is held drops that held card and keeps later cards coming.
    private static async Task PolicyChangeDuringHold()
    {
        var root = Path.Combine(Path.GetTempPath(), "player-activity-group-policy-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try {
            File.WriteAllText(Path.Combine(root, "notification.settings.json"), "{\"NotificationCooldownSeconds\":0}");
            var prefs = new PlayerActivityPreferencesStore(root);
            prefs.Save(new(Enabled: true, Scope: 7, Offline: true, StoppedGame: true), prefs.Read().Revision);
            var owner = new StarBridge.NativeBridge.BridgeAccountContext("fixture", "fixture", "owner");
            var policies = new NotificationPolicyStore(root);
            void SavePolicies() => policies.Save(owner, policies.Read(owner).Revision, Guid.NewGuid().ToString("N"), [], () => true);
            SavePolicies();
            var sink = new Sink();
            using var runtime = new PlayerActivityRuntime(root, () => 1, sink, () => new(true, true, false, false));
            runtime.ConfigurePolicyOwner(() => owner);
            var names = new[] { "Alpha", "Bravo", "Charlie", "Delta" };
            long sequence = 0;
            Task Observe(params string[] online) => runtime.ObserveAsync(new(1, "scope", "friends", "friends", ++sequence, true,
                names.Select(name => new PlayerActivityObservedMember(name.ToLowerInvariant(), name, name.ToLowerInvariant(),
                    online.Contains(name) ? "online" : "offline", false, true)).ToArray(), () => true));
            int Count() { lock (sink.Seen) return sink.Seen.Count; }

            await Observe();
            await Observe("Alpha", "Bravo", "Charlie");
            Check(Count() == 0, "policy case: three arrivals are held");
            SavePolicies();
            await Observe("Alpha", "Bravo", "Charlie");
            await Observe("Alpha", "Bravo", "Charlie", "Delta");
            int DeltaCards()
            {
                lock (sink.Seen) return sink.Seen.Count(notice => notice.Activity?.Callsign == "Delta");
            }
            await WaitFor(() => DeltaCards() >= 1);
            Check(DeltaCards() == 1,
                "after a policy change during the hold, the next arrival still gets its card");
        } finally {
            Directory.Delete(root, true);
        }
    }

    // Longer than the production offline settle (20s) and group hold (10s) combined.
    // The exact count and card contents are checked by the caller after this wait.
    private static async Task WaitFor(Func<bool> arrived)
    {
        var elapsed = Stopwatch.StartNew();
        while (!arrived() && elapsed.Elapsed < TimeSpan.FromSeconds(45))
            await Task.Delay(10);
    }

    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
}
