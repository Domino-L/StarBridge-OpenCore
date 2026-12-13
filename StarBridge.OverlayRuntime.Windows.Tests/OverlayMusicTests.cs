using System.Runtime.InteropServices;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using StarBridge.OverlayRuntime.Windows.Music;

internal static class OverlayMusicTests
{
    private static readonly TimeSpan WaitLimit = TimeSpan.FromSeconds(10);

    public static void Run()
    {
        KickPulseSpacing();
        SilenceDoesNotBeat();
        SineUsesLogarithmicBand();
        KickCooldown();
        RecentBeatsAreOldestFirst();
        PeaksHoldThenFallWithGravity();
        WaveformKeepsShapeAtLevelSize();
        MusicDoesNotAccessProcessHandles();
        SameNameProcessesUseTreeRoot();
        SessionCanceledDuringWasapiInitializationAsync().GetAwaiter().GetResult();
        SessionCanceledAtWasapiStartAsync(cancelBeforeStart: true).GetAwaiter().GetResult();
        SessionCanceledAtWasapiStartAsync(cancelBeforeStart: false).GetAwaiter().GetResult();
        ConcurrentLoopbackStartStopAsync().GetAwaiter().GetResult();
        CallbackAndExternalStopAsync().GetAwaiter().GetResult();
        RunServiceCasesAsync().GetAwaiter().GetResult();
    }

    private static void SameNameProcessesUseTreeRoot()
    {
        Require(OverlayAudioLoopback.SelectProcessTreeRoot([(30, 20), (20, 10), (10, 3)]) == 10,
            "A same-name child listed before its parent must not be selected.");
        Require(OverlayAudioLoopback.SelectProcessTreeRoot([(10, 3), (20, 10), (30, 10)]) == 10,
            "A root is eligible when its parent is outside the same-name set.");
        Require(OverlayAudioLoopback.SelectProcessTreeRoot([]) is null,
            "An empty same-name set has no root.");
    }

    private static void KickPulseSpacing()
    {
        var beats = DetectKicks(4.25, i => i * 0.5 + 0.2, 8);
        Require(beats.Count == 8, $"Expected eight kick beats, got {beats.Count}.");
        for (int i = 1; i < beats.Count; i++)
            Require(Math.Abs(beats[i] - beats[i - 1] - 0.5) <= 0.04, "Kick spacing must be about 0.5 s.");
    }

    private static void SilenceDoesNotBeat()
    {
        var detector = new OverlayBeatDetector();
        Feed(detector, 2, _ => 0);
        Require(detector.Current.BeatCount == 0 && detector.Current.RecentBeats.IsEmpty, "Silence produced a beat.");
        Require(detector.Current.Bands.All(level => level == 0), "Silence produced spectrum energy.");
    }

    private static void SineUsesLogarithmicBand()
    {
        var detector = new OverlayBeatDetector();
        Feed(detector, 1, time => (float)(0.5 * Math.Sin(2 * Math.PI * 1000 * time)));
        var bands = detector.Current.Bands;
        int expected = (int)(24 * Math.Log(1000.0 / 45) / Math.Log(11000.0 / 45));
        Require(bands[expected] == bands.Max() && bands[expected] > 0.9f, "The 1 kHz band must dominate.");
    }

    private static void WaveformKeepsShapeAtLevelSize()
    {
        // the trace is the newest 16 ms (every 4th sample at 24 kHz): a 1 kHz tone shows six points a cycle, sized to the level
        var detector = new OverlayBeatDetector();
        Feed(detector, 0.5, time => (float)(0.5 * Math.Sin(2 * Math.PI * 1000 * time)));
        var snap = detector.Current;
        var wave = snap.Waveform;
        Require(wave.Length == OverlayBeatDetector.WaveformPoints, "The waveform must have 96 points.");
        var want = Math.Min(1, snap.LeftLevel + snap.RightLevel) * 0.9f;
        Require(Math.Abs(wave.Max(Math.Abs) - want) < 0.02f, "The waveform must be scaled to the level.");
        var crossings = Enumerable.Range(1, wave.Length - 1).Count(i => wave[i - 1] < 0 != wave[i] < 0);
        Require(crossings is >= 30 and <= 34, $"A 1 kHz tone must cross zero about 32 times in 16 ms ({crossings}).");
        var quiet = new OverlayBeatDetector();
        Feed(quiet, 0.3, _ => 0);
        Require(quiet.Current.Waveform.All(v => v == 0), "Silence must give a flat trace.");
    }

