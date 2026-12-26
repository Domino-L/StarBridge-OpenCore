using StarBridge.Core.Overlay;
using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using StarBridge.Desktop;

namespace StarBridge.OverlayRuntime.Windows.Music;

/// <summary>
/// The visor's music source on Windows (0.7.4 夜幕之声): the music service's readings as the visor scene's copy. Start and
/// stop never wait for capture on the render thread; <see cref="Current"/> reads the latest converted snapshot.
/// </summary>
internal sealed class OverlayVisorMusicSource : IOverlayVisorMusicSource, IAsyncDisposable
{
    private readonly Func<NightfallMusicOptions, OverlayMusicService> create;
    private NightfallMusicOptions options = NightfallVisorOptions.Default.Music;
    private readonly object gate = new();
    // A session owns its service until the serialized stop has finished.
    private sealed class Session(NightfallMusicOptions options)
    {
        public NightfallMusicOptions Options { get; } = options;
        public CancellationTokenSource Cancellation { get; } = new();
        public OverlayMusicService? Service { get; set; }
        public EventHandler<OverlayMusicSnapshot>? OnChanged { get; set; }
        public Queue<ImmutableArray<float>> Spectra { get; } = new(21);
        public LevelHistory Levels { get; } = new();
        public long SampleTime { get; set; }
    }

    private Session? active;
    private Task pending = Task.CompletedTask;
    private OverlayVisorMusic? current;
    private long version;
    private bool disposed;

    public OverlayVisorMusicSource() : this(CreateDefault) { }

    internal OverlayVisorMusicSource(Func<OverlayMusicService> create) : this(_ => create()) { }

    internal OverlayVisorMusicSource(Func<NightfallMusicOptions, OverlayMusicService> create) => this.create = create;

    private static OverlayMusicService CreateDefault(NightfallMusicOptions options)
    {
        var source = options.AudioSource switch
        {
            NightfallAudioSource.Game => OverlayMusicAudioSource.Game,
            NightfallAudioSource.AllAudio => OverlayMusicAudioSource.AllSound,
            _ => OverlayMusicAudioSource.MusicApps,
        };
        var beat = options.BeatSource switch
        {
            NightfallBeatSource.Kick => OverlayBeatSource.Kick,
            NightfallBeatSource.Snare => OverlayBeatSource.Snare,
            NightfallBeatSource.Cymbal => OverlayBeatSource.Cymbal,
            _ => OverlayBeatSource.FullSpectrum,
        };
        var sensitivity = options.Sensitivity switch
        {
            NightfallBeatSensitivity.Low => OverlayBeatSensitivity.Low,
            NightfallBeatSensitivity.High => OverlayBeatSensitivity.High,
            _ => OverlayBeatSensitivity.Medium,
        };
        return new OverlayMusicService(source: source, beatSource: beat, sensitivity: sensitivity);
    }

    public event EventHandler? Changed;

    public OverlayVisorMusic? Current => Volatile.Read(ref current);

    public void Configure(NightfallMusicOptions value)
    {
        lock (gate)
        {
            if (disposed || options == value) return;
            options = value;
            if (active is null) return;
            StopSession();
            QueueStart();
        }
    }

    public void Start()
    {
        lock (gate)
        {
            if (disposed || active is not null) return;
            QueueStart();
        }
    }

    private void QueueStart()
    {
        var session = active = new Session(options);
        pending = pending.ContinueWith(_ => StartSessionAsync(session), TaskScheduler.Default).Unwrap();
        Observe(pending);
    }

    private Task StartSessionAsync(Session session)
    {
        if (session.Cancellation.IsCancellationRequested) return Task.CompletedTask;
        var service = session.Service = create(session.Options);
        lock (gate)
        {
            if (!ReferenceEquals(active, session)) return Task.CompletedTask;
            session.OnChanged = (_, reading) => Publish(session, reading);
            service.Sampled += session.OnChanged;
            return service.StartAsync(session.Cancellation.Token, gate);
        }
    }

    public void Stop()
    {
        lock (gate) StopSession();
    }

    private void StopSession()
    {
        if (active is not { } session) return;
        active = null;
        Volatile.Write(ref current, null);
        var cancellation = session.Cancellation.CancelAsync();
        pending = pending.ContinueWith(async _ =>
        {
            try
            {
                try { await cancellation.ConfigureAwait(false); }
                finally
                {
                    if (session.Service is { } service)
                    {
                        service.Sampled -= session.OnChanged;
                        await service.DisposeAsync().ConfigureAwait(false);
                    }
                }
            }
            finally { session.Cancellation.Dispose(); }
        }, TaskScheduler.Default).Unwrap();
        Observe(pending);
    }

    public async ValueTask DisposeAsync()
    {
        Task last;
        lock (gate)
        {
            disposed = true;
            StopSession();
            last = pending;
        }
        try { await last.ConfigureAwait(false); }
        catch { }
    }

