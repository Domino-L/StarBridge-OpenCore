using System.Collections;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Threading;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectComposition;
using Vortice.Direct2D1;
using Vortice.DXGI;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private static readonly DateTimeOffset AppearanceTime = new(2026, 11, 21, 20, 47, 29, TimeSpan.Zero);

    private sealed class AppearanceClock : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = AppearanceTime;
        public override DateTimeOffset GetUtcNow() => Now;
        public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
    }

    private static OverlayVisorScene AlternateAppearance(OverlayVisorScene scene) =>
        scene with { Style = scene.Style with { Appearance = OverlayVisorAppearance.Alternate } };

    static partial void SaveAlternateAppearancePicture(AppearanceSurface surface, OverlayVisorScene scene,
        int page, int pages, string path)
    {
        var alternate = AlternateAppearance(scene) with { PageIndex = page - 1, PageCount = pages };
        if (OverlayVisorDraw.DescribeModule(alternate, "team", AppearanceTime) is null) return;
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(renderer, alternate);
        Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight, path);
    }

    private static void RequireAppearance(bool pass, string name)
    {
        if (!pass) throw new InvalidOperationException("FAIL visor appearance: " + name);
        Console.WriteLine("PASS visor appearance: " + name);
    }

    internal static void RunVisorCheck(string name, Action check)
    {
        try { check(); }
        catch (Exception error) when (OverlayTestGraphics.IsSoftwareOnly(error))
        {
            OverlayTestGraphics.Skip($"visor group {name}");
        }
        catch (Exception error)
        {
            Console.WriteLine($"FAIL visor group {name}: {error}");
            Environment.ExitCode = 1;
        }
    }

    internal static void RunNightshadeAppearance()
    {
        var scene = AppearanceFixture() with { ShowEvents = true, ShowChat = true };
        var alternate = AlternateAppearance(scene);
        RunVisorCheck("catalog", () =>
        {
            var listed = (OverlaySkinCatalog.All, OverlaySkinCatalog.Listed);
            RequireAppearance(listed.All.All(p => Enum.IsDefined(p.Id)) && listed.Listed.All(p => Enum.IsDefined(p.Id))
                && listed.All.Count(p => p.Id == OverlaySkin.NightShadow) <= 1
                && !listed.All.Concat(listed.Listed).Any(p => p.Id.ToString().Equals("Alternate", StringComparison.OrdinalIgnoreCase)
                        || p.Id.ToString().Contains("NightShadowV2", StringComparison.OrdinalIgnoreCase)),
                "Night Shadow uses its existing skin identity");
            // D441 introduces one explicit Nightfall Signal registration in commercial builds.
            var expectedNightfall = listed.All.Any(p => p.Id == OverlaySkin.NightShadow) ? 1 : 0;
            RequireAppearance(listed.All.Count(p => p.Id == OverlaySkin.NightfallSignal) == expectedNightfall &&
                listed.Listed.Count(p => p.Id == OverlaySkin.NightfallSignal) == expectedNightfall,
                "D441 Nightfall Signal registration follows the commercial profiles");
            var saved = OverlayDisplaySettings.Default with { Skin = OverlaySkin.NightShadow, RequestedSkin = OverlaySkin.NightShadow };
            var resolved = OverlaySkinCatalog.ResolveForDrawing(OverlayDisplaySettings.Parse(saved.Serialize()), [OverlaySkinCatalog.NightShadowEntitlement]);
            var savedScene = AppearanceFixture(resolved.Settings);
            // 0.7.4 W5 (why the earlier "draws the default visor" no longer holds): 夜影 is offered again (user, 11-22 "3要"),
            // so the saved earlier choice is drawn with 夜影's visor look.
            var built = OverlaySkinCatalog.All.Any(p => p.Id == OverlaySkin.NightShadow);
            RequireAppearance(resolved.EffectiveSkin == OverlaySkin.Visor
                && savedScene.Style.Appearance == (built ? OverlayVisorAppearance.Alternate : OverlayVisorAppearance.Default),
                "persisted legacy selection draws 夜影's visor look");
        });

        RunVisorCheck("default rapid visibility", CheckDefaultRapidVisibility);
        RunVisorCheck("mixed chat color refresh", CheckMixedChatColorRefresh);
        var team = OverlayVisorDraw.DescribeModule(alternate, "team", AppearanceTime);
        if (team is null)
        {
            Console.WriteLine("SKIP optional visor appearance is absent from this build");
            return;
        }
        RunVisorCheck("chrome", () => CheckAppearanceChrome(scene, alternate));
        RunVisorCheck("offscreen fixture", () =>
        {
            using var surface = new AppearanceSurface();
            RunVisorCheck("pixels", () => CheckAppearancePixels(surface, scene, alternate));
            RunVisorCheck("marks", () => CheckAppearanceMarkPixels(surface, alternate));
            RunVisorCheck("codes", () => CheckAppearanceCodePixels(surface, alternate));
            RunVisorCheck("idle", () => CheckAppearanceIdle(surface, alternate));
            RunVisorCheck("long text", () => CheckAppearanceLongText(surface, alternate));
            RunVisorCheck("intro", () => CheckAppearanceTransition(surface, alternate));
            RunVisorCheck("motion", () => CheckAppearanceMotion(surface, scene, alternate));
            RunVisorCheck("transitions", () => CheckAppearanceTransitions(surface, scene, alternate));
            RunVisorCheck("banner", () => CheckAppearanceBand(surface, scene, alternate));
            RunVisorCheck("visibility pixels and motion", () => CheckAppearanceVisibility(surface, scene, alternate));
        });
        CheckAppearanceVisibilityWindows();
        RunVisorCheck("window refresh", CheckAppearanceWindowRefresh);
    }

    private static void CheckAppearanceChrome(OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        OverlayVisorDraw.ModuleChrome Chrome(OverlayVisorScene s, string id) =>
            OverlayVisorDraw.DescribeModule(s, id, AppearanceTime) ?? throw new InvalidOperationException(id);

        var team = Chrome(alternate, "team");
        RequireAppearance(team.Code == "20:47" && team.RefreshAt == AppearanceTime.AddSeconds(31)
            && !team.ReplaceMemberCounts && !team.ShowPageFooter, "members show HH:mm above the module, keep the counts line under the title (user 11-27: 要放回去) and suppress the footer");
        RequireAppearance(team.PageSquares == 0 && team.PageText == "", "one page draws no indicator");
        foreach (var pages in new[] { 2, 3 })
        {
            var small = Chrome(alternate with { PageCount = pages, PageIndex = 1 }, "team");
            RequireAppearance(small.PageSquares == pages && small.ActiveSquare == 1 && small.PageText == "",
                $"{pages} pages draw matching squares with one active");
        }
        foreach (var pages in new[] { 4, 12 })
        {
            var many = Chrome(alternate with { PageCount = pages, PageIndex = 3 }, "team");
            RequireAppearance(many.PageSquares == 0 && many.PageText == $"4/{pages} 页", $"{pages} pages draw a labelled fraction");
        }

        var moduleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>
        {
            ["team"] = new(1, 0.08f, 1), ["events"] = new(1, 0.15f, 1), ["chat"] = new(1, 0.15f, 1),
        };
        var atDefaults = alternate with { ModuleOpacity = moduleOpacity };
        var events = Chrome(atDefaults, "events");
        // 0.7.4 (D361): the plate is drawn at the slider value itself, the same for every module
        RequireAppearance(Math.Abs(events.PlateOpacity - 0.15f) < 0.0001f
            && Math.Abs(Chrome(atDefaults, "team").PlateOpacity - 0.08f) < 0.0001f
            && OverlayVisorDraw.DescribeModule(scene, "events", AppearanceTime) is null,
            "alternate plates take the slider value as their opacity");
        var full = Chrome(alternate with { ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity>() }, "events");
        var clear = Chrome(alternate with
        {
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["events"] = new(1, 0, 1) },
        }, "events");
        RequireAppearance(full.PlateOpacity == 1 && clear.PlateOpacity == 0, "event background slider reaches both endpoints");
        RequireAppearance(events.Code == "05" && Chrome(atDefaults, "chat").Code == "02"
            && events.RefreshAt is null && Chrome(atDefaults, "chat").RefreshAt is null, "event and chat codes are counts without a time refresh");
        var noAtmosphere = alternate with { Style = alternate.Style with { ModuleAtmosphere = false } };
        RequireAppearance(new[] { "team", "events", "chat" }.All(id => Chrome(alternate, id).Atmosphere && !Chrome(noAtmosphere, id).Atmosphere),
            "one module atmosphere value gates the optional static decorations across the side modules");
    }

    private static void CheckAppearancePixels(AppearanceSurface surface, OverlayVisorScene scene, OverlayVisorScene alternate)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock(), Only = "team" };
        byte[] Paint(OverlayVisorScene input)
        {
            surface.DrawSettled(renderer, input);
            return ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        }
        var labelled = scene with { PageLabel = "第 2 / 3 页" };
        var blank = labelled with { PageLabel = " " }; // keep the same row pitch and footer space
        RequireAppearance(!Paint(labelled).AsSpan().SequenceEqual(Paint(blank)), "default visor draws the footer");
        var paged = alternate with { PageLabel = labelled.PageLabel, PageIndex = 1, PageCount = 3 };
        var styled = Paint(paged);
        RequireAppearance(styled.AsSpan().SequenceEqual(Paint(paged with { PageLabel = " " })), "alternate footer does not draw pixels");
        RequireAppearance(!styled.AsSpan().SequenceEqual(Paint(paged with { Style = paged.Style with { ModuleAtmosphere = false } })),
            "disabling atmosphere changes the cached appearance");

        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        var chrome = OverlayVisorDraw.DescribeModule(paged, "team", AppearanceTime);
        var draw = new OverlayVisorDraw(painter, OverlayVisorDraw.ModuleStyle(paged.Style, chrome), false, 0)
        {
            Chrome = chrome, StatusStyle = paged.Style,
        };
        RequireAppearance(Enum.GetValues<OverlayVisorMemberState>().All(state => new[] { false, true }.All(sameServer =>
        {
            var member = new OverlayVisorMember("", "", "", "", state, false, sameServer);
            return draw.Dot(member).Equals(OverlayVisorDraw.MemberStatusColor(scene.Style, member));
        })), "member marks use unchanged status colors for every state");
    }

    private static void CheckAppearanceIdle(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var clock = new AppearanceClock();
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = clock };
        string Signature(string id) => (string)Get(AppearanceLayer(renderer, id), "Signature")!;
        alternate = alternate with { PageCount = 3, PageIndex = 0 };
        surface.DrawSettled(renderer, alternate);
        var redraws = renderer.Redraws;
        var scrollRedraws = renderer.ScrollRedraws;
        var events = Signature("events");
        var chat = Signature("chat");
        for (var frame = 21; frame <= 26; frame++)
        {
            clock.Now = AppearanceTime.AddSeconds(frame - 20);
            surface.Draw(renderer, alternate, frame);
            RequireAppearance(renderer.Redraws == redraws && renderer.ScrollRedraws == scrollRedraws && !renderer.Animating(frame),
                $"settled frame {frame - 20} skips redraws and requests no additional frame");
        }
        clock.Now = AppearanceTime.AddSeconds(31);
        surface.Draw(renderer, alternate, 51);
        RequireAppearance(renderer.Redraws == redraws + 1 && renderer.ScrollRedraws == scrollRedraws
            && events == Signature("events") && chat == Signature("chat") && renderer.NextRefreshAt == clock.Now.AddMinutes(1)
            && !renderer.Animating(51), "minute boundary redraws members only and schedules the next boundary");
        surface.Draw(renderer, alternate, 52);
        RequireAppearance(renderer.Redraws == redraws + 1 && !renderer.Animating(52), "same minute does not redraw again");
        surface.Draw(renderer, alternate with { PageIndex = 1 }, 53);
        RequireAppearance(renderer.Redraws == redraws + 2 && events == Signature("events") && chat == Signature("chat"),
            "member paging redraws only the member module");
        surface.Draw(renderer, alternate with { ShowTeam = false }, 54);
        RequireAppearance(renderer.NextRefreshAt is null, "hidden members do not schedule clock refreshes");
    }

    private static object AppearanceLayer(OverlayVisorRenderer renderer, string id) =>
        ((IDictionary)Get(renderer, "_layers")!)[id]!;

    private sealed class AppearanceLayerPixels
    {
        private readonly Matrix3x2 _transform;
        private readonly int _width, _height;
        private readonly byte[] _pixels;

        public AppearanceLayerPixels(AppearanceSurface surface, object layer, string pass)
            : this(surface, (ID2D1Bitmap1)Get(layer, pass)!, (Matrix3x2)Get(layer, "ScrollTransform")!)
        {
        }

        public AppearanceLayerPixels(AppearanceSurface surface, ID2D1Bitmap1 bitmap, Matrix3x2 transform)
        {
            _transform = transform;
            var size = bitmap.PixelSize;
            _width = size.Width;
            _height = size.Height;
            _pixels = ReadVisorPixels(surface.Context, bitmap, size.Width, size.Height);
        }

        public byte[] Raw => _pixels;
        public byte Alpha(int x, int y) => (byte)(Pixel(x, y) >> 24);
        public uint Pixel(int x, int y) => BitConverter.ToUInt32(_pixels, (y * _width + x) * 4);
        public uint PixelOrTransparent(int x, int y) =>
            (uint)x < (uint)_width && (uint)y < (uint)_height ? Pixel(x, y) : 0;

        public IEnumerable<(int X, int Y)> Area(float x0, float y0, float x1, float y1)
        {
            var start = Vector2.Transform(new(x0, y0), _transform);
            var end = Vector2.Transform(new(x1, y1), _transform);
            for (var y = (int)MathF.Floor(start.Y); y < MathF.Ceiling(end.Y); y++)
            for (var x = (int)MathF.Floor(start.X); x < MathF.Ceiling(end.X); x++)
                yield return (x, y);
        }

        public (int X, int Y) Point(float x, float y)
        {
            var at = Vector2.Transform(new(x, y), _transform);
            return ((int)MathF.Floor(at.X), (int)MathF.Floor(at.Y));
        }
    }

    private static void CheckAppearanceMarkPixels(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var member = alternate.Members[0] with { State = OverlayVisorMemberState.InGame };
        var scene = alternate with
        {
            ShowEvents = false, ShowChat = false,
            Style = alternate.Style with { ModuleAtmosphere = false, SizeFactor = 1 },
            ModuleOpacity = new Dictionary<string, OverlayVisorModuleOpacity> { ["team"] = new(1, 0, 1) },
        };
        foreach (var height in new[] { 1080, 1440 })
        {
            foreach (var state in new[] { OverlayVisorMemberState.InGame, OverlayVisorMemberState.AppOnly })
            {
                renderer.Render(surface.Bitmap, Vector2.Zero, scene with { Members = [member with { State = state }] },
                    height * 16 / 9, height, 20);
                var layer = AppearanceLayer(renderer, "team");
                var mark = ((OverlayVisorDraw.RingSpot[])Get(layer, "Rings")!)[0];
                var y = mark.Y - OverlayVisorDraw.ShipLine + 2;
                var pixels = new AppearanceLayerPixels(surface, layer, "Shapes");
                var center = pixels.Point(mark.X, y);
                var area = pixels.Area(mark.X - 9, y - 9, mark.X + 9, y + 9).ToArray();
                var covered = area.Where(p => pixels.Alpha(p.X, p.Y) >= 128).ToArray();
                var filled = state == OverlayVisorMemberState.InGame;
                RequireAppearance(covered.Length > 0 && (filled ? pixels.Alpha(center.X, center.Y) >= 230 : pixels.Alpha(center.X, center.Y) < 24),
                    $"{height}p member mark is {(filled ? "filled" : "hollow")}");
                if (!filled) continue;

                var across = area.Where(p => p.Y == center.Y).Sum(p => (int)pixels.Alpha(p.X, p.Y));
                var upright = area.Where(p => p.X == center.X).Sum(p => (int)pixels.Alpha(p.X, p.Y));
                var top = covered.Min(p => p.Y);
                var flat = covered.Count(p => p.Y == top);
                var scale = height / 1080f * OverlayVisorRenderer.Compact * OverlayVisorRenderer.Supersample;
                RequireAppearance(across > 1.10 * upright && across > 13 * scale * 255
                    && flat >= 0.38 * covered.Count(p => p.Y == center.Y),
                    $"{height}p mark has a longer vertex axis and a wide flat edge");
            }
        }
    }

    private static void CheckAppearanceCodePixels(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var events = alternate with { ShowTeam = false, ShowChat = false, Events = AppearanceEvents[..1] };
        for (var count = 1; count <= 2; count++)
        {
            surface.Draw(renderer, events with { Events = AppearanceEvents[..count] }, 20);
            var layer = AppearanceLayer(renderer, "events");
            var pixels = new AppearanceLayerPixels(surface, layer, "Text");
            var width = renderer.GroupWidths["events"];
            var right = (bool)Get(layer, "Right")!;
            bool HasText(float u0, float y0, float u1, float y1) =>
                pixels.Area(right ? width - u1 : u0, y0, right ? width - u0 : u1, y1)
                    .Any(p => pixels.Alpha(p.X, p.Y) > 32);
            RequireAppearance(!HasText(12, -35, 55, -16) && HasText(-39, -12, -19, 7) == (count == 2),
                $"{count} events leave the common code empty, with an outside count starting at two");
        }

        foreach (var right in new[] { false, true })
        {
            var team = alternate with
            {
                ShowEvents = false, ShowChat = false, PageIndex = 0, PageCount = 1,
                Spots = new Dictionary<string, OverlayVisorSpot> { ["team"] = OverlayVisorSpot.At(right ? "R-mid" : "L-mid") },
            };
            surface.Draw(renderer, team, 21);
            var layer = AppearanceLayer(renderer, "team");
            var oldText = new AppearanceLayerPixels(surface, layer, "Text");
            var oldShapes = new AppearanceLayerPixels(surface, layer, "Shapes");
            var width = renderer.TeamWidth;
            var area = oldText.Area(right ? width - 130 : 5, -34, right ? width - 5 : 130, -19).ToArray();
            surface.Draw(renderer, team with { PageIndex = 3, PageCount = 12 }, 22);
            var text = new AppearanceLayerPixels(surface, layer, "Text");
            var shapes = new AppearanceLayerPixels(surface, layer, "Shapes");
            var newText = area.Where(p => oldText.Alpha(p.X, p.Y) == 0 && text.Alpha(p.X, p.Y) > 48).ToArray();
            var red = area.Where(p =>
            {
                var color = shapes.Pixel(p.X, p.Y);
                return color != oldShapes.Pixel(p.X, p.Y) && ((color >> 16) & 255) > 170 && ((color >> 8) & 255) < 70;
            }).ToArray();
            RequireAppearance(newText.Length > 0 && red.Length > 0 && red.Max(p => p.X) < newText.Min(p => p.X),
                $"{(right ? "right" : "left")} numeric page mark sits before the page text");
        }
    }

    private static void CheckAppearanceLongText(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        var longText = new string('W', 90);
        var member = alternate.Members[0] with { Name = longText, Ship = longText, Place = "A" };
        var scene = alternate with
        {
            Members = [member], MembersAutoWidth = true, MembersWidth = 220,
            Chat = [new("Aster", longText, 1)], ChatAutoWidth = false, ChatWidth = 220, ShowEvents = false,
            ShowNotice = false,
        };
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        string ScrollKey(string id) => (string)Get(AppearanceLayer(renderer, id), "ScrollKey")!;
        surface.Draw(renderer, scene, 100);
        var teamStart = ScrollKey("team");
        var chatStart = ScrollKey("chat");
        RequireAppearance(renderer.ScrollFields == 3 && renderer.Animating(100), "narrow member and chat columns start scrolling");
        string LaneTwo() => ScrollKey("team").Split('|')[0].Split(',')[1];
        surface.Draw(renderer, scene, 104.00);
        RequireAppearance(teamStart != ScrollKey("team") && chatStart != ScrollKey("chat"), "overlong member and chat text both move");
        RequireAppearance(LaneTwo() == "0" && renderer.Animating(104), "second lane is still waiting just before 4.05 seconds");
        surface.Draw(renderer, scene, 104.10);
        RequireAppearance(LaneTwo() != "0", "second lane starts moving after its wait");
        var playback = (System.Collections.IDictionary)Get(renderer, "_marqueePlayback")!;
        double Start(string id) => (double)Get(playback[id]!, "StartedAt")!;
        var teamAt = Start("team");
        var chatAt = Start("chat");
        var chatFields = (OverlayVisorDraw.ScrollField[])Get(AppearanceLayer(renderer, "chat"), "Scrolls")!;
        var chatRepeatAt = chatAt + AppearanceScrollCycle(chatFields.Single());
        surface.Draw(renderer, scene, chatRepeatAt + 0.5);
        RequireAppearance(ScrollKey("chat") == chatStart, "the chat marquee returns to its leading hold");
        surface.Draw(renderer, scene, chatRepeatAt + 2.2);
        RequireAppearance(ScrollKey("chat") != chatStart, "the unchanged chat marquee advances on the next cycle");

        void AssertContinuous(double at, string change)
        {
            surface.Draw(renderer, scene, at);
            RequireAppearance(renderer.Animating(at) && Start("team") == teamAt && Start("chat") == chatAt,
                $"{change}: unchanged text keeps its clock and continues to scroll");
        }

        AssertContinuous(1001, "settled text");
        var oldLayer = AppearanceLayer(renderer, "team");
        scene = scene with { Style = scene.Style with { SizeFactor = scene.Style.SizeFactor * 1.1f } };
        surface.Draw(renderer, scene, 1010);
        RequireAppearance(!ReferenceEquals(oldLayer, AppearanceLayer(renderer, "team")), "scaling rebuilds the layer");
        AssertContinuous(1011, "scale only");

        scene = scene with { MembersWidth = 180, ChatWidth = 180 };
        surface.Draw(renderer, scene, 1020);
        AssertContinuous(1021, "column width only");

        // Seed the eased width from a wider second column. Only the layout changes as it narrows.
        var columns = (OverlayVisorColumnWidths)Get(renderer, "_columns")!;
        var wider = renderer.TeamColumns.ToArray();
        wider[1] += 20;
        columns.Reset();
        columns.Update(wider, 1030);
        surface.Draw(renderer, scene, 1031);
        surface.Draw(renderer, scene, 1037);
        RequireAppearance(columns.Narrowing && renderer.ScrollFields == 1, "narrowing temporarily clips the two member fields");
        surface.Draw(renderer, scene, 1038);
        RequireAppearance(renderer.ScrollFields == 3, "unclipped member fields return to the marquee");
        AssertContinuous(1039, "temporary clipping");

        scene = scene with { Members = [member with { Name = longText + "!" }] };
        surface.Draw(renderer, scene, 1050);
        RequireAppearance(ScrollKey("team") == teamStart && Start("team") == 1050 && Start("chat") == chatAt,
            "changed member text resets only the member marquee");
        surface.Draw(renderer, scene, 1052);
        RequireAppearance(renderer.Animating(1052) && ScrollKey("team") != teamStart && Start("chat") == chatAt,
            "changed member text advances while the chat keeps its own phase");
    }

    [DllImport("user32.dll", EntryPoint = "SendMessageW")]
    private static extern IntPtr SendVisorTestMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);

    private static void CheckAppearanceWindowRefresh()
    {
        foreach (var action in new[] { "hide", "close", "dispose", "fallback", "hide-armed", "burst", "overlap" })
        {
            var completion = new TaskCompletionSource();
            var thread = new Thread(() =>
            {
                var dispatcher = Dispatcher.CurrentDispatcher;
                try
                {
                    using var source = new HwndSource(new HwndSourceParameters("Visor refresh regression")
                    {
                        Width = 1, Height = 1, WindowStyle = unchecked((int)0x80000000), // hidden WS_POPUP
                    });
                    using var window = Window(1, 480, 320, tweak: s => s with { EnableStartupTransition = true, Skin = OverlaySkin.Visor });
                    var type = window.GetType();
                    object? Field(string name) => type.GetField(name, All)!.GetValue(window);
                    void SetField(string name, object? value) => type.GetField(name, All)!.SetValue(window, value);
                    void TimeChange() => SendVisorTestMessage(source.Handle, 0x001E, IntPtr.Zero, IntPtr.Zero);
                    SetField("_renderDispatcher", dispatcher);
                    SetField("_isVisible", true);
                    SetField("_firstFrameCommitted", 1);
                    SetField("_source", source);
                    // a visor frame state, so a clock refresh goes on to draw (the draw itself stops early: no surface)
                    if (action != "fallback") SetField("_state", Call(window, "BuildFrameState"));
                    int Draws() => (int)Field("_drawFrameCalls")!;
                    Call(window, "ScheduleVisorRefresh", DateTimeOffset.UtcNow.AddMinutes(1), false);
                    RequireAppearance(Field("_visorRefreshTimer") is DispatcherTimer { IsEnabled: true }, $"{action} starts with a pending minute");
                    TimeChange();
                    var pending = (DispatcherOperation?)Field("_visorClockRefresh");
                    RequireAppearance(pending?.Status == DispatcherOperationStatus.Pending, $"{action} starts with a pending window message");

                    if (action is "burst" or "hide-armed" or "overlap")
                    {
                        TimeChange();
                        RequireAppearance(ReferenceEquals(pending, Field("_visorClockRefresh")), "messages share the pending operation");
                        dispatcher.Invoke(() => { }, DispatcherPriority.ContextIdle);
                        var timer = (DispatcherTimer)Field("_visorClockTimer")!;
                        RequireAppearance(timer.IsEnabled && pending!.Status == DispatcherOperationStatus.Completed,
                            "the pending operation arms the coalescing window");
                        void Wait(TimeSpan span)
                        {
                            var wait = new DispatcherFrame();
                            var deadline = new DispatcherTimer(DispatcherPriority.ContextIdle, dispatcher) { Interval = span };
                            deadline.Tick += (_, _) => { deadline.Stop(); wait.Continue = false; };
                            deadline.Start();
                            Dispatcher.PushFrame(wait);
                        }
                        if (action == "overlap")
                        {
                            // the minute comes due inside the notice window: it refreshes, and ends the window early
                            var draws = Draws();
                            Call(window, "RefreshVisorClock", true);
                            RequireAppearance(Draws() == draws + 1 && !timer.IsEnabled, "the minute refresh draws and ends the notice window");
                            Call(window, "ScheduleVisorRefresh", DateTimeOffset.UtcNow.AddMinutes(1), false); // as the drawn frame does
                            TimeChange();
                            RequireAppearance(Field("_visorClockRefresh") is null, "a notice still inside the first notice's window is covered");
                            Wait(timer.Interval * 2.5);
                            RequireAppearance(Draws() == draws + 1, "the overlapping minute and notices refresh exactly once");
                            // a real zone change right after the early refresh is not swallowed by the quiet window
                            Call(window, "RefreshVisorClock", true);
                            Call(window, "ScheduleVisorRefresh", DateTimeOffset.UtcNow.AddMinutes(1), false);
                            SetField("_visorClockQuietUntil", Environment.TickCount64 + 10_000);
                            window.VisorZoneKey = () => "zone after the refresh";
                            TimeChange();
                            RequireAppearance(Field("_visorClockRefresh") is DispatcherOperation { Status: DispatcherOperationStatus.Pending },
                                "a zone that changed after the early refresh opens a new window");
                            Wait(timer.Interval * 2.5);
                            RequireAppearance(Draws() == draws + 3, "and that window refreshes once");
                            SetField("_visorClockQuietUntil", 0L);
                            Call(window, "ScheduleVisorRefresh", DateTimeOffset.UtcNow.AddMinutes(1), false); // as the drawn frame does
                            TimeChange();
                            RequireAppearance(Field("_visorClockRefresh") is DispatcherOperation { Status: DispatcherOperationStatus.Pending },
                                "a notice after the window opens a new one");
                        }
                        if (action == "burst")
                        {
                            var ticks = 0;
                            timer.Tick += (_, _) => ticks++;
                            var draws = Draws();
                            TimeChange();
                            SendVisorTestMessage(source.Handle, 0x0218, new IntPtr(0x0012), IntPtr.Zero);
                            RequireAppearance(Field("_visorClockRefresh") is null, "more notifications share the armed window");
                            Wait(timer.Interval * 2.5);
                            RequireAppearance(ticks == 1 && !timer.IsEnabled && Draws() == draws + 1,
                                "a burst triggers exactly one refresh, and it reaches the draw");
                        }
                    }

                    if (action is "hide" or "hide-armed" or "overlap") window.SetVisible(false);
                    else if (action == "close")
                    {
                        // Exercise the close-animation branch regardless of this test desktop's motion policy.
                        RequireAppearance(Call(window, "TryBeginVisorClose", true) is true, "close starts the visor animation");
                    }
                    else if (action == "dispose")
                    {
                        // Keep the independently owned HWND alive to detect a hook left attached by Dispose.
                        SetField("_source", null);
                        window.Dispose();
                    }
                    else if (action == "fallback")
                    {
                        CheckAppearanceDeviceFallback(window, source);
                    }

                    if (action is "hide" or "hide-armed" or "close" or "overlap")
                        dispatcher.Invoke(() => { }, DispatcherPriority.Normal);
                    if (action == "close")
                        RequireAppearance(Field("_visorClosing") is true && Field("_disposed") is false
                            && Field("_visorCloseAt") is double at && double.IsFinite(at), "the close animation reached its first frame");
                    if (action is "hide" or "close" or "dispose" or "fallback")
                        RequireAppearance(pending!.Status == DispatcherOperationStatus.Aborted, $"{action} aborts the original operation");
                    RequireAppearance(Field("_visorRefreshTimer") is DispatcherTimer { IsEnabled: false }
                        && Field("_visorClockTimer") is not DispatcherTimer { IsEnabled: true }
                        && Field("_visorRefreshAt") is null && Field("_visorClockSource") is null
                        && Field("_visorClockRefresh") is null, $"{action} clears clock and minute scheduling");
                    TimeChange();
                    RequireAppearance(Field("_visorClockRefresh") is null, $"{action} detached the clock hook from the live HWND");
                    completion.SetResult();
                }
                catch (Exception error) { completion.SetException(error); }
                finally { dispatcher.InvokeShutdown(); }
            }) { IsBackground = true };
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            completion.Task.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
        }
    }

    private static void CheckAppearanceDeviceFallback(OverlayCompositionHudWindow window, HwndSource source)
    {
        var type = window.GetType();
        void Set(string name, object? value) => type.GetField(name, All)!.SetValue(window, value);

        using var d3d = D3D11.D3D11CreateDevice(DriverType.Hardware, DeviceCreationFlags.BgraSupport,
            [Vortice.Direct3D.FeatureLevel.Level_11_0]);
        using var dxgi = d3d.QueryInterface<IDXGIDevice>();
        var composition = DComp.DCompositionCreateDevice<IDCompositionDevice>(dxgi);
        Set("_compositionDevice", composition);
        composition.CreateTargetForHwnd(source.Handle, true, out var target);
        Set("_target", target);
        composition.CreateVisual(out var root);
        Set("_rootVisual", root);
        composition.CreateSurface(1, 1, Format.B8G8R8A8_UNorm, AlphaMode.Premultiplied, out var surface);
        Set("_surface", surface);
        root.SetContent(surface);
        target.SetRoot(root);
        composition.Commit().CheckError();

        var factory = D2D1.D2D1CreateFactory<ID2D1Factory1>();
        Set("_d2dFactory", factory);
        var device = factory.CreateDevice(dxgi);
        Set("_d2dDevice", device);
        var context = device.CreateDeviceContext(DeviceContextOptions.None);
        Set("_d2dDeviceContext", context);
        Set("_pixelWidth", 1);
        Set("_pixelHeight", 1);

        var state = Call(window, "BuildFrameState")!;
        state.GetType().GetProperty("ModuleDrawOrder")!.SetValue(state, Array.Empty<string>());
        Set("_state", state);
        var writeFactory = Vortice.DirectWrite.DWrite.DWriteCreateFactory<Vortice.DirectWrite.IDWriteFactory5>();
        Set("_visorWriteFactory", writeFactory);
        var renderer = new OverlayVisorRenderer(context, writeFactory);
        Set("_visorRenderer", renderer);
        renderer.GetType().GetField("_scrolling", All)!.SetValue(renderer, true);
        var scheduler = new OverlayFrameScheduler(source.Dispatcher, () => Call(window, "RenderAnimationFrame"));
        Set("_frameScheduler", scheduler);
        scheduler.Start(30);

        // A missing layout fails scene construction only on the visor path. The legacy pass can still commit.
        var layout = Get(window, "_layout");
        Set("_layout", null);
        try { Call(window, "DrawFrame"); }
        finally { Set("_layout", layout); }
        RequireAppearance(Get(window, "_glowDevicePathDisabled") is true && renderer.Animating(0),
            "the failed visor draw switches to legacy with stale renderer motion");
        Call(window, "RenderAnimationFrame");
        RequireAppearance(Get(scheduler, "_active") is 0, "the frame scheduler stops after fallback");
    }

    private static void CheckAppearanceTransition(AppearanceSurface surface, OverlayVisorScene alternate)
    {
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var rally = alternate with { ShowNotice = true };
        foreach (var now in new[] { 1.05, 1.32, 1.50, 2.10 })
            surface.Draw(renderer, rally with { OpenAt = 1 }, now);
        var pixels = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        RequireAppearance(pixels.Any(value => value != 0), "opening settles on visible modules and rally");
        surface.Draw(renderer, rally with { CloseAt = 3 }, 3.04);
        surface.Draw(renderer, rally with { CloseAt = 3 }, 3.42);
        pixels = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
        RequireAppearance(pixels.All(value => value == 0), "closing clears every module and rally");
    }
}
