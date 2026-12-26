using StarBridge.Core.Overlay;
using StarBridge.HostRuntime.Telemetry;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunMembersHeader()
    {
        var travel = new OverlayQuantumTravelFacts(OverlayQuantumTravelPhase.Traveling, "Orison", 0.321, 84, 5000);
        var align = travel with { Phase = OverlayQuantumTravelPhase.Aligning, Progress = 0.55 };
        string Mark(OverlayQuantumTravelFacts q, string language = "zh") => OverlayQuantumTravelText.Mark(q, language);
        ParityRequire(Mark(travel) == "量子 1:24" && Mark(travel with { RemainingSeconds = null }) == "量子中"
            && Mark(travel with { RemainingSeconds = 3729.1 }) == "量子 1:02:10", "travel countdown only");
        ParityRequire(Mark(align) == "对准 55%" && Mark(align with { Progress = null }) == "对准中"
            && Mark(align with { Progress = 0 }) == "对准 0%", "alignment distinguishes missing from zero");
        ParityRequire(Mark(align, "zh-Hant") == "對準 55%" && Mark(travel, "en") == "QT 1:24"
            && Mark(align with { Progress = null }, "en") == "ALIGN", "localized drive labels");

        using var window = Window(3, AppearanceWidth, AppearanceHeight);
        var state = Call(window, "BuildFrameState")!;
        var facts = new OverlayOverviewFacts(3, 3, 2, 1, 0, 0, "不应出现的位置",
            new OverlayOverviewShard(Shard, "美服 #001", 2, true), [], [], true);
        OverlayVisorScene Project(OverlayOverviewFacts overview, QuantumTravelState? drive = null)
        {
            state.GetType().GetProperty("OverviewFacts", All)!.SetValue(state, overview);
            state.GetType().GetProperty("QuantumTravelState", All)!.SetValue(state, drive);
            return (OverlayVisorScene)Call(window, "BuildVisorScene", state)!;
        }
        var idle = Project(facts);
        var active = Project(facts, new(QuantumTravelPhase.Traveling, "Orison", 84, 0.321, 5, default));
        ParityRequire(idle.YouAt == "美服 #001" && idle.QuantumText == "" && idle.TelemetryHint is null
            && active.Quantum == travel && active.QuantumText == "量子 1:24", "scene projects only shard and drive");

        static string Signature(OverlayVisorScene scene, string group) =>
            (string)typeof(OverlayVisorRenderer).GetMethod("Sig", All)!.Invoke(null, [scene, group])!;
        var hidden = active with { ShowTeam = false, ShowNotice = false };
        var visible = (List<string>)typeof(OverlayVisorRenderer).GetMethod("Visible", All)!.Invoke(null, [hidden])!;
        ParityRequire(!visible.Contains("top") && !visible.Contains("team")
            && Signature(hidden, "top") == Signature(hidden with { Quantum = null, QuantumText = "" }, "top"),
            "drive does not create or change a top notice");
        var key = Signature(active, "team");
        ParityRequire(key == Signature(active with { Quantum = travel with { Progress = 0.3211, RemainingSeconds = 83.8 } }, "team")
            && key != Signature(active with { Quantum = travel with { Progress = 0.3216 } }, "team")
            && key != Signature(active with { QuantumText = "量子 1:23" }, "team"), "team caches by text and thousandths");

        using var surface = new AppearanceSurface();
        OverlayVisorAppearance[] looks = [
            OverlayVisorAppearance.Default, OverlayVisorAppearance.Alternate,
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            OverlayVisorAppearance.Alternate2, OverlayVisorAppearance.Alternate3,
#endif
        ];
        foreach (var look in looks)
        foreach (var right in new[] { false, true })
        foreach (var source in new[] { idle, active })
        {
            float? normalWidth = null;
            // both beyond the everyday allowance: a 10-character name and a 150-character one give the same width
            foreach (var title in new[] { "超长来源名超长来源名", string.Concat(Enumerable.Repeat("超长来源名", 30)) })
            {
                var scene = ParityLook(source, look) with
                {
                    ShowTeam = true, ShowNotice = false, ShowEvents = false, ShowChat = false, DirectMessage = null,
                    MembersAutoWidth = true, MembersWidth = 460, TeamTitle = title, TeamCount = "共 3 人",
                    Spots = new Dictionary<string, OverlayVisorSpot>(source.Spots) { ["team"] = OverlayVisorSpot.At(right ? "R-mid" : "L-mid") },
                    ModuleMotion = false, OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
                    MembersLocalReason = "", RealtimeUnknown = "", OfficialFleetSameServerSummary = "",
                };
                using var renderer = ParityRenderer(surface);
                surface.DrawSettled(renderer, scene);
                var width = renderer.TeamWidth;
                var painter = (OverlayVisorPainter)Get(renderer, "_p")!;
                var draw = new OverlayVisorDraw(painter, scene.Style, right, 20, width)
                {
                    Chrome = OverlayVisorDraw.DescribeModule(scene, "team", AppearanceTime),
                };
                var header = draw.MeasureMembersHeader(scene);
                var tag = $"{look} right={right} drive={scene.QuantumText} long={normalWidth.HasValue}";
                ParityRequire(ParityLayerValue<bool>(renderer, "team", "Right") == right, tag + " anchor");
                if (normalWidth is float expected)
                {
                    var fields = ParityLayerValue<OverlayVisorDraw.ScrollField[]>(renderer, "team", "Scrolls");
                    ParityRequire(width == expected && fields.Any(f => f.Order == 10 && f.Run.Text == title
                        && f.X >= -0.01f && f.X + f.W <= width + 0.01f), tag + " scroll without growth");
                }
                normalWidth = width;
                ParityRequire(header.Server.Text == "美服 #001" && header.Count.Text == " · 共 3 人"
                    && header.Status.Text == (scene.Quantum is null ? "" : "◆ 量子 1:24"), tag + " two ends");
                // Each line is anchored at opposite ends. Check the uncompressed DirectWrite widths.
                ParityRequire(draw.HeaderWidth(scene) <= width && header.Counts.Length >= 6
                    && painter.Width(header.Count) + 14 + painter.Width(header.Server) <= width
                    && header.Counts.Sum(painter.Width) + (scene.Quantum is null ? 0 : 14 + painter.Width(header.Status)) <= width,
                    tag + " separate tracks fit");
                var off = idle with { TelemetryHint = OverlayQuantumTravelText.TelemetryOff("zh") };
                ParityRequire(draw.MeasureMembersHeader(off).Status.Text == "◇ 遥测未开启", tag + " telemetry hint");
            }
        }
        Console.WriteLine("PASS visor members header");
    }
}
