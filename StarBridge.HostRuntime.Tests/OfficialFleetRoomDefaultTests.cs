using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

internal static class OfficialFleetRoomDefaultTests
{
    private static readonly BridgeAccountContext Owner = new("test", "https://privacy.invalid", "room-default-fixture");

    internal static async Task FirstConsentCreatesRoomDefaults()
    {
        foreach (var existing in new[] { false, true })
        foreach (var background in new[] { false, true })
        {
            var root = Path.Combine(Path.GetTempPath(), "first-consent-room-" + Guid.NewGuid().ToString("N"));
            try
            {
                var store = new LocalPrivacyStore(root);
                var room = existing ? new RoomPrivacySettings(PlayerSharedStateFields.None, false)
                    : RoomPrivacySettings.FirstUseDefaults;
                var initial = new LocalPrivacySettings(true, new(PlayerSharedStateFields.None, false, false, []), room, []);
                if (existing) store.Save(Owner, 0, Guid.NewGuid().ToString("N"), initial, () => true);
                else
                {
                    Check(store.Read(Owner).Revision == 0 && store.NeedsFirstChoice(Owner), "no file before first choice");
                    // The first-choice dialog submits fleet=0, room=15/all members.
                    var dispatcher = new LocalPrivacyDispatcher(store, () => (Owner, 1L));
                    var response = dispatcher.Dispatch(BridgeEnvelope.Request("privacy.localSave",
                        Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, expectedRevision = 0,
                            operationId = Guid.NewGuid().ToString("N"), settings = initial }, Owner)).Response;
                    Check(response.Status == "ok", "explicit first choice creates the file");
                }
                var before = store.Read(Owner);
                var input = new PrivacyPublicationInput(Owner, 1, "", false, "LIVE", GameLogSessionSnapshot.Empty);
                using var publisher = new PrivacyPublication(store, () => input,
                    (_, _, _) => Task.CompletedTask, startTimer: false, visibility: () => PlayerPresenceVisibilityMode.Online);
                await publisher.ApplyAsync(Owner, 1, before.Revision, default);
                Check(store.HasPublicationConsent(Owner) &&
                    System.Text.Json.JsonSerializer.Serialize(store.Read(Owner), LocalPrivacyStore.Json) ==
                    System.Text.Json.JsonSerializer.Serialize(before, LocalPrivacyStore.Json),
                    "consent preserves the entire existing snapshot, including Room=0");
                if (background)
                {
                    var target = new OfficialFleetRealtimeTarget("synthetic", 7, "TEST", "scm-observed-membership-row-v1:1");
                    var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L),
                        (_, _, _) => Task.FromResult(new OfficialRealtimeContextWire(4, "officialFleet:7", target, null, "initial", true)),
                        () => true, canDefault: (_, _) => store.HasPublicationConsent(Owner));
                    await bridge.InitializeDefaultAsync((_, _) => "officialFleet:7", default);
                }
                else await SaveFirstOfficialDefault(store);
                var saved = new LocalPrivacyStore(root).Read(Owner);
                Check(saved.Settings?.OfficialFleet?.Fields == CommunityRealtimeScope.SupportedFields,
                    "page and background both save the four fleet defaults");
                Check(saved.Settings?.Room == room && (existing || (int)room.Fields == 15 && room.AllMembersCanView),
                    "first consent opens four room defaults; an existing Room=0 stays unchanged");
            }
            finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
        }
    }

    internal static async Task FreshDefaults()
    {
        var store = CreateStore();
        await SaveFirstOfficialDefault(store);

        var saved = store.Read(Owner);
        Check(saved.Settings?.Room is { Fields: PlayerSharedStateFields.None, AllMembersCanView: false },
            "an unasked first main fleet save must leave room sharing off");
        Check(!store.HasPublicationConsent(Owner), "saving the defaults alone must leave consent unasked");
    }

    internal static async Task PreservesManualSettings()
    {
        foreach (var room in new RoomPrivacySettings[]
        {
            new(PlayerSharedStateFields.None, false),
            new(PlayerSharedStateFields.None, true),
            new(PlayerSharedStateFields.Presence, true),
            new(PlayerSharedStateAudiencePolicy.PartyRoomLiveStateFields, false)
        })
        {
            var store = CreateStore();
            store.Save(Owner, 0, Guid.NewGuid().ToString("N"),
                new(true, new(PlayerSharedStateFields.None, false, false, []), room, []), () => true);
            await SaveFirstOfficialDefault(store);

            var saved = store.Read(Owner);
            Check(saved.Settings?.Room == room, "the first main fleet save must preserve the saved room fields and audience");
            var input = new PrivacyPublicationInput(Owner, 1, "", false, "LIVE",
                new(new("connected", "US", "synthetic"), new("confirmed", "Test"), new("confirmed", "Test", "Test")),
                AppPresenceConfirmed: true);
            using var publisher = new PrivacyPublication(store, () => input,
                (_, _, _) => throw new InvalidOperationException("Unconsented publication"),
                startTimer: false, visibility: () => PlayerPresenceVisibilityMode.Online);
            var status = await publisher.ApplyAsync(Owner, 1, saved.Revision, default, firstOfficialDefault: true);
            Check(status.ErrorCode == "privacy_publication.consent_required" &&
                store.ReadPublicationMetadata(Owner).ConsentVersion is null && store.Read(Owner).Settings?.Room == room,
                "manually restricted room settings must stay intact and require explicit consent");
        }
    }

    private static LocalPrivacyStore CreateStore() =>
        new(Path.Combine(Path.GetTempPath(), "official-room-default-" + Guid.NewGuid().ToString("N")));

    private static async Task SaveFirstOfficialDefault(LocalPrivacyStore store)
    {
        var target = new OfficialFleetRealtimeTarget("synthetic", 7, "TEST", "scm-observed-membership-row-v1:1");
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L),
            (_, _, _) => Task.FromResult(new OfficialRealtimeContextWire(4, "officialFleet:7", target, null, "initial", true)),
            () => true);
        var read = (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetRead",
            Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, Owner), default)).Response;
        Check(read.Status == "ok" && read.Payload.GetProperty("choiceRequired").GetBoolean(),
            "the main fleet page must receive a first-choice draft");
        var save = (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetSave",
            Guid.NewGuid().ToString("N"), 1, new
            {
                schemaVersion = 1,
                contextRef = read.Payload.GetProperty("contextRef").GetString(),
                expectedRevision = read.Payload.GetProperty("revision").GetInt64(),
                operationId = Guid.NewGuid().ToString("N"),
                fields = read.Payload.GetProperty("fields").GetInt32()
            }, Owner), default)).Response;
        Check(save.Status == "ok", "the main fleet page must be able to save the first choice");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
