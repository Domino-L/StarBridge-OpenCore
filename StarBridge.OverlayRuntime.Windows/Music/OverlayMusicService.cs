using System;
using System.Collections.Immutable;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using StarBridge.Core.Overlay;

namespace StarBridge.OverlayRuntime.Windows.Music;

public sealed class OverlayMusicService : IAsyncDisposable
{
    private static readonly TimeSpan PublishInterval = TimeSpan.FromMilliseconds(34);
    private static readonly TimeSpan SourceInterval = TimeSpan.FromSeconds(1);
    private static readonly TimeSpan[] ProcessRetryIntervals =
        [TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(15), TimeSpan.FromSeconds(60)];
    private readonly IOverlayMediaSource mediaSource;
    private readonly IOverlayAudioSource audioSource;
    private readonly IOverlayAudioSource fallbackSource;
    private readonly OverlayMusicAudioSource selectedSource;
    private readonly OverlayBeatSource beatSource;
    private readonly OverlayBeatSensitivity sensitivity;
    private readonly TimeProvider retryClock;
    private readonly SemaphoreSlim lifecycle = new(1);
    private readonly object analysisGate = new();
    private OverlayMusicSnapshot current;
    private OverlayBeatDetector detector;
    private bool tempoActive;
    private long? lastTempoPacket;
    private long completedBeats;
    private long lastChangedAt;
    private CancellationTokenSource? cancellation;
    private Task? worker;

    public OverlayMusicService(
        IOverlayMediaSource? mediaSource = null,
        IOverlayAudioSource? audioSource = null,
        OverlayMusicAudioSource source = OverlayMusicAudioSource.MusicApps,
        OverlayBeatSource beatSource = OverlayBeatSource.Kick,
        OverlayBeatSensitivity sensitivity = OverlayBeatSensitivity.Medium,
        IOverlayAudioSource? fallbackSource = null)
        : this(TimeProvider.System, mediaSource, audioSource, source, beatSource, sensitivity, fallbackSource)
    {
    }

    internal OverlayMusicService(
        TimeProvider retryClock,
        IOverlayMediaSource? mediaSource = null,
        IOverlayAudioSource? audioSource = null,
        OverlayMusicAudioSource source = OverlayMusicAudioSource.MusicApps,
        OverlayBeatSource beatSource = OverlayBeatSource.Kick,
        OverlayBeatSensitivity sensitivity = OverlayBeatSensitivity.Medium,
        IOverlayAudioSource? fallbackSource = null)
    {
        this.retryClock = retryClock;
        this.mediaSource = mediaSource ?? new OverlayMediaSession();
        this.audioSource = audioSource ?? new OverlayAudioLoopback();
        this.fallbackSource = fallbackSource ?? new OverlayAudioLoopback();
        selectedSource = source;
        this.beatSource = beatSource;
        this.sensitivity = sensitivity;
        detector = new OverlayBeatDetector(beatSource, sensitivity);
        current = new OverlayMusicSnapshot { AudioSource = source };
    }

    public OverlayMusicSnapshot Current => Volatile.Read(ref current);

    // Raised on the service worker. UI consumers should marshal to their own dispatcher.
    public event EventHandler<OverlayMusicSnapshot>? Changed;
    internal event EventHandler<OverlayMusicSnapshot>? Sampled;

    public Task StartAsync() => StartAsync(CancellationToken.None);

    internal async Task StartAsync(CancellationToken sessionToken, object? captureStartGate = null)
    {
        await lifecycle.WaitAsync().ConfigureAwait(false);
        try
        {
            if (worker is not null || sessionToken.IsCancellationRequested)
                return;
            cancellation = sessionToken.CanBeCanceled
                ? CancellationTokenSource.CreateLinkedTokenSource(sessionToken)
                : new CancellationTokenSource();
            var token = cancellation.Token;
            worker = Task.Run(() => sessionToken.IsCancellationRequested
                ? Task.CompletedTask : RunAsync(token, sessionToken, captureStartGate));
        }
        finally { lifecycle.Release(); }
    }

