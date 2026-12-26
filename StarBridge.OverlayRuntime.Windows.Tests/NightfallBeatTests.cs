using System.Security.Cryptography;
using static System.Math;
using StarBridge.OverlayRuntime.Windows.Music;

namespace StarBridge.Desktop.Tests;

internal static partial class OverlayVisorTests
{
    internal static void RunNightfallBeat()
    {
        CheckMusicWanted();
        CheckMusicPacing();
        Func<OverlayVisorAppearance, bool, bool, bool, bool, bool> wanted = OverlayCompositionHudWindow.VisorMusicWanted;
        var source = new CountingMusicSource();
        using var window = Window(3, 960, 540, tweak: s => s with { EnableStartupTransition = false });
        window.VisorAppearanceOverride = OverlayVisorAppearance.Alternate3;
        window.VisorMusicSource = source;
        // Only the render-thread visibility bit is needed. Never show the fixture.
        window.GetType().GetField("_isVisible", All)!.SetValue(window, true);
        source.Publish(OverlayVisorMusicSource.Convert(new OverlayMusicSnapshot
        {
            HasMedia = true, IsPaused = false, Title = "远航序曲", NightfallPulse = (0, 1, 1, false),
        }, 1));
        var reading = Call(window, "TakeVisorMusic", wanted(OverlayVisorAppearance.Alternate3, true, false, false, false));
        RequireAppearance(source.Running && reading is OverlayVisorMusic { Playing: true, Title: "远航序曲", PulseEnvelope: 1 },
            "Nightfall reads the playing title and pulse independently of transition settings");
        CheckBeatGaps();
        CheckSelectedBands();
        foreach (char kind in "bdec")
        {
            var (samples, hits) = BeatTrack(kind);
            var detector = new OverlayBeatDetector(OverlayBeatSource.FullSpectrum);
            var events = new List<double>();
            var changes = new List<double>();
            var stereo = new float[960];
            int frames = kind == 'e' ? 1200 : 600;
            for (int i = 0; i < frames; i++)
            {
                var packet = samples.AsSpan(i * 480, 480);
                for (int j = 0; j < stereo.Length; j++) stereo[j] = packet[j / 2];
                var before = detector.Current.NightfallPulse.Count;
                bool locked = detector.PulseLocked;
                detector.Process(packet, stereo);
                double now = (i + 1) * 0.02;
                if (detector.PulseLocked != locked) changes.Add(now);
                double display = Ceiling((now + 0.05) * 30 - 1e-9) / 30;
                if (detector.Current.NightfallPulse.Count > before && display < frames * 0.02)
                    events.Add(display);
            }
            var kicks = hits.Where(h => h.Kind == 'K' && h.Time < frames * 0.02).Select(h => h.Time).ToList();
            int matched = events.Count(time => kicks.RemoveAll(k => time - k is >= -0.040001 and <= 0.100001) == 1);
            int extra = events.Count - matched;
            RequireAppearance(kind switch
            {
                'b' => matched >= 17 && extra <= 1 && detector.Current.Tempo == 90,
                'd' => events[0] is >= 4 and <= 4.1 && matched == 16 && extra == 0,
                'e' => changes is [< 12, > 12 and < 16, <= 16] && extra <= 2 &&
                       events.Any(t => t > changes[1] && t < changes[2]) && detector.Current.Tempo == 140,
                'c' => detector.Current.Tempo == 174,
                _ => false,
            }, $"{kind} matched={matched} extra={events.Count - matched} first={events.FirstOrDefault()} bpm={detector.Current.Tempo} locks={string.Join(',', changes)}");
        }
#if STARBRIDGE_COMMERCIAL_APPEARANCES
        CheckMeterEnvelope();
        using var surface = new AppearanceSurface(2560, 1440, true);
        foreach (bool off in new[] { false, true })
        {
            var fixture = AppearanceFixture();
            byte[] DrawReading(OverlayVisorMusic reading)
            {
                using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
                surface.DrawSettled(renderer, fixture with
                {
                    ShowTeam = true, ModuleMotion = off, ModuleFrameRateOff = off,
                    OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
                    Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3 }, Music = reading,
                });
                return SHA256.HashData(ReadVisorPixels(surface.Context, surface.Bitmap, 2560, 1440));
            }
            var song = (OverlayVisorMusic)reading!;
            var peak = DrawReading(song);
            var legacy = song with { NightfallPulse = null, RecentBeats = [(0, 1)] };
            RequireAppearance(!peak.SequenceEqual(DrawReading(song with { Title = "深空" })) &&
                !peak.SequenceEqual(DrawReading(song with { NightfallPulse = default((double, float, long, bool)) })) &&
                !DrawReading(legacy).SequenceEqual(DrawReading(legacy with { RecentBeats = [] })),
                $"title and both legacy and new pulses remain visible with {(off ? "frame rate off" : "reduced motion")}");
        }
        var playing = Playing(7) with { BeatCount = 4, RecentBeats = [(0.02, 1f)], NightfallPulse = (-0.05, 1, 4, true) };
        CheckSonarPulse(surface, playing);
        foreach (var look in Enum.GetValues<OverlayVisorAppearance>())
        {
            var fixture = AppearanceFixture();
            var input = fixture with
            {
                ShowTeam = true, OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
                Style = fixture.Style with { Appearance = look },
                Music = look == OverlayVisorAppearance.Alternate3 ? null : playing,
            };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, input);
            var pixels = ReadVisorPixels(surface.Context, surface.Bitmap, 2560, 1440);
            var hash = Convert.ToHexString(SHA256.HashData(pixels));
            string expected = look switch
            {
                OverlayVisorAppearance.Default => "DF76E7B0C60D9BBCA3185F4B5598689DCADA2B8CE034BAFFAF53ECE65AF2B7D3",
                OverlayVisorAppearance.Alternate => "62805BAC2D8999402DF1D7B4D46767C8398B3BF054D1C7657EA556433E49B60B",
                OverlayVisorAppearance.Alternate2 => "E1E2B97F8CE364DF556E3B581720F25B45F5D08FCC821D4D6BC3FEF2A57867D8",
                _ => "0D2433C0012CF55C61494D99D88B45AB5FF06E120BCACE1FFDBAE49A4CDABB8A",
            };
            RequireAppearance(hash == expected, $"pixel regression {look} {hash}");
        }
