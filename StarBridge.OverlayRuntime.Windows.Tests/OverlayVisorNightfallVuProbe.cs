using System.Collections.Immutable;
using System.Globalization;
using System.IO;
using System.Text;
using StarBridge.OverlayRuntime.Windows.Music;

namespace StarBridge.Desktop.Tests;

/// <summary>
/// --nightfall-vu-probe &lt;wav&gt; &lt;out&gt;: feeds a 24 kHz stereo 16-bit recording through the real detector (20 ms hops,
/// as the loopback does) and draws 夜幕之声 with the real renderer at 25 fps, so the right strip's meters can be compared
/// with the top wave on the same audio. Writes seq-NNNN.png and levels.csv (time, L/R level and peak, the 24 bands).
/// </summary>
internal static partial class OverlayVisorTests
{
    internal static void NightfallVuProbe(string wav, string output)
    {
        Directory.CreateDirectory(output);
        var (left, right) = ReadStereo16(wav);
        var detector = new OverlayBeatDetector();
        using var surface = new AppearanceSurface(RallyFrameWidth, RallyFrameHeight, allowWarp: true);
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        var scene = NightfallRallyShowcase() with { ShowNotice = false, NoticeTitle = "", NoticeBody = "", NoticeTimer = "" };
        var csv = new StringBuilder("t,left,right,leftPeak,rightPeak," + string.Join(',', Enumerable.Range(0, 24).Select(i => $"b{i}")) + "\n");
        const int perFrame = OverlayBeatDetector.SampleRate / 25;
        var mono = new float[perFrame];
        var stereo = new float[perFrame * 2];
        for (int n = 0, at = 0; at + perFrame <= left.Length; n++, at += perFrame)
        {
            for (var i = 0; i < perFrame; i++)
            {
                stereo[2 * i] = left[at + i];
                stereo[2 * i + 1] = right[at + i];
                mono[i] = 0.5f * (left[at + i] + right[at + i]);
            }
            detector.Process(mono, stereo);
            var c = detector.Current;
            var t = (at + perFrame) / (double)OverlayBeatDetector.SampleRate;
            var music = NightfallTrack() with
            {
                Version = 5000 + n,
                AnimationTime = TimeSpan.FromSeconds(8.6 + t),
                Position = TimeSpan.FromSeconds(14.4 + t),
                Bands = c.Bands,
                BandPeaks = c.BandPeaks,
                SpectrumHistory = [c.Bands],
                Waveform = c.Waveform,
                LeftLevel = c.LeftLevel,
                RightLevel = c.RightLevel,
                LeftPeak = c.LeftPeak,
                RightPeak = c.RightPeak,
                RecentBeats = [.. c.RecentBeats.Select(b => (b.AgeSeconds, b.Strength))],
                BeatCount = c.BeatCount,
            };
            surface.Draw(renderer, scene with { Music = music }, 10 + t);
            Save(surface.Context, surface.Bitmap, null, RallyFrameWidth, RallyFrameHeight, Path.Combine(output, $"seq-{n:0000}.png"), forcePng: true);
            csv.Append(FormattableString.Invariant($"{t:0.000},{c.LeftLevel:0.0000},{c.RightLevel:0.0000},{c.LeftPeak:0.0000},{c.RightPeak:0.0000},"))
                .Append(string.Join(',', c.Bands.Select(v => v.ToString("0.0000", CultureInfo.InvariantCulture)))).Append('\n');
        }
        File.WriteAllText(Path.Combine(output, "levels.csv"), csv.ToString());
        Console.WriteLine("PASS|nightfall-vu-probe|" + output);
    }

    private static (float[] Left, float[] Right) ReadStereo16(string path)
    {
        var bytes = File.ReadAllBytes(path);
        var at = 12;
        while (at + 8 <= bytes.Length && Encoding.ASCII.GetString(bytes, at, 4) != "data")
            at += 8 + BitConverter.ToInt32(bytes, at + 4);
        var length = BitConverter.ToInt32(bytes, at + 4) / 4;
        var left = new float[length];
        var right = new float[length];
        for (var i = 0; i < length; i++)
        {
            left[i] = BitConverter.ToInt16(bytes, at + 8 + 4 * i) / 32768f;
            right[i] = BitConverter.ToInt16(bytes, at + 10 + 4 * i) / 32768f;
        }
        return (left, right);
    }
}