    private static void PeaksHoldThenFallWithGravity()
    {
        // a loud 1 kHz tone pushes the band peak and the stereo peaks up; when it stops each one stays for the hold time,
        // then falls faster and faster (gravity) instead of sliding down at one speed
        var detector = new OverlayBeatDetector();
        int band = (int)(24 * Math.Log(1000.0 / 45) / Math.Log(11000.0 / 45));
        var trace = new List<(double Time, float Band, float BandPeak, float Left)>();
        Feed(detector, 2, time => time < 0.5 ? (float)(0.5 * Math.Sin(2 * Math.PI * 1000 * time)) : 0,
            (time, snap) => trace.Add((time, snap.Bands[band], snap.BandPeaks[band], snap.LeftPeak)));
        var top = trace.Last(p => p.Time <= 0.5);
        Require(top.BandPeak > 0.9f && top.Left > 0.4f, "The tone must push both peaks up.");
        foreach (var p in trace.Where(p => p.Time is > 0.52 and < 0.5 + OverlayBeatDetector.PeakHoldSeconds - 0.02))
            Require(p.BandPeak == top.BandPeak && p.Left == top.Left, $"Peaks must hold after the push ({p.Time:0.00} s).");
        Require(trace.All(p => p.BandPeak >= p.Band), "A peak must never sit under its band.");
        float Drop(double at, Func<(double Time, float Band, float BandPeak, float Left), float> value)
        {
            var i = trace.FindIndex(p => p.Time >= at);
            return value(trace[i]) - value(trace[i + 5]);
        }
        var early = 0.5 + OverlayBeatDetector.PeakHoldSeconds + 0.05;
        Require(Drop(early + 0.2, p => p.Left) > 1.5f * Drop(early, p => p.Left),
            "The stereo peak must fall faster as it goes (gravity).");
        Require(Drop(early + 0.2, p => p.BandPeak) > 1.5f * Drop(early, p => p.BandPeak),
            "The band peak must fall faster as it goes (gravity).");
        Require(trace[^1].Left == 0, "The stereo peak must land after the tone stops.");
    }

    private static void KickCooldown()
    {
        double[] pulses = [0.2, 0.3, 0.75];
        var beats = DetectKicks(1.1, i => pulses[i], pulses.Length);
        Require(beats.Count == 2 && beats[1] - beats[0] >= 0.2, "Kick cooldown must suppress the second pulse.");
    }

    private static void RecentBeatsAreOldestFirst()
    {
        var detector = new OverlayBeatDetector();
        Feed(detector, 4.25, time => Pulse(time - (Math.Floor((time - 0.2) / 0.5) * 0.5 + 0.2)));
        var recent = detector.Current.RecentBeats;
        Require(detector.Current.BeatCount > 6 && recent.Length == 6, "The history must retain only six beats.");
        for (int i = 1; i < recent.Length; i++)
            Require(recent[i - 1].AgeSeconds > recent[i].AgeSeconds, "History must put the oldest beat first.");
        Require(recent.All(beat => beat.AgeSeconds >= 0 && beat.Strength is > 0 and <= 1), "Invalid beat data.");
    }

    private static List<double> DetectKicks(double seconds, Func<int, double> start, int count)
    {
        var detector = new OverlayBeatDetector();
        var beats = new List<double>();
        Feed(detector, seconds, time =>
        {
            float sample = 0;
            for (int i = 0; i < count; i++)
                sample += Pulse(time - start(i));
            return sample;
        }, (time, snapshot) =>
        {
            if (snapshot.BeatCount > beats.Count)
                beats.Add(time);
        });
        return beats;
    }

    private static float Pulse(double elapsed)
    {
        const double length = 0.05;
        if (elapsed < 0 || elapsed >= length)
            return 0;
        return (float)(0.75 * Math.Sin(2 * Math.PI * 82 * elapsed) *
            (0.5 - 0.5 * Math.Cos(2 * Math.PI * elapsed / length)));
    }

    private static void Feed(OverlayBeatDetector detector, double seconds, Func<double, float> sample,
        Action<double, OverlayMusicSnapshot>? frame = null)
    {
        const int rate = OverlayBeatDetector.SampleRate;
        var mono = new float[480];
        var stereo = new float[960];
        for (int offset = 0; offset + mono.Length <= seconds * rate; offset += mono.Length)
        {
            for (int i = 0; i < mono.Length; i++)
            {
                mono[i] = sample((offset + i) / (double)rate);
                stereo[2 * i] = stereo[2 * i + 1] = mono[i];
            }
            detector.Process(mono, stereo);
            frame?.Invoke((offset + mono.Length) / (double)rate, detector.Current);
        }
    }

