using System.IO;
namespace StarBridge.Desktop.Tests;

/// <summary>
/// 夜影 v2 W2: the neutral seams routed through one dispatcher (an unhandled appearance value draws the default visor), the
/// module motion inputs (a member row change and a module appearing play for their span and settle with no further
/// frames; nothing plays when motion is off, on a page change, or on the default look), the event timeline, and the two
/// Content-relative marquee timing and the notice window's minute refresh.
/// </summary>
internal static partial class OverlayVisorTests
{
    private static void CheckAppearanceMotion(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        CheckAppearanceNextValue(surface, scene);
        CheckAppearanceMemberChange(surface, alternate);
        CheckAppearanceModuleAppear(surface, alternate);
        CheckAppearanceMotionQuiet(surface, scene, alternate);
        CheckAppearanceEventTimeline(surface, alternate);
        CheckAppearancePlaybackStart();
        CheckAppearancePlaybackEntry(surface, alternate);
    }

    private static void CheckAppearancePlaybackEntry(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var longText = new string('W', 90);
        var scene = alternate with
        {
            Members = [alternate.Members[0] with { Name = longText, Place = "A" }], MembersAutoWidth = false, MembersWidth = 220,
            ShowEvents = false, ShowChat = false, ShowNotice = false,
        };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(renderer, scene, 100);
        surface.Draw(renderer, scene, 100.01);
        var playback = ((System.Collections.IDictionary)Get(renderer, "_marqueePlayback")!)["team"]!;
        var original = (OverlayVisorDraw.ScrollField[])Get(AppearanceLayer(renderer, "team"), "Scrolls")!;
        var start = (double)Get(playback, "StartedAt")!;
        var wide = scene with { MembersWidth = 420 };
        surface.Draw(renderer, wide, 100.5);
        var current = (OverlayVisorDraw.ScrollField[])Get(AppearanceLayer(renderer, "team"), "Scrolls")!;
        var cycle = AppearanceScrollCycle(current.Single());
        RequireAppearance(cycle + 1 < AppearanceScrollCycle(original.Single()),
            "widening leaves the text overflowing with a shorter cycle");
        string Scroll() => ((string)Get(AppearanceLayer(renderer, "team"), "ScrollKey")!).Split('|')[0];
        surface.Draw(renderer, wide, start + cycle + 0.5);
        RequireAppearance(Scroll() == "0", "the wider field enters its next leading hold");
        surface.Draw(renderer, wide, start + cycle + 2.2);
        RequireAppearance(Get(renderer, "_scrolling") is true && Scroll() == "50" &&
            (double)Get(playback, "StartedAt")! == start,
            "the same text repeats with the current width on its original clock");
    }

    private static byte[] TeamShapes(AppearanceSurface surface, OverlayVisorRenderer renderer) =>
        new AppearanceLayerPixels(surface, AppearanceLayer(renderer, "team"), "Shapes").Raw;

