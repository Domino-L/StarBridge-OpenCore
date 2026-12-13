using System.Globalization;
using System.IO;
using System.Numerics;
using System.Security.Cryptography;
using System.Windows.Media.Imaging;
using Media = System.Windows.Media;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectWrite;
using Vortice.DXGI;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private const int ShopCardSceneWidth = 1300, ShopCardSceneHeight = 1060, ShopCardTop = 30;
    private static readonly DateTimeOffset ShopCaptureTime = new(2026, 11, 21, 20, 50, 0, TimeSpan.Zero);

    private sealed record ShopLocale(string Id, string Title, string Total, string Server, string[] Counts,
        string[] Statuses, string Ship, string FirstPlace, string SecondPlace);

    private static readonly ShopLocale[] ShopLocales =
    [
        new("zh-CN", "示例组织", "共 6 人", "美服 #001", ["在线", "游戏中", "同服"],
            ["暂离", "应用在线", "离线"], "F8C 闪电", "新巴贝奇", "18 区"),
        new("zh-TW", "示例組織", "共 6 人", "美服 #001", ["在線", "遊戲中", "同服"],
            ["暫離", "應用在線", "離線"], "F8C 閃電", "新巴貝奇", "18 區"),
        new("en", "Example Organization", "6 members", "US #001", ["online", "in game", "same server"],
            ["Away", "App online", "Offline"], "F8C Lightning", "New Babbage", "Area18"),
    ];

    private static OverlayVisorScene ShopCardFixture()
    {
        using var window = Window(5, ShopCardSceneWidth, ShopCardSceneHeight,
            tweak: s => s with { VisorSize = OverlayVisorSize.Large });
        var scene = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
        return scene with
        {
            ShowEvents = true, ShowChat = true,
            Events = [new("到达", "Vega 到达奥里森", "20:41", 1, 1), new("换船", "Lyra 换乘 Cutlass Black", "20:39", 1, 1)],
            Chat = [new("Aster", "准备完成，正在前往集合点。", 1)],
            ShowNotice = true, NoticeTitle = "舰队召集", NoticeBody = "今晚八点奥里森集合",
            NoticeTimer = "剩余 27:30", NoticeHint = "", NoticeIsRally = true,
        };
    }

    private static OverlayVisorScene ShopRoster(OverlayVisorScene scene, OverlayVisorAppearance look,
        string appearance, ShopLocale locale) => scene with
    {
        Style = scene.Style with { Appearance = look },
        TeamTitle = locale.Title, TeamCount = locale.Total, YouAt = locale.Server, CountLabels = locale.Counts,
        Online = 4, InGame = 2, SameServer = 1, PageLabel = "", PageIndex = 0, PageCount = 1,
        Members =
        [
            new(appearance + "-01", locale.Ship, locale.FirstPlace, "", OverlayVisorMemberState.InGame,
                false, true, OverlayVisorVitals.Alive, 1),
            new(appearance + "-02", locale.Id == "en" ? "Idris-P" : "伊德里斯-P", locale.SecondPlace, "",
                OverlayVisorMemberState.InGame, false, false, OverlayVisorVitals.Alive, 0.5f),
            new(appearance + "-03", "", "—", locale.Statuses[0], OverlayVisorMemberState.Away, false, false),
            new(appearance + "-04", "", "—", locale.Statuses[1], OverlayVisorMemberState.AppOnly, false, false),
            new(appearance + "-05", "", "—", locale.Statuses[2], OverlayVisorMemberState.Offline, false, false),
        ],
    };

    internal static void ShopAppearanceArt(string output)
    {
        const int cardWidth = 2000, cardHeight = 760, heroWidth = 2400, heroHeight = 920;
        var fixture = ShopCardFixture();
        var night = ShopRoster(fixture, OverlayVisorAppearance.Alternate, "夜影", ShopLocales[0]);
        var verdict = ShopRoster(fixture, OverlayVisorAppearance.Alternate2, "裁决", ShopLocales[0]);
        foreach (var scene in new[] { night, verdict })
            RequireAppearance(OverlayVisorDraw.DescribeModule(scene, "team", ShopCaptureTime)?.Code == "20:50",
                $"{scene.Style.Appearance}: shop fixture uses the commercial 20:50 clock");

        using var d3d = D3D11.D3D11CreateDevice(DriverType.Hardware, DeviceCreationFlags.BgraSupport, [Vortice.Direct3D.FeatureLevel.Level_11_0]);
        using var dxgi = d3d.QueryInterface<IDXGIDevice>();
        using var factory = D2D1.D2D1CreateFactory<ID2D1Factory1>();
        using var device = factory.CreateDevice(dxgi);
        using var dc = device.CreateDeviceContext(DeviceContextOptions.None);
        using var dw = DWrite.DWriteCreateFactory<IDWriteFactory5>();
        dc.SetDpi(96, 96);

        var pf = new Vortice.DCommon.PixelFormat(Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
        ID2D1Bitmap1 Surface(int w, int h) => dc.CreateBitmap(new SizeI(w, h), IntPtr.Zero, 0,
            new BitmapProperties1(pf, 96, 96, BitmapOptions.Target));
        OverlayVisorRenderer Renderer() => new(dc, dw) { Clock = new AppearanceClock { Now = ShopCaptureTime } };

        Directory.CreateDirectory(output);
        using var card = Surface(cardWidth, cardHeight);
        var cardOffset = new Vector2((cardWidth - ShopCardSceneWidth) / 2f, -ShopCardTop);
        foreach (var (scene, filename) in new[] { (night, "NightShadow.png"), (verdict, "Verdict-card-fixed-roster.png") })
        {
            using var renderer = Renderer();
            foreach (var time in new[] { 10, 20, 30 })
                renderer.Render(card, cardOffset, scene, ShopCardSceneWidth, ShopCardSceneHeight, time);
            Save(dc, card, null, cardWidth, cardHeight, Path.Combine(output, filename));
        }

        var frames = Path.Combine(output, "nightshade-hero-frames");
        Directory.CreateDirectory(frames);
        using (var hero = Surface(heroWidth, heroHeight))
        using (var renderer = Renderer())
        {
            const int fps = 30, chosenFrame = 14;
            const double start = 40;
            var opening = night with { ModuleMotion = true, OpenAt = start };
            for (var frame = 0; frame <= 18; frame++)
            {
                renderer.Render(hero, Vector2.Zero, opening, heroWidth, heroHeight, start + frame / (double)fps);
                if (frame < 9) continue;
                var filename = Path.Combine(frames, $"frame-{frame:D3}.png");
                Save(dc, hero, null, heroWidth, heroHeight, filename);
                if (frame == chosenFrame)
                    File.Copy(filename, Path.Combine(output, "NightShadow-hero-opening-2400x920.png"), overwrite: true);
            }
        }

        const int scale = 2, guard = 64, border = 24;
        const int sceneW = ShopCardSceneWidth * scale, sceneH = ShopCardSceneHeight * scale;
        const int viewportW = sceneW + 2 * guard, viewportH = sceneH + 2 * guard;
        using var viewport = Surface(viewportW, viewportH);
        var looks = new (string Id, OverlayVisorAppearance Look, string[] Names)[]
        {
            ("Visor", OverlayVisorAppearance.Default, ["面罩投影", "面罩投影", "Visor"]),
            ("NightShadow", OverlayVisorAppearance.Alternate, ["夜影", "夜影", "Night Shadow"]),
            ("Verdict", OverlayVisorAppearance.Alternate2, ["裁决", "裁決", "Verdict"]),
        };
        foreach (var (id, look, names) in looks)
        for (var i = 0; i < ShopLocales.Length; i++)
        {
            var locale = ShopLocales[i];
            var scene = ShopRoster(fixture, look, names[i], locale) with
            {
                ShowEvents = false, ShowChat = false, ShowNotice = false, DirectMessage = null, ModuleMotion = false,
            };
            using var renderer = Renderer();
            renderer.Only = "team";
            renderer.Render(viewport, new Vector2(guard), scene, sceneW, sceneH, 10);
            RequireAppearance(renderer.Tilted.ContainsKey("team") && renderer.LastFrameRingComposed && renderer.RingFlashes == 0,
                $"{id}/{locale.Id}: native tilted member plane and settled rings");
            var pixels = ReadVisorPixels(dc, viewport, viewportW, viewportH);
            var bounds = ShopAlphaBounds(pixels, viewportW, viewportH, border);
            using var crop = Surface(bounds.Width, bounds.Height);
            dc.Target = crop;
            dc.BeginDraw();
            dc.Clear(new Color4(0, 0, 0, 0));
            dc.DrawBitmap(viewport, new Rect(0, 0, bounds.Width, bounds.Height), 1,
                BitmapInterpolationMode.NearestNeighbor, new Rect(bounds.X, bounds.Y, bounds.Width, bounds.Height));
            dc.EndDraw().CheckError();
            dc.Target = null;
            Save(dc, crop, null, bounds.Width, bounds.Height, Path.Combine(output, $"{id}-members-{locale.Id}.png"));
        }
    }

    private const int NightHeroWidth = 2400, NightHeroHeight = 920;
    private static readonly Media.Color NightHeroBackground = Media.Color.FromRgb(8, 9, 12);

    internal static void NightshadeShopHero(string output)
    {
        const int scale = 2, guard = 96;
        const int sceneW = ShopCardSceneWidth * scale, sceneH = ShopCardSceneHeight * scale;
        const int surfaceW = sceneW + 2 * guard, surfaceH = sceneH + 2 * guard;
        const double start = 40, teamLanding = OverlayVisorRenderer.BracketLock, stillSeconds = 2;
        var team = ShopRoster(ShopCardFixture(), OverlayVisorAppearance.Alternate, "夜影", ShopLocales[0]) with
        {
            ShowTeam = true, ShowEvents = false, EventsPlaced = false, ShowChat = false, ChatPlaced = false,
            ShowNotice = false, DirectMessage = null, ModuleMotion = true,
        };
        RequireAppearance(OverlayVisorDraw.DescribeModule(team, "team", ShopCaptureTime)?.Code == "20:50",
            "Nightshade shop hero requires the commercial appearance and D215 clock");

        using var d3d = D3D11.D3D11CreateDevice(DriverType.Hardware, DeviceCreationFlags.BgraSupport,
            [Vortice.Direct3D.FeatureLevel.Level_11_0]);
        using var dxgi = d3d.QueryInterface<IDXGIDevice>();
        using var factory = D2D1.D2D1CreateFactory<ID2D1Factory1>();
        using var device = factory.CreateDevice(dxgi);
        using var dc = device.CreateDeviceContext(DeviceContextOptions.None);
        using var dw = DWrite.DWriteCreateFactory<IDWriteFactory5>();
        dc.SetDpi(96, 96);
        var pf = new Vortice.DCommon.PixelFormat(Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
        using var viewport = dc.CreateBitmap(new SizeI(surfaceW, surfaceH), IntPtr.Zero, 0,
            new BitmapProperties1(pf, 96, 96, BitmapOptions.Target));
        using var renderer = new OverlayVisorRenderer(dc, dw) { Clock = new AppearanceClock { Now = ShopCaptureTime } };

        void Draw(OverlayVisorRenderer target, OverlayVisorScene scene, double seconds) =>
            target.Render(viewport, new Vector2(guard), scene, sceneW, sceneH, start + seconds);
        byte[] Read() => ReadVisorPixels(dc, viewport, surfaceW, surfaceH);
        var report = new List<string>
        {
            "# CX-074 夜影商店主推图",
            "",
            $"场景由 {ShopCardSceneWidth}×{ShopCardSceneHeight} 放大 {scale} 倍到 {sceneW}×{sceneH}，按真实相机和倾斜渲染。",
            $"四周各留 {guard} px，裁切框坐标以 {surfaceW}×{surfaceH} 离屏画布左上角为原点。",
            "成员为 D215 固定名单，时钟为 20:50。A 仅启用成员模块，光束在开场 0.320 秒抵达。B 同一帧渲染事件与成员。",
            "两组裁切均取停稳后的投影边界，等比缩放到目标高度或宽度上限，再按主体中心对齐构图。",
            "A 的高度目标为画面 66%，主体投影中心位于横向 83%。左侧 45% 留黑，上下边缘与场景右边缘渐隐。",
            "B 通过真实右侧自由锚点将事件放到成员左侧，相距 54 设计单位，事件顶部低 22 设计单位。主体高度目标为 72%，中心位于横向 72%。",
            "",
        };

        (float X, float Y) teamPosition;
        using (var measure = new OverlayVisorRenderer(dc, dw) { Clock = renderer.Clock, Only = "team" })
        {
            Draw(measure, team with { ModuleMotion = false }, 0);
            teamPosition = measure.Positions["team"];
        }
        var teamBounds = ShopAlphaBounds(Read(), surfaceW, surfaceH, 4);
        var cropA = NightHeroCrop(teamBounds, 0.66, NightHeroWidth * 0.83, NightHeroWidth * 0.35);
        var rightEdge = (guard + sceneW - cropA.X) / cropA.Width;
        var opening = team with { OpenAt = start };
        Directory.CreateDirectory(output);
        var captures = new List<(double Seconds, BitmapSource Picture)>();
        var images = new List<string>();
        Draw(renderer, opening, 0);
        foreach (var offset in new[] { 0.020, 0.045, 0.085, 0.135, 0.200, 0.300 })
        {
            var seconds = teamLanding + offset;
            Draw(renderer, opening, seconds);
            var picture = NightHeroPicture(Read(), surfaceW, surfaceH, cropA, rightEdge);
            captures.Add((seconds, picture));
            WritePicture($"NightShadow-hero-A-{seconds.ToString("0.000", CultureInfo.InvariantCulture)}.png",
                picture, NightHeroSeconds(seconds), new PngBitmapEncoder());
        }

        var pair = team with
        {
            ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..3],
            Spots = new Dictionary<string, OverlayVisorSpot>(team.Spots)
            {
                ["events"] = new(null, teamPosition.X - 54, teamPosition.Y + 22, Right: true),
            },
        };
        using var settled = new OverlayVisorRenderer(dc, dw) { Clock = renderer.Clock };
        Draw(settled, pair with { OpenAt = start }, 0);
        Draw(settled, pair with { OpenAt = start }, stillSeconds);
        RequireAppearance(settled.Tilted.ContainsKey("team") && settled.Tilted.ContainsKey("events") &&
            settled.Positions["events"].X + settled.Sizes["events"].Item1 < settled.Positions["team"].X,
            "Nightshade shop hero B requires two side-by-side projected modules");
        var stillPixels = Read();
        var pairBounds = ShopAlphaBounds(stillPixels, surfaceW, surfaceH, 4);
        var cropB = NightHeroCrop(pairBounds, 0.72, NightHeroWidth * 0.72, NightHeroWidth * 0.52);
        WritePicture("NightShadow-hero-B-1.png", NightHeroPicture(stillPixels, surfaceW, surfaceH, cropB),
            NightHeroSeconds(stillSeconds), new PngBitmapEncoder());
        WritePicture("NightShadow-hero-A-candidates.jpg", NightHeroContactSheet(captures),
            string.Join("、", captures.Select(frame => NightHeroSeconds(frame.Seconds))), new JpegBitmapEncoder { QualityLevel = 93 });

        report.Add($"- A 裁切框 {NightHeroRect(cropA)}，成员投影边界 {NightHeroRect(teamBounds)}。");
        report.Add($"- B 裁切框 {NightHeroRect(cropB)}，双模块投影边界 {NightHeroRect(pairBounds)}。");
        report.AddRange(["", "| 文件 | 开场秒数 | 尺寸 | SHA-256 |", "| --- | --- | --- | --- |"]);
        report.AddRange(images);
        File.WriteAllLines(Path.Combine(output, "result.md"), report);

        void WritePicture(string name, BitmapSource picture, string seconds, BitmapEncoder encoder)
        {
            var path = Path.Combine(output, name);
            encoder.Frames.Add(BitmapFrame.Create(picture));
            using (var target = File.Create(path))
                encoder.Save(target);
            using var source = File.OpenRead(path);
            var hash = Convert.ToHexString(SHA256.HashData(source)).ToLowerInvariant();
            images.Add($"| {name} | {seconds} | {picture.PixelWidth}×{picture.PixelHeight} | `{hash}` |");
        }
    }

    private static System.Windows.Rect NightHeroCrop(System.Windows.Int32Rect bounds, double heightFraction,
        double centerX, double maxWidth)
    {
        var zoom = Math.Min(NightHeroHeight * heightFraction / bounds.Height, maxWidth / bounds.Width);
        return new(bounds.X + bounds.Width / 2.0 - centerX / zoom,
            bounds.Y + bounds.Height / 2.0 - NightHeroHeight / (2 * zoom), NightHeroWidth / zoom, NightHeroHeight / zoom);
    }

    private static string NightHeroRect(System.Windows.Rect rect) =>
        FormattableString.Invariant($"(x {rect.X:0.00}, y {rect.Y:0.00}, 宽 {rect.Width:0.00}, 高 {rect.Height:0.00})");

    private static string NightHeroRect(System.Windows.Int32Rect rect) =>
        NightHeroRect(new System.Windows.Rect(rect.X, rect.Y, rect.Width, rect.Height));

    private static string NightHeroSeconds(double seconds) => seconds.ToString("0.000", CultureInfo.InvariantCulture);

    private static BitmapSource NightHeroPicture(byte[] pixels, int width, int height, System.Windows.Rect crop,
        double? sceneRightEdge = null)
    {
        var source = BitmapSource.Create(width, height, 96, 96, Media.PixelFormats.Pbgra32, null, pixels, width * 4);
        var visual = new Media.DrawingVisual();
        using (var drawing = visual.RenderOpen())
        {
            var frame = new System.Windows.Rect(0, 0, NightHeroWidth, NightHeroHeight);
            drawing.DrawRectangle(new Media.SolidColorBrush(NightHeroBackground), null, frame);
            var zoom = NightHeroWidth / crop.Width;
            drawing.DrawImage(source, new System.Windows.Rect(-crop.X * zoom, -crop.Y * zoom, width * zoom, height * zoom));
            if (sceneRightEdge is double right)
            {
                var transparent = Media.Color.FromArgb(0, NightHeroBackground.R, NightHeroBackground.G, NightHeroBackground.B);
                Fade(new(0.45, 0), new(0.62, 0), frame);
                Fade(new(right - 0.002, 0), new(right - 0.023, 0), frame);
                Fade(new(0, 0), new(0, 0.17), new(0, 0, NightHeroWidth, NightHeroHeight * 0.17));
                Fade(new(0, 1), new(0, 0.83), new(0, NightHeroHeight * 0.83, NightHeroWidth, NightHeroHeight * 0.17));

                void Fade(System.Windows.Point opaque, System.Windows.Point clear, System.Windows.Rect area)
                {
                    var gradient = new Media.LinearGradientBrush(NightHeroBackground, transparent, opaque, clear)
                    {
                        MappingMode = Media.BrushMappingMode.Absolute,
                        StartPoint = new(opaque.X * NightHeroWidth, opaque.Y * NightHeroHeight),
                        EndPoint = new(clear.X * NightHeroWidth, clear.Y * NightHeroHeight),
                    };
                    drawing.DrawRectangle(gradient, null, area);
                }
            }
        }
        return RenderNightHeroVisual(visual, NightHeroWidth, NightHeroHeight);
    }

    private static BitmapSource NightHeroContactSheet(IReadOnlyList<(double Seconds, BitmapSource Picture)> frames)
    {
        const int columns = 2, cellWidth = 600, cellHeight = 256, margin = 12, previewWidth = cellWidth - 2 * margin;
        const double previewHeight = previewWidth * (double)NightHeroHeight / NightHeroWidth;
        var width = columns * cellWidth;
        var height = ((frames.Count + columns - 1) / columns) * cellHeight;
        var visual = new Media.DrawingVisual();
        using (var drawing = visual.RenderOpen())
        {
            drawing.DrawRectangle(new Media.SolidColorBrush(Media.Color.FromRgb(22, 24, 28)), null,
                new System.Windows.Rect(0, 0, width, height));
            for (var i = 0; i < frames.Count; i++)
            {
                var (seconds, picture) = frames[i];
                var x = i % columns * cellWidth + margin;
                var y = i / columns * cellHeight + margin;
                drawing.DrawImage(picture, new System.Windows.Rect(x, y, previewWidth, previewHeight));
                var label = new Media.FormattedText($"{NightHeroSeconds(seconds)} s", CultureInfo.InvariantCulture,
                    System.Windows.FlowDirection.LeftToRight, new Media.Typeface("Segoe UI"),
                    15, Media.Brushes.White, 1);
                drawing.DrawText(label, new System.Windows.Point(x, y + previewHeight + 3));
            }
        }
        return RenderNightHeroVisual(visual, width, height);
    }

    private static BitmapSource RenderNightHeroVisual(Media.DrawingVisual visual, int width, int height)
    {
        var picture = new RenderTargetBitmap(width, height, 96, 96, Media.PixelFormats.Pbgra32);
        picture.Render(visual);
        picture.Freeze();
        return picture;
    }

    private static System.Windows.Int32Rect ShopAlphaBounds(byte[] pixels, int w, int h, int border)
    {
        var left = w;
        var top = h;
        var right = -1;
        var bottom = -1;
        for (var y = 0; y < h; y++)
        for (var x = 0; x < w; x++)
        {
            if (pixels[(y * w + x) * 4 + 3] == 0) continue;
            left = Math.Min(left, x);
            top = Math.Min(top, y);
            right = Math.Max(right, x);
            bottom = Math.Max(bottom, y);
        }
        if (right < left || left < border || top < border || right + border >= w || bottom + border >= h)
            throw new InvalidOperationException("The projected team module is empty or extends beyond its capture margin.");
        return new(left - border, top - border, right - left + 1 + 2 * border, bottom - top + 1 + 2 * border);
    }
}