    private static async Task RunServiceCasesAsync()
    {
        var empty = new FakeMedia(null);
        var idleAudio = new FakeAudio();
        await using (var service = new OverlayMusicService(empty, idleAudio))
        {
            int events = 0;
            service.Changed += (_, _) => Interlocked.Increment(ref events);
            await service.StartAsync();
            await service.StartAsync();
            await empty.SecondRead.Task.WaitAsync(WaitLimit);
            Require(!service.Current.HasMedia && service.Current.IsPaused, "An empty session must show no media.");
            await service.StopAsync();
            await service.StopAsync();
            Require(events == 0 && idleAudio.Requests.IsEmpty, "An unchanged snapshot must be quiet and skip capture.");
        }

        // The position is extrapolated from this timestamp. A one-minute track pinned at its end once the
        // suite ran past 60 s, after which snapshots stopped changing and Changed went quiet (12-03).
        var playing = new OverlayMediaState("music.exe", "Track", "Artist", null, TimeSpan.Zero,
            TimeSpan.FromHours(6), DateTimeOffset.UtcNow, true);
        var fallbackAudio = new FakeAudio();
        await using var playingService = new OverlayMusicService(new FakeMedia(playing), fallbackAudio, fallbackSource: new FakeAudio(requests: fallbackAudio.Requests));
        var published = new ConcurrentQueue<long>();
        var enoughFrames = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        playingService.Changed += (_, snapshot) =>
        {
            if (snapshot.HasMedia && snapshot.IsFallback)
                published.Enqueue(Stopwatch.GetTimestamp());
            if (published.Count >= 10)
                enoughFrames.TrySetResult();
        };
        await playingService.StartAsync();
        await enoughFrames.Task.WaitAsync(WaitLimit);
        Require(playingService.Current.IsFallback, "Fallback must be visible in the current snapshot.");
        await playingService.StopAsync();
        Require(fallbackAudio.Requests.Take(2).SequenceEqual(new[]
        {
            new OverlayAudioRequest(OverlayMusicAudioSource.MusicApps, "music.exe"),
            new OverlayAudioRequest(OverlayMusicAudioSource.AllSound),
        }), "The fallback must follow a failed process capture.");
        long[] timestamps = published.ToArray();
        for (int i = 1; i < timestamps.Length; i++)
            Require(Stopwatch.GetElapsedTime(timestamps[i - 1], timestamps[i]).TotalSeconds >= 1.0 / 30.0,
                "Changed exceeded 30 events per second.");

        await PauseStopsCaptureAsync(playing);
        await FailedGameCaptureDoesNotFallBackAsync(playing);
        await FallbackReturnsToProcessCaptureAsync(playing);
        await Task.WhenAll(
            UnavailableProcessDoesNotRetryAsync(playing with { SourceAppUserModelId = "Example.Package!App" }, packaged: true),
            UnavailableProcessDoesNotRetryAsync(playing, packaged: false),
            FailedRetryPreservesSystemCaptureAsync(playing),
            PausedPlaybackSkipsRetryAsync(playing),
            PendingCandidateDoesNotBlockPlaybackAsync(playing),
            FailedCandidatesBackOffAsync(playing));
        await EarlyCaptureErrorAsync(playing, OverlayMusicAudioSource.MusicApps);
        await EarlyCaptureErrorAsync(playing, OverlayMusicAudioSource.Game);
    }

    private static async Task PauseStopsCaptureAsync(OverlayMediaState playing)
    {
        var media = new FakeMedia(playing);
        var audio = new FakeAudio(request => request.Source == OverlayMusicAudioSource.MusicApps);
        await using var service = new OverlayMusicService(media, audio);
        var resumed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        service.Changed += (_, snapshot) =>
        {
            if (!snapshot.HasMedia)
                return;
            if (!snapshot.IsPaused && audio.IsRunning)
                resumed.TrySetResult();
            if (snapshot.IsPaused && !audio.IsRunning)
                paused.TrySetResult();
        };
        await service.StartAsync();
        await resumed.Task.WaitAsync(WaitLimit);
        media.State = playing with { IsPlaying = false, Title = string.Empty, Artist = string.Empty };
        await paused.Task.WaitAsync(WaitLimit);
        Require(service.Current.IsPaused && !audio.IsRunning, "Pausing must stop MusicApps capture.");
        Require(audio.Requests.Count == 1, "Pausing must not start another capture.");
    }

    private static async Task FailedGameCaptureDoesNotFallBackAsync(OverlayMediaState playing)
    {
        var audio = new FakeAudio();
        var media = new FakeMedia(playing);
        await using var service = new OverlayMusicService(media, audio, OverlayMusicAudioSource.Game);
        await service.StartAsync();
        await media.SecondRead.Task.WaitAsync(WaitLimit);
        await service.StopAsync();
        Require(!audio.Requests.IsEmpty && audio.Requests.All(r => r.Source == OverlayMusicAudioSource.Game),
            "Failed Game capture must only attempt Game loopback.");
    }

