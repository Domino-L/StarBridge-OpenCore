using System.Text;
using System.Text.Json;
using StarBridge.Core.Hangar;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

internal static class HangarOfficialNameTests
{
    private static readonly BridgeAccountContext Owner = new("Test", "https://authority.invalid", "synthetic-owner");
    private const string Model = "Fixture model CX074";
    private const string Example = "Example Name";
    private const string ChineseExample = "示例号";

    public static Task Verify()
    {
        RenameUpdatesTheSameInstanceAndFormerOwnershipPreservesIt();
        BudgetOmittedNameKeepsTheSavedName();
        UnnamedLocalShipMatchesLegacyBytes();
        ArchiveRoundTripAndLegacyBytes();
        LocalBridgeAddsOnlyTheOptionalField();
        PublicationAndProfileMatchBaselineBytes();
        return Task.CompletedTask;
    }

    private static void RenameUpdatesTheSameInstanceAndFormerOwnershipPreservesIt()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-official-name-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new LocalHangarStore(root);
            CollectedHangarShip Observation(string? name) => new("fixture-pledge", 0, Model, null, null, name);
            var first = store.Save(Owner, 0, "name-first", [Observation(Example)], false, false);
            var id = first.Ships.Single().Id;
            Require(first.Ships[0].OfficialName == Example, "A complete first read saves the name.");
            var renamed = store.Save(Owner, 1, "name-renamed", [Observation(ChineseExample)], false, false);
            Require(renamed.Ships.Single().Id == id && renamed.Ships[0].OfficialName == ChineseExample &&
                renamed.FormerShips is null, "Rename must not add or remove ownership.");
            var partial = store.Save(Owner, 2, "name-partial", [Observation(null),
                new CollectedHangarShip("fixture-other", 0, Model, null, null, Example)], true, false);
            Require(partial.Ships.Single(s => s.Id == id).OfficialName == ChineseExample &&
                partial.Ships.Single(s => s.Id != id).OfficialName is null, "Partial reads leave names untouched.");
            var cleared = store.Save(Owner, 3, "name-cleared", [Observation(null)], false, false);
            Require(cleared.Ships.Single().Id == id && cleared.Ships[0].OfficialName is null,
                "Complete reads clear an absent name.");
            store.Save(Owner, 4, "name-restored", [Observation(Example)], false, false);
            store.Save(Owner, 5, "name-removed", [], false, true);
            var reopened = new LocalHangarStore(root).Read(Owner);
            Require(reopened.Ships.Count == 0 && reopened.FormerShips!.Single(s => s.Id == id).OfficialName == Example,
                "Former ownership preserves the last saved name after reopening.");
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, recursive: true);
        }
    }

    private static LocalHangarShip Saved(string? name = null) =>
        new("11111111111111111111111111111111", "fixture-pledge", Model, null, null,
            DateTimeOffset.UnixEpoch, OfficialName: name);

    private static LocalHangarSnapshot Snapshot(LocalHangarShip ship) =>
        new(1, DateTimeOffset.UnixEpoch, "fixture-save", [ship]);

    private static void BudgetOmittedNameKeepsTheSavedName()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-official-name-omitted-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new LocalHangarStore(root);
            var first = store.Save(Owner, 0, "omit-first",
                [new CollectedHangarShip("fixture-pledge", 0, Model, null, null, Example)], false, false);
            var omitted = store.Save(Owner, 1, "omit-budget",
                [new CollectedHangarShip("fixture-pledge", 0, Model, null, null, null, OfficialNameOmitted: true)], false, false);
            Require(omitted.Ships.Single().Id == first.Ships.Single().Id && omitted.Ships[0].OfficialName == Example,
                "A name left out for the page budget keeps the saved name.");
            var cleared = store.Save(Owner, 2, "omit-cleared",
                [new CollectedHangarShip("fixture-pledge", 0, Model, null, null, null)], false, false);
            Require(cleared.Ships[0].OfficialName is null, "A complete read without a name still clears it.");
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }

    private static void UnnamedLocalShipMatchesLegacyBytes()
    {
        const string oldShip = """{"Id":"11111111111111111111111111111111","PledgeKey":"fixture-pledge","Title":"Fixture model CX074","Liner":null,"AcquiredText":null,"AddedAt":"1970-01-01T00:00:00+00:00","CustomImagePath":null,"CustomImageCrop":null}""";
        Require(JsonSerializer.SerializeToUtf8Bytes(Saved()).SequenceEqual(Encoding.UTF8.GetBytes(oldShip)),
            "Unnamed local ship bytes must not change the integrity input.");
    }

    private static void ArchiveRoundTripAndLegacyBytes()
    {
        const string oldArchive = """{"schemaVersion":1,"partial":false,"ships":[{"id":"11111111111111111111111111111111","pledgeKey":"fixture-pledge","title":"Fixture model CX074","liner":null,"acquiredText":null,"addedAt":"1970-01-01T00:00:00+00:00"}],"inventorySavedAt":"1970-01-01T00:00:00+00:00"}""";
        using var old = JsonDocument.Parse(oldArchive);
        Require(HangarArchive.Parse(old.RootElement).Ships.Single().OfficialName is null &&
            HangarArchive.Serialize(HangarArchive.FromSnapshot(Snapshot(Saved()))).SequenceEqual(Encoding.UTF8.GetBytes(oldArchive)),
            "Old archive is readable and unnamed archive bytes are identical.");
        var named = Saved(ChineseExample);
        var former = Saved(Example) with { Id = "22222222222222222222222222222222", RemovedAt = DateTimeOffset.UnixEpoch };
        var written = HangarArchive.Serialize(HangarArchive.FromSnapshot(Snapshot(named) with { FormerShips = [former] }));
        // 0.7.3 rejects the whole copy over an unknown field: names stay out of what this version writes.
        Require(!Encoding.UTF8.GetString(written).Contains("officialName", StringComparison.OrdinalIgnoreCase),
            "Cloud archive does not write official names.");
        // A copy written by an earlier 0.7.4 build still restores its names.
        var earlier = Encoding.UTF8.GetString(written)
            .Replace("\"title\":", "\"officialName\":\"" + Example + "\",\"title\":");
        using var saved = JsonDocument.Parse(earlier);
        var parsed = HangarArchive.Parse(saved.RootElement);
        Require(earlier.Contains("officialName") && HangarArchive.ToLocal(parsed.Ships.Single()).OfficialName == Example &&
            HangarArchive.ToLocal(parsed.FormerShips!.Single()).OfficialName == Example,
            "Cloud archive from an earlier build restores current and former names.");
    }

    private static void LocalBridgeAddsOnlyTheOptionalField()
    {
        var request = BridgeEnvelope.Request("hangar.local", "fixture-wire", 1);
        JsonElement Row(string? name) => HangarReaderDispatcher.InventoryView(request, Snapshot(Saved(name)), 0)
            .Response!.Payload.GetProperty("ships")[0];
        var original = Row(null);
        var named = Row(Example);
        Require(!original.TryGetProperty("officialName", out _) &&
            named.GetProperty("officialName").GetString() == Example &&
            // Compare decoded values: re-serialised rows may escape '+' as +, which is the same JSON string.
            named.EnumerateObject().Where(p => p.Name != "officialName").Select(Value)
                .SequenceEqual(original.EnumerateObject().Select(Value)),
            "Private inventory bridge adds only the optional name.");
        static string Value(JsonProperty p) => p.Name + "=" +
            (p.Value.ValueKind == JsonValueKind.String ? p.Value.GetString() : p.Value.GetRawText());
    }

    private static void PublicationAndProfileMatchBaselineBytes()
    {
        const string oldPublication = """[{"id":"11111111111111111111111111111111","code":"Fixture model CX074","displayName":"Fixture model CX074","addedAt":"1970-01-01T00:00:00+00:00"}]""";
        const string oldProfile = """{"code":"Fixture model CX074","displayName":"Fixture model CX074","importedAt":"1970-01-01T00:00:00+00:00","syncedAt":"0001-01-01T00:00:00+00:00","isInventoryEntry":false,"presentation":{"title":"Fixture model CX074"}}""";
        var published = CommunityHangarPublication.Build(Snapshot(Saved(Example)));
        Require(JsonSerializer.SerializeToUtf8Bytes(published, BridgeProtocol.JsonOptions)
            .SequenceEqual(Encoding.UTF8.GetBytes(oldPublication)), "Visitor publication matches its pre-name wire bytes.");
        var row = published.Single();
        var profile = new PersonalProfileHangarShipContract(row.Code, row.DisplayName, row.AddedAt) { IsInventoryEntry = false };
        Require(JsonSerializer.SerializeToUtf8Bytes(HangarShipNames.PresentProfile(profile), BridgeProtocol.JsonOptions)
            .SequenceEqual(Encoding.UTF8.GetBytes(oldProfile)), "Profile presentation matches its pre-name wire bytes.");
    }

    private static void Require(bool value, string message)
    {
        if (!value) throw new InvalidOperationException(message);
    }
}
