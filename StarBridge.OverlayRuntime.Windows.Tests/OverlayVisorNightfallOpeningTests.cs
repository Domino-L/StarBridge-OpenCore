using System.IO;

namespace StarBridge.Desktop.Tests;

/// <summary>N6: 夜幕之声's own opening and closing, drawn by the real renderer.</summary>
internal static partial class OverlayVisorTests
{
    /// <summary>The opening's scene: members, two events and chat, with music playing and no rally.</summary>
    private static OverlayVisorScene NightfallOpeningScene() => NightfallRallyShowcase() with
    {
        ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "",
        ShowChat = true, ChatPlaced = true, ChatPlate = true, ChatTitle = "组织聊天",
        Chat = [new("Aster", "收到。", 1), new("Vega", "准备出发。", 1), new("Draco", "货舱满了，先回罗威尔卸货", 1)],
    };

    internal static void RunNightfallOpening()
    {
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        var scene = NightfallOpeningScene();
        byte[] Frame(OverlayVisorRenderer r, OverlayVisorScene s, double now)
        {
            surface.Draw(r, s, now);
            return ReadVisorPixels(surface.Context, surface.Bitmap, RallyFrameWidth, RallyFrameHeight);
        }
        OverlayVisorRenderer New() => new(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        RequireAppearance(OverlayVisorRenderer.HasExactTransition(OverlayVisorAppearance.Alternate3),
            "Nightfall opening: 夜幕之声 has its own 1.5 s opening");
        using var settledRenderer = New();
        var settled = Frame(settledRenderer, scene, 10);
        using var renderer = New();
        var opening = scene with { OpenAt = 10 };
        var first = Frame(renderer, opening, 10.0);
        RequireAppearance(first.SequenceEqual(Frame(New(), scene with { ShowTeam = false, ShowEvents = false, ShowChat = false }, 10)),
            "Nightfall opening: nothing of the modules shows at its first moment");
        var surge = Frame(renderer, opening, 10.2);
        RequireAppearance(!surge.SequenceEqual(first) && !surge.SequenceEqual(settled) && renderer.Animating(10.2),
            "Nightfall opening: the surge and the stutter are under way at 0.2 s");
        var rising = Frame(renderer, opening, 10.9);
        RequireAppearance(!rising.SequenceEqual(settled), "Nightfall opening: the hologram and words are still coming in at 0.9 s");
        var done = Frame(renderer, opening, 11.6);
        RequireAppearance(done.SequenceEqual(settled), "Nightfall opening: after 1.5 s the frame is the settled one");
        using var reduced = New();
        RequireAppearance(Frame(reduced, opening with { ModuleMotion = false }, 10.2).SequenceEqual(Frame(New(), scene with { ModuleMotion = false }, 10.2)),
            "Nightfall opening: reduced motion shows the settled modules at once");
        using var closer = New();
        Frame(closer, scene, 10);
        var closing = Frame(closer, scene with { CloseAt = 12 }, 12.1);
        RequireAppearance(!closing.SequenceEqual(settled), "Nightfall closing: the modules stutter off");
#else
        using var plain = New();
        RequireAppearance(!OverlayVisorRenderer.HasExactTransition(OverlayVisorAppearance.Alternate3),
            "public Nightfall: no opening of its own");
        _ = Frame(plain, scene, 10);
#endif
    }

    /// <summary>--nightfall-opening-frames &lt;out&gt; [backdrop]: the opening and the closing at 60 fps, 1920x1080.</summary>
    internal static void NightfallOpeningFrames(string output, string? backdrop)
    {
        if (backdrop is not null) backdrop = Path.GetFullPath(backdrop);
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var scene = NightfallOpeningScene();
        var index = 0;
        void Capture(OverlayVisorScene s, double time, string? key)
        {
            surface.Draw(renderer, s, time);
            var path = Path.Combine(output, $"seq-{index++:0000}.png");
            Save(surface.Context, surface.Bitmap, backdrop, RallyFrameWidth, RallyFrameHeight, path, forcePng: true);
            if (key is not null) File.Copy(path, Path.Combine(output, key + ".png"), overwrite: true);
        }
        for (var n = 0; n <= 150; n++)
            Capture(scene with { OpenAt = 10 }, 10 + n / 60.0, n switch { 12 => "key-surge", 30 => "key-flicker", 54 => "key-rise", 90 => "key-decode", 150 => "key-settled", _ => null });
        for (var n = 0; n <= 24; n++)
            Capture(scene with { CloseAt = 13 }, 13 + n / 60.0, n == 8 ? "key-closing" : null);
        Console.WriteLine($"PASS|nightfall-opening-frames|{index} frames");
    }
}
