using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Wallpapers;
using StarBridge.NativeBridge;

internal static partial class WallpaperDownloadTests
{
    private static readonly WallpaperRoute[] Routes =
    [
        new("jp", new("https://jp.invalid/downloads/profile-wallpapers/")),
        new("hk", new("https://hk.invalid/downloads/profile-wallpapers/"))
    ];
    private static readonly byte[] BuiltIn = [0xff, 0xd8, 0xff, 0xd9];
    private static readonly byte[] Original = [1, 2, 3, 4, 5, 6];
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(8);
    private static readonly Action<string, string, int> IgnoreImages = (_, _, _) => { };
    private static readonly Action<string, string, long?> IgnoreRoutes = (_, _, _) => { };

    internal static Task Run() => Run(report: false);

    internal static async Task Run(bool report)
    {
        Func<Task>[] cases =
        [
            OwnedBackfillFiltersMixedPack,
            DisabledBlocksAllAutomaticImages,
            ClearPersistsAndPreservesUnrelatedFiles,
            RedemptionReopensObservedLedger,
            LogoutFencesTransfersBeforeObservation,
            SwitchCancelsOnlyOldAutomaticRequests,
            SwitchPreservesSharedRequests,
            ManifestRefreshPublishesThroughComposite,
            ManifestSubscribersAreIsolated,
            SignedManifestAndRollback,
            ProbeSelectionCacheAndInvalidation,
            SlowMirrorContinuesFromPartial,
            SlowAndFailedSwitchesAreBounded,
            ManualLineNeverFallsBack,
            PrioritiesAndGamePause,
            PartialAndIntegrityRetry,
            VisitorQuotaPinAndWithdrawal,
            CurrentOriginalStaysDuringUpdate,
            DiskFullStopsAndRetryResumes,
            RemovedOriginalNeedsProof,
            BundledTransitionAndVisitorPrivacy,
            TamperedBundledCopyDoesNotBecomeLocal,
            DeferredDeleteYieldsToNewPin,
            CorruptManifestRecoversOfflineAndKeepsFloor,
            SitesAllowHongKongOnly,
            ThirdSiteIsTriedAfterTwoFail,
            PublicGateFencesBackgroundImages
        ];
        var passed = 0;
        foreach (var test in cases)
        {
            await test();
            passed++;
            if (report) Console.WriteLine($"PASS {test.Method.Name}");
        }
        UnsafePathsAreRejected();
        if (report)
        {
            Console.WriteLine("PASS UnsafePathsAreRejected (additional path checks)");
            Console.WriteLine($"Wallpaper downloads: {passed}/{cases.Length} passed, 0 failed.");
        }
    }

    private static async Task PublicGateFencesBackgroundImages()
    {
        using var fixture = new Fixture();
        var allowed = true;
        var network = new DeviceNetworkAdmission(() => allowed);
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        using var http = new HttpClient(new Handler(async (request, token) =>
        {
            Interlocked.Increment(ref calls);
            Check(request.Headers.Authorization is null && !request.Headers.Contains("Cookie"), "wallpaper request is anonymous");
            using var registration = token.Register(() => cancelled.TrySetResult());
            entered.TrySetResult();
            await release.Task;
            token.ThrowIfCancellationRequested();
            return Bytes(Original);
        }));
        await using var service = fixture.Service(http, publicNetwork: network);
        service.Accept(fixture.Signed(1, Pack("p1", Image("w11"))));
        service.SetSettings(new("jp", false));
        service.Start();
        var download = service.DownloadAsync("w11", WallpaperPriority.Visitor, true, CancellationToken.None);
        try
        {
            await entered.Task.WaitAsync(Timeout);
            allowed = false;
            var drain = network.PauseAsync();
            await cancelled.Task.WaitAsync(Timeout);
            Check(!drain.IsCompleted && !await service.RefreshAsync(CancellationToken.None),
                "wallpaper manifest and image work obey the public transition");
            release.TrySetResult();
            await drain.WaitAsync(Timeout);
            Check((await download.WaitAsync(Timeout)).LocalPath is null && calls == 1,
                "cancelled wallpaper is not published and offline refresh stays local");
        }
        finally { release.TrySetResult(); }
    }

    private static async Task SignedManifestAndRollback()
    {
        using var fixture = new Fixture();
        var older = fixture.Signed(1, Pack("p1", Image("w54")));
        var newer = fixture.Signed(2, Pack("p1", Image("w54")));
        Directory.CreateDirectory(fixture.Assets);
        File.WriteAllBytes(Path.Combine(fixture.Assets, "manifest-snapshot.json"), older.Manifest);
        File.WriteAllBytes(Path.Combine(fixture.Assets, "manifest-snapshot.json.sig"), older.Signature);
        await using (var service = fixture.Service())
        {
            Equal(1L, service.Manifest!.ManifestVersion, "signed offline snapshot");
            var changed = newer with { Manifest = [.. newer.Manifest, (byte)' '] };
            Throws<InvalidDataException>(() => service.Accept(changed));
            var unknown = newer with { Signature = JsonSerializer.SerializeToUtf8Bytes(new { signatureKeyId = "unknown", signature = "AA==" }) };
            Throws<InvalidDataException>(() => service.Accept(unknown));
            Equal(true, service.Accept(newer), "higher version accepted");
            Equal(false, service.Accept(newer), "identical version retained");
            Throws<InvalidDataException>(() => service.Accept(fixture.Signed(2, Pack("p2", Image("w53")))));
            Throws<InvalidDataException>(() => service.Accept(older));
        }
        await using var reopened = fixture.Service();
        Equal(2L, reopened.Manifest!.ManifestVersion, "higher version survives restart");
        Throws<InvalidDataException>(() => reopened.Accept(older));
    }

