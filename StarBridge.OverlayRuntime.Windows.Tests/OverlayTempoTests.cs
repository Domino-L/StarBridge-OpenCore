using System.Diagnostics;
using StarBridge.Desktop;
using StarBridge.OverlayRuntime.Windows.Music;

internal static class OverlayTempoTests
{
    private const int Rate = OverlayBeatDetector.SampleRate;
    private const int Hop = Rate / OverlayTempoEstimator.FrameRate;
    private const int Seconds = 16;

    public static async Task Run()
    {
        var cases = new (string Name, Func<Task> Test)[]
        {
            ("steady-90", () => CheckClip(DrumTrack(90), 90)),
            ("steady-120", () => CheckClip(DrumTrack(120), 120)),
            ("steady-128", () => CheckClip(DrumTrack(128), 128)),
            ("steady-174", () => CheckClip(DrumTrack(174), 174)),
            ("half-time-kick-140", () => CheckClip(DrumTrack(140, alternating: true), 140)),
            ("dense-hi-hat-70", () => CheckClip(DrumTrack(70, hats: true), 70, OverlayBeatSource.FullSpectrum)),
            ("dense-hi-hat-70-cymbal-source", () => CheckClip(DrumTrack(70, hats: true), 70, OverlayBeatSource.Cymbal)),
            ("hi-hat-only-140", () => CheckClip(HiHatTrack(140), 140, OverlayBeatSource.Cymbal)),
            ("variable-120", () => CheckClip(DrumTrack(120, wobble: true), 120, variable: true)),
            ("random-onsets", () => CheckClip(RandomHits(), null)),
            ("noise-pad", () => CheckClip(NoisePad(), null)),
            ("vocal-swells", () => CheckClip(VocalSwells(), null)),
            ("provisional-estimate", ProvisionalEstimate),
            ("silence-reset", SilenceReset),
            ("media-lifecycle", MediaLifecycle),
            ("game-audio", GameAudio),
        };
        int failed = 0;
        foreach (var (name, test) in cases)
        {
            Console.Write($"{name}: ");
            try
            {
                await test();
                Console.WriteLine("PASS");
            }
            catch (Exception error)
            {
                failed++;
                Console.WriteLine($"FAIL {error.Message}");
            }
        }
        Console.WriteLine($"Overlay tempo: {cases.Length - failed} passed, {failed} failed.");
        if (failed != 0)
            throw new InvalidOperationException("Overlay tempo regression failed.");
    }

    private static Task CheckClip(float[] audio, int? expected, OverlayBeatSource source = OverlayBeatSource.Kick,
        bool variable = false)
    {
        var detector = new OverlayBeatDetector(source);
        double? firstLock = null;
        int? firstTempo = null;
        int? lowest = null, highest = null;
        var frames = new List<int?>();
        bool excessiveStep = false, lostLock = false;
        Feed(detector.Process, audio, frame =>
        {
            var snapshot = detector.Current;
            // D560: unlocked estimates are published too; a lock always carries a value.
            Require(snapshot.TempoState != OverlayTempoState.Locked || snapshot.Tempo.HasValue, "Lock without a tempo.");
            int? tempo = snapshot.TempoState == OverlayTempoState.Locked ? snapshot.Tempo : null;
            if (tempo is int bpm)
            {
                firstLock ??= frame / (double)OverlayTempoEstimator.FrameRate;
                firstTempo ??= bpm;
                lowest = Math.Min(lowest ?? bpm, bpm);
                highest = Math.Max(highest ?? bpm, bpm);
                excessiveStep |= frames.Count >= OverlayTempoEstimator.FrameRate &&
                    frames[^OverlayTempoEstimator.FrameRate] is int earlier && Math.Abs(bpm - earlier) > 3;
                Require(detector.TempoEstimator.Confidence >= OverlayTempoEstimator.LockConfidence &&
                    detector.TempoEstimator.Confidence <= 1, "Locked confidence is out of range.");
            }
            else if (firstLock.HasValue)
                lostLock = true;
            frames.Add(tempo);
        });

        var final = detector.Current;
        Console.Write($"target={expected?.ToString() ?? "-"}, first={firstTempo?.ToString() ?? "-"}, " +
            $"final={final.Tempo?.ToString() ?? "-"}, range={lowest?.ToString() ?? "-"}..{highest?.ToString() ?? "-"}, " +
            $"state={final.TempoState}, lock={firstLock?.ToString("0.00") ?? "-"}s. ");
        if (expected is int target)
        {
            Require(firstLock is <= 8, "Expected lock within 8 seconds.");
            double slowBpm = target * (variable ? 0.98 : 1);
            double fastBpm = target * (variable ? 1.02 : 1);
            Require(lowest >= slowBpm - 2 && highest <= fastBpm + 2, "Locked BPM exceeds the ±2 tolerance.");
            Require(!lostLock && final.TempoState == OverlayTempoState.Locked, "Lost the stable tempo.");
            Require(!excessiveStep, "BPM changed by more than 3 in one second.");
            if (variable)
            {
                Require(firstTempo is int first && Math.Abs(first - slowBpm) <= 2 &&
                    final.Tempo is int last && Math.Abs(last - fastBpm) <= 2, "Tempo did not follow the slow and fast sections.");
                Require(lowest < highest, "The variable tempo did not exercise smoothing.");
            }
        }
        else
            Require(firstLock is null && final.TempoState != OverlayTempoState.Locked, "An unmetered signal locked.");
        return Task.CompletedTask;
    }

