using System.Text.Json;
using StarBridge.Core.Profiles;

namespace StarBridge.Core.Tests;

internal static class ProfileBackgroundResetTests
{
    internal static void RunAll()
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var page = new PersonalProfileDocumentContract(1, "fixture", false, 3, DateTimeOffset.UnixEpoch,
            new("Fixture", "Fixture"), PersonalProfileContentContract.Empty, null);
        var original = JsonSerializer.Serialize(page, options);
        if (original.Contains("backgroundReset", StringComparison.Ordinal))
            throw new Exception("An absent reset should be omitted.");
        var bad = original[..^1] + ",\"backgroundReset\":{\"setId\":{},\"previousWallpaperId\":42}}";
        var parsed = JsonSerializer.Deserialize<PersonalProfileDocumentContract>(bad, options)!;
        if (JsonSerializer.Serialize(parsed, options) != original)
            throw new Exception("An invalid reset must not affect the rest of the document.");
        var ship = page with { BackgroundReset = new("w50", "wallpapers.ship.p09") };
        var wire = JsonSerializer.Serialize(ship, options);
        if (wire != original[..^1] + ",\"backgroundReset\":{\"previousWallpaperId\":\"w50\",\"setId\":\"wallpapers.ship.p09\"}}")
            throw new Exception("The legacy set-only JSON changed.");
        if (JsonSerializer.Deserialize<PersonalProfileDocumentContract>(wire, options)?.BackgroundReset != ship.BackgroundReset)
            throw new Exception("The complete ship set id should round-trip.");

        ProfileBackgroundReset? Parse(string reset) =>
            JsonSerializer.Deserialize<PersonalProfileDocumentContract>(
                original[..^1] + ",\"backgroundReset\":" + reset + "}", options)?.BackgroundReset;

        const string reasonOnly = """{"previousWallpaperId":"w50","reason":"D918"}""";
        var notice = Parse(reasonOnly);
        if (notice != new ProfileBackgroundReset("w50", null, "D918") ||
            JsonSerializer.Serialize(page with { BackgroundReset = notice }, options) !=
                original[..^1] + ",\"backgroundReset\":" + reasonOnly + "}")
            throw new Exception("A reason-only reset should round-trip without setId.");
        const string both = """{"previousWallpaperId":"w50","setId":"wallpapers.ship.p09","reason":"a_B-1","extra":1}""";
        if (Parse(both) != new ProfileBackgroundReset("w50", "wallpapers.ship.p09", "a_B-1") ||
            Parse(reasonOnly.Replace("D918", new string('a', 40)))?.Reason?.Length != 40)
            throw new Exception("Expected a valid reset reason.");

        foreach (var invalid in new[]
        {
            """{"previousWallpaperId":"w50"}""", """{"reason":"D918"}""",
            reasonOnly.Replace("w50", "none"), reasonOnly.Replace("D918", ""),
            reasonOnly.Replace("D918", new string('a', 41)), both.Replace("a_B-1", "bad.reason"),
            both.Replace("\"a_B-1\"", "null"), both.Replace("\"a_B-1\"", "42"),
            both.Replace("\"extra\":1", "\"reason\":\"D918\""),
            both.Replace("\"wallpapers.ship.p09\"", "null"), both.Replace("wallpapers.ship.p09", "bad")
        })
            if (Parse(invalid) != null) throw new Exception("Accepted an invalid background reset.");
        Console.WriteLine("PASS profile background reset optional web contract");
    }
}
