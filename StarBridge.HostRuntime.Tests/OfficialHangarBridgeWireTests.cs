using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

/// <summary>
/// Bridge null keys #8: the official fleet sharing page keeps "name": null for a selected ship that is no longer in
/// the local hangar. The bridge drops null members of anonymous objects; Flutter requires the key. Host and Flutter
/// read the same payload file (StarBridge.Flutter/test/features/common/fixtures/official_hangar).
/// </summary>
internal static class OfficialHangarBridgeWireTests
{
    internal static Task MissingShipKeepsNullName()
    {
        var page = CommunityClient.OfficialHangarPage(new string('a', 32), [
            new(new string('b', 32), "instance-present", "Arrow", true),
            new(new string('c', 32), "instance-gone", null, false)], 0);
        var request = BridgeEnvelope.Request("officialFleet.hangarSharingPage", "wire", 1, new { schemaVersion = 1 });
        var payload = BridgeEnvelope.Response(request, page).Payload.GetRawText();
        var expected = File.ReadAllText(Fixture()).Trim();
        // The current option uses a local instance ID. The missing option could be a prior publication.
        // Both stay behind the editor's selection references on the Bridge.
        if (payload.Contains("instance-present", StringComparison.Ordinal) ||
            payload.Contains("instance-gone", StringComparison.Ordinal))
            throw new Exception("The official hangar Bridge leaked a publication instance ID.");
        if (payload != expected)
            throw new Exception("Official hangar page payload differs from the shared fixture:\n" + payload + "\n" + expected);
        return Task.CompletedTask;
    }

    private static string Fixture()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var path = Path.Combine(directory.FullName, "StarBridge.Flutter", "test", "features", "common", "fixtures",
                "official_hangar", "bridge-page-missing-ship.json");
            if (File.Exists(path)) return path;
        }
        throw new FileNotFoundException("Shared official hangar wire fixture not found.");
    }
}