    public async Task StopAsync()
    {
        await lifecycle.WaitAsync().ConfigureAwait(false);
        try
        {
            if (worker is null)
                return;
            cancellation!.Cancel();
            try { await worker.ConfigureAwait(false); }
            finally
            {
                worker = null;
                cancellation.Dispose();
                cancellation = null;
                Volatile.Write(ref current, new OverlayMusicSnapshot { AudioSource = selectedSource });
            }
        }
        finally { lifecycle.Release(); }
    }

    public async ValueTask DisposeAsync() => await StopAsync().ConfigureAwait(false);

    private async Task RunAsync(CancellationToken token, CancellationToken sessionToken, object? captureStartGate)
    {
        OverlayMediaState? media = null;
        Task<OverlayMediaState?>? mediaRead = null;
        OverlayAudioRequest? activeRequest = null;
        ProcessCandidate? candidate = null;
        bool fallback = false;
        bool processUnavailable = false;
        // The track a tempo belongs to. Title alone missed same-title songs by other artists (12-03 review).
        (string? App, string? Title, string? Artist) tempoTrack = default;
        long? pausedAt = null;
        int failedCandidates = 0;
        (string? AppId, long Revision) mediaIdentity = default;
        var published = Current;
        long lastMediaRead = 0, lastAudioAttempt = 0, lastProcessAttempt = 0;
        Func<Action, bool>? startCapture = captureStartGate is null ? null : StartCaptureIfActive;
        try
        {
            while (!token.IsCancellationRequested)
            {
                ThrowIfCanceled();
                long now = Stopwatch.GetTimestamp();
                bool mediaUpdated = false;
                if (mediaRead?.IsCompleted == true)
                {
                    media = await mediaRead.ConfigureAwait(false);
                    mediaRead = null;
                    mediaUpdated = true;
                }
                // Recheck playback before starting or promoting a candidate. A pending media read
                // never holds up system capture or publication.
                bool needsPlaybackCheck = candidate?.Ready.IsCompleted == true || CanRetry();
                if (!mediaUpdated && mediaRead is null && (needsPlaybackCheck || Due(lastMediaRead, now, SourceInterval)))
                {
                    lastMediaRead = now;
                    mediaRead = mediaSource.ReadAsync(token).AsTask();
                    if (mediaRead.IsCompleted)
                    {
                        media = await mediaRead.ConfigureAwait(false);
                        mediaRead = null;
                        mediaUpdated = true;
                    }
                }

                if (selectedSource != OverlayMusicAudioSource.Game && mediaUpdated)
                {
                    long timestamp = retryClock.GetTimestamp();
                    lock (analysisGate)
                    {
                        var track = (media?.SourceAppUserModelId, media?.Title, media?.Artist);
                        if (tempoTrack != track || (pausedAt is { } paused &&
                            retryClock.GetElapsedTime(paused, timestamp).TotalSeconds > OverlayTempoEstimator.StopSeconds))
                        {
                            detector.ResetTempo();
                            lastTempoPacket = null;
                        }
                        if (tempoActive && media?.IsPlaying != true) detector.ResetPulse();
                        tempoTrack = track;
                        tempoActive = media?.IsPlaying == true;
                        pausedAt = tempoActive ? null : pausedAt ?? timestamp;
                    }
                }

                var identity = IdentityOf(media);
                bool sessionChanged = selectedSource == OverlayMusicAudioSource.MusicApps && identity != mediaIdentity;
                if (sessionChanged)
                {
                    mediaIdentity = identity;
                    processUnavailable = false;
                    fallback = false;
                    failedCandidates = 0;
                }

                OverlayAudioRequest? request = RequestFor(media);
                if (request != activeRequest || sessionChanged)
                {
                    fallbackSource.Stop();
                    audioSource.Stop();
                    candidate = null;
                    ResetAnalysis(preserveTempo: !sessionChanged);
                    activeRequest = request;
                    lastAudioAttempt = 0;
                }

                if (request is { } next && !token.IsCancellationRequested)
                {
                    bool primaryStopped = !audioSource.IsRunning;
                    bool earlyFailure = primaryStopped && lastAudioAttempt != 0 && audioSource.FailedDuringStartup;
                    if (!fallback && primaryStopped && (earlyFailure || Due(lastAudioAttempt, now, SourceInterval)))
                    {
                        if (next.Source == OverlayMusicAudioSource.MusicApps)
                        {
                            // An error after the start signal still counts as a failed process start.
                            int? pid = processUnavailable || earlyFailure
                                ? null : ResolveMusicProcess(next);
                            ThrowIfCanceled();
                            fallback = pid is null || !TryStart(audioSource, next, pid);
                            lastProcessAttempt = retryClock.GetTimestamp();
                            lastAudioAttempt = fallback ? 0 : Stopwatch.GetTimestamp();
                        }
                        else if (next.Source != OverlayMusicAudioSource.Game || !earlyFailure)
                        {
                            TryStart(audioSource, next);
                            lastAudioAttempt = Stopwatch.GetTimestamp();
                        }
                    }

                    if (candidate?.Ready.IsCompleted == true)
                    {
                        bool ready = await candidate.Ready.ConfigureAwait(false);
                        ThrowIfCanceled();
                        if (!ready || !audioSource.IsRunning || audioSource.FailedDuringStartup)
                        {
                            candidate = null;
                            failedCandidates++;
                            lastProcessAttempt = retryClock.GetTimestamp();
                        }
                        else if (mediaUpdated)
                        {
                            fallbackSource.Stop();
                            lock (analysisGate) detector.ResetPulse();
                            candidate.Promoted = true;
                            candidate = null;
                            fallback = false;
                            failedCandidates = 0;
                            lastAudioAttempt = Stopwatch.GetTimestamp();
                        }
                    }

                    if (mediaUpdated && CanRetry())
                    {
                        var candidatePid = ResolveMusicProcess(next);
                        ThrowIfCanceled();
                        if (candidatePid is int pid)
                        {
                            candidate = new ProcessCandidate(audioSource, next, pid, ReceiveAudio, startCapture, sessionToken);
                            ThrowIfCanceled();
                        }
                    }

                    if (fallback && !fallbackSource.IsRunning && Due(lastAudioAttempt, now, SourceInterval))
                    {
                        TryStart(fallbackSource, new OverlayAudioRequest(OverlayMusicAudioSource.AllSound));
                        lastAudioAttempt = Stopwatch.GetTimestamp();
                    }
                }

                now = Stopwatch.GetTimestamp();
                if (Due(lastChangedAt, now, PublishInterval))
                {
                    bool capturing = activeRequest.HasValue && (fallback ? fallbackSource : audioSource).IsRunning;
                    OverlayMusicSnapshot audio;
                    lock (analysisGate)
                    {
                        if (lastTempoPacket is { } packet &&
                            retryClock.GetElapsedTime(packet).TotalSeconds > OverlayTempoEstimator.StopSeconds)
                        {
                            detector.ResetTempo();
                            lastTempoPacket = null;
                        }
                        if (capturing)
                        {
                            audio = detector.Current with { BeatCount = completedBeats + detector.Current.BeatCount };
                        }
                        else
                        {
                            audio = new OverlayMusicSnapshot { BeatCount = completedBeats + detector.Current.BeatCount };
                        }
                    }
                    var snapshot = Combine(audio, media, fallback && capturing);
                    ThrowIfCanceled();
                    Volatile.Write(ref current, snapshot);
                    if (!IsCanceled()) RaiseSnapshot(Sampled, snapshot);
                    if (HasChanged(published, snapshot) && !IsCanceled())
                    {
                        published = snapshot;
                        lastChangedAt = Stopwatch.GetTimestamp();
                        RaiseSnapshot(Changed, snapshot);
                    }
                }
                await Task.Delay(PublishInterval, token).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (IsCanceled()) { }
        finally
        {
            fallbackSource.Stop();
            audioSource.Stop();
            ResetAnalysis(preserveBeatCount: false);
            if (mediaRead is not null)
            {
                try { await mediaRead.ConfigureAwait(false); }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { }
            }
        }

        bool IsCanceled() => sessionToken.IsCancellationRequested || token.IsCancellationRequested;

        void ThrowIfCanceled()
        {
            // CancelAsync marks the original session canceled before propagating to the linked token.
            sessionToken.ThrowIfCancellationRequested();
            token.ThrowIfCancellationRequested();
        }

        bool TryStart(IOverlayAudioSource source, OverlayAudioRequest request, int? pid = null)
        {
            ThrowIfCanceled();
            lock (analysisGate) detector.ResetPulse();
            bool started = source is OverlayAudioLoopback loopback
                ? loopback.TryStart(request, ReceiveAudio, pid, waitForFirstPacket: false, startCapture, sessionToken)
                : source.TryStart(request, ReceiveAudio, pid);
            if (started && IsCanceled())
                source.Stop();
            ThrowIfCanceled();
            return started;
        }

        bool StartCaptureIfActive(Action start)
        {
            // Share the source's Stop gate only at Thread.Start, never during resolution or startup waits.
            lock (captureStartGate!)
            {
                if (IsCanceled()) return false;
                start();
                return true;
            }
        }

        bool CanRetry() =>
            activeRequest.HasValue && fallback && candidate is null && !processUnavailable &&
            failedCandidates < ProcessRetryIntervals.Length &&
            retryClock.GetElapsedTime(lastProcessAttempt) >= ProcessRetryIntervals[failedCandidates];

        int? ResolveMusicProcess(OverlayAudioRequest request)
        {
            string? appId = request.SourceAppUserModelId;
            int? pid = string.IsNullOrWhiteSpace(appId) || appId.Contains('!')
                ? null : audioSource.ResolveProcessId(request);
            processUnavailable = pid is null;
            return pid;
        }
    }

    private sealed class ProcessCandidate
    {
        public Task<bool> Ready { get; }
        public volatile bool Promoted;

        public ProcessCandidate(IOverlayAudioSource source, OverlayAudioRequest request, int pid,
            OverlayAudioSamples receive, Func<Action, bool>? startCapture, CancellationToken sessionToken)
        {
            Ready = source is OverlayAudioLoopback loopback
                ? loopback.TryStartCandidateAsync(request, ReceiveIfPromoted, pid, startCapture, sessionToken)
                : source.TryStartCandidateAsync(request, ReceiveIfPromoted, pid);

            void ReceiveIfPromoted(ReadOnlySpan<float> mono, ReadOnlySpan<float> stereo)
            {
                if (Promoted)
                    receive(mono, stereo);
            }
        }
    }

    private OverlayAudioRequest? RequestFor(OverlayMediaState? media) => selectedSource switch
    {
        OverlayMusicAudioSource.MusicApps when media?.IsPlaying == true =>
            new OverlayAudioRequest(selectedSource, media.SourceAppUserModelId),
        OverlayMusicAudioSource.MusicApps => null,
        _ => new OverlayAudioRequest(selectedSource),
    };

    private static (string? AppId, long Revision) IdentityOf(OverlayMediaState? media) =>
        (media?.SourceAppUserModelId, media?.SessionRevision ?? 0);

    private void RaiseSnapshot(EventHandler<OverlayMusicSnapshot>? handlers, OverlayMusicSnapshot snapshot)
    {
        if (handlers is null)
            return;
        foreach (var handler in handlers.GetInvocationList())
        {
            try { ((EventHandler<OverlayMusicSnapshot>)handler)(this, snapshot); }
            catch (Exception ex) { Debug.WriteLine(ex.GetType().Name); }
        }
    }

    private void ReceiveAudio(ReadOnlySpan<float> mono, ReadOnlySpan<float> stereo)
    {
        lock (analysisGate)
        {
            bool estimateTempo = selectedSource == OverlayMusicAudioSource.Game || tempoActive;
            if (estimateTempo)
            {
                long now = retryClock.GetTimestamp();
                if (lastTempoPacket is { } last &&
                    retryClock.GetElapsedTime(last, now).TotalSeconds > OverlayTempoEstimator.StopSeconds)
                    detector.ResetTempo();
                lastTempoPacket = now;
            }
            detector.Process(mono, stereo, estimateTempo);
        }
    }

    private void ResetAnalysis(bool preserveBeatCount = true, bool preserveTempo = false)
    {
        lock (analysisGate)
        {
            completedBeats = preserveBeatCount ? completedBeats + detector.Current.BeatCount : 0;
            detector = preserveTempo
                ? new OverlayBeatDetector(beatSource, sensitivity) { TempoEstimator = detector.TempoEstimator }
                : new OverlayBeatDetector(beatSource, sensitivity);
            if (!preserveTempo)
                lastTempoPacket = null;
            if (!preserveBeatCount)
                tempoActive = false;
        }
    }

    private OverlayMusicSnapshot Combine(OverlayMusicSnapshot audio, OverlayMediaState? media, bool fallback)
    {
        if (media is null)
            return audio with { AudioSource = selectedSource, IsFallback = fallback };
        double duration = Math.Max(0, media.Duration.TotalSeconds);
        double position = media.Position.TotalSeconds;
        if (media.IsPlaying && duration > 0 && media.TimelineUpdatedAt != default)
            position += Math.Max(0, (DateTimeOffset.UtcNow - media.TimelineUpdatedAt).TotalSeconds) *
                (double.IsFinite(media.PlaybackRate) ? media.PlaybackRate : 1);
        bool showTempo = selectedSource == OverlayMusicAudioSource.Game || media.IsPlaying;
        return audio with
        {
            HasMedia = true,
            Title = media.Title,
            Artist = media.Artist,
            Cover = media.Cover,
            Position = TimeSpan.FromSeconds(Math.Clamp(position, 0, duration > 0 ? duration : TimeSpan.MaxValue.TotalSeconds - 1)),
            Duration = media.Duration > TimeSpan.Zero ? media.Duration : TimeSpan.Zero,
            IsPaused = !media.IsPlaying,
            Tempo = showTempo ? audio.Tempo : null,
            TempoState = showTempo ? audio.TempoState : OverlayTempoState.Estimating,
            AudioSource = selectedSource,
            IsFallback = fallback,
        };
    }

    private static bool Due(long last, long now, TimeSpan interval) =>
        last == 0 || Stopwatch.GetElapsedTime(last, now) >= interval;

    private static bool HasChanged(OverlayMusicSnapshot before, OverlayMusicSnapshot after)
    {
        if (before.TempoState != after.TempoState || before.Tempo != after.Tempo)
            return true;
        if (before.HasMedia != after.HasMedia || before.Title != after.Title || before.Artist != after.Artist ||
            before.Cover?.Revision != after.Cover?.Revision || before.Duration != after.Duration ||
            Math.Abs((before.Position - after.Position).TotalMilliseconds) >= 20 ||
            before.IsPaused != after.IsPaused || before.AudioSource != after.AudioSource ||
            before.IsFallback != after.IsFallback || before.BeatCount != after.BeatCount ||
            before.RecentBeats.Length != after.RecentBeats.Length ||
            Different(before.LeftLevel, after.LeftLevel) || Different(before.RightLevel, after.RightLevel) ||
            Different(before.LeftPeak, after.LeftPeak) || Different(before.RightPeak, after.RightPeak) ||
            Different(before.Bands, after.Bands) || Different(before.BandPeaks, after.BandPeaks) ||
            Different(before.MeterBands, after.MeterBands) || Different(before.Waveform, after.Waveform))
            return true;
        for (int i = 0; i < before.RecentBeats.Length; i++)
        {
            if (Math.Abs(before.RecentBeats[i].AgeSeconds - after.RecentBeats[i].AgeSeconds) >= 0.03 ||
                Different(before.RecentBeats[i].Strength, after.RecentBeats[i].Strength))
                return true;
        }
        return false;
    }

    private static bool Different(float before, float after) => Math.Abs(before - after) >= 0.005f;

    private static bool Different(ImmutableArray<float> before, ImmutableArray<float> after)
    {
        for (int i = 0; i < before.Length; i++)
            if (Different(before[i], after[i]))
                return true;
        return false;
    }
}
