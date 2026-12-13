using System.IO;
using System.Numerics;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectWrite;
using Vortice.DXGI;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private const int AppearanceWidth = 2560, AppearanceHeight = 1440;
    private static readonly OverlayVisorEvent[] AppearanceEvents =
    [
        new("同服", "Vega 加入当前服务器", "20:44", 1, 1, Tone: OverlayVisorEventTone.SameServer),
        new("到达", "Aster 到达奥里森", "20:43", 1, 1, Tone: OverlayVisorEventTone.Place),
        new("换船", "Lyra 换乘货船", "20:42", 1, 1, Tone: OverlayVisorEventTone.Ship),
        new("倒地", "Draco 倒地", "20:41", 1, 1, Tone: OverlayVisorEventTone.Bad),
        new("系统提示", "已连接", "20:40", 1, 1),
    ];

    private static OverlayVisorScene AppearanceFixture(OverlayDisplaySettings? settings = null)
    {
        using var window = Window(3, AppearanceWidth, AppearanceHeight, tweak: _ => settings ?? OverlayDisplaySettings.Default with
        {
            EnableStartupTransition = false, ShowEventNotifications = false, Skin = OverlaySkin.Visor,
        });
        var scene = (OverlayVisorScene)Call(window, "BuildVisorScene", Call(window, "BuildFrameState")!)!;
        return scene with
        {
            ShowTeam = true, TeamTitle = "成员", TeamCount = "共 3 人", YouAt = "", MembersAutoWidth = false,
            ShowEvents = false, EventsPlaced = false, EventsAutoWidth = false, EventsCount = 5,
            ShowChat = false, ChatPlaced = false, ChatAutoWidth = false,
            Events = AppearanceEvents,
            Chat = [new("Aster", "收到。", 1), new("Vega", "准备出发。", 1)],
            NoticeTitle = "舰队召集", NoticeBody = "今晚八点奥里森集合", NoticeTimer = "剩余 27 分钟",
            NoticeHint = "Ctrl+Alt+Y 马上到　Ctrl+Alt+N 来不了", NoticeIsRally = true,
        };
    }

    // The fixture can also be compiled on the baseline with the partial class declaration and CLI branch.
    // There the optional hook is erased and the same scenes produce only default images.
    static partial void SaveAlternateAppearancePicture(AppearanceSurface surface, OverlayVisorScene scene,
        int page, int pages, string path);

    internal static void NightshadeAppearancePictures(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var scene = AppearanceFixture();
        void Capture(string name, OverlayVisorScene input, int page = 1, int pages = 1)
        {
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory);
            surface.DrawSettled(renderer, input);
            Save(surface.Context, surface.Bitmap, null, AppearanceWidth, AppearanceHeight,
                Path.Combine(output, $"default-{name}.png"));
            SaveAlternateAppearancePicture(surface, input, page, pages, Path.Combine(output, $"nightshade-{name}.png"));
        }
        foreach (var count in new[] { 1, 3, 5 })
            Capture($"events-{count}", scene with { ShowTeam = false, ShowEvents = true, Events = AppearanceEvents[..count] });
        foreach (var pages in new[] { 1, 2, 3, 12 })
        {
            var page = Math.Min(pages, 4);
            Capture($"pages-{pages}", scene with { PageLabel = pages == 1 ? "" : $"第 {page} / {pages} 页" }, page, pages);
        }
        Capture("rally", scene with { ShowTeam = false, ShowNotice = true });
        Capture("chat", scene with { ShowTeam = false, ShowChat = true });
    }

    // The motion frames: the same optional hook pattern as the stills (erased where the appearance is absent).
    static partial void SaveAlternateMotionFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop);

    /// <summary>
    /// 夜影 v2 W2 motion as frame sequences at 60 fps (1440p): a new event, a full list pushing its oldest out, a member
    /// change, the members module appearing. Usage: --nightshade-v2-motion &lt;out&gt; [backdrop].
    /// </summary>
    internal static void NightshadeMotionPictures(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        SaveAlternateMotionFrames(surface, AppearanceFixture(), output, backdrop);
    }

    static partial void SaveAlternateTransitionFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop);

    /// <summary>
    /// 夜影 v2 W3-1 opening and closing as frame sequences at 60 fps (1440p), with the default visor's for comparison (todo 57).
    /// Usage: --nightshade-v2-transitions &lt;out&gt; [backdrop].
    /// </summary>
    internal static void NightshadeTransitionPictures(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        SaveAlternateTransitionFrames(surface, AppearanceFixture(), output, backdrop);
    }

    static partial void SaveAlternateBandFrames(AppearanceSurface surface, OverlayVisorScene scene, string output, string? backdrop);

    /// <summary>
    /// 夜影 v2 W3-2 band and module transitions as frame sequences (1440p). Usage: --nightshade-v2-banner &lt;out&gt; [backdrop].
    /// </summary>
    internal static void NightshadeBandPictures(string output, string? backdrop)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        SaveAlternateBandFrames(surface, AppearanceFixture(), output, backdrop);
    }

    private sealed class AppearanceSurface : IDisposable
    {
        private readonly ID3D11Device _d3d;
        private readonly int _width, _height;
        private readonly IDXGIDevice _dxgi;
        private readonly ID2D1Factory1 _factory;
        private readonly ID2D1Device _device;
        public ID2D1DeviceContext Context { get; }
        public IDWriteFactory5 WriteFactory { get; }
        public ID2D1Bitmap1 Bitmap { get; }

        public AppearanceSurface(int width = AppearanceWidth, int height = AppearanceHeight, bool allowWarp = false)
        {
            _width = width;
            _height = height;
            try { _d3d = CreateDevice(DriverType.Hardware); }
            catch (SharpGen.Runtime.SharpGenException) when (allowWarp) { _d3d = CreateDevice(DriverType.Warp); }
            _dxgi = _d3d.QueryInterface<IDXGIDevice>();
            _factory = D2D1.D2D1CreateFactory<ID2D1Factory1>();
            _device = _factory.CreateDevice(_dxgi);
            Context = _device.CreateDeviceContext(DeviceContextOptions.None);
            Context.SetDpi(96, 96);
            WriteFactory = DWrite.DWriteCreateFactory<IDWriteFactory5>();
            var format = new Vortice.DCommon.PixelFormat(Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
            Bitmap = Context.CreateBitmap(new SizeI(width, height), IntPtr.Zero, 0,
                new BitmapProperties1(format, 96, 96, BitmapOptions.Target));
        }

        private static ID3D11Device CreateDevice(DriverType driver) =>
            D3D11.D3D11CreateDevice(driver, DeviceCreationFlags.BgraSupport, [Vortice.Direct3D.FeatureLevel.Level_11_0]);

        public void Draw(OverlayVisorRenderer renderer, OverlayVisorScene scene, double now) =>
            renderer.Render(Bitmap, Vector2.Zero, scene, _width, _height, now);

        public void DrawSettled(OverlayVisorRenderer renderer, OverlayVisorScene scene)
        {
            Draw(renderer, scene, 10);
            Draw(renderer, scene, 20);
        }

        public void Dispose()
        {
            Bitmap.Dispose();
            WriteFactory.Dispose();
            Context.Dispose();
            _device.Dispose();
            _factory.Dispose();
            _dxgi.Dispose();
            _d3d.Dispose();
        }
    }
}
