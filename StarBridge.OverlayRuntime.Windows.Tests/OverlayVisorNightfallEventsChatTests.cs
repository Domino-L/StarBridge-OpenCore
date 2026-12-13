using System.IO;
using System.Security.Cryptography;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunNightfallEventsChat(bool updateGoldens = false)
    {
        RunVisorCheck("nightfall full-feed chat arrivals", CheckNightfallChatArrivals);
        using var surface = new AppearanceSurface();
        var scene = NightfallEventsChatFixture();
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        RunVisorCheck("nightfall events/chat dispatch and frame pacing", () => CheckNightfallSideFrames(surface, scene));
        RunVisorCheck("nightfall events/chat plate center", () => CheckNightfallSidePlate(surface, scene));
        RunVisorCheck("nightfall events/chat goldens", () => CheckNightfallEventsChatPictures(surface, scene, updateGoldens));
#else
        RunVisorCheck("open core nightfall events/chat draw as default", () =>
        {
            foreach (var id in new[] { "events", "chat" })
            {
                RequireAppearance(OverlayVisorDraw.DescribeModule(scene, id, AppearanceTime) is null, $"open {id} has no commercial chrome");
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Only = id };
                surface.DrawSettled(renderer, scene);
                var fallback = Pixels(surface.Context, surface.Bitmap);
                surface.DrawSettled(renderer, scene with { Style = scene.Style with { Appearance = OverlayVisorAppearance.Default } });
                RequireAppearance(fallback.AsSpan().SequenceEqual(Pixels(surface.Context, surface.Bitmap)), $"open {id} matches default pixels");
            }
        });