    private static async Task ProbeSelectionCacheAndInvalidation()
    {
        var clock = new CelebrationTestClock();
        var calls = new ConcurrentQueue<string>();
        var logs = new ConcurrentQueue<string>();
        var slow = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        var initial = true;
        using var http = new HttpClient(new Handler((request, _) =>
        {
            Equal("probe.txt", Path.GetFileName(request.RequestUri!.AbsolutePath), "only bandwidth probe");
            calls.Enqueue(request.RequestUri.Host);
            return initial && request.RequestUri.Host == "jp.invalid" ? slow.Task : Task.FromResult(Bytes([1]));
        }));
        var transport = new WallpaperTransport(http, Routes, clock, (line, reason, _) => logs.Enqueue(line + ":" + reason));
        var measuring = transport.OrderAsync("auto", CancellationToken.None);
        await CelebrationTestClock.Until(() => calls.Count == 2);
        clock.Advance(TimeSpan.FromMilliseconds(100));
        slow.SetResult(Bytes([1]));
        Equal("hk", (await measuring)[0].Id, "fastest probe selected");
        initial = false;
        clock.Advance(TimeSpan.FromHours(6) - TimeSpan.FromSeconds(1));
        await transport.OrderAsync("auto", CancellationToken.None);
        Equal(2, calls.Count, "cached for six hours");
        clock.Advance(TimeSpan.FromSeconds(1));
        await transport.OrderAsync("auto", CancellationToken.None);
        Equal(4, calls.Count, "cache expiry");
        transport.NetworkChanged();
        await transport.OrderAsync("auto", CancellationToken.None);
        Equal(6, calls.Count, "network change re-probes both");
        Check(logs.Contains("jp:network-changed") || logs.Contains("hk:network-changed"), "winner logged without a URL");
        await transport.RouteFailedAsync(Routes[0], "auto", CancellationToken.None);
        Equal(8, calls.Count, "route failure re-probes both");
    }

    private static async Task SlowMirrorContinuesFromPartial()
    {
        using var timeout = new CancellationTokenSource(Timeout);
        var fakeTime = new CelebrationTestClock();
        var first = new PausingStream([1, 2], fakeTime);
        var second = new PausingStream([3, 4], fakeTime);
        var calls = new ConcurrentQueue<(string, long?)>();
        using var http = new HttpClient(new Handler((request, _) =>
        {
            if (IsProbe(request)) return Task.FromResult(Bytes([1]));
            var start = request.Headers.Range?.Ranges.Single().From;
            calls.Enqueue((request.RequestUri!.Host, start));
            if (request.RequestUri.Host == "jp.invalid") return Task.FromResult(StreamBytes(first, 0, 6));
            return Task.FromResult(StreamBytes(second, 2, 6));
        }));
        var transport = new WallpaperTransport(http, Routes, fakeTime, IgnoreRoutes);
        var transfer = new WallpaperTransport.Transfer { Route = Routes[0] };
        await using var fixture = new Fixture();
        var path = Path.Combine(fixture.Root, "transfer.jpg");
        var result = fixture.TrackTransfer(timeout,
            transport.DownloadAsync("p1", Image("w54"), path, "auto", transfer, _ => { }, timeout.Token));
        var slowWindow = TimeSpan.FromSeconds(15);
        await first.WaitForReadTimerAsync(slowWindow, timeout.Token);
        fakeTime.Advance(slowWindow);
        await second.WaitForReadTimerAsync(TimeSpan.FromSeconds(45), timeout.Token);
        fakeTime.Advance(slowWindow); // The first route was also slow. Stay on the second.
        Check(!result.IsCompleted, "both slow keep the second body read pending");
        second.Resume.SetResult([5, 6]);
        await result;
        Check(calls.SequenceEqual(new[] { ("jp.invalid", (long?)null), ("hk.invalid", (long?)2) }), "slow switch preserves Range");
        Equal(1, transfer.Switches, "both slow keep the second route");
        Check(File.ReadAllBytes(path + ".part").SequenceEqual(Original), "complete ranged content");
    }

