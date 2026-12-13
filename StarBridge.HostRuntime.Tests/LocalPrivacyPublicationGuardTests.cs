using System.Net.Http;
using System.Net.Http.Json;
using System.Reflection;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Presence;
using StarBridge.Core.ShipMedia;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.LegacyRelay;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class LocalPrivacyPublicationGuardTests
{
    private static readonly BridgeAccountContext Owner = new("test", "https://privacy.invalid", "publication-guard-fixture");
    private const long Receipt = 1L << 40;

    internal static async Task MatchingPublicationSaves()
    {
        using var fixture = new PublicationFixture();
        await fixture.ApplyAsync();
        var status = fixture.Publisher.StatusFor(Owner, 1);
        Check(status.State == "applied" && status.AppliedRevision == fixture.Store.Read(Owner).Revision,
            "Applied revision must match the published local settings.");
        Check(status.GuardReceipt == fixture.PublicationGuard.Receipt,
            "Bridge status must carry the receipt accepted by guarded saves.");
        Check(fixture.Dispatcher.Dispatch(fixture.SaveRequest(fixture.PublicationGuard)).Response.Error is null,
            "An applied revision and its matching receipt must admit a D93 default.");
        Check(fixture.Store.Read(Owner).Settings?.Communities?.Single().Code == "FIXTURE",
            "The admitted default must be saved.");
        await VerifySave(_ => new("applied", AppliedRevision: 1, GuardReceipt: Receipt), includeGuard: true, shouldSave: true);
    }

    internal static async Task PauseOrWithdrawalBeforeCommitRejects()
    {
        foreach (var changed in new PrivacyPublicationStatus?[] { null, new("withdrawn", AppliedRevision: 1) })
        {
            // Earlier checks still see the receipt. Once the replacement has
            // been staged, the final check sees the pause or withdrawal.
            await VerifySave(directory => Directory.GetFiles(directory, "*.tmp").Length != 0
                ? changed : new("applied", AppliedRevision: 1, GuardReceipt: Receipt), includeGuard: true, shouldSave: false);
        }
    }

    internal static Task DifferentPublicationRevisionRejects() =>
        VerifySave(_ => new("applied", AppliedRevision: 2, GuardReceipt: Receipt), includeGuard: true, shouldSave: false);

    internal static Task ManualSaveIgnoresPublication() =>
        VerifySave(_ => throw new InvalidOperationException("A manual save must not read publication."),
            includeGuard: false, shouldSave: true);

    internal static async Task InvisibleObservationFencesReplacement()
    {
        var timeout = TimeSpan.FromSeconds(5);
        for (var attempt = 0; attempt < 8; attempt++)
        {
            using var fixture = new PublicationFixture();
            await fixture.ApplyAsync();
            var before = File.ReadAllBytes(fixture.PolicyPath);
            var request = fixture.SaveRequest(fixture.PublicationGuard);
            var checkedPublication = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var observerAttempted = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var firstAttempt = true;
            var dispatcher = new LocalPrivacyDispatcher(fixture.Store, () => (Owner, 1), (owner, generation) =>
            {
                var status = fixture.Publisher.ReadStatusForLocalSave(owner, generation);
                if (firstAttempt && Directory.EnumerateFiles(fixture.PolicyDirectory, "*.tmp").Any())
                {
                    firstAttempt = false;
                    Check(status?.State == "applied", "The first final recheck should pass.");
                    checkedPublication.SetResult();
                    Check(!observerAttempted.Task.WaitAsync(timeout).GetAwaiter().GetResult(),
                        "The observer could enter after the final recheck and before replacement.");
                    Check(fixture.RealtimeStatus == 1,
                        "Realtime invisibility became visible while the recheck held the commit monitor.");
                }
                return status;
            });

            // Force the first move to retry. The observer must be able to record
            // the pause between attempts, even though the save retains admission.
            using var reader = new FileStream(fixture.PolicyPath, FileMode.Open, FileAccess.Read, FileShare.Read);
            var observe = Task.Run(async () =>
            {
                await checkedPublication.Task.WaitAsync(timeout);
                var gate = fixture.Store.PublicationObservationGate;
                var entered = Monitor.TryEnter(gate);
                if (entered) Monitor.Exit(gate);
                observerAttempted.SetResult(entered);
                fixture.Publisher.RecordRealtimeInvisible(Owner, 1, () =>
                {
                    Check(Monitor.IsEntered(gate), "The realtime status write must share the commit monitor.");
                    fixture.RealtimeStatus = 3;
                })();
            });
            var save = Task.Run(() => dispatcher.Dispatch(request).Response);
            await Task.WhenAll(observe, save).WaitAsync(timeout);
            Check((await save).Error?.Code == "privacy_local.publication_changed",
                "A pause recorded before the retry must reject the save.");
            Check(before.SequenceEqual(File.ReadAllBytes(fixture.PolicyPath)),
                "The rejected save changed the privacy file.");
        }
    }

    internal static async Task RealtimeInvisibleAfterFinalRecheckRejects()
    {
        var timeout = TimeSpan.FromSeconds(5);
        for (var attempt = 1; attempt <= 8; attempt++)
        {
            using var transport = new ParkedRealtimeHttpHandler();
            var endpoint = new Uri("https://privacy.invalid/");
            var options = new ScmOAuthOptions(Owner.Authority, endpoint, endpoint, endpoint,
                "fixture", "fixture", "fixture", "/fixture-callback");
            using var host = new ScmAccountBridgeHost(
                new OAuthPkceClient(new ScmHttpClient(transport), new NoCredentialIo(), options, () => "fixture-device"),
                new ScmProfileCacheStore(), Owner.Environment, () => null,
                initialSession: new(Owner.Authority, Owner.Subject, "Fixture", "", DateTimeOffset.UtcNow.AddMinutes(5), []),
                initialGeneration: 1);

            PresenceVisibilityBridge? bridge = null;
            using var fixture = new PublicationFixture(
                () => bridge!.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false));
            var finalRecheck = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var realtimeArrived = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var gate = fixture.Store.PublicationObservationGate;
            FileStream? replacementBlocker = null;
            void AllowReplacement() => Interlocked.Exchange(ref replacementBlocker, null)?.Dispose();

            var recordInvisible = fixture.Publisher.RecordRealtimeInvisible;
            using var visibility = host.ConfigurePublicationVisibility(read => new(new(fixture.Root),
                () => (host.GameplayTimeContext, host.Generation), fixture.Publisher.ChangeVisibilityAsync,
                host.SetPresenceVisibilityAuthorityAsync, () => host.PresenceRequiresSessionConfirmation, read,
                (snapshot, wake) =>
                {
                    // If raw status 3 escapes the fence, the file is already replaceable
                    // by the time the bridge tries to record the pause behind that fence.
                    if (snapshot.Observation == 3 && !Monitor.IsEntered(gate))
                    {
                        AllowReplacement();
                        realtimeArrived.TrySetResult();
                    }
                    fixture.Publisher.ObserveVisibility(snapshot, wake);
                }), (owner, generation, write) =>
                {
                    realtimeArrived.TrySetResult();
                    return recordInvisible(owner, generation, write);
                });
            bridge = visibility;

            var statusUpdated = GetRealtimeStatusCallback(host);
            statusUpdated(0, 1);
            visibility.ConfirmObservedModeForExplicitSharing(Owner, 1);
            await fixture.ApplyAsync().WaitAsync(timeout);
            var guard = fixture.PublicationGuard;
            var request = fixture.SaveRequest(guard);
            var path = fixture.PolicyPath;
            var before = File.ReadAllBytes(path);
            var dispatcher = new LocalPrivacyDispatcher(fixture.Store, () => (host.GameplayTimeContext, host.Generation),
                (owner, generation) =>
                {
                    var status = fixture.Publisher.ReadStatusForLocalSave(owner, generation);
                    if (Monitor.IsEntered(gate) && !finalRecheck.Task.IsCompleted)
                    {
                        Check(status is { State: "applied" } && status.AppliedRevision == guard.Revision &&
                            status.GuardReceipt == guard.Receipt, "The final recheck must accept the original grant.");
                        finalRecheck.SetResult();
                        realtimeArrived.Task.WaitAsync(timeout).GetAwaiter().GetResult();
                    }
                    return status;
                });

            // Force a retry until the realtime callback can make status 3 observable.
            replacementBlocker = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            try
            {
                var observe = Task.Run(async () =>
                {
                    await finalRecheck.Task.WaitAsync(timeout);
                    statusUpdated(0, 3);
                    AllowReplacement();
                });
                var save = Task.Run(() => dispatcher.Dispatch(request).Response);
                await Task.WhenAll(observe, save).WaitAsync(timeout + timeout);

                var response = await save;
                var unchanged = before.AsSpan().SequenceEqual(File.ReadAllBytes(path));
                Check(response.Error?.Code == "privacy_local.publication_changed" && unchanged,
                    $"Attempt {attempt}: expected publication_changed with unchanged bytes, got " +
                    $"{response.Error?.Code ?? "success"} with {(unchanged ? "unchanged" : "changed")} bytes.");
            }
            finally { AllowReplacement(); }
        }
    }

    // Reuse the callback installed by EnsureAccountRealtime at the transport
    // boundary, before a socket is opened. The fixture never writes Host state.
    private static Action<long, int> GetRealtimeStatusCallback(ScmAccountBridgeHost host)
    {
        const BindingFlags members = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(ScmAccountBridgeHost);
        type.GetMethod("EnsureAccountRealtime", members)!.Invoke(host, null);
        var client = type.GetField("_accountRealtime", members)!.GetValue(host);
        Check(client is ScmRealtimeClient, "The Host must create the realtime client for the fixture session.");
        return (Action<long, int>)typeof(ScmRealtimeClient).GetFields(members)
            .Single(field => field.FieldType == typeof(Action<long, int>)).GetValue(client)!;
    }

    private sealed class ParkedRealtimeHttpHandler(bool businessIdentity = false) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
        {
            if (businessIdentity && request.RequestUri!.AbsolutePath == "/app-api/starbridge/v1/business-identity")
                return new(System.Net.HttpStatusCode.OK) { Content = JsonContent.Create(new
                {
                    schemaVersion = 1, subject = Owner.Subject, issuer = "fixture",
                    businessSubjectId = "scm-v1:" + new string('a', 64), scopes = new[] { "profile.read" }
                }) };
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellation);
            throw new InvalidOperationException("The fixture must never issue a socket ticket.");
        }
    }

    private sealed class NoCredentialIo : ITokenVault
    {
        public void SaveRefreshToken(string accountKey, string refreshToken) => throw new InvalidOperationException();
        public string? LoadRefreshToken(string accountKey) => throw new InvalidOperationException();
        public string? LoadActiveAccountKey() => throw new InvalidOperationException();
        public void DeleteRefreshToken(string accountKey) => throw new InvalidOperationException();
    }

    internal static async Task WithdrawWhileInvisibleDoesNotReleaseQueuedDefault()
    {
        using var transport = new ParkedRealtimeHttpHandler();
        var endpoint = new Uri("https://privacy.invalid/");
        var options = new ScmOAuthOptions(Owner.Authority, endpoint, endpoint, endpoint,
            "fixture", "fixture", "fixture", "/fixture-callback");
        using var host = new ScmAccountBridgeHost(
            new OAuthPkceClient(new ScmHttpClient(transport), new NoCredentialIo(), options, () => "fixture-device"),
            new ScmProfileCacheStore(), Owner.Environment, () => null,
            initialSession: new(Owner.Authority, Owner.Subject, "Fixture", "", DateTimeOffset.UtcNow.AddMinutes(5), []),
            initialGeneration: 1);
        PresenceVisibilityBridge? bridge = null;
        using var fixture = new PublicationFixture(
            () => bridge!.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false));
        var recordedRealtimeInvisible = false;
        using var visibility = host.ConfigurePublicationVisibility(read => new(new(fixture.Root),
            () => (host.GameplayTimeContext, host.Generation), fixture.Publisher.ChangeVisibilityAsync,
            host.SetPresenceVisibilityAuthorityAsync, () => host.PresenceRequiresSessionConfirmation, read,
            fixture.Publisher.ObserveVisibility), (owner, generation, write) =>
            {
                recordedRealtimeInvisible = true;
                return fixture.Publisher.RecordRealtimeInvisible(owner, generation, write);
            });
        bridge = visibility;
        var statusUpdated = GetRealtimeStatusCallback(host);
        statusUpdated(0, 1);
        visibility.ConfirmObservedModeForExplicitSharing(Owner, 1);
        await fixture.ApplyAsync();
        var oldGuard = fixture.PublicationGuard;
        var oldObservation = fixture.Store.PublicationGeneration(Owner);
        statusUpdated(0, 3);
        Check(recordedRealtimeInvisible && fixture.Store.PublicationGeneration(Owner) > oldObservation,
            "The realtime write must invalidate the receipt before any visibility read.");
        Check(visibility.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false).Observation == 3 &&
            !fixture.Publisher.IsPositivePublicationAllowed(Owner, 1), "Realtime status 3 must suspend publication.");
        var queued = fixture.SaveRequest(oldGuard);
        Check(await fixture.Publisher.StopAsync(default, explicitRequest: true), "Withdrawal should succeed.");
        statusUpdated(0, 1);
        Check(visibility.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false).Observation == 1,
            "The same transport must report the return online.");
        Check(fixture.Store.IsPublicationRevoked(Owner), "Returning online must retain revoked consent.");
        var before = File.ReadAllBytes(fixture.PolicyPath);
        Check(fixture.Dispatcher.Dispatch(queued).Response.Error?.Code == "privacy_local.publication_changed",
            "A D93 default queued before withdrawal must stay rejected.");
        Check(before.SequenceEqual(File.ReadAllBytes(fixture.PolicyPath)) && fixture.Positives.Count == 1,
            "The stale default must neither save nor publish.");
        await fixture.ApplyAsync();
        Check(fixture.Positives.Count == 2 &&
            fixture.Dispatcher.Dispatch(fixture.SaveRequest(oldGuard)).Response.Error?.Code == "privacy_local.publication_changed",
            "A later explicit grant may publish the saved policy but cannot revive the old default.");
    }

    internal static async Task D93UsesHostPublicationStatus()
    {
        using var fixture = new PublicationFixture();
        for (var revision = 1; revision < 7; revision++)
        {
            var saved = fixture.Store.Read(Owner);
            fixture.Store.Save(Owner, saved.Revision, Guid.NewGuid().ToString("N"), saved.Settings!, () => true);
        }
        await fixture.ApplyAsync();
        // Same response serializer as the production privacy.publicationStatus dispatcher.
        var request = BridgeEnvelope.Request("privacy.publicationStatus", Guid.NewGuid().ToString("N"), 1,
            new { schemaVersion = 1 }, Owner);
        var payload = BridgeEnvelope.Response(request, fixture.Publisher.StatusFor(Owner, 1)).Payload;
        Check(payload.GetProperty("state").GetString() == "applied" &&
            payload.GetProperty("appliedRevision").GetInt64() == 7 &&
            !payload.GetProperty("firstUseRequired").GetBoolean(),
            "D93 must receive the same wire state, revision and first-use flag as the Flutter fixture.");
        // Flutter uses 2^40 as its example; production receipts are opaque per acknowledgement.
        var receipt = payload.GetProperty("guardReceipt").GetInt64();
        Check(receipt >= Receipt && receipt <= 9007199254740991L,
            "D93 must receive a positive, exactly representable integer receipt.");
        Check(fixture.Dispatcher.Dispatch(fixture.SaveRequest((7, receipt))).Response.Error is null,
            "The receipt exposed on the wire must authorize the same guarded save Flutter constructs.");
    }

    internal static async Task HangarConsentAtSend()
    {
        foreach (var state in new[] { "withdrawn", "unasked", "paused", "invisible", "allowed" })
        {
            using var policy = new PublicationFixture();
            if (state != "unasked") await policy.ApplyAsync();
            if (state == "withdrawn")
                Check(await policy.Publisher.StopAsync(default, explicitRequest: true), "Persist withdrawal before recreating the host.");
            if (state == "paused")
                await policy.Store.SetPublicationPausedAsync(Owner, policy.Store.Read(Owner).Revision, true, () => true);
            var store = new LocalPrivacyStore(policy.Root);
            using var publisher = new PrivacyPublicationPair(store,
                () => new(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty),
                (_, _, _) => Task.CompletedTask, startTimer: false,
                visibility: () => state == "invisible" ? PlayerPresenceVisibilityMode.Invisible : PlayerPresenceVisibilityMode.Online);
            using var fixture = new SharingSaveFixture();
            using var visibility = BindRealtimeConsent(fixture, policy);
            fixture.Host.ConfigureSharedPublicationAuthorization(publisher.IsPositivePublicationAllowed,
                publisher.IsPublicationSuspended, store);
            if (state == "invisible") GetRealtimeStatusCallback(fixture.Host)(0, 3);
            var editor = await fixture.ReadHangar();
            var enabled = await fixture.SaveHangar(editor, ["A", "B"]);
            var expected = state switch
            {
                "paused" => SharingPaused,
                "invisible" => Invisible,
                _ => ConsentRequired
            };
            Check(state == "allowed" ? enabled.Status == "accepted" && fixture.HangarWrites == 1 :
                enabled.Status == "rejected" && enabled.Error == expected && fixture.HangarWrites == 0,
                $"Hangar expansion must respect {state} at send. Result {enabled}, writes {fixture.HangarWrites}.");
            if (state == "allowed")
            {
                editor = await fixture.ReadHangar();
                var mixed = await fixture.SaveHangar(editor, ["C"]);
                Check(mixed.Status == "accepted" && fixture.HangarWrites == 3,
                    "An allowed mixed save must use the narrowing receipt's version for the expansion.");
            }

            var writes = fixture.HangarWrites;
            editor = await fixture.ReadHangar();
            var disabled = await fixture.SaveHangar(editor, []);
            Check(disabled.Status == "accepted" && fixture.HangarWrites == writes + 1,
                $"Closing hangar sharing must send while {state}.");
        }
    }

    internal static async Task HangarExplicitSaveChecksMembership()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var editor = await fixture.ReadHangar();
        var oldJoinedAt = fixture.JoinedAt;
        fixture.JoinedAt = fixture.JoinedAt.AddDays(1);
        var refused = await fixture.SaveHangar(editor, [], joinedAt: oldJoinedAt);
        Check(refused is { Status: "rejected", Error: "membershipChanged" } && fixture.HangarWrites == 0,
            "An explicit old membership command must not change the new membership.");
        editor = await fixture.ReadHangar();
        fixture.JoinedAt = fixture.JoinedAt.AddDays(1);
        Check((await fixture.SaveHangar(editor, [])).Status == "accepted" && fixture.HangarWrites == 1,
            "An ordinary audience reduction must still remove the expired selection.");
    }

    internal static async Task HangarImageUploadChecksConsentAtSend()
    {
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        using var fixture = new SharingSaveFixture();
        using var visibility = BindRealtimeConsent(fixture, policy);
        var status = GetRealtimeStatusCallback(fixture.Host);
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var snapshot = new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture",
            [new(Guid.NewGuid().ToString("N"), "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow.AddDays(-1))]);
        fixture.Host.ConfigureHangarSharingSource(_ => snapshot);
        fixture.Host.ConfigureHangarSharingImages((_, _, _) =>
        {
            status(0, 3);
            return "data:image/png;base64,AA==";
        });
        var editor = await fixture.ReadHangar();
        var blocked = await fixture.SaveHangar(editor, ["A"], includeImages: true);
        Check(blocked is { Status: "rejected", Error: Invisible } && fixture.MediaWrites == 0 && fixture.HangarWrites == 0,
            $"Invisibility during image preparation must block the upload and the inventory PUT. Result {blocked}.");
        status(0, 1);
        visibility.ConfirmObservedModeForExplicitSharing(Owner, 1);
        await policy.ApplyAsync();
        Check(policy.Publisher.IsPositivePublicationAllowed(Owner, 1), "Explicit resume must reopen publication for the fixture.");
        fixture.Host.ConfigureHangarSharingImages((_, _, _) => "data:image/png;base64,AA==");
        editor = await fixture.ReadHangar();
        var allowed = await fixture.SaveHangar(editor, ["A"], includeImages: true);
        Check(allowed.Status == "accepted" && fixture.MediaWrites == 1 && fixture.HangarWrites == 1,
            $"With current consent, the same audience can upload and publish. Result {allowed}.");
    }

    internal static async Task EventExplicitSaveChecksMembership()
    {
        using var fixture = new SharingSaveFixture();
        var settings = new SharedEventPreferences(SharedEventChoice.Unconfirmed,
            [new("A", fixture.JoinedAt, SharedEventChoice.Unconfirmed)]);
        fixture.JoinedAt = fixture.JoinedAt.AddDays(1);
        Task<EventSharingRemoteSnapshot> Save(SharedEventPreferences choices) =>
            fixture.Host.SaveEventsAsync(Owner, 1, fixture.SavedEvents?.Revision ?? 0,
                Guid.NewGuid().ToString("N"), false, choices, default);
        async Task Expect(string code)
        {
            try { await Save(settings); }
            catch (AccountBridgeHostException error) when (error.Code == code)
            {
                Check(fixture.EventWrites == 1, "An unavailable directory must not send another event refusal.");
                return;
            }
            throw new InvalidOperationException("Expected " + code);
        }
        var pruned = await Save(settings);
        Check(pruned.Revision == 1 && fixture.EventWrites == 1 && pruned.Settings?.Communities.Length == 0,
            "An expired refusal must be omitted rather than applied to the new membership.");
        fixture.DirectoryUnavailable = true;
        await Expect("refreshRequired");
        fixture.DirectoryUnavailable = false;
        settings = settings with { Communities = [settings.Communities[0] with { JoinedAt = fixture.JoinedAt }] };
        Check((await Save(settings)).Revision == 2 && fixture.EventWrites == 2,
            "A refusal for the current membership must send.");
    }

    private sealed partial class SharingSaveFixture : HttpMessageHandler
    {
        private readonly PrivacyRelayWriter _writer;
        private readonly CommunityClient _client;
        private readonly HangarMediaClient _media;
        private readonly ParkedRealtimeHttpHandler _oauth = new(businessIdentity: true);
        private string[] _selected = ["A"];
        private string _version = new('a', 64);
        internal DateTimeOffset JoinedAt { get; set; } = DateTimeOffset.UnixEpoch.AddDays(1);
        internal DateTimeOffset? CJoinedAt { get; set; }
        internal bool DirectoryUnavailable { get; set; }
        internal bool BDeparted { get; set; }
        internal int HangarWrites { get; private set; }
        internal int EventWrites { get; private set; }
        internal int MediaWrites { get; private set; }
        internal int OfficialWrites { get; private set; }
        internal int FriendWrites { get; private set; }
        internal EventSharingRemoteSnapshot? SavedEvents { get; set; }
        private FriendSharingRemoteSnapshot _friendSettings = new(1, 1, Guid.NewGuid().ToString("N"),
            DateTimeOffset.UtcNow, StarBridge.Core.Friends.FriendSharedFields.Presence | StarBridge.Core.Friends.FriendSharedFields.Ship);
        internal ScmAccountBridgeHost Host { get; }

        internal SharingSaveFixture()
        {
            var endpoint = new Uri("https://privacy.invalid/");
            var options = new ScmOAuthOptions(Owner.Authority, endpoint, endpoint, endpoint,
                "fixture", "fixture", "fixture", "/fixture-callback");
            _client = new(endpoint, this);
            _writer = new(endpoint, this);
            _media = new(endpoint, this);
            var compatibility = new SharingMediaOwner();
            Host = new(new OAuthPkceClient(new ScmHttpClient(_oauth), new NoCredentialIo(), options, () => "fixture-device"),
                new ScmProfileCacheStore(), Owner.Environment, () => null,
                initialSession: new(Owner.Authority, Owner.Subject, "Fixture", "fixture", DateTimeOffset.UtcNow.AddMinutes(5), [],
                    GameIdentityHandle: "Fixture", GameIdentityVerified: true),
                initialGeneration: 1, communities: _client, hangarMedia: _media,
                compatibilityReader: new S2CompatibilityReader(compatibility, compatibility));
            Host.ConfigurePrivacyWriter(_writer);
        }

        internal async Task<JsonElement> ReadHangar() => JsonSerializer.SerializeToElement(
            await Host.ReadCommunityHangarSharingAsync(Owner, JsonSerializer.SerializeToElement(new { schemaVersion = 1 }), default));

        internal async Task<CommunityCommand> SaveHangar(JsonElement editor, string[] codes, bool includeImages = false,
            DateTimeOffset? joinedAt = null)
        {
            var options = editor.GetProperty("options").EnumerateArray().ToArray();
            var command = new Dictionary<string, object?>
            {
                ["schemaVersion"] = 1, ["editRef"] = editor.GetProperty("editRef").GetString(), ["includeImages"] = includeImages,
                ["inventoryMode"] = includeImages ? "local" : "saved",
                ["selectedRefs"] = options
                    .Where(row => codes.Contains(row.GetProperty("communityCode").GetString()))
                    .Select(row => row.GetProperty("targetRef").GetString()).ToArray()
            };
            if (joinedAt is not null)
            {
                command["membershipRef"] = options.Single(row => row.GetProperty("communityCode").GetString() == "A")
                    .GetProperty("targetRef").GetString();
                command["joinedAt"] = joinedAt;
            }
            return (CommunityCommand)await Host.SaveCommunityHangarSharingAsync(Owner, JsonSerializer.SerializeToElement(command), default);
        }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            static HttpResponseMessage Reply(object body) => new(System.Net.HttpStatusCode.OK)
                { Content = JsonContent.Create(body, options: LocalPrivacyStore.Json) };
            switch (request.RequestUri!.AbsolutePath)
            {
                case "/api/fleets/directory" when request.Method == HttpMethod.Get:
                    return Reply(new { schemaVersion = 1, membershipModelVersion = 2, view = "mine", query = "", next = (string?)null,
                        items = new[] { "A", "B", "C" }.Select(code => new { code, name = code, description = "", language = "",
                            activeTime = "", memberCount = 1, relationship = "member", joinMode = "direct", actions = Array.Empty<string>() }) });
                case "/api/privacy/community-scopes" when request.Method == HttpMethod.Get:
                    if (DirectoryUnavailable) return new(System.Net.HttpStatusCode.ServiceUnavailable);
                    return Reply(new CommunitySharingTargets(2, "A", new CommunitySharingTarget[]
                        { new("A", "A", JoinedAt), new("B", "B", JoinedAt), new("C", "C", CJoinedAt ?? JoinedAt) }
                        .Where(row => !BDeparted || row.Code != "B").ToArray()));
                case "/api/fleets/hangar-sharing":
                case "/api/fleets/hangar-sharing/publish":
                    if (request.Method == HttpMethod.Put)
                    {
                        var body = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
                        HangarPutAttempts++;
                        HangarAttemptedCodes.Add(body.GetProperty("selectedCodes").Deserialize<string[]>()!);
                        if (HangarConsentRace is not null && HangarPutAttempts == 1)
                        {
                            _selected = HangarConsentRace;
                            _version = new('b', 64);
                        }
                        if (HangarMembershipRace is not null && HangarMembershipRace != "pruned" && HangarPutAttempts == 1)
                            ChangeHangarMembership();
                        if (HangarMembershipRace == "conflict twice" && HangarPutAttempts == 2)
                            _version = new('c', 64);
                        if (body.GetProperty("version").GetString() != _version) return new(System.Net.HttpStatusCode.Conflict);
                        HangarWrites++;
                        _selected = body.GetProperty("selectedCodes").Deserialize<string[]>()!;
                        _version = Guid.NewGuid().ToString("N") + new string('a', 32);
                        if (body.TryGetProperty("ships", out var ships))
                            return Reply(new { schemaVersion = 1, publishedShips = ships.GetArrayLength(),
                                sharing = new { schemaVersion = 1, version = _version, usesExplicitTargets = true, selectedCodes = _selected } });
                    }
                    else Check(request.Method == HttpMethod.Get, "Unexpected hangar transport method.");
                    return Reply(new { schemaVersion = 1, version = _version, usesExplicitTargets = true, selectedCodes = _selected });
                case "/api/privacy/events" when request.Method == HttpMethod.Get && SavedEvents is not null:
                    EventReadEntered?.TrySetResult();
                    if (EventReadRelease is not null) await EventReadRelease.Task.WaitAsync(token);
                    return Reply(SavedEvents);
                case "/api/privacy/events" when request.Method == HttpMethod.Post:
                    EventWrites++;
                    var events = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
                    SavedEvents = new EventSharingRemoteSnapshot(1, events.GetProperty("expectedRevision").GetInt64() + 1,
                        events.GetProperty("operationId").GetString(),
                        DateTimeOffset.UtcNow, events.GetProperty("publicationEnabled").GetBoolean(),
                        events.GetProperty("settings").Deserialize<SharedEventPreferences>(LocalPrivacyStore.Json));
                    return Reply(SavedEvents);
                case "/api/friends/sharing" when request.Method == HttpMethod.Get:
                    return Reply(_friendSettings);
                case "/api/friends/sharing" when request.Method == HttpMethod.Post:
                    FriendWrites++;
                    var friends = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
                    _friendSettings = new(1, friends.GetProperty("expectedRevision").GetInt64() + 1,
                        friends.GetProperty("operationId").GetString(), DateTimeOffset.UtcNow,
                        (StarBridge.Core.Friends.FriendSharedFields)friends.GetProperty("fields").GetInt32());
                    return Reply(_friendSettings);
                case "/api/privacy/events/feed" or "/api/friends/live" when request.Method == HttpMethod.Post:
                    return LiveReply(request.RequestUri.AbsolutePath);
                case "/api/profile/me/hangar-snapshot":
                    OfficialBaselineRead = true;
                    return _missingOfficialDefault ? Reply(new { schemaVersion = 1, state = "unavailable" }) :
                        new(System.Net.HttpStatusCode.NotFound);
                case "/api/official-fleets/hangar-sharing":
                case "/api/official-fleets/hangar-sharing/intents":
                case "/api/official-fleets/hangar-sharing/reduce":
                case "/api/official-fleets/hangar-sharing/images":
                case "/api/official-fleets/hangar-sharing/publish":
                    return await OfficialHangarReply(request, token);
                case "/api/ship-media" when request.Method == HttpMethod.Post:
                    MediaWrites++;
                    var image = (await request.Content!.ReadFromJsonAsync<ShipMediaUploadRequestContract>(token))!;
                    return Reply(new ShipMediaUploadResponseContract(new(Guid.NewGuid().ToString("N"), image.ShipInstanceId,
                        image.ShipCode, image.ShipDisplayName, SharingMediaOwner.Id, "Pilot", "image/png", 1, 1, 1, DateTimeOffset.UtcNow),
                        "uploaded"));
                case "/api/ship-media/mine" when request.Method == HttpMethod.Get:
                    return Reply(new ShipMediaCatalogContract(
                        [new(ExistingMediaId, "fixture", "Arrow", "Arrow", SharingMediaOwner.Id, "Pilot", "image/png", 1, 1, 1, DateTimeOffset.UtcNow)],
                        DateTimeOffset.UtcNow));
                case var path when path.StartsWith("/api/ship-media/", StringComparison.Ordinal) && request.Method == HttpMethod.Delete:
                    MediaDeletes++;
                    return new(System.Net.HttpStatusCode.NoContent);
                default: throw new InvalidOperationException("Unexpected synthetic sharing transport route.");
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && Interlocked.Exchange(ref _disposed, 1) == 0)
            {
                Host.Dispose();
                _writer.Dispose();
                _client.Dispose();
                _media.Dispose();
                _oauth.Dispose();
            }
            base.Dispose(disposing);
        }
        private int _disposed;
    }

    private sealed class SharingMediaOwner : IAccountCompatibilityCoordinator, ILegacyRelayAccountPort
    {
        internal const string Id = "fixture-media-owner";
        public Task<AccountBridgeCompatibilityProjection> ReadAsync(ScmOAuthSession session, CancellationToken token) =>
            Task.FromResult(new AccountBridgeCompatibilityProjection("linked", "ready", false, true, [], Id));
        public Task<LegacyRelayAccessState> EstablishAsync(ScmOAuthSession session, string expectedLegacyAccountId, CancellationToken token) =>
            Task.FromResult(LegacyRelayAccessState.Ready);
        public Task<AccountBridgeCompatibilityProjection> LinkExistingAsync(ScmOAuthSession session,
            LegacyIdentityLinkPasswordCredential? value, CancellationToken token) => throw new NotSupportedException();
        public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(ScmOAuthSession session,
            CancellationToken token) => throw new NotSupportedException();
        public Task<LegacyRelayProfileReadResult> ReadOwnProfileAsync(ScmOAuthSession session,
            string expectedLegacyAccountId, CancellationToken token) => throw new NotSupportedException();
        public void Reset() { }
    }

    internal static async Task InvisibleExplicitSavePublishesSavedChoiceOnResume()
    {
        using var fixture = new PublicationFixture();
        await fixture.ApplyAsync();
        await fixture.ChangeVisibilityAsync(PlayerPresenceVisibilityMode.Invisible);
        Check(fixture.Dispatcher.Dispatch(fixture.SaveRequest()).Response.Error is null,
            "An explicit organization save must succeed while invisible.");
        var saved = fixture.Store.Read(Owner);
        Check(saved.Settings?.Communities?.Single().Code == "FIXTURE" && fixture.Store.IsPublicationPaused(Owner),
            "The choice must be durable and the pause must be retained.");
        await fixture.Publisher.ApplyAsync(Owner, 1, saved.Revision, default, preservePause: true);
        Check(fixture.Positives.Count == 1, "Saving an audience must not resume publication.");
        await fixture.ChangeVisibilityAsync(PlayerPresenceVisibilityMode.Online);
        Check(fixture.Positives.Count == 2 &&
            fixture.Positives[^1].GetProperty("communities")[0].GetProperty("code").GetString() == "FIXTURE",
            "Returning online must publish the newly saved choice.");
    }

    internal static async Task ResumingRequiresFreshPublicationReceipt()
    {
        foreach (var resumeByVisibility in new[] { true, false })
        {
            using var fixture = new PublicationFixture();
            await fixture.ApplyAsync();
            var saved = fixture.Store.Read(Owner);
            var oldGuard = fixture.PublicationGuard;
            var queued = fixture.SaveRequest(oldGuard);
            await fixture.Store.SetPublicationPausedAsync(Owner, saved.Revision, true, () => true);
            Check(fixture.Dispatcher.Dispatch(queued).Response.Error?.Code == "privacy_local.publication_changed",
                "A D93 default cannot save while publication is paused.");
            await fixture.Publisher.TickAsync();
            Check(fixture.Positives.Count == 1, "A durable pause must block positive publication.");

            if (resumeByVisibility) await fixture.ChangeVisibilityAsync(PlayerPresenceVisibilityMode.Online);
            else await fixture.ApplyAsync();
            var currentGuard = fixture.PublicationGuard;
            Check(currentGuard.Revision == oldGuard.Revision && currentGuard.Receipt > oldGuard.Receipt &&
                fixture.Positives.Count == 2,
                "Resume must acknowledge a fresh publication receipt.");
            var resumed = fixture.Store.Read(Owner);
            Check(resumed.Revision == saved.Revision && resumed.SavedAt == saved.SavedAt && resumed.OperationId == saved.OperationId,
                "Resume must preserve the editor snapshot identity.");
            Check(fixture.Publisher.StatusFor(Owner, 1) is { } status &&
                status.AppliedRevision == resumed.Revision && status.GuardReceipt == currentGuard.Receipt,
                "The bridge status must expose the same receipt that the guarded save accepts.");
            var before = File.ReadAllBytes(fixture.PolicyPath);
            Check(fixture.Dispatcher.Dispatch(queued).Response.Error?.Code == "privacy_local.publication_changed",
                "The queued request must not reuse a pre-pause receipt.");
            Check(fixture.Dispatcher.Dispatch(fixture.SaveRequest((currentGuard.Revision, oldGuard.Receipt))).Response.Error?.Code ==
                "privacy_local.publication_changed",
                "Refreshing the local revision alone must not make the old receipt valid.");
            Check(before.SequenceEqual(File.ReadAllBytes(fixture.PolicyPath)), "The old receipt must not change the file.");
            Check(fixture.Dispatcher.Dispatch(fixture.SaveRequest(currentGuard)).Response.Error is null,
                "A D93 default with fresh authority and local revision should save.");
        }
    }

    private sealed class PublicationFixture : IDisposable
    {
        private readonly string _root = Directory.CreateTempSubdirectory("local-privacy-publisher-").FullName;
        private PlayerPresenceVisibilityMode _mode = PlayerPresenceVisibilityMode.Online;
        internal volatile int RealtimeStatus = 1;
        internal LocalPrivacyStore Store { get; }
        internal LocalPrivacyDispatcher Dispatcher { get; }
        internal PrivacyPublicationPair Publisher { get; }
        internal List<System.Text.Json.JsonElement> Positives { get; } = [];
        internal string Root => _root;
        internal string PolicyDirectory => Path.Combine(_root, "privacy-local-v1");
        internal string PolicyPath => Directory.GetFiles(PolicyDirectory, "*.json").Single();
        internal (long Revision, long Receipt) PublicationGuard => Publisher.ReadStatusForLocalSave(Owner, 1) is
            { State: "applied", AppliedRevision: { } revision, GuardReceipt: { } receipt }
            ? (revision, receipt) : throw new InvalidOperationException("Fixture has no applied publication receipt.");

        internal PublicationFixture(Func<PublicationVisibilitySnapshot>? visibilitySnapshot = null)
        {
            Store = new(_root);
            Store.Save(Owner, 0, Guid.NewGuid().ToString("N"), new(true, new(0, false, false, []),
                new(PlayerSharedStateFields.Presence, true), []), () => true);
            var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
            Publisher = new(Store, () => input, (_, payload, _) =>
            {
                if (payload.GetProperty("online").GetBoolean()) Positives.Add(payload);
                return Task.CompletedTask;
            }, startTimer: false, visibility: () => RealtimeStatus == 3 ? PlayerPresenceVisibilityMode.Invisible : _mode,
                visibilitySnapshot: visibilitySnapshot);
            Dispatcher = new(Store, () => (Owner, 1), Publisher.ReadStatusForLocalSave);
        }

        internal Task ApplyAsync() => Publisher.ApplyAsync(Owner, 1, Store.Read(Owner).Revision, default);

        internal Task<bool> ChangeVisibilityAsync(PlayerPresenceVisibilityMode mode) =>
            Publisher.ChangeVisibilityAsync(Owner, 1, _ => { _mode = mode; return Task.CompletedTask; }, default);

        internal BridgeEnvelope SaveRequest((long Revision, long Receipt)? expectedPublication = null)
        {
            var saved = Store.Read(Owner);
            var body = new Dictionary<string, object>
            {
                ["schemaVersion"] = 1,
                ["expectedRevision"] = saved.Revision,
                ["operationId"] = Guid.NewGuid().ToString("N"),
                ["settings"] = saved.Settings! with { Communities =
                    [new("FIXTURE", DateTimeOffset.UnixEpoch.AddDays(1), PlayerSharedStateFields.Presence, false, true, [])] }
            };
            if (expectedPublication is { } guard)
                body["expectedPublication"] = new { applied = true, revision = guard.Revision, receipt = guard.Receipt };
            return BridgeEnvelope.Request("privacy.localSave", Guid.NewGuid().ToString("N"), 1, body, Owner);
        }

        public void Dispose()
        {
            Publisher.Dispose();
            Directory.Delete(_root, recursive: true);
        }
    }

    private static Task VerifySave(Func<string, PrivacyPublicationStatus?> readPublication, bool includeGuard, bool shouldSave)
    {
        var root = Path.Combine(Path.GetTempPath(), "local-privacy-publication-guard-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new LocalPrivacyStore(root);
            var original = new LocalPrivacySettings(true, new(PlayerSharedStateFields.None, false, false, []),
                new(PlayerSharedStateFields.None, false));
            var before = store.Save(Owner, 0, Guid.NewGuid().ToString("N"), original, () => true);
            var directory = Path.Combine(root, "privacy-local-v1");
            var path = Directory.GetFiles(directory, "*.json").Single();
            var beforeBytes = File.ReadAllBytes(path);
            var operation = Guid.NewGuid().ToString("N");
            var edited = original with { Room = new(PlayerSharedStateFields.Presence, true) };
            var body = new Dictionary<string, object>
            {
                ["schemaVersion"] = 1,
                ["expectedRevision"] = before.Revision,
                ["operationId"] = operation,
                ["settings"] = edited
            };
            if (includeGuard) body["expectedPublication"] = new { applied = true, revision = 1L, receipt = Receipt };
            var dispatcher = new LocalPrivacyDispatcher(store, () => (Owner, 1), (_, _) => readPublication(directory));
            var request = BridgeEnvelope.Request("privacy.localSave", Guid.NewGuid().ToString("N"), 1, body, Owner);
            var response = dispatcher.Dispatch(request).Response;
            var saved = new LocalPrivacyStore(root).Read(Owner);
            if (shouldSave)
            {
                Check(response.Error is null, "Local save failed: " + response.Error?.Code);
                Check(saved.Revision == before.Revision + 1 && saved.OperationId == operation && saved.Settings?.Room == edited.Room,
                    "The new settings were not persisted.");
            }
            else
            {
                Check(response.Error?.Code == "privacy_local.publication_changed", "Expected publication_changed.");
                Check(saved.Revision == before.Revision && beforeBytes.SequenceEqual(File.ReadAllBytes(path)),
                    "A rejected local save changed the committed file.");
            }
            return Task.CompletedTask;
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, recursive: true);
        }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
