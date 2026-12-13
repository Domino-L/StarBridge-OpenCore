using System.Collections.Immutable;
using System.IO;
using StarBridge.OverlayRuntime.Windows.Music;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// --nightfall-motion-frames &lt;out&gt; [backdrop]: 夜幕之声's members and events with music that changes every frame (a
/// synthetic 120 BPM track: kick on every beat, the bands and levels following it, the histories scrolling), so the parts
/// that move with the music can be compared against the preview. Real renderer, 1920x1080, 60 fps, four seconds.
/// </summary>
internal static partial class OverlayVisorTests
{
    private static OverlayVisorMusic NightfallMusicAt(double t, long version)
    {
        const double beat = 0.5; // 120 BPM
        var since = t % beat;
        var kick = (float)Math.Exp(-since * 9);
        var beats = Enumerable.Range(0, 6).Select(k => since + k * beat).Where(a => a <= t).Reverse()
            .Select(a => (a, 0.7f + 0.25f * (float)Math.Sin(a * 3 + t))).ToImmutableArray();
        float Band(int i, double at)
        {
            var low = i < 6 ? 0.55f * (float)Math.Exp(-(at % beat) * 9) : 0;
            var body = 0.32f + 0.22f * (float)Math.Sin(at * 2.3 + i * 0.61) + 0.12f * (float)Math.Sin(at * 7.1 + i * 1.7);
            return Math.Clamp((body + low) * (1 - 0.018f * i), 0, 1);
        }
        var bands = Enumerable.Range(0, 24).Select(i => Band(i, t)).ToImmutableArray();
        var history = Enumerable.Range(1, 6).Select(row => Enumerable.Range(0, 24).Select(i => Band(i, t - row * 0.12)).ToImmutableArray()).ToImmutableArray();
        float Level(double at) => Math.Clamp(0.45f + 0.35f * (float)Math.Exp(-(at % beat) * 9) + 0.08f * (float)Math.Sin(at * 5.3), 0, 1);
        var level = Level(t);
        // left leans on the kick and bass, right on the hats and snare, so the two columns move apart
        float Side(double at, int side)
        {
            var a = at % beat;
            var hat = (float)Math.Exp(-((at + beat / 2) % beat) * 40);
            var snare = (long)(at / beat) % 2 == 1 ? (float)Math.Exp(-a * 14) : 0;
            var kickAt = (float)Math.Exp(-a * 9);
            var drift = 0.06f * (float)Math.Sin(at * (side == 0 ? 3.1 : 2.3) + side);
            return Math.Clamp(side == 0
                ? 0.36f + 0.42f * kickAt + 0.08f * snare + drift
                : 0.34f + 0.22f * kickAt + 0.22f * hat + 0.2f * snare + drift, 0, 1);
        }
        // the peaks the detector would show: pushed up by the level, held, then falling with gravity (same constants)
        var peaks = new float[26];
        var hold = new float[26];
        var speed = new float[26];
        const double dt = 1 / 60.0;
        for (var n = 0; n <= (int)Math.Round(t / dt); n++)
        {
            var at = n * dt;
            for (var i = 0; i < 26; i++)
            {
                var v = i < 24 ? Band(i, at) : Side(at, i - 24) * 1.08f;
                if (v >= peaks[i]) { peaks[i] = v; hold[i] = OverlayBeatDetector.PeakHoldSeconds; speed[i] = 0; }
                else if (hold[i] > 0) hold[i] -= (float)dt;
                else { speed[i] += OverlayBeatDetector.PeakGravity * (float)dt; peaks[i] = MathF.Max(v, peaks[i] - speed[i] * (float)dt); }
            }
        }
        return NightfallTrack() with
        {
            Version = version,
            AnimationTime = TimeSpan.FromSeconds(8.6 + t),
            Position = TimeSpan.FromSeconds(14.4 + t),
            Bands = bands,
            BandPeaks = [.. peaks.Take(24)],
            SpectrumHistory = history,
            LevelHistory = [.. Enumerable.Range(0, 90).Select(i => Math.Clamp(0.45f + 0.35f * (float)Math.Exp(-((t - i / 30.0) % beat + beat) % beat * 9), 0, 1))],
            Waveform = NightfallWaveAt(t, 0.45f * (Side(t, 0) + Side(t, 1))),
            LeftLevel = Side(t, 0), RightLevel = Side(t, 1),
            LeftPeak = MathF.Min(1, peaks[24]), RightPeak = MathF.Min(1, peaks[25]),
            RecentBeats = beats,
            BeatCount = (long)(t / beat),
        };
    }

    /// <summary>A small synthetic track at 48 kHz (kick with a pitch drop, bass, a chord, off-beat hats, snare on two
    /// and four), read the way the detector reads it: the newest 16 ms at every 8th sample, scaled to its own peak and
    /// then to the loudness.</summary>
    private static ImmutableArray<float> NightfallWaveAt(double t, float loudness)
    {
        static float Noise(long n)
        {
            var x = (uint)(n * 2654435761L) ^ 0x9E3779B9u;
            x ^= x >> 15; x *= 0x2C1B3C6Du; x ^= x >> 12;
            return (x & 0xFFFF) / 32768f - 1;
        }
        static float Pcm(long n)
        {
            const double rate = 48_000, beat = 0.5;
            var at = n / rate;
            var a = at % beat;
            var kick = 0.55 * Math.Sin(2 * Math.PI * (48 * a + 2.6 * (1 - Math.Exp(-a * 28)))) * Math.Exp(-a * 10);
            var bass = 0.12 * Math.Sin(2 * Math.PI * 55 * at) * (0.6 + 0.4 * Math.Sin(2 * Math.PI * 0.5 * at));
            var chord = 0.1 * (Math.Sin(2 * Math.PI * 440 * at) + Math.Sin(2 * Math.PI * 554.4 * at) + Math.Sin(2 * Math.PI * 659.3 * at)) +
                0.05 * Math.Sin(2 * Math.PI * 1318.5 * at) * (0.5 + 0.5 * Math.Sin(2 * Math.PI * 1.5 * at));
            var hatAge = (at + beat / 2) % beat;
            var hat = 0.4 * Noise(n) * Math.Exp(-hatAge * 45) + 0.07 * Noise(n + 3);
            var snare = (long)(at / beat) % 2 == 1 ? 0.38 * Noise(n + 7) * Math.Exp(-a * 18) : 0;
            return (float)(kick + bass + chord + hat + snare);
        }
        const int points = 96, step = 8;
        var end = (long)(t * 48_000);
        var raw = new float[points];
        var peak = 1e-4f;
        for (var i = 0; i < points; i++)
        {
            raw[i] = Pcm(end - (points - i) * step);
            peak = MathF.Max(peak, MathF.Abs(raw[i]));
        }
        var gain = MathF.Min(1, loudness) * 0.9f / peak;
        return [.. raw.Select(v => v * gain)];
    }

    internal static void NightfallMotionFrames(string output, string? backdrop)
    {
        if (backdrop is not null) backdrop = Path.GetFullPath(backdrop);
        Directory.CreateDirectory(output);
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var scene = NightfallRallyShowcase() with { ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "" };
        for (var n = 0; n <= 240; n++)
        {
            var t = n / 60.0;
            surface.Draw(renderer, scene with { Music = NightfallMusicAt(t, 1000 + n) }, 10 + t);
            Save(surface.Context, surface.Bitmap, backdrop, RallyFrameWidth, RallyFrameHeight, Path.Combine(output, $"seq-{n:0000}.png"), forcePng: true);
        }
        Console.WriteLine("PASS|nightfall-motion-frames|241 frames");
    }
}