    private static async Task SlowAndFailedSwitchesAreBounded()
    {
        using var timeout = new CancellationTokenSource(Timeout);
        var fakeTime = new CelebrationTestClock();
        var slow = new PausingStream([1, 2], fakeTime);
        var calls = new ConcurrentQueue<(string, long?)>();
        var jp = 0;
        using var http = new HttpClient(new Handler((request, _) =>
        {
            if (IsProbe(request)) return Task.FromResult(Bytes([1]));
            var host = request.RequestUri!.Host;
            var start = request.Headers.Range?.Ranges.Single().From;
            calls.Enqueue((host, start));
            if (host == "hk.invalid") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
            return Task.FromResult(++jp == 1 ? StreamBytes(slow, 0, 6) :
                new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        }));
        var transport = new WallpaperTransport(http, Routes, fakeTime, IgnoreRoutes);
        var transfer = new WallpaperTransport.Transfer { Route = Routes[0] };
        await using var fixture = new Fixture();
        var dest = Path.Combine(fixture.Root, "bounded.jpg");
        var task = fixture.TrackTransfer(timeout,
            transport.DownloadAsync("p1", Image("w54"), dest, "auto", transfer, _ => { }, timeout.Token));
        var slowWindow = TimeSpan.FromSeconds(15);
        await slow.WaitForReadTimerAsync(slowWindow, timeout.Token);
        fakeTime.Advance(slowWindow);
        await ThrowsAsync<WallpaperNetworkException>(() => task);
        Equal(2, transfer.Switches, "single file switch ceiling");
        Check(calls.SequenceEqual(new[] { ("jp.invalid", (long?)null), ("hk.invalid", (long?)2), ("jp.invalid", (long?)2) }),
            "failure after slow switch uses Range on the final route");
        await ThrowsAsync<WallpaperNetworkException>(() => transport.DownloadAsync("p1", Image("w54"), dest,
            "auto", transfer, _ => { }, timeout.Token));
        Equal(2, transfer.Switches, "retry keeps per-file switch limit");
    }

    private static async Task ManualLineNeverFallsBack()
    {
        using var fixture = new Fixture();
        var calls = new ConcurrentQueue<string>();
        using var http = new HttpClient(new Handler((request, _) =>
        {
            calls.Enqueue(request.RequestUri!.Host);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        }));
        var transport = new WallpaperTransport(http, Routes, TimeProvider.System, IgnoreRoutes);
        var error = await ThrowsAsync<WallpaperNetworkException>(() => transport.DownloadAsync("p1", Image("w54"),
            Path.Combine(fixture.Root, "manual.jpg"), "hk", new(), _ => { }, CancellationToken.None));
        Equal("wallpaper.manual_unavailable", error.Message, "manual line failure code");
        Check(calls.SequenceEqual(["hk.invalid"]), "manual line has no probe and no automatic switch");
    }

    private static async Task SitesAllowHongKongOnly()
    {
        static string Site(string host) => $"https://{host}/downloads/profile-wallpapers/manifest.json";
        static string Ids(string json) => string.Join(",", WallpaperHost.ParseRoutes(json).Select(route => route.Id));
        Equal("hk,jp", Ids($$"""{"jp":"{{Site("jp.example.com")}}","hk":"{{Site("hk.example.com")}}"}"""),
            "old jp + hk pair still reads");
        Equal("hk", Ids($$"""{"hk":"{{Site("hk.example.com")}}"}"""), "Hong Kong alone is enough");
        Equal("hk,hk-b", Ids($$"""{"hk":"{{Site("hk.example.com")}}","hk-b":"{{Site("hk2.example.com")}}"}"""),
            "several Hong Kong sites");
        Equal("hk-b", Ids($$"""{"hk-b":"{{Site("hk2.example.com")}}"}"""), "a named Hong Kong site alone");
        foreach (var (json, label) in new[]
        {
            ($$"""{"jp":"{{Site("jp.example.com")}}"}""", "Japan alone"),
            ($$"""{"hk":"{{Site("hk.example.com")}}","us":"{{Site("us.example.com")}}"}""", "unknown site"),
            ($$"""{"hk-B":"{{Site("hk.example.com")}}"}""", "upper-case name"),
            ($$"""{"hk-":"{{Site("hk.example.com")}}"}""", "empty name"),
            ($$"""{"hk":"https://hk.invalid/downloads/profile-wallpapers/manifest.json"}""", "placeholder host"),
            ($$"""{"hk":"http://hk.example.com/downloads/profile-wallpapers/manifest.json"}""", "plain http"),
            ($$"""{"hk":"{{Site("hk.example.com")}}?x=1"}""", "query"),
            ($$"""{"hk":"https://hk.example.com/other/manifest.json"}""", "other path"),
            ($$"""{"hk":"{{Site("hk.example.com")}}","hk-b":"{{Site("hk.example.com")}}"}""", "same directory twice"),
            ($$"""{"hk":"{{Site("a.example.com")}}","hk-b":"{{Site("b.example.com")}}","hk-c":"{{Site("c.example.com")}}","hk-d":"{{Site("d.example.com")}}","jp":"{{Site("e.example.com")}}"}""", "more than four"),
            ("{}", "empty"),
            ("not json", "not json"),
            ("", "blank")
        })
            Equal("", Ids(json), label);

        using var http = new HttpClient(new Handler((_, _) =>
            throw new InvalidOperationException("manual line must not probe")));
        WallpaperRoute[] routes =
        [
            new("hk", new("https://hk.example.com/downloads/profile-wallpapers/")),
            new("hk-b", new("https://hk2.example.com/downloads/profile-wallpapers/")),
            new("jp", new("https://jp.example.com/downloads/profile-wallpapers/"))
        ];
        var transport = new WallpaperTransport(http, routes, TimeProvider.System, IgnoreRoutes);
        var hk = await transport.OrderAsync("hk", CancellationToken.None);
        Equal("hk,hk-b", string.Join(",", hk.Select(route => route.Id)), "manual Hong Kong covers every Hong Kong site");
        var jp = await transport.OrderAsync("jp", CancellationToken.None);
        Equal("jp", string.Join(",", jp.Select(route => route.Id)), "manual Japan stays Japan");
        Equal("hk,jp", string.Join(",", transport.Lines), "configured lines group the Hong Kong sites");
        var hkOnly = new WallpaperTransport(http, routes[..2], TimeProvider.System, IgnoreRoutes);
        Equal("hk", string.Join(",", hkOnly.Lines), "Hong Kong only has one line");
        Equal("auto", hkOnly.Effective("jp"), "a saved Japan line runs as auto when Japan is not configured");
        Equal("hk", hkOnly.Effective("hk"), "a configured manual line stays");
        Equal("auto", hkOnly.Effective("auto"), "auto stays auto");
        Equal("jp", transport.Effective("jp"), "Japan stays when it is configured");
    }

    // Review P2 (11-28): with three Hong Kong sites, two failing ones do not hide the third.
    private static async Task ThirdSiteIsTriedAfterTwoFail()
    {
        using var timeout = new CancellationTokenSource(Timeout);
        var calls = new ConcurrentQueue<string>();
        using var http = new HttpClient(new Handler((request, _) =>
        {
            var host = request.RequestUri!.Host;
            calls.Enqueue(host);
            return Task.FromResult(host == "hk3.invalid" ? Bytes(Original)
                : new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        }));
        WallpaperRoute[] routes =
        [
            new("hk", new("https://hk1.invalid/downloads/profile-wallpapers/")),
            new("hk-b", new("https://hk2.invalid/downloads/profile-wallpapers/")),
            new("hk-c", new("https://hk3.invalid/downloads/profile-wallpapers/"))
        ];
        var transport = new WallpaperTransport(http, routes, TimeProvider.System, IgnoreRoutes);
        var transfer = new WallpaperTransport.Transfer();
        await using var fixture = new Fixture();
        var dest = Path.Combine(fixture.Root, "third.jpg");
        await transport.DownloadAsync("p1", Image("w54"), dest, "hk", transfer, _ => { }, timeout.Token);
        Check(File.ReadAllBytes(dest + ".part").SequenceEqual(Original), "the third site delivered the file");
        Check(calls.SequenceEqual(["hk1.invalid", "hk2.invalid", "hk3.invalid"]),
            "each site is tried once, in order");
        Equal(2, transfer.Switches, "two switches reach the third site");
    }

    private static async Task PrioritiesAndGamePause()
    {
        using var fixture = new Fixture();
        var inGame = 1;
        var files = new ConcurrentQueue<string>();
        using var http = ImagesHttp(request =>
        {
            files.Enqueue(Path.GetFileName(request.RequestUri!.AbsolutePath));
            return Bytes(Original);
        });
        await using var service = fixture.Service(http, game: () => Volatile.Read(ref inGame) == 1);
        service.Accept(fixture.Signed(1, Pack("p1", Image("w11"), Image("w12"), Image("w13"))));
        service.SetSettings(new("jp", false));
        service.DownloadPack("p1", true);
        Equal("thumbnailOnly", service.Status("w11").State, "automatic pack preference");
        service.DownloadPack("p1", false);
        await service.DownloadAsync("w12", WallpaperPriority.Visitor, false, CancellationToken.None);
        service.ObserveCurrent("w13");
        service.Start();
        await CelebrationTestClock.Until(() => service.Status("w12").State == "local");
        Check(files.SequenceEqual([Image("w13").FileName, Image("w12").FileName]), "P0 then P1, P2 paused in game");
        Interlocked.Exchange(ref inGame, 0);
        await CelebrationTestClock.Until(() => service.Status("w11").State == "local");
        Equal(Image("w11").FileName, files.Last(), "P2 resumes after game exits");
    }

    private static async Task PartialAndIntegrityRetry()
    {
        using var fixture = new Fixture();
        var calls = new ConcurrentQueue<long?>();
        using var http = ImagesHttp(request =>
        {
            var offset = request.Headers.Range?.Ranges.Single().From;
            calls.Enqueue(offset);
            return offset == 2 ? StreamBytes(new MemoryStream([0, 0, 0, 0]), 2, 6) : Bytes(Original);
        });
        await using var service = fixture.Service(http);
        var image = Image("w54");
        service.Accept(fixture.Signed(1, Pack("p1", image)));
        var target = Path.Combine(fixture.Root, "p1", image.FileName);
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        File.WriteAllBytes(target + ".part", [1, 2]);
        service.Start();
        var status = await service.PrepareAsync(image.Id, CancellationToken.None).WaitAsync(Timeout);
        Check(status.ReadyForUse && status.LocalPath == target, "successful verified retry publishes full file");
        Check(calls.SequenceEqual([2L, null]), "integrity failure discards partial and retries once");
        Check(!File.Exists(target + ".part"), "partial atomically promoted");

        using var failing = ImagesHttp(_ => Bytes([5, 5, 5, 5, 5, 5]));
        using var next = new Fixture();
        await using var rejected = next.Service(failing);
        rejected.Accept(next.Signed(1, Pack("p1", image)));
        rejected.Start();
        var result = await rejected.PrepareAsync(image.Id, CancellationToken.None).WaitAsync(Timeout);
        Check(!result.ReadyForUse && result.LocalPath is null && result.Error == "wallpaper.integrity",
            "second integrity failure stops and never exposes a file");
    }

    private static async Task VisitorQuotaPinAndWithdrawal()
    {
        Equal(300L * 1024 * 1024, WallpaperStorage.VisitorLimit, "production visitor cap");
        using var fixture = new Fixture();
        using var http = ImagesHttp(_ => Bytes(Original));
        var clock = new CelebrationTestClock();
        await using var service = fixture.Service(http, clock, visitorLimit: Original.Length * 2);
        var a = Image("w1");
        var b = Image("w2");
        var c = Image("w3");
        var d = Image("w4");
        service.Accept(fixture.Signed(1, Pack("p1", a), Pack("p2", b, c, d)));
        service.Start();
        async Task Visit(WallpaperImage image)
        {
            await service.DownloadAsync(image.Id, WallpaperPriority.Visitor, true, CancellationToken.None).WaitAsync(Timeout);
            clock.Advance(TimeSpan.FromSeconds(1));
        }
        await Visit(a);
        service.ObserveCurrent(a.Id);
        await Visit(b);
        await Visit(c);
        var bridge = new WallpaperBridge(service, () => 1, () => (null, 1), IgnoreImages);
        var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("wallpapers.imageStatus", "fixture", 1,
            new { schemaVersion = 1, imageId = b.Id, audience = "visitor" }))).Response;
        Check(response.Payload.GetProperty("result").GetProperty("localPath").GetString() is not null,
            "visitor imageStatus refreshes b and makes c least recently used");
        await Visit(d);
        Check(service.Status(a.Id).LocalPath is not null && service.Status(b.Id).LocalPath is not null &&
            service.Status(c.Id).LocalPath is null && service.Status(d.Id).LocalPath is not null, "visitor LRU retains pin");
        Throws<InvalidOperationException>(() => service.DeletePack("p1"));
        var pinnedPath = service.Status(a.Id).LocalPath!;
        service.Accept(fixture.Signed(2, Pack("p1", a) with { Withdrawn = true, Images = [] }, Pack("p2", b, c, d)));
        Check(!File.Exists(pinnedPath), "withdrawal deletes the pinned file");
        Equal("w54", service.Status(a.Id).FallbackId, "withdrawal uses w54");
        await using var reopened = fixture.Service(http, clock);
        Equal("w54", reopened.Status(a.Id).FallbackId, "withdrawal tombstone works offline after restart");
    }