    private static async Task FallbackReturnsToProcessCaptureAsync(OverlayMediaState playing)
    {
        var attempts = new ConcurrentQueue<long>();
        var waitingForPacket = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var deliverPacket = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var audio = new FakeAudio
        {
            Capture = (started, packet, token) =>
            {
                attempts.Enqueue(Stopwatch.GetTimestamp());
                if (attempts.Count == 1)
                    return;
                started();
                waitingForPacket.SetResult();
                deliverPacket.Task.WaitAsync(token).GetAwaiter().GetResult();
                packet();
                token.WaitHandle.WaitOne();
            },
        };
        var system = new FakeAudio(requests: audio.Requests);
        await using var service = new OverlayMusicService(new FakeMedia(playing), audio, fallbackSource: system);
        var fellBack = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var recovered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        service.Changed += (_, snapshot) =>
        {
            if (snapshot.IsFallback)
                fellBack.TrySetResult();
            else if (fellBack.Task.IsCompleted && audio.IsRunning)
                recovered.TrySetResult();
        };
        await service.StartAsync();
        await fellBack.Task.WaitAsync(WaitLimit);
        await waitingForPacket.Task.WaitAsync(WaitLimit);
        Require(system.IsRunning && system.Stops == 0, "System loopback stopped before the first process packet.");
        deliverPacket.SetResult();
        await recovered.Task.WaitAsync(WaitLimit);
        Require(!system.IsRunning && system.Stops == 1, "System loopback must stop after a successful handover.");
        Require(!service.Current.IsFallback && audio.IsRunning, "Process recovery must clear fallback.");
        Require(audio.Requests.Select(r => r.Source).SequenceEqual(new[]
        {
            OverlayMusicAudioSource.MusicApps,
            OverlayMusicAudioSource.AllSound,
            OverlayMusicAudioSource.MusicApps,
        }), "Recovery must switch from system loopback to process loopback.");
        long[] timestamps = attempts.ToArray();
        Require(timestamps.Length == 2 &&
            Stopwatch.GetElapsedTime(timestamps[0], timestamps[1]) >= TimeSpan.FromSeconds(5),
            "Process loopback retries must be at least five seconds apart.");
    }

    private static async Task UnavailableProcessDoesNotRetryAsync(OverlayMediaState playing, bool packaged)
    {
        var media = new FakeMedia(playing);
        var primary = new FakeAudio(resolve: () => null);
        var system = new FakeAudio();
        await using var service = new OverlayMusicService(media, primary, fallbackSource: system);
        await service.StartAsync();
        await WaitUntilAsync(() => service.Current.IsFallback);
        await Task.Delay(TimeSpan.FromSeconds(5.3));

        Require(primary.Requests.IsEmpty && primary.ResolveCalls == (packaged ? 0 : 1),
            "An unavailable PID must suppress retries for the current session.");
        Require(system.IsRunning && system.Requests.Count == 1 && system.Stops == 0,
            "An unavailable PID disrupted system loopback.");

        if (!packaged)
        {
            media.State = playing with { SessionRevision = 1 };
            await WaitUntilAsync(() => primary.ResolveCalls == 2 && system.Requests.Count == 2);
        }
    }

    private static async Task FailedRetryPreservesSystemCaptureAsync(OverlayMediaState playing)
    {
        var system = new FakeAudio();
        var retryFailed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var primary = new FakeAudio(_ =>
        {
            if (system.IsRunning)
                retryFailed.TrySetResult();
            return false;
        });
        // 12-03 review: a manual retry clock keeps the retry after the baseline, so the comparison always
        // spans the retry and a reset-on-failure regression cannot hide behind a late baseline.
        var clock = new ManualRetryClock();
        await using var service = new OverlayMusicService(clock, new FakeMedia(playing), primary, fallbackSource: system);
        await service.StartAsync();
        await WaitUntilAsync(() => service.Current.IsFallback);
        system.FeedKick();
        // 12-03: take the baseline from a tick that began after the whole second of audio was analysed.
        // service.Current can be a mid-feed snapshot whose beat age and strength are still moving.
        var baseline = await NextTickAsync(service, skip: 1);
        Require(!baseline.RecentBeats.IsEmpty, "The kick did not register a beat.");
        var beats = baseline.RecentBeats;
        long count = baseline.BeatCount;
        Require(!retryFailed.Task.IsCompleted && primary.Requests.Count == 1, "The retry ran before the baseline.");
        clock.Advance(TimeSpan.FromSeconds(5));
        await retryFailed.Task.WaitAsync(WaitLimit);

        // Sampled fires on every publish tick; Changed only when something differs, which nothing here forces.
        var after = await NextTickAsync(service, skip: 1);
        Require(primary.Requests.Count == 2 && system.IsRunning && system.Requests.Count == 1 && system.Stops == 0,
            "A failed process retry interrupted the original system capture.");
        Require(after.IsFallback && after.BeatCount == count && after.RecentBeats.SequenceEqual(beats),
            "A failed process retry reset the detector's beat state.");
    }

    // A snapshot built entirely after this call: the first tick may have read the detector earlier, so skip it.
    private static async Task<OverlayMusicSnapshot> NextTickAsync(OverlayMusicService service, int skip)
    {
        var next = new TaskCompletionSource<OverlayMusicSnapshot>(TaskCreationOptions.RunContinuationsAsynchronously);
        int seen = 0;
        EventHandler<OverlayMusicSnapshot> handler = (_, snapshot) =>
        {
            if (Interlocked.Increment(ref seen) > skip)
                next.TrySetResult(snapshot);
        };
        service.Sampled += handler;
        try { return await next.Task.WaitAsync(WaitLimit); }
        finally { service.Sampled -= handler; }
    }