    private void Publish(Session session, OverlayMusicSnapshot reading)
    {
        if (session.Cancellation.IsCancellationRequested) return;
        var copy = Convert(reading, Interlocked.Increment(ref version));
        lock (gate)
        {
            if (!ReferenceEquals(active, session)) return;
            var previous = current;
            var sameTrack = previous is not null && previous.HasMedia == copy.HasMedia &&
                previous.IsGameAudio == copy.IsGameAudio && previous.Title == copy.Title && previous.Artist == copy.Artist;
            var timestamp = Stopwatch.GetTimestamp();
            var elapsed = sameTrack && previous!.Playing && copy.Playing
                ? Stopwatch.GetElapsedTime(session.SampleTime, timestamp) : TimeSpan.Zero;
            session.SampleTime = timestamp;

            if (!copy.Playing || !sameTrack)
            {
                session.Spectra.Clear();
                session.Levels.Clear();
            }
            if (sameTrack)
            {
                copy = copy with { AnimationTime = previous!.AnimationTime + elapsed };
                if (!copy.Playing && copy.HasMedia)
                    copy = copy with { Waveform = previous.Waveform, RecentBeats = previous.RecentBeats };
            }
            if (copy.Playing)
            {
                copy = copy with { SpectrumHistory = [.. session.Spectra] };
                if (session.Spectra.Count == 21) session.Spectra.Dequeue();
                session.Spectra.Enqueue(copy.Bands.IsDefault ? [] : copy.Bands);
                if (copy.IsGameAudio)
                    copy = copy with { LevelHistory = session.Levels.Push(
                        Stopwatch.GetElapsedTime(0, timestamp), MathF.Max(copy.LeftLevel, copy.RightLevel)) };
            }

            Volatile.Write(ref current, copy);
            if (previous is null || copy.Playing || previous.Playing || !sameTrack ||
                copy.Position != previous.Position || copy.Duration != previous.Duration ||
                copy.CoverRevision != previous.CoverRevision || copy.Tempo != previous.Tempo ||
                copy.TempoState != previous.TempoState)
                Changed?.Invoke(this, EventArgs.Empty);
        }
    }

    internal sealed class LevelHistory
    {
        private const int Capacity = 90;
        private static readonly long SlotTicks = TimeSpan.FromMilliseconds(33).Ticks;
        private readonly Queue<float> previous = new(Capacity - 1);
        private long? latestSlot;
        private float latest;

        public ImmutableArray<float> Push(TimeSpan time, float level)
        {
            var slot = time.Ticks / SlotTicks;
            if (latestSlot is { } last)
            {
                var steps = (int)Math.Clamp(slot - last, 0, Capacity - 1);
                for (var i = 0; i < steps; i++)
                {
                    if (previous.Count == Capacity - 1) previous.Dequeue();
                    previous.Enqueue(latest);
                }
            }
            latestSlot = slot;
            latest = level;
            return [.. previous, latest];
        }

        public void Clear()
        {
            previous.Clear();
            latestSlot = null;
        }
    }

    private static void Observe(Task task) =>
        task.ContinueWith(t => DesktopRuntimeDiagnostics.WriteDiagnosticLog($"visor music source failed: {t.Exception?.InnerException?.GetType().Name}"),
            CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);

    internal static OverlayVisorMusic Convert(OverlayMusicSnapshot reading, long version)
    {
        var game = reading.AudioSource == OverlayMusicAudioSource.Game;
        var gameSignal = game && !reading.AnalysisStopped && (reading.LeftLevel > 0 || reading.RightLevel > 0 || !reading.RecentBeats.IsDefaultOrEmpty);
        var tempoState = (game ? gameSignal : reading.HasMedia && !reading.IsPaused)
            ? reading.TempoState : OverlayTempoState.Estimating;
        return new OverlayVisorMusic
        {
            Version = version,
            HasMedia = !game && reading.HasMedia,
            IsGameAudio = game,
            IsPaused = game ? !gameSignal : reading.IsPaused,
            Title = game ? "" : reading.Title,
            Artist = game ? "" : reading.Artist,
            CoverRevision = game ? 0 : reading.Cover?.Revision ?? 0,
            Cover = game ? [] : reading.Cover?.Bgra ?? ImmutableArray<byte>.Empty,
            Position = game ? TimeSpan.Zero : reading.Position,
            Duration = game ? TimeSpan.Zero : reading.Duration,
            AnalysisFormat = (OverlayBeatDetector.SampleRate, 2, sizeof(float) * 8),
            Bands = reading.Bands,
            MeterBands = reading.MeterBands,
            BandPeaks = reading.BandPeaks,
            LeftLevel = reading.LeftLevel,
            RightLevel = reading.RightLevel,
            LeftPeak = reading.LeftPeak,
            RightPeak = reading.RightPeak,
            Waveform = reading.Waveform,
            RecentBeats = reading.RecentBeats.Select(b => (b.AgeSeconds, b.Strength)).ToImmutableArray(),
            BeatCount = reading.BeatCount,
            NightfallPulse = reading.NightfallPulse,
            // D560: an unlocked estimate is shown too (dimmed by the appearance)
            Tempo = (game ? gameSignal : reading.HasMedia && !reading.IsPaused) ? reading.Tempo : null,
            TempoState = tempoState,
            IsFallback = reading.IsFallback,
        };
    }
}