    private static async Task CurrentOriginalStaysDuringUpdate()
    {
        using var fixture = new Fixture();
        var nextBytes = new byte[] { 4, 3, 2, 1 };
        var previous = Image("w12");
        var next = Image("w12", nextBytes);
        using var http = ImagesHttp(request => Bytes(request.RequestUri!.AbsolutePath.EndsWith(next.FileName,
            StringComparison.Ordinal) ? nextBytes : Original));
        await using (var first = fixture.Service(http))
        {
            first.Accept(fixture.Signed(1, Pack("p1", previous)));
            first.ObserveCurrent(previous.Id);
            first.Start();
            await CelebrationTestClock.Until(() => first.Status(previous.Id).ReadyForUse);
        }
        await using var pending = fixture.Service(http);
        var existing = pending.Status(previous.Id).LocalPath!;
        pending.Accept(fixture.Signed(2, Pack("p1", next)));
        var revalidating = pending.Status(next.Id);
        Check(revalidating.LocalPath == existing && !revalidating.ReadyForUse, "previous verified image remains visible");
        pending.Start();
        await CelebrationTestClock.Until(() => pending.Status(next.Id).ReadyForUse);
        var updated = pending.Status(next.Id).LocalPath!;
        Check(updated.EndsWith(next.FileName, StringComparison.Ordinal) && !File.Exists(existing), "new pin replaces old file");
    }

