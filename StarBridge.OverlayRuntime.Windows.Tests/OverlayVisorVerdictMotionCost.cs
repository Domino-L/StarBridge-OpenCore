using System.Diagnostics;
using System.IO;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// 裁决 v2 module motion cost (effects spec section 11): milliseconds per animated frame at 1440p, offscreen, each frame
/// timed through a pixel readback so the GPU work is included. Usage: --verdict-v2-motion-cost &lt;out&gt; [rounds].
/// </summary>
internal static partial class OverlayVisorTests
{
    internal static void VerdictMotionCost(string output, int rounds)
    {
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface();
        var report = new List<string> { $"rounds {rounds}, 60 fps, 1440p, ms per animated frame (render + readback)" };
        // the same scene changes measured on each look, so 裁决 is compared with the default visor and 夜影 on one method
        var looks = new (string Name, OverlayVisorAppearance Look)[]
        {
            ("裁决", OverlayVisorAppearance.Alternate2), ("default", OverlayVisorAppearance.Default), ("夜影", OverlayVisorAppearance.Alternate),
        };
        foreach (var (lookName, look) in looks)
        foreach (var verdictSample in VerdictMotionFixtures())
        {
            OverlayVisorScene Restyle(OverlayVisorScene scene) => scene with { Style = scene.Style with { Appearance = look } };
            var sample = verdictSample with { Before = Restyle(verdictSample.Before), After = Restyle(verdictSample.After) };
            var times = new List<double>();
            var animating = 0;
            for (var round = 0; round < rounds; round++)
            {
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
                surface.DrawSettled(renderer, sample.Before);
                ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
                var frames = (int)Math.Floor(sample.Duration * 60);
                for (var frame = 0; frame < frames; frame++)
                {
                    var now = 30 + frame / 60.0;
                    var watch = Stopwatch.StartNew();
                    surface.Draw(renderer, sample.After, now);
                    ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight);
                    // the first frame of each round also draws the changed static layer once; it is reported apart
                    if (frame > 0) times.Add(watch.Elapsed.TotalMilliseconds);
                    if (frame > 0 && renderer.Animating(now)) animating++;
                }
            }
            times.Sort();
            double At(double q) => times[Math.Clamp((int)Math.Round(q * (times.Count - 1)), 0, times.Count - 1)];
            report.Add(FormattableString.Invariant($"{lookName} {sample.Name}: frames {times.Count} (animating {animating}), median {At(0.5):F2}, P90 {At(0.9):F2}, max {times[^1]:F2}"));
        }
        File.WriteAllLines(Path.Combine(output, "cost.txt"), report);
        Console.WriteLine("PASS|verdict-v2-motion-cost|" + string.Join(" | ", report));
    }
}
