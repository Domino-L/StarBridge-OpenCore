using System.Text.Json;
using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static partial class OverlayAppearanceOptionsTests
{
    private static async Task ExerciseLiveNightfallOptions()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-live-options-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new OverlayWorkspaceStore(root, enableSourcePresets: true, overlayFolder: OverlayWorkspaceStore.V2Folder);
            var state = store.Load();
            var runtime = new Runtime();
            using var host = new OverlayBridgeDispatcher(new OverlaySettingsStore(root), store, () => 1,
                () => GameLogSessionSnapshot.Empty, runtime);
            var settings = state.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.NightfallSignal };
            var values = new Dictionary<string, object>();
            foreach (var (key, value) in new (string, string)[]
            {
                ("hologram", "Below"), ("lightbox", "Lettering"), ("lettering", "实时文字"),
                ("beatSource", "Kick"), ("sensitivity", "Low"), ("titleBeat", "Shake"), ("audioSource", "AllAudio"),
            })
            {
                values[key] = value;
                var options = OverlayAppearanceOptions.Parse(JsonSerializer.Serialize(new
                {
                    schemaVersion = 1,
                    profiles = new Dictionary<string, object>
                    {
                        [NightfallVisorOptions.ProfileId] = new { version = 1, values },
                    },
                }));
                var response = (await host.DispatchAsync(BridgeEnvelope.Request("overlay.runtime.getState",
                    Guid.NewGuid().ToString("N"), 1, new
                    {
                        schemaVersion = 1,
                        workspace = new
                        {
                            expectedRevision = state.Revision,
                            settings = OverlayWorkspaceWireProjection.Settings(settings),
                            layout = state.Layout.Select(OverlayWorkspaceWireProjection.Layout),
                            hotkey = new { binding = "Alt+O", enabled = true },
                            appearanceOptions = options.ToElement(),
                        },
                    }))).Response;
                Check(response.Status == "ok" && runtime.Last?.Settings.AppearanceOptions.Nightfall == options.Nightfall,
                    $"Nightfall {key} immediately reaches runtime on the same Host without Open");
                Check(store.Load().Revision == state.Revision && !Directory.Exists(root),
                    $"Nightfall {key} live draft does not save or extend CSV");
            }
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }
}