    private static async Task DiskFullStopsAndRetryResumes()
    {
        using var fixture = new Fixture();
        var requests = 0;
        long free = 0;
        using var http = ImagesHttp(_ => { Interlocked.Increment(ref requests); return Bytes(Original); });
        await using var service = fixture.Service(http, free: _ => Interlocked.Read(ref free));
        service.Accept(fixture.Signed(1, Pack("p1", Image("w1"), Image("w2"))));
        service.DownloadPack("p1", false);
        service.Start();
        await CelebrationTestClock.Until(() => service.Status("w1").RequiredMb.HasValue);
        Equal(1L, service.Status("w1").RequiredMb!.Value, "disk requirement rounded up");
        Equal(0, Volatile.Read(ref requests), "queue halted before network");
        Interlocked.Exchange(ref free, 1024);
        service.Retry("w1");
        await CelebrationTestClock.Until(() => service.Status("w2").State == "local");
        Equal(2, Volatile.Read(ref requests), "manual retry resumes stopped queue");
    }

    private static async Task RemovedOriginalNeedsProof()
    {
        using var fixture = new Fixture();
        const string id = "sc-21";
        const string visitor = "sc-38";
        Directory.CreateDirectory(Path.Combine(fixture.Assets, "thumbs"));
        File.WriteAllBytes(Path.Combine(fixture.Assets, id + ".jpg"), Original);
        File.WriteAllBytes(Path.Combine(fixture.Assets, "thumbs", id + ".jpg"), Original);
        var image = Image(id);
        await using (var service = fixture.Service())
        {
            service.ObserveCurrent(id);
            Equal("unknown", service.Status(id).State, "upgrade residual is not a trusted original");
            service.Accept(fixture.Signed(1, Pack("p1", image, Image(visitor))));
            var pending = service.Status(id);
            Check(pending.LocalPath is null && pending.ThumbnailPath is not null &&
                pending.State == "downloading", "current queues after proof and uses verified thumbnail");
            service.ObserveVisitor(visitor);
            Equal("downloading", service.Status(visitor, true).State, "never installed visitor queues");
            Throws<InvalidOperationException>(() => service.DeletePack("p1"));
        }
        Directory.CreateDirectory(Path.Combine(fixture.Root, "p1"));
        File.WriteAllBytes(Path.Combine(fixture.Root, "p1", image.FileName), Original);
        await using var restored = fixture.Service();
        Check(restored.Status(id).ReadyForUse, "signed cache works without bundled original");
    }

