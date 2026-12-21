using System.Globalization;
using System.IO;
using System.Text;
using Vortice.DirectWrite;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// --nightfall-events-fit &lt;out&gt; [backdrop]: draws 夜幕之声's event stack with the real renderer for three languages,
/// four screen sizes, 1 / 3 / 5 events, typical and long text and four width settings, and writes fit.csv: for each
/// row the width its text needs as drawn (title 17 Black + time, detail 15) against the width the stack is given.
/// </summary>
internal static partial class OverlayVisorTests
{
    private static readonly (int W, int H)[] FitScreens = [(1920, 1080), (2560, 1440), (3840, 2160), (3440, 1440)];

    private static IReadOnlyList<OverlayVisorEvent> FitLong(string lang)
    {
        var en = lang == "en"; var tw = lang == "zh-TW";
        return
        [
            new(en ? "Contract" : tw ? "合約" : "合约",
                en ? "Accepted: Eliminate All Hostiles at Security Post Kareah" : tw ? "已接受：清除卡雷亞安全哨站的全部敵人" : "已接受：清除卡雷亚安全哨站的全部敌人",
                "20:41", 1, 1, Tone: OverlayVisorEventTone.Reminder),
            new(en ? "Arrived" : tw ? "到達" : "到达",
                en ? "Nightingale arrived at ARC-L1 Wide Forest Station" : tw ? "Nightingale 到達 ARC-L1 寬闊森林空間站" : "Nightingale 到达 ARC-L1 宽阔森林空间站",
                "20:39", 1, 1, Tone: OverlayVisorEventTone.Place),
            new(en ? "Ship" : tw ? "換船" : "换船",
                en ? "Commander_Aurora_Nightingale switched to F7C-M Super Hornet Heartseeker Mk II" : tw ? "Commander_Aurora_Nightingale 切換飛船：F7C-M 超級大黃蜂 Heartseeker Mk II" : "Commander_Aurora_Nightingale 切换飞船：F7C-M 超级大黄蜂 Heartseeker Mk II",
                "20:37", 1, 1, Tone: OverlayVisorEventTone.Ship),
            new(en ? "Server" : tw ? "換服" : "换服",
                en ? "Shadow_Fox_Squadron_Leader moved to EU #009" : tw ? "Shadow_Fox_Squadron_Leader 換到 歐服 #009" : "Shadow_Fox_Squadron_Leader 换到 欧服 #009",
                "20:35", 1, 1, Tone: OverlayVisorEventTone.Server),
            new(en ? "Same server" : "同服",
                en ? "示例队员 01 (Mixed_Name_队长) is on your server" : tw ? "Mixed_Name_隊長 和你同服 · Stanton 星系" : "Mixed_Name_队长 和你同服 · Stanton 星系",
                "20:33", 1, 1, Tone: OverlayVisorEventTone.SameServer),
        ];
    }

    internal static void NightfallEventsFit(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        if (backdrop is not null) backdrop = Path.GetFullPath(backdrop);
        var csv = new StringBuilder("case,lang,screen,count,width,auto,row,title,detail,need,given,block,overflow_design,overflow_px,ex,ey,ew,eh\n");
        string[] langs = ["zh-CN", "zh-TW", "en"];
        (string Name, float Box, bool Auto)[] widths = [("auto364", 364, true), ("fixed364", 364, false), ("auto480", 480, true), ("auto220", 220, true)];
        foreach (var (sw, sh) in FitScreens)
        {
            using var surface = new AppearanceSurface(sw, sh, allowWarp: true);
            foreach (var lang in langs)
            foreach (var (textSet, source) in new[] { ("typical", NativeInformationOverlayRuntime.EditorPreviewSampleEvents(lang)), ("long", FitLong(lang)) })
            foreach (var count in new[] { 1, 3, 5 })
            foreach (var (wName, box, auto) in widths)
            {
                // the full matrix only at 1080p; the other screens repeat the default width to show the layout scales
                if ((sw, sh) != (1920, 1080) && wName != "auto364") continue;
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
                var events = source.Take(count).ToList();
                var scene = NightfallRallyShowcase() with
                {
                    ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "",
                    Events = events, EventsTitle = lang == "en" ? "Events" : "事件",
                    EventsWidth = box, EventsAutoWidth = auto, EventsCount = Math.Max(3, count),
                };
                surface.Draw(renderer, scene, 10);
                surface.Draw(renderer, scene, 20);
                var name = $"{textSet}-{lang}-{sw}x{sh}-n{count}-{wName}";
                Save(surface.Context, surface.Bitmap, backdrop, sw, sh, Path.Combine(output, name + ".png"), forcePng: true);
                var given = ((Dictionary<string, float>)Get(renderer, "_groupWidth")!)["events"];
                var p = (OverlayVisorPainter)Get(renderer, "_p")!;
                var k = sh / 1080f * OverlayVisorRenderer.Compact * scene.Style.SizeFactor;
                var (ex, ey) = renderer.Positions.GetValueOrDefault("events");
                var (ew, eh) = renderer.Sizes.GetValueOrDefault("events");
                for (var r = 0; r < events.Count; r++)
                {
                    var e = events[r];
                    var title = new OverlayVisorRun(e.Title, false, FontWeight.Black, 17, default);
                    var time = new OverlayVisorRun(e.Time, true, FontWeight.Medium, 13, default);
                    var detail = new OverlayVisorRun(e.Detail, false, FontWeight.Medium, 15, default);
                    var text = MathF.Max(p.Width(title) + 10 + p.Width(time), p.Width(detail));
                    var block = MathF.Min(given + 6, text + 60);
                    // text starts at the spine + 12 (20) and is clipped 2 inside the block's front
                    var over = text - (block - 22);
                    csv.Append(FormattableString.Invariant(
                        $"{name},{lang},{sw}x{sh},{count},{box},{auto},{r + 1},\"{e.Title}\",\"{e.Detail}\",{text:0.0},{given:0.0},{block:0.0},{over:0.0},{over * k:0.0},{ex:0},{ey:0},{ew:0},{eh:0}\n"));
                }
            }
        }
        File.WriteAllText(Path.Combine(output, "fit.csv"), csv.ToString(), new UTF8Encoding(true));
        Console.WriteLine("PASS|nightfall-events-fit|" + output);
    }
}