    // D560: before the lock the box shows the current estimate, half lit.
    private static Task ProvisionalEstimate()
    {
        var detector = new OverlayBeatDetector();
        Feed(detector.Process, DrumTrack(120, seconds: 1.5));
        Require(detector.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null }, "Estimated from too little audio.");
        Feed(detector.Process, DrumTrack(120, seconds: 2.5));
        Require(detector.Current is { TempoState: OverlayTempoState.Estimating, Tempo: >= 118 and <= 122 },
            $"No provisional estimate: {detector.Current.TempoState} {detector.Current.Tempo}.");
        return Task.CompletedTask;
    }

    private static Task SilenceReset()
    {
        var detector = new OverlayBeatDetector();
        Feed(detector.Process, DrumTrack(120, seconds: 8));
        Require(detector.Current.Tempo == 120, "Setup failed to lock.");
        Feed(detector.Process, new float[Rate * 2 + 4 * Hop]);
        Require(detector.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null }, "Silence did not reset.");
        Feed(detector.Process, DrumTrack(90, seconds: 3));
        Require(detector.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null or (>= 88 and <= 92) },
            "Reused pre-silence samples.");
        return Task.CompletedTask;
    }

    private static async Task MediaLifecycle()
    {
        var media = new TestMedia();
        var audio = new TestAudio();
        var clock = new TestClock();
        await using var service = new OverlayMusicService(clock, media, audio, OverlayMusicAudioSource.AllSound,
            fallbackSource: new TestAudio());
        await service.StartAsync();
        await WaitFor(() => audio.IsRunning && !service.Current.HasMedia);
        audio.Send(DrumTrack(120, seconds: 8));
        // 12-03 review: Send feeds synchronously, so a publish tick that began after it returned has seen
        // all 8 s (far past the lock threshold). Check that raw snapshot, not only Convert, which clears
        // the tempo without media anyway.
        var noMedia = await NextTick(service);
        Require(noMedia.BeatCount > 8, "The no-media audio was not analysed.");
        Require(noMedia is { TempoState: OverlayTempoState.Estimating, Tempo: null } &&
            OverlayVisorMusicSource.Convert(noMedia, 1) is { TempoState: OverlayTempoState.Estimating, Tempo: null },
            "No-media audio published tempo.");

        media.State = Media("Track A");
        await WaitFor(() => service.Current.Title == "Track A");
        audio.Send(DrumTrack(120, seconds: 8));
        await WaitFor(() => service.Current.Tempo == 120);

        media.State = Media("Track B");
        await WaitFor(() => service.Current.Title == "Track B");
        Require(service.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null }, "Title change retained old tempo.");
        audio.Send(DrumTrack(90, seconds: 8));
        await WaitFor(() => OverlayVisorMusicSource.Convert(service.Current, 2) is
            { TempoState: OverlayTempoState.Locked, Tempo: 90 });

        media.State = Media("Track B") with { IsPlaying = false };
        await WaitFor(() => service.Current.IsPaused);
        clock.Advance(2.1);
        media.State = Media("Track B");
        await WaitFor(() => !service.Current.IsPaused);
        long before = service.Current.BeatCount;
        audio.Send(DrumTrack(90, seconds: 3));
        await WaitFor(() => service.Current.BeatCount > before);
        Require(service.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null or (>= 88 and <= 92) },
            "Long pause retained old tempo.");
        audio.Send(DrumTrack(90, seconds: 8));
        await WaitFor(() => service.Current is { Tempo: 90, TempoState: OverlayTempoState.Locked });

        // 12-03 review: the same title by another artist is another song.
        media.State = Media("Track B") with { Artist = "Other" };
        await WaitFor(() => service.Current.Artist == "Other");
        Require(service.Current is { TempoState: OverlayTempoState.Estimating, Tempo: null },
            "A same-title song by another artist kept the old tempo.");
    }

    // A snapshot from a publish tick that began after this call (the first tick may have read earlier).
    private static async Task<OverlayMusicSnapshot> NextTick(OverlayMusicService service)
    {
        var next = new TaskCompletionSource<OverlayMusicSnapshot>(TaskCreationOptions.RunContinuationsAsynchronously);
        int seen = 0;
        EventHandler<OverlayMusicSnapshot> handler = (_, snapshot) =>
        {
            if (Interlocked.Increment(ref seen) > 1) next.TrySetResult(snapshot);
        };
        service.Sampled += handler;
        try { return await next.Task.WaitAsync(TimeSpan.FromSeconds(10)); }
        finally { service.Sampled -= handler; }
    }

    private static async Task GameAudio()
    {
        var audio = new TestAudio();
        var clock = new TestClock();
        await using var service = new OverlayMusicService(clock, new TestMedia(), audio, OverlayMusicAudioSource.Game,
            fallbackSource: new TestAudio());
        await service.StartAsync();
        await WaitFor(() => audio.IsRunning);
        audio.Send(DrumTrack(128, seconds: 8.25));
        await WaitFor(() => OverlayVisorMusicSource.Convert(service.Current, 1) is
            { IsGameAudio: true, HasMedia: false, Tempo: 128, TempoState: OverlayTempoState.Locked });
        clock.Advance(2.1);
        await WaitFor(() => service.Current is { Tempo: null, TempoState: OverlayTempoState.Estimating });
    }

    private static OverlayMediaState Media(string title) =>
        new("Synth.Tests", title, "", null, TimeSpan.Zero, TimeSpan.Zero, default, true);

    private static async Task WaitFor(Func<bool> condition)
    {
        long started = Stopwatch.GetTimestamp();
        while (!condition())
        {
            Require(Stopwatch.GetElapsedTime(started).TotalSeconds < 6, "Timed out waiting for the music snapshot.");
            await Task.Delay(15);
        }
    }

    private static void Feed(OverlayAudioSamples receive, float[] audio, Action<int>? observed = null)
    {
        var stereo = new float[Hop * 2];
        for (int offset = 0; offset + Hop <= audio.Length; offset += Hop)
        {
            for (int sample = 0; sample < Hop; sample++)
                stereo[2 * sample] = stereo[2 * sample + 1] = audio[offset + sample];
            receive(audio.AsSpan(offset, Hop), stereo);
            observed?.Invoke(offset / Hop + 1);
        }
    }

    private static float[] DrumTrack(int bpm, bool alternating = false, bool hats = false, bool wobble = false,
        double seconds = Seconds)
    {
        var audio = new float[(int)(Rate * seconds)];
        double start = 0.13;
        for (int beat = 0; start < seconds; beat++)
        {
            double change = wobble ? 0.02 * Math.Clamp((start - seconds / 2) / 2, -1, 1) : 0;
            double period = 60.0 / (bpm * (1 + change));
            if (!alternating || beat % 2 == 0)
                AddHit(audio, start, 0.055, 0.72, 59, 81);
            if (beat % 2 == 1)
                AddHit(audio, start, 0.045, 0.54, 431, 622, 1033, 3097, 3823);
            if (hats)
            {
                AddHiHat(audio, start);
                AddHiHat(audio, start + period / 2);
            }
            start += period;
        }
        return audio;
    }

    private static float[] HiHatTrack(int bpm)
    {
        var audio = new float[Rate * Seconds];
        for (double time = 0.13; time < Seconds; time += 60.0 / bpm)
            AddHiHat(audio, time);
        return audio;
    }

    private static void AddHiHat(float[] audio, double onset) =>
        AddHit(audio, onset, 0.026, 0.34, 6079, 7319, 9329);

    private static float[] RandomHits()
    {
        var audio = new float[Rate * Seconds];
        var random = new Random(741);
        for (double time = 0.13; time < Seconds; time += 0.16 + 0.78 * random.NextDouble())
        {
            AddHit(audio, time, 0.06, 0.3 + 0.4 * random.NextDouble(), 63, 89);
            AddHit(audio, time + 0.08 * random.NextDouble(), 0.04, 0.32, 431, 622, 1033, 3097);
        }
        return audio;
    }

    private static float[] NoisePad()
    {
        var audio = new float[Rate * Seconds];
        var random = new Random(912);
        double low = 0;
        for (int index = 0; index < audio.Length; index++)
        {
            double white = 2 * random.NextDouble() - 1;
            low += 0.02 * (white - low);
            audio[index] = (float)(0.3 * low + 0.03 * white);
        }
        return audio;
    }

    private static float[] VocalSwells()
    {
        var audio = new float[Rate * Seconds];
        double phase = 0;
        for (int index = 0; index < audio.Length; index++)
        {
            double time = index / (double)Rate;
            phase += Math.Tau * (125 + 7 * Math.Sin(Math.Tau * 4.7 * time)) / Rate;
            double swell = 0.17 + 0.11 * Math.Sin(Math.Tau * 0.93 * time) + 0.055 * Math.Sin(Math.Tau * 0.39 * time);
            audio[index] = (float)(swell * (Math.Sin(phase) + 0.33 * Math.Sin(3 * phase) + 0.2 * Math.Sin(7 * phase)));
        }
        return audio;
    }

    private static void AddHit(float[] audio, double onset, double duration, double gain, params int[] partials)
    {
        int start = (int)(onset * Rate);
        for (int index = start; index < audio.Length && index < start + duration * Rate; index++)
        {
            double age = (index - start) / (double)Rate;
            double attackDecay = Math.Min(1, age / 0.005) * Math.Pow(1 - age / duration, 2);
            double wave = 0;
            foreach (int frequency in partials)
                wave += Math.Sin(Math.Tau * frequency * age);
            audio[index] += (float)(gain * attackDecay * wave / partials.Length);
        }
    }

    private static void Require(bool condition, string message)
    {
        if (!condition)
            throw new InvalidOperationException(message);
    }

    private sealed class TestMedia : IOverlayMediaSource
    {
        public volatile OverlayMediaState? State;
        public ValueTask<OverlayMediaState?> ReadAsync(CancellationToken cancellationToken) => ValueTask.FromResult(State);
    }

    private sealed class TestClock : TimeProvider
    {
        private long ticks;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => Interlocked.Read(ref ticks);
        public void Advance(double seconds) => Interlocked.Add(ref ticks, TimeSpan.FromSeconds(seconds).Ticks);
    }

    private sealed class TestAudio : IOverlayAudioSource
    {
        private volatile OverlayAudioSamples? callback;
        public bool IsRunning => callback is not null;
        public bool FailedDuringStartup => false;
        public int? ResolveProcessId(OverlayAudioRequest request) => null;
        public bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null,
            bool waitForFirstPacket = false)
        {
            callback = receive;
            return true;
        }
        public Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId) =>
            Task.FromResult(false);
        public void Stop() => callback = null;
        public void Send(float[] audio) => Feed(callback ?? throw new InvalidOperationException("Capture is idle."), audio);
    }
}
