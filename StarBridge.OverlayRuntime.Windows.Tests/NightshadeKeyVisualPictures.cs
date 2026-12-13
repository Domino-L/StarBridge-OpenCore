using System.Globalization;
using System.IO;
using System.Numerics;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Media.Imaging;
using Media = System.Windows.Media;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DXGI;
using Vortice.Mathematics;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private const int KeyWidth = 2400, KeyHeight = 920;
    private const float NightYaw = 58 * MathF.PI / 180;
    private static readonly Color4 KeyBlack = KeyColor(3, 3, 4);
    private static readonly Color4 KeyRed = KeyColor(255, 32, 50);
    private static readonly Color4 KeyDeepRed = KeyColor(142, 10, 22);
    private static readonly Color4 KeyDarkRed = KeyColor(92, 4, 14);
    private static readonly Color4 KeyGraphite = KeyColor(120, 128, 138);

    internal static void NightshadeKeyVisual074(string output)
    {
        using var d3d = D3D11.D3D11CreateDevice(DriverType.Warp, DeviceCreationFlags.BgraSupport,
            [Vortice.Direct3D.FeatureLevel.Level_11_0]);
        using var dxgi = d3d.QueryInterface<IDXGIDevice>();
        using var factory = D2D1.D2D1CreateFactory<ID2D1Factory1>();
        using var device = factory.CreateDevice(dxgi);
        using var dc = device.CreateDeviceContext(DeviceContextOptions.None);
        dc.SetDpi(96, 96);
        var format = new Vortice.DCommon.PixelFormat(Format.B8G8R8A8_UNorm, Vortice.DCommon.AlphaMode.Premultiplied);
        using var target = dc.CreateBitmap(new SizeI(KeyWidth, KeyHeight), IntPtr.Zero, 0,
            new BitmapProperties1(format, 96, 96, BitmapOptions.Target));
        using var ink = dc.CreateSolidColorBrush(KeyRed);
        var canvas = new KeyCanvas(dc, factory, ink);
        var candidates = new (string Id, string Label, Action Draw)[]
        {
            ("1-rift", "01  夜幕裂隙", canvas.Rift),
            ("2-plate", "02  斜置底板特写", canvas.Plate),
            ("3-emblem", "03  六边形 + 光束徽记", canvas.Emblem),
        };

        Directory.CreateDirectory(output);
        var pictures = new List<(string Label, string Path, BitmapFrame Image)>();
        foreach (var (id, label, draw) in candidates)
        {
            dc.Target = target;
            dc.BeginDraw();
            dc.Clear(KeyBlack);
            draw();
            dc.EndDraw().CheckError();
            dc.Target = null;

            var path = Path.Combine(output, $"NightShadow-key-visual-{id}.png");
            Save(dc, target, null, KeyWidth, KeyHeight, path);
            pictures.Add((label, path, LoadKeyPicture(path)));
        }

        var overviewPath = Path.Combine(output, "NightShadow-key-visual-candidates.jpg");
        SaveKeyOverview(overviewPath, pictures);
        foreach (var (label, path, picture) in pictures.Append(("总览", overviewPath, LoadKeyPicture(overviewPath))))
        {
            using var stream = File.OpenRead(path);
            Console.WriteLine($"PASS NIGHTSHADE {label} {Path.GetFileName(path)} " +
                $"{picture.PixelWidth}x{picture.PixelHeight} SHA256 {Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant()}");
        }
    }

    private static BitmapFrame LoadKeyPicture(string path)
    {
        using var stream = File.OpenRead(path);
        return BitmapFrame.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
    }

    private static void SaveKeyOverview(string path, List<(string Label, string Path, BitmapFrame Image)> pictures)
    {
        const int margin = 56, labelHeight = 68, previewW = 600, previewH = 230, rowGap = 104;
        const int rowHeight = labelHeight + KeyHeight + 24 + previewH;
        var width = KeyWidth + 2 * margin;
        var height = 2 * margin + pictures.Count * rowHeight + (pictures.Count - 1) * rowGap;
        var visual = new Media.DrawingVisual();
        Media.RenderOptions.SetBitmapScalingMode(visual, Media.BitmapScalingMode.HighQuality);
        var foreground = new Media.SolidColorBrush(Media.Color.FromRgb(120, 128, 138));
        var background = new Media.SolidColorBrush(Media.Color.FromRgb(3, 3, 4));
        using (var context = visual.RenderOpen())
        {
            context.DrawRectangle(background, null, new System.Windows.Rect(0, 0, width, height));
            for (var i = 0; i < pictures.Count; i++)
            {
                var (label, _, picture) = pictures[i];
                var top = margin + i * (rowHeight + rowGap);
                var text = new Media.FormattedText(label, CultureInfo.GetCultureInfo("zh-CN"),
                    FlowDirection.LeftToRight, new Media.Typeface("Microsoft YaHei UI"), 36, foreground, 1);
                context.DrawText(text, new Point(margin, top));
                context.DrawImage(picture, new System.Windows.Rect(margin, top + labelHeight, KeyWidth, KeyHeight));
                context.DrawImage(picture, new System.Windows.Rect((width - previewW) / 2,
                    top + labelHeight + KeyHeight + 24, previewW, previewH));
            }
        }

        var bitmap = new RenderTargetBitmap(width, height, 96, 96, Media.PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var encoder = new JpegBitmapEncoder { QualityLevel = 95 };
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream = File.Create(path);
        encoder.Save(stream);
    }

    private static Color4 KeyColor(int r, int g, int b) => new(r / 255f, g / 255f, b / 255f, 1);
    private static Color4 KeyAlpha(Color4 color, float opacity) => new(color.R, color.G, color.B, opacity);

    private sealed class KeyCanvas(ID2D1DeviceContext dc, ID2D1Factory1 factory, ID2D1SolidColorBrush ink)
    {
        private static readonly Vector2 Center = new(1200, 460);
        private static readonly float CosYaw = MathF.Cos(NightYaw), SinYaw = MathF.Sin(NightYaw);

        public void Rift()
        {
            Scene(1, 1);
            // The two projected wings run behind the opening, with the horizon on a shared grid row.
            foreach (var side in new[] { -1, 1 })
            {
                Vector2 At(float x, float y) => Center + new Vector2(side * x, y);
                Beam(At(1140, 0), At(20, 0));
                var cavity = new[] { At(225, -345), At(74, -429), At(15, -370), At(15, 367),
                    At(74, 429), At(225, 345), At(137, 270), At(137, -270) };
                Shade(cavity, At(15, 0), At(225, 0),
                    [(0, KeyBlack, .98f), (.47f, KeyDeepRed, .20f), (1, KeyDarkRed, 0)]);

                Line(At(24, -370), At(24, 369), KeyDeepRed, .74f, 2);
                for (var t = -20; t <= 20; t++)
                {
                    var major = t % 5 == 0;
                    Line(At(33, t * 14), At(major ? 54 : 42, t * 14),
                        major ? KeyRed : KeyGraphite, major ? .64f : .50f, major ? 2.5f : 1.4f);
                }

                foreach (var end in new[] { -1, 1 })
                {
                    Vector2 Arm(float x, float y) => At(x, end * y);
                    Trace(KeyGraphite, .59f, 2, [Arm(280, 317), Arm(220, 317), Arm(141, 393), Arm(65, 393)]);
                    Trace(KeyDeepRed, .96f, 7, [Arm(206, 326), Arm(178, 326), Arm(122, 382), Arm(77, 382)]);
                    Trace(KeyRed, .87f, 6, [Arm(62, 382), Arm(44, 364), Arm(44, 316)]);
                }
            }

            var start = new Vector2(1200, 82);
            var front = new Vector2(1200, 831);
            EdgeLight(start, front, .96f, 6);
            Dot(front);
        }

        public void Plate()
        {
            Scene(.82f, .76f);

            // A 45-degree cut in plate coordinates stays a cut through the same perspective as the face.
            const float l = -940, r = 940, b = 118, t = -118, cut = 38;
            Vector2 P(float x, float y) => PlatePoint(x, y);
            var face = new[] { P(l, t + cut), P(l + cut, t), P(r - cut, t), P(r, t + cut),
                P(r, b - cut), P(r - cut, b), P(l + cut, b), P(l, b - cut) };
            Shade(face, P(l, 0), P(r, 0), [(0, KeyBlack, 1), (1, KeyBlack, 1)]);
            Shade(face, P(l, 0), P(r, 0), [(0, KeyDarkRed, .35f), (.20f, KeyGraphite, .15f),
                (.77f, KeyGraphite, .097f), (1, KeyDeepRed, .17f)]);
            Trace(KeyGraphite, .72f, 3, [.. face, face[0]]);
            EdgeLight(face[7], face[0], .98f, 6);
            EdgeLight(face[0], face[1], .88f, 5);
            EdgeLight(face[1], face[2], .48f, 3);
            Beam(face[2], face[1]);
            Dot(face[0]);

            foreach (var y in new[] { t + 14, b - 14 })
            {
                for (var i = 0; i < 20; i++)
                {
                    var x = -840 + i * 87;
                    Line(P(x, y), P(x + 57, y), KeyGraphite, .57f - i * .018f, 2);
                }
            }

            for (var i = 0; i <= 25; i++)
            {
                var major = i % 5 == 0;
                var y = -75 + i * 6;
                Line(P(-921, y), P(major ? -889 : -909, y), major ? KeyRed : KeyGraphite,
                    major ? .93f : .67f, major ? 3 : 1.8f);
            }

            for (var i = 0; i < 4; i++)
            {
                var y = -55 + 37 * i;
                var node = Hexagon(new Vector2(-840, y), 12);
                Vector2 Project(Vector2 point) => P(point.X, point.Y);
                Trace(i == 0 ? KeyRed : KeyGraphite, .76f, 2.5f, [.. node.Select(Project), Project(node[0])]);
            }

            // The top and bottom brackets follow the model corners, including the chamfers.
            foreach (var side in new[] { -1, 1 })
            {
                var y = side * b;
                Trace(KeyRed, .98f, 5, [P(l - 14, y - side * 64), P(l - 14, y - side * 35),
                    P(l + 30, y + side * 10), P(l + 92, y + side * 10)]);
                Trace(KeyDeepRed, .98f, 6, [P(r - 185, y + side * 10), P(r - 34, y + side * 10),
                    P(r + 18, y - side * 36), P(r + 18, y - side * 66)]);
                Trace(KeyGraphite, .34f, 2, [P(-760, y - side * 38), P(-690, y - side * 71),
                    P(676, y - side * 71), P(755, y - side * 45)]);
            }
        }

        public void Emblem()
        {
            Scene(.90f, .84f);
            foreach (var side in new[] { -1, 1 })
            {
                var join = Center + new Vector2(side * 344, 0);
                Beam(Center + new Vector2(side * 1175, 0), join);
                foreach (var end in new[] { -1, 1 })
                {
                    Vector2 Corner(float x, float y) => Center + new Vector2(side * x, end * y);
                    Trace(KeyGraphite, .48f, 2.5f, [Corner(1129, 327), Corner(1129, 371), Corner(1106, 394), Corner(1055, 394)]);
                    Line(Corner(1106, 394), Corner(1094, 394), KeyRed, .65f, 3);
                }
            }

            var hex = Hexagon(Center, 344);
            Shade(hex, Center + new Vector2(0, -300), Center + new Vector2(0, 300),
                [(0, KeyBlack, 1), (1, KeyBlack, 1)]);
            Shade(hex, Center + new Vector2(0, -300), Center + new Vector2(0, 300),
                [(0, KeyGraphite, .17f), (.48f, KeyDarkRed, .36f), (1, KeyGraphite, .10f)]);
            Trace(KeyGraphite, .88f, 4, [.. hex, hex[0]]);
            var inner = Hexagon(Center, 306);
            Trace(KeyGraphite, .38f, 2, [.. inner, inner[0]]);
            for (var i = 0; i < 6; i++)
            {
                var prev = hex[(i + 5) % 6];
                var corner = hex[i];
                var next = hex[(i + 1) % 6];
                if (i % 3 == 0)
                {
                    EdgeLight(Vector2.Lerp(corner, prev, .37f), corner, .97f, 7);
                    EdgeLight(corner, Vector2.Lerp(corner, next, .37f), .97f, 7);
                }
                else
                {
                    Trace(KeyDeepRed, .98f, 7, [Vector2.Lerp(corner, prev, .28f), corner, Vector2.Lerp(corner, next, .28f)]);
                }
            }

            for (var i = 0; i < 100; i++)
            {
                var angle = i * (MathF.Tau / 100);
                var direction = new Vector2(MathF.Cos(angle), MathF.Sin(angle));
                var major = i % 5 == 0;
                Line(Center + direction * (major ? 363 : 378), Center + direction * 391,
                    major ? KeyRed : KeyGraphite, major ? .79f : .67f, major ? 3.4f : 2);
            }
        }

        private void Scene(float grid, float atmosphere)
        {
            var frame = new Vector2[] { new(0, 0), new(KeyWidth, 0), new(KeyWidth, KeyHeight), new(0, KeyHeight) };
            Shade(frame, new Vector2(0, 460), new Vector2(KeyWidth, 460),
                [(0, KeyDarkRed, .25f * atmosphere), (.22f, KeyGraphite, .086f), (.50f, KeyBlack, 0),
                 (.78f, KeyGraphite, .086f), (1, KeyDarkRed, .25f * atmosphere)]);

            foreach (var side in new[] { -1, 1 })
            {
                Vector2 Grid(float depth, float y)
                {
                    var distance = 1100 + depth * SinYaw;
                    var x = side * (1580 - depth * CosYaw);
                    return Center + new Vector2(x, y) * (880 / distance);
                }

                const float far = 2520;
                for (var column = 0; column <= 12; column++)
                {
                    var depth = column * (far / 12);
                    var opacity = .48f - column * .032f;
                    Line(Grid(depth, -1850), Grid(depth, 1850), KeyGraphite, opacity * grid, column % 4 == 0 ? 2.3f : 1.4f);
                }

                for (var row = -12; row <= 12; row++)
                {
                    var y = row * 148;
                    var opacity = (row % 4 == 0 ? .52f : .28f) * grid;
                    GradientLine(Grid(0, y), Grid(far, y), row == 0 ? 2.6f : 1.55f,
                        [(0, KeyGraphite, opacity), (.55f, KeyGraphite, opacity * .7f), (1, KeyGraphite, .025f)]);
                }

                GradientLine(Grid(0, 0), Grid(far, 0), 3,
                    [(0, KeyDeepRed, .8f), (.62f, KeyDarkRed, .65f), (1, KeyDeepRed, 0)]);
            }
        }

        private static Vector2 PlatePoint(float x, float y)
        {
            var depth = 2300 + x * SinYaw;
            var projection = new Vector2(x * CosYaw, y) * (4300 / depth);
            return new Vector2(1572, 432) + Vector2.Transform(projection, Matrix3x2.CreateRotation(-4 * MathF.PI / 180));
        }

        private static Vector2[] Hexagon(Vector2 center, float radius) =>
            Enumerable.Range(0, 6).Select(i =>
            {
                var angle = i * (MathF.Tau / 6);
                return center + new Vector2(MathF.Cos(angle), MathF.Sin(angle)) * radius;
            }).ToArray();

        private void EdgeLight(Vector2 a, Vector2 b, float power, float width)
        {
            const float radius = 5.5f, strength = .55f;
            Line(a, b, KeyRed, power * strength * .21f, width + 2 * radius);
            Line(a, b, KeyRed, power * strength * .46f, width + radius);
            Line(a, b, KeyRed, power, width);
        }

        private void Dot(Vector2 point)
        {
            ink.Color = KeyAlpha(KeyRed, .24f);
            dc.FillEllipse(new Ellipse(point, 12, 12), ink);
            ink.Color = KeyRed;
            dc.FillEllipse(new Ellipse(point, 7, 7), ink);
        }

        private void Beam(Vector2 a, Vector2 b)
        {
            void Layer(float width, Color4 color, float level, float tail)
            {
                GradientLine(a, b, width, [(0, color, tail), (.40f, color, level * .18f),
                    (.65f, color, level), (.84f, color, level), (1, color, 0)]);
            }

            const float power = .7f;
            Layer(34, KeyDarkRed, .28f * power, 0);
            Layer(14, KeyRed, .16f * power, 0);
            Layer(3.4f, KeyRed, .5f * power, 0);
            Layer(1.3f, KeyRed, .9f * power, 0);
        }

        private void Line(Vector2 a, Vector2 b, Color4 color, float opacity, float width)
        {
            ink.Color = KeyAlpha(color, opacity);
            dc.DrawLine(a, b, ink, width);
        }

        private void Trace(Color4 color, float opacity, float width, Vector2[] vertices)
        {
            for (var i = 1; i < vertices.Length; i++)
                Line(vertices[i - 1], vertices[i], color, opacity, width);
        }

        private ID2D1LinearGradientBrush Gradient(Vector2 a, Vector2 b,
            (float Position, Color4 Color, float Opacity)[] stops)
        {
            using var collection = dc.CreateGradientStopCollection(stops.Select(stop => new GradientStop
            {
                Position = stop.Position,
                Color = KeyAlpha(stop.Color, stop.Opacity),
            }).ToArray());
            return dc.CreateLinearGradientBrush(new LinearGradientBrushProperties { StartPoint = a, EndPoint = b }, collection);
        }

        private void GradientLine(Vector2 a, Vector2 b, float width,
            (float Position, Color4 Color, float Opacity)[] stops)
        {
            using var brush = Gradient(a, b, stops);
            dc.DrawLine(a, b, brush, width);
        }

        private void Shade(Vector2[] vertices, Vector2 a, Vector2 b,
            (float Position, Color4 Color, float Opacity)[] stops)
        {
            using var geometry = factory.CreatePathGeometry();
            using (var sink = geometry.Open())
            {
                sink.BeginFigure(vertices[0], FigureBegin.Filled);
                foreach (var vertex in vertices.Skip(1))
                    sink.AddLine(vertex);
                sink.EndFigure(FigureEnd.Closed);
                sink.Close();
            }

            using var brush = Gradient(a, b, stops);
            dc.FillGeometry(geometry, brush);
        }
    }
}
