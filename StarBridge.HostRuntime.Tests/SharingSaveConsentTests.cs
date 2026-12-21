using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.Core.Friends;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Settings;

internal static partial class LocalPrivacyPublicationGuardTests
{
    private const string ConsentRequired = "privacy_publication.consent_required";
    private const string SharingPaused = "privacy_local.sharing_paused";
    private const string Invisible = "privacy_local.invisible";

    internal static Task OfficialMixedSelectionConsent() => WithBlockedSharing(
        (fixture, _, reason) => VerifyOfficialSplit(fixture, false, reason));

    internal static Task OfficialMixedImagesConsent() => WithBlockedSharing(
        (fixture, _, reason) => VerifyOfficialSplit(fixture, true, reason));

    internal static Task OfficialMixedSelectionAllowed() => WithBlockedSharing(
        (fixture, _, _) => VerifyOfficialSplit(fixture, false, null), "refreshRequired");

    internal static Task OfficialMixedPauseBeforeSend() => VerifyOfficialPauseBeforeSend(false);
    internal static Task OfficialMixedImagesPauseBeforeSend() => VerifyOfficialPauseBeforeSend(true);

    private static async Task VerifyOfficialPauseBeforeSend(bool images)
    {
        using var fixture = new SharingSaveFixture { MixedOfficialSelection = true };
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        var editor = await fixture.ReadOfficialHangar();
        var observed = false;
        var narrowedBeforePreparation = false;
        fixture.Host.ConfigureHangarSharingSource(_ =>
        {
            if (!observed)
            {
                observed = true;
                narrowedBeforePreparation = fixture.OfficialRetained.SequenceEqual(new[] { "B" });
                policy.Store.SetPublicationPausedAsync(Owner, policy.Store.Read(Owner).Revision, true, () => true)
                    .GetAwaiter().GetResult();
            }
            return new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture", new[] { "A", "B", "C" }.Select(id =>
                new LocalHangarShip(id, "fixture", id, "Anvil", null, DateTimeOffset.UtcNow)).ToArray());
        });
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var options = editor.GetProperty("page").GetProperty("options").EnumerateArray();
        var command = JsonSerializer.SerializeToElement(new
        {
            schemaVersion = 1, sourceRef = "officialFleet:7", editRef = editor.GetProperty("editRef").GetString(),
            strategy = "organizationPool", includeImages = images,
            selectedRefs = options.Where(row => row.GetProperty("name").GetString() == "B" ||
                !images && row.GetProperty("name").GetString() == "C")
                .Select(row => row.GetProperty("shipRef").GetString()).ToArray()
        });
        var result = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner, command, default);
        Check(observed && narrowedBeforePreparation && result is { Status: "rejected", Error: SharingPaused } &&
            fixture.OfficialRoutes.SequenceEqual(new[] { "/api/official-fleets/hangar-sharing/reduce" }) &&
            fixture.OfficialRetained.SequenceEqual(new[] { "B" }) && fixture.OfficialPublished.Length == 0,
            $"images={images}: narrowedBeforePreparation={narrowedBeforePreparation}; pause must retain confirmed [B] without C/upload; result={result}.");
        Console.WriteLine($"PASS OfficialFleet mixed images={images}: A removed, retained=[B], C/upload=0, {SharingPaused}");
    }

    private static async Task VerifyOfficialSplit(SharingSaveFixture fixture, bool images, string? reason)
    {
        fixture.MixedOfficialSelection = true;
        var editor = await fixture.ReadOfficialHangar();
        var options = editor.GetProperty("page").GetProperty("options").EnumerateArray().ToArray();
        var command = JsonSerializer.SerializeToElement(new
        {
            schemaVersion = 1, sourceRef = editor.GetProperty("sourceRef").GetString(),
            editRef = editor.GetProperty("editRef").GetString(), strategy = "organizationPool", includeImages = images,
            selectedRefs = options.Where(row => row.GetProperty("name").GetString() == "B" ||
                !images && row.GetProperty("name").GetString() == "C")
                .Select(row => row.GetProperty("shipRef").GetString()).ToArray()
        });
        var result = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner, command, default);
        if (reason is null)
        {
            Check(fixture.OfficialRoutes.SequenceEqual(new[] { "/api/official-fleets/hangar-sharing/reduce", "/api/official-fleets/hangar-sharing/publish" }) &&
                fixture.OfficialPublished.SequenceEqual(new[] { "B", "C" }),
                "Allowed mixed save must confirm [B] then publish [B,C] using the fresh version.");
            Check(result.Status == "accepted", $"Expected accepted mixed publication, got {result}.");
            Console.WriteLine("PASS official mixed publish=[B,C] publish=1 reduce=1 accepted");
            return;
        }
        Check(fixture.OfficialRoutes.SequenceEqual(new[] { "/api/official-fleets/hangar-sharing/reduce" }) &&
            fixture.OfficialRetained.SequenceEqual(new[] { "B" }),
            "Blocked mixed official save must confirm /reduce [B], with zero publish or image uploads.");
        Check(result.Status == "rejected" && result.Error == reason,
            $"Expected confirmed removal followed by {reason}, got {result}.");
        Console.WriteLine($"PASS official split images={images} reduce=[B] publish=0 upload=0 rejected={reason}");
    }

    internal static Task AutoHangarSaveConsent() => WithBlockedSharing(async (fixture, policy, _) =>
    {
        var store = new LocalHangarStore(policy.Root);
        fixture.Host.ConfigureHangarSharingSource(store.Read);
        var saved = store.Save(Owner, 0, Guid.NewGuid().ToString("N"), [], partial: false, confirmEmpty: true);
        var retryDelays = 0;
        using var sync = new HangarAutoSync(fixture.Host.UpdateSharedHangarAfterSaveAsync, _ => { },
            (_, _) => { retryDelays++; throw new InvalidOperationException("A blocked save must never retry."); },
            fixture.Host.CaptureHangarAutoPublication);
        var blocked = sync.Queue(Owner, 1, saved.Revision);
        Check(blocked.IsCompletedSuccessfully, "A blocked save must not queue background work.");
        Check(fixture.HangarWrites == 0 && retryDelays == 0 && store.Read(Owner).Revision == saved.Revision,
            $"A blocked local save must persist without publishing or retrying; writes={fixture.HangarWrites}.");
        GetRealtimeStatusCallback(fixture.Host)(0, 1);
        await policy.ApplyAsync();
        Check(policy.Publisher.IsPositivePublicationAllowed(Owner, 1), "The explicit resume must actually restore consent.");
        await sync.Queue(Owner, 1, saved.Revision);
        Check(fixture.HangarWrites == 0, "Resuming consent cannot send the previously blocked inventory.");
        var next = store.Save(Owner, saved.Revision, Guid.NewGuid().ToString("N"), [], partial: false, confirmEmpty: true);
        await sync.Queue(Owner, 1, next.Revision);
        Check(fixture.HangarWrites == 1, "A fresh save may publish once consent is restored.");
    });

    internal static Task OfficialImageSaveConsent() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        var editor = await fixture.ReadOfficialHangar();
        var command = fixture.OfficialCommand(editor, "organizationPool", includeImages: true);
        var result = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner, command, default);
        Check(result.Status == "rejected" && result.Error == reason && fixture.OfficialWrites == 0,
            $"Expected {reason} and no official image writes, got {result}; writes={fixture.OfficialWrites}.");
        editor = await fixture.ReadOfficialHangar();
        var reduced = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner,
            JsonSerializer.SerializeToElement(new
            {
                schemaVersion = 1, sourceRef = editor.GetProperty("sourceRef").GetString(),
                editRef = editor.GetProperty("editRef").GetString(), kind = "clearImages"
            }), default);
        Check(reduced.Status == "accepted" && fixture.OfficialWrites == 1, "Clearing official images must send.");
    });

    internal static Task OfficialHangarSaveConsent() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        var editor = await fixture.ReadOfficialHangar();
        var result = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner,
            fixture.OfficialCommand(editor, "operationOnly"), default);
        Check(result.Status == "rejected" && result.Error == reason && fixture.OfficialWrites == 0,
            $"Expected {reason} and no official hangar writes, got {result}; writes={fixture.OfficialWrites}.");
        editor = await fixture.ReadOfficialHangar();
        var reduced = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner,
            fixture.OfficialCommand(editor, "notShared"), default);
        Check(reduced.Status == "accepted" && fixture.OfficialWrites == 1, "Closing official sharing must send.");
    });

    internal static Task NativeMediaUploadConsent() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        await ExpectSharingBlock(reason, () => fixture.Host.UploadOwnHangarMediaAsync(Owner,
            new("fixture", "Arrow", "Arrow", "AA==", Guid.NewGuid().ToString("N")), default));
        Check(fixture.MediaWrites == 0, "A blocked native image must never upload.");
        Check(await fixture.Host.DeleteOwnHangarMediaAsync(Owner, SharingSaveFixture.ExistingMediaId, default) &&
            fixture.MediaDeletes == 1, "Deleting existing media must send.");
    });

    internal static Task EventSettingsSaveConsent() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        var settings = new SharedEventPreferences(SharedEventChoice.Unconfirmed,
            [new("A", fixture.JoinedAt, new(true, SharedActivityEventTypes.Presence))]);
        await ExpectSharingBlock(reason, () => fixture.Host.SaveEventsAsync(Owner, 1, 0,
            Guid.NewGuid().ToString("N"), true, settings, default));
        Check(fixture.EventWrites == 0, "A blocked event choice must never send.");
        fixture.SavedEvents = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, true,
            settings with { Room = new(true, SharedActivityEventTypes.All) });
        var narrower = await fixture.Host.SaveEventsAsync(Owner, 1, 1, Guid.NewGuid().ToString("N"), true, settings, default);
        Check(narrower.Revision == 2 && fixture.EventWrites == 1, "An event reduction may retain an existing choice.");
        var refusal = await fixture.Host.SaveEventsAsync(Owner, 1, 2, Guid.NewGuid().ToString("N"), false,
            SharedEventPreferences.Unconfirmed, default);
        Check(!refusal.PublicationEnabled && fixture.EventWrites == 2, "An event refusal must send.");
    });

    internal static Task FriendSettingsSaveConsent() => WithBlockedSharing(async (fixture, _, reason) =>
    {
        await ExpectSharingBlock(reason, () => fixture.Host.SaveFriendSharingAsync(Owner, 1, 1,
            Guid.NewGuid().ToString("N"), FriendSharedFields.All, default));
        Check(fixture.FriendWrites == 0, "A blocked friend expansion must never send.");
        var reduced = await fixture.Host.SaveFriendSharingAsync(Owner, 1, 1, Guid.NewGuid().ToString("N"),
            FriendSharedFields.Presence, default);
        Check(reduced.Fields == FriendSharedFields.Presence && fixture.FriendWrites == 1,
            "Removing a friend field must send even when another field remains enabled.");
    });

    private static async Task ExpectSharingBlock(string reason, Func<Task> save)
    {
        try { await save(); }
        catch (AccountBridgeHostException error)
        {
            Check(error.Code == reason, $"Expected {reason}, got {error.Code}.");
            return;
        }
        throw new InvalidOperationException($"Expected {reason}, but the operation succeeded.");
    }

    private static async Task WithBlockedSharing(Func<SharingSaveFixture, PublicationFixture, string, Task> test,
        string? onlyReason = null)
    {
        foreach (var (withdraw, pause, invisible, reason) in new[]
        {
            (true, false, false, ConsentRequired), (false, true, false, SharingPaused),
            (false, false, true, Invisible), (false, true, true, SharingPaused),
            (true, true, true, ConsentRequired), (false, false, false, "refreshRequired")
        })
        {
            if (reason == "refreshRequired" && onlyReason != reason) continue;
            if (onlyReason is not null && reason != onlyReason) continue;
            using var fixture = new SharingSaveFixture();
            var host = fixture.Host;
            PresenceVisibilityBridge? visibility = null;
            using var policy = new PublicationFixture(
                () => visibility!.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false));
            using var bridge = host.ConfigurePublicationVisibility(read => new(new(policy.Root),
                () => (host.GameplayTimeContext, host.Generation), policy.Publisher.ChangeVisibilityAsync,
                host.SetPresenceVisibilityAuthorityAsync, () => host.PresenceRequiresSessionConfirmation, read,
                policy.Publisher.ObserveVisibility), policy.Publisher.RecordRealtimeInvisible);
            visibility = bridge;
            host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
                policy.Publisher.IsPublicationSuspended, policy.Store);
            var status = GetRealtimeStatusCallback(host);
            status(0, 1);
            bridge.ConfirmObservedModeForExplicitSharing(Owner, 1);
            await policy.ApplyAsync();
            if (pause)
                await policy.Store.SetPublicationPausedAsync(Owner, policy.Store.Read(Owner).Revision, true, () => true);
            if (withdraw)
                Check(await policy.Publisher.StopAsync(default, explicitRequest: true), "Fixture consent withdrawal failed.");
            if (invisible)
            {
                status(0, 3);
                Check(bridge.ReadPublicationSnapshot(wakePublication: false, captureForPublication: false).Observation == 3,
                    "The realtime writer must record status 3.");
            }
            await test(fixture, policy, reason);
            if (onlyReason is not null) return;
        }
    }

    private sealed partial class SharingSaveFixture
    {
        internal static readonly string ExistingMediaId = Guid.NewGuid().ToString("N");
        internal int MediaDeletes { get; private set; }
        internal bool MixedOfficialSelection { get; set; }
        internal List<string> OfficialRoutes { get; } = [];
        internal string[] OfficialRetained { get; private set; } = [];
        internal string[] OfficialPublished { get; private set; } = [];
        private bool _officialReduced;

        internal async Task<JsonElement> ReadOfficialHangar()
        {
            var snapshot = new LocalHangarSnapshot(1, DateTimeOffset.UtcNow, "fixture",
                [new("fixture", "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow)]);
            if (MixedOfficialSelection)
                snapshot = snapshot with { Ships = new[] { "A", "B", "C" }.Select(id =>
                    new LocalHangarShip(id, "fixture", id, "Anvil", null, DateTimeOffset.UtcNow)).ToArray() };
            Host.ConfigureHangarSharingSource(_ => snapshot);
            Host.ConfigureHangarSharingImages((_, _, _) => "data:image/png;base64,AA==");
            return JsonSerializer.SerializeToElement(await Host.ReadOfficialFleetHangarSharingAsync(Owner,
                JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = "officialFleet:7" }), default));
        }

        internal JsonElement OfficialCommand(JsonElement editor, string strategy, bool includeImages = false) =>
            JsonSerializer.SerializeToElement(new
            {
                schemaVersion = 1, sourceRef = editor.GetProperty("sourceRef").GetString(),
                editRef = editor.GetProperty("editRef").GetString(), strategy, includeImages,
                selectedRefs = includeImages
                    ? new[] { editor.GetProperty("page").GetProperty("options")[0].GetProperty("shipRef").GetString() }
                    : []
            });

        private async Task<HttpResponseMessage> OfficialHangarReply(HttpRequestMessage request, CancellationToken token)
        {
            static HttpResponseMessage Reply(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
            var path = request.RequestUri!.AbsolutePath;
            var target = new { authorityNamespace = "https://privacy.invalid", organizationId = 7, sid = "ASTER",
                membershipEpoch = "scm-observed-membership-row-v1:30" };
            var revision = new string(_officialReduced ? 'c' : 'b', 32);
            var version = new string(_officialReduced ? 'e' : 'a', 64);
            var features = new { protocolVersion = 1, read = true, upload = true, report = OfficialImageReport, reduce = true };
            var imageConsent = new { count = 0, grantRefs = Array.Empty<string>() };
            var selection = _officialReduced ? OfficialRetained : MixedOfficialSelection ? new[] { "A", "B" } : Array.Empty<string>();
            var strategy = MixedOfficialSelection ? "organizationPool" : "notShared";
            if (_missingOfficialDefault && request.Method == HttpMethod.Get)
                return path.EndsWith("/intents", StringComparison.Ordinal)
                    ? Reply(new { schemaVersion = 1, intents = new { state = "available", totalCount = 0, offset = 0,
                        limit = 20, hasMore = false, items = Array.Empty<object>() } })
                    : Reply(new { schemaVersion = 1, target,
                        sharing = new { state = "selectionRequired", version, instanceRefs = Array.Empty<string>() } });
            if (request.Method == HttpMethod.Get)
                return path.EndsWith("/intents", StringComparison.Ordinal)
                    ? Reply(new { schemaVersion = 2, imageFeatures = features, intents = new { state = "available",
                        totalCount = 1, offset = 0, limit = 20, hasMore = false, items = new[]
                        {
                            new { target, revision, strategy, selectedCount = selection.Length, instanceRefs = Array.Empty<string>(), imageCount = 0 }
                        } } })
                    : Reply(new { schemaVersion = 2, imageFeatures = features, imageConsent, target, intentRevision = revision,
                        sharing = new { state = "available", version, strategy, instanceRefs = selection } });
            OfficialWrites++;
            OfficialRoutes.Add(path);
            var command = await request.Content!.ReadFromJsonAsync<JsonElement>(token);
            if (command.TryGetProperty("kind", out _))
                return Reply(new { schemaVersion = 2, status = "unchanged",
                    intent = new { target, revision, strategy = "notShared", imageCount = 0 }, imageConsent });
            if (path.EndsWith("/reduce", StringComparison.Ordinal))
            {
                OfficialRetained = command.GetProperty("instanceRefs").Deserialize<string[]>()!;
                _officialReduced = true;
                return Reply(new { schemaVersion = 1, intent = new { target, revision = new string('c', 32),
                    strategy = command.GetProperty("strategy").GetString(), instanceRefs = OfficialRetained } });
            }
            if (path.EndsWith("/publish", StringComparison.Ordinal))
            {
                Check(command.GetProperty("version").GetString() == version,
                    "Publication must use the version read after reduction.");
                OfficialPublished = command.GetProperty("instanceRefs").Deserialize<string[]>()!;
                return Reply(new { schemaVersion = 1, intentRevision = new string('f', 32),
                    sharing = new { state = "available", version = new string('d', 64),
                        strategy = command.GetProperty("strategy").GetString(), instanceRefs = OfficialPublished } });
            }
            return new(HttpStatusCode.Conflict);
        }
    }
}
