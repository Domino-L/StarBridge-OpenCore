using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.NativeBridge;

/// <summary>Where a new top-100 place goes: the overlay, the client's banner, or nowhere; never two of them.</summary>
internal static class LeaderboardPlaceDeliveryTests
{
    private static readonly BridgeAccountContext Owner = new("test", "test", "synthetic");
    private static LeaderboardPlaceNotice Notice(int place = 8, SwiftTrack track = SwiftTrack.Tsg) =>
        new(track, place, 1122000, new DateOnly(2026, 1, 2));

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException("FAIL leaderboard place delivery: " + name);
        Console.WriteLine("PASS leaderboard place delivery: " + name);
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = new(2026, 1, 2, 0, 0, 0, TimeSpan.Zero);
        public override DateTimeOffset GetUtcNow() => Now;
    }

    // The overlay: shows only with the game in the foreground, one at a time.
    private sealed class Overlay : ILeaderboardPlaceSink
    {
        internal volatile bool Foreground = true;
        internal readonly List<LeaderboardPlaceBannerNotice> Shown = [];
        internal int Attempts, Clears;
        internal Func<Task>? BeforeShow;
        public async ValueTask<bool> TryPresentAsync(LeaderboardPlaceBannerNotice notice, CancellationToken token)
        {
            Interlocked.Increment(ref Attempts);
            if (BeforeShow is { } wait) await wait();
            if (!Foreground || !notice.IsCurrent()) return false;
            lock (Shown) Shown.Add(notice);
            return true;
        }
        public void Clear() => Interlocked.Increment(ref Clears);
    }

    private sealed class Fixture : IDisposable
    {
        internal readonly Clock Time = new();
        internal readonly Overlay Sink = new();
        internal readonly List<LeaderboardPlaceNotice> Client = [];
        internal readonly LeaderboardPlaceDelivery Delivery;
        internal volatile bool Running = true;
        internal volatile bool Card = true;
        internal long Generation = 7;
        private readonly SemaphoreSlim _ticks = new(0);
        private int _waits;

        internal Fixture(GlobalQuietRuntime? quiet = null)
        {
            Delivery = new(() => (Owner, Interlocked.Read(ref Generation)), () => Running,
                (generation, notice) => { lock (Client) Client.Add(notice); }, Time,
                async (_, token) => { Interlocked.Increment(ref _waits); await _ticks.WaitAsync(token); });
            Delivery.Configure(Sink, quiet, () => new AchievementReminderSettings(Card));
        }

        internal int Waits => Volatile.Read(ref _waits);
        internal async Task Waiting(int count) => await Until(() => Waits >= count);
        internal void Tick() => _ticks.Release();
        // One retry: let the pump go once and come back to its wait.
        internal async Task Retry() { var before = Waits; Tick(); await Until(() => Waits > before); }
        internal static async Task Until(Func<bool> done)
        {
            var end = DateTime.UtcNow.AddSeconds(10);
            while (!done())
            {
                if (DateTime.UtcNow > end) throw new TimeoutException("Leaderboard place delivery did not settle.");
                await Task.Delay(5);
            }
        }
        public void Dispose() => Delivery.Dispose();
    }

    // Long enough for a wrong extra delivery to show up; nothing in the passing path waits on it.
    private static Task Settle() => Task.Delay(60);

    internal static async Task Run()
    {
        using (var f = new Fixture())
        {
            f.Delivery.Submit(7, Notice());
            await Fixture.Until(() => f.Sink.Shown.Count == 1);
            await Settle();
            Check(f.Sink.Shown.Single() is { Place: 8, Track: SwiftTrack.Tsg, BestMs: 1122000 } && f.Client.Count == 0 &&
                f.Sink.Attempts == 1 && f.Waits == 0, "game in front: the overlay once, nothing in the client, nothing left running");
        }
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice());
            await f.Waiting(1);
            await f.Retry();
            Check(f.Sink.Shown.Count == 0 && f.Client.Count == 0, "game in the background: it waits");
            f.Sink.Foreground = true;
            f.Tick();
            await Fixture.Until(() => f.Sink.Shown.Count == 1);
            await Settle();
            Check(f.Sink.Shown.Count == 1 && f.Client.Count == 0, "back in the game: shown once");
        }
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice());
            await f.Waiting(1);
            f.Running = false;
            f.Tick();
            await Fixture.Until(() => f.Client.Count == 1);
            f.Running = f.Sink.Foreground = true;
            await Settle();
            Check(f.Client.Count == 1 && f.Sink.Shown.Count == 0, "game closed while waiting: the client's banner once, never the overlay too");
        }
        using (var f = new Fixture())
        {
            f.Running = false;
            f.Delivery.Submit(7, Notice());
            await Fixture.Until(() => f.Client.Count == 1);
            Check(f.Sink.Attempts == 0, "game not running: straight to the client");
        }
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice());
            await f.Waiting(1);
            f.Time.Now += LeaderboardPlaceDelivery.MaximumWait;
            await f.Retry();
            Check(f.Sink.Attempts == 2, "ten minutes: still offered");
            f.Time.Now += TimeSpan.FromSeconds(1);
            f.Sink.Foreground = true;
            f.Tick();
            await Settle();
            Check(f.Sink.Shown.Count == 0 && f.Client.Count == 0, "after ten minutes: gone, nowhere shown");
        }
        using (var f = new Fixture { Card = false })
        {
            f.Delivery.Submit(7, Notice());
            f.Running = false;
            f.Delivery.Submit(7, Notice());
            await Settle();
            Check(f.Sink.Attempts == 0 && f.Client.Count == 0, "achievement card switched off: nothing anywhere");
        }
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice());
            await f.Waiting(1);
            f.Card = false;
            f.Sink.Foreground = true;
            f.Tick();
            await Settle();
            f.Card = true;
            await Settle();
            Check(f.Sink.Shown.Count == 0 && f.Client.Count == 0, "card switched off while waiting: dropped");
        }
        await DoNotDisturb();
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice());
            await f.Waiting(1);
            Interlocked.Exchange(ref f.Generation, 8);
            f.Delivery.Invalidate(8);
            Check(f.Sink.Clears == 1, "account switch clears the overlay at once");
            f.Sink.Foreground = true;
            f.Running = false;
            f.Delivery.Submit(7, Notice());
            await Settle();
            Check(f.Sink.Shown.Count == 0 && f.Client.Count == 0, "account switch: the old account's places are gone");
            f.Running = true;
            f.Delivery.Submit(8, Notice(9));
            await Fixture.Until(() => f.Sink.Shown.Count == 1);
            Check(f.Sink.Shown.Single().Place == 9, "the new account's own place still shows");
        }
        using (var f = new Fixture())
        {
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            f.Sink.BeforeShow = () => { entered.TrySetResult(); return release.Task; };
            f.Delivery.Submit(7, Notice());
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Interlocked.Exchange(ref f.Generation, 8);
            f.Delivery.Invalidate(8);
            release.SetResult();
            await Settle();
            Check(f.Sink.Shown.Count == 0 && f.Client.Count == 0, "account switch while it is being handed over");
        }
        using (var f = new Fixture())
        {
            f.Sink.Foreground = false;
            f.Delivery.Submit(7, Notice(1));
            await f.Waiting(1);
            foreach (var place in Enumerable.Range(2, 6)) f.Delivery.Submit(7, Notice(place));
            f.Sink.Foreground = true;
            f.Tick();
            await Fixture.Until(() => { lock (f.Sink.Shown) return f.Sink.Shown.Count == LeaderboardPlaceDelivery.MaximumWaiting; });
            await Settle();
            Check(f.Sink.Shown.Select(n => n.Place).SequenceEqual([1, 4, 5, 6, 7]), "several: one after another, at most five");
        }
        await ClientEvent();
    }

    private static async Task DoNotDisturb()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-place-quiet-" + Guid.NewGuid().ToString("N"));
        try
        {
            using var quiet = new GlobalQuietRuntime(new(root), new Clock(), TimeZoneInfo.Utc, static () => 7);
            quiet.TurnOn(new("untilOff"));
            using (var f = new Fixture(quiet))
            {
                f.Delivery.Submit(7, Notice());
                f.Running = false;
                f.Delivery.Submit(7, Notice());
                await Settle();
                quiet.TurnOff();
                await Settle();
                Check(f.Sink.Attempts == 0 && f.Client.Count == 0, "do not disturb: nothing anywhere, nor when it ends");
            }
            using (var f = new Fixture(quiet))
            {
                f.Sink.Foreground = false;
                f.Delivery.Submit(7, Notice());
                await f.Waiting(1);
                quiet.TurnOn(new("untilOff"));
                f.Sink.Foreground = true;
                f.Tick();
                await Settle();
                Check(f.Sink.Shown.Count == 0, "do not disturb turned on while waiting: dropped");
            }
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private sealed class EventDispatcher : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady;
        internal void Raise(BridgeEnvelope envelope) => EventReady?.Invoke(envelope);
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default) =>
            ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request, new { }), []));
        public void Dispose() { }
    }

    private static async Task ClientEvent()
    {
        var payload = JsonSerializer.SerializeToElement(LeaderboardPlaceDelivery.Payload(Notice(37, SwiftTrack.Orison)));
        Check(payload.EnumerateObject().Count() == 5 && payload.GetProperty("schemaVersion").GetInt32() == 1 &&
            payload.GetProperty("boardId").GetString() == "orison-swift" && payload.GetProperty("place").GetInt32() == 37 &&
            payload.GetProperty("bestMs").GetInt64() == 1122000 && payload.GetProperty("achievedOn").GetString() == "2026-01-02",
            "client event payload");

        var account = new EventDispatcher();
        using var composite = new CompositeBridgeDispatcher(new EventDispatcher(), account, new EventDispatcher());
        BridgeEnvelope Place(int place, long sequence) => BridgeEnvelope.Event(LeaderboardPlaceDelivery.ClientEvent, 7, sequence,
            LeaderboardPlaceDelivery.Payload(Notice(place)));
        async Task<BridgeEnvelope[]> Connect() => (await composite.DispatchAsync(BridgeEnvelope.Request(
            AccountBridgeRequestNames.GetCurrent, Guid.NewGuid().ToString("N"), 7, new { schemaVersion = 1 }))).Events.ToArray();
        static int PlaceOf(BridgeEnvelope envelope) => envelope.Payload.GetProperty("place").GetInt32();

        account.Raise(Place(20, 1));
        account.Raise(Place(19, 2));
        var live = new List<BridgeEnvelope>();
        composite.EventReady += live.Add;
        Check(live.Count == 0 && PlaceOf((await Connect()).Single()) == 19 && (await Connect()).Length == 0,
            "no client: the latest one is kept and sent once after it connects");
        account.Raise(Place(18, 3));
        Check(live.Select(PlaceOf).SequenceEqual([18]) && (await Connect()).Length == 0, "connected client: sent at once, not again");
        composite.EventReady -= live.Add;
        composite.ClientDisconnected();
        account.Raise(Place(17, 4));
        composite.EventReady += live.Add;
        Check(live.Count == 1 && PlaceOf((await Connect()).Single()) == 17, "client gone: kept for the next one");
        composite.EventReady -= live.Add;
        composite.ClientDisconnected();
        account.Raise(Place(16, 5));
        account.Raise(BridgeEnvelope.Event("account.changed", 8, 6, new { schemaVersion = 1 }));
        composite.EventReady += live.Add;
        Check((await Connect()).Length == 0, "account switch: a kept one is dropped");

        var host = new LocalAccountTestHost();
        using var runtime = new AccountBridgeRuntime(host);
        var first = runtime.HostEvent(1, LeaderboardPlaceDelivery.ClientEvent, LeaderboardPlaceDelivery.Payload(Notice()));
        var second = runtime.HostEvent(1, first.Name, first.Payload);
        Check(second.SessionGeneration == 1 && PlaceOf(second) == 8 && second.Sequence > first.Sequence,
            "a kept event is sent with a new number and the same content");
    }
}
