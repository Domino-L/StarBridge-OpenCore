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
        if (JsonSerializer.Deserialize<PersonalProfileDocumentContract>(wire, options)?.BackgroundReset != ship.BackgroundReset)
            throw new Exception("The complete ship set id should round-trip.");
        Console.WriteLine("PASS profile background reset optional web contract");
    }
}
