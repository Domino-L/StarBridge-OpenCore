using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static class PrivacyPublicationTests
{
    public static async Task RejectedBackoff()
    {
        var diagnostic = new List<(string stage, string code, int? status)>();
        using (var writer = new PrivacyRelayWriter(new Uri("https://privacy.invalid"))) {
            writer.PublicationDiagnostic = (stage, code, status, _) => diagnostic.Add((stage, code, status));
            using var known = new HttpResponseMessage(HttpStatusCode.BadRequest) {
                Content = JsonContent.Create(new { code = "SCM_IDENTITY_UNAVAILABLE", secret = "fixture-private-value" }) };
            await writer.RecordPublicationErrorAsync(known, default);
            using var unknown = new HttpResponseMessage(HttpStatusCode.NotFound) {
                Content = JsonContent.Create(new { code = "fixture-private-value" }) };
            await writer.RecordPublicationErrorAsync(unknown, default);
            Require(diagnostic.SequenceEqual(new[] { ("publication-http", "scm_identity_unavailable", (int?)400),
                ("publication-http", "unclassified", (int?)404) }), "Diagnostic emits only a bounded status and known safe code");
        }
        foreach (var httpStatus in new[] { HttpStatusCode.BadRequest, HttpStatusCode.NotFound }) {
            using var fixture = new Fixture();
            var store = new LocalPrivacyStore(fixture.Root);
            var clock = new SharingTestClock();
            var positiveCalls = 0;
            using var publisher = new PrivacyPublication(store, () => Input, (_, data, _) => {
                if (data.GetProperty("online").GetBoolean()) {
                    positiveCalls++;
                    return Task.FromException(new AccountBridgeHostException("privacy_publication.unavailable", httpStatus: httpStatus));
                }
                return Task.CompletedTask;
            }, startTimer: false, timeProvider: clock);
            store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Settings, () => true);
            await publisher.ApplyAsync(Owner, 1, 1, default);
            Require(publisher.Status.ErrorCode == "privacy_publication.rejected", "400 and 404 must be labelled rejected");
            var calls = positiveCalls;
            await publisher.TickAsync();
            await publisher.TickAsync();
            Require(positiveCalls == calls, "Rejected publication must respect the long retry deadline");
            clock.Advance(60);
            await publisher.TickAsync();
            Require(positiveCalls > calls, "Long retry must eventually attempt publication again");
        }
    }
    private static readonly BridgeAccountContext Owner = new("test", "privacy.invalid", "OwnerMixed");
    private static PrivacyPublicationInput Input => new(Owner, 1, "Handle_Mixed", true, "EPTU",
        new(new("connected", "US", "pub_use1b_00000_001"), new("confirmed", "Orison"),
            new("confirmed", "ANVL_Test", "Test Ship")));
    private static LocalPrivacySettings Settings => new(true,
        new(PlayerSharedStateFields.Presence, false, true, []),
        new(PlayerSharedStateFields.Ship | PlayerSharedStateFields.Location | PlayerSharedStateFields.Server, true));

    internal static async Task QueuedGameEvidenceIsRechecked()
    {
        var joined = DateTimeOffset.Parse("2026-09-01T00:00:00Z");
        var community = Settings with {
            Communities = [new("fixture", joined, PlayerSharedStateFields.Presence | PlayerSharedStateFields.Ship |
                PlayerSharedStateFields.Location | PlayerSharedStateFields.Server, false, true, [])]
        };
        foreach (var lane in new[] { "friends", "organization" })
        foreach (var invalidate in new[] { "game exit", "hold expiry", "session evidence" })
        {
            var current = Input;
            var stale = true;
            void Invalidate()
            {
                if (!stale) return;
                stale = false;
                current = invalidate == "session evidence"
                    ? current with { Game = GameLogSessionSnapshot.Empty }
                    : current with { GameVersion = null, Game = GameLogSessionSnapshot.Empty };
            }
            var posts = new List<JsonElement>();
            using var handler = new Handler(async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    Require(request.RequestUri!.AbsolutePath == "/api/privacy/community-scopes", "Scoped membership preflight");
                    Invalidate();
                    return new(HttpStatusCode.OK) { Content = JsonContent.Create(new {
                        schemaVersion = 2, primaryFleetCode = "fixture",
                        communities = new[] { new { code = "fixture", name = "Fixture", joinedAt = joined } }
                    }) };
                }
                var body = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
                if (lane == "friends")
                {
                    posts.Add(body.GetProperty("source"));
                    return new(HttpStatusCode.OK) { Content = JsonContent.Create(new {
                        schemaVersion = 1, session = body.GetProperty("session").GetString(),
                        sequence = body.GetProperty("sequence").GetInt64()
                    }) };
                }
                posts.Add(body.GetProperty("state"));
                var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(body) };
                response.Headers.Add("X-StarBridge-Realtime-Version", "3");
                return response;
            });
            using var writer = new PrivacyRelayWriter(new Uri("https://privacy.invalid"), handler);
            if (lane == "friends")
            {
                var publisher = new FriendSharingPublication(
                    () => new(current, 1, StarBridge.Core.Friends.FriendSharedFields.All, true, PlayerPresenceVisibilityMode.Online),
                    (_, _) => Task.FromResult(Guid.NewGuid().ToString("N")),
                    async (snapshot, session, sequence, source, token) =>
                    {
                        Invalidate();
                        await writer.WriteFriendsLiveAsync("fixture-bearer", "publish", snapshot.Revision,
                            session, sequence, source, () => { }, token, snapshot.Input.RequireCurrentGame);
                    },
                    (_, _, _, _) => throw new InvalidOperationException("Superseded game evidence does not retire the friend session."),
                    () => current, TimeProvider.System);
                await publisher.TickAsync();
                Require(posts.Count == 0, "The queued friend payload must never reach transport.");
                await publisher.TickAsync();
            }
            else
            {
                using var fixture = new Fixture();
                var store = new LocalPrivacyStore(fixture.Root);
                store.Save(Owner, 0, Guid.NewGuid().ToString("N"), community, () => true);
                using var publisher = new PrivacyPublication(store, () => current,
                    (snapshot, payload, token) => writer.SendAsync("fixture-bearer", payload, token, () =>
                    {
                        snapshot.RequirePositiveAdmission?.Invoke();
                        snapshot.RequireCurrentGame?.Invoke();
                    }, admission: snapshot.PositiveAdmission), startTimer: false,
                    // Automatic presence: a manual "in game" choice is kept as the user's own status (not #67).
                    visibility: () => PlayerPresenceVisibilityMode.Online, lane: PrivacyPublicationLane.Ordinary);
                await publisher.ApplyAsync(Owner, 1, 1, default);
                Require(posts.Count == 0 && publisher.Status.State == "pending",
                    "Membership preflight must not allow a stale scoped POST or acknowledge it.");
                await publisher.TickAsync();
                Require(publisher.Status.State == "applied", "The next tick acknowledges the rebuilt scoped payload.");
            }
            var sent = posts.Single();
            Require(sent.GetProperty(lane == "friends" ? "presence" : "liveStatus").GetString() ==
                (invalidate == "session evidence" ? "InGame" : "AppOnline"), "Only current game status reaches transport.");
            Require(sent.GetProperty("ship").GetString() == (lane == "friends" ? null : "Unknown") &&
                sent.GetProperty("location").GetString() == (lane == "friends" ? null : "Unknown") &&
                sent.GetProperty(lane == "friends" ? "serverId" : "serverShard").ValueKind == JsonValueKind.Null &&
                sent.GetProperty("serverRegion").ValueKind == JsonValueKind.Null,
                "Neither queued publication may include obsolete ship, location or server evidence.");
        }
    }
    public static Task Projection()
    {
        foreach (var state in new[] { "confirmed", "likely", "possible", "unknown" })
        {
            var input = Input with { Game = Input.Game with { Location = new(state, "Test Location") } };
            foreach (bool? hide in new bool?[] { null, true, false })
            {
                var choices = Settings with { HideLowConfidenceLocation = hide };
                var projected = PrivacyPublicationPayload.Build(input, choices, false);
                var allowed = state == "confirmed" || (hide == false && state is "likely" or "possible");
                Require(projected.GetProperty("location").GetString() == (allowed ? "Test Location" : "Unknown"),
                    "Absent policy stays high-only; explicit off permits inferred locations only.");
                Require(projected.GetProperty("locationConfidence").GetString() == (!allowed ? "None" :
                    state == "confirmed" ? "High" : state == "likely" ? "Medium" : "Low"), "Preserve evidence confidence.");
                string? HiddenReason(JsonElement body) => body.TryGetProperty("locationHiddenReason", out var reason)
                    && reason.ValueKind == JsonValueKind.String ? reason.GetString() : null;
                var hiddenByConfidence = hide != false && state is "likely" or "possible";
                Require(HiddenReason(projected) == (hiddenByConfidence ? "lowConfidence" : null),
                    "An otherwise-shareable inferred location hidden by the confidence choice must carry only its reason, not its name.");
                Require(HiddenReason(PrivacyPublicationPayload.Build(input, choices, true)) is null &&
                    HiddenReason(PrivacyPublicationPayload.Build(input, choices, false, PlayerPresenceVisibilityMode.Invisible)) is null,
                    "Withdrawal and invisible cannot reveal even the hidden-location reason.");
                Require(PrivacyPublicationPayload.Build(input, choices, true).GetProperty("location").GetString() == "Unknown",
                    "Withdrawal overrides confidence preference.");
                Require(PrivacyPublicationPayload.Build(input, choices, false, PlayerPresenceVisibilityMode.Invisible)
                    .GetProperty("location").GetString() == "Unknown", "Invisible overrides confidence preference.");
                var transient = input with { Game = input.Game with { Location = input.Game.Location with { CanSynchronize = false } } };
                Require(PrivacyPublicationPayload.Build(transient, choices, false).GetProperty("location").GetString() == "Unknown",
                    "Display-only locations cannot be synchronized.");
                Require(HiddenReason(PrivacyPublicationPayload.Build(transient, choices, false)) is null,
                    "Display-only evidence is not a location hidden solely by the confidence preference.");
                var noLocationAudience = choices with {
                    Room = choices.Room with { AllMembersCanView = false },
                    Fleet = choices.Fleet with { AllMembersCanView = false, AdministratorsCanView = false }
                };
                Require(PrivacyPublicationPayload.Build(input, noLocationAudience, false).GetProperty("location").GetString() == "Unknown",
                    "Disabling the confidence filter cannot grant an audience.");
                Require(HiddenReason(PrivacyPublicationPayload.Build(input, noLocationAudience, false)) is null,
                    "The hidden-location reason does not grant a location audience.");
                var disconnected = input with { Game = input.Game with { Server = new("unknown") } };
                Require(PrivacyPublicationPayload.Build(disconnected, choices, false).GetProperty("location").GetString() == "Unknown",
                    "Inferred evidence cannot survive loss of the connected session.");
                Require(HiddenReason(PrivacyPublicationPayload.Build(disconnected, choices, false)) is null,
                    "Disconnected sessions cannot retain a hidden-location reason.");
                var arriving = input with { Game = input.Game with { Location = input.Game.Location with { ArrivalPendingConfirmation = true } } };
                Require(HiddenReason(PrivacyPublicationPayload.Build(arriving, choices, false)) is null,
                    "Arrival awaiting confirmation is not the confidence-filtered receiver status.");
            }
        }
        Require(!JsonSerializer.SerializeToElement(Settings, LocalPrivacyStore.Json).TryGetProperty("hideLowConfidenceLocation", out _),
            "Absent optional policy preserves legacy integrity serialization.");
        var savedPolicy = Settings with { HideLowConfidenceLocation = false };
        using (var fixture = new Fixture())
        {
            var store = new LocalPrivacyStore(fixture.Root);
            store.Save(Owner, 0, Guid.NewGuid().ToString("N"), savedPolicy, () => true);
            Require(new LocalPrivacyStore(fixture.Root).Read(Owner).Settings?.HideLowConfidenceLocation == false,
                "Explicit inferred-location choice survives account-scoped storage reload.");
        }
        var payload = PrivacyPublicationPayload.Build(Input, Settings, false);
        Require(payload.GetProperty("gameVersion").GetString() == "EPTU",
            "Only the current identity-matched game session publishes its version.");
        Require(PrivacyPublicationPayload.Build(Input with { GameVersion = null }, Settings, false)
            .GetProperty("gameVersion").ValueKind == JsonValueKind.Null,
            "Exiting or switching away from the current game session clears its version.");
        Require(PrivacyPublicationPayload.Build(Input, Settings, false, PlayerPresenceVisibilityMode.Invisible)
            .GetProperty("gameVersion").ValueKind == JsonValueKind.Null,
            "Invisible mode cannot publish a game version.");
        Require(PrivacyPublicationPayload.Build(Input with { GameVersion = null, AppAway = true }, Settings, false)
            .GetProperty("liveStatus").GetString() == "Away", "Non-playing local inactivity stays visible as Away.");
        Require(PrivacyPublicationPayload.Build(Input with { AppAway = true }, Settings, false)
            .GetProperty("liveStatus").GetString() == "InGame", "Running game overrides local app inactivity.");
        Require(payload.GetProperty("name").GetString() == "Handle_Mixed", "Preserve Handle case.");
        Require(payload.GetProperty("fleetSharedStateFields").GetInt32() == 1 &&
            payload.GetProperty("roomSharedStateFields").GetInt32() == 14, "Independent axes.");
        Require(payload.GetProperty("ship").GetString() == "Test Ship" && payload.GetProperty("location").GetString() == "Orison",
            "Current confirmed source only.");
        Require(!payload.TryGetProperty("ownedShips", out _) && !payload.TryGetProperty("accountId", out _),
            "No inventory erase, local files, credentials or client-authored account IDs.");
        Require(!payload.TryGetProperty("personalHangarSharedWithFleet", out _) &&
            !payload.TryGetProperty("sharedEvents", out _) && !payload.TryGetProperty("sharedEventTypes", out _),
            "Realtime publication cannot revoke inventory sharing or event consent.");
        foreach (var input in new[] { Input with { GameVersion = null }, Input with { Game = GameLogSessionSnapshot.Empty } })
        {
            var stale = PrivacyPublicationPayload.Build(input, Settings, false);
            Require(stale.GetProperty("location").GetString() == "Unknown" && stale.GetProperty("serverShard").ValueKind == JsonValueKind.Null,
                "Lost session evidence strips stale server/location.");
        }
        var noAudience = Settings with { Fleet = Settings.Fleet with { AllMembersCanView = false }, Room = Settings.Room with { AllMembersCanView = false } };
        Require(!PrivacyPublicationPayload.Build(Input, noAudience, false).GetProperty("online").GetBoolean(), "No audience means no live content.");
        var clear = PrivacyPublicationPayload.Build(Input, Settings, true);
        Require(clear.GetProperty("gameVersion").ValueKind == JsonValueKind.Null,
            "Withdrawing sharing clears the game version.");
        Require(!clear.TryGetProperty("personalHangarSharedWithFleet", out _) &&
            !clear.TryGetProperty("sharedEvents", out _), "Withdrawal also leaves other publication domains untouched.");
        Require(clear.GetProperty("roomSharedStateFields").GetInt32() == 0 && clear.GetProperty("fleetSharedStateFields").GetInt32() == 0 &&
            !clear.GetProperty("online").GetBoolean() && clear.GetProperty("liveStatus").GetString() == "Offline" &&
            clear.GetProperty("serverShard").ValueKind == JsonValueKind.Null, "Clear removes both axes and stale values.");
        return Task.CompletedTask;
    }

    public static async Task Lifecycle()
    {
        var clock = new SharingTestClock();
        using var fixture = new Fixture();
        var store = new LocalPrivacyStore(fixture.Root);
        var current = Input;
        var sent = new List<JsonElement>();
        bool fail = false;
        using var publisher = new PrivacyPublication(store, () => current, (_, data, _) => {
            sent.Add(data.Clone());
            return fail ? Task.FromException(new HttpRequestException()) : Task.CompletedTask;
        }, startTimer: false, timeProvider: clock);
        var changes = 0;
        publisher.StatusChanged += () => changes++;
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Settings, () => true);
        await publisher.TickAsync();
        Require(sent.Count == 0, "Existing local save is not consent to publish.");
        Require(changes == 0, "An unchanged inactive status raises no change notification.");
        current = current with { IdentityConfirmed = false };
        Require((await publisher.ApplyAsync(Owner, 1, 1, default)).State == "identityRequired" && sent.Count == 0,
            "Unconfirmed identity cannot begin sharing.");
        current = Input;
        var beforeApply = changes;
        Require((await publisher.ApplyAsync(Owner, 1, 1, default)).State == "applied", "Explicit apply acknowledges revision.");
        Require(changes > beforeApply, "A status change notifies the client so the status light need not poll.");
        store.Save(Owner, 1, Guid.NewGuid().ToString("N"), Settings with { PublicationEnabled = false }, () => true);
        await publisher.TickAsync();
        Require(publisher.Status.State == "withdrawn" && !sent[^1].GetProperty("online").GetBoolean(), "Saved off clears live state.");
        store.Save(Owner, 2, Guid.NewGuid().ToString("N"), Settings, () => true);
        await publisher.TickAsync();
        Require(!sent[^1].GetProperty("online").GetBoolean(), "Turning off revokes consent; merely saving on does not reauthorize.");
        await publisher.ApplyAsync(Owner, 1, 3, default);
        Require(publisher.Status.AppliedRevision == 3, "Explicit confirmation restores the current saved revision.");
        fail = true;
        Require(!await publisher.StopAsync(default, explicitRequest: true) && publisher.Status.State == "withdrawalPending", "Failed manual withdrawal is not success.");
        fail = false;
        clock.Advance(60);
        await publisher.TickAsync();
        Require(publisher.Status.State == "withdrawn" && !sent[^1].GetProperty("online").GetBoolean(), "Reconnect retries only withdrawal.");
        var count = sent.Count;
        var idleChanges = changes;
        await publisher.TickAsync();
        Require(sent.Count == count, "Stopped sharing is not restored by timer.");
        Require(changes == idleChanges, "An idle tick without a status change raises no notification.");
        await publisher.ApplyAsync(Owner, 1, 3, default);
        current = Input with { Owner = Owner with { Subject = "Other" }, Generation = 2 };
        publisher.Invalidate();
        Require(publisher.Status.State == "inactive", "Account event clears status before the next timer tick.");
        count = sent.Count;
        await publisher.TickAsync();
        Require(sent.Count == count && publisher.Status.State == "inactive", "New account never inherits consent.");
    }

    public static async Task Ordering()
    {
        using var fixture = new Fixture();
        var store = new LocalPrivacyStore(fixture.Root);
        var current = Input;
        var entered = new TaskCompletionSource();
        var release = new TaskCompletionSource();
        var sent = new List<JsonElement>();
        using var publisher = new PrivacyPublication(store, () => current, async (_, data, token) => {
            sent.Add(data.Clone());
            if (sent.Count == 1) { entered.SetResult(); await release.Task.WaitAsync(token); }
        }, startTimer: false);
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Settings, () => true);
        var apply = publisher.ApplyAsync(Owner, 1, 1, default);
        await entered.Task;
        var stop = publisher.StopAsync(default);
        Require(!stop.IsCompleted, "Withdrawal queues behind in-flight publication.");
        release.SetResult();
        await apply; await stop;
        Require(sent.Count == 2 && !sent[^1].GetProperty("online").GetBoolean(), "Clear is the final write, not a racing old publish.");
        current = current with { Generation = 2 };
        try { await publisher.ApplyAsync(Owner, 1, 1, default); throw new Exception("Expected stale rejection"); }
        catch (LocalPrivacyException e) when (e.Code == "privacy_publication.account_changed") { }
    }

    public static async Task FailClosed()
    {
        using var fixture = new Fixture();
        var store = new LocalPrivacyStore(fixture.Root);
        var sent = new List<JsonElement>();
        bool rejectOnline = false;
        bool rejectClear = false;
        var clock = new SharingTestClock();
        using var publisher = new PrivacyPublication(store, () => Input, (_, data, _) => {
            sent.Add(data.Clone());
            var online = data.GetProperty("online").GetBoolean();
            return (online && rejectOnline) || (!online && rejectClear)
                ? Task.FromException(new AccountBridgeHostException("privacy_publication.response_invalid"))
                : Task.CompletedTask;
        }, startTimer: false, timeProvider: clock);
        await publisher.StopAsync(default);
        Require(sent.Count == 0, "Inactive shutdown cannot write remote state.");
        await publisher.StopAsync(default, explicitRequest: true);
        Require(sent.Count == 1 && !sent[0].GetProperty("online").GetBoolean(), "Explicit stop can withdraw a previous client's state.");
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Settings, () => true);
        rejectOnline = rejectClear = true;
        await publisher.ApplyAsync(Owner, 1, 1, default);
        Require(sent.Count == 3 && publisher.Status.State == "reconnecting" && store.HasPublicationConsent(Owner), "Uncertain acknowledgement triggers a compensating clear without revoking consent.");
        rejectOnline = rejectClear = false;
        await publisher.TickAsync();
        Require(!sent[^1].GetProperty("online").GetBoolean() && publisher.Status.State == "reconnecting" &&
            publisher.Status.ErrorCode == "privacy_publication.response_invalid", "Cleanup retains the publication failure, never a manual pause.");
        var count = sent.Count;
        await publisher.TickAsync();
        Require(sent.Count == count, "Receipt failure must respect long retry backoff.");
        clock.Advance(60);
        await publisher.TickAsync();
        Require(!publisher.ClearPending && !sent[^1].GetProperty("online").GetBoolean(),
            "The first retry deadline clears before positive recovery.");
        await publisher.TickAsync();
        Require(publisher.Status.State == "applied", "Receipt failure recovers without user action.");
        var file = Directory.GetFiles(Path.Combine(fixture.Root, "privacy-local-v1"), "*.json").Single();
        File.WriteAllText(file, "invalid fixture policy");
        await publisher.TickAsync();
        Require(!sent[^1].GetProperty("online").GetBoolean() && publisher.Status.State == "failed", "Unreadable policy clears previously published state.");
        File.Delete(file);
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Settings, () => true);
        await publisher.ApplyAsync(Owner, 1, 1, default);
        File.Delete(file);
        await publisher.TickAsync();
        Require(!sent[^1].GetProperty("online").GetBoolean() && publisher.Status.State == "failed", "Missing policy also clears previously published state.");
    }

    public static async Task Wire()
    {
        var calls = new List<string>();
        bool dropFields = false;
        string? sharingContext = "VERIFIED-FLEET";
        using var handler = new Handler(async (request, token) => {
            calls.Add(request.Method + " " + request.RequestUri!.AbsolutePath);
            Require(request.Headers.Authorization?.Scheme == "Bearer", "SCM bearer only.");
            if (request.RequestUri!.AbsolutePath == "/api/fleets/membership")
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(new
                    { fleetCode = sharingContext, fleetCodes = new[] { "OTHER-COMMUNITY", "VERIFIED-FLEET" } }) };
            if (request.Method == HttpMethod.Get)
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(new[] { new { groupId = "owned" } }) };
            var body = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
            Require(body.GetProperty("fleetVisibilityGroupIds").GetArrayLength() == 0 &&
                body.GetProperty("roomVisibilityGroupIds").GetArrayLength() == 0, "Retired group references never reach publication.");
            if (body.GetProperty("online").GetBoolean())
                Require(body.GetProperty("fleet").GetString() == (sharingContext ?? "No Fleet"),
                    "Fleet uses the explicit sharing context, never the first item of multiple memberships.");
            var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = dropFields ? JsonContent.Create(new { name = "Handle_Mixed" }) :
                new StringContent(JsonSerializer.Serialize(body, new JsonSerializerOptions { WriteIndented = true })) };
            response.Headers.Add("X-StarBridge-Realtime-Version", "1");
            return response;
        });
        using var writer = new PrivacyRelayWriter(new Uri("https://privacy.invalid"), handler);
        var settings = Settings with { Fleet = Settings.Fleet with { VisibilityGroupIds = ["owned"] } };
        await writer.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, settings, false), default);
        Require(calls.SequenceEqual(new[] { "GET /api/fleets/membership", "POST /api/players/realtime" }), "Membership checked without querying retired groups.");
        sharingContext = null;
        await writer.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, settings, false), default);
        sharingContext = "VERIFIED-FLEET";
        calls.Clear();
        await writer.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input,
            settings with { Fleet = settings.Fleet with { VisibilityGroupIds = ["foreign"] } }, false), default);
        Require(calls.SequenceEqual(new[] { "GET /api/fleets/membership", "POST /api/players/realtime" }),
            "Legacy references do not block unrelated audiences or authorize any group.");
        dropFields = true;
        try { await writer.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, Settings, true), default); throw new Exception("Expected echo rejection"); }
        catch (AccountBridgeHostException e) when (e.Code == "privacy_publication.response_invalid") { }
        foreach (var code in new[] { HttpStatusCode.Redirect, HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden,
            HttpStatusCode.Gone, HttpStatusCode.NotFound, HttpStatusCode.MethodNotAllowed })
        {
            var attempts = new List<string>();
            using var denied = new PrivacyRelayWriter(new Uri("https://privacy.invalid"), new Handler((request, _) => {
                attempts.Add(request.Method + " " + request.RequestUri!.AbsolutePath);
                return Task.FromResult(new HttpResponseMessage(code));
            }));
            try { await denied.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, Settings, true), default); throw new Exception("Expected denied route"); }
            catch (AccountBridgeHostException) { }
            Require(attempts.SequenceEqual(new[] { "POST /api/players/realtime" }),
                "Unsupported service never falls back to destructive legacy full publication.");
        }
        foreach (var version in new[] { "", "2" })
        {
            using var incompatible = new PrivacyRelayWriter(new Uri("https://privacy.invalid"), new Handler(async (request, token) => {
                var response = new HttpResponseMessage(HttpStatusCode.OK) { Content =
                    new StringContent(await request.Content!.ReadAsStringAsync(token)) };
                if (version.Length > 0) response.Headers.Add("X-StarBridge-Realtime-Version", version);
                return response;
            }));
            try { await incompatible.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, Settings, true), default); throw new Exception("Expected version rejection"); }
            catch (AccountBridgeHostException e) when (e.Code == "privacy_publication.response_invalid") { }
        }
        foreach (var status in new[] { HttpStatusCode.RequestTimeout, HttpStatusCode.TooManyRequests,
            HttpStatusCode.InternalServerError, HttpStatusCode.BadGateway, HttpStatusCode.ServiceUnavailable, HttpStatusCode.GatewayTimeout })
        {
            using var unavailable = new PrivacyRelayWriter(new Uri("https://privacy.invalid"),
                new Handler((_, _) => Task.FromResult(new HttpResponseMessage(status))));
            try { await unavailable.SendAsync("fixture-bearer", PrivacyPublicationPayload.Build(Input, Settings, true), default); throw new Exception("Expected transient failure"); }
            catch (AccountBridgeHostException e) when (e.Code == "privacy_publication.temporarily_unavailable") { }
        }
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    { protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) => send(request, cancellationToken); }
    private static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
    private sealed class Fixture : IDisposable
    {
        public string Root { get; } = Path.Combine(Path.GetTempPath(), "starbridge-privacy-publication-test-" + Guid.NewGuid().ToString("N"));
        public void Dispose() { if (Directory.Exists(Root)) Directory.Delete(Root, true); }
    }
}