    private static async Task BundledTransitionAndVisitorPrivacy()
    {
        using var fixture = new Fixture();
        var bundled = "formation-flight";
        Directory.CreateDirectory(Path.Combine(fixture.Assets, "thumbs"));
        var original = Path.Combine(fixture.Assets, bundled + ".jpg");
        File.WriteAllBytes(original, BuiltIn);
        File.WriteAllBytes(Path.Combine(fixture.Assets, "thumbs", bundled + ".jpg"), BuiltIn);
        var image = Image(bundled, BuiltIn);
        var signed = fixture.Signed(1, Pack("p1", image));
        await using (var service = fixture.Service())
        {
            service.Accept(signed);
            service.ObserveCurrent(bundled);
            var local = service.Status(bundled).LocalPath!;
            Check(local != original && File.ReadAllBytes(local).SequenceEqual(BuiltIn), "legacy original copied into content-addressed cache");
            Throws<InvalidOperationException>(() => service.DeletePack("p1"));
        }
        File.Delete(original);
        await using var reopened = fixture.Service();
        Check(reopened.Status(bundled).ReadyForUse, "copied original survives removal from installer");
        var bridge = new WallpaperBridge(reopened, () => 1, () => (null, 1), IgnoreImages);
        var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("wallpapers.imageStatus", "fixture", 1,
            new { schemaVersion = 1, imageId = bundled, audience = "visitor" }))).Response;
        var result = response.Payload.GetProperty("result");
        Check(result.GetProperty("localPath").GetString() is not null &&
            result.GetProperty("thumbnailPath").GetString() is not null &&
            !result.TryGetProperty("error", out _) &&
            !result.TryGetProperty("requiredMb", out _) &&
            !result.TryGetProperty("guidance", out _) &&
            !result.GetProperty("readyForUse").GetBoolean() &&
            !result.TryGetProperty("unlocks", out _), "visitor receives only display status");
    }

    private static async Task TamperedBundledCopyDoesNotBecomeLocal()
    {
        using var fixture = new Fixture();
        const string id = "formation-flight";
        Directory.CreateDirectory(fixture.Assets);
        var original = Path.Combine(fixture.Assets, id + ".jpg");
        File.WriteAllBytes(original, BuiltIn);

        string copied;
        await using (var service = fixture.Service())
        {
            service.ObserveCurrent(id);
            copied = service.Status(id).LocalPath!;
            Check(copied != original && File.ReadAllBytes(copied).SequenceEqual(BuiltIn), "bundled-074 copy established");
        }

        var changed = Image(id);
        File.WriteAllBytes(copied, Original);
        var fake = Path.Combine(fixture.Root, "bundled-074", changed.FileName);
        File.WriteAllBytes(fake, Original);
        var cache = new { pinned = (string?)null, files = new[] { new WallpaperFile("bundled-074", id, changed.Sha256, changed.Size, null) } };
        File.WriteAllBytes(Path.Combine(fixture.Root, "cache.json"), JsonSerializer.SerializeToUtf8Bytes(cache, WallpaperManifest.Json));
        await using (var service = fixture.Service())
        {
            Equal<string?>(null, service.Status(id).LocalPath, "tampered index and either fake copy cannot publish a path");
            Check(service.Status(id).ReadyForUse, "the installer asset remains available for display");
            service.ObserveCurrent(id);
            Equal(copied, service.Status(id).LocalPath, "copy can be repaired from the installer asset");
            Check(File.ReadAllBytes(copied).SequenceEqual(BuiltIn), "repair restores the installed bytes");
        }

        File.Delete(original);
        await using var missingSource = fixture.Service();
        Equal<string?>(null, missingSource.Status(id).LocalPath, "even an intact bundled copy needs its installed original");
    }

    private static async Task DeferredDeleteYieldsToNewPin()
    {
        using var fixture = new Fixture();
        var ready = Image("w1");
        var active = Image("w2");
        var marker = Image("w3");
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var http = new HttpClient(new Handler(async (request, _) =>
        {
            if (Path.GetFileName(request.RequestUri!.AbsolutePath) == active.FileName)
            {
                started.TrySetResult();
                await release.Task.WaitAsync(Timeout);
            }
            return Bytes(Original);
        }));
        await using var service = fixture.Service(http);
        service.Accept(fixture.Signed(1, Pack("p1", ready, active), Pack("p2", marker)));
        service.SetSettings(new("jp", false));
        var path = Path.Combine(fixture.Root, "p1", ready.FileName);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, Original);
        await service.DownloadAsync(active.Id, WallpaperPriority.Pack, false, CancellationToken.None);
        service.Start();
        try
        {
            await started.Task.WaitAsync(Timeout);
            service.DeletePack("p1");
            Equal<string?>(null, service.Status(ready.Id).LocalPath, "ordinary deletion is waiting for the active job");
            service.ObserveCurrent(ready.Id);
            Equal(path, service.Status(ready.Id).LocalPath, "new pin displays while deletion is pending");
        }
        finally { release.TrySetResult(); }
        var afterCleanup = await service.DownloadAsync(marker.Id, WallpaperPriority.Current, true, CancellationToken.None)
            .WaitAsync(Timeout);
        Check(afterCleanup.ReadyForUse, "worker finished the deferred deletion pass");
        Equal(path, service.Status(ready.Id).LocalPath, "canceled deletion preserves the verified file");
        service.ObserveCurrent(null);
        Equal(path, service.Status(ready.Id).LocalPath, "pending deletion marker was cleared");
        service.DeletePack("p1");
        Check(!File.Exists(path), "a fresh delete works once the file is unpinned");
    }

    private static async Task CorruptManifestRecoversOfflineAndKeepsFloor()
    {
        using var fixture = new Fixture();
        var image = Image("w54");
        var older = fixture.Signed(1, Pack("p1", image));
        var current = fixture.Signed(2, Pack("p1", image));
        var path = Path.Combine(fixture.Root, "p1", image.FileName);
        var primary = Path.Combine(fixture.Root, "verified-manifest.json");
        await using (var initial = fixture.Service())
        {
            initial.Accept(older);
            initial.Accept(current);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path, Original);
            initial.ObserveCurrent(image.Id);
            Equal(path, initial.Status(image.Id).LocalPath, "current image is verified and pinned before restart");
        }

        File.WriteAllText(primary, "{");
        await using (var restored = fixture.Service())
        {
            Equal(2L, restored.Manifest!.ManifestVersion, "signed history restores the corrupted primary");
            Equal(path, restored.Status(image.Id).LocalPath, "pinned original works after offline restart");
            Throws<InvalidDataException>(() => restored.Accept(older));
        }

        // W1 R2: an oversized history file next to the good one must not stop recovery.
        File.WriteAllText(primary, "{");
        File.WriteAllBytes(Path.Combine(fixture.Root, "manifest-history", "9.json"), new byte[3 * WallpaperManifest.MaxBytes + 1]);
        await using (var oversized = fixture.Service())
        {
            Equal(2L, oversized.Manifest!.ManifestVersion, "an oversized history file is skipped during recovery");
            Equal(path, oversized.Status(image.Id).LocalPath, "pinned original still works next to an oversized history file");
        }
        File.Delete(Path.Combine(fixture.Root, "manifest-history", "9.json"));

        File.WriteAllText(primary, "{");
        File.Delete(Path.Combine(fixture.Root, "manifest-history", "2.json"));
        await using var noCurrentProof = fixture.Service();
        Check(noCurrentProof.Manifest is null && noCurrentProof.Status(image.Id).LocalPath is null,
            "older signed history cannot stand in for a newer recorded version");
        Throws<InvalidDataException>(() => noCurrentProof.Accept(older));
        Throws<InvalidDataException>(() => noCurrentProof.Accept(fixture.Signed(2, Pack("p2", image))));
        Check(noCurrentProof.Accept(current), "same signed version restores the missing baseline");
        Equal(path, noCurrentProof.Status(image.Id).LocalPath, "local original is usable after refreshing the baseline");
    }

    private static WallpaperUnlocks Owner(WallpaperDownloads service)
    {
        var tracker = new WallpaperUnlocks(service);
        tracker.SelectOwner((new BridgeAccountContext("integration", "scm", "fixture-a"), 1));
        tracker.Observe([new("w93", "2026-11-23T12:34:56Z"), new("w94", "2026-11-23T12:34:56Z")]);
        tracker.QueuePending();
        return tracker;
    }

    private static async Task OwnedBackfillFiltersMixedPack()
    {
        using var fixture = new Fixture();
        await using var service = fixture.Service();
        var tracker = Owner(service);
        var ready = Image("w94");
        Directory.CreateDirectory(Path.Combine(fixture.Root, "mixed"));
        File.WriteAllBytes(Path.Combine(fixture.Root, "mixed", ready.FileName), Original);
        service.Accept(fixture.Signed(1, Pack("mixed", ready, Image("w93"), Image("w95"), Image("w54"))));
        tracker.QueuePending();
        Equal("local", service.Status("w94").State, "existing original stays local");
        Equal("downloading", service.Status("w93").State, "late manifest backfills owned");
        Equal("downloading", service.Status("w54").State, "public image");
        service.DownloadPack("mixed", true, 1, new HashSet<string> { "w95" });
        Equal("thumbnailOnly", service.Status("w95").State, "candidate cannot grant ownership");
    }

    private static async Task DisabledBlocksAllAutomaticImages()
    {
        using var fixture = new Fixture();
        await using var service = fixture.Service();
        service.SetSettings(new("jp", false));
        var pack = Pack("mixed", Image("w93"), Image("w54"), Image("sc-4k-exterior-3"));
        service.Accept(fixture.Signed(1, pack));
        Owner(service);
        service.DownloadPack("mixed", true, 1);
        foreach (var image in pack.Images)
            Equal("thumbnailOnly", service.Status(image.Id).State, "disabled " + image.Id);
    }

    private static async Task ClearPersistsAndPreservesUnrelatedFiles()
    {
        using var fixture = new Fixture();
        var image = Image("w93");
        var directory = Path.Combine(fixture.Root, "mixed");
        var path = Path.Combine(directory, image.FileName);
        string[] unrelated = ["user.jpg", "mine.part", "mine.import", "w93-deadbeef.jpg.part", "other.jpg.import"];
        await using (var service = fixture.Service())
        {
            service.Accept(fixture.Signed(1, Pack("mixed", image, Image("w54"))));
            Directory.CreateDirectory(directory);
            foreach (var name in unrelated) File.WriteAllBytes(Path.Combine(directory, name), Original);
            foreach (var suffix in new[] { "", ".part", ".import" }) File.WriteAllBytes(path + suffix, Original);
            var tracker = Owner(service);
            service.DeletePack("mixed");
            tracker.QueuePending();
            Check(!File.Exists(path) && !File.Exists(path + ".part") && !File.Exists(path + ".import"), "owned paths deleted");
            Check(unrelated.All(name => File.Exists(Path.Combine(directory, name))), "unrelated files preserved");
        }
        await using var reopened = fixture.Service();
        Owner(reopened);
        reopened.DownloadPack("mixed", true, 1);
        Equal("thumbnailOnly", reopened.Status("w93").State, "clear survives restart");
        Equal("thumbnailOnly", reopened.Status("w54").State, "public image also suppressed");
        reopened.DownloadPack("mixed", false);
        Equal("downloading", reopened.Status("w93").State, "manual request restores pack");
    }

    private static async Task SwitchPreservesSharedRequests()
    {
        using var fixture = new Fixture();
        await using var service = fixture.Service();
        service.Accept(fixture.Signed(1, Pack("mixed", Image("w93"), Image("w94"), Image("w54"))));
        var tracker = Owner(service);
        service.ObserveCurrent("w93");
        service.ObserveVisitor("w94");
        tracker.SelectOwner(null);
        Equal("downloading", service.Status("w93").State, "current request preserved");
        Equal("downloading", service.Status("w94").State, "visitor request preserved");
        Equal("downloading", service.Status("w54").State, "public request preserved");
        service.SetSettings(new("jp", false));
        Equal("thumbnailOnly", service.Status("w54").State, "disabling retires public auto job");
        Equal("downloading", service.Status("w93").State, "current request survives disabling");
    }

    private static async Task SwitchCancelsOnlyOldAutomaticRequests()
    {
        using var fixture = new Fixture();
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var http = new HttpClient(new Handler(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath.EndsWith(Image("w93").FileName, StringComparison.Ordinal))
            {
                started.TrySetResult();
                using var registration = token.Register(() => cancelled.TrySetResult());
                await Task.Delay(Timeout, token);
            }
            return Bytes(Original);
        }));
        await using var service = fixture.Service(http);
        service.SetSettings(new("jp", true));
        service.Accept(fixture.Signed(1, Pack("mixed", Image("w93"), Image("w94"), Image("w54"))));
        var tracker = Owner(service);
        service.Start();
        await started.Task.WaitAsync(Timeout);
        tracker.SelectOwner((new BridgeAccountContext("integration", "scm", "fixture-b"), 2));
        await cancelled.Task.WaitAsync(Timeout);
        service.DownloadPack("mixed", true, 1);
        Equal("thumbnailOnly", service.Status("w93").State, "running old request removed");
        Equal("thumbnailOnly", service.Status("w94").State, "queued old request removed");
        await CelebrationTestClock.Until(() => service.Status("w54").ReadyForUse);
        tracker.Observe([new("w94", "2026-11-23T12:34:56Z")]);
        tracker.QueuePending();
        await CelebrationTestClock.Until(() => service.Status("w94").ReadyForUse);
    }

    private static void UnsafePathsAreRejected()
    {
        using var fixture = new Fixture();
        var root = Path.Combine(fixture.Root, "wallpapers");
        var outside = Path.Combine(fixture.Root, "outside");
        Directory.CreateDirectory(root);
        Directory.CreateDirectory(outside);
        var image = Image("w54");
        var external = Path.Combine(outside, image.FileName);
        File.WriteAllBytes(external, Original);
        var storage = new WallpaperStorage(root, null, TimeProvider.System, WallpaperStorage.VisitorLimit);

        Check(WallpaperManifest.ValidId("a--b") && WallpaperManifest.ValidId("a-"), "contract accepts repeated and trailing hyphens");
        Check(!WallpaperManifest.ValidId("con") && !WallpaperManifest.ValidId("lpt1") &&
            !WallpaperManifest.ValidId("../outside"), "unsafe identifiers remain rejected");
        Throws<IOException>(() => storage.RequireSafePath(Path.Combine(root, "..", "outside", image.FileName)));

        var link = Path.Combine(root, "a--b");
        try { Directory.CreateSymbolicLink(link, outside); }
        catch (UnauthorizedAccessException) when (OperatingSystem.IsWindows()) { return; }
        catch (IOException error) when (OperatingSystem.IsWindows() && (error.HResult & 0xffff) == 1314) { return; }
        try
        {
            Equal<string?>(null, storage.Existing("a--b", image), "verified bytes behind a link cannot publish a path");
            Throws<IOException>(() => storage.Delete("a--b", new HashSet<string>(), false));
            Check(File.Exists(external), "pack deletion does not traverse a linked directory");
        }
        finally { Directory.Delete(link); }

        Directory.CreateDirectory(link);
        storage.Trust(new WallpaperManifest(1, [Pack("a--b", image)]));
        var linkedFile = Path.Combine(link, image.FileName);
        File.CreateSymbolicLink(linkedFile, external);
        try
        {
            Equal<string?>(null, storage.Existing("a--b", image), "a linked leaf is also rejected");
            Throws<IOException>(() => storage.Delete("a--b", new HashSet<string>(), false));
            Check(File.Exists(external), "linked leaf deletion leaves the target alone");
        }
        finally { File.Delete(linkedFile); }
    }

    private sealed class Fixture : IDisposable, IAsyncDisposable
    {
        private readonly RSA _rsa = RSA.Create(2048);
        private readonly HttpClient _offline = new(new Handler((_, _) => throw new InvalidOperationException("Unexpected request")));
        private (CancellationTokenSource Cancellation, Task Download)? _transfer;
        internal string Root { get; }

        internal Fixture(string? parent = null) =>
            Root = Path.Combine(parent ?? Path.Combine(HostDataRoot.CurrentRoot, "wallpaper-tests"), Guid.NewGuid().ToString("N"));
        internal string Assets => Path.Combine(Root, "assets");
        private IReadOnlyDictionary<string, string> Keys => new Dictionary<string, string> { ["test"] = _rsa.ToXmlString(false) };
        internal WallpaperSignedBytes Signed(long version, params WallpaperPack[] packs)
        {
            var manifest = JsonSerializer.SerializeToUtf8Bytes(new WallpaperManifest(version, packs), WallpaperManifest.Json);
            var signature = _rsa.SignData(WallpaperManifest.Payload(manifest), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            return new(manifest, JsonSerializer.SerializeToUtf8Bytes(new { signatureKeyId = "test", signature = Convert.ToBase64String(signature) }));
        }

        internal WallpaperDownloads Service(HttpClient? http = null, TimeProvider? clock = null, Func<bool>? game = null,
            long visitorLimit = WallpaperStorage.VisitorLimit, Func<string, long?>? free = null, bool remoteConfigured = false,
            DeviceNetworkAdmission? publicNetwork = null, Action<string, string, int>? log = null,
            Func<long>? currentGeneration = null)
        {
            clock ??= TimeProvider.System;
            return new(new(Root, Assets, clock, visitorLimit), new(http ?? _offline, http is null ? [] : Routes, clock, IgnoreRoutes),
                Keys, clock, game ?? (() => false), log ?? IgnoreImages, free ?? (_ => null), remoteConfigured, publicNetwork, currentGeneration);
        }
        internal Task TrackTransfer(CancellationTokenSource cancellation, Task download)
        {
            _transfer = (cancellation, download);
            return download;
        }

        public async ValueTask DisposeAsync()
        {
            if (_transfer is { } transfer)
            {
                transfer.Cancellation.Cancel();
                // The test observes the result. Cleanup only waits for the stream and .part file to close.
                await transfer.Download.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            }
            Dispose();
        }

        public void Dispose()
        {
            _offline.Dispose();
            _rsa.Dispose();
            try
            {
                if (Directory.Exists(Root)) Directory.Delete(Root, true);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                Console.Error.WriteLine($"Wallpaper fixture cleanup failed for {Root}: {error.Message}");
            }
        }
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> response) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Equal(HttpMethod.Get, request.Method, "wallpaper traffic is GET-only");
            Check(request.RequestUri!.Host.EndsWith(".invalid", StringComparison.Ordinal), "test uses only in-memory .invalid routes");
            return response(request, cancellationToken);
        }
    }

    private sealed class PausingStream(byte[] first, CelebrationTestClock clock) : Stream
    {
        private int _reads;
        private readonly TaskCompletionSource<int> _paused = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource<byte[]> Resume = new(TaskCreationOptions.RunContinuationsAsynchronously);

        internal async Task WaitForReadTimerAsync(TimeSpan delay, CancellationToken token)
        {
            // The response headers already have a timer of their own when the body pauses.
            var timersBeforeReadWait = await _paused.Task.WaitAsync(token);
            await CelebrationTestClock.Until(() => clock.Waiting(delay, timersBeforeReadWait));
        }

        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            var read = Interlocked.Increment(ref _reads);
            if (read > 2) return 0;
            if (read == 2) _paused.TrySetResult(clock.TimerCount);
            var data = read == 1 ? first : await Resume.Task.WaitAsync(cancellationToken);
            data.CopyTo(buffer);
            return data.Length;
        }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new NotSupportedException();
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }

    private static bool IsProbe(HttpRequestMessage request) => request.RequestUri!.AbsolutePath.EndsWith("/probe.txt", StringComparison.Ordinal);
    private static HttpClient ImagesHttp(Func<HttpRequestMessage, HttpResponseMessage> read) =>
        new(new Handler((request, _) => Task.FromResult(IsProbe(request) ? Bytes([1]) : read(request))));
    private static HttpResponseMessage Bytes(byte[] bytes) => new(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
    private static HttpResponseMessage StreamBytes(Stream bytes, long from, long size)
    {
        var response = new HttpResponseMessage(from == 0 ? HttpStatusCode.OK : HttpStatusCode.PartialContent)
        { Content = new StreamContent(bytes) };
        if (from != 0) response.Content.Headers.ContentRange = new ContentRangeHeaderValue(from, size - 1, size);
        return response;
    }
    private static WallpaperImage Image(string id, byte[]? bytes = null)
    {
        bytes ??= Original;
        var hash = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        return new(id, WallpaperManifest.FileName(id, hash), bytes.Length, hash, 1, 1, hash, "fixture", "fixture");
    }
    private static WallpaperPack Pack(string id, params WallpaperImage[] images) => new(id, 1, id, images[0].Id, false, images);
    private static void Check(bool condition, string label) { if (!condition) throw new InvalidOperationException(label); }
    private static void Equal<T>(T expected, T actual, string label) => Check(
        EqualityComparer<T>.Default.Equals(expected, actual), label + $" expected={expected} actual={actual}");
    private static void Throws<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidOperationException("Expected " + typeof(T).Name);
    }
    private static async Task<T> ThrowsAsync<T>(Func<Task> action) where T : Exception
    {
        try { await action(); }
        catch (T error) { return error; }
        throw new InvalidOperationException("Expected " + typeof(T).Name);
    }
}
