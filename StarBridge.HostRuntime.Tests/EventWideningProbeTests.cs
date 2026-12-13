using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Friends;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class EventWideningProbeTests
{
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    internal static async Task Run()
    {
        await HangingProbeRead();
        await ProbeCancellation();
        foreach (var mode in new[] { "r53", "r54", "401", "403", "503", "timeout", "network", "other", "space", "array" })
        {
            using var remote = new Remote { Mode = mode };
            var expected = mode == "r53" ? "serverUpgradeRequired" : mode == "r54" ? "available" : "unknown";
            Check(await remote.Writer.ProbeEventWideningAsync("fixture", default) == expected, mode + " classification");
            Check(remote.Probes == 1 && remote.V1 == 0 && remote.V2 == 0, "probe is one validation rejection, no writes");
        }
        foreach (var mode in new[] { "r53", "r54" })
        {
            using var remote = new Remote { Mode = mode };
            remote.Saved = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
                new(new(true, SharedActivityEventTypes.All), []));
            var reduced = new SharedEventPreferences(new(true, SharedActivityEventTypes.Life), []);
            await remote.Writer.SaveEventsAsync("fixture", 1, Guid.NewGuid().ToString("N"), true, reduced, () => { }, default, basisRevision: 1);
            Check(remote.V1 == (mode == "r53" ? 1 : 0), "only r53 narrowing uses v1");
            var before = remote.V1;
            try
            {
                await remote.Writer.SaveEventsAsync("fixture", 2, Guid.NewGuid().ToString("N"), true,
                    new(new(true, SharedActivityEventTypes.All), []), () => { }, default, basisRevision: 2);
                Check(mode == "r54", "r53 widening must refuse");
            }
            catch (AccountBridgeHostException e) when (e.Code == "events.server_upgrade_required")
            { Check(mode == "r53", "only old relay refuses upgrade"); }
            Check(remote.V1 == before, "widening never sends v1");
        }
        await CacheAndBridge();
        await Defaults();
        Console.WriteLine("PASS widening probe classification, no-write, legacy save, cache, bridge, defaults");
    }

    private static async Task HangingProbeRead()
    {
        using var remote = new Remote { Mode = "r54" };
        var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic-bounded"), 1,
            "Synthetic_Handle", true, null, GameLogSessionSnapshot.Empty);
        var root = Path.Combine(Directory.GetCurrentDirectory(), "_cxprobe", "testdata", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        using var journal = new LocalGameEventJournal(Path.Combine(root, "local-event-log.json"));
        journal.Load();
        using var runtime = new EventSharingRuntime(remote, remote, journal, () => input, () => true, false);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        remote.BeforeProbe = () => release.Task;
        var watch = System.Diagnostics.Stopwatch.StartNew();
        var reads = Enumerable.Range(0, 3).Select(_ => runtime.ReadAsync(input.Owner, input.Generation, default)).ToArray();
        try
        {
            await Task.WhenAll(reads).WaitAsync(TimeSpan.FromSeconds(2));
            Console.WriteLine($"INFO hanging probe three reads completed in {watch.ElapsedMilliseconds} ms");
            Check(watch.Elapsed < TimeSpan.FromMilliseconds(500), "reads never wait for a hanging probe");
            Check(reads.All(t => t.Result == remote.Saved), "hanging probe preserves settings result");
            Check(remote.Probes == 1 && runtime.Widening == "unknown", "three readers share one pending probe");
            await runtime.SaveAsync(input.Owner, input.Generation, 0, Guid.NewGuid().ToString("N"), false,
                new(new(false, SharedActivityEventTypes.None), []), default).WaitAsync(TimeSpan.FromSeconds(1));
            Check(remote.V2 == 1, "closing saves while probe is pending");
        }
        finally { release.TrySetResult(); }
        for (var i = 0; i < 100 && runtime.Widening != "available"; i++) await Task.Delay(10);
        Check(runtime.Widening == "available", "background completion updates capability cache");
        Console.WriteLine("PASS bounded hanging probe, three-reader merge, close save, background cache");
    }

    private static async Task ProbeCancellation()
    {
        foreach (var mode in new[] { "reader", "timeout", "owner", "dispose" })
        {
            using var remote = new Remote { Mode = "r54" };
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic-cancel"), 1,
                "Synthetic_Handle", true, null, GameLogSessionSnapshot.Empty);
            var root = Path.Combine(Directory.GetCurrentDirectory(), "_cxprobe", "testdata", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            using var journal = new LocalGameEventJournal(Path.Combine(root, "local-event-log.json"));
            journal.Load();
            using var runtime = new EventSharingRuntime(remote, remote, journal, () => input, () => true, false);
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var canceled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            remote.BeforeProbe = async () =>
            {
                entered.TrySetResult();
                try { await release.Task.WaitAsync(remote.ProbeToken); }
                catch (OperationCanceledException) { canceled.TrySetResult(); throw; }
            };
            using var reader = new CancellationTokenSource();
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var read = runtime.ReadAsync(input.Owner, input.Generation, reader.Token);
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(1));
            try
            {
                if (mode == "reader")
                {
                    Check(await read == remote.Saved, "settings read never waits for the probe");
                    reader.Cancel();
                    Check(!remote.ProbeToken.IsCancellationRequested, "reader cancellation leaves shared probe alive");
                    await runtime.ReadAsync(input.Owner, input.Generation, default);
                    release.TrySetResult();
                    for (var i = 0; i < 100 && runtime.Widening != "available"; i++) await Task.Delay(10);
                    Check(remote.Probes == 1 && runtime.Widening == "available", "next reader joins surviving probe");
                }
                else if (mode == "timeout")
                {
                    Check(await read == remote.Saved, "settings succeed before probe timeout");
                    await canceled.Task.WaitAsync(TimeSpan.FromSeconds(6));
                    Console.WriteLine($"INFO independent probe canceled in {watch.ElapsedMilliseconds} ms");
                    Check(watch.Elapsed >= TimeSpan.FromSeconds(3.5) && watch.Elapsed < TimeSpan.FromSeconds(5.5),
                        "probe has independent four-second deadline");
                    await runtime.ReadAsync(input.Owner, input.Generation, default);
                    Check(remote.Probes == 1 && runtime.Widening == "unknown", "timed-out probe enters unknown backoff");
                }
                else
                {
                    // The settings read never waits for the probe, so it completes before the switch.
                    Check(await read == remote.Saved, "settings read completes while probe is pending");
                    if (mode == "owner") input = input with { Owner = new("test", "legacy", "synthetic-switched") };
                    else runtime.Dispose();
                    await canceled.Task.WaitAsync(TimeSpan.FromSeconds(1));
                    Check(runtime.Widening == "unknown", "old owner or disposed probe cannot populate cache");
                }
            }
            finally { release.TrySetResult(); await runtime.RetireAsync().WaitAsync(TimeSpan.FromSeconds(2)); }
            Console.WriteLine("PASS probe cancellation " + mode);
        }
    }

    private static async Task CacheAndBridge()
    {
        using var remote = new Remote();
        var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic-probe"), 1,
            "Synthetic_Handle", true, null, GameLogSessionSnapshot.Empty);
        var root = Path.Combine(Directory.GetCurrentDirectory(), "_cxprobe", "testdata", "event-probe-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        using var journal = new LocalGameEventJournal(Path.Combine(root, "local-event-log.json"));
        journal.Load();
        var clock = new Clock();
        using var runtime = new EventSharingRuntime(remote, remote, journal, () => input, () => true, false, clock);
        var dispatcher = new EventSharingDispatcher(runtime, () => (input.Owner, input.Generation));
        async Task Read(string expected)
        {
            var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("eventSharing.read",
                Guid.NewGuid().ToString("N"), input.Generation, new { schemaVersion = 1 }, input.Owner), default)).Response;
            Check(response.Error is null && response.Payload.GetProperty("widening").GetString() == expected &&
                response.Payload.EnumerateObject().Count() == 3, "read remains successful with exact bridge shape");
        }
        await Read("serverUpgradeRequired");
        remote.Mode = "r54";
        await Read("serverUpgradeRequired");
        clock.Now += TimeSpan.FromSeconds(59);
        await Read("serverUpgradeRequired");
        Check(remote.Probes == 1, "old relay backs off for 60 seconds");
        clock.Now += TimeSpan.FromSeconds(1);
        await Read("available");
        Check(remote.Probes == 2, "old relay reprobes after backoff expires");
        await Read("available");
        Check(remote.Probes == 2, "available cached");
        input = input with { Generation = 2 };
        Check(runtime.Widening == "unknown", "generation invalidates cache");
        remote.Mode = "401";
        await Read("unknown");
        remote.Mode = "timeout";
        await Read("unknown");
        Check(remote.Probes == 3, "unknown also backs off within 60 seconds");
        clock.Now += TimeSpan.FromSeconds(60);
        await Read("unknown");
        Check(remote.Probes == 4, "unknown retries at backoff expiry");
        input = input with { Owner = new("test", "legacy", "synthetic-other") };
        remote.Mode = "r54";
        await Read("available");
        var successfulProbes = remote.Probes;
        await Task.WhenAll(Read("available"), Read("available"));
        Check(remote.Probes == successfulProbes, "parallel reads reuse available cache");
        remote.Mode = "r53";
        try
        {
            await runtime.SaveAsync(input.Owner, input.Generation, 0, Guid.NewGuid().ToString("N"), true,
                new(new(true, SharedActivityEventTypes.Life), []), default);
            throw new InvalidOperationException("upgrade error expected");
        }
        catch (AccountBridgeHostException e) when (e.Code == "events.server_upgrade_required") { }
        Check(runtime.Widening == "serverUpgradeRequired", "save refusal invalidates available");
        var saved = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("eventSharing.save", Guid.NewGuid().ToString("N"),
            input.Generation, new { schemaVersion = 1, expectedRevision = 0, operationId = Guid.NewGuid().ToString("N"),
                publicationEnabled = false, settings = new SharedEventPreferences(new(false, SharedActivityEventTypes.None), []) }, input.Owner), default)).Response;
        Check(saved.Error is null && saved.Payload.GetProperty("widening").GetString() == "serverUpgradeRequired", "save returns cached capability");
        remote.Mode = "401";
        clock.Now += TimeSpan.FromSeconds(60);
        await Read("serverUpgradeRequired");
        Check(remote.Probes == successfulProbes + 1, "unknown response cannot overwrite confirmed upgrade requirement");
        successfulProbes = remote.Probes;
        // A capability response from an old generation must not seed the new cache.
        input = input with { Generation = 3 };
        remote.Mode = "r54";
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        remote.BeforeProbe = async () => { entered.TrySetResult(); await release.Task; };
        var pending = dispatcher.DispatchAsync(BridgeEnvelope.Request("eventSharing.read", Guid.NewGuid().ToString("N"),
            input.Generation, new { schemaVersion = 1 }, input.Owner), default);
        await entered.Task;
        input = input with { Generation = 4 };
        remote.BeforeProbe = null;
        remote.Mode = "401";
        await Read("unknown");
        remote.Mode = "r54";
        release.TrySetResult();
        Check((await pending).Response.Error?.Code == "events.account_changed" && runtime.Widening == "unknown",
            "in-flight generation change rejects old capability and read");
        remote.BeforeProbe = null;
        clock.Now += TimeSpan.FromSeconds(60);
        await Task.WhenAll(Read("available"), Read("available"));
        Check(remote.Probes == successfulProbes + 3, "fresh parallel reads probe once after generation invalidation");
        Console.WriteLine("PASS 60-second old/unknown backoff, confirmed-result retention, late generation isolation");
    }

    private static async Task Defaults()
    {
        using var remote = new Remote();
        var owner = new BridgeAccountContext("test", "legacy", "synthetic-default-probe");
        long generation = 1;
        var root = Path.Combine(Directory.GetCurrentDirectory(), "_cxprobe", "testdata", "event-probe-defaults-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        File.WriteAllText(Path.Combine(root, "onboarding.complete"), "");
        var store = new SharingDefaultsStore(root);
        var initializer = new SharingDefaultsInitializer(store, remote, remote, () => (owner, generation));
        await initializer.InitializeAsync(default);
        Check(store.Read(owner).Events is { Complete: false }, "r53 defaults remain pending");
        remote.Mode = "r54";
        generation++;
        await initializer.InitializeAsync(default);
        Check(store.Read(owner).Events is { Complete: true, Applied: true }, "next login r54 completes defaults");
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Remote : HttpMessageHandler, IEventSharingRemote, IEventFeedRemote, IFriendSharingRemote
    {
        internal string Mode = "r53";
        internal int Probes, V1, V2;
        internal Func<Task>? BeforeProbe;
        internal CancellationToken ProbeToken;
        private readonly HashSet<string> _probeOperations = [];
        internal EventSharingRemoteSnapshot Saved = new(1, 0, null, null, false, null);
        internal PrivacyRelayWriter Writer;
        internal Remote() { Writer = new(new Uri("https://events.invalid"), this); }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.Method == HttpMethod.Get) return Ok();
            using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var body = doc.RootElement;
            var version = body.GetProperty("schemaVersion").GetInt32();
            if (version == 2 && !body.TryGetProperty("basisRevision", out _))
            {
                Probes++;
                if (BeforeProbe is not null) await BeforeProbe();
                Check(request.Headers.Authorization is { Scheme: "Bearer", Parameter: "fixture" } &&
                    request.RequestUri!.AbsolutePath == "/api/privacy/events" &&
                    _probeOperations.Add(body.GetProperty("operationId").GetString()!), "current bearer, dedicated route, fresh probe operation");
                Check(body.EnumerateObject().Count() == 5 && body.GetProperty("expectedRevision").GetInt32() == 0 &&
                    !body.GetProperty("publicationEnabled").GetBoolean() &&
                    Guid.TryParseExact(body.GetProperty("operationId").GetString(), "N", out _) &&
                    !SharedEventPreferences.Widens(true, body.GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json)!.ValidatedCopy(), false, null),
                    "probe omits basis and contains valid all-off settings");
                if (Mode == "timeout") throw new TaskCanceledException();
                if (Mode == "network") throw new HttpRequestException();
                return new(Mode == "401" ? HttpStatusCode.Unauthorized : Mode == "403" ? HttpStatusCode.Forbidden :
                    Mode == "503" ? HttpStatusCode.ServiceUnavailable : HttpStatusCode.BadRequest)
                { Content = new StringContent(Mode == "r54" ? "{\"code\":\"events.invalid_request\"}" :
                    Mode == "other" ? "{\"code\":\"other\"}" : Mode == "space" ? " " : Mode == "array" ? "[]" : "") };
            }
            if (version == 2) V2++; else V1++;
            if (version == 2 && Mode == "r53") return new(HttpStatusCode.BadRequest);
            Saved = new(1, body.GetProperty("expectedRevision").GetInt64() + 1, body.GetProperty("operationId").GetString(),
                DateTimeOffset.UtcNow, body.GetProperty("publicationEnabled").GetBoolean(),
                body.GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json));
            return Ok();
        }
        private HttpResponseMessage Ok() => new(HttpStatusCode.OK) { Content = JsonContent.Create(Saved, options: LocalPrivacyStore.Json) };
        public Task<string> ProbeEventWideningAsync(BridgeAccountContext o, long g, CancellationToken t)
        { ProbeToken = t; return Writer.ProbeEventWideningAsync("fixture", t); }
        public Task<EventSharingRemoteSnapshot> ReadEventsAsync(BridgeAccountContext o, long g, CancellationToken t) => Writer.ReadEventsAsync("fixture", t);
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext o, long g, long r, string op, bool on,
            SharedEventPreferences settings, CancellationToken t, Func<bool>? canDefault = null) =>
            Writer.SaveEventsAsync("fixture", r, op, on, settings, () => { }, t);
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext o, long g, long r, string op, bool on,
            SharedEventPreferences settings, CancellationToken t, Func<bool>? canDefault, long? basis) =>
            Writer.SaveEventsAsync("fixture", r, op, on, settings, () => { }, t, basisRevision: basis);
        public Task<EventFeedReceipt> WriteEventFeedAsync(BridgeAccountContext o, long g, string action, long r, string? session,
            long sequence, SharedActivityEvent[] events, CancellationToken t) => throw new InvalidOperationException("probe must not publish");
        public Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext o, long g, CancellationToken t) =>
            Task.FromResult(new FriendSharingRemoteSnapshot(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, FriendSharedFields.None));
        public Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext o, long g, long r, string op,
            FriendSharedFields fields, CancellationToken t) => throw new InvalidOperationException("existing friends unchanged");
        public Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision, string? session,
            long sequence, FriendSharingSource? source, CancellationToken t) => throw new InvalidOperationException("no live writes");
    }
}
