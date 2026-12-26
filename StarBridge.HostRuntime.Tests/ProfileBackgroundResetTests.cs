using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

internal static class ProfileBackgroundResetTests
{
    private const string Reset = """{"previousWallpaperId":"w50","setId":"wallpapers.orison","extra":1}""";
    private const string ReasonOnly = """{"previousWallpaperId":"w50","reason":"D918"}""";

    private static JsonElement Page(string? reset, bool editable = true, string name = "personalProfile.getSelf")
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var original = new PersonalProfileDocumentContract(1, "fixture", false, 9, DateTimeOffset.UnixEpoch,
            new("Fixture", "Fixture"), PersonalProfileContentContract.Empty, null);
        var wire = JsonSerializer.Serialize(original, options);
        if (reset != null) wire = wire[..^1] + ",\"backgroundReset\":" + reset + "}";
        var parsed = JsonSerializer.Deserialize<PersonalProfileDocumentContract>(wire, options)!;
        var request = BridgeEnvelope.Request(name, "profile-fixture", 1);
        return AccountBridgeDispatcher.ToPersonalProfileResponse(request, parsed, editable)
            .Payload.GetProperty("profile");
    }

    public static Task Owner()
    {
        var page = Page(Reset);
        var reset = page.GetProperty("backgroundReset");
        if (page.GetProperty("wallpaperId").GetString() != "none" || reset.EnumerateObject().Count() != 2 ||
            reset.GetProperty("previousWallpaperId").GetString() != "w50" ||
            reset.GetProperty("setId").GetString() != "wallpapers.orison")
            throw new InvalidOperationException("Missing or unbounded profile reset projection.");
        if (Page(ReasonOnly).GetProperty("backgroundReset").GetRawText() != ReasonOnly)
            throw new InvalidOperationException("Reason-only reset changed in the bridge.");
        var both = Page(Reset.Replace("\"extra\":1", "\"reason\":\"D918\"")).GetProperty("backgroundReset");
        if (both.GetProperty("setId").GetString() != "wallpapers.orison" ||
            both.GetProperty("reason").GetString() != "D918")
            throw new InvalidOperationException("Incomplete profile reset projection.");
        return Task.CompletedTask;
    }

    public static Task Private()
    {
        foreach (var reset in new[] { Reset, ReasonOnly })
        foreach (var page in new[] { Page(reset, false), Page(reset, false, "users.profile"),
                     Page(reset, false, "communities.memberPersonalProfile"), Page(reset, true, "personalProfile.updatePresentation") })
            if (page.TryGetProperty("backgroundReset", out _))
                throw new InvalidOperationException("Reset escaped the owner read.");
        return Task.CompletedTask;
    }

    public static Task Optional()
    {
        var baseline = Page(null);
        if (baseline.TryGetProperty("backgroundReset", out _) || baseline.GetProperty("revision").GetInt64() != 9)
            throw new InvalidOperationException("Legacy page changed.");
        foreach (var malformed in new[] { "null", "true", "2", "[]", "{}", "\"x\"",
                     """{"setId":"wallpapers.orison"}""", """{"previousWallpaperId":"w50"}""",
                     Reset.Replace("\"w50\"", "42"), Reset.Replace("\"wallpapers.orison\"", "[]"),
                     Reset.Replace("w50", ""), Reset.Replace("wallpapers.orison", " "),
                     Reset.Replace("w50", new string('w', 81)), Reset.Replace("orison", new string('a', 90)),
                     Reset.Replace("orison", "../shop"), Reset.Replace("w50", @"\uD800"),
                     Reset.Replace("\"extra\":1", "\"setId\":\"wallpapers.ship.p09\"") })
            if (Page(malformed).GetRawText() != baseline.GetRawText())
                throw new InvalidOperationException("Bad notice changed the profile.");
        return Task.CompletedTask;
    }
}