    private static void CheckAppearanceNextValue(AppearanceSurface surface, OverlayVisorScene scene)
    {
        var next = scene with { Style = scene.Style with { Appearance = (OverlayVisorAppearance)int.MaxValue } };
        byte[] Paint(OverlayVisorScene input)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, input);
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        RequireAppearance(new[] { "team", "events", "chat" }.All(id => OverlayVisorDraw.DescribeModule(next, id, AppearanceTime) is null)
            && Paint(next).AsSpan().SequenceEqual(Paint(scene)), "an unhandled appearance value draws the default visor");
    }

    private static void CheckAppearanceMemberChange(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var team = alternate with { ShowEvents = false, ShowChat = false };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var who = team.Members[1].Name;
        // a change that moves no column (the same-server state only recolours the row's mark)
        var changed = team with { Members = [.. team.Members.Select(m => m.Name == who ? m with { SameServer = !m.SameServer } : m)] };
        byte[] after;
        using (var fresh = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            surface.DrawSettled(fresh, changed);
            after = TeamShapes(surface, fresh);
        }
        surface.DrawSettled(renderer, team);
        var before = TeamShapes(surface, renderer);
        var motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "team"), "Motion")!;
        RequireAppearance(motion.IsNone, "a settled module carries no motion");

        surface.Draw(renderer, changed, 30);
        motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "team"), "Motion")!;
        RequireAppearance(renderer.Animating(30) && motion.Change == 0 && motion.Changed.SequenceEqual([who]),
            "a member change notes the changed row and asks for frames");
        var redraws = renderer.Redraws;
        surface.Draw(renderer, changed, 30.3);
        var lit = TeamShapes(surface, renderer);
        RequireAppearance(renderer.Redraws == redraws + 1 && !lit.AsSpan().SequenceEqual(after),
            "the changed row lights and the frame beam runs while it plays");
        {
            // the two on their own: the row light across the changed row's middle columns, the beam along the top edge
            var layer = AppearanceLayer(renderer, "team");
            var litPixels = new AppearanceLayerPixels(surface, layer, "Shapes");
            var ring = ((OverlayVisorDraw.RingSpot[])Get(layer, "Rings")!).First(r => r.Key == who);
            var right = (bool)Get(layer, "Right")!;
            var width = renderer.TeamWidth;
            float X(float u) => right ? width - u : u;
            using var fresh = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(fresh, changed);
            var calm = new AppearanceLayerPixels(surface, AppearanceLayer(fresh, "team"), "Shapes");
            int Changed(float u0, float y0, float u1, float y1) =>
                litPixels.Area(MathF.Min(X(u0), X(u1)), y0, MathF.Max(X(u0), X(u1)), y1).Count(p => litPixels.Pixel(p.X, p.Y) != calm.Pixel(p.X, p.Y));
            RequireAppearance(Changed(width * 0.35f, ring.Y - 14, width * 0.6f, ring.Y - 6) > 20, "the changed row has its red band");
            RequireAppearance(Changed(12, -19, 70, -13) > 20, "the frame beam runs along the top edge");
            var others = ((OverlayVisorDraw.RingSpot[])Get(layer, "Rings")!).Where(r => r.Key != who).ToArray();
            RequireAppearance(others.All(r => Changed(width * 0.35f, r.Y - 14, width * 0.6f, r.Y - 6) == 0), "the other rows stay unlit");
        }
        surface.Draw(renderer, changed, 31.0);
        RequireAppearance(renderer.Animating(31.0), "the row light still fades at one second");
        {
            // a lit name now shown twice stops lighting (the light would land on both rows)
            using var twice = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(twice, team);
            surface.Draw(twice, changed, 30);
            var shared = changed with { Members = [.. changed.Members.Select(m => m.Name == team.Members[2].Name ? m with { Name = who } : m)] };
            surface.Draw(twice, shared, 30.2);
            var lit2 = (OverlayVisorModuleMotion)Get(AppearanceLayer(twice, "team"), "Motion")!;
            RequireAppearance(lit2.Changed.Count == 0, "a lit name that becomes shared by two rows stops lighting");
        }
        surface.Draw(renderer, changed, 31.7);
        RequireAppearance(!renderer.Animating(31.7) && TeamShapes(surface, renderer).AsSpan().SequenceEqual(after) && !after.AsSpan().SequenceEqual(before),
            "after its span the module settles back to its static look");
        redraws = renderer.Redraws;
        for (var frame = 32.0; frame < 35; frame += 1)
        {
            surface.Draw(renderer, changed, frame);
            RequireAppearance(renderer.Redraws == redraws && !renderer.Animating(frame), $"settled member frame {frame - 31:F0} draws nothing new");
        }
    }

    private static void CheckAppearanceModuleAppear(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var team = alternate with { ShowEvents = false, ShowChat = false };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(renderer, team);
        var settled = TeamShapes(surface, renderer);
        surface.Draw(renderer, team with { ShowTeam = false }, 40);
        surface.Draw(renderer, team, 41);
        var motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "team"), "Motion")!;
        RequireAppearance(renderer.Animating(41) && motion.IsNone,
            "a module that appears asks for composition frames without layer motion");
        surface.Draw(renderer, team, 41.4);
        RequireAppearance(TeamShapes(surface, renderer).AsSpan().SequenceEqual(settled), "appearance leaves the module's frame layer unchanged");
        surface.Draw(renderer, team, 41.63);
        RequireAppearance(!renderer.Animating(41.63) && TeamShapes(surface, renderer).AsSpan().SequenceEqual(settled),
            "the appeared module settles to its static look");

        using var opening = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.Draw(opening, team with { ShowTeam = false }, 50);
        surface.Draw(opening, team with { OpenAt = 50.5 }, 50.6);
        motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(opening, "team"), "Motion")!;
        RequireAppearance(motion.IsNone, "a module shown by the opening plays no appear motion of its own");

        using var turning = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var paged = team with { PageCount = 3, PageIndex = 0 };
        surface.DrawSettled(turning, paged);
        surface.Draw(turning, paged with { ShowTeam = false }, 60);
        surface.Draw(turning, paged, 61);
        surface.Draw(turning, paged with { PageIndex = 1 }, 61.1);
        motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(turning, "team"), "Motion")!;
        RequireAppearance(motion.IsNone && !turning.Animating(61.1), "turning the page clears the previous page's motion");
    }

    private static void CheckAppearanceMotionQuiet(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        var team = alternate with { ShowEvents = false, ShowChat = false };
        var who = team.Members[0].Name;
        OverlayVisorScene Changed(OverlayVisorScene s) => s with { Members = [.. s.Members.Select(m => m.Name == who ? m with { SameServer = !m.SameServer } : m)] };

        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            var still = team with { ModuleMotion = false };
            surface.DrawSettled(renderer, still);
            surface.Draw(renderer, Changed(still), 30);
            var motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "team"), "Motion")!;
            RequireAppearance(motion.IsNone && !renderer.Animating(30), "with motion off a change draws its settled look at once");
        }
        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            var paged = team with { PageCount = 3, PageIndex = 0 };
            surface.DrawSettled(renderer, paged);
            surface.Draw(renderer, Changed(paged) with { PageIndex = 1 }, 30);
            var motion = (OverlayVisorModuleMotion)Get(AppearanceLayer(renderer, "team"), "Motion")!;
            RequireAppearance(motion.IsNone && !renderer.Animating(30), "turning a page is not a member change");
        }
        using (var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() })
        {
            var plain = scene with { ShowEvents = false, ShowChat = false };
            surface.DrawSettled(renderer, plain);
            var redraws = renderer.Redraws;
            surface.Draw(renderer, Changed(plain), 30);
            surface.Draw(renderer, Changed(plain), 30.3);
            RequireAppearance(renderer.Redraws == redraws + 1 && !renderer.Animating(30.3),
                "the default look redraws a member change once and plays no motion");
        }
    }

    private static void CheckAppearanceEventTimeline(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var events = alternate with { ShowTeam = false, ShowChat = false, Events = AppearanceEvents[..3] };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        byte[] Paint(OverlayVisorScene input, double now)
        {
            surface.Draw(renderer, input, now);
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        var settled = Paint(events, 20);
        var arriving = events with { Events = [AppearanceEvents[0] with { Reveal = 0.4f }, .. AppearanceEvents[1..3]] };
        var mid = Paint(arriving, 21);
        RequireAppearance(!mid.AsSpan().SequenceEqual(settled), "an arriving event draws its timeline (rim, opening, node, beam)");
        {
            // the type, detail and time come in on their windows: none of the arriving row's text at 0.3, the type by 0.8
            int RowText(float reveal)
            {
                surface.Draw(renderer, events with { Events = [AppearanceEvents[0] with { Reveal = reveal }, .. AppearanceEvents[1..3]] }, 25 + reveal);
                var layer = AppearanceLayer(renderer, "events");
                var text = new AppearanceLayerPixels(surface, layer, "Text");
                var tall = 70 * (reveal * reveal * (3 - 2 * reveal));
                return text.Area(0, 22, renderer.GroupWidths["events"], 22 + MathF.Min(tall, 20)).Count(p => text.Alpha(p.X, p.Y) > 32);
            }
            RequireAppearance(RowText(0.3f) == 0 && RowText(0.8f) > 0, "the arriving row's type waits for its window, then shows");

            // each part on its own window: at 0.5 only the type has started; by 0.95 the detail and the time are in too
            using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
            var e0 = AppearanceEvents[0];
            var timeWidth = painter.Width(new OverlayVisorRun(e0.Time, true, Vortice.DirectWrite.FontWeight.Medium, 13, default(Vortice.Mathematics.Color4)));
            var titleWidth = painter.Width(new OverlayVisorRun(e0.Title, false, Vortice.DirectWrite.FontWeight.SemiBold, 16, default(Vortice.Mathematics.Color4), Gap: 10));
            (int Type, int Time, int Detail) Parts(float reveal)
            {
                surface.Draw(renderer, events with { Events = [e0 with { Reveal = reveal }, .. AppearanceEvents[1..3]] }, 26 + reveal);
                var layer = AppearanceLayer(renderer, "events");
                var text = new AppearanceLayerPixels(surface, layer, "Text");
                var width = renderer.GroupWidths["events"];
                var x0 = (bool)Get(layer, "Right")! ? width - timeWidth - titleWidth : 0;
                int Lit(float a, float y0, float b, float y1) => text.Area(a, y0, b, y1).Count(p => text.Alpha(p.X, p.Y) > 32);
                var bottom = 22 + 70 * (reveal * reveal * (3 - 2 * reveal)) - 2; // the arriving row only, not the row below it
                return (Lit(x0 + timeWidth + 2, 22, x0 + timeWidth + titleWidth, 42), Lit(x0, 24, x0 + timeWidth - 2, 42), Lit(0, 47, width, MathF.Min(64, bottom)));
            }
            var early = Parts(0.5f);
            var late = Parts(0.95f);
            RequireAppearance(early.Type > 0 && early.Time == 0 && early.Detail == 0, "at 0.5 the type has started, the time and detail not yet");
            RequireAppearance(late.Type > 0 && late.Time > 0 && late.Detail > 0, "by 0.95 the type, the detail and the time are all in");
        }
        {
            // an event that leaves part way through its entry closes up from the room it had reached (no jump)
            surface.Draw(renderer, events with { Events = [AppearanceEvents[0] with { Reveal = 0.4f }, .. AppearanceEvents[1..3]] }, 28);
            var entering = (float)Get(AppearanceLayer(renderer, "events"), "ContentH")!;
            surface.Draw(renderer, events with { Events = [AppearanceEvents[0] with { Leave = 1e-4f, LeaveFrom = 0.4f }, .. AppearanceEvents[1..3]] }, 28.02);
            var closing = (float)Get(AppearanceLayer(renderer, "events"), "ContentH")!;
            RequireAppearance(MathF.Abs(closing - entering) < 1, "leaving mid-entry starts from the height the entry had reached");
        }
        var pushed = events with
        {
            EventsCount = 3,
            Events = [AppearanceEvents[4] with { Reveal = 0.5f }, .. AppearanceEvents[..2], AppearanceEvents[2] with { Leave = 0.5f, LeaveFrom = 1 }],
        };
        RequireAppearance(!Paint(pushed, 22).AsSpan().SequenceEqual(settled), "a pushed-out event sinks while the new one comes in");
        var leaving = events with { Events = [.. AppearanceEvents[..2], AppearanceEvents[2] with { Leave = 0.3f, LeaveFrom = 1 }] };
        RequireAppearance(!Paint(leaving, 23).AsSpan().SequenceEqual(settled), "a leaving event closes back to the rim");
        RequireAppearance(Paint(events, 24).AsSpan().SequenceEqual(settled), "events settle back to the static look");
    }

    private static void CheckAppearancePlaybackStart()
    {
        var run = new OverlayVisorRun("W", false, Vortice.DirectWrite.FontWeight.Medium, 13, default(Vortice.Mathematics.Color4));
        OverlayVisorDraw.ScrollField[] fields = [new(0, 0, 0, 0, 480, run, 500)];
        float Offset(double time) => OverlayVisorRenderer.ScrollOffsets(fields, time, fromStart: true)[0];
        var cycle = AppearanceScrollCycle(fields[0]);
        RequireAppearance(Offset(1.74) == 0 && MathF.Abs(Offset(2.25) - 14) < 0.01f &&
            Offset(2.76) == 28 && Offset(3.74) == 28 &&
            MathF.Abs(Offset(3.75 + 14.0 / 84) - 14) < 0.01f,
            "the marquee holds, advances at 28 units per second, holds at the far edge, then returns at triple speed");
        RequireAppearance(Offset(cycle + 0.5) == 0 && MathF.Abs(Offset(cycle + 2.2) - 12.6f) < 0.01f,
            "the leading hold and forward travel repeat");
    }

    private static double AppearanceScrollCycle(OverlayVisorDraw.ScrollField field)
    {
        var travel = field.TextW - field.W + 8;
        return 1.75 + travel / 28.0 + 1 + travel / 84.0;
    }

    static partial void SaveAlternateMotionFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop)
    {
        var alternate = AlternateAppearance(scene);
        if (OverlayVisorDraw.DescribeModule(alternate, "team", AppearanceTime) is null) return;
        var report = new List<string>();
        void Clip(string name, OverlayVisorScene start, IEnumerable<OverlayVisorScene> frames)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            var now = 100.0;
            surface.Draw(renderer, start, now);
            surface.Draw(renderer, start, now += 1);
            var n = 0;
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var times = new List<double>();
            OverlayVisorScene last = start;
            foreach (var frame in frames)
            {
                now += 1 / 60.0;
                watch.Restart();
                surface.Draw(renderer, frame, now);
                times.Add(watch.Elapsed.TotalMilliseconds);
                Save(surface.Context, surface.Bitmap, backdrop, AppearanceWidth, AppearanceHeight, Path.Combine(output, $"{name}-{n++:000}.png"));
                last = frame;
            }
            surface.Draw(renderer, last, now += 1);
            var redraws = renderer.Redraws;
            surface.Draw(renderer, last, now += 1);
            times.Sort();
            report.Add(FormattableString.Invariant($"{name}: frames {times.Count}, median {times[times.Count / 2]:F2} ms, p90 {times[(int)(times.Count * 0.9)]:F2} ms, settled redraws {renderer.Redraws - redraws}, animating after {renderer.Animating(now)}"));
        }
        var events = alternate with { ShowTeam = false, ShowChat = false, ShowEvents = true, EventsPlaced = true, EventsCount = 3, Events = AppearanceEvents[1..3] };
        Clip("event", events, Enumerable.Range(0, 27).Select(f => events with { Events = [AppearanceEvents[0] with { Reveal = f / 26f }, .. AppearanceEvents[1..3]] })
            .Concat(Enumerable.Repeat(events with { Events = AppearanceEvents[..3] }, 20)));
        var full = events with { Events = AppearanceEvents[1..4] };
        Clip("push", full, Enumerable.Range(0, 27).Select(f => full with
        {
            // the pushed event stays in the list (closed up) until the arriving one has settled, as the W5 queue will keep it
            Events = [AppearanceEvents[0] with { Reveal = f / 26f }, .. AppearanceEvents[1..3],
                AppearanceEvents[3] with { Leave = MathF.Min(1, MathF.Max(1e-4f, f / 19f)), LeaveFrom = 1 }],
        }).Concat(Enumerable.Repeat(full with { Events = AppearanceEvents[..3] }, 20)));
        var team = alternate with { ShowEvents = false, ShowChat = false };
        var who = team.Members[1].Name;
        var changed = team with { Members = [.. team.Members.Select(m => m.Name == who ? m with { SameServer = !m.SameServer, Place = "新巴贝奇" } : m)] };
        Clip("member", team, Enumerable.Repeat(changed, 110));
        Clip("appear", team with { ShowTeam = false }, Enumerable.Repeat(team, 75));
        File.WriteAllLines(Path.Combine(output, "report.txt"), report);
    }
}