    private static async Task PausedPlaybackSkipsRetryAsync(OverlayMediaState playing)
    {
        var primary = new FakeAudio();
        var system = new FakeAudio();
        var media = new FakeMedia(playing);
        await using var service = new OverlayMusicService(media, primary, fallbackSource: system);
        await service.StartAsync();
        await WaitUntilAsync(() => service.Current.IsFallback);

        // Report pause as the retry becomes due, including on the on-demand playback check.
        long armedAt = Stopwatch.GetTimestamp();
        media.ReadState = () => Stopwatch.GetElapsedTime(armedAt) >= TimeSpan.FromSeconds(4.85)
            ? playing with { IsPlaying = false }
            : playing;
        await WaitUntilAsync(() => service.Current.IsPaused);
        Require(primary.Requests.Count == 1 && system.Requests.Count == 1 && !system.IsRunning,
            "Retry started another capture after the media paused.");
    }

    private static async Task PendingCandidateDoesNotBlockPlaybackAsync(OverlayMediaState playing)
    {
        var clock = new ManualRetryClock();
        var media = new FakeMedia(playing);
        var waiting = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
        var candidateStopped = new TaskCompletionSource<long>(TaskCreationOptions.RunContinuationsAsynchronously);
        int starts = 0;
        var primary = new FakeAudio
        {
            Capture = (started, _, token) =>
            {
                if (Interlocked.Increment(ref starts) == 1)
                    return;
                started();
                waiting.SetResult(Stopwatch.GetTimestamp());
                token.WaitHandle.WaitOne();
                candidateStopped.SetResult(Stopwatch.GetTimestamp());
            },
        };
        var system = new FakeAudio();
        await using var service = new OverlayMusicService(clock, media, primary, fallbackSource: system);
        await service.StartAsync();
        await WaitUntilAsync(() => service.Current.IsFallback);
        clock.Advance(TimeSpan.FromSeconds(5));
        long beganWaiting = await waiting.Task.WaitAsync(WaitLimit);

        for (int index = 1; index <= 3; index++)
        {
            float level = index * 0.2f;
            var published = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            EventHandler<OverlayMusicSnapshot> handler = (_, snapshot) =>
            {
                if (snapshot.IsFallback && Math.Abs(snapshot.LeftLevel - level) < 0.01f)
                    published.TrySetResult();
            };
            service.Changed += handler;
            system.FeedLevel(level);
            await published.Task.WaitAsync(TimeSpan.FromSeconds(1) - Stopwatch.GetElapsedTime(beganWaiting));
            service.Changed -= handler;
        }

        Require(!candidateStopped.Task.IsCompleted && primary.IsRunning && system.IsRunning,
            "All three system levels must publish while the candidate still awaits a packet.");
        media.State = playing with { IsPlaying = false };
        long stoppedAt = await candidateStopped.Task.WaitAsync(WaitLimit);
        await WaitUntilAsync(() => service.Current.IsPaused);
        Require(Stopwatch.GetElapsedTime(beganWaiting, stoppedAt) < TimeSpan.FromSeconds(2) &&
            !primary.IsRunning && !system.IsRunning,
            "A pause must stop both captures before the candidate first-packet timeout.");
    }

    private static async Task FailedCandidatesBackOffAsync(OverlayMediaState playing)
    {
        var clock = new ManualRetryClock();
        var media = new FakeMedia(playing);
        var primary = new FakeAudio();
        var system = new FakeAudio();
        int frames = 0;
        await using var service = new OverlayMusicService(clock, media, primary, fallbackSource: system);
        // Publish ticks, not changes: a silent fallback may publish no change at all.
        service.Sampled += (_, _) => Interlocked.Increment(ref frames);
        await service.StartAsync();
        await WaitUntilAsync(() => service.Current.IsFallback);

        int attempts = 1;
        foreach (int delay in new[] { 5, 15, 60 })
        {
            clock.Advance(TimeSpan.FromSeconds(delay - 1));
            await ObserveFramesAsync();
            Require(primary.Requests.Count == attempts, $"Retry ran before the {delay}-second delay.");
            clock.Advance(TimeSpan.FromSeconds(1));
            attempts++;
            await WaitUntilAsync(() => primary.Requests.Count == attempts);
            await ObserveFramesAsync();
        }

        clock.Advance(TimeSpan.FromMinutes(5));
        await ObserveFramesAsync();
        Require(primary.Requests.Count == 4 && system.Requests.Count == 1,
            "Three failed candidates must exhaust retries without interrupting system loopback.");

        media.State = playing with { IsPlaying = false };
        await WaitUntilAsync(() => service.Current.IsPaused);
        media.State = playing;
        await WaitUntilAsync(() => service.Current.IsFallback);
        await ObserveFramesAsync();
        Require(primary.Requests.Count == 4, "Resuming the same session must keep its retries exhausted.");

        media.State = playing with { SessionRevision = 1 };
        await WaitUntilAsync(() => primary.Requests.Count == 5);
        await ObserveFramesAsync();
        clock.Advance(TimeSpan.FromSeconds(5));
        await WaitUntilAsync(() => primary.Requests.Count == 6);

        media.State = playing with { SessionRevision = 1, SourceAppUserModelId = "other.exe" };
        await WaitUntilAsync(() => primary.Requests.Count == 7);
        Require(primary.Requests.Last().SourceAppUserModelId == "other.exe",
            "Changing only the AUMID must restart selection for the new app.");

        async Task ObserveFramesAsync()
        {
            int next = Volatile.Read(ref frames) + 3;
            await WaitUntilAsync(() => Volatile.Read(ref frames) >= next);
        }
    }

