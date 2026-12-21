#if STARBRIDGE_COMMERCIAL_APPEARANCES
using System.Reflection;
using Vortice.DirectWrite;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// D837 (user 12-12 "夜幕之声事件栏可能有点放不下"): the stack is measured in its own fonts, so a row that fits the
/// width setting is never cut; a row longer than the setting ends in an ellipsis and keeps its start (the name).
/// </summary>
internal static partial class OverlayVisorTests
{
    private static void CheckNightfallEventsFit(AppearanceSurface surface)
    {
        foreach (var lang in new[] { "zh-CN", "zh-TW", "en" })
        {
            var events = NativeInformationOverlayRuntime.EditorPreviewSampleEvents(lang);
            var scene = NightfallRallyShowcase() with
            {
                ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "",
                Events = [.. events], EventsCount = events.Count, EventsWidth = 364, EventsAutoWidth = true,
            };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, scene);
            var given = ((Dictionary<string, float>)Get(renderer, "_groupWidth")!)["events"];
            var p = (OverlayVisorPainter)Get(renderer, "_p")!;
            foreach (var e in events)
            {
                // drawn from the spine + 12 to 2 inside the block (group width + 6): room = width - 16
                var need = MathF.Max(p.Width(new(e.Title, false, FontWeight.Black, 17, default)) + 10 + p.Width(new(e.Time, true, FontWeight.Medium, 13, default)),
                    p.Width(new(e.Detail, false, FontWeight.Medium, 15, default)));
                RequireAppearance(need <= given - 16 + 0.5f || given >= 364,
                    $"{lang} \"{e.Detail}\" fits the auto width: needs {need:0.0}, room {given - 16:0.0}");
            }
        }

        // longer than the setting: cut at the end with an ellipsis, the start kept, inside the room
        var showcase = NightfallRallyShowcase();
        using var host = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(host, showcase);
        var painter = (OverlayVisorPainter)Get(host, "_p")!;
        var draw = new OverlayVisorDraw(painter, showcase.Style, true, 10, 364);
        var fit = typeof(OverlayVisorDraw).GetMethod("CyFit", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var keep = typeof(OverlayVisorDraw).GetMethod("CyKeepName", BindingFlags.Instance | BindingFlags.NonPublic)!;
        // a callsign with spaces and no game name, of a member on another page: only the event members' names say where
        // it ends (the scene's EventNames, every page; set the way CyDrawEvents sets them)
        var names = typeof(OverlayVisorDraw).GetField("_cyNames", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var offPage = showcase with { EventNames = ["Night Hawk Squadron 07"] };
        RequireAppearance(offPage.Members.All(m => m.Name != "Night Hawk Squadron 07"), "the spaced callsign is not on the shown page");
        names.SetValue(draw, offPage.EventNames.Concat(offPage.Members.Select(m => m.Name)));
        // the default width with a 28-character handle, and the narrowest width (220) with a 23-character one, which at
        // full size is wider than the row with its ellipsis (handles past ~24 characters are still cut there at size 12)
        // and the default display format "呼号 (游戏名)", found from the pattern and from a member with that name
        foreach (var (room, handle) in new[] { (364f - 16, "Commander_Aurora_Nightingale"), (220f - 16, "Aurora_Nightingale_0712"),
                     (220f - 16, "夜鹰 (Nightingale_07)"), (220f - 16, "Night Hawk Squadron 07") })
        foreach (var text in new[] { handle + " switched to F7C-M Super Hornet Heartseeker Mk II", handle + " 切换飞船：F7C-M 超级大黄蜂 Heartseeker Mk II" })
        {
            var run = new OverlayVisorRun(text, false, FontWeight.Medium, 15, default);
            var cut = (OverlayVisorRun)fit.Invoke(draw, [(OverlayVisorRun)keep.Invoke(draw, [run, room, 0])!, room])!;
            RequireAppearance(cut.Size >= 12, $"name kept at a readable size: {cut.Size}");
            RequireAppearance(cut.Text.EndsWith('…') && text.StartsWith(cut.Text[..^1]) && cut.Text.StartsWith(handle),
                $"long detail keeps its start and ends in an ellipsis: \"{cut.Text}\"");
            RequireAppearance(painter.Width(cut) <= room, $"cut detail fits: {painter.Width(cut):0.0} <= {room}");
            var fullSize = painter.Width(run with { Text = handle + "…" }) <= room;
            RequireAppearance(fullSize ? cut.Size == 15 : cut.Size < 15, $"{handle}: shrinks only when its name does not fit at full size: {cut.Size}");
            var shortRun = run with { Text = "示例队员 03 换服" };
            RequireAppearance(ReferenceEquals(((OverlayVisorRun)fit.Invoke(draw, [shortRun, room])!).Text, shortRun.Text), "a row that fits is not cut");
        }
    }

    private static void CheckNightfallQueuedName(AppearanceSurface surface)
    {
        const string name = "Night Hawk Squadron 07";
        var e = new OverlayVisorEvent("Changed ship", name + " switched to a different ship", "20:41", 1, 1,
            NameLength: name.Length);
        var scene = NightfallRallyShowcase() with { EventNames = [], Members = [] };
        using var host = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(host, scene);
        var painter = (OverlayVisorPainter)Get(host, "_p")!;
        var draw = new OverlayVisorDraw(painter, scene.Style, true, 10, 364);
        var keep = typeof(OverlayVisorDraw).GetMethod("CyKeepName", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var fit = typeof(OverlayVisorDraw).GetMethod("CyFit", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var run = new OverlayVisorRun(e.Detail, false, FontWeight.Medium, 15, default);
        // Enough for the full name at 13, too little at 15, independent of font metrics.
        var room = painter.Width(run with { Text = name + "…", Size = 13 });
        OverlayVisorRun Cut(int length) => (OverlayVisorRun)fit.Invoke(draw,
            [(OverlayVisorRun)keep.Invoke(draw, [run, room, length])!, room])!;
        var cut = Cut(e.NameLength);
        RequireAppearance(cut.Text.StartsWith(name, StringComparison.Ordinal) && cut.Text.EndsWith('…') &&
            painter.Width(cut) <= room, $"queued name survives an empty name table: {cut.Text}");
        var fallback = Cut(0);
        RequireAppearance(!fallback.Text.StartsWith(name, StringComparison.Ordinal) &&
            Cut(-1).Text == fallback.Text && Cut(e.Detail.Length + 1).Text == fallback.Text,
            "missing or invalid lengths use the original first-word fallback");
        // the events layer's cache key carries the length: a detail whose name length changes alone redraws (re-review P1)
        var sig = typeof(OverlayVisorRenderer).GetMethod("Sig", BindingFlags.Static | BindingFlags.NonPublic)!;
        string Key(int length) => (string)sig.Invoke(null, [scene with { Events = [e with { NameLength = length }] }, "events"])!;
        RequireAppearance(Key(name.Length) != Key(0), "the events cache key changes when only the name length does");
    }
}
#endif
