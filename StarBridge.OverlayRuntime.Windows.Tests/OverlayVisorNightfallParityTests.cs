#if STARBRIDGE_COMMERCIAL_APPEARANCES
using System.IO;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    /// <summary>Offline report only: SAME is an observation, not an assertion failure.</summary>
    internal static void NightfallParity(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        var fixture = NightfallFixture();
        // The shared fixture has three members and two chat lines. Repeat its synthetic content
        // to exercise four members and five chat rows without depending on any live source.
        var members = Enumerable.Range(0, 4).Select(i => fixture.Members[i % fixture.Members.Count]).ToArray();
        var scene = fixture with
        {
            Members = members, TeamCount = "共 4 人",
            ShowTeam = true, ShowEvents = true, ShowChat = true,
            EventsPlaced = true, ChatPlaced = true,
            MembersAutoWidth = true, EventsAutoWidth = true, ChatAutoWidth = true,
            EventsCount = 3, Events = [.. fixture.Events.Take(3)],
            ChatCount = 5, Chat = [.. Enumerable.Range(0, 5).Select(i => fixture.Chat[i % fixture.Chat.Count])],
            Opacity = 1, ModuleOpacity = ParityOpacity(1, 1, 1),
            Style = fixture.Style with { SizeFactor = 1 },
        };

        foreach (var count in new[] { 1, 2, 4 })
        {
            var input = scene with { Members = members[..count], TeamCount = $"共 {count} 人" };
            string Widths(OverlayVisorAppearance appearance, string label)
            {
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
                SettleParity(surface, renderer, input with { Style = input.Style with { Appearance = appearance } });
                if (count != 2)
                    Save(surface.Context, surface.Bitmap, null, RallyFrameWidth, RallyFrameHeight,
                        Path.Combine(output, $"width-{label}-members{count}.png"), forcePng: true);
                return FormattableString.Invariant($"team={renderer.TeamWidth:F2} events={renderer.GroupWidths["events"]:F2} chat={renderer.GroupWidths["chat"]:F2}");
            }
            var visor = Widths(OverlayVisorAppearance.Default, "visor");
            var nightfall = Widths(OverlayVisorAppearance.Alternate3, "nightfall");
            Console.WriteLine($"WIDTH|members{count}|visor {visor}|nightfall {nightfall}");
        }

        // Size is projected from the settings enum into Style.SizeFactor (FromSettings).
        // Counts also limit the already-projected row lists, as the desktop scene producer does.
        var settings = new (string Name, OverlayVisorScene Before, OverlayVisorScene After, string[] Modules, bool Alpha)[]
        {
            ("size-l", scene, scene with { Style = scene.Style with { SizeFactor = 1.36f } }, ["team", "events", "chat"], false),
            ("size-s", scene, scene with { Style = scene.Style with { SizeFactor = 0.86f } }, ["team", "events", "chat"], false),
            ("members-width", scene with { MembersAutoWidth = false, MembersWidth = 300 },
                scene with { MembersAutoWidth = false, MembersWidth = 420 }, ["team"], false),
            ("opacity", scene, scene with { Opacity = 0.5f }, ["team", "events", "chat"], true),
            ("text-opacity", scene, scene with { ModuleOpacity = ParityOpacity(0.4f, 1, 1) }, ["team", "events", "chat"], true),
            ("background-opacity", scene, scene with { ModuleOpacity = ParityOpacity(1, 0.2f, 1) }, ["team", "events", "chat"], true),
            ("decoration-opacity", scene, scene with { ModuleOpacity = ParityOpacity(1, 1, 0.3f) }, ["team", "events", "chat"], true),
            ("hide-members", scene, scene with { ShowTeam = false }, ["team"], false),
            ("hide-events", scene, scene with { ShowEvents = false }, ["events"], false),
            ("hide-chat", scene, scene with { ShowChat = false }, ["chat"], false),
            ("events-count", scene, scene with { EventsCount = 1, Events = [.. scene.Events.Take(1)] }, ["events"], false),
            ("chat-count", scene, scene with { ChatCount = 2, Chat = [.. scene.Chat.TakeLast(2)] }, ["chat"], false),
        };
        var missed = new List<string>();
        foreach (var setting in settings)
        {
            string Compare(OverlayVisorAppearance appearance, bool pictures)
            {
                var before = CaptureParity(surface, setting.Before, appearance, setting.Modules,
                    pictures ? Path.Combine(output, $"set-{setting.Name}-a.png") : null);
                var after = CaptureParity(surface, setting.After, appearance, setting.Modules,
                    pictures ? Path.Combine(output, $"set-{setting.Name}-b.png") : null);
                var changed = false;
                var metrics = new List<string>();
                foreach (var module in setting.Modules)
                {
                    var a = before[module];
                    var b = after[module];
                    if (setting.Alpha)
                    {
                        // Same spatial denominator for both frames: transparent margins inside the
                        // union of this isolated module's bounds count as zero. Never use backdrop alpha.
                        var area = ParityUnionArea(a, b);
                        var meanA = area == 0 ? 0 : a.AlphaSum / (255.0 * area);
                        var meanB = area == 0 ? 0 : b.AlphaSum / (255.0 * area);
                        changed |= a.AlphaSum != b.AlphaSum;
                        metrics.Add(FormattableString.Invariant($"{module} mean-alpha={meanA:F6}->{meanB:F6}"));
                    }
                    else
                    {
                        changed |= (a.X, a.Y, a.Width, a.Height) != (b.X, b.Y, b.Width, b.Height);
                        metrics.Add($"{module} bbox={a.Bounds}->{b.Bounds}");
                    }
                }
                return $"{(changed ? "changed" : "SAME")} ({string.Join("; ", metrics)})";
            }
            var visor = Compare(OverlayVisorAppearance.Default, false);
            var nightfall = Compare(OverlayVisorAppearance.Alternate3, true);
            Console.WriteLine($"SETTING|{setting.Name}|visor={visor}|nightfall={nightfall}");
            // a setting the Visor follows must move Nightfall too (12-05 review P2: SAME used to pass)
            if (visor.StartsWith("changed", StringComparison.Ordinal) && !nightfall.StartsWith("changed", StringComparison.Ordinal))
                missed.Add(setting.Name);
        }
        if (missed.Count > 0)
            throw new InvalidOperationException($"FAIL|nightfall-parity|Nightfall ignores: {string.Join(", ", missed)}");
        Console.WriteLine($"PASS|nightfall-parity|{settings.Length} settings");
    }

    private static Dictionary<string, OverlayVisorModuleOpacity> ParityOpacity(float text, float background, float decoration) =>
        new() { ["team"] = new(text, background, decoration), ["events"] = new(text, background, decoration),
            ["chat"] = new(text, background, decoration) };

    private static void SettleParity(AppearanceSurface surface, OverlayVisorRenderer renderer, OverlayVisorScene scene)
    {
        // Same clock and quarter-second warm-up as CheckNightfallAutoWidth; include the settled t=4 frame.
        for (var tick = 0; tick <= 16; tick++) surface.Draw(renderer, scene, tick * 0.25);
    }

    private static Dictionary<string, ParityPixels> CaptureParity(AppearanceSurface surface, OverlayVisorScene scene,
        OverlayVisorAppearance appearance, string[] modules, string? picture)
    {
        scene = scene with { Style = scene.Style with { Appearance = appearance } };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        SettleParity(surface, renderer, scene);
        var result = new Dictionary<string, ParityPixels>();
        foreach (var module in modules)
        {
            renderer.Only = module;
            surface.Draw(renderer, scene, 4);
            result[module] = MeasureParity(ReadVisorPixels(surface.Context, surface.Bitmap, RallyFrameWidth, RallyFrameHeight));
        }
        if (picture is not null)
        {
            renderer.Only = null;
            surface.Draw(renderer, scene, 4);
            // Same default dark backdrop and PNG path as NightfallMotionFrames. Measurements above
            // come from the transparent render target, before Save composites that backdrop.
            Save(surface.Context, surface.Bitmap, null, RallyFrameWidth, RallyFrameHeight, picture, forcePng: true);
        }
        return result;
    }

    private readonly record struct ParityPixels(int X, int Y, int Width, int Height, long AlphaSum)
    {
        public string Bounds => $"{X},{Y},{Width},{Height}";
    }

    private static ParityPixels MeasureParity(byte[] pixels)
    {
        var left = RallyFrameWidth;
        var top = RallyFrameHeight;
        var right = -1;
        var bottom = -1;
        long sum = 0;
        for (var y = 0; y < RallyFrameHeight; y++)
        for (var x = 0; x < RallyFrameWidth; x++)
        {
            var alpha = pixels[(y * RallyFrameWidth + x) * 4 + 3];
            if (alpha == 0) continue;
            sum += alpha;
            left = Math.Min(left, x); top = Math.Min(top, y);
            right = Math.Max(right, x); bottom = Math.Max(bottom, y);
        }
        return right < 0 ? new(0, 0, 0, 0, 0) : new(left, top, right - left + 1, bottom - top + 1, sum);
    }

    private static long ParityUnionArea(ParityPixels a, ParityPixels b)
    {
        if (a.Width == 0) return (long)b.Width * b.Height;
        if (b.Width == 0) return (long)a.Width * a.Height;
        return (long)(Math.Max(a.X + a.Width, b.X + b.Width) - Math.Min(a.X, b.X)) *
            (Math.Max(a.Y + a.Height, b.Y + b.Height) - Math.Min(a.Y, b.Y));
    }
}
#endif
