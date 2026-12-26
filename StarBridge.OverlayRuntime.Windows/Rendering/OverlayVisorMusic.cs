using StarBridge.Core.Overlay;
using System.Collections.Immutable;

namespace StarBridge.Desktop;

/// <summary>
/// What is playing on this computer, as the visor draws it (0.7.4 夜幕之声): the system media session's title and cover,
/// and the local sound's levels. Read-only system data computed on this computer; nothing is stored or sent.
/// </summary>
/// <remarks>
/// The shared rendering sources hold this copy so the visor scene does not depend on the Windows runtime's capture types;
/// the runtime fills it from its music service (<c>OverlayVisorMusicSource</c>). <see cref="Version"/> grows with every
/// new reading, so the renderer redraws only when it changed.
/// </remarks>
internal sealed record OverlayVisorMusic
{
    public long Version { get; init; }
    public bool HasMedia { get; init; }
    public bool IsGameAudio { get; init; }
    public (int SampleRate, int Channels, int FloatBits)? AnalysisFormat { get; init; }
    public bool IsPaused { get; init; } = true;
    public string Title { get; init; } = "";
    public string Artist { get; init; } = "";
    /// <summary>Changes when the cover changes; 0 with no cover.</summary>
    public long CoverRevision { get; init; }
    /// <summary>The cover as 128x128 BGRA pixels, or empty.</summary>
    public ImmutableArray<byte> Cover { get; init; } = ImmutableArray<byte>.Empty;
    public TimeSpan Position { get; init; }
    public TimeSpan Duration { get; init; }
    /// <summary>Elapsed active animation time for this track, independent of seeks and loops.</summary>
    public TimeSpan AnimationTime { get; init; }
    /// <summary>24 bands, lows first, 0..1, and their falling peaks.</summary>
    public ImmutableArray<float> Bands { get; init; } = ImmutableArray<float>.Empty;
    internal ImmutableArray<float> MeterBands { get; init; } = ImmutableArray<float>.Empty;
    public ImmutableArray<float> BandPeaks { get; init; } = ImmutableArray<float>.Empty;
    public float LeftLevel { get; init; }
    public float RightLevel { get; init; }
    public float LeftPeak { get; init; }
    public float RightPeak { get; init; }
    /// <summary>A short waveform, -1..1.</summary>
    public ImmutableArray<float> Waveform { get; init; } = ImmutableArray<float>.Empty;
    /// <summary>The latest beats, oldest first: how long ago (seconds) and how strong.</summary>
    public ImmutableArray<(double AgeSeconds, float Strength)> RecentBeats { get; init; } = ImmutableArray<(double, float)>.Empty;
    public long BeatCount { get; init; }
    // Nightfall only. Age is relative to the sample clock, negative for a scheduled pulse.
    private readonly (double Age, float Strength, long Count, bool Predicted)? pulse;
    private readonly float envelope;
    internal (double Age, float Strength, long Count, bool Predicted)? NightfallPulse
    {
        get => pulse;
        init
        {
            pulse = value;
            // Compute once for every layer of this snapshot, including the cached title.
            PulseAge = value is { } p ? (float)Math.Max(0, p.Age + (p.Predicted ? 0.050 : 0)) : 0;
            envelope = value is { Strength: > 0 } hit ? hit.Strength * MathF.Pow(0.5f, PulseAge / 0.120f) : 0;
        }
    }
    internal float PulseAge { get; private init; }
    internal float PulseEnvelope => Playing ? envelope : 0;

    public int? Tempo { get; init; }
    public OverlayTempoState TempoState { get; init; }
    /// <summary>Previous spectrum readings, oldest first (up to 21).</summary>
    public ImmutableArray<ImmutableArray<float>> SpectrumHistory { get; init; } = [];
    /// <summary>Recent combined stereo levels on a 33 ms grid, oldest first.</summary>
    public ImmutableArray<float> LevelHistory { get; init; } = [];
    /// <summary>The music apps' own sound was not available, so the whole computer's sound is heard (shown in settings).</summary>
    public bool IsFallback { get; init; }

    /// <summary>Something is playing: the levels move and the visor draws music frames.</summary>
    public bool Playing => (HasMedia || IsGameAudio) && !IsPaused;
}

/// <summary>
/// The latest reading the visor took (null while no appearance that draws music is shown), for parts drawn outside the
/// visor's own layers: 夜幕之声's barrage head follows it (N8). Written on the render thread, read without waiting.
/// </summary>
internal static class OverlayVisorMusicLatest
{
    private static OverlayVisorMusic? _value;
    public static OverlayVisorMusic? Value
    {
        get => Volatile.Read(ref _value);
        set => Volatile.Write(ref _value, value);
    }
}

/// <summary>
/// Where the visor reads <see cref="OverlayVisorMusic"/>. Started only while an appearance that draws music is shown and
/// stopped otherwise. <see cref="Current"/> never blocks: the drawing takes the latest reading as it is.
/// </summary>
internal interface IOverlayVisorMusicSource
{
    OverlayVisorMusic? Current { get; }
    /// <summary>A new reading; raised on the source's own thread, at most as often as the source publishes.</summary>
    event EventHandler? Changed;
    void Configure(NightfallMusicOptions options) { }
    void Start();
    void Stop();
}
