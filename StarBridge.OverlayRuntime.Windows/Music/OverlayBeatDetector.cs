using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Numerics;
using StarBridge.Core.Overlay;

namespace StarBridge.OverlayRuntime.Windows.Music;

public sealed class OverlayBeatDetector(
    OverlayBeatSource source = OverlayBeatSource.Kick,
    OverlayBeatSensitivity sensitivity = OverlayBeatSensitivity.Medium)
{
    public const int SampleRate = 24_000;
    private const int FftSize = 2048;
    private const int Hop = 480;
    private const double Step = (double)Hop / SampleRate;
    private const int BandCount = 24;
    private const double MinFrequency = 45;
    private const double MaxFrequency = 11_000;
    private static readonly double[] Window = CreateWindow();
    private static readonly int[] BandForBin = CreateBandMap();
    private static readonly int[] BinsPerBand = CountBinsPerBand();
    private readonly float[] mono = new float[FftSize];
    private readonly Complex[] fft = new Complex[FftSize];
    private readonly float[] bands = new float[BandCount];
    private readonly float[] meterBands = new float[BandCount];
    private static readonly float MeterRelease = (float)(1 - Math.Exp(-Step / 0.300));
    private const int MeterSilenceHops = SampleRate / (2 * Hop);
    private int silentMeterHops;
    private readonly float[] peaks = new float[BandCount];
    private readonly float[] peakHold = new float[BandCount + 2];
    private readonly float[] peakSpeed = new float[BandCount + 2];
    private readonly double[] previous = new double[BandCount];
    private readonly Queue<double> fluxHistory = new(50);
    private readonly Queue<(double Time, float Strength)> beats = new(6);
    private readonly NightfallPulseClock pulse = new();
    private readonly Queue<double> kickHistory = new(50);
    private double kickSum;
    private double lastKick = double.NegativeInfinity;
    private double previousKick, earlierKick, kickPeriod;
    private double lastAudible = double.NegativeInfinity;
    private double fluxSum;
    private double lastBeat = double.NegativeInfinity;
    private double referenceDb = -84;
    private long sampleCount;
    private int offset;
    private double leftSquare, rightSquare;
    private float leftPeak, rightPeak, leftSamplePeak, rightSamplePeak;

    public OverlayMusicSnapshot Current { get; private set; } = new();
    internal OverlayTempoEstimator TempoEstimator { get; init; } = new(source);

    internal bool PulseLocked => pulse.Locked;

    internal void ResetPulse()
    {
        pulse.Clear();
        kickHistory.Clear();
        kickSum = previousKick = earlierKick = kickPeriod = 0;
        lastKick = lastAudible = double.NegativeInfinity;
        Array.Clear(meterBands);
        silentMeterHops = 0;
        Current = Current with { NightfallPulse = default, AnalysisStopped = true, MeterBands = OverlayMusicSnapshot.SilentBands };
    }

    internal void ResetTempo()
    {
        ResetPulse();
        TempoEstimator.Reset();
        Current = Current with { Tempo = null, TempoState = OverlayTempoState.Estimating };
    }

    /// <summary>Peak hold time and fall: a peak the level pushes up stays for <see cref="PeakHoldSeconds"/>, then drops
    /// with gravity (speed grows by <see cref="PeakGravity"/> per second) until the level catches it again. Each band and
    /// each stereo side keeps its own hold and speed.</summary>
    public const int WaveformPoints = 96;
    public const int WaveformStep = 4;
    private const int WaveformStart = FftSize - WaveformPoints * WaveformStep;
    public const float PeakHoldSeconds = 0.35f;
    public const float PeakGravity = 2.6f;

    private float Fall(float peak, float level, int slot)
    {
        if (level >= peak)
        {
            peakHold[slot] = PeakHoldSeconds;
            peakSpeed[slot] = 0;
            return level;
        }
        if (peakHold[slot] > 0)
        {
            peakHold[slot] -= (float)Step;
            return peak;
        }
        peakSpeed[slot] += PeakGravity * (float)Step;
        return Math.Max(level, peak - peakSpeed[slot] * (float)Step);
    }

    public void Process(ReadOnlySpan<float> monoSamples, ReadOnlySpan<float> stereoSamples) =>
        Process(monoSamples, stereoSamples, estimateTempo: true);

    internal void Process(ReadOnlySpan<float> monoSamples, ReadOnlySpan<float> stereoSamples, bool estimateTempo)
    {
        if (stereoSamples.Length != monoSamples.Length * 2)
            throw new ArgumentException("Stereo samples must have two channels per mono sample.", nameof(stereoSamples));

        for (int i = 0; i < monoSamples.Length; i++)
        {
            float left = stereoSamples[2 * i], right = stereoSamples[2 * i + 1];
            mono[FftSize - Hop + offset++] = monoSamples[i];
            leftSquare += left * left;
            rightSquare += right * right;
            leftSamplePeak = Math.Max(leftSamplePeak, Math.Abs(left));
            rightSamplePeak = Math.Max(rightSamplePeak, Math.Abs(right));
            if (offset == Hop)
                Analyze(estimateTempo);
        }
    }

    private void Analyze(bool estimateTempo)
    {
        sampleCount += Hop;
        double now = (double)sampleCount / SampleRate;
        for (int i = 0; i < FftSize; i++)
            fft[i] = mono[i] * Window[i];
        Transform();

        Span<double> energy = stackalloc double[BandCount];
        energy.Clear();
        for (int bin = 1; bin < FftSize / 2; bin++)
        {
            int band = BandForBin[bin];
            if (band < 0)
                continue;
            double power = fft[bin].Real * fft[bin].Real + fft[bin].Imaginary * fft[bin].Imaginary;
            // Pink noise power drops 3 dB per octave. Weight each bin's power by frequency.
            energy[band] += power * (bin * SampleRate / (double)FftSize / 1000);
        }

        Span<double> db = stackalloc double[BandCount];
        referenceDb = Math.Max(-84, referenceDb - 9 * Step);
        for (int band = 0; band < BandCount; band++)
        {
            double meanPower = energy[band] / (FftSize * FftSize * Math.Max(1, BinsPerBand[band]));
            db[band] = 10 * Math.Log10(Math.Max(1e-12, meanPower));
            referenceDb = Math.Max(referenceDb, db[band]);
        }

        float leftLevel = (float)Math.Sqrt(leftSquare / Hop);
        float rightLevel = (float)Math.Sqrt(rightSquare / Hop);
        bool audible = Math.Max(leftLevel, rightLevel) >= 0.001f;
        // End the release at half a second of silence, independently of tempo lock.
        silentMeterHops = audible ? 0 : Math.Min(MeterSilenceHops, silentMeterHops + 1);
        double flux = 0;
        double kickFlux = 0, snareFlux = 0, cymbalFlux = 0, fullFlux = 0;
        for (int band = 0; band < BandCount; band++)
        {
            float level = (float)Math.Clamp((db[band] - referenceDb + 36) / 36, 0, 1);
            bands[band] += (level - bands[band]) * (level > bands[band] ? 0.8f : 0.16f);
            if (bands[band] < 0.001f)
                bands[band] = 0;
            peaks[band] = Fall(peaks[band], bands[band], band);
            float meter = meterBands[band];
            meterBands[band] = !estimateTempo || silentMeterHops >= MeterSilenceHops ? 0 :
                meter + (level - meter) * (level > meter ? 0.55f : MeterRelease);
            // Use the same reference for both frames so AGC decay cannot create a beat.
            double rise = Math.Max(0, db[band] - Math.Max(previous[band], referenceDb - 36)) / 36;
            if (IncludesBand(band))
                flux += rise;
            if (band <= 5)
                kickFlux += rise;
            if (band is >= 8 and <= 12 or >= 18 and <= 20)
                snareFlux += rise;
            if (band >= 21)
                cymbalFlux += rise;
            fullFlux += rise;
            previous[band] = db[band];
        }

        double mean = fluxHistory.Count == 0 ? 0 : fluxSum / fluxHistory.Count;
        double threshold = sensitivity switch
        {
            OverlayBeatSensitivity.Low => 2.0,
            OverlayBeatSensitivity.High => 1.3,
            _ => 1.6,
        };
        double cooldown = source switch
        {
            OverlayBeatSource.Kick => 0.2,
            OverlayBeatSource.Snare => 0.15,
            OverlayBeatSource.Cymbal => 0.1,
            _ => 0.18,
        };
        long beatCount = Current.BeatCount;
        if (flux > mean * threshold && now - lastBeat + 1e-9 >= cooldown)
        {
            if (beats.Count == 6)
                beats.Dequeue();
            beats.Enqueue((now, (float)Math.Clamp(flux, 0, 1)));
            lastBeat = now;
            beatCount++;
        }
        if (fluxHistory.Count == 50)
            fluxSum -= fluxHistory.Dequeue();
        fluxHistory.Enqueue(flux);
        fluxSum += flux;

        if (estimateTempo)
            TempoEstimator.Push(kickFlux, snareFlux, cymbalFlux, fullFlux, threshold, audible);
        (double Age, float Strength, long Count, bool Predicted) reading = default;
        if (estimateTempo && audible)
            lastAudible = now;
        if (estimateTempo && now - lastAudible <= OverlayTempoEstimator.StopSeconds)
        {
            // FullSpectrum remains intact for non-Nightfall consumers. Gate before cooldown.
            bool kick = kickFlux >= 0.70 && db[3] > -53 && now - lastKick >= 0.2 - 1e-9 &&
                (kickHistory.Count == 0 || kickFlux * kickHistory.Count > kickSum * threshold);
            if (kick)
            {
                // Display tempo always uses bass evidence, even for an explicit cymbal or snare.
                kickPeriod = earlierKick > 0 ? NightfallPulseClock.StablePeriod(earlierKick, previousKick, lastKick, now) : 0;
                (earlierKick, previousKick, lastKick) = (previousKick, lastKick, now);
            }
            if (now - lastKick > OverlayTempoEstimator.StopSeconds) kickPeriod = 0;
            if (kickHistory.Count == 50) kickSum -= kickHistory.Dequeue();
            kickHistory.Enqueue(kickFlux);
            kickSum += kickFlux;
            bool main = source == OverlayBeatSource.FullSpectrum;
            reading = pulse.Advance(now, main ? kick : lastBeat == now, (float)Math.Min(1, main ? kickFlux : flux));
        }
        else if (double.IsFinite(lastAudible))
            ResetPulse();

        leftPeak = Fall(leftPeak, leftSamplePeak, BandCount);
        rightPeak = Fall(rightPeak, rightSamplePeak, BandCount + 1);
        // the newest 16 ms of the signal (every 4th sample at 24 kHz), scaled to its own peak and then to the loudness, so the
        // trace keeps the music's real shape (calm stretches, sharp transients) at a size that follows the level
        var waveform = ImmutableArray.CreateBuilder<float>(WaveformPoints);
        float wavePeak = 1e-4f;
        for (int i = 0; i < WaveformPoints; i++)
            wavePeak = Math.Max(wavePeak, Math.Abs(mono[WaveformStart + i * WaveformStep]));
        float waveGain = Math.Min(1, leftLevel + rightLevel) * 0.9f / wavePeak;
        for (int i = 0; i < WaveformPoints; i++)
            waveform.Add(mono[WaveformStart + i * WaveformStep] * waveGain);
        var recent = ImmutableArray.CreateBuilder<OverlayMusicBeat>(beats.Count);
        foreach (var beat in beats)
            recent.Add(new OverlayMusicBeat(now - beat.Time, beat.Strength));
        Current = new OverlayMusicSnapshot
        {
            Bands = ImmutableArray.CreateRange(bands),
            MeterBands = ImmutableArray.CreateRange(meterBands),
            BandPeaks = ImmutableArray.CreateRange(peaks),
            LeftLevel = leftLevel,
            RightLevel = rightLevel,
            LeftPeak = leftPeak,
            RightPeak = rightPeak,
            Waveform = waveform.MoveToImmutable(),
            RecentBeats = recent.MoveToImmutable(),
            BeatCount = beatCount,
            NightfallPulse = reading,
            AnalysisStopped = !double.IsFinite(lastAudible),
            Tempo = estimateTempo ? TempoEstimator.DisplayBpm(kickPeriod) : null,
            TempoState = estimateTempo ? TempoEstimator.State : OverlayTempoState.Estimating,
        };
        Array.Copy(mono, Hop, mono, 0, FftSize - Hop);
        offset = 0;
        leftSquare = rightSquare = 0;
        leftSamplePeak = rightSamplePeak = 0;
    }

    private bool IncludesBand(int band) => source switch
    {
        OverlayBeatSource.Kick => band <= 5,
        OverlayBeatSource.Snare => band is >= 8 and <= 12 or >= 18 and <= 20,
        OverlayBeatSource.Cymbal => band >= 21,
        _ => true,
    };

    private void Transform()
    {
        for (int i = 1, reversed = 0; i < FftSize; i++)
        {
            int bit = FftSize >> 1;
            while ((reversed & bit) != 0)
            {
                reversed ^= bit;
                bit >>= 1;
            }
            reversed ^= bit;
            if (i < reversed)
                (fft[i], fft[reversed]) = (fft[reversed], fft[i]);
        }
        for (int length = 2; length <= FftSize; length *= 2)
        {
            var increment = Complex.FromPolarCoordinates(1, -2 * Math.PI / length);
            int half = length / 2;
            for (int start = 0; start < FftSize; start += length)
            {
                Complex phase = Complex.One;
                for (int i = start; i < start + half; i++)
                {
                    Complex even = fft[i], odd = fft[i + half] * phase;
                    fft[i] = even + odd;
                    fft[i + half] = even - odd;
                    phase *= increment;
                }
            }
        }
    }

    private static double[] CreateWindow()
    {
        var result = new double[FftSize];
        for (int i = 0; i < result.Length; i++)
            result[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (FftSize - 1));
        return result;
    }

    private static int[] CreateBandMap()
    {
        var result = new int[FftSize / 2];
        for (int bin = 0; bin < result.Length; bin++)
        {
            double frequency = bin * SampleRate / (double)FftSize;
            result[bin] = frequency < MinFrequency || frequency > MaxFrequency
                ? -1
                : Math.Min(BandCount - 1, (int)(BandCount * Math.Log(frequency / MinFrequency) /
                    Math.Log(MaxFrequency / MinFrequency)));
        }
        return result;
    }

    private static int[] CountBinsPerBand()
    {
        var counts = new int[BandCount];
        foreach (int band in BandForBin)
            if (band >= 0)
                counts[band]++;
        return counts;
    }
}
