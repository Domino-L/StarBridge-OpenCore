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

internal static class EventSharingBasisTests
{
    private static SharedEventPreferences Settings(SharedActivityEventTypes types) => new(new(true, types), []);
    private static HttpResponseMessage Ok(long revision, string operation, bool enabled, SharedEventPreferences settings) =>
        new(HttpStatusCode.OK) { Content = JsonContent.Create(new EventSharingRemoteSnapshot(
            1, revision, operation, DateTimeOffset.UtcNow, enabled, settings), options: LocalPrivacyStore.Json) };

    internal static async Task H1()
    {
        foreach (long? basis in new long?[] { 5, 4, null })
        {
            var previous = Settings(SharedActivityEventTypes.Life | SharedActivityEventTypes.Server);
            var desired = Settings(SharedActivityEventTypes.Life | SharedActivityEventTypes.Ship);
            var writes = new List<JsonElement>();
            var operation = Guid.NewGuid().ToString("N");
            using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Get) return Ok(5, Guid.NewGuid().ToString("N"), true, previous);
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var body = doc.RootElement.Clone(); writes.Add(body);
                Check(body.GetProperty("schemaVersion").GetInt32() == 2, "all writes use v2");
                var revision = body.GetProperty("expectedRevision").GetInt64();
                var value = body.GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json)!;
                if (revision == 6 && basis != 5)
                    return new(HttpStatusCode.Conflict) { Content = JsonContent.Create(new { code = "events.basis_stale" }) };
                return Ok(revision + 1, body.GetProperty("operationId").GetString()!, true, value);
            }));
            Task<EventSharingRemoteSnapshot> Save() => writer.SaveEventsAsync("fixture", 5, operation, true, desired,
                () => { }, default, verify => async (send, token) => { await verify(token); return await send(); }, basis);
            if (basis == 5) Check((await Save()).Revision == 7, "fresh basis split succeeds");
            else await Expect("events.conflict", Save);
            Check(writes.Count == 2, "mixed request narrows before expansion");
            Check(writes[0].GetProperty("expectedRevision").GetInt64() == 5 &&
                writes[1].GetProperty("expectedRevision").GetInt64() == 6, "own receipt advances expected revision");
            Check(Basis(writes[0]) == basis && Basis(writes[1]) == (basis == 5 ? 6 : basis), "only a current basis advances");
            Check(writes[0].GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json)!.Room.EffectiveTypes ==
                SharedActivityEventTypes.Life && writes[1].GetProperty("operationId").GetString() == operation,
                "first write is intersection and final write retains operation identity");
        }
        await RuntimeAndBridge();
    }

    private static async Task RuntimeAndBridge()
    {
        foreach (var mode in new[] { "fresh", "stale", "null", "missing" })
        {
            long? basis = mode == "fresh" ? 5 : mode == "stale" ? 4 : null;
            var root = Path.Combine(Path.GetTempPath(), "events-basis-runtime-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            using var journal = new LocalGameEventJournal(Path.Combine(root, "local-event-log.json"));
            journal.Load();
            var remote = new BasisRemote();
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic-owner"), 1,
                "Synthetic_Handle", true, null, GameLogSessionSnapshot.Empty);
            using var runtime = new EventSharingRuntime(remote, remote, journal, () => input, () => true, false);
            await runtime.TickAsync();
            Check(runtime.State == "active", "runtime split starts with an active session");
            var dispatcher = new EventSharingDispatcher(runtime, () => (input.Owner, input.Generation));
            var body = JsonSerializer.SerializeToNode(new { schemaVersion = 1, expectedRevision = 5,
                operationId = Guid.NewGuid().ToString("N"), publicationEnabled = true,
                settings = Settings(SharedActivityEventTypes.Life | SharedActivityEventTypes.Ship), basisRevision = basis },
                LocalPrivacyStore.Json)!.AsObject();
            if (mode == "missing") body.Remove("basisRevision");
            var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("eventSharing.save",
                Guid.NewGuid().ToString("N"), 1, body, input.Owner), default)).Response;
            Check(mode == "fresh" ? response.Error is null : response.Error?.Code == "events.conflict",
                "bridge and runtime preserve basis conflict semantics");
            Check(remote.Writes.SequenceEqual(new (long, long?)[] { (5, basis), (6, basis == 5 ? 6 : basis) }),
                "runtime split forwards explicit, null and missing bridge basis correctly");
            Check(remote.Saved.Settings!.Room.EffectiveTypes == (mode == "fresh"
                ? SharedActivityEventTypes.Life | SharedActivityEventTypes.Ship : SharedActivityEventTypes.Life),
                "stale runtime expansion leaves the completed narrowing in place");
        }
    }

    private sealed class BasisRemote : IEventSharingRemote, IEventFeedRemote
    {
        internal readonly List<(long Revision, long? Basis)> Writes = [];
        internal EventSharingRemoteSnapshot Saved = new(1, 5, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
            Settings(SharedActivityEventTypes.Life | SharedActivityEventTypes.Server));
        public Task<EventSharingRemoteSnapshot> ReadEventsAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
            Task.FromResult(Saved);
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext owner, long generation, long expected,
            string operation, bool enabled, SharedEventPreferences settings, CancellationToken token, Func<bool>? canDefault = null) =>
            throw new InvalidOperationException("runtime must forward basis through the new overload");
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext owner, long generation, long expected,
            string operation, bool enabled, SharedEventPreferences settings, CancellationToken token, Func<bool>? canDefault, long? basis)
        {
            Writes.Add((expected, basis));
            if (expected != Saved.Revision || basis != Saved.Revision &&
                SharedEventPreferences.Widens(enabled, settings, Saved.PublicationEnabled, Saved.Settings))
                throw new AccountBridgeHostException("events.conflict");
            return Task.FromResult(Saved = new(1, expected + 1, operation, DateTimeOffset.UtcNow, enabled, settings));
        }
        public Task<EventFeedReceipt> WriteEventFeedAsync(BridgeAccountContext owner, long generation, string action,
            long revision, string? session, long sequence, SharedActivityEvent[] events, CancellationToken token) =>
            Task.FromResult(new EventFeedReceipt(session ?? Guid.NewGuid().ToString("N"), sequence));
    }

    internal static async Task H2()
    {
        var writes = new List<JsonElement>();
        var settings = Settings(SharedActivityEventTypes.Life);
        var operation = Guid.NewGuid().ToString("N");
        using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler(async (request, token) =>
        {
            if (request.Method == HttpMethod.Get) return new(HttpStatusCode.OK) { Content = new StringContent(
                "{\"schemaVersion\":1,\"revision\":0,\"operationId\":null,\"appliedAt\":null,\"publicationEnabled\":false,\"settings\":null}",
                System.Text.Encoding.UTF8, "application/json") }; // authoritative never-saved snapshot
            using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var body = document.RootElement.Clone(); writes.Add(body);
            if (body.GetProperty("schemaVersion").GetInt32() == 2) return new(HttpStatusCode.BadRequest);
            return Ok(1, operation, true, settings);
        }));
        // D633-A rule (12-06): a widening never downgrades, even against an
        // authoritative snapshot at the same revision.
        await Expect("events.server_upgrade_required", () => writer.SaveEventsAsync("fixture", 0, operation, true, settings, () => { }, default));
        Check(writes.Count == 1 && writes[0].GetProperty("schemaVersion").GetInt32() == 2 &&
            writes[0].GetProperty("basisRevision").ValueKind == JsonValueKind.Null, "empty old-server 400 never downgrades a widening");
    }

    internal static async Task H3()
    {
        foreach (var (status, body, code) in new[] {
            (400, "{\"code\":\"events.invalid_request\"}", "events.write_unconfirmed"),
            (400, " ", "events.write_unconfirmed"),
            (409, "{\"code\":\"events.basis_stale\"}", "events.conflict"),
            (409, "", "events.conflict"), (401, "", "events.identity_unavailable"),
            (403, "", "events.forbidden"), (428, "", "events.identity_required"),
            (503, "", "events.write_unconfirmed") })
        {
            var posts = 0;
            using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler((request, _) =>
            {
                if (request.Method == HttpMethod.Post) posts++;
                return Task.FromResult(new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(body) });
            }));
            await Expect(code, () => writer.SaveEventsAsync("fixture", 0, Guid.NewGuid().ToString("N"), true,
                Settings(SharedActivityEventTypes.Life), () => { }, default, basisRevision: 0));
            Check(posts == 1, $"status {status} with non-legacy body never downgrades");
        }
        var attempts = 0;
        using var old = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler((request, _) =>
        {
            if (request.Method == HttpMethod.Post) attempts++;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadRequest));
        }));
        // The authoritative readback also fails here, so even a withdrawal is not downgraded.
        await Expect("events.conflict", () => old.SaveEventsAsync("fixture", 0, Guid.NewGuid().ToString("N"), false,
            Settings(SharedActivityEventTypes.None), () => { }, default));
        Check(attempts == 1, "unreadable snapshot never downgrades");
    }
    private static long? Basis(JsonElement body) => body.GetProperty("basisRevision").ValueKind == JsonValueKind.Null
        ? null : body.GetProperty("basisRevision").GetInt64();

    internal static async Task H4()
    {
        foreach (long? basis in new long?[] { 5, 4, null })
        foreach (var previous in new[] { SharedActivityEventTypes.None, SharedActivityEventTypes.Server })
        {
            var sequence = new List<string>();
            var operation = Guid.NewGuid().ToString("N");
            using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    sequence.Add("GET");
                    return Ok(5, Guid.NewGuid().ToString("N"), true, Settings(previous));
                }
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var version = body.RootElement.GetProperty("schemaVersion").GetInt32();
                sequence.Add("v" + version);
                // Model an old endpoint (or v2-blocking proxy) whose v1 CAS accepts the stale intent.
                return version == 2 ? new(HttpStatusCode.BadRequest) :
                    Ok(6, operation, true, Settings(SharedActivityEventTypes.Life));
            }));
            await Expect("events.server_upgrade_required", () => writer.SaveEventsAsync("fixture", 5, operation,
                true, Settings(SharedActivityEventTypes.Life), () => { }, default, basisRevision: basis));
            Check(sequence.SequenceEqual(new[] { "v2", "GET" }), "fresh, stale and unknown basis cannot downgrade widening or mixed changes");
        }
    }

    internal static async Task H5()
    {
        foreach (long? basis in new long?[] { 5, 4, null })
        foreach (var enabled in new[] { true, false })
        {
            var sequence = new List<string>();
            var writes = new List<JsonElement>();
            var operation = Guid.NewGuid().ToString("N");
            var desired = Settings(SharedActivityEventTypes.Life);
            using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    sequence.Add("GET");
                    return Ok(5, Guid.NewGuid().ToString("N"), true, Settings(SharedActivityEventTypes.All));
                }
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var body = doc.RootElement.Clone();
                writes.Add(body);
                var version = body.GetProperty("schemaVersion").GetInt32();
                sequence.Add("v" + version);
                return version == 2 ? new(HttpStatusCode.BadRequest) : Ok(6, operation, enabled, desired);
            }));
            Check((await writer.SaveEventsAsync("fixture", 5, operation, enabled, desired, () => { }, default,
                basisRevision: basis)).Revision == 6, "authoritative narrowing and withdrawal downgrade regardless of basis");
            Check(sequence.SequenceEqual(new[] { "v2", "GET", "v1" }), "fresh GET precedes the single v1 retry");
            Check(Basis(writes[0]) == basis && !writes[1].TryGetProperty("basisRevision", out _), "only v1 omits basis");
            foreach (var field in new[] { "expectedRevision", "operationId", "publicationEnabled", "settings" })
                Check(writes[0].GetProperty(field).GetRawText() == writes[1].GetProperty(field).GetRawText(), "v1 preserves " + field);
        }
    }

    internal static async Task H6()
    {
        var root = Path.Combine(Directory.GetCurrentDirectory(), "_cxprobe", "testdata", "basis-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var owner = new BridgeAccountContext("test", "legacy", "synthetic-basis-defaults");
            var remote = new DefaultsBasisRemote();
            var store = new SharingDefaultsStore(root);
            var initializer = new SharingDefaultsInitializer(store, remote, remote, () => (owner, 1L));
            await initializer.InitializeAsync(default);
            Check(remote.Reads == 1 && remote.Writes == 1 && remote.Basis == 0 && !remote.LegacyOverload,
                "authoritative revision zero defaults explicitly use the basis overload with zero");
            Check(store.Read(owner).Events?.Applied == true, "defaults receipt records the confirmed write");
        }
        finally { /* Retain synthetic evidence in this sandbox; never delete worktree files. */ }
    }

    internal static async Task H7()
    {
        foreach (var failure in new[] { "transport", "timeout", "unavailable", "forbidden", "malformed", "invalid-settings", "older", "newer" })
        foreach (long? basis in new long?[] { 5, 4, null })
        {
            var sequence = new List<string>();
            using var writer = new PrivacyRelayWriter(new Uri("https://events.invalid"), new Handler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    sequence.Add("GET");
                    return failure switch
                    {
                        "transport" => throw new HttpRequestException("fixture"),
                        "timeout" => throw new TaskCanceledException("fixture"),
                        "unavailable" => new(HttpStatusCode.ServiceUnavailable),
                        "forbidden" => new(HttpStatusCode.Forbidden),
                        "malformed" => new(HttpStatusCode.OK) { Content = new StringContent("{}") },
                        "invalid-settings" => Ok(5, Guid.NewGuid().ToString("N"), true, new(null!, [])),
                        _ => Ok(failure == "older" ? 4 : 6, Guid.NewGuid().ToString("N"), true, Settings(SharedActivityEventTypes.All))
                    };
                }
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                sequence.Add("v" + body.RootElement.GetProperty("schemaVersion").GetInt32());
                return new(HttpStatusCode.BadRequest);
            }));
            // Even an unconditional withdrawal needs the matching authoritative GET.
            await Expect("events.conflict", () => writer.SaveEventsAsync("fixture", 5, Guid.NewGuid().ToString("N"),
                false, Settings(SharedActivityEventTypes.None), () => { }, default, basisRevision: basis));
            Check(sequence.SequenceEqual(new[] { "v2", "GET" }), "uncertain snapshot never sends v1: " + failure);
        }
    }

    private sealed class DefaultsBasisRemote : IFriendSharingRemote, IEventSharingRemote
    {
        internal int Reads, Writes;
        internal long? Basis;
        internal bool LegacyOverload;
        public Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
            Task.FromResult(new FriendSharingRemoteSnapshot(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow,
                StarBridge.Core.Friends.FriendSharedFields.None));
        public Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext owner, long generation,
            long revision, string operation, StarBridge.Core.Friends.FriendSharedFields fields, CancellationToken token) =>
            throw new InvalidOperationException("existing friend defaults must remain unchanged");
        public Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision,
            string? session, long sequence, FriendSharingSource? source, CancellationToken token) =>
            throw new InvalidOperationException("defaults must not write live presence");
        public Task<EventSharingRemoteSnapshot> ReadEventsAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        {
            Reads++;
            return Task.FromResult(new EventSharingRemoteSnapshot(1, 0, null, null, false, null));
        }
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext owner, long generation, long expected,
            string operation, bool enabled, SharedEventPreferences settings, CancellationToken token, Func<bool>? canDefault = null)
        {
            LegacyOverload = true;
            return SaveEventsAsync(owner, generation, expected, operation, enabled, settings, token, canDefault, null);
        }
        public Task<EventSharingRemoteSnapshot> SaveEventsAsync(BridgeAccountContext owner, long generation, long expected,
            string operation, bool enabled, SharedEventPreferences settings, CancellationToken token, Func<bool>? canDefault, long? basisRevision)
        {
            Writes++;
            Basis = basisRevision;
            Check(expected == 0 && enabled && settings.Room.EffectiveTypes == SharedActivityEventTypes.All,
                "default request retains revision zero and default settings");
            return Task.FromResult(new EventSharingRemoteSnapshot(1, 1, operation, DateTimeOffset.UtcNow, enabled, settings));
        }
    }
    private static async Task Expect(string code, Func<Task<EventSharingRemoteSnapshot>> save)
    {
        try { await save(); }
        catch (AccountBridgeHostException error) when (error.Code == code) { return; }
        throw new InvalidOperationException("Expected " + code);
    }
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => send(request, token);
    }
}