#else
        Console.WriteLine("SKIP Nightfall appearance unavailable");
#endif
    }

#if STARBRIDGE_COMMERCIAL_APPEARANCES
    private static void CheckMeterEnvelope()
    {
        var detector = new OverlayBeatDetector(OverlayBeatSource.FullSpectrum);
        var mono = new float[480];
        var stereo = new float[960];
        var old = new List<float>();
        var current = new List<float>();
        // One second of sustained backing before the first of 20 kicks. Sample only
        // completed hops at each 30 Hz frame, with no display/capture delay.
        for (int hop = 1; hop <= 550; hop++)
        {
            for (int j = 0; j < mono.Length; j++)
            {
                double t = ((hop - 1) * 480 + j) / 24000d;
                double age = t % 0.5;
                double kick = t < 1 ? 0 : 0.8 * Sin(2 * PI * 65 * age) * Exp(-age * 22);
                mono[j] = stereo[2 * j] = stereo[2 * j + 1] =
                    (float)(kick + 0.04 * Sin(2 * PI * 330 * t) + 0.03 * Sin(2 * PI * 880 * t));
            }
            detector.Process(mono, stereo);
            int frame = current.Count + 1;
            if (frame * 5 / 3 != hop) continue;
            var music = OverlayVisorMusicSource.Convert(detector.Current with { AudioSource = OverlayMusicAudioSource.Game }, hop);
            var raw = OverlayVisorDraw.NightfallMeter(music with { MeterBands = [] }, 0);
            old.Add(MathF.Min(1, 0.8f * raw + 0.2f * music.PulseEnvelope));
            current.Add(OverlayVisorDraw.NightfallMeter(music, 0));
        }
        static (double Mean, float P95) Changes(List<float> levels)
        {
            var delta = levels.Zip(levels.Skip(1), (a, b) => Abs(a - b)).Order().ToArray();
            return (delta.Average(), delta[(int)Ceiling(delta.Length * 0.95) - 1]);
        }
        var a = Changes(old);
        var b = Changes(current);
        RequireAppearance(current.Count == 330 && a.Mean > 0 && a.P95 > 0 &&
            b.Mean <= 0.6 * a.Mean && b.P95 <= 0.6 * a.P95,
            $"30 Hz meter mean/p95 {a} -> {b} over {current.Count} frames");
        for (int beat = 30; beat < 330; beat += 15)
        {
            var slice = current.GetRange(beat - 1, 15);
            RequireAppearance(slice.Max() > slice[0] && slice.Skip(1).Take(2).Max() >= 0.8 * slice.Max(),
                $"120 BPM meter frame {beat} reaches 80% within two frames");
        }
        Array.Clear(mono);
        Array.Clear(stereo);
        for (int i = 0; i < 25; i++) detector.Process(mono, stereo);
        var silent = OverlayVisorMusicSource.Convert(detector.Current with { HasMedia = true, IsPaused = false }, 551);
        RequireAppearance(detector.Current.MeterBands.All(v => v == 0) && OverlayVisorDraw.NightfallMeter(silent, 0) == 0,
            "meter silent within 500 ms");
        Array.Fill(mono, 0.5f);
        Array.Fill(stereo, 0.5f);
        detector.Process(mono, stereo);
        var prior = detector.Current;
        detector.ResetPulse();
        RequireAppearance(prior.MeterBands.Any(v => v > 0) && detector.Current.MeterBands.All(v => v == 0),
            "pause clears only the current meter snapshot");
    }


    private static void CheckSonarPulse(AppearanceSurface surface, OverlayVisorMusic playing)
    {
        var fixture = AppearanceFixture();
        var scene = fixture with
        {
            ShowTeam = true, ShowEvents = true, EventsPlaced = true, ShowChat = true, ChatPlaced = true,
            Events = AppearanceEvents[..3], ShowNotice = true, NoticeExpiresAt = null, RallyBottom = false,
            OpenAt = double.NegativeInfinity, CloseAt = double.PositiveInfinity,
            Style = fixture.Style with { Appearance = OverlayVisorAppearance.Alternate3 },
        };
        double Luma(double age)
        {
            var music = playing with { HasMedia = false, IsGameAudio = true, NightfallPulse = (age, 1, 4, true) };
            using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
            surface.DrawSettled(renderer, scene with { Music = music });
            var pixels = ReadVisorPixels(surface.Context, surface.Bitmap, 2560, 1440);
            // Premultiplied BGRA over black, in the preview's 29 x 27 sonar region.
            double sum = 0;
            for (int y = 473; y < 500; y++)
            for (int x = 2480; x < 2509; x++)
            {
                int i = (y * 2560 + x) * 4;
                sum += 0.2126 * pixels[i + 2] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i];
            }
            return sum / (29 * 27);
        }
        double contrast = Luma(-0.05) - Luma(0.60);
        RequireAppearance(contrast >= 40, $"sonar contrast {contrast:F2}/255");
        RequireAppearance(playing.PulseEnvelope == 1 &&
            Abs((playing with { NightfallPulse = (0.07, 1, 4, true) }).PulseEnvelope - 0.5) < 0.001 &&
            (playing with { IsPaused = true }).PulseEnvelope == 0, "peak, 120 ms half-life and pause");
    }