    private static async Task EarlyCaptureErrorAsync(OverlayMediaState playing, OverlayMusicAudioSource mode)
    {
        var fail = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var primary = new FakeAudio
        {
            Capture = (started, _, token) =>
            {
                started();
                fail.Task.WaitAsync(token).GetAwaiter().GetResult();
                throw new COMException("Synthetic GetNextPacketSize failure.");
            },
        };
        var system = new FakeAudio();
        var media = new FakeMedia(playing);
        await using var service = new OverlayMusicService(media, primary, mode, fallbackSource: system);
        await service.StartAsync();
        await WaitUntilAsync(() => primary.IsRunning && !service.Current.IsPaused);
        fail.SetResult();
        await WaitUntilAsync(() => primary.FailedDuringStartup && !primary.IsRunning);
        if (mode == OverlayMusicAudioSource.MusicApps)
        {
            await WaitUntilAsync(() => service.Current.IsFallback);
            Require(primary.Requests.Count == 1 && system.Requests.Count == 1 && system.IsRunning,
                "An early process capture error must start system fallback.");
        }
        else
        {
            await media.SecondRead.Task.WaitAsync(WaitLimit);
            Require(primary.Requests.Count == 1 && system.Requests.IsEmpty && !service.Current.IsFallback,
                "An early Game capture error must leave capture stopped.");
        }
    }

    private static async Task SessionCanceledDuringWasapiInitializationAsync()
    {
        using var session = new CancellationTokenSource();
        var client = new BlockingAudioClient();
        var audio = new OverlayAudioLoopback(() => client);
        Task<bool> startup = Task.Run(() => audio.TryStart(new(OverlayMusicAudioSource.AllSound),
            (_, _) => { }, processId: null, waitForFirstPacket: false, startCapture: null, sessionToken: session.Token));
        try
        {
            await client.Initializing.Task.WaitAsync(WaitLimit);
        }
        finally
        {
            session.Cancel();
            client.ContinueInitialization.TrySetResult();
        }

        Require(!await startup.WaitAsync(WaitLimit), "An invalidated session must report unsuccessful startup.");
        Require(client.InitializationCompleted, "The fake WASAPI client must finish setup before the start check.");
        Require(client.StartCalls == 0, "An invalidated session must not call WASAPI Start.");
        Require(!audio.IsRunning, "The invalidated WASAPI capture thread must exit.");
        Console.WriteLine("PASS session invalidated during WASAPI initialization skips Start and exits the capture thread");
    }

    private static async Task SessionCanceledAtWasapiStartAsync(bool cancelBeforeStart)
    {
        using var session = new CancellationTokenSource();
        var reached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var client = new BlockingAudioClient(cancelBeforeStart ? null : PauseCapture);
        client.ContinueInitialization.SetResult();
        var audio = new OverlayAudioLoopback(() => client, cancelBeforeStart ? PauseCapture : null);
        Task<bool> startup = Task.Run(() => audio.TryStart(new(OverlayMusicAudioSource.AllSound),
            (_, _) => { }, processId: null, waitForFirstPacket: false, startCapture: null, sessionToken: session.Token));
        try
        {
            await reached.Task.WaitAsync(WaitLimit);
            Require(client.IsRunning == !cancelBeforeStart, "Capture must pause on the intended side of Start.");
            await Task.Run(session.Cancel).WaitAsync(WaitLimit);
            Require(!client.IsRunning, "The WASAPI client must be stopped when cancellation returns.");
            Require(client.StopCalls == (cancelBeforeStart ? 0 : 1), "Cancellation must stop only a started client.");
        }
        finally
        {
            resume.TrySetResult();
            try { await startup.WaitAsync(WaitLimit); }
            finally { audio.Stop(); }
        }

        Require(client.StartCalls == (cancelBeforeStart ? 0 : 1), "WASAPI must not start after cancellation returns.");
        Require(client.StopCalls == (cancelBeforeStart ? 0 : 1) && !client.IsRunning,
            "Capture exit must leave the client stopped without calling Stop twice.");
        Console.WriteLine(cancelBeforeStart
            ? "PASS session invalidated between the WASAPI start check and Start skips Start"
            : "PASS session invalidation stops a running WASAPI client before the capture thread exits");

        void PauseCapture()
        {
            reached.TrySetResult();
            resume.Task.WaitAsync(WaitLimit).GetAwaiter().GetResult();
        }
    }

