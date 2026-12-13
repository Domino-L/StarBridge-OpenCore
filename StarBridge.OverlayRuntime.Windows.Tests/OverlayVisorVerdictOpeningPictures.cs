using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;
using System.Windows.Media.Imaging;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    private sealed record OpeningCaptureFrame(double TimelineMilliseconds, double RenderMilliseconds, string PixelHash, int Redraws);
    private sealed record OpeningCaptureClip(string Appearance, OpeningCaptureFrame[] Frames,
        bool LastOpeningEqualsSettled, int SettledRedraws, bool AnimatingAfterOpening, bool? AnimatingAfterClosing);

    private static OverlayVisorScene VerdictOpeningFixture() => AppearanceFixture() with
    {
        ShowEvents = true, EventsPlaced = true, Events = AppearanceEvents[..2],
        ShowChat = true, ChatPlaced = true, ShowNotice = true, ModuleMotion = true,
    };

    internal static void VerdictOpeningPictures(string output, string backdrop)
    {
        var fullBackdrop = Path.GetFullPath(backdrop);
        if (!File.Exists(fullBackdrop)) throw new FileNotFoundException("Provide a local backdrop file.", fullBackdrop);
        using var surface = new AppearanceSurface();
        var scene = VerdictOpeningFixture();
        var clips = new[]
        {
            Capture("verdict", VerdictAppearance(scene), close: true),
            Capture("default", scene, close: false),
            Capture("nightshade", AlternateAppearance(scene), close: false),
        };
        File.WriteAllText(Path.Combine(output, "report.json"),
            JsonSerializer.Serialize(clips, new JsonSerializerOptions { WriteIndented = true }));

        OpeningCaptureClip Capture(string name, OverlayVisorScene look, bool close)
        {
            const int fps = 60, openingFrames = 57, steadyFrames = 10, closingFrames = 18;
            var directory = Path.Combine(output, name);
            var crops = Path.Combine(directory, "right-modules");
            Directory.CreateDirectory(crops);
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            var frames = new List<OpeningCaptureFrame>();
            var opening = look with { OpenAt = 10, CloseAt = double.PositiveInfinity };
            for (var i = 0; i < openingFrames; i++) Frame("open", i, i, opening);
            var openingHash = frames[^1].PixelHash;
            var redraws = renderer.Redraws;
            for (var i = 0; i < steadyFrames; i++) Frame("still", i, openingFrames + i, look);
            var stable = frames.Skip(openingFrames).All(frame => frame.PixelHash == openingHash);
            var settledRedraws = renderer.Redraws - redraws;
            var openingBusy = renderer.Animating(10 + (openingFrames + steadyFrames - 1) / (double)fps);
            bool? closingBusy = null;
            if (close)
            {
                var closing = look with { CloseAt = 10 + (openingFrames + steadyFrames) / (double)fps };
                for (var i = 0; i < closingFrames; i++) Frame("close", i, openingFrames + steadyFrames + i, closing);
                var end = closing.CloseAt + 0.3;
                surface.Draw(renderer, closing, end);
                closingBusy = renderer.Animating(end);
            }
            return new(name, [.. frames], stable, settledRedraws, openingBusy, closingBusy);

            void Frame(string phase, int index, int frame, OverlayVisorScene input)
            {
                var seconds = frame / (double)fps;
                var start = Stopwatch.GetTimestamp();
                surface.Draw(renderer, input, 10 + seconds);
                var milliseconds = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
                var raw = ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
                frames.Add(new(seconds * 1000, milliseconds, Convert.ToHexString(SHA256.HashData(raw)), renderer.Redraws));
                var file = $"{phase}-{index:000}.jpg";
                var path = Path.Combine(directory, file);
                Save(surface.Context, surface.Bitmap, fullBackdrop, AppearanceWidth, AppearanceHeight, path);
                using var source = File.OpenRead(path);
                var picture = BitmapDecoder.Create(source, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
                var rightHalf = new CroppedBitmap(picture, new Int32Rect(AppearanceWidth / 2, 0, AppearanceWidth / 2, AppearanceHeight));
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(rightHalf));
                using var target = File.Create(Path.Combine(crops, Path.ChangeExtension(file, ".png")));
                encoder.Save(target);
            }
        }
    }

    // The capture file and its CLI branch also compile on the V1 base, so the reference
    // can be produced on the same device with the same fixture and font rasterizer.
    internal static void CompareVerdictOpeningBaselines(string baseline, string current)
    {
        OpeningCaptureClip Read(string path, string appearance) =>
            (JsonSerializer.Deserialize<OpeningCaptureClip[]>(File.ReadAllText(path)) ?? [])
                .Single(clip => clip.Appearance == appearance);
        foreach (var appearance in new[] { "default", "nightshade" })
        {
            var expected = Read(baseline, appearance);
            var actual = Read(current, appearance);
            RequireAppearance(expected.Frames.Select(f => (f.TimelineMilliseconds, f.PixelHash, f.Redraws))
                .SequenceEqual(actual.Frames.Select(f => (f.TimelineMilliseconds, f.PixelHash, f.Redraws))),
                $"{appearance}: transition and settled pixels and redraw counts match the V1 reference");
        }
    }
}
