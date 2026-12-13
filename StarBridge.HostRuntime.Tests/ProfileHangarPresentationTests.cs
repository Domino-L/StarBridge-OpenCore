using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

internal static class ProfileHangarPresentationTests
{
    private static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web);

    public static Task Verify()
    {
        foreach (var flag in new[] { false, true })
        {
            var ship = JsonSerializer.Deserialize<PersonalProfileHangarShipContract>(
                "{\"code\":\"fixture-model\",\"displayName\":\"Fixture\",\"importedAt\":\"0001-01-01T00:00:00+00:00\",\"isInventoryEntry\":" +
                (flag ? "true" : "false") + "}", Options)!;
            var presented = JsonSerializer.SerializeToElement(HangarShipNames.PresentProfile(ship), Options);
            if (!presented.TryGetProperty("isInventoryEntry", out var forwarded) || forwarded.GetBoolean() != flag)
                throw new Exception("Host catalog enrichment must preserve inventory/display-only status.");
        }
        VerifyManufacturerTitleAndPublicKeys();
        VerifyFormerOwnershipIsTrueOnly();
        return Task.CompletedTask;
    }

    private static void VerifyManufacturerTitleAndPublicKeys()
    {
        var ship = new PersonalProfileHangarShipContract("AEGS_Idris_P", "Idris P", DateTimeOffset.UnixEpoch);
        var visitor = ReadRow(ship, editable: false);
        var owner = ReadRow(ship, editable: true);
        var visitorPresentation = visitor.GetProperty("presentation");
        if (visitorPresentation.GetProperty("manufacturer").GetString() is not { Length: > 0 } maker ||
            maker != owner.GetProperty("presentation").GetProperty("manufacturer").GetString())
            throw new Exception("The visitor and owner must receive the same catalog manufacturer.");

        var titled = ReadRow(ship with { DisplayName = "  Idris-P Frigate  " }, editable: false);
        if (titled.GetProperty("presentation").GetProperty("title").GetString() != "Idris-P Frigate")
            throw new Exception("A profile ship must use its trimmed hangar title.");
        var fallback = ReadRow(ship with { DisplayName = " \t " }, editable: false);
        var catalogTitle = HangarShipNames.Lookup(ship.Code).EnglishName;
        if (string.IsNullOrEmpty(catalogTitle) ||
            fallback.GetProperty("presentation").GetProperty("title").GetString() != catalogTitle)
            throw new Exception("A blank hangar title must fall back to the catalog English name.");

        // R1 known limit 2: null catalog fields are omitted by the bridge, so check the privacy allow-list
        // (no other key may appear) separately from the keys every row must carry.
        var rowKeys = visitor.EnumerateObject().Select(property => property.Name).ToHashSet(StringComparer.Ordinal);
        var presentationKeys = visitorPresentation.EnumerateObject().Select(property => property.Name)
            .ToHashSet(StringComparer.Ordinal);
        if (!rowKeys.IsSubsetOf(["code", "displayName", "importedAt", "syncedAt", "isInventoryEntry", "roleCategory",
                "presentation"]) ||
            !rowKeys.IsSupersetOf(["code", "displayName", "importedAt", "isInventoryEntry", "presentation"]) ||
            !presentationKeys.IsSubsetOf(["title", "display", "catalogId", "cn", "tw", "category", "sizeClass",
                "deliveryStatus", "priceUsd", "manufacturer", "imageAsset", "thumbnailAsset"]) ||
            !presentationKeys.IsSupersetOf(["title", "manufacturer"]))
            throw new Exception("Visitor ship rows must expose only approved presentation keys.");
    }

    private static void VerifyFormerOwnershipIsTrueOnly()
    {
        const string oldRow = """
            {"code":"fixture-model","displayName":"Fixture","importedAt":"1970-01-01T00:00:00Z",
             "isInventoryEntry":false}
            """;
        var ship = JsonSerializer.Deserialize<PersonalProfileHangarShipContract>(oldRow, Options)!;
        var absent = ReadRow(ship, editable: false);
        var explicitFalse = ReadRow(WithFormerOwnership(false), editable: false);
        var former = ReadRow(WithFormerOwnership(true), editable: false);

        PersonalProfileHangarShipContract WithFormerOwnership(bool flag) =>
            JsonSerializer.Deserialize<PersonalProfileHangarShipContract>(
                oldRow.Insert(1, flag ? "\"formerlyOwned\":true," : "\"formerlyOwned\":false,"), Options)!;
        if (absent.TryGetProperty("formerlyOwned", out _) || absent.GetRawText() != explicitFalse.GetRawText() ||
            !former.GetProperty("formerlyOwned").GetBoolean() || former.GetProperty("isInventoryEntry").GetBoolean() ||
            !former.EnumerateObject().Select(property => property.Name).ToHashSet(StringComparer.Ordinal).SetEquals(
                absent.EnumerateObject().Select(property => property.Name).Append("formerlyOwned")))
            throw new Exception("Only an explicit true may add the former ownership marker to a visitor row.");

        // R1 known limit 3: the row stays an object with the bridge's null omission (a dictionary would
        // write "roleCategory": null), and the marker is the only key added, in a fixed place.
        var absentKeys = absent.EnumerateObject().Select(property => property.Name).ToList();
        var formerKeys = former.EnumerateObject().Select(property => property.Name).ToList();
        var expectedFormerKeys = absentKeys.ToList();
        expectedFormerKeys.Insert(absentKeys.IndexOf("presentation"), "formerlyOwned");
        if (absent.TryGetProperty("roleCategory", out _) || former.TryGetProperty("roleCategory", out _) ||
            !formerKeys.SequenceEqual(expectedFormerKeys, StringComparer.Ordinal))
            throw new Exception("A row without a category must omit roleCategory, and the marker must add only itself.");
    }

    private static JsonElement ReadRow(PersonalProfileHangarShipContract ship, bool editable)
    {
        var request = BridgeEnvelope.Request(editable ? "personalProfile.getSelf" : "users.profile", "profile-fixture", 1);
        var profile = new PersonalProfileDocumentContract(1, "fixture", true, 1, DateTimeOffset.UnixEpoch,
            new("Fixture", "Fixture"), PersonalProfileContentContract.Empty, FleetAffiliation: null,
            Hangar: new([ship]));
        return AccountBridgeDispatcher.ToPersonalProfileResponse(request, profile, editable).Payload
            .GetProperty("profile").GetProperty("hangar").GetProperty("ships")[0];
    }
}