#endif

    private static void CheckSelectedBands()
    {
        foreach (var source in new[] { OverlayBeatSource.Kick, OverlayBeatSource.Snare, OverlayBeatSource.Cymbal })
        {
            var detector = new OverlayBeatDetector(source);
            var audio = new float[480];
            var stereo = new float[960];
            int hz = source switch { OverlayBeatSource.Kick => 70, OverlayBeatSource.Snare => 430, _ => 8000 };
            bool predicted = false;
            for (int hop = 0; hop < 220; hop++)
            {
                for (int i = 0; i < audio.Length; i++)
                {
                    double time = (hop % 25 * 480 + i) / 24000d;
                    stereo[i * 2] = stereo[i * 2 + 1] = audio[i] = (float)(Sin(2 * PI * hz * time) * Exp(-40 * time));
                }
                detector.Process(audio, stereo);
                var snapshot = detector.Current;
                if (!detector.PulseLocked && snapshot.BeatCount != snapshot.NightfallPulse.Count)
                    throw new InvalidOperationException($"{source} lost a passive onset");
                predicted |= snapshot.NightfallPulse is { Predicted: true, Age: < 0 };
            }
            RequireAppearance(predicted && detector.PulseLocked, $"{source} retains its band and predicts");
        }
    }

    private static void CheckBeatGaps()
    {
        var (audio, _) = BeatTrack('e');
        var stereo = new float[960];
        var detector = new OverlayBeatDetector(OverlayBeatSource.FullSpectrum);
        void Feed(int start, int end, bool silent = false, bool active = true)
        {
            for (int i = start; i < end; i++)
            {
                var packet = audio.AsSpan(i * 480, 480);
                if (silent) packet.Clear();
                for (int j = 0; j < stereo.Length; j++) stereo[j] = packet[j / 2];
                detector.Process(packet, stereo, active);
            }
        }
        Feed(0, 95);
        RequireAppearance(detector.PulseLocked && detector.Current.NightfallPulse.Count == 4, "four kicks lock");
        Feed(95, 100, silent: true);
        RequireAppearance(detector.Current.NightfallPulse is { Count: 5, Predicted: true } &&
            detector.Current.BeatCount == 4, "missing kick filled without changing raw count");
        Feed(100, 125, silent: true);
        Feed(125, 145);
        RequireAppearance(detector.PulseLocked && detector.Current.NightfallPulse.Count == 6, "one miss recovers");
        Feed(145, 185, silent: true);
        RequireAppearance(!detector.PulseLocked && detector.Current.NightfallPulse.Count == 8, "two misses unlock");
        Feed(185, 245, silent: true);
        RequireAppearance(detector.Current.NightfallPulse.Count == 0, "silence beyond StopSeconds clears phase");
        var silentGame = detector.Current with { AudioSource = OverlayMusicAudioSource.Game };
        RequireAppearance(!OverlayVisorMusicSource.Convert(silentGame, 1).Playing, "stale game beats cannot keep frames alive");
        Feed(250, 345);
        RequireAppearance(detector.PulseLocked, "relocked before track change");
        detector.ResetTempo();
        Feed(345, 375, silent: true);
        RequireAppearance(!detector.PulseLocked && detector.Current.NightfallPulse.Count == 0, "track change cancels prediction");
        Feed(375, 470);
        RequireAppearance(detector.PulseLocked, "relocked before pause");
        Feed(470, 501, active: false);
        RequireAppearance(!detector.PulseLocked && detector.Current.NightfallPulse.Count == 0, "pause cancels prediction");
    }

    private readonly record struct BeatSound(double Time, char Kind);

    // Same 24 kHz oscillators, seeded noise and envelope as the preview.
    private static (float[], List<BeatSound>) BeatTrack(char kind)
    {
        var hits = new List<BeatSound>();
        var audio = new float[24 * 24000];
        var rng = new Random(751);
        static double Tone(double hz, double t) => Sin(2 * PI * hz * t);
        if (kind == 'd')
            for (int i = 0; i < audio.Length; i++)
            {
                double t = i / 24000d;
                audio[i] = (float)(0.065 * Min(1, t * 3) * (Tone(131, t) + Tone(165, t) + Tone(196, t)));
            }

        void Add(double time, char instrument)
        {
            int start = (int)Round(time * 24000);
            if (start >= audio.Length) return;
            hits.Add(new(start / 24000d, instrument));
            double previous = 0;
            for (int i = start; i < Min(audio.Length, start + 7200); i++)
            {
                double u = (i - start) / 24000d, noise = rng.NextDouble() * 2 - 1;
                audio[i] += (float)(instrument switch
                {
                    'K' => 0.68 * Sin(2 * PI * 55 * u + 12 * (1 - Exp(-u * 55))) * Exp(-u * 16),
                    'S' => (0.31 * Tone(195, u) + 0.29 * noise) * Exp(-u * 21),
                    _ => 0.115 * (noise - previous) * Exp(-u * 85),
                });
                previous = noise;
            }
        }

        double time = 0;
        for (int i = 0; time < 23.92; i++)
        {
            int bpm = kind switch { 'b' => 90, 'c' => 174, 'e' when time >= 12 => 140, _ => 120 };
            double period = 60d / bpm;
            if (kind == 'c')
            {
                Add(time, i % 2 == 0 ? 'K' : 'S');
                Add(time, 'H');
                Add(time + period / 2, 'H');
            }
            else if (kind != 'd' || i >= 8) Add(time, 'K');
            if (kind == 'b')
            {
                Add(time + period / 2, 'S');
                for (int h = 0; h < 4; h++) Add(time + h * period / 4, 'H');
            }
            time += period;
        }
        return (audio, hits);
    }
}
