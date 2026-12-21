using StarBridge.Core.Overlay;
using System.Collections.Immutable;
using System.IO;
using System.Numerics;
using System.Security.Cryptography;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunNightfallMembers(bool updateGoldens = false)
    {
        using var surface = new AppearanceSurface();
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        var seed = NightfallFixture();
        RunVisorCheck("nightfall team dispatch", () =>
        {
            RequireAppearance(OverlayVisorDraw.DescribeModule(seed, "team", AppearanceTime) is
                { Group: "team", ComposeMotion: false, RefreshAt: null }, "nightfall team chrome is snapshot driven");
            // the top carries 夜幕之声's chrome only for a rally band (D448); other notices keep the default look
            RequireAppearance(OverlayVisorDraw.DescribeModule(seed with { NoticeIsRally = false }, "top", AppearanceTime) is null &&
                OverlayVisorDraw.DescribeModule(seed with { NoticeIsRally = true }, "top", AppearanceTime) is { Code: OverlayVisorDraw.NightfallBandCode },
                "nightfall top has chrome only for a rally band");
        });
        RunVisorCheck("nightfall plate pixel alpha", () => CheckNightfallPlate(surface, seed));
        RunVisorCheck("nightfall first-frame and moved camera", () => CheckNightfallCamera(surface, seed));
        RunVisorCheck("nightfall bloom composites", () => CheckNightfallBloom(surface, seed));
        RunVisorCheck("nightfall snapshot invalidation", () => CheckNightfallSnapshots(surface, seed));
        RunVisorCheck("nightfall goldens", () => CheckNightfallPictures(surface, seed, updateGoldens));
        RunVisorCheck("nightfall adaptive members width", () => CheckNightfallAutoWidth(surface));
#else
        CheckNightfallFallsBack(surface);
#endif
    }

    // shared with the banner tests and the motion frames, which also build in the default (non-commercial) set
    private static OverlayVisorMusic NightfallTrack()
    {
        var pixels = new byte[128 * 128 * 4];
        for (var y = 0; y < 128; y++)
        for (var x = 0; x < 128; x++)
        {
            var i = (y * 128 + x) * 4;
            pixels[i] = (byte)(x > y ? 231 : 54);
            pixels[i + 1] = (byte)(60 + x);
            pixels[i + 2] = (byte)(y > 64 ? 235 : 60);
            pixels[i + 3] = 255;
        }
        return Playing(31, title: "远航序曲 · Midnight Over the Outer Stations") with
        {
            Position = TimeSpan.FromSeconds(14.4), Duration = TimeSpan.FromSeconds(190), AnimationTime = TimeSpan.FromSeconds(8.6),
            Cover = [.. pixels], CoverRevision = 1, AnalysisFormat = (24000, 2, 32),
            Bands = [.. Enumerable.Range(0, 24).Select(i => (0.45f + 0.38f * MathF.Sin(i * 0.59f)) * (1 - 0.021f * i))],
            BandPeaks = [.. Enumerable.Range(0, 24).Select(i => 0.86f - 0.022f * i)],
            SpectrumHistory = [.. Enumerable.Range(0, 6).Select(row => Enumerable.Range(0, 24)
                .Select(i => (0.46f + 0.4f * MathF.Sin(i * 0.48f + row * 0.69f)) * (0.55f + 0.075f * row))
                .ToImmutableArray())],
            LevelHistory = [.. Enumerable.Range(0, 90).Select(i => 0.45f + 0.36f * MathF.Sin(i * 0.21f))],
            Waveform = [.. Enumerable.Range(0, 96).Select(i => MathF.Sin(i * 0.72f) * (0.6f + 0.3f * MathF.Cos(i * 0.22f)))],
            LeftLevel = 0.64f, RightLevel = 0.79f, LeftPeak = 0.81f, RightPeak = 0.92f,
            RecentBeats = [(0.46, 0.75f), (0.19, 0.65f), (0.07, 0.91f)], BeatCount = 12,
        };
    }

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static OverlayVisorScene NightfallFixture()
    {
        var fixture = AppearanceFixture();
        return fixture with
        {
            Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3, Tilt = 15, Distance = 1000 },
            ShowTeam = true, ShowChat = false, ShowEvents = false, ShowNotice = false, DirectMessage = null,
            ModuleMotion = false, OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
            MembersWidth = 400, MembersAutoWidth = false,
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = new(1, 0.35f, 1) },
            Music = NightfallTrack(),
        };
    }


    private static OverlayVisorRenderer NightfallRenderer(AppearanceSurface surface, NightfallVisorOptions? options = null) =>
        new(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "team", NightfallOptions = options ?? new() };

    private static OverlayVisorScene NightfallBackground(OverlayVisorScene scene, float opacity) =>
        scene with { ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = new(1, opacity, 1) } };

    private static OverlayVisorScene NightfallSide(OverlayVisorScene scene, string slot) =>
        scene with { Spots = new Dictionary<string, OverlayVisorSpot>(scene.Spots) { ["team"] = OverlayVisorSpot.At(slot) } };

    private static void CheckNightfallPlate(AppearanceSurface surface, OverlayVisorScene scene)
    {
        using var renderer = NightfallRenderer(surface);
        foreach (var (opacity, name) in new[] { (0f, "0"), (0.35f, "35"), (1f, "100") })
        {
            surface.DrawSettled(renderer, NightfallBackground(scene, opacity));
            var layer = AppearanceLayer(renderer, "team");
            var plate = new AppearanceLayerPixels(surface, layer, "HazeMask");
            var (x, y) = plate.Point(scene.MembersWidth / 2, 28);
            RequireAppearance(Math.Abs(plate.Alpha(x, y) - MathF.Round(opacity * 255)) <= 1,
                $"nightfall plate uses {name}% background opacity");
        }
    }

    private static void CheckNightfallCamera(AppearanceSurface surface, OverlayVisorScene scene)
    {
        using var renderer = NightfallRenderer(surface);
        OverlayVisorCamera Camera(string side, double time)
        {
            surface.Draw(renderer, NightfallSide(scene, side), time);
            var layer = AppearanceLayer(renderer, "team");
            var camera = (OverlayVisorCamera?)Get(layer, "DrawCamera");
            RequireAppearance(camera is { Depth: > 0 }, $"{side} chrome gets its camera on its first frame");
            var drawn = camera!.Value;
            RequireAppearance(drawn.Depth == (float)Get(layer, "ProjDepth")! &&
                              drawn.OriginX == (float)Get(layer, "ProjOx")! &&
                              drawn.OriginY == (float)Get(layer, "ProjOy")! &&
                              drawn.Hinge == (float)Get(layer, "ProjHinge")! &&
                              drawn.RotationDegrees == (float)Get(layer, "ProjRot")!,
                $"{side} draws with the camera used for composition");
            return drawn;
        }

        var first = Camera("L-top", 10);
        var before = renderer.Redraws;
        var moved = Camera("L-bottom", 11);
        RequireAppearance(first.OriginY != moved.OriginY && renderer.Redraws > before,
            "moving vertically redraws chrome at the new camera even with the same content");
        var mirrored = Camera("R-top", 12);
        RequireAppearance(first.RotationDegrees == -mirrored.RotationDegrees,
            "the shared camera mirrors the side turn");
    }

    private static void CheckNightfallBloom(AppearanceSurface surface, OverlayVisorScene scene)
    {
        scene = NightfallBackground(scene, 0);
        using var zero = NightfallRenderer(surface, new(Bloom: 0));
        surface.DrawSettled(zero, scene);
        var layer = AppearanceLayer(zero, "team");
        var shapes = new AppearanceLayerPixels(surface, layer, "Shapes").Raw;
        var noBloom = new AppearanceLayerPixels(surface, layer, "Combined").Raw;
        RequireAppearance(shapes.AsSpan().SequenceEqual(noBloom),
            "zero bloom copies the unlit shape layer pixel for pixel on a clear plate");

        using var glow = NightfallRenderer(surface, new(Bloom: 0.8f));
        surface.DrawSettled(glow, scene);
        var lit = new AppearanceLayerPixels(surface, AppearanceLayer(glow, "team"), "Combined").Raw;
        static long Brightness(byte[] pixels)
        {
            long sum = 0;
            for (var i = 0; i < pixels.Length; i += 4) sum += pixels[i] + pixels[i + 1] + pixels[i + 2];
            return sum;
        }
        RequireAppearance(Brightness(lit) > Brightness(noBloom), "positive bloom increases light in the shape composite");
    }

    private static void CheckNightfallSnapshots(AppearanceSurface surface, OverlayVisorScene scene)
    {
        using var renderer = NightfallRenderer(surface);
        surface.Draw(renderer, scene, 10);
        var before = renderer.Redraws;
        surface.Draw(renderer, scene, 20);
        RequireAppearance(renderer.Redraws == before, "identical music snapshot leaves the cached layer alone");
        var music = scene.Music!;
        var musicBefore = renderer.MusicFrames;
        surface.Draw(renderer, scene with { Music = music with { Version = music.Version + 1 } }, 21);
        // 12-03 perf: a new playing snapshot redraws only the moving parts over the cached static layer (one music frame);
        // the static layer redraws only when what it shows of the music changes (the track, playing, the beat in steps)
        RequireAppearance(renderer.Redraws == before && renderer.MusicFrames == musicBefore + 1,
            "new music snapshot refreshes the team layer once");
        foreach (var still in new[] { scene with { Music = null }, scene with { Music = music with { Version = 35, IsPaused = true } } })
        {
            surface.Draw(renderer, still, 22);
            before = renderer.Redraws;
            var next = still.Music is { } paused ? paused with { Version = paused.Version + 1 } : new OverlayVisorMusic { Version = 40 };
            surface.Draw(renderer, still with { Music = next }, 24);
            RequireAppearance(renderer.Redraws == before && renderer.NextRefreshAt is null,
                $"{(still.Music is null ? "no media" : "paused")} reuses its still frame and schedules no wake");
        }
    }

    private const string NightfallGoldensDirectory = ".private-ops/visor-goldens/nightfall-members";

    private static readonly IReadOnlyDictionary<string, string> NightfallGoldenSha256 = new Dictionary<string, string>(StringComparer.Ordinal)
    {
        ["background-00"] = "0BA00D54120D629814864B8D8349B85723B83C0C54C58E4153A0A96056A9CE80",
        ["background-100"] = "031C02CAD7F9063BDED6670F051158B580E02E08725EAE67008EAEEAE288C9F2",
        ["bpm-estimating"] = "E922D94F928A23519C99EFD660B9E877DD59A9C9CAAEA20F51535F8F37CEB3E1",
        ["bpm-locked"] = "328013EEF38E07AFD636B03F200421D6A7E4E598595BA6C0430EBCCA51B2A8C4",
        ["bpm-two-digits"] = "8C5A77415EAF479932F5659989EF8E09A36CAF7B223F27C97746CA09AB6D805D",
        ["bpm-unstable"] = "B71EB1D8051A9D905475E8734901F28BED89D0C5F39D813024A6728980F9DE95",
        ["game-sound"] = "8AD8E6C6E3870E986ED29C0AFF0AF7B9F7B513BF581A22DB09E7561C7C1B0884",
        ["hologram-above"] = "DBF7A30CF6E98199C689ADE06FFF303A8772AB36E7EC0280D9C2421A3AAEA836",
        ["hologram-below"] = "7384D047FAA43F9278597DE68C0C8B4CD9DB420D79C8A9B04862EBD6AF0BED37",
        ["left-dark-playing"] = "4EFCDC0690C5D7CAC99EEF89A8514D4FF92B35329F1E2B4716FE9B5B8FA7659A",
        ["left-light-playing"] = "EA1A05A7992469D1224B282E3BB143C4BF9BC6965AA312506687305E45ECEE46",
        ["lightbox-2"] = "84D02136FE4690C350BFFCC0813E287C9466C7335D576822FC20F338629DD1AB",
        ["lightbox-3"] = "F05380A5C462795B9EEE3834EE94F499CCDECCD4171F93326783A5DF9FE98948",
        ["lightbox-4"] = "30A614A06555A916C67DDFD80808A5EF5AE9C158B69657BF782647CBBC844A45",
        ["lightbox-7"] = "DC1BEC05A3F593472999D14B8589BFFABDEF0B48A316CE5C2E7BC97A17170B70",
        ["lightbox-8"] = "9BF6DA2D9F5B5EFDCFAF9A7F4279F77512D3D955A91CCA10275E946A895CAD1D",
        ["no-media"] = "27075B74788A67767E1FAE4B11BD03C54E1B4559D7A767C1A3E612AC1A51065D",
        ["paused"] = "8DEEFAD380DC976C5D3B1C27804529D7ED402DC6D7A2F2E572A1F594C8521A51",
        ["right-dark-playing"] = "D377964861BE66541BCE30ECF12F1C9D3689BC1AE6B14F617D77301A7FAED11B",
    };

    private static void CheckNightfallPictures(AppearanceSurface surface, OverlayVisorScene seed, bool updateGoldens)
    {
        var directory = Path.Combine(FindRepositoryRoot(), NightfallGoldensDirectory);
        string GoldenPath(string name) => Path.Combine(directory, name + ".png");
        var missing = new HashSet<string>(StringComparer.Ordinal);
        if (updateGoldens)
        {
            Directory.CreateDirectory(directory);
        }
        else
        {
            missing.UnionWith(NightfallGoldenSha256.Keys.Where(name => !File.Exists(GoldenPath(name))));
            if (missing.Count > 0)
            {
                if (Environment.GetEnvironmentVariable("STARBRIDGE_REQUIRE_PRIVATE_GOLDENS") == "1")
                    throw new InvalidOperationException(
                        $"nightfall member goldens missing in {NightfallGoldensDirectory}: {string.Join(", ", missing.Select(name => name + ".png"))}");
                Console.WriteLine($"SKIP nightfall member goldens: private goldens not staged ({NightfallGoldensDirectory})");
            }
        }
        seed = NightfallSide(seed, "L-top");
        var hashes = new HashSet<string>(StringComparer.Ordinal);
        void Picture(string name, OverlayVisorScene scene, NightfallVisorOptions options, byte background, bool onRight = false)
        {
            using var renderer = NightfallRenderer(surface, options);
            surface.DrawSettled(renderer, scene);
            var pixels = Pixels(surface.Context, surface.Bitmap);
            int left = 0, right = 0, yellow = 0, cyan = 0;
            for (var i = 0; i < pixels.Length; i += 4)
            {
                var alpha = pixels[i + 3];
                if (alpha < 140) continue;
                if ((i / 4) % AppearanceWidth < AppearanceWidth / 2) left++;
                else right++;
                if (pixels[i + 2] > pixels[i] + 45 && pixels[i + 1] > pixels[i] + 30) yellow++;
                if (pixels[i] > pixels[i + 2] + 35 && pixels[i + 1] > pixels[i + 2] + 35) cyan++;
            }
            RequireAppearance(onRight ? right > left * 4 : left > right * 4,
                $"{name}: chrome is visible on the anchored side");
            if (scene.Music is null)
                RequireAppearance(yellow < 30, $"{name}: the skeleton is dim with no signal");
            else
                RequireAppearance(yellow > 30 && cyan > 30, $"{name}: yellow and cyan chrome are visible");
            for (var i = 0; i < pixels.Length; i += 4)
            {
                var remaining = (background * (255 - pixels[i + 3]) + 127) / 255;
                for (var c = 0; c < 3; c++) pixels[i + c] = (byte)Math.Min(255, pixels[i + c] + remaining);
                pixels[i + 3] = 255;
            }
            RequireAppearance(hashes.Add(Convert.ToHexString(SHA256.HashData(pixels))), $"{name}: unique rendered case");
            var path = GoldenPath(name);
            if (updateGoldens)
            {
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(BitmapSource.Create(AppearanceWidth, AppearanceHeight,
                    96, 96, PixelFormats.Bgra32, null, pixels, AppearanceWidth * 4)));
                using (var file = File.Create(path)) encoder.Save(file);
                using var updated = File.OpenRead(path);
                Console.WriteLine($"{name}.png SHA-256 {Convert.ToHexString(SHA256.HashData(updated))}");
                return;
            }

            var pinnedHash = NightfallGoldenSha256[name];
            if (missing.Contains(name)) return;
            using var golden = File.OpenRead(path);
            var actualHash = Convert.ToHexString(SHA256.HashData(golden));
            RequireAppearance(actualHash == pinnedHash, $"{name}: golden SHA-256 matches the pin (actual {actualHash}, expected {pinnedHash})");
            golden.Position = 0;
            var frame = BitmapDecoder.Create(golden, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
            RequireAppearance(frame.PixelWidth == AppearanceWidth && frame.PixelHeight == AppearanceHeight,
                $"{name}: golden dimensions");
            var expected = new byte[pixels.Length];
            new FormatConvertedBitmap(frame, PixelFormats.Bgra32, null, 0).CopyPixels(
                expected, AppearanceWidth * 4, 0);
            var differences = 0;
            for (var i = 0; i < expected.Length; i += 4)
                if (Math.Abs(expected[i] - pixels[i]) > 2 ||
                    Math.Abs(expected[i + 1] - pixels[i + 1]) > 2 ||
                    Math.Abs(expected[i + 2] - pixels[i + 2]) > 2 ||
                    expected[i + 3] != pixels[i + 3]) differences++;
            RequireAppearance(differences == 0, $"{name}: {differences} pixels outside the 2-level RGB tolerance");
        }

        Picture("left-dark-playing", seed, new(), 16);
        Picture("left-light-playing", seed, new(), 221);
        Picture("right-dark-playing", NightfallSide(seed, "R-top"), new(), 16, onRight: true);
        Picture("no-media", seed with { Music = null }, new(), 16);
        Picture("paused", seed with { Music = seed.Music! with { IsPaused = true } }, new(), 16);
        Picture("game-sound", seed with { Music = seed.Music! with { HasMedia = false, IsGameAudio = true } }, new(), 16);
        foreach (var slot in Enum.GetValues<NightfallLightbox>().Where(slot => slot != NightfallLightbox.Stereo))
            Picture($"lightbox-{(int)slot}", seed, new(Lightbox: slot), 16);
        Picture("hologram-above", seed, new(Hologram: NightfallHologram.Above), 16);
        Picture("hologram-below", seed, new(Hologram: NightfallHologram.Below), 16);
        Picture("background-00", NightfallBackground(seed, 0), new(), 221);
        Picture("background-100", NightfallBackground(seed, 1), new(), 221);
        // 12-03 D538/D560: locked, two digits (no leading zero), unstable (dimmed number), estimating (half lit); no estimate yet (dashes) is the base playing case
        Picture("bpm-locked", seed with { Music = seed.Music! with { Tempo = 128, TempoState = OverlayTempoState.Locked } }, new(), 16);
        Picture("bpm-two-digits", seed with { Music = seed.Music! with { Tempo = 96, TempoState = OverlayTempoState.Locked } }, new(), 16);
        Picture("bpm-unstable", seed with { Music = seed.Music! with { Tempo = 124, TempoState = OverlayTempoState.Unstable } }, new(), 16);
        Picture("bpm-estimating", seed with { Music = seed.Music! with { Tempo = 118, TempoState = OverlayTempoState.Estimating } }, new(), 16);

        // 12-03 review: one renderer across tempo changes must redraw the cached static readout, so each
        // frame equals a fresh renderer's frame for the same scene.
        {
            var locked = seed with { Music = seed.Music! with { Tempo = 128, TempoState = OverlayTempoState.Locked } };
            var twoDigits = seed with { Music = seed.Music! with { Tempo = 96, TempoState = OverlayTempoState.Locked } };
            var unstable = seed with { Music = seed.Music! with { Tempo = 96, TempoState = OverlayTempoState.Unstable } };
            byte[] Frame(OverlayVisorRenderer renderer, OverlayVisorScene scene)
            {
                surface.DrawSettled(renderer, scene);
                return Pixels(surface.Context, surface.Bitmap);
            }
            using var shared = NightfallRenderer(surface, new());
            Frame(shared, locked);
            foreach (var (label, scene) in new[] { ("96 after 128", twoDigits), ("unstable after locked", unstable) })
            {
                var reused = Frame(shared, scene);
                using var fresh = NightfallRenderer(surface, new());
                // 0.7.4.2 (调度 12-10, only this check): a reused renderer recomputes its retained bloom/blur chain
                // (OverlayVisorRenderer.cs:957-963) only over the invalidated area, a fresh one over the whole frame;
                // once the stereo meter's top cells light, the bloom reaching the head clamp's edge rounds 1 level
                // apart (7 pixels). The 4614d7018 meter fails the same way with the fixture levels at 0.90/0.95.
                // Evidence: release-074/nightfall-vu-0742/STATIC-LAYER-1LSB.md. Still red on any difference of 2+
                // or on more than 64 differing pixels, so a stale readout still fails.
                var freshFrame = Frame(fresh, scene);
                var (differing, largest) = (0, 0);
                for (var px = 0; px < reused.Length; px += 4)
                {
                    var worst = 0;
                    for (var c = 0; c < 4; c++) worst = Math.Max(worst, Math.Abs(reused[px + c] - freshFrame[px + c]));
                    if (worst == 0) continue;
                    differing++;
                    largest = Math.Max(largest, worst);
                }
                RequireAppearance(largest <= 1 && differing <= 64,
                    $"bpm static layer: {label} matches a fresh render (differing pixels {differing}, largest {largest})");
            }
        }
    }
#endif
}
