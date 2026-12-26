using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Wallpapers;
using StarBridge.NativeBridge;

internal static partial class WallpaperDownloadTests
{
    private static ScmAccountBridgeHost UnlockHost(HttpMessageHandler handler)
    {
        var uri = new Uri("https://profile-fixture.invalid/");
        var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new UnlockObservationVault(),
            new("fixture", uri, uri, uri, "fixture", "fixture", "openid profile.read profile.write", "/callback"));
        return new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
            initialSession: new("fixture", "owner", "Synthetic", "fixture-access", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]));
    }

    private sealed class LedgerHandler : HttpMessageHandler
    {
        private bool _redeemed;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            string body;
            if (path.EndsWith("/redemptions", StringComparison.Ordinal) && request.Method == HttpMethod.Post)
            {
                _redeemed = true;
                body = """{"itemId":"w93","price":1,"balance":2}""";
            }
            else if (path.EndsWith("/unlocks", StringComparison.Ordinal) && request.Method == HttpMethod.Get)
                body = _redeemed
                    ? """{"schemaVersion":1,"unlocked":[{"itemId":"w93","unlockedAt":"2026-11-23T12:34:56Z"}]}"""
                    : """{"schemaVersion":1,"unlocked":[]}""";
            else throw new InvalidOperationException("Unexpected ledger request");
            return Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.OK)
            {
                Content = new StringContent(body, System.Text.Encoding.UTF8, "application/json")
            });
        }
    }

    private static async Task RedemptionReopensObservedLedger()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        using var handler = new LedgerHandler();
        using var host = UnlockHost(handler);
        using var runtime = new AccountBridgeRuntime(host);
        await using var downloads = fixture.Service(currentGeneration: () => runtime.Generation);
        downloads.SetSettings(new("jp", true));
        downloads.Accept(fixture.Signed(1, Pack("mixed", Image("w93"), Image("w94"))));
        var tracker = new WallpaperUnlocks(downloads);
        var reads = new WallpaperUnlockReadSchedule(TimeProvider.System);
        var initial = runtime.ProfileUnlocksState!;
        async Task ObserveOnce()
        {
            var state = runtime.ProfileUnlocksState!;
            tracker.SelectOwner(state.Owner);
            if (!reads.ShouldRead(state)) return;
            tracker.Observe(await runtime.ReadProfileUnlocksAsync(state, CancellationToken.None));
            reads.MarkObserved();
            tracker.QueuePending();
        }

        await ObserveOnce();
        Check(!reads.ShouldRead(initial), "initial empty ledger settled");
        await host.SendPointsAsync(initial.Context, initial.Generation,
            new(AccountBridgeRuntime.PointsRedeem, Redemption: new(Guid.NewGuid().ToString(), "w93", 1)),
            CancellationToken.None);
        Equal(initial with { Redemption = initial.Redemption + 1 }, runtime.ProfileUnlocksState,
            "only redemption changed");
        var bridge = new WallpaperBridge(downloads, () => runtime.Generation,
            () => (initial.Context, runtime.Generation), IgnoreImages);
        var request = BridgeEnvelope.Request("wallpapers.downloadPack", "fixture", initial.Generation,
            new { schemaVersion = 1, packId = "mixed", reason = "automatic", imageIds = new[] { "w93" } }, initial.Context);
        var reply = (await bridge.DispatchAsync(request)).Response;
        Equal("w93", reply.Payload.GetProperty("result").GetProperty("skipped")[0].GetString(), "stale list reports skip");
        Equal("thumbnailOnly", downloads.Status("w93").State, "candidate alone cannot grant ownership");
        await ObserveOnce();
        tracker.Observe(null);
        Equal("downloading", downloads.Status("w93").State, "redemption queued and failed read retained it");
        Equal("thumbnailOnly", downloads.Status("w94").State, "locked sibling still excluded");
    }

    private static async Task LogoutFencesTransfersBeforeObservation()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        using var handler = new LedgerHandler();
        using var host = UnlockHost(handler);
        var owner = host.ProfileUnlocksOwner!.Value;
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var active = Image("w93");
        var waiting = Image("w94");
        var waitingCalls = 0;
        using var http = new HttpClient(new Handler(async (request, token) =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith(active.FileName, StringComparison.Ordinal))
            {
                started.TrySetResult();
                await release.Task.WaitAsync(Timeout, token);
            }
            if (path.EndsWith(waiting.FileName, StringComparison.Ordinal)) Interlocked.Increment(ref waitingCalls);
            return Bytes(Original);
        }));
        await using var downloads = fixture.Service(http, currentGeneration: () => host.Generation);
        downloads.SetSettings(new("jp", true));
        downloads.Accept(fixture.Signed(1, Pack("mixed", active, waiting, Image("w54"))));
        downloads.SelectGeneration(owner.Generation);
        downloads.ObserveOwned(owner.Generation, ["w93", "w94"]);
        downloads.QueueUnlockedPacks();
        var directory = Path.Combine(fixture.Root, "mixed");
        Directory.CreateDirectory(directory);
        File.WriteAllBytes(Path.Combine(directory, waiting.FileName) + ".part", [1]);
        downloads.Start();
        await started.Task.WaitAsync(Timeout);
        try
        {
            await host.LogoutAsync(owner.Context, CancellationToken.None);
            Check(host.Generation != owner.Generation, "real logout advanced generation");
        }
        finally { release.TrySetResult(); }
        await CelebrationTestClock.Until(() => downloads.Status("w54").ReadyForUse);
        Equal(0, Volatile.Read(ref waitingCalls), "stale queued transfer never started");
        foreach (var image in new[] { active, waiting })
        {
            var path = Path.Combine(directory, image.FileName);
            Check(!File.Exists(path) && !File.Exists(path + ".part"), "no stale final or partial file");
            Equal("thumbnailOnly", downloads.Status(image.Id).State, "stale job removed");
        }
    }

    internal static async Task ProfileUnlocksQueueAndEvent()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        var gameRunning = 1;
        using var http = ImagesHttp(_ => Bytes(Original));
        await using var downloads = fixture.Service(http, game: () => Volatile.Read(ref gameRunning) == 1);
        using var handler = new Handler((_, _) => throw new InvalidOperationException("Unexpected HTTP request"));
        using var host = UnlockHost(handler);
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
        Equal("thumbnailOnly", downloads.Status("w94").State, "locked sibling excluded");
        downloads.Start();
        Equal("downloading", downloads.Status("w93").State, "P2 waits during gameplay");
        Interlocked.Exchange(ref gameRunning, 0);
        await CelebrationTestClock.Until(() => downloads.Status("w93").State == "local");

        downloads.SetSettings(new("jp", false));
        Observe(item, disabled);
        tracker.QueuePending();
        Equal("thumbnailOnly", downloads.Status("w95").State, "auto-download disabled");
        Equal(2, events.Count, "preference does not suppress the event");
        runtime.PublishProfileUnlocksChanged(state with { Generation = state.Generation + 1 }, ["w96"]);
        Equal(2, events.Count, "stale generation does not publish");
    }

    internal static async Task ProfileUnlocksFirstListBackfillsSilently()
    {
        using var fixture = new Fixture(Path.GetTempPath());
        await using var downloads = fixture.Service();
        downloads.SetSettings(new("jp", true));
        downloads.Accept(fixture.Signed(1, Pack("p1", Image("w93"))));
        var tracker = new WallpaperUnlocks(downloads);
        tracker.SelectOwner((new BridgeAccountContext("integration", "scm", "fixture-owner"), 1));

        var added = tracker.Observe([new("w93", "2026-11-23T12:34:56Z")]);
        tracker.QueuePending();

        Equal(0, added.Length, "historical unlock is silent");
        Equal("downloading", downloads.Status("w93").State, "missing historical image queued");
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
