using System.Globalization;
using System.IO;
using System.Numerics;
using System.Runtime.ExceptionServices;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Vortice.Direct2D1;
using GaussianBlur = Vortice.Direct2D1.Effects.GaussianBlur;
using GradientStop = Vortice.Direct2D1.GradientStop;
using Vortice.Mathematics;
using Color = System.Windows.Media.Color;
using FontWeight = Vortice.DirectWrite.FontWeight;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private const string BannerLongBody = "「全舰队到奥里森云景中心集合，补给后确认航线，再前往外环巡逻。」";
    private const string BannerMediumBody = "「全舰队到奥里森集合，补给后出发。」";
    private const string BannerTimer = "剩余 27 分钟";
    private const float BannerLineStep = 40;

    internal static void BannerOptionsPictures(string output)
    {
        ExceptionDispatchInfo? failure = null;
        var thread = new Thread(() =>
        {
            try { SaveBannerOptions(Path.GetFullPath(output)); }
            catch (Exception error) { failure = ExceptionDispatchInfo.Capture(error); }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        failure?.Throw();
    }

    private static void SaveBannerOptions(string output)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        using var painter = new OverlayVisorPainter(surface.Context, surface.WriteFactory);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var scene = AppearanceBandScene(AppearanceFixture()) with { NoticeBody = BannerLongBody, NoticeTimer = BannerTimer };
        var style = scene.Style;
        const float fieldWidth = OverlayVisorDraw.NoticePlateWidth;
        const float cx = OverlayVisorDraw.TopWidth / 2;
        const float headY = 60, bodyY = 82, hintY = 134, lineY = 164;
        const int pad = 22;
        var pixelScale = AppearanceHeight / 1080f;
        var scale = pixelScale * OverlayVisorRenderer.Compact * style.SizeFactor;
        var report = new StringBuilder();
        report.AppendLine("# CX-074 召集横幅溢出对照").AppendLine()
            .AppendLine($"默认外观，2560 × 1440、96 DPI 离屏渲染后等比例裁切。文字区宽 {fieldWidth} 逻辑像素（{fieldWidth * scale:F1} 图像像素）。")
            .AppendLine($"横幅字体由产品 DirectWrite 画笔解析为 `{painter.Han}`。标题均为「{scene.NoticeTitle} · {BannerTimer}」，字号 14。")
            .AppendLine("标注的字号是产品设计值，括号内为最终图像中的像素字号。背景为同一张合成渐变底。")
            .AppendLine("甲、乙和丙使用同一画笔、色值、文字宽度和基线，直接离屏试绘布局。").AppendLine();

        OverlayVisorRun Body(string value, float size = 30) => new(value, false, FontWeight.SemiBold, size, style.Warm);
        OverlayVisorRun Hint(string value, float size = 14) => new(value, false, FontWeight.Medium, size, style.Dim);
        float Measure(OverlayVisorRun run) => painter.Measure(run.Text, run.Numeric, run.Weight, run.Size);
        OverlayVisorRun Fit(OverlayVisorRun run, int minimum)
        {
            while (run.Size > minimum && Measure(run) > fieldWidth) run = run with { Size = run.Size - 1 };
            return run;
        }

        const string primaryKeys = "Ctrl+Alt+Y 马上到　Ctrl+Alt+N 来不了　Ctrl+Alt+M 打开地图　";
        var lastKeys = new[] { "Ctrl+Shift+F 查看任务详情", "Ctrl+Shift+F 查看任务", "Ctrl+Shift+F 打开任务",
            "Ctrl+Alt+F 查看任务", "Ctrl+F 查看任务", "F8 查看任务" };
        var mediumHint = lastKeys.Select(key => primaryKeys + key)
            .First(text => Measure(Hint(text)) > fieldWidth && Measure(Hint(text, 12)) <= fieldWidth);
        var longHint = mediumHint + "　Alt+R 确认航线　Ctrl+Alt+P 标记集合点　Shift+F9 切换编队频道";
        scene = scene with { NoticeHint = longHint };
        var body = Body(scene.NoticeBody);
        var hint = Hint(scene.NoticeHint);
        var middleBody = Fit(Body(BannerMediumBody), 20);
        var middleHint = Fit(Hint(mediumHint), 12);
        var minimumBody = Fit(body, 20);
        var minimumHint = Fit(hint, 12);

        RequireAppearance(style.Appearance == OverlayVisorAppearance.Default, "Banner options require the default appearance.");
        RequireAppearance(Measure(body) > fieldWidth && Measure(hint) > fieldWidth, "The reference must overflow in both fields.");
        RequireAppearance(middleBody.Size < 30 && Measure(middleBody) <= fieldWidth &&
            middleHint.Size < 14 && Measure(middleHint) <= fieldWidth, "The medium sample must fit after shrinking both fields.");
        RequireAppearance(minimumBody.Size == 20 && Measure(minimumBody) > fieldWidth &&
            minimumHint.Size == 12 && Measure(minimumHint) > fieldWidth, "The long sample must scroll both fields at their minimum sizes.");

        OverlayVisorDraw.ScrollField Field(int order, float y, OverlayVisorRun run) =>
            new(0, order, cx - fieldWidth / 2, y, fieldWidth, run, Measure(run));
        var productFields = new[] { Field(0, bodyY, body), Field(1, hintY, hint) };
        var openingAt = Enumerable.Range(0, 24000).Select(i => i / 20d)
            .First(time => OverlayVisorRenderer.ScrollOffsets(productFields, time).All(offset => offset == 0));
        var productMidAt = FindBannerMidpoint(productFields, Measure(body) - fieldWidth, openingAt);
        surface.Draw(renderer, scene, openingAt - 1.25);
        surface.Draw(renderer, scene, openingAt);
        var at = renderer.Positions["top"];
        var centerX = at.X * pixelScale + cx * scale;
        var left = (int)Math.Floor(centerX - 280 * scale) - pad;
        var top = (int)Math.Floor(at.Y * pixelScale + headY * scale) - pad;
        var right = (int)Math.Ceiling(centerX + 280 * scale) + pad;
        BitmapSource Capture(int lineCount = 1)
        {
            var bottom = (int)Math.Ceiling(at.Y * pixelScale + (lineY + (lineCount - 1) * BannerLineStep) * scale) + pad;
            var crop = new Int32Rect(left, top, right - left, bottom - top);
            var pixels = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
            var frame = BitmapSource.Create(AppearanceWidth, AppearanceHeight, 96, 96, PixelFormats.Pbgra32, null, pixels, AppearanceWidth * 4);
            var cropped = new CroppedBitmap(frame, crop);
            var visual = new DrawingVisual();
            using (var draw = visual.RenderOpen())
            {
                var rect = new System.Windows.Rect(0, 0, crop.Width, crop.Height);
                var background = new LinearGradientBrush(Color.FromRgb(29, 42, 48), Color.FromRgb(18, 24, 33), 0);
                draw.DrawRectangle(background, null, rect);
                draw.DrawImage(cropped, rect);
            }
            return RasterBannerPanel(visual, crop.Width, crop.Height);
        }

        BitmapSource Prototype(OverlayVisorRun[] lines, OverlayVisorRun hintRun, float[] offsets)
        {
            var shift = (lines.Length - 1) * BannerLineStep;
            var dc = surface.Context;
            var transform = Matrix3x2.CreateScale(scale) * Matrix3x2.CreateTranslation(at.X * pixelScale, at.Y * pixelScale);
            var pixelFormat = new Vortice.DCommon.PixelFormat(Vortice.DXGI.Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
            using var haze = dc.CreateBitmap(new SizeI(AppearanceWidth, AppearanceHeight), IntPtr.Zero, 0,
                new BitmapProperties1(pixelFormat, 96, 96, BitmapOptions.Target));
            using var blur = new GaussianBlur(dc) { StandardDeviation = 2.5f * scale };
            blur.SetInput(0, haze, true);
            dc.Target = haze;
            dc.BeginDraw();
            dc.Clear(new Color4(0, 0, 0, 0));
            dc.Transform = transform;
            var opacity = scene.ModuleOpacity.GetValueOrDefault("top", OverlayVisorModuleOpacity.Full).Background;
            painter.Fill(cx - fieldWidth / 2, 56, fieldWidth, 96 + shift, new Color4(0, 0, 0, 1),
                OverlayVisorRenderer.TopHaze(opacity));
            dc.Transform = Matrix3x2.Identity;
            dc.EndDraw().CheckError();

            dc.Target = surface.Bitmap;
            dc.BeginDraw();
            dc.Clear(new Color4(0, 0, 0, 0));
            using (var blurred = blur.Output) dc.DrawImage(blurred);
            dc.Transform = transform;
            void Paint(OverlayVisorRun run, float y, float offset = 0)
            {
                var width = Measure(run);
                if (width <= fieldWidth) painter.Draw(run, cx - width / 2, y);
                else
                {
                    var x = cx - fieldWidth / 2;
                    var end = width - fieldWidth + 8;
                    const float feather = 12 / fieldWidth;
                    var opaque = new Color4(1, 1, 1, 1);
                    var transparent = new Color4(1, 1, 1, 0);
                    using var stops = dc.CreateGradientStopCollection([
                        new GradientStop(0, offset > 0.5f ? transparent : opaque), new GradientStop(feather, opaque),
                        new GradientStop(1 - feather, opaque), new GradientStop(1, offset < end - 0.5f ? transparent : opaque)]);
                    using var mask = dc.CreateLinearGradientBrush(new LinearGradientBrushProperties(new(x, 0), new(x + fieldWidth, 0)), stops);
                    dc.PushLayer(new LayerParameters1
                    {
                        ContentBounds = new Vortice.RawRectF(x, y - 4, x + fieldWidth, y + OverlayVisorPainter.DrawnSize(run.Size) * 1.7f + 4),
                        MaskAntialiasMode = AntialiasMode.PerPrimitive, MaskTransform = Matrix3x2.Identity,
                        Opacity = 1, OpacityBrush = mask, LayerOptions = LayerOptions1.None,
                    }, null!);
                    painter.Draw(run, x - offset, y);
                    dc.PopLayer();
                }
            }
            Paint(new($"{scene.NoticeTitle}  ·  {scene.NoticeTimer}", false, FontWeight.SemiBold, 14, style.Warn), headY);
            for (var i = 0; i < lines.Length; i++) Paint(lines[i], bodyY + i * BannerLineStep, offsets[0]);
            Paint(hintRun, hintY + shift, offsets[1]);
            var clear = new Color4(style.Warn.R, style.Warn.G, style.Warn.B, 0);
            var solid = new Color4(style.Warn.R, style.Warn.G, style.Warn.B, 0.5f);
            painter.Gradient(cx - 280, lineY + shift + 0.5f, 280, 1.4f, clear, solid);
            painter.Gradient(cx, lineY + shift + 0.5f, 280, 1.4f, solid, clear);
            dc.Transform = Matrix3x2.Identity;
            dc.EndDraw().CheckError();
            dc.Target = null;
            return Capture(lines.Length);
        }

        var productOpening = Prototype([body], hint, OverlayVisorRenderer.ScrollOffsets(productFields, openingAt));
        var productMiddle = Prototype([body], hint, OverlayVisorRenderer.ScrollOffsets(productFields, productMidAt));
        RequireAppearance(!BannerImagesEqual(productOpening, productMiddle), "The scroll frames must differ.");
        var wrapped = BannerWrap(body, 2, Measure);
        var groups = hint.Text.Split('　');
        var truncated = Enumerable.Range(1, groups.Length - 1)
            .Select(count => Hint(string.Join('　', groups.Take(count)) + "…"))
            .Last(candidate => Measure(candidate) <= fieldWidth);
        RequireAppearance(wrapped.Length == 2 && wrapped[^1].Text.EndsWith('…') && truncated.Text.EndsWith('…'),
            "The auto-height sample must exercise both line caps.");
        var grow = Prototype(wrapped, truncated, [0, 0]);
        var shrinkFit = Prototype([middleBody], middleHint, [0, 0]);
        var minimumFields = new[] { Field(0, bodyY, minimumBody), Field(1, hintY, minimumHint) };
        var minimumMidAt = FindBannerMidpoint(minimumFields, Measure(minimumBody) - fieldWidth);
        var shrinkScroll = Prototype([minimumBody], minimumHint, OverlayVisorRenderer.ScrollOffsets(minimumFields, minimumMidAt));

        var growNotes = $"正文原文为 {body.Text}\n\n正文画面为 {string.Join(" / ", wrapped.Select(line => line.Text))}\n\n提示原文为 {hint.Text}\n\n提示画面为 {truncated.Text}";
        var scrollNotes = FormattableString.Invariant(
            $"正文为 {body.Text}\n\n提示为 {hint.Text}\n\n开头停顿定格于 t={openingAt:F2}s，中段 t={productMidAt:F2}s。两栏各自在文字区内来回滚动。");
        var fitNotes = $"正文为 {middleBody.Text}\n\n提示为 {middleHint.Text}\n\n正文和提示缩小后居中。";
        var minimumNotes = FormattableString.Invariant(
            $"正文为 {minimumBody.Text}\n\n提示为 {minimumHint.Text}\n\n到下限仍超宽，定格在滚动中段 t={minimumMidAt:F2}s。");
        string Sizes(OverlayVisorRun b, OverlayVisorRun h) => FormattableString.Invariant(
            $"正文 {b.Size}（{OverlayVisorPainter.DrawnSize(b.Size) * scale:F1} px），提示 {h.Size}（{OverlayVisorPainter.DrawnSize(h.Size) * scale:F1} px）。");
        void SaveImage(string name, BitmapSource bitmap, string details)
        {
            var path = Path.Combine(output, name);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using (var file = File.Create(path)) encoder.Save(file);
            using var input = File.OpenRead(path);
            var hash = Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant();
            report.AppendLine($"## {name}").AppendLine()
                .AppendLine($"- 尺寸为 {bitmap.PixelWidth} × {bitmap.PixelHeight} px")
                .AppendLine($"- SHA-256 为 `{hash}`").AppendLine()
                .AppendLine(details).AppendLine();
        }

        var scroll = BannerPanel(("开头停顿", productOpening), ("滚到中段 · 正文与提示来回滚动", productMiddle));
        var shrink = BannerPanel(("中等长度 · 缩小后居中", shrinkFit), ("超长文本 · 到下限后滚动", shrinkScroll));
        SaveImage("banner-甲.png", grow, Sizes(body, hint) + "\n\n" + growNotes);
        SaveImage("banner-乙.png", scroll, Sizes(body, hint) + "\n\n" + scrollNotes);
        SaveImage("banner-丙-中等.png", shrinkFit, Sizes(middleBody, middleHint) + "\n\n" + fitNotes);
        SaveImage("banner-丙-超长.png", shrinkScroll, Sizes(minimumBody, minimumHint) + "\n\n" + minimumNotes);
        SaveImage("banner-丙.png", shrink, Sizes(middleBody, middleHint) + "\n\n" + fitNotes + "\n\n" + Sizes(minimumBody, minimumHint) + "\n\n" + minimumNotes);
        SaveImage("banner-options.png", BannerPanel(
            ("甲  自动变高，正文两行，提示一行，超出省略", grow),
            ("乙  保持字号，正文与提示在横幅内来回滚动", scroll),
            ("丙  先缩字号，缩到下限仍超宽时再滚动", shrink)),
            "按甲、乙、丙顺序拼接。每帧正文、提示和字号见以上对应图片。");
        File.WriteAllText(Path.Combine(output, "result.md"), report.ToString(), new UTF8Encoding(false));
        Console.WriteLine("SUMMARY CX-074 banner-options passed=7 failed=0 (layout assertions), PNG exports=6");
    }

    private static OverlayVisorRun[] BannerWrap(OverlayVisorRun run, int maxLines, Func<OverlayVisorRun, float> measure)
    {
        var lines = new List<OverlayVisorRun>();
        var rest = run.Text;
        while (rest.Length > 0 && lines.Count < maxLines)
        {
            const float width = OverlayVisorDraw.NoticePlateWidth;
            if (measure(run with { Text = rest }) <= width)
            {
                lines.Add(run with { Text = rest });
                break;
            }
            var suffix = lines.Count + 1 == maxLines ? "…" : "";
            var starts = StringInfo.ParseCombiningCharacters(rest);
            var length = starts.Skip(1).Last(index => measure(run with { Text = rest[..index].TrimEnd() + suffix }) <= width);
            lines.Add(run with { Text = rest[..length].TrimEnd() + suffix });
            rest = rest[length..].TrimStart();
        }
        return [.. lines];
    }

    private static double FindBannerMidpoint(OverlayVisorDraw.ScrollField[] fields, float overflow, double start = 0)
    {
        return Enumerable.Range(0, 600).Select(i => start + i / 20d)
            .Select(time => (Time: time, Offset: OverlayVisorRenderer.ScrollOffsets(fields, time)))
            .Where(sample => sample.Offset[1] > 0)
            .MinBy(sample => Math.Abs(sample.Offset[0] - overflow / 2)).Time;
    }

    private static BitmapSource BannerPanel(params (string Label, BitmapSource Image)[] rows)
    {
        const int labelHeight = 29;
        var width = rows[0].Image.PixelWidth;
        var height = rows.Sum(row => labelHeight + row.Image.PixelHeight);
        var visual = new DrawingVisual();
        using (var draw = visual.RenderOpen())
        {
            var y = 0;
            foreach (var (label, image) in rows)
            {
                draw.DrawRectangle(new SolidColorBrush(Color.FromRgb(14, 20, 29)), null, new System.Windows.Rect(0, y, width, labelHeight));
                var text = new FormattedText(label, CultureInfo.GetCultureInfo("zh-CN"), FlowDirection.LeftToRight,
                    new Typeface("Microsoft YaHei UI"), 14, Brushes.WhiteSmoke, 1);
                draw.DrawText(text, new System.Windows.Point(14, y + 5));
                draw.DrawImage(image, new System.Windows.Rect(0, y + labelHeight, width, image.PixelHeight));
                y += labelHeight + image.PixelHeight;
            }
        }
        return RasterBannerPanel(visual, width, height);
    }

    private static RenderTargetBitmap RasterBannerPanel(DrawingVisual visual, int width, int height)
    {
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        return bitmap;
    }

    private static bool BannerImagesEqual(BitmapSource left, BitmapSource right)
    {
        var stride = left.PixelWidth * 4;
        var a = new byte[stride * left.PixelHeight];
        var b = new byte[a.Length];
        left.CopyPixels(a, stride, 0);
        right.CopyPixels(b, stride, 0);
        return a.AsSpan().SequenceEqual(b);
    }
}
