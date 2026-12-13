using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Wallpapers;
using StarBridge.NativeBridge;

internal static partial class WallpaperDownloadTests
{
    internal static async Task ProfileUnlocksQueueAndEvent()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        var gameRunning = 1;
        using var http = ImagesHttp(_ => Bytes(Original));
        await using var downloads = fixture.Service(http, game: () => Volatile.Read(ref gameRunning) == 1);
        var uri = new Uri("https://profile-fixture.invalid/");
        using var handler = new Handler((_, _) => throw new InvalidOperationException("Unexpected HTTP request"));
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new UnlockObservationVault(),
            new("fixture", uri, uri, uri, "fixture", "fixture", "openid profile.read", "/callback"));
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
            initialSession: new("fixture", "owner", "Synthetic", "fixture-access", DateTimeOffset.MaxValue, ["profile.read"]));
        using var runtime = new AccountBridgeRuntime(host);
        var state = runtime.ProfileUnlocksState!;
        var tracker = new WallpaperUnlocks(downloads);
        tracker.SelectOwner(state.Owner);
        var events = new List<BridgeEnvelope>();
        runtime.EventReady += events.Add;
        void Observe(params ProfileUnlockedItem[] items) =>
            runtime.PublishProfileUnlocksChanged(state, tracker.Observe(items));
        var item = new ProfileUnlockedItem("w93", "2026-11-23T12:34:56Z");
        var disabled = new ProfileUnlockedItem("w95", item.UnlockedAt);

        downloads.SetSettings(new("jp", true));
        runtime.PublishProfileUnlocksChanged(state, tracker.Observe(null));
        Equal(0, events.Count, "404 is silent");
        Observe();
        Observe(item);
        tracker.QueuePending(); // Catalogue will become available after this unlock response.
        Equal(1, events.Count, "new unlock emits an event");
        Equal(AccountBridgeRuntime.ProfileUnlocksChangedEvent, events[0].Name, "bridge event name");
        Equal(state.Generation, events[0].SessionGeneration, "bridge event generation");
        Equal(1, events[0].Payload.GetProperty("schemaVersion").GetInt32(), "event schema");
        Equal(item.ItemId, events[0].Payload.GetProperty("itemIds").EnumerateArray().Single().GetString(), "event ids");
        Observe(item);
        Equal(1, events.Count, "repeat response is silent");

        downloads.Accept(fixture.Signed(1, Pack("p1", Image("w93"), Image("w94")), Pack("p2", Image("w95"))));
        tracker.QueuePending();
        Equal("downloading", downloads.Status("w93").State, "unlocked image queued");
        Equal("downloading", downloads.Status("w94").State, "entire pack queued");
        downloads.Start();
        Equal("downloading", downloads.Status("w93").State, "P2 waits during gameplay");
        Interlocked.Exchange(ref gameRunning, 0);
        await CelebrationTestClock.Until(() => downloads.Status("w93").State == "local" && downloads.Status("w94").State == "local");

        downloads.SetSettings(new("jp", false));
        Observe(item, disabled);
        tracker.QueuePending();
        Equal("thumbnailOnly", downloads.Status("w95").State, "auto-download disabled");
        Equal(2, events.Count, "preference does not suppress the event");
        runtime.PublishProfileUnlocksChanged(state with { Generation = state.Generation + 1 }, ["w96"]);
        Equal(2, events.Count, "stale generation does not publish");
    }

    internal static async Task ProfileUnlocksFirstListLeavesHistoryUnqueued()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        using var http = ImagesHttp(_ => throw new InvalidOperationException("Historical pack must not be downloaded."));
        await using var downloads = fixture.Service(http);
        downloads.SetSettings(new("jp", true));
        downloads.Accept(fixture.Signed(1, Pack("p1", Image("w93"))));
        var tracker = new WallpaperUnlocks(downloads);
        tracker.SelectOwner((new BridgeAccountContext("integration", "scm", "fixture-owner"), 1));

        var added = tracker.Observe([new("w93", "2026-11-23T12:34:56Z")]);
        tracker.QueuePending();

        Equal(0, added.Length, "historical unlock is silent");
        Equal("thumbnailOnly", downloads.Status("w93").State, "historical pack is not queued");
    }

    internal static Task ProfileUnlocksObservationRetriesWithBackoff()
    {
        var clock = new CelebrationTestClock();
        var reads = new WallpaperUnlockReadSchedule(clock);
        var state = new ProfileUnlocksObservation(new BridgeAccountContext("integration", "scm", "fixture-owner"), 1, 0, 0, 0);
        Equal(true, reads.ShouldRead(state), "initial read");
        foreach (var minutes in new[] { 1, 5, 30 })
        {
            reads.DelayRetry();
            clock.Advance(TimeSpan.FromMinutes(minutes) - TimeSpan.FromSeconds(1));
            Equal(false, reads.ShouldRead(state), "backoff still waiting");
            clock.Advance(TimeSpan.FromSeconds(1));
            Equal(true, reads.ShouldRead(state), "retry without a version change");
        }
        reads.DelayRetry();
        clock.Advance(TimeSpan.FromHours(1));
        Equal(false, reads.ShouldRead(state), "retry budget exhausted");
        state = state with { Achievement = 1 };
        Equal(true, reads.ShouldRead(state), "new version gets a fresh attempt");
        reads.DelayRetry();
        clock.Advance(TimeSpan.FromMinutes(1));
        Equal(true, reads.ShouldRead(state), "fresh version also retries");
        reads.MarkObserved();
        clock.Advance(TimeSpan.FromHours(1));
        Equal(false, reads.ShouldRead(state), "completed read settles that version");
        state = state with { Refresh = 1 };
        Equal(true, reads.ShouldRead(state), "another refresh triggers a read");
        return Task.CompletedTask;
    }

    private sealed class UnlockObservationVault : ITokenVault
    {
        public void SaveRefreshToken(string key, string value) => throw new InvalidOperationException("Unexpected vault write");
        public string? LoadRefreshToken(string key) => null;
        public string? LoadActiveAccountKey() => null;
        public void DeleteRefreshToken(string key) { }
    }
}
