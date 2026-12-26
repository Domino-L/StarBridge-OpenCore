using System;
using System.Collections.Immutable;
using StarBridge.Core.Overlay;

namespace StarBridge.OverlayRuntime.Windows.Music;

public enum OverlayMusicAudioSource { MusicApps, AllSound, Game }
public enum OverlayBeatSource { Kick, Snare, Cymbal, FullSpectrum }
public enum OverlayBeatSensitivity { Low, Medium, High }

public sealed record OverlayMusicCover(long Revision, ImmutableArray<byte> Bgra)
{
    public const int Size = 128;
}

public readonly record struct OverlayMusicBeat(double AgeSeconds, float Strength);

public sealed record OverlayMusicSnapshot
{
    internal static readonly ImmutableArray<float> SilentBands = ImmutableArray.CreateRange(new float[24]);
    private static readonly ImmutableArray<float> SilentWaveform = ImmutableArray.CreateRange(new float[96]);

    public bool HasMedia { get; init; }
    public string Title { get; init; } = string.Empty;
    public string Artist { get; init; } = string.Empty;
    public OverlayMusicCover? Cover { get; init; }
    public TimeSpan Position { get; init; }
    public TimeSpan Duration { get; init; }
    public bool IsPaused { get; init; } = true;
    public ImmutableArray<float> Bands { get; init; } = SilentBands;
    internal ImmutableArray<float> MeterBands { get; init; } = SilentBands;
    public ImmutableArray<float> BandPeaks { get; init; } = SilentBands;
    public float LeftLevel { get; init; }
    public float RightLevel { get; init; }
    public float LeftPeak { get; init; }
    public float RightPeak { get; init; }
    public ImmutableArray<float> Waveform { get; init; } = SilentWaveform;
    // Oldest first. Ages therefore descend.
    public ImmutableArray<OverlayMusicBeat> RecentBeats { get; init; } = ImmutableArray<OverlayMusicBeat>.Empty;
    public long BeatCount { get; init; }
    // Nightfall only. Age is relative to the sample clock, negative for a scheduled pulse.
    internal (double Age, float Strength, long Count, bool Predicted) NightfallPulse { get; init; }
    internal bool AnalysisStopped { get; init; }
    public int? Tempo { get; init; }
    public OverlayTempoState TempoState { get; init; }
    public OverlayMusicAudioSource AudioSource { get; init; }
    public bool IsFallback { get; init; }
}
