using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class ApplicationPreferencesTests
{
    internal static async Task OrganizationSidebarPresenceDefaultsOnAndPersists()
    {
        var root = CreateRoot();
        try
        {
            var store = new ApplicationPreferencesStore(root);
            var expected = ApplicationPreferencesSnapshot.Default with { HolidayAppearance = false };
            store.Save(expected);
            var path = Path.Combine(root, "application-preferences.v1.json");
            var legacy = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
            legacy.Remove("showOrganizationPresence");
            File.WriteAllText(path, legacy.ToJsonString());
            AssertEqual(true, store.Load().Snapshot.ShowOrganizationPresence, "legacy settings default to showing presence");

            using (var dispatcher = new ApplicationPreferencesBridgeDispatcher(root, () => 1))
            {
                var saved = await dispatcher.DispatchAsync(Request("sidebar-presence-save", 1,
                    ApplicationPreferencesRequestNames.Update,
                    new { schemaVersion = 1, expectedRevision = expected.Revision, patch = new { showOrganizationPresence = false } }));
                AssertEqual(BridgeResponseStatuses.Ok, saved.Response.Status, "sidebar presence patch saved");
                AssertEqual(false, saved.Response.Payload.GetProperty("preferences").GetProperty("showOrganizationPresence").GetBoolean(),
                    "bridge confirms sidebar presence was turned off");
            }

            AssertEqual(expected with { Revision = expected.Revision + 1, ShowOrganizationPresence = false },
                store.Load().Snapshot, "sidebar presence survives restart and preserves other settings");
        }
        finally { Directory.Delete(root, true); }
    }
}
