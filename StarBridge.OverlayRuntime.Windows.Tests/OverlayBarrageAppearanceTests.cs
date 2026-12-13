using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using StarBridge.Desktop;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DirectWrite;
using Vortice.DXGI;
using Vortice.Mathematics;
using HudColor = StarBridge.Desktop.OverlayCompositionHudWindow.HudColor;

namespace StarBridge.Desktop.Tests;

internal static class OverlayBarrageAppearanceTests
{
    private const int Width = 960;
    private const int Height = 540;
    private static readonly DateTimeOffset Now = new(2026, 11, 26, 12, 0, 0, TimeSpan.Zero);
    private const BindingFlags Fields = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    private static readonly HudColor Accent = HudColor.FromRgb(83, 190, 255);
    private static readonly HudColor Body = HudColor.FromRgb(232, 238, 245);
    private static readonly HudColor Muted = HudColor.FromRgb(170, 179, 192);
    private static readonly Type WindowType = typeof(OverlayCompositionHudWindow);
    private static readonly Type StateType = WindowType.GetNestedType("OverlayCompositionFrameState", BindingFlags.NonPublic)!;
    private static readonly Type RowType = WindowType.GetNestedType("OverlayCompositionEventRow", BindingFlags.NonPublic)!;

    internal static void Run(string? output = null)
    {
        Exception? error = null;
        var thread = new Thread(() =>
        {
            try { RunOnSta(output); }
            catch (Exception caught) { error = caught; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (error is not null) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(error).Throw();
    }

    private static void RunOnSta(string? output)
    {
        using var fixture = new Offscreen();
        Check(OverlayBarrageAppearances.Get(OverlayVisorAppearance.Default) is null &&
              OverlayBarrageAppearances.Get((OverlayVisorAppearance)4) is null, "default and future unregistered appearance use fallback");
        var defaultPixels = fixture.Render(OverlayVisorAppearance.Default, 0.3, true, true);
        Check(defaultPixels.Where((_, index) => index % 4 == 3).Any(alpha => alpha > 0), "default control paints a row");
        foreach (var elapsed in new[] { 0.1, 0.3, 2.0, 3.8 })
        foreach (var motion in new[] { true, false })
            Check(fixture.Render(OverlayVisorAppearance.Default, elapsed, motion, true, 2).AsSpan().SequenceEqual(
                fixture.Render(OverlayVisorAppearance.Default, elapsed, motion, true, 2, baseline: true)),
                $"default equals pre-change renderer pixels at {elapsed}s, motion={motion}");

        var styles = new[] { (OverlayVisorAppearance.Alternate, "night-shadow"), (OverlayVisorAppearance.Alternate2, "verdict"),
            (OverlayVisorAppearance.Alternate3, "nightfall-signal") };
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        // 夜幕之声 (N8): the head's meter follows the music, but a settled head (motion off) stays still whatever it hears
        var nightfall = OverlayBarrageAppearances.Get(OverlayVisorAppearance.Alternate3)!;
        Check(nightfall.GetHeadWidth(true) > nightfall.GetHeadWidth(false), "nightfall-signal direct head is wider (私)");
        OverlayVisorMusicLatest.Value = new OverlayVisorMusic { Version = 1, HasMedia = true, IsPaused = false, LeftLevel = 1, RightLevel = 1 };
        var loudStill = fixture.Render(OverlayVisorAppearance.Alternate3, 0.3, false, true);
        var loudMoving = fixture.Render(OverlayVisorAppearance.Alternate3, 0.3, true, true);
        OverlayVisorMusicLatest.Value = null;
        Check(loudStill.AsSpan().SequenceEqual(fixture.Render(OverlayVisorAppearance.Alternate3, 0.3, false, true)),
            "nightfall-signal settled meter does not follow the level");
        Check(!loudMoving.AsSpan().SequenceEqual(fixture.Render(OverlayVisorAppearance.Alternate3, 0.3, true, true)),
            "nightfall-signal moving meter follows the level");
#endif
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        // The seam reaches 27 px at the crest and falls short of 25.5 px at the trough.
        const int seamPixel = (62 * Width + (Width - 27)) * 4;
        var crest = fixture.Render(OverlayVisorAppearance.Alternate2, 0, true, true, entryAges: [112]);
        var crestControl = fixture.Render(OverlayVisorAppearance.Alternate2, 0, true, false, entryAges: [112]);
        var trough = fixture.Render(OverlayVisorAppearance.Alternate2, 0, true, true, entryAges: [157]);
        var troughControl = fixture.Render(OverlayVisorAppearance.Alternate2, 0, true, false, entryAges: [157]);
        Check(crest[seamPixel + 2] > crestControl[seamPixel + 2] &&
              trough.AsSpan(seamPixel, 4).SequenceEqual(troughControl.AsSpan(seamPixel, 4)),
            "verdict seam reaches beyond the nominal width only during the positive flicker");
#endif
        foreach (var (appearance, name) in styles)
        {
            var actual = fixture.Render(appearance, 0.3, true, true);
#if STARBRIDGE_COMMERCIAL_APPEARANCES
            Check(OverlayBarrageAppearances.Get(appearance) is not null, name + " is registered");
            Check(!actual.AsSpan().SequenceEqual(defaultPixels), name + " paints its own appearance");
            foreach (var elapsed in new[] { 0.1, 0.8, 2.0 })
                Check(fixture.Render(appearance, elapsed, true, true).AsSpan().SequenceEqual(
                    fixture.Render(appearance, elapsed, true, false)), name + " has no entrance pixels outside the time window");
            Check(fixture.Render(appearance, 0.3, false, true).AsSpan().SequenceEqual(
                fixture.Render(appearance, 0.3, false, false)), name + " motion off draws a settled head only");
            Check(!actual.AsSpan().SequenceEqual(fixture.Render(appearance, 0.3, true, false)),
                name + " reduced motion suppresses the in-window pixels");

            var entryAges = new[] { 490, 490, 490, 490, 90 };
            foreach (var frameMs in new[] { 0, 33, 66, 99 })
            {
                var active = fixture.Render(appearance, 0, true, true, 5, entryAges: entryAges, frameMs: frameMs);
                var reduced = fixture.Render(appearance, 0, true, false, 5, entryAges: entryAges, frameMs: frameMs);
                // The fifth lane is spatially separate from the first four effects.
                var fifthBand = 340 * Width * 4;
                Check(active.AsSpan(fifthBand).SequenceEqual(reduced.AsSpan(fifthBand)),
                    $"{name} excess row stays settled at {90 + frameMs} ms");
                Check(active.AsSpan(0, fifthBand).SequenceEqual(reduced.AsSpan(0, fifthBand)) == (frameMs != 0),
                    $"{name} first four rows have the expected 500 ms cutoff at {490 + frameMs} ms");
            }
            var fourActive = fixture.Render(appearance, 0, true, true, 5, entryAges: [90, 90, 90, 90, 90]);
            var fourReduced = fixture.Render(appearance, 0, true, false, 5, entryAges: [90, 90, 90, 90, 90]);
            for (var row = 0; row < 5; row++)
            {
                var center = 54 + (int)((Height * 0.92 - 54) * row * 2 / 11);
                var start = (center - 10) * Width * 4;
                var length = 36 * Width * 4;
                Check(fourActive.AsSpan(start, length).SequenceEqual(fourReduced.AsSpan(start, length)) == (row == 4),
                    $"{name} breach budget at row {row + 1}");
            }

            if (output is not null)
            {
                Directory.CreateDirectory(output);
                Save(Path.Combine(output, name + "-breach.png"), fixture.Render(appearance, 0.3, true, true, 2));
                Save(Path.Combine(output, name + "-settled.png"), fixture.Render(appearance, 2.0, true, true, 2));
            }
#else
            Check(OverlayBarrageAppearances.Get(appearance) is null, name + " is absent from public registration");
            Check(actual.AsSpan().SequenceEqual(defaultPixels), name + " public pixels match the default");
#endif
        }

        Check(fixture.Render((OverlayVisorAppearance)4, 0.3, true, true).AsSpan().SequenceEqual(defaultPixels),
            "future unregistered appearance paints default pixels");
    }

    private static void Check(bool condition, string name)
    {
        if (!condition) throw new InvalidOperationException("Barrage: " + name);
        Console.WriteLine("PASS BARRAGE " + name);
    }

    private static void Save(string path, byte[] pixels)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(BitmapSource.Create(Width, Height, 96, 96, PixelFormats.Pbgra32, null, pixels, Width * 4)));
        using var stream = File.Create(path);
        encoder.Save(stream);
    }

    private sealed class Offscreen : IDisposable
    {
        private readonly ID3D11Device _d3d = D3D11.D3D11CreateDevice(DriverType.Warp, DeviceCreationFlags.BgraSupport,
            [Vortice.Direct3D.FeatureLevel.Level_11_0]);
        private readonly IDXGIDevice _dxgi;
        private readonly ID2D1Factory1 _factory = D2D1.D2D1CreateFactory<ID2D1Factory1>(Vortice.Direct2D1.FactoryType.SingleThreaded);
        private readonly ID2D1Device _device;
        private readonly ID2D1DeviceContext _target;
        private readonly IDWriteFactory _write = DWrite.DWriteCreateFactory<IDWriteFactory>(Vortice.DirectWrite.FactoryType.Shared);
        private readonly OverlayCompositionHudWindow _window =
            (OverlayCompositionHudWindow)RuntimeHelpers.GetUninitializedObject(WindowType);

        public Offscreen()
        {
            _dxgi = _d3d.QueryInterface<IDXGIDevice>();
            _device = _factory.CreateDevice(_dxgi);
            _target = _device.CreateDeviceContext(DeviceContextOptions.None);
            _target.SetDpi(96, 96);
            SetField("_writeFactory", _write);
            var cacheField = WindowType.GetField("_chatBarrageTextMeasurementCache", Fields)!;
            cacheField.SetValue(_window, Activator.CreateInstance(cacheField.FieldType, nonPublic: true));
        }

        public byte[] Render(OverlayVisorAppearance appearance, double elapsed, bool motion, bool systemMotion,
            int count = 1, bool baseline = false, int[]? entryAges = null, int frameMs = 0)
        {
            _window.VisorAppearanceOverride = appearance;
            _window.VisorModuleMotionOverride = systemMotion;
            SetField("_frameNowUtc", Now.AddMilliseconds(frameMs));
            var brushes = WindowType.GetField("_frameBrushes", Fields)!;
            brushes.SetValue(_window, Activator.CreateInstance(brushes.FieldType));

            var format = new Vortice.DCommon.PixelFormat(Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
            using var bitmap = _target.CreateBitmap(new SizeI(Width, Height), IntPtr.Zero, 0,
                new BitmapProperties1(format, 96, 96, BitmapOptions.Target));
            _target.Target = bitmap;
            _target.BeginDraw();
            try
            {
                _target.Clear(new Color4(0, 0, 0, 0));
                if (baseline) DrawBaseline(elapsed, motion, count);
                else Invoke("DrawChatBarrage", _target, CreateState(appearance, elapsed, motion, count, entryAges));
            }
            finally
            {
                var result = _target.EndDraw();
                _target.Target = null;
                WindowType.GetMethod("DisposeFrameBrushes", Fields)!.Invoke(_window, null);
                result.CheckError();
            }

            using var read = _target.CreateBitmap(new SizeI(Width, Height), IntPtr.Zero, 0,
                new BitmapProperties1(format, 96, 96, BitmapOptions.CpuRead | BitmapOptions.CannotDraw));
            read.CopyFromBitmap(bitmap);
            var mapped = read.Map(MapOptions.Read);
            var pixels = new byte[Width * Height * 4];
            try
            {
                for (var y = 0; y < Height; y++)
                    Marshal.Copy(mapped.Bits + y * (int)mapped.Pitch, pixels, y * Width * 4, Width * 4);
            }
            finally { read.Unmap(); }
            return pixels;
        }

        private object CreateState(OverlayVisorAppearance appearance, double elapsed, bool motion, int count, int[]? entryAges)
        {
            var state = RuntimeHelpers.GetUninitializedObject(StateType);
            var rows = Array.CreateInstance(RowType, count);
            var constructor = RowType.GetConstructors(Fields).Single(item => item.GetParameters().Length > 1);
            for (var index = 0; index < count; index++)
            {
                var (title, detail, timestamp, direct) = RowText(index);
                var startedAt = Now.AddSeconds(-elapsed);
                if (entryAges is not null)
                {
                    var renderer = OverlayBarrageAppearances.Get(appearance)!;
                    var (titleWidth, detailWidth, timestampWidth) = MeasureTexts(title, detail, timestamp);
                    var total = renderer.GetHeadWidth(direct) + titleWidth + 8 + detailWidth +
                        (timestampWidth > 0 ? 10 : 0) + timestampWidth;
                    if (direct && renderer.DirectCaption is { } caption)
                        total += 6 + Measure(caption.Text, "_chatBarrageTimestampFormat", 16 * 0.72, 2, 0, 58);
                    startedAt = Now.AddMilliseconds(-entryAges[index] - 48d * 4000 / (Width + total + 120));
                }
                var row = constructor.Invoke([
                    title, detail, timestamp, 0f, 1f, 1f, false, false, startedAt, 4d, index * 2, true, Accent
                ]);
                Set(row, "IsDirectChat", direct);
                rows.SetValue(row, index);
            }

            var palette = RuntimeHelpers.GetUninitializedObject(StateType.GetProperty("Palette")!.PropertyType);
            Set(palette, "Text", Body);
            Set(palette, "Muted", Muted);
            var style = RuntimeHelpers.GetUninitializedObject(StateType.GetProperty("ChatStyle")!.PropertyType);
            Set(style, "TextOpacity", 1d);
            Set(state, "Width", (double)Width);
            Set(state, "Height", (double)Height);
            Set(state, "Opacity", 1d);
            Set(state, "Palette", palette);
            Set(state, "RenderKind", OverlaySkinRenderKind.Visor);
            Set(state, "ChatBarrageFontSize", 16d);
            Set(state, "ChatBarrageRegion", OverlayChatBarrageRegion.FullScreen);
            Set(state, "ChatBarrageDensity", OverlayChatBarrageDensity.Dense);
            Set(state, "ChatTextEdgeStrength", OverlayChatTextEdgeStrength.Off);
            Set(state, "ChatStyle", style);
            Set(state, "ChatRows", rows);
            Set(state, "ChatBarrageMotionEnabled", motion);
            return state;
        }

        // Preserve the pre-breach layout and fade for the fixture's full-screen, dense,
        // 16 px rows. The original text and rectangle primitives are shared.
        private void DrawBaseline(double elapsed, bool motion, int count)
        {
            Invoke("EnsureChatBarrageTextFormats", 16f);
            for (var index = 0; index < count; index++)
            {
                var (title, detail, timestamp, _) = RowText(index);
                var (titleWidth, detailWidth, timestampWidth) = MeasureTexts(title, detail, timestamp);
                var timestampGap = timestampWidth > 0 ? 10f : 0;
                var totalWidth = 18 + titleWidth + 8 + detailWidth + timestampGap + timestampWidth;
                var progress = motion ? (float)Math.Clamp((Now - Now.AddSeconds(-elapsed)).TotalMilliseconds / 4000, 0, 1) : 0.2f;
                var x = Width + 48 - (Width + totalWidth + 120) * progress;
                var y = 54 + ((float)(Height * 0.92) - 54) * (index * 2) / 11;
                var alpha = motion ? (double)Math.Clamp(Math.Min(progress / 0.035f, (1 - progress) / 0.055f), 0, 1) : 1;
                Invoke("FillRect", _target, x, y + 5, 3f, 11f, Accent, alpha * 0.86);
                var textX = x + 18;
                DrawBaselineText(title, "_chatBarrageTitleFormat", textX, y, titleWidth, Accent, alpha);
                textX += titleWidth + 8;
                DrawBaselineText(detail, "_chatBarrageTextFormat", textX, y, detailWidth, Body, alpha);
                if (timestampWidth > 0)
                    DrawBaselineText(timestamp, "_chatBarrageTimestampFormat", textX + detailWidth + timestampGap,
                        y + 2, timestampWidth, Muted, alpha * 0.72);
            }
        }

        private static (string Title, string Detail, string Timestamp, bool Direct) RowText(int index) =>
            index % 2 == 0 ? ("信标", "正在进入右舷通道。", "", true) : ("编队", "小队集合，航线已确认。", "12:00", false);

        private (float Title, float Detail, float Timestamp) MeasureTexts(string title, string detail, string timestamp)
        {
            Invoke("EnsureChatBarrageTextFormats", 16f);
            return (Measure(title, "_chatBarrageTitleFormat", 16, 0, 9, 260),
                Measure(detail, "_chatBarrageTextFormat", 16, 1, 18, 980),
                timestamp.Length == 0 ? 0 : Measure(timestamp, "_chatBarrageTimestampFormat", 16 * 0.72, 2, 28, 58));
        }

        private float Measure(string text, string format, double size, int kind, float min, float max) =>
            (float)Invoke("MeasureBarrageTextWidth", text, GetField(format), size, kind, min, max)!;

        private void DrawBaselineText(string text, string format, float x, float y, float width, HudColor color, double alpha) =>
            Invoke("DrawChatBarrageText", _target, text, GetField(format), x, y, width, 24f, color, alpha, OverlayChatTextEdgeStrength.Off);

        private object? Invoke(string name, params object?[] arguments) => WindowType.GetMethod(name, Fields)!.Invoke(_window, arguments);
        private object? GetField(string name) => WindowType.GetField(name, Fields)!.GetValue(_window);
        private void SetField(string name, object value) => WindowType.GetField(name, Fields)!.SetValue(_window, value);
        private static void Set(object target, string name, object value) => target.GetType().GetProperty(name)!.SetValue(target, value);

        public void Dispose()
        {
            foreach (var name in new[] { "_chatBarrageTitleFormat", "_chatBarrageTextFormat", "_chatBarrageTimestampFormat" })
                (WindowType.GetField(name, Fields)!.GetValue(_window) as IDisposable)?.Dispose();
            OverlayBarrageAppearances.ReleaseTarget(_target);
            _target.Dispose();
            _device.Dispose();
            _factory.Dispose();
            _dxgi.Dispose();
            _d3d.Dispose();
            _write.Dispose();
        }
    }
}
