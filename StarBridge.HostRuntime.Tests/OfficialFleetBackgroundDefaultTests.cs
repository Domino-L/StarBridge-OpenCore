using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

internal static class OfficialFleetBackgroundDefaultTests
{
    private static readonly BridgeAccountContext Owner = new("test", "https://official.invalid", "synthetic");
    private static readonly OfficialFleetRealtimeTarget Target =
        new("synthetic", 7, "TEST", "scm-observed-membership-row-v1:1");
    private const string Source = "officialFleet:7";

    internal static async Task WaitsForFirstChoiceThenSavesWithoutPage()
    {
        var store = CreateStore();
        var reads = 0;
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L), (_, _, _) =>
        {
            reads++;
            return Task.FromResult(Context());
        }, () => true, canDefault: (owner, _) => store.HasPublicationConsent(owner));

        await bridge.InitializeDefaultAsync((_, _) => Source, default);
        Check(store.NeedsFirstChoice(Owner) && store.Read(Owner).Revision == 0 && reads == 0,
            "a fresh account keeps the first privacy choice and the background pass does not read context");

        var firstChoice = store.Save(Owner, 0, Guid.NewGuid().ToString("N"),
            LocalPrivacySettings.EditorDefaults with { PublicationEnabled = false }, () => true);
        Check(!store.NeedsFirstChoice(Owner), "the explicit choice completes first-use privacy");

        await bridge.InitializeDefaultAsync((_, _) => Source, default);
        Check(reads == 0 && store.Read(Owner).Revision == firstChoice.Revision,
            "a completed first choice without consent still cannot start a positive background default");
        store.Save(Owner, firstChoice.Revision, Guid.NewGuid().ToString("N"),
            firstChoice.Settings! with { PublicationEnabled = true }, () => true);
        store.SetPublicationConsent(Owner, firstChoice.Revision + 1, true, () => true);
        var metadata = store.ReadPublicationMetadata(Owner);

        // This is the next timer pass, still within the usual one-minute retry interval.
        await bridge.InitializeDefaultAsync((_, _) => Source, default);
        var saved = store.Read(Owner);
        Check(reads == 1 && saved.Revision == firstChoice.Revision + 2 &&
            saved.Settings?.OfficialFleet is { } choice && choice.Target == Target &&
            choice.Fields == CommunityRealtimeScope.SupportedFields && choice.MaximumRankValue is null,
            "the next background pass saves the four suggested fields for all members");
        Check(saved.Settings?.PublicationEnabled == true && store.ReadPublicationMetadata(Owner) == metadata &&
            !store.NeedsFirstChoice(Owner), "saving a fleet default preserves the completed privacy decision");

        var page = await ReadPage(bridge);
        Check(page.Status == "ok" && !page.Payload.GetProperty("choiceRequired").GetBoolean() &&
            page.Payload.GetProperty("savedForCurrentSource").GetBoolean() && store.Read(Owner).Revision == saved.Revision,
            "opening the page sees the background choice without a second save");
    }

    internal static async Task BackgroundDefaultUsesLegacySavedFileFormat()
    {
        var store = CreateReturningStore(out var root);
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L),
            (_, _, _) => Task.FromResult(Context()), () => true, canDefault: (owner, _) => store.HasPublicationConsent(owner));

        await bridge.InitializeDefaultAsync((_, _) => Source, default);

        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web)
        {
            PropertyNameCaseInsensitive = false,
            UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
            MaxDepth = 10
        };
        var hash = Hash(JsonSerializer.SerializeToUtf8Bytes(new[] { Owner.Environment, Owner.Authority, Owner.Subject }));
        var bytes = File.ReadAllBytes(Path.Combine(root, "privacy-local-v1", hash + ".json"));
        using var document = JsonDocument.Parse(bytes);
        Check(document.RootElement.EnumerateObject().Select(property => property.Name).ToHashSet(StringComparer.Ordinal)
            .SetEquals(["schemaVersion", "ownerHash", "snapshot", "integrity", "consentVersion"]),
            "the first background save for a returning installation uses only legacy properties");

        var file = JsonSerializer.Deserialize<LegacySavedFile>(bytes, options);
        Check(file is not null && file.SchemaVersion == 1 && file.OwnerHash == hash &&
            file.ConsentVersion == 1 && file.Snapshot is { Revision: 2, Settings.OfficialFleet.Target: var target } && target == Target &&
            file.Integrity == LegacyIntegrity(file, options), "the legacy file reader accepts the background policy");
    }

    // The legacy schema and hash are independent of the store's current implementation.
    private sealed record LegacySavedFile(int SchemaVersion, string OwnerHash, LocalPrivacySnapshot Snapshot, string Integrity,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? ConsentVersion = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool PublicationPaused = false);

    private static string LegacyIntegrity(LegacySavedFile file, JsonSerializerOptions options)
    {
        var owner = file.OwnerHash;
        var snapshot = file.Snapshot;
        var consentVersion = file.ConsentVersion;
        if (file.PublicationPaused)
            return Hash(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, snapshot, consentVersion, publicationPaused = true }, options));
        if (consentVersion is null)
            return Hash(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, snapshot }, options));
        return Hash(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, snapshot, consentVersion }, options));
    }

    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    internal static async Task PreservesExistingChoice()
    {
        var store = CreateStore();
        var operation = Guid.NewGuid().ToString("N");
        var existing = new OfficialFleetRealtimeChoice(Target, PlayerSharedStateFields.None, "initial", operation);
        store.Save(Owner, 0, operation, LocalPrivacySettings.EditorDefaults with { OfficialFleet = existing }, () => true);
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L),
            (_, _, _) => throw new InvalidOperationException("An existing choice needs no context read."), () => true,
            canDefault: (_, _) => true);

        await bridge.InitializeDefaultAsync((_, _) => "officialFleet:8", default);
        var saved = store.Read(Owner);
        Check(saved.Revision == 1 && saved.Settings?.OfficialFleet == existing,
            "an explicit all-off choice survives a new fleet observation for the page to inherit");
    }

    internal static async Task RequiresConfirmedMembership()
    {
        var store = CreateReturningStore(out _);
        BridgeAccountContext? owner = null;
        string? source = Source;
        var reads = 0;
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (owner, 1L), (_, _, _) =>
        {
            reads++;
            return Task.FromResult(Context());
        }, () => true, canDefault: (owner, _) => store.HasPublicationConsent(owner));

        await bridge.InitializeDefaultAsync((_, _) => source, default);
        owner = Owner;
        source = null;
        await bridge.InitializeDefaultAsync((_, _) => source, default);
        Check(reads == 0 && store.Read(Owner).Revision == 1, "signed-out and nonmember passes neither read context nor save");

        source = "officialFleet:8";
        await bridge.InitializeDefaultAsync((_, _) => source, default);
        Check(reads == 1 && store.Read(Owner).Revision == 1, "the writable context must match observed membership");
    }

    internal static async Task PageSaveWinsWhileBackgroundReads()
    {
        var store = CreateReturningStore(out _);
        var backgroundRead = new TaskCompletionSource<OfficialRealtimeContextWire>(TaskCreationOptions.RunContinuationsAsynchronously);
        var reads = 0;
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1L),
            (_, _, _) => ++reads == 1 ? backgroundRead.Task : Task.FromResult(Context()), () => true,
            canDefault: (owner, _) => store.HasPublicationConsent(owner));
        var pending = bridge.InitializeDefaultAsync((_, _) => Source, default);
        var page = await ReadPage(bridge);
        var operation = Guid.NewGuid().ToString("N");
        var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetSave", Guid.NewGuid().ToString("N"),
            1, new { schemaVersion = 1, contextRef = page.Payload.GetProperty("contextRef").GetString(),
                expectedRevision = 1, operationId = operation, fields = 1 }, Owner), default)).Response;
        backgroundRead.SetResult(Context());
        await pending;

        var saved = store.Read(Owner);
        Check(response.Status == "ok" && saved.Revision == 2 && saved.Settings?.OfficialFleet is
            { Fields: PlayerSharedStateFields.Presence } choice && choice.OperationId == operation,
            "a background attempt cannot replace the choice saved while it was awaiting context");
    }

    private static OfficialRealtimeContextWire Context() => new(4, Source, Target, null, "initial", true);
    private static string NewRoot() => Path.Combine(Path.GetTempPath(), "official-background-default-" + Guid.NewGuid().ToString("N"));
    private static LocalPrivacyStore CreateStore() => new(NewRoot());

    private static LocalPrivacyStore CreateReturningStore(out string root)
    {
        root = NewRoot();
        Directory.CreateDirectory(root);
        File.WriteAllText(Path.Combine(root, "onboarding.complete"), "");
        var store = new LocalPrivacyStore(root);
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), new(true,
            new(PlayerSharedStateFields.None, false, false, []), RoomPrivacySettings.FirstUseDefaults, []), () => true);
        store.SetPublicationConsent(Owner, 1, true, () => true);
        return store;
    }

    private static async Task<BridgeEnvelope> ReadPage(OfficialFleetRealtimePrivacyBridge bridge) =>
        (await bridge.DispatchAsync(BridgeEnvelope.Request("privacy.officialFleetRead", Guid.NewGuid().ToString("N"),
            1, new { schemaVersion = 1 }, Owner), default)).Response;

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
