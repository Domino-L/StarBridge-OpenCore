using System.Diagnostics;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class PlayerActivityOfflineSettleTests
{
    private sealed class Sink(Func<double> seconds) : IDesktopNotificationSink
    {
        private readonly List<(DesktopNotification Notice, double At)> _seen = [];
        internal (DesktopNotification Notice, double At)[] Seen { get { lock (_seen) return _seen.ToArray(); } }
        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            lock (_seen) _seen.Add((notice, seconds()));
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    private sealed class Fixture : IAsyncDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "activity-settle-" + Guid.NewGuid().ToString("N"));
        internal readonly CelebrationTestClock Clock;
        internal readonly PlayerActivityPreferencesStore Store;
        internal readonly Sink Cards;
        internal readonly PlayerActivityRuntime Runtime;
        internal long Generation = 1;
        internal bool Current = true;
        internal PlayerActivityEnvironment Environment = new(true, true, false, false);
        private long _sequence;
        internal Fixture(int scope = 4, CelebrationTestClock? clock = null, Func<long>? timestamp = null)
        {
            Clock = clock ?? new();
            Directory.CreateDirectory(Root);
            Store = new(Root);
            Store.Save(new(Enabled: true, Scope: scope, Offline: true, StoppedGame: true), Store.Read().Revision);
            Cards = new(() => (double)Clock.GetTimestamp() / Clock.TimestampFrequency);
            Runtime = new(Root, () => Generation, Cards, () => Environment,
                timestamp ?? (() => (long)((double)Clock.GetTimestamp() / Clock.TimestampFrequency * Stopwatch.Frequency)), Clock);
        }
        internal Task Observe(params string[] states) => Runtime.ObserveAsync(new(Generation, "fixture", "friends", "friends",
            ++_sequence, true, states.Select((state, index) => new PlayerActivityObservedMember(
                "peer" + index, "Peer" + index, "fixture" + index, state, false, true)).ToArray(), () => Current));
        private readonly Dictionary<string, long> _sourceVersions = new(StringComparer.Ordinal);
        private readonly HashSet<(string, long)> _invalidated = [];
        internal Task ObserveSource(string source, string? state, string callsign = "Peer0", string? avatar = null)
        {
            var version = _sourceVersions[source] = _sourceVersions.GetValueOrDefault(source) + 1;
            return Runtime.ObserveAsync(new(Generation, "fixture", source, source,
                ++_sequence, true, state is null ? [] : [new("peer0", callsign, "fixture0", state, false, true, avatar,
                    PolicySources: ["organization:fixture"], Organizations: [new("organization:fixture", "Organization")])],
                () => Current && !_invalidated.Contains((source, version))));
        }
        // The Host bumps a source's content version before handing over its replacement.
        internal void InvalidateSource(string source) => _invalidated.Add((source, _sourceVersions[source]));
        internal async Task PollReplacement(int times)
        {
            for (var i = 0; i < times; i++)
            {
                await CelebrationTestClock.Until(() => Clock.Waiting(TimeSpan.FromMilliseconds(250)) || Runtime.OfflineSettleWork.IsCompleted);
                if (Runtime.OfflineSettleWork.IsCompleted) return;
                Clock.Advance(TimeSpan.FromMilliseconds(250));
            }
        }

        internal async Task Offline(params string[] states)
        {
            await Observe(states);
            await CelebrationTestClock.Until(() => Clock.Waiting(TimeSpan.FromSeconds(20)));
        }
        internal void Advance(int seconds) => Clock.Advance(TimeSpan.FromSeconds(seconds));
        internal Task WaitCount(int count) => CelebrationTestClock.Until(() => Cards.Seen.Length >= count);
        internal void Kinds(params string[] kinds) => Check(Cards.Seen.Select(n => n.Notice.Activity?.Kind).SequenceEqual(kinds),
            "Expected exactly: " + string.Join(",", kinds));
        public async ValueTask DisposeAsync()
        {
            Runtime.Dispose();
            await Runtime.RetireAccountActivityAsync();
            Directory.Delete(Root, true);
        }
    }

    internal static async Task Run()
    {
        await ShortReturn();
        await LongOfflineAndReturn();
        await ExpiryWhileEnvironmentUnknown();
        await IndependentMembers();
        await RealGameChanges();
        await GameFlapsAndOverlappingSources();
        await SourcesLeavingDuringGameSettle();
        await SourceReplacementAtGameSettle();
        await SettledCardUsesStillEligibleDisplay();
        await SimultaneousOfflineStaysTogether();
        await SingleSourceReplacementAtGameSettle();
        await ThirdSourceDuringReplacement();
        await ParkedGameCardRebuildsAfterRevocation();
        await ShortOfflineDuringGameSettle();
        await DisabledGameDirection();
        await Invalidations();
        await GroupedOffline();
        await TestCardIsImmediate();
    }

    private static async Task ShortReturn()
    {
        foreach (var state in new[] { "online", "away" })
        {
            await using var f = new Fixture();
            await f.Observe("online");
            await f.Offline("offline");
            f.Kinds(); f.Advance(5);
            await f.Observe(state);
            f.Advance(20);
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds();
        }
        // Recovery time is the social read time, even when the native environment is unknown.
        await using var unknown = new Fixture();
        await unknown.Observe("online"); await unknown.Offline("offline");
        unknown.Advance(5); unknown.Environment = new(false, true, false, false);
        await unknown.Observe("online");
        unknown.Advance(20); unknown.Environment = new(true, true, false, false);
        await unknown.Observe("online");
        await unknown.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2)); unknown.Kinds();
    }

    // Review R P2: a hold that expires while the native environment is momentarily unknown is
    // parked, not lost; once the environment is known again the member still offline gets one card.
    private static async Task ExpiryWhileEnvironmentUnknown()
    {
        await using var f = new Fixture();
        await f.Observe("online"); await f.Offline("offline");
        f.Environment = new(false, true, false, false);
        f.Advance(20);
        await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
        f.Kinds();
        f.Environment = new(true, true, false, false);
        await f.Observe("offline");
        await f.WaitCount(1);
        f.Kinds("Offline");
        await f.Observe("offline");
        f.Kinds("Offline");
    }

    private static async Task LongOfflineAndReturn()
    {
        await using var f = new Fixture();
        await f.Observe("online"); await f.Offline("offline");
        f.Advance(19); f.Kinds();
        f.Advance(1); await f.WaitCount(1);
        f.Kinds("Offline");
        Check(f.Cards.Seen.Single().At >= 20, "Offline must never appear before 20 seconds");
        f.Advance(5); await f.Observe("offline");
        f.Kinds("Offline");
        await f.Observe("online"); f.Kinds("Offline", "Online");
    }

    private static async Task IndependentMembers()
    {
        foreach (var bothReturn in new[] { true, false })
        {
            await using var f = new Fixture();
            await f.Observe("online", "online"); await f.Offline("offline", "offline");
            f.Advance(5); await f.Observe("online", bothReturn ? "online" : "offline");
            f.Kinds(); f.Advance(20);
            if (!bothReturn)
            {
                await f.WaitCount(1); f.Kinds("Offline");
                Check(f.Cards.Seen.Single().Notice.Activity?.MemberKey == "peer1", "Only the absent member may notify");
            }
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds(bothReturn ? [] : ["Offline"]);
        }
    }

    private static async Task RealGameChanges()
    {
        foreach (var (before, after, expected) in new[] {
            ("online", "inGame", "StartedGame"), ("inGame", "online", "StoppedGame"),
            ("inGame", "inGame", ""), ("away", "inGame", ""), ("inGame", "away", "") })
        {
            await using var f = new Fixture();
            await f.Observe(before); await f.Offline("offline");
            f.Advance(5); await f.Observe(after);
            f.Kinds();
            // The old offline timer may first wake at t=20 and reschedule the
            // game edge for t=25; advance both via the deterministic clock.
            f.Advance(15);
            if (expected.Length != 0)
            {
                await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(5)));
                f.Advance(5);
                await f.WaitCount(1);
            }
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds(expected.Length == 0 ? [] : [expected]);
        }
        await using var disabled = new Fixture();
        disabled.Store.Save(disabled.Store.Read().Value with { StartedGame = false }, disabled.Store.Read().Revision);
        await disabled.Observe("online"); await disabled.Offline("offline");
        disabled.Advance(5); await disabled.Observe("inGame");
        await disabled.Runtime.RetireAccountActivityAsync(); disabled.Kinds();
    }

    private static async Task GameFlapsAndOverlappingSources()
    {
        foreach (var sources in new[] {
            new[] { "friends" }, ["organization"], ["room"], ["friends", "organization", "room"] })
        {
            await using var f = new Fixture(scope: 7);
            async Task ObserveAll(string state)
            {
                foreach (var source in sources) await f.ObserveSource(source, state);
            }
            await ObserveAll("inGame");
            await ObserveAll("online");
            await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
            f.Advance(5);
            await ObserveAll("inGame");
            f.Advance(15);
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds();
            await ObserveAll("online");
            await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
            f.Advance(19); f.Kinds();
            f.Advance(1); await f.WaitCount(1);
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            await ObserveAll("online");
            f.Kinds("StoppedGame");
            await ObserveAll("inGame");
            await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
            f.Advance(20); await f.WaitCount(2);
            f.Kinds("StoppedGame", "StartedGame");
        }
    }

    private static async Task SourcesLeavingDuringGameSettle()
    {
        foreach (var keepFriend in new[] { true, false })
        {
            await using var f = new Fixture(scope: 5);
            await f.ObserveSource("friends", "inGame");
            await f.ObserveSource("room", "inGame");
            await f.ObserveSource("friends", "online");
            await f.ObserveSource("room", "online");
            await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
            f.Advance(5);
            await f.ObserveSource("room", null);
            if (!keepFriend) await f.ObserveSource("friends", null);
            f.Advance(15);
            await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds(keepFriend ? ["StoppedGame"] : []);
            if (keepFriend)
                Check(f.Cards.Seen.Single().Notice.Activity?.Sources?.SequenceEqual(["friends"]) == true,
                    "The settled game card only names sources that can still notify.");
        }
    }

    // R2 P1-1: a friend refresh that invalidates the old observation right at expiry must
    // not make the room's older state cancel the only card.
    private static async Task SourceReplacementAtGameSettle()
    {
        foreach (var replaced in new[] { true, false })
        {
            await using var f = new Fixture(scope: 5);
            await f.ObserveSource("friends", "inGame");
            await f.ObserveSource("room", "inGame");
            await f.ObserveSource("friends", "online");
            await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
            f.InvalidateSource("friends");
            f.Advance(20);
            await f.PollReplacement(2);
            f.Kinds();
            if (replaced)
            {
                await f.ObserveSource("friends", "online", avatar: "changed-avatar");
                await f.PollReplacement(2);
                await f.WaitCount(1);
                f.Kinds("StoppedGame");
                Check(f.Cards.Seen.Single().Notice.Activity?.Sources?.Contains("friends") == true,
                    "The replaced friend source still delivers its card (labels list every audience that sees the member).");
            }
            else
            {
                // No replacement within the grace: the room's contradicting state settles it.
                await f.PollReplacement(24);
                await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
                f.Kinds();
            }
        }
    }

    // R2 P1-3: when only the room can still notify, the card must not carry the
    // friend-only callsign or avatar captured when the edge started.
    private static async Task SettledCardUsesStillEligibleDisplay()
    {
        await using var f = new Fixture(scope: 5);
        await f.ObserveSource("friends", "inGame", "FriendOnly", "friend-avatar");
        await f.ObserveSource("room", "inGame", "RoomName", null);
        await f.ObserveSource("friends", "online", "FriendOnly", "friend-avatar");
        await f.ObserveSource("room", "online", "RoomName", null);
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.Advance(5);
        await f.ObserveSource("friends", null);
        f.Advance(15);
        await f.WaitCount(1);
        f.Kinds("StoppedGame");
        var card = f.Cards.Seen.Single().Notice.Activity!;
        Check(card.Sources?.SequenceEqual(["room"]) == true && card.Callsign == "RoomName" && card.AvatarImageData is null,
            "A room-only card shows the room's display fields, not the revoked friend projection.");
    }

    // R3 P1-1: with only the friend source enabled, its refresh at expiry briefly leaves no
    // current source; the edge must wait for the replacement instead of being discarded.
    private static async Task SingleSourceReplacementAtGameSettle()
    {
        await using var f = new Fixture(scope: 4);
        await f.ObserveSource("friends", "inGame");
        await f.ObserveSource("friends", "online");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.InvalidateSource("friends");
        f.Advance(20);
        await f.PollReplacement(2);
        f.Kinds();
        await f.ObserveSource("friends", "online", avatar: "changed-avatar");
        await f.PollReplacement(2);
        await f.WaitCount(1);
        f.Kinds("StoppedGame");
    }

    // R3 P1-1: another source arriving in the gap must not discard the stale friend observation
    // that tells the runtime a replacement is still pending.
    private static async Task ThirdSourceDuringReplacement()
    {
        await using var f = new Fixture(scope: 5);
        await f.ObserveSource("friends", "inGame");
        await f.ObserveSource("room", "inGame");
        await f.ObserveSource("friends", "online");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.InvalidateSource("friends");
        await f.ObserveSource("room", "inGame");
        f.Advance(20);
        await f.PollReplacement(2);
        f.Kinds();
        await f.ObserveSource("friends", "online");
        // The room report in the gap briefly made the merged state "in game", so the stop
        // edge may restart its settle: the card can come later, but must come exactly once.
        for (var round = 0; round < 200 && f.Cards.Seen.Length == 0; round++)
        {
            await CelebrationTestClock.Until(() => f.Clock.NextDelay() is not null || f.Cards.Seen.Length > 0);
            if (f.Cards.Seen.Length > 0) break;
            f.Clock.Advance(f.Clock.NextDelay()!.Value);
            await Task.Delay(5);
        }
        await f.WaitCount(1);
        await Task.Delay(50);
        f.Kinds("StoppedGame");
    }

    // R3 P1-3: a settled card parked while the native environment is unknown is rebuilt from the
    // sources still eligible when it is finally delivered, not shipped with revoked friend fields.
    private static async Task ParkedGameCardRebuildsAfterRevocation()
    {
        await using var f = new Fixture(scope: 5);
        await f.ObserveSource("room", "inGame", "RoomName", null);
        await f.ObserveSource("friends", "inGame", "FriendOnly", "friend-avatar");
        await f.ObserveSource("room", "online", "RoomName", null);
        await f.ObserveSource("friends", "online", "FriendOnly", "friend-avatar");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.Environment = new(false, false, false, false);
        f.Advance(20);
        await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
        f.Kinds();
        f.Environment = new(true, true, false, false);
        await f.ObserveSource("friends", null);
        await f.WaitCount(1);
        var card = f.Cards.Seen.Single().Notice.Activity!;
        Check(card.Kind == "StoppedGame" && card.Callsign == "RoomName" && card.AvatarImageData is null &&
            card.Sources?.SequenceEqual(["room"]) == true,
            "A parked game card is rebuilt from the room after the friend source is revoked.");
    }

    // Real timers truncate to whole milliseconds and can fire a fraction early (#78).
    private sealed class EarlyTimerClock : CelebrationTestClock
    {
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period) =>
            base.CreateTimer(callback, state, dueTime > TimeSpan.FromMilliseconds(1) ? dueTime - TimeSpan.FromMilliseconds(0.5) : dueTime, period);
    }

    // #78: members who went offline at the same instant are delivered together (one grouped
    // card), even when the settle timer wakes half a millisecond before the hold ends.
    // The timer wakes 0.5 ms before the hold ends, and from then on every timestamp read
    // moves 0.3 ms forward (time passing inside the round). Re-reading the clock per member
    // would skip the first (0.2 ms short) and take the other two: a guaranteed split.
    private static async Task SimultaneousOfflineStaysTogether()
    {
        var clock = new EarlyTimerClock();
        long drift = 0;
        var drifting = 0;
        long Stamp()
        {
            var stamp = (long)((double)clock.GetTimestamp() / clock.TimestampFrequency * Stopwatch.Frequency);
            if (Volatile.Read(ref drifting) == 1) Interlocked.Add(ref drift, (long)(0.0003 * Stopwatch.Frequency));
            return stamp + Interlocked.Read(ref drift);
        }
        // The group hold runs on real time; keep it short so the grouped card surfaces.
        var hold = PlayerActivityRuntime.GroupHold;
        PlayerActivityRuntime.GroupHold = TimeSpan.FromMilliseconds(50);
        try {
        await using var f = new Fixture(clock: clock, timestamp: Stamp);
        await f.Observe("online", "online", "online");
        await f.Observe("offline", "offline", "offline");
        for (var round = 0; round < 8 && f.Cards.Seen.Length == 0; round++)
        {
            await CelebrationTestClock.Until(() => f.Clock.NextDelay() is not null || f.Cards.Seen.Length > 0);
            if (f.Cards.Seen.Length > 0) break;
            Volatile.Write(ref drifting, 1);
            f.Clock.Advance(f.Clock.NextDelay()!.Value);
            await Task.Delay(20);
        }
        await f.WaitCount(1);
        await Task.Delay(50);
        var cards = f.Cards.Seen.Select(c => c.Notice.Activity!).ToArray();
        Check(cards.Length == 1 && cards[0].Kind == "Offline" && cards[0].GroupNames?.Length == 3,
            "Simultaneous offline members arrive on one grouped card; seen: " +
            string.Join(" | ", cards.Select(a => a.Kind + ":" + (a.GroupNames is { } g ? string.Join(",", g) : a.Callsign))));
        } finally { PlayerActivityRuntime.GroupHold = hold; }
    }

    private static async Task ShortOfflineDuringGameSettle()
    {
        await using var f = new Fixture();
        await f.Observe("online");
        await f.Observe("inGame");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.Advance(5);
        await f.Observe("offline");
        f.Advance(5);
        await f.Observe("online");
        f.Advance(10);
        var settled = f.Runtime.OfflineSettleWork;
        await CelebrationTestClock.Until(() => settled.IsCompleted || f.Clock.Waiting(TimeSpan.FromSeconds(10)));
        f.Advance(10);
        await settled.WaitAsync(TimeSpan.FromSeconds(2));
        f.Kinds();
    }

    private static async Task DisabledGameDirection()
    {
        await using var f = new Fixture();
        f.Store.Save(f.Store.Read().Value with { StartedGame = false }, f.Store.Read().Revision);
        await f.Observe("online");
        await f.Observe("inGame");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.Advance(20);
        await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
        f.Kinds();
        await f.Observe("online");
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(20)));
        f.Advance(20);
        await f.Runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(2));
        f.Kinds("StoppedGame");
    }

    private static async Task Invalidations()
    {
        foreach (var change in new[] { "settings", "dnd", "logout", "generation", "newGeneration", "account", "dispose", "missing", "privacy", "lease", "policy" })
        {
            await using var f = new Fixture();
            var owner = new BridgeAccountContext("fixture", "fixture", "owner");
            var policies = new NotificationPolicyStore(f.Root);
            if (change == "policy") f.Runtime.ConfigurePolicyOwner(() => owner);
            await f.Observe("online"); await f.Offline("offline");
            var settled = f.Runtime.OfflineSettleWork;
            f.Advance(5);
            switch (change)
            {
                case "settings": f.Store.Save(f.Store.Read().Value with { Offline = false }, f.Store.Read().Revision); break;
                case "dnd":
                    var path = Path.Combine(f.Root, "notification.settings.json");
                    var json = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!.AsObject();
                    json["DoNotDisturb"] = true;
                    File.WriteAllText(path, json.ToJsonString()); break;
                case "logout": await f.Runtime.RetireAccountActivityAsync(); break;
                case "generation": f.Generation++; break;
                case "newGeneration": f.Generation++; await f.Observe("offline"); break;
                case "account": f.Runtime.Reset(); break;
                case "dispose": f.Runtime.Dispose(); break;
                case "missing": await f.Observe(); break;
                case "privacy":
                    await f.Runtime.ObserveAsync(new(1, "fixture", "friends", "friends", 3, true,
                        [new("peer0", "Peer0", "fixture0", "offline", false, false)], () => true)); break;
                case "lease": f.Current = false; break;
                case "policy": policies.Save(owner, policies.Read(owner).Revision, Guid.NewGuid().ToString("N"),
                    [new("friends", NotificationSourceMode.DoNotDisturb)], () => true); break;
            }
            f.Advance(20);
            // Wait for the actual due-time checks; retiring here would mask guard failures.
            await settled.WaitAsync(TimeSpan.FromSeconds(2));
            f.Kinds();
        }
    }

    private static async Task GroupedOffline()
    {
        var hold = PlayerActivityRuntime.GroupHold;
        PlayerActivityRuntime.GroupHold = TimeSpan.FromMilliseconds(20);
        try
        {
            await using var f = new Fixture();
            await f.Observe("online", "online", "online");
            await f.Offline("offline", "offline", "offline");
            f.Advance(19); f.Kinds();
            f.Advance(1); await f.WaitCount(1);
            f.Kinds("Offline");
            var card = f.Cards.Seen.Single();
            Check(card.At >= 20 && card.Notice.Activity?.GroupNames?.Length == 3 &&
                card.Notice.Activity.OnlineNow == 0, "Three settled departures share one card with current counts");
        }
        finally { PlayerActivityRuntime.GroupHold = hold; }
    }

    private static async Task TestCardIsImmediate()
    {
        await using var f = new Fixture();
        await f.Observe("online"); await f.Offline("offline");
        var request = BridgeEnvelope.Request("playerActivity.test", Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 });
        await f.Runtime.DispatchAsync(request);
        Check(f.Cards.Seen.Length == 1 && f.Cards.Seen[0].Notice.Test && f.Cards.Seen[0].At == 0,
            "Device test card is not delayed by pending offline activity");
    }

    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
}
