using System.Reflection;
using StarBridge.OverlayRuntime.Windows.Music;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunLiveAppearanceOptions()
    {
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        using var surface = new AppearanceSurface();
        using var renderer = NightfallRenderer(surface);
        var seed = NightfallFixture();
        var initial = NightfallVisorOptions.Default with { Lightbox = NightfallLightbox.Lettering };
        var changes = new (string Name, NightfallVisorOptions Value)[]
        {
            ("hologram", initial with { Hologram = NightfallHologram.Below }),
            ("lightbox", initial with { Lightbox = NightfallLightbox.Scope }),
            ("lettering", initial with { Lettering = "实时灯箱" }),
            ("beatSource", initial with { BeatSource = NightfallBeatSource.Kick }),
            ("sensitivity", initial with { Sensitivity = NightfallBeatSensitivity.Low }),
            ("titleBeat", initial with { TitleBeat = NightfallTitleBeat.Shake }),
            ("audioSource", initial with { AudioSource = NightfallAudioSource.AllAudio }),
        };
        foreach (var (name, value) in changes)
            RunVisorCheck($"Nightfall {name} immediately reaches reused renderer", () =>
            {
                CheckLiveWindowOption(value);
                var before = seed with { Style = seed.Style.ForAppearance(OverlayVisorAppearance.Alternate3, initial) };
                surface.DrawSettled(renderer, before);
                var changed = before with { Style = before.Style.ForAppearance(OverlayVisorAppearance.Alternate3, value) };
                surface.DrawSettled(renderer, changed);
                var chrome = (OverlayVisorDraw.ModuleChrome)Get(AppearanceLayer(renderer, "team"), "Chrome")!;
                RequireAppearance(chrome.AppearanceOptions is NightfallVisorOptions applied && applied == value,
                    $"{name}: the scene's new value survives module configuration without recreating the renderer");
            });
        RunVisorCheck("Nightfall bloom immediately reaches every module", () =>
        {
            var scene = seed with { Style = seed.Style.ForAppearance(OverlayVisorAppearance.Alternate3, initial with { Bloom = 0 }) };
            var method = typeof(OverlayVisorRenderer).GetMethod("ModuleChromeFor", BindingFlags.Instance | BindingFlags.NonPublic)!;
            foreach (var id in new[] { "team", "events", "chat" })
            {
                var chrome = (OverlayVisorDraw.ModuleChrome?)method.Invoke(renderer, [scene, id, AppearanceTime]);
                RequireAppearance(chrome is { Bloom: 0 }, $"{id}: bloom follows the current scene");
            }
        });
#endif
        foreach (var (name, value) in new (string, NightfallMusicOptions)[]
        {
            ("beatSource", NightfallVisorOptions.Default.Music with { BeatSource = NightfallBeatSource.Kick }),
            ("sensitivity", NightfallVisorOptions.Default.Music with { Sensitivity = NightfallBeatSensitivity.Low }),
            ("audioSource", NightfallVisorOptions.Default.Music with { AudioSource = NightfallAudioSource.AllAudio }),
        })
            RunVisorCheck($"Nightfall {name} immediately reconfigures music", () => CheckLiveMusicOption(value));
    }

    private static void CheckLiveMusicOption(NightfallMusicOptions value)
    {
        var created = new System.Collections.Concurrent.ConcurrentQueue<NightfallMusicOptions>();
        var source = new OverlayVisorMusicSource(options =>
        {
            created.Enqueue(options);
            return new OverlayMusicService(new TestMedia(), new NoSound(), fallbackSource: new NoSound());
        });
        try
        {
            source.Start();
            RequireAppearance(SpinWait.SpinUntil(() => created.Count == 1, 3000), "initial capture started");
            source.Configure(value);
            RequireAppearance(SpinWait.SpinUntil(() => created.Count == 2, 3000), "live capture uses the new option");
            RequireAppearance(created.Last() == value, "factory receives the new value");
            source.Stop();
            source.Configure(NightfallVisorOptions.Default.Music);
        }
        finally
        {
            RequireAppearance(source.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(5)), "capture drained");
        }
        RequireAppearance(created.Count == 2, "configuration while hidden does not start capture");
    }

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static void CheckLiveWindowOption(NightfallVisorOptions value)
    {
        var options = OverlayAppearanceOptions.Parse(System.Text.Json.JsonSerializer.Serialize(new
        {
            schemaVersion = 1,
            profiles = new Dictionary<string, object>
            {
                [NightfallVisorOptions.ProfileId] = new
                {
                    version = 1,
                    values = new
                    {
                        hologram = value.Hologram.ToString(), lightbox = value.Lightbox.ToString(),
                        lettering = value.Lettering, beatSource = value.BeatSource.ToString(),
                        sensitivity = value.Sensitivity.ToString(), titleBeat = value.TitleBeat.ToString(),
                        audioSource = value.AudioSource.ToString(),
                    },
                },
            },
        }));
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.NightfallSignal,
            AppearanceOptions = options, EnableStartupTransition = false,
        };
        var selection = new OverlayRosterSelectionSettings();
        var layout = OverlayLayoutItem.ParseMany(InformationOverlayDefaults.DefaultLayoutPayload).ToArray();
        var context = OverlaySceneContext.Local(OverlayScenePreference.Auto);
        using var window = Window(3, 960, 540);
        var command = new OverlayCommandState(null, null, null, null, null, null);
        // Same window, normal refresh entry. No HWND is launched by this test.
        window.Refresh(new([]), [], layout, settings, selection, "zh", false, command,
            StarBridge.Core.Presence.PlayerPresenceKind.AppOnline, "", new System.Windows.Rect(0, 0, 960, 540),
            OverlayStartupTransitionContext.ForLanguage("zh"), context);
        var scene = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
        RequireAppearance(scene.Style.NightfallOptions == options.Nightfall,
            "normal window refresh builds scene/style from the latest sidecar options");
        var source = new LiveOptionsMusicSource();
        window.VisorMusicSource = source;
        // Exercise the render-side configuration without creating/showing HWNDs
        // or starting real audio capture. The owned fake only records intent.
        typeof(OverlayCompositionHudWindow).GetField("_isVisible", All)!.SetValue(window, true);
        try
        {
            Call(window, "TakeVisorMusic", true);
            RequireAppearance(source.Options == options.Nightfall.Music && source.Running,
                "the refreshed window configures music from the same latest options");
            window.SetVisible(false);
            Call(window, "TakeVisorMusic", false);
            RequireAppearance(!source.Running, "hiding stops music without polling");
        }
        finally
        {
            typeof(OverlayCompositionHudWindow).GetField("_isVisible", All)!.SetValue(window, false);
        }
    }

    private sealed class LiveOptionsMusicSource : IOverlayVisorMusicSource
    {
        public NightfallMusicOptions? Options { get; private set; }
        public bool Running { get; private set; }
        public OverlayVisorMusic? Current => null;
        public event EventHandler? Changed { add { } remove { } }
        public void Configure(NightfallMusicOptions options) => Options = options;
        public void Start() => Running = true;
        public void Stop() => Running = false;
    }
#endif
}
