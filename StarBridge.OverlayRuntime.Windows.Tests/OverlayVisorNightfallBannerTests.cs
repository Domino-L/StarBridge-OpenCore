using System.IO;
using System.Security.Cryptography;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private const int RallyFrameWidth = 1920, RallyFrameHeight = 1080;

    private static OverlayVisorScene NightfallRallyFixture()
    {
        var fixture = AppearanceFixture();
        return fixture with
        {
            Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3 },
            ShowNotice = true,
            NoticeTitle = "舰队召集",
            NoticeBody = "今晚八点，奥里森集合",
            NoticeTimer = "剩余 12 分钟",
            NoticeHint = "",
            NoticeExpiresAt = null,
            RallyBottom = false,
            ModuleMotion = true,
            OpenAt = double.NegativeInfinity,
            CloseAt = double.PositiveInfinity,
            Music = null,
        };
    }

    /// <summary>The recording's scene: the band over 夜幕之声's own members and two events, with music playing.</summary>
    private static OverlayVisorScene NightfallRallyShowcase() => NightfallRallyFixture() with
    {
        ShowEvents = true,
        EventsPlaced = true,
        Events =
        [
            new("航线已同步", "星桥小队进入同一分片", "21:04", 1, 1, Tone: OverlayVisorEventTone.SameServer),
            new("抵达轨道站", "目标地点已更新", "21:05", 1, 1, Tone: OverlayVisorEventTone.Place),
        ],
        Music = NightfallTrack(),
        NoticeHint = "星桥舰队",
    };

    internal static void RunNightfallBanner()
    {
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        var rally = NightfallRallyFixture();
        var empty = rally with { ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "" };
        using var renderer = NewRenderer();
        using var reference = NewRenderer();

        OverlayVisorRenderer NewRenderer() => new(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        byte[] Pixels() => ReadVisorPixels(surface.Context, surface.Bitmap, RallyFrameWidth, RallyFrameHeight);
        byte[] Frame(OverlayVisorRenderer target, OverlayVisorScene scene, double now)
        {
            surface.Draw(target, scene, now);
            return Pixels();
        }

        // Print same-machine digests so a baseline and candidate can be compared without GPU-dependent checked-in goldens.
        foreach (var appearance in new[] { OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate, OverlayVisorAppearance.Alternate2 })
        {
            using var legacy = NewRenderer();
            var scene = rally with { Style = rally.Style with { Appearance = appearance }, ShowTeam = false };
            surface.Draw(legacy, scene, 5);
            var pixels = Frame(legacy, scene, 10);
            RequireAppearance(pixels.Any(b => b != 0), $"rally baseline: {appearance} is visible");
            Console.WriteLine($"RALLY-BASELINE|{appearance}|{Convert.ToHexString(SHA256.HashData(pixels))}");
        }

#if STARBRIDGE_COMMERCIAL_APPEARANCES
        RequireAppearance(OverlayVisorRenderer.BandDisappearSeconds(OverlayVisorAppearance.Alternate3) == 0.50,
            "Nightfall rally: its standalone window uses the 500 ms band duration");
        var none = Frame(reference, empty, 5);
        RequireAppearance(none.Any(b => b != 0), "Nightfall fixture: members are visible with the rally absent");
        surface.Draw(renderer, empty, 5);
        surface.Draw(renderer, rally, 10);
        var (left, top) = renderer.Positions["top"];
        var g = OverlayVisorRenderer.Compact * rally.Style.SizeFactor;
        (int, int, int, int) Region(float x0, float y0, float x1, float y1) =>
            ((int)(left + x0 * g), (int)(top + y0 * g), (int)(left + x1 * g), (int)(top + y1 * g));
        // the band's parts in the notice layer's design units (NightfallVisorBanner: x 170..930, y 40..173)
        var band = Region(160, 30, 940, 186);
        var title = Region(190, 72, 560, 114);
        var detail = Region(190, 118, 700, 148);
        var timer = Region(782, 78, 910, 154);
        // The plate extends through both text regions. Count light pixels to distinguish the text from the plate.
        int Lights(byte[] frame, (int X0, int Y0, int X1, int Y1) area)
        {
            var count = 0;
            for (var y = area.Y0; y < area.Y1; y++)
            for (var x = area.X0; x < area.X1; x++)
            {
                var i = (y * RallyFrameWidth + x) * 4;
                if (frame[i + 1] > 100 && frame[i + 2] > 100) count++;
            }
            return count;
        }
        void SameOutsideBand(byte[] frame, string phase)
        {
            var (x0, y0, x1, y1) = band;
            var same = NightfallAreaSame(frame, none, (0, 0, RallyFrameWidth, y0)) &&
                NightfallAreaSame(frame, none, (0, y1, RallyFrameWidth, RallyFrameHeight)) &&
                NightfallAreaSame(frame, none, (0, y0, x0, y1)) &&
                NightfallAreaSame(frame, none, (x1, y0, RallyFrameWidth, y1));
            RequireAppearance(same, $"Nightfall rally: members and the rest of the frame stay identical during {phase}");
        }

        var sweep = Frame(renderer, rally, 10.16);
        RequireAppearance(!NightfallAreaSame(sweep, none, band) && Lights(sweep, title) == 0 && Lights(sweep, detail) == 0 &&
            renderer.Animating(10.16) && renderer.MotionFrameCap == 30, "Nightfall rally: the slab opens before the text, at the overlay cap");
        var entering = Frame(renderer, rally, 10.45);
        var settled = Frame(renderer, rally, 10.71);
        var enteringTitle = Lights(entering, title);
        var settledTitle = Lights(settled, title);
        RequireAppearance(enteringTitle > 0 && settledTitle > 0 && !NightfallAreaSame(entering, settled, title),
            $"Nightfall rally: the title decodes in ({enteringTitle} then {settledTitle} lit pixels)");
        var enteringTimer = Lights(entering, timer);
        var settledTimer = Lights(settled, timer);
        RequireAppearance(enteringTimer == 0 && settledTimer > 0 && Lights(settled, detail) > 0,
            $"Nightfall rally: the minutes light last (timer {enteringTimer} to {settledTimer})");
        RequireAppearance(!renderer.Animating(10.71) && renderer.MotionFrameCap == 0, "Nightfall rally: settled asks for no frames");
        SameOutsideBand(settled, "dwell");

        surface.Draw(renderer, empty, 15);
        var leaving = Frame(renderer, empty, 15.25);
        RequireAppearance(!NightfallAreaSame(leaving, none, band) && !NightfallAreaSame(leaving, settled, band) &&
            renderer.Animating(15.25) && renderer.MotionFrameCap == 30, "Nightfall rally: the band switches off like the event stack");
        SameOutsideBand(leaving, "rally end");
        var afterglow = Frame(renderer, empty, 15.36);
        RequireAppearance(!NightfallAreaSame(afterglow, none, band) && Lights(afterglow, detail) == 0,
            "Nightfall rally: the white-hot line outlasts the text");
        RequireAppearance(Frame(renderer, empty, 15.50).SequenceEqual(none) && !renderer.Animating(15.50) &&
            renderer.MotionFrameCap == 0, "Nightfall rally: after 500 ms only members remain");

        using var reduced = NewRenderer();
        surface.Draw(reduced, empty with { ModuleMotion = false }, 5);
        RequireAppearance(Frame(reduced, rally with { ModuleMotion = false }, 10).SequenceEqual(settled) &&
            !reduced.Animating(10) && reduced.MotionFrameCap == 0, "Nightfall rally: reduced motion shows the settled frame immediately");
        RequireAppearance(Frame(reduced, empty with { ModuleMotion = false }, 15).SequenceEqual(none) &&
            !reduced.Animating(15), "Nightfall rally: reduced motion removes the band immediately");
#else
        RequireAppearance(OverlayVisorRenderer.BandDisappearSeconds(OverlayVisorAppearance.Alternate3) == 0,
            "public Nightfall: no commercial band disappear");
        var still = rally with { ModuleMotion = false };
        var defaultLook = still with { Style = still.Style with { Appearance = OverlayVisorAppearance.Default } };
        RequireAppearance(Frame(renderer, still, 10).SequenceEqual(Frame(reference, defaultLook, 10)),
            "public Nightfall: Alternate3 uses the default rally pixels");
#endif
    }

    private static bool NightfallAreaSame(byte[] first, byte[] second, (int X0, int Y0, int X1, int Y1) area)
    {
        var count = (area.X1 - area.X0) * 4;
        for (var y = area.Y0; y < area.Y1; y++)
        {
            var start = (y * RallyFrameWidth + area.X0) * 4;
            if (!first.AsSpan(start, count).SequenceEqual(second.AsSpan(start, count))) return false;
        }
        return true;
    }

    internal static void NightfallRallyFrames(string output, string? backdrop)
    {
        if (!OverlayVisorRenderer.HasOwnBandDisappear(OverlayVisorAppearance.Alternate3))
            throw new InvalidOperationException("Nightfall rally recording requires the commercial appearance.");
        if (backdrop is not null)
        {
            if (!File.Exists(backdrop)) throw new FileNotFoundException("Supply a local background image.", backdrop);
            backdrop = Path.GetFullPath(backdrop);
        }
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var rally = NightfallRallyShowcase();
        var empty = rally with { ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "" };
        var index = 0;
        void Draw(OverlayVisorRenderer target, OverlayVisorScene scene, double time, string name) =>
            Capture(target, scene, time, name, null);
        void Capture(OverlayVisorRenderer target, OverlayVisorScene scene, double time, string name, string? key)
        {
            surface.Draw(target, scene, time);
            var path = Path.Combine(output, name + ".png");
            Save(surface.Context, surface.Bitmap, backdrop, RallyFrameWidth, RallyFrameHeight, path, forcePng: true);
            if (key is not null) File.Copy(path, Path.Combine(output, key + ".png"), overwrite: true);
        }

        surface.Draw(renderer, empty, 5);
        // one continuous 60 fps clock: opening, three seconds settled, the rally ending
        for (var n = 0; n <= 240; n++)
            Capture(renderer, rally, 10 + n / 60.0, $"seq-{index++:0000}", n == 27 ? "key-appear-mid" : n == 60 ? "key-settled" : null);
        for (var n = 1; n <= 48; n++)
            Capture(renderer, empty, 14 + n / 60.0, $"seq-{index++:0000}", n == 18 ? "key-disappear-mid" : null);

        using var reduced = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(reduced, empty with { ModuleMotion = false }, 5);
        Capture(reduced, rally with { ModuleMotion = false }, 10, "reduced-0000", "key-reduced");
        Draw(reduced, empty with { ModuleMotion = false }, 14, "reduced-0001");
        Console.WriteLine($"PASS|nightfall-rally-frames|{index} sequence frames, 2 reduced frames, 4 key frames");
    }
}