#endif
    }

    private static void CheckNightfallChatArrivals()
    {
        (object? Source, string Title, string Detail, float Opacity, Color4? Color) message = (null, "Aster", "Ready.", 1, null);
        var seen = new Dictionary<object, double>();
        OverlayVisorChatLine[] Project(int count, double now, bool preview = false, bool repeat = true) =>
            OverlayCompositionHudWindow.ProjectVisorChat(repeat ? [message, message] : [message],
                count, preview ? null : seen, baseline: false, now);
        RequireAppearance(Project(3, 1, repeat: false).Single().ArrivedAt == 1, "first copy arrives once");
        RequireAppearance(Project(1, 2).Single().ArrivedAt == 2, "identical next message has its own arrival");
        RequireAppearance(Project(2, 4).Select(line => line.ArrivedAt).SequenceEqual(new double[] { 1, 2 }),
            "growing the visible tail does not replay its older rows");
        RequireAppearance(Project(1, 5, preview: true, repeat: false).Single().ArrivedAt == double.NegativeInfinity &&
                          seen.Count == 2 && Project(2, 6).Select(line => line.ArrivedAt).SequenceEqual(new double[] { 1, 2 }),
            "the editor's shortened feed settles without touching live records");
    }

    private static OverlayVisorScene NightfallEventsChatFixture()
    {
        var fixture = AppearanceFixture();
        return fixture with
        {
            Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3, Tilt = 15, Distance = 1000 },
            ShowTeam = false, ShowEvents = true, ShowChat = true, ShowNotice = false, DirectMessage = null,
            Events = [
                new("航线已同步", "星桥小队进入同一分片", "21:04", 1, 1, Tone: OverlayVisorEventTone.SameServer),
                new("抵达轨道站", "目标地点已更新", "21:05", 1, 1, Tone: OverlayVisorEventTone.Place),
            ],
            ChatTitle = "组织聊天",
            Chat = [
                new("Aster", "收到。", 1),
                new("Vega", "准备出发。", 1),
                new("Draco", "货舱满了，先回罗威尔卸货", 1),
            ],
            ChatPlate = true,
            OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
            ModuleMotion = false,
            Spots = new Dictionary<string, OverlayVisorSpot>(fixture.Spots)
            {
                ["events"] = OverlayVisorSpot.At("R-top"),
                ["chat"] = OverlayVisorSpot.At("L-top"),
            },
            ModuleOpacity = NightfallSideOpacity(0.35f),
        };
    }

    private static Dictionary<string, OverlayVisorModuleOpacity> NightfallSideOpacity(float value) =>
        new() { ["events"] = new(1, value, 1), ["chat"] = new(1, value, 1) };

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static OverlayVisorRenderer NightfallSideRenderer(AppearanceSurface surface, string id) =>
        new(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = id };

    private static void CheckNightfallSideFrames(AppearanceSurface surface, OverlayVisorScene scene)
    {
        foreach (var id in new[] { "events", "chat" })
            RequireAppearance(OverlayVisorDraw.DescribeModule(scene, id, AppearanceTime) is
                { ComposeMotion: false, RefreshAt: null } chrome && chrome.Group == id, $"nightfall {id} dispatches without a timer");
        scene = scene with { ShowEvents = false, ModuleMotion = true, Chat = [.. scene.Chat.SkipLast(1), scene.Chat[^1] with { ArrivedAt = 10 }] };
        using var renderer = NightfallSideRenderer(surface, "chat");
        surface.Draw(renderer, scene, 10.04);
        var redraws = renderer.Redraws;
        RequireAppearance(renderer.Animating(10.04), "a new radio line requests animation frames");
        surface.Draw(renderer, scene, 10.26);
        RequireAppearance(renderer.Redraws == redraws + 1, "radio redraws while receiving");
        surface.Draw(renderer, scene, 11);
        redraws = renderer.Redraws;
        var settled = Pixels(surface.Context, surface.Bitmap);
        surface.Draw(renderer, scene, 13);
        RequireAppearance(renderer.Redraws == redraws && !renderer.Animating(13) && renderer.NextRefreshAt is null, "settled radio idles");
        surface.Draw(renderer, scene with { ModuleMotion = false }, 10.04);
        RequireAppearance(settled.AsSpan().SequenceEqual(Pixels(surface.Context, surface.Bitmap)), "reduced motion shows settled messages immediately");
        var music = NightfallTrack();
        surface.Draw(renderer, scene with { Music = music }, 14);
        redraws = renderer.Redraws;
        surface.Draw(renderer, scene with { Music = music with { Version = music.Version + 1 } }, 15);
        // 12-03 perf: the chat follows the music only through the beat (its signal bars and echo), in steps, so a new
        // snapshot with the same beat step leaves it alone; a new track (or the beat reaching another step) redraws it once
        RequireAppearance(renderer.Redraws == redraws, "new playing snapshot with the same beat step leaves the radio alone");
        surface.Draw(renderer, scene with { Music = music with { Version = music.Version + 2, Title = music.Title + " (2)" } }, 16);
        RequireAppearance(renderer.Redraws == redraws + 1, "a new track refreshes the radio once");
    }

    private static void CheckNightfallSidePlate(AppearanceSurface surface, OverlayVisorScene scene)
    {
        foreach (var id in new[] { "events", "chat" })
        {
            using var renderer = NightfallSideRenderer(surface, id);
            foreach (var opacity in new[] { 0f, 0.2f, 0.35f, 0.7f, 1f })
            {
                surface.DrawSettled(renderer, scene with { ModuleOpacity = NightfallSideOpacity(opacity) });
                var layer = AppearanceLayer(renderer, id);
                RequireAppearance(Get(layer, "DrawCamera") is OverlayVisorCamera { Depth: > 0 },
                    $"{id}: the side slab sees the camera used to compose its layer");
                var plate = new AppearanceLayerPixels(surface, layer, "HazeMask");
                var widths = (Dictionary<string, float>)Get(renderer, "_groupWidth")!;
                var (x, y) = plate.Point(id == "events" ? widths[id] - 70 : 100, 50);
                RequireAppearance(Math.Abs(plate.Alpha(x, y) - MathF.Round(255 * opacity)) <= 1,
                    $"{id}: thickness and tint preserve center opacity at {opacity:P0}, actual {plate.Alpha(x, y)}");
            }
        }
    }

    private static readonly Dictionary<string, string> NightfallEventsChatHashes = new(StringComparer.Ordinal)
    {
        ["event-trace"] = "5A5B8AA75B02331B8DD89046BD09C93B7D25FB0942B442D4C78A557A0A3A0553",
        ["event-decode"] = "9928026539149ED796AEBCBECF7F467C31E0FC58B6C9C8A674382B0047DA8E0E",
        ["event-steady"] = "BA9F68B47EC7C7B63EA61820A4D5A0EEB4F7946904847CA966B270E2C612A20F",
        ["event-roll"] = "B052B3118F3645ED998EAE99EEDD0AA878487CD9A9D85920EE309A3FF240AAA4",
        ["event-flat"] = "27D3DF2BA7C514980F34911C1774FE57B0DCD0A8E4293F2643AFB8D9A02DEC6A",
        ["event-spark"] = "14032D1BCC2B0F01642CB5F92183CDE95A9692FBDA21A567B2F8B871EA9BF863",
        ["event-chain"] = "8FCA2C09311DF4A0CBEA1663FBACDC3398151ADC693DDDA935757AA36299940F",
        ["event-chain-off"] = "AC25D5D3E0C72CBABAFA25D4A4C6F68D68E82CFDE579E6C27D161403735205BA",
        ["chat-strike"] = "7D1A80FBFCB5470CBF14B5ADA39DDDC044F6EC5EFE86AA6B1357542E2F45AE0A",
        ["chat-static"] = "48FB76D3F49F68DADEE68D577ED34EFA3D4E8DB25E76BC770EC7A9698EE9508B",
        ["chat-landing"] = "030BE0C95A5B2A03A96DF9FD68B297D425007F28573731B899E3B176C634ACE3",
        ["chat-steady"] = "06E573B8C396DA99B55153A663388958E829A89CF5D58F342B67DCE0AAE35D23",
        ["chat-two-arrivals"] = "5AAB4B146F1ABB5D2F3D13E5F3ECDB0B198B506CFC51325DEA7CE5D8A58952D1",
        ["event-background-00"] = "8D1F118E253C23089FDAA67230B5D46486F21A12A7D604B9AE937106AAB9BF1E",
        ["chat-background-00"] = "2877CD2037F7BC99D6E9006F4150DB9A8819BE729CDA6026EE62EEBCB688705B",
        ["event-background-20"] = "2524E9251D65EAFEB1DBB66B6680FE60C806E2DE3EA6AEBF90F2BCF2BD2CF82D",
        ["chat-background-20"] = "57C8E3B29C2C691AE279B0184BAAF474C488382B3C262128AF9AAB6C0A0FE313",
        ["event-background-35"] = "A59003457156AF8C303BB55EF70AF6F0DB58CE37DCEF1872E31C5DD8B87647E6",
        ["chat-background-35"] = "06E573B8C396DA99B55153A663388958E829A89CF5D58F342B67DCE0AAE35D23",
        ["event-background-70"] = "75E9BDE3D11D8D18985174C76A4FC982C60AF37AAA5F83F9E969846D4FFA82F5",
        ["chat-background-70"] = "145D95B8130C405284CF24D3FEE8A04F8994E423A1CB953BD2DD5A5AB1E15828",
        ["event-background-100"] = "C28E113F58733FF5DFCE3CA2D07A7ABF0770E548CD6C87C04DEE452158B7CDDA",
        ["chat-background-100"] = "A557511BAA1B7DA67E155DF84F1B3D7532B0E16E9D760A4A5395E9AF3A187D93",
    };

    private static void CheckNightfallEventsChatPictures(AppearanceSurface surface, OverlayVisorScene seed, bool update)
    {
        var output = Path.Combine(FindRepositoryRoot(), ".private-ops", "visor-goldens", "nightfall-events-chat");
        if (update) Directory.CreateDirectory(output);
        using var eventsRenderer = NightfallSideRenderer(surface, "events");
        using var chatRenderer = NightfallSideRenderer(surface, "chat");
        foreach (var (name, renderer, scene, now) in Frames())
        {
            surface.Draw(renderer, scene, now);
            var pixels = Pixels(surface.Context, surface.Bitmap);
            var hash = Convert.ToHexString(SHA256.HashData(pixels));
            var path = Path.Combine(output, name + ".png");
            if (update)
            {
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(BitmapSource.Create(AppearanceWidth, AppearanceHeight,
                    96, 96, PixelFormats.Bgra32, null, pixels, AppearanceWidth * 4)));
                using var file = File.Create(path);
                encoder.Save(file);
                Console.WriteLine($"GOLDEN {name} {hash}");
                continue;
            }
            if (File.Exists(path))
            {
                using var file = File.OpenRead(path);
                var image = BitmapDecoder.Create(file, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
                RequireAppearance(image.PixelWidth == AppearanceWidth && image.PixelHeight == AppearanceHeight, $"{name}: golden dimensions");
                var expected = new byte[pixels.Length];
                new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0).CopyPixels(expected, AppearanceWidth * 4, 0);
                RequireAppearance(expected.AsSpan().SequenceEqual(pixels), $"{name}: exact golden pixel match");
            }
            else if (Environment.GetEnvironmentVariable("STARBRIDGE_REQUIRE_PRIVATE_GOLDENS") == "1")
                throw new InvalidOperationException($"nightfall events/chat golden missing: {path}");
            else Console.WriteLine($"SKIP {name}: private reference PNG unavailable");
            RequireAppearance(NightfallEventsChatHashes.TryGetValue(name, out var expectedHash) && hash == expectedHash,
                $"{name}: pixel SHA-256 {hash} (expected {expectedHash})");
        }

        IEnumerable<(string Name, OverlayVisorRenderer Renderer, OverlayVisorScene Scene, double Now)> Frames()
        {
            var events = seed with { ShowChat = false, ModuleMotion = true, Music = NightfallTrack() };
            var chat = seed with { ShowEvents = false, ModuleMotion = true, Music = events.Music };
            foreach (var (name, reveal, leave) in new[]
                { ("event-trace", 0.17f, 0f), ("event-decode", 0.43f, 0f), ("event-steady", 1f, 0f),
                  ("event-roll", 1f, 0.55f), ("event-flat", 1f, 0.74f), ("event-spark", 1f, 0.94f) })
                yield return (name, eventsRenderer, events with { Events = [events.Events[0] with { Reveal = reveal, Leave = leave }] }, 10);
            yield return ("event-chain", eventsRenderer, events with { Events = [.. events.Events.Select(e => e with { Reveal = 0.29f })] }, 10);
            yield return ("event-chain-off", eventsRenderer, events with { Events = [.. events.Events.Select(e => e with { Leave = 0.78f })] }, 10);
            foreach (var (name, now) in new[] { ("chat-strike", 10.015), ("chat-static", 10.11), ("chat-landing", 10.396), ("chat-steady", 10.8) })
                yield return (name, chatRenderer, chat with { Chat = [.. chat.Chat.SkipLast(1), chat.Chat[^1] with { ArrivedAt = 10 }] }, now);
            yield return ("chat-two-arrivals", chatRenderer, chat with { Chat = [chat.Chat[0], chat.Chat[1] with { ArrivedAt = 10 }, chat.Chat[2] with { ArrivedAt = 10.2 }] }, 10.25);
            foreach (var (name, opacity) in new[] { ("00", 0f), ("20", 0.2f), ("35", 0.35f), ("70", 0.7f), ("100", 1f) })
            {
                yield return ($"event-background-{name}", eventsRenderer, events with { ModuleOpacity = NightfallSideOpacity(opacity) }, 12);
                yield return ($"chat-background-{name}", chatRenderer, chat with { ModuleOpacity = NightfallSideOpacity(opacity) }, 12);
            }
        }
    }
#endif
}