    private sealed class BlockingAudioClient(Action? readPackets = null)
        : OverlayAudioLoopback.IAudioClient, OverlayAudioLoopback.IAudioCaptureClient
    {
        public TaskCompletionSource Initializing { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource ContinueInitialization { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public bool InitializationCompleted { get; private set; }
        public int StartCalls { get; private set; }
        public int StopCalls { get; private set; }
        public bool IsRunning { get; private set; }

        public int Initialize(int shareMode, uint flags, long bufferDuration, long periodicity,
            ref OverlayAudioLoopback.WaveFormat format, IntPtr sessionId)
        {
            Initializing.SetResult();
            ContinueInitialization.Task.WaitAsync(WaitLimit).GetAwaiter().GetResult();
            return 0;
        }

        public int SetEventHandle(IntPtr eventHandle) => 0;

        public int GetService(ref Guid id, out object service)
        {
            service = this;
            InitializationCompleted = true;
            return 0;
        }

        public int Start()
        {
            StartCalls++;
            IsRunning = true;
            return 0;
        }

        public int Stop()
        {
            StopCalls++;
            IsRunning = false;
            return 0;
        }
        public int Reset() => throw new NotSupportedException();
        public int GetBufferSize(out uint frames) => throw new NotSupportedException();
        public int GetStreamLatency(out long latency) => throw new NotSupportedException();
        public int GetCurrentPadding(out uint frames) => throw new NotSupportedException();
        public int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closestMatch) => throw new NotSupportedException();
        public int GetMixFormat(out IntPtr format) => throw new NotSupportedException();
        public int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod) => throw new NotSupportedException();
        public int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong timestamp) =>
            throw new NotSupportedException();
        public int ReleaseBuffer(uint frames) => throw new NotSupportedException();
        public int GetNextPacketSize(out uint frames)
        {
            readPackets?.Invoke();
            frames = 0;
            return 0;
        }
    }

    private static async Task CallbackAndExternalStopAsync()
    {
        var audio = new OverlayAudioLoopback();
        var stoppedInCallback = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Require(audio.TryStartCapture((started, _, token) =>
        {
            started();
            token.WaitHandle.WaitOne();
            audio.Stop();
            stoppedInCallback.SetResult();
        }), "The synthetic capture thread did not start.");

        Task externalStop = Task.Run(audio.Stop);
        await Task.WhenAll(stoppedInCallback.Task, externalStop).WaitAsync(WaitLimit);
        Require(!audio.IsRunning, "Both the capture callback and external stop must return.");
    }

    private static async Task WaitUntilAsync(Func<bool> predicate)
    {
        long started = Stopwatch.GetTimestamp();
        while (!predicate())
        {
            Require(Stopwatch.GetElapsedTime(started) < WaitLimit, "Timed out waiting for music capture state.");
            await Task.Delay(15);
        }
    }

    private static async Task ConcurrentLoopbackStartStopAsync()
    {
        var audio = new OverlayAudioLoopback();
        var go = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Task[] calls = Enumerable.Range(0, 16).Select(index => Task.Run(async () =>
        {
            await go.Task;
            if (index % 2 == 0)
                Require(!audio.TryStartCapture((_, _, _) => { }), "The synthetic capture must fail startup.");
            else
                audio.Stop();
        })).ToArray();
        go.SetResult();
        await Task.WhenAll(calls).WaitAsync(WaitLimit);
        audio.Stop();
        Require(!audio.IsRunning, "Loopback must stay stopped after concurrent calls finish.");
    }

    private static void MusicDoesNotAccessProcessHandles()
    {
        DirectoryInfo? root = new(AppContext.BaseDirectory);
        while (root is not null &&
            !Directory.Exists(Path.Combine(root.FullName, "StarBridge.OverlayRuntime.Windows", "Music")))
            root = root.Parent;
        string music = Path.Combine(root?.FullName ??
            throw new InvalidOperationException("Cannot find the repository containing the Music sources."),
            "StarBridge.OverlayRuntime.Windows", "Music");
        string[] sources = Directory.GetFiles(music, "*.cs", SearchOption.AllDirectories);
        Require(sources.Length > 0, "The Music process-handle guard needs source files.");
        const string properties = @"(?:MainModule|Modules|Handle|MainWindowHandle|StartTime|HasExited|WaitForExit(?:Async)?)";
        var forbidden = new Regex(
            @"\b(?:OpenProcess|QueryFullProcessImageName(?:W|A)?|GetApplicationUserModelId|GetPackageFullName|" +
            @"OpenProcessToken|DuplicateHandle|ReadProcessMemory|WriteProcessMemory)\b|" +
            @"\.\s*@?" + properties + @"\b|\b" + properties + @"\s*:|" +
            @"\bSystem\s*\.\s*Diagnostics\s*\.\s*@?Process\b|\bnew\s+@?Process\b|\bProcess\b(?!\s*\()",
            RegexOptions.CultureInvariant);

        string[] forbiddenExamples =
        [
            "candidate is { Handle: var handle, MainModule : var module }",
            "System.Diagnostics.Process? candidate = null;",
            "using Candidate = System.Diagnostics.Process;",
            "new Process()",
            "Process.GetProcesses()",
        ];
        Require(forbidden.Matches(forbiddenExamples[0]).Select(match => match.Value.Trim()).SequenceEqual(
            new[] { "Handle:", "MainModule :" }), "The process guard must detect both property patterns.");
        Require(forbiddenExamples.Skip(1).All(example => forbidden.IsMatch(example)),
            "The process guard must reject type references and uses.");

        foreach (string source in sources)
        {
            string code = File.ReadAllText(source);
            if (Path.GetFileName(source) == "OverlayMediaSession.cs")
            {
                // This StartTime is a WinRT media timeline position.
                code = code.Replace("var timelineStart = timeline is { StartTime: var start } ? start : TimeSpan.Zero;",
                    string.Empty, StringComparison.Ordinal);
            }
            Match match = forbidden.Match(code);
            Require(!match.Success, $"{Path.GetFileName(source)} uses forbidden process API {match.Value}.");
        }
    }

    private static void Require(bool condition, string message)
    {
        if (!condition)
            throw new InvalidOperationException(message);
    }

    private sealed class FakeMedia(OverlayMediaState? value) : IOverlayMediaSource
    {
        private int reads;
        private OverlayMediaState? state = value;
        public TaskCompletionSource SecondRead { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Func<OverlayMediaState?>? ReadState { get; set; }
        public OverlayMediaState? State
        {
            get => Volatile.Read(ref state);
            set => Volatile.Write(ref state, value);
        }

        public ValueTask<OverlayMediaState?> ReadAsync(CancellationToken cancellationToken)
        {
            if (++reads == 2)
                SecondRead.TrySetResult();
            return ValueTask.FromResult(ReadState?.Invoke() ?? State);
        }
    }

    private sealed class ManualRetryClock : TimeProvider
    {
        private long timestamp;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => Interlocked.Read(ref timestamp);
        public void Advance(TimeSpan elapsed) => Interlocked.Add(ref timestamp, elapsed.Ticks);
    }

    private sealed class FakeAudio(Func<OverlayAudioRequest, bool>? start = null,
        ConcurrentQueue<OverlayAudioRequest>? requests = null, Func<int?>? resolve = null) : IOverlayAudioSource
    {
        private readonly OverlayAudioLoopback loopback = new();
        private volatile bool isRunning;
        private int resolveCalls;
        private int stops;
        private OverlayAudioSamples? receiver;
        public ConcurrentQueue<OverlayAudioRequest> Requests { get; } = requests ?? new();
        public Action<Action, Action, CancellationToken>? Capture { get; init; }
        public bool IsRunning => Capture is null ? isRunning : loopback.IsRunning;
        public bool FailedDuringStartup => loopback.FailedDuringStartup;
        public int ResolveCalls => Volatile.Read(ref resolveCalls);
        public int Stops => Volatile.Read(ref stops);

        public int? ResolveProcessId(OverlayAudioRequest request)
        {
            Interlocked.Increment(ref resolveCalls);
            return resolve is null ? 1234 : resolve();
        }

        public bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null,
            bool waitForFirstPacket = false)
        {
            Requests.Enqueue(request);
            if (Capture is { } capture)
                return loopback.TryStartCapture(capture, waitForFirstPacket);

            receiver = receive;
            isRunning = start?.Invoke(request) ?? request.Source == OverlayMusicAudioSource.AllSound;
            return isRunning;
        }

        public Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId)
        {
            if (Capture is not { } capture)
                return Task.FromResult(TryStart(request, receive, processId));

            Requests.Enqueue(request);
            return loopback.TryStartCaptureAsync(capture);
        }

        public void Stop()
        {
            if (IsRunning)
                Interlocked.Increment(ref stops);
            if (Capture is not null)
                loopback.Stop();
            isRunning = false;
        }

        public void FeedKick()
        {
            var mono = new float[480];
            var stereo = new float[960];
            for (int offset = 0; offset < OverlayBeatDetector.SampleRate; offset += mono.Length)
            {
                for (int i = 0; i < mono.Length; i++)
                {
                    mono[i] = Pulse((offset + i) / (double)OverlayBeatDetector.SampleRate - 0.2);
                    stereo[2 * i] = stereo[2 * i + 1] = mono[i];
                }
                receiver!(mono, stereo);
            }
        }

        public void FeedLevel(float level)
        {
            var mono = new float[4_800];
            var stereo = new float[mono.Length * 2];
            Array.Fill(mono, level);
            Array.Fill(stereo, level);
            receiver!(mono, stereo);
        }
    }
}
