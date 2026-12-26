using System;
using System.Collections.Generic;
using StarBridge.Core.Overlay;

namespace StarBridge.OverlayRuntime.Windows.Music;

internal sealed class OverlayTempoEstimator(OverlayBeatSource source)
{
    // The detector supplies one frame every 20 ms.
    internal const int FrameRate = 50;
    internal const double LockConfidence = 0.75;
    internal const double StopSeconds = 2;
    private const int HistoryFrames = 9 * FrameRate;
    private const int EvaluationFrames = FrameRate / 2;
    private const int MinFrames = 5 * FrameRate;
    // 12-03 D560: a provisional estimate is shown (half lit) from 2 s; locking still needs 5 s.
    private const int DisplayFrames = 2 * FrameRate;
    private const int MinIntervals = 5;
    private const int StableReadings = 3;
    private const double MinPeriod = 60.0 / 180;
    private const double MaxPeriod = 60.0 / 70;
    private const double IntervalTolerance = 0.04;
    private const double MatchRate = 0.70;
    private const double MinCorrelation = 0.65;
    private const double MinProminence = 0.30;

    private readonly OnsetTrack kick = new(0.23);
    private readonly OnsetTrack snare = new(0.27);
    private readonly OnsetTrack cymbal = new(0.17);
    private readonly OnsetTrack full = new(0.34);
    private int frame;
    private int silentFrames;
    private int stableReadings;
    private double previousBpm;
    private double smoothedBpm;
    private double estimateBpm;
    private bool fastConsensus;

    public OverlayTempoState State { get; private set; }
    // D560: the latest estimate is shown even when it is not locked; null only before the first estimate.
    public int? Bpm => State == OverlayTempoState.Locked ? (int)Math.Round(smoothedBpm)
        : estimateBpm > 0 ? (int)Math.Round(estimateBpm) : null;
    internal int? DisplayBpm(double kickPeriod)
    {
        if (Bpm is not int raw || raw is >= 70 and <= 160 || kickPeriod <= 0) return Bpm;
        // Strong independent low and mid onsets inside the search range can be genuine
        // double time. At the 180 BPM ceiling the clamped reading is ambiguous.
        if (raw < 180 && fastConsensus && raw > 160) return raw;
        double folded = raw > 160 ? raw / 2.0 : raw * 2;
        return Math.Abs(folded - 60 / kickPeriod) < 4 ? (int)Math.Round(folded) : raw;
    }

    public double Confidence { get; private set; }

    public void Reset()
    {
        fastConsensus = false;
        kick.Clear();
        snare.Clear();
        cymbal.Clear();
        full.Clear();
        frame = silentFrames = stableReadings = 0;
        previousBpm = smoothedBpm = estimateBpm = Confidence = 0;
        State = OverlayTempoState.Estimating;
    }

    public void Push(double kickFlux, double snareFlux, double cymbalFlux, double fullFlux,
        double sensitivity, bool audible)
    {
        silentFrames = audible ? 0 : silentFrames + 1;
        if (silentFrames > StopSeconds * FrameRate)
        {
            Reset();
            silentFrames = (int)(StopSeconds * FrameRate);
            return;
        }

        frame++;
        int start = Math.Max(0, frame - HistoryFrames);
        kick.Push(frame, start, kickFlux, sensitivity);
        snare.Push(frame, start, snareFlux, sensitivity);
        cymbal.Push(frame, start, cymbalFlux, sensitivity);
        full.Push(frame, start, fullFlux, sensitivity);
        if (frame >= DisplayFrames && frame % EvaluationFrames == 0)
            Evaluate(start);
    }

    private void Evaluate(int start)
    {
        var low = Measure(kick.Events, start);
        var mid = source is OverlayBeatSource.Kick or OverlayBeatSource.Snare or OverlayBeatSource.FullSpectrum
            ? Measure(snare.Events, start) : null;
        Candidate? estimate = source switch
        {
            OverlayBeatSource.Kick => low,
            OverlayBeatSource.Snare => mid,
            OverlayBeatSource.Cymbal => Measure(cymbal.Events, start),
            _ => low ?? mid ?? Measure(full.Events, start),
        };

        fastConsensus = low is { Agreement: >= 0.90 } lo && mid is { Agreement: >= 0.90 } hi &&
            Math.Abs(60 / lo.Period - 60 / hi.Period) < 4;

        // A credible alternate kick/snare pattern is evidence for a faster pulse.
        // Subdivisions from cymbals alone cannot double a credible low-band pulse.
        if (source != OverlayBeatSource.Cymbal && low is { } bass && mid is { } backbeat &&
            Math.Abs(bass.Period - backbeat.Period) <= IntervalTolerance && bass.Period / 2 >= MinPeriod &&
            Measure(MergeDrums(), start) is { } drums &&
            Math.Abs(drums.Period * 2 - bass.Period) <= IntervalTolerance)
        {
            estimate = drums;
        }
        else if (estimate is { } selected && low is { } anchor &&
            Math.Abs(Math.Max(selected.Period, anchor.Period) - 2 * Math.Min(selected.Period, anchor.Period))
                <= IntervalTolerance)
        {
            estimate = anchor;
        }

        if (estimate is not { } candidate)
        {
            stableReadings = 0;
            Confidence = 0;
            State = frame < MinFrames ? OverlayTempoState.Estimating : OverlayTempoState.Unstable;
            return;
        }

        double bpm = Math.Clamp(60 / candidate.Period, 70, 180);
        if (stableReadings > 0 && Math.Abs(bpm - previousBpm) <= Math.Max(3, bpm * 0.025))
            stableReadings = Math.Min(StableReadings, stableReadings + 1);
        else
            stableReadings = 1;
        previousBpm = bpm;
        estimateBpm = bpm;

        Confidence = 0.35 * candidate.Agreement + 0.25 * candidate.Correlation +
            0.20 * candidate.Prominence + 0.20 * stableReadings / StableReadings;
        if (frame < MinFrames)
        {
            State = OverlayTempoState.Estimating;
            return;
        }

        if (stableReadings < StableReadings || Confidence < LockConfidence)
        {
            State = OverlayTempoState.Unstable;
            return;
        }

        // Half-second updates with a multi-second response. Cap the step so rounding
        // cannot move the displayed value by more than three BPM in any second.
        smoothedBpm = State == OverlayTempoState.Locked
            ? smoothedBpm + Math.Clamp(0.25 * (bpm - smoothedBpm), -1.5, 1.5)
            : bpm;
        State = OverlayTempoState.Locked;
    }

    private List<int> MergeDrums()
    {
        var merged = new List<int>(kick.Events.Count + snare.Events.Count);
        merged.AddRange(kick.Events);
        merged.AddRange(snare.Events);
        merged.Sort();
        int count = 0;
        for (int eventIndex = 0; eventIndex < merged.Count; eventIndex++)
        {
            int index = merged[eventIndex];
            if (count == 0 || index - merged[count - 1] > 3)
                merged[count++] = index;
        }
        merged.RemoveRange(count, merged.Count - count);
        return merged;
    }

    private Candidate? Measure(List<int> events, int start)
    {
        if (events.Count <= MinIntervals || frame - events[^1] > StopSeconds * FrameRate)
            return null;

        Span<double> envelope = stackalloc double[HistoryFrames + 1];
        envelope.Clear();
        foreach (int onset in events)
        {
            int index = onset - start;
            // A short triangular envelope tolerates detector quantization and small timing variations.
            for (int offset = -2; offset <= 2; offset++)
                if (index + offset >= 0 && index + offset <= frame - start)
                    envelope[index + offset] = (3 - Math.Abs(offset)) / 3.0;
        }
        envelope = envelope[..(frame - start + 1)];
        double mean = 0;
        foreach (double value in envelope)
            mean += value;
        mean /= envelope.Length;
        for (int index = 0; index < envelope.Length; index++)
            envelope[index] -= mean;

        // Evaluate the consecutive-interval histogram at 5 ms spacing. The
        // small search margin handles boundary tempos quantized to the hop.
        Candidate? best = null;
        double bestScore = 0;
        for (int bucket = 64; bucket <= 174; bucket++)
        {
            double period = bucket * 0.005;
            int matches = 0;
            double intervalSum = 0;
            for (int index = 1; index < events.Count; index++)
            {
                double interval = (events[index] - events[index - 1]) / (double)FrameRate;
                if (Math.Abs(interval - period) <= IntervalTolerance)
                {
                    matches++;
                    intervalSum += interval;
                }
            }
            double agreement = (double)matches / (events.Count - 1);
            if (matches < MinIntervals || agreement < MatchRate)
                continue;

            double measured = intervalSum / matches;
            if (measured < MinPeriod - 0.004 || measured > MaxPeriod + 0.004)
                continue;
            double correlation = Correlate(envelope, period * FrameRate);
            double shoulder = Math.Max(0.07, period * 0.12);
            double surrounding = Math.Max(Correlate(envelope, (period - shoulder) * FrameRate),
                Correlate(envelope, (period + shoulder) * FrameRate));
            double prominence = Math.Clamp(correlation - surrounding, 0, 1);
            if (correlation < MinCorrelation || prominence < MinProminence)
                continue;
            double score = agreement * correlation;
            if (score > bestScore)
            {
                best = new Candidate(measured, agreement, correlation, prominence);
                bestScore = score;
            }
        }
        return best;
    }

    private static double Correlate(ReadOnlySpan<double> envelope, double lag)
    {
        int shift = (int)lag;
        double fraction = lag - shift;
        double product = 0, leftPower = 0, rightPower = 0;
        for (int index = 0; index + shift + 1 < envelope.Length; index++)
        {
            double left = envelope[index];
            double right = envelope[index + shift] * (1 - fraction) + envelope[index + shift + 1] * fraction;
            product += left * right;
            leftPower += left * left;
            rightPower += right * right;
        }
        double norm = Math.Sqrt(leftPower * rightPower);
        return norm > 0 ? Math.Clamp(product / norm, -1, 1) : 0;
    }

    private readonly record struct Candidate(double Period, double Agreement, double Correlation, double Prominence);

    private sealed class OnsetTrack(double floor)
    {
        private double older;
        private double previous;
        private double average;
        private int lastOnset = -10;
        public List<int> Events { get; } = new(64);

        public void Push(int frame, int start, double flux, double sensitivity)
        {
            if (Events.Count > 0 && Events[0] < start)
                Events.RemoveAt(0);
            if (previous >= older && previous > flux && previous - older >= 0.025 &&
                previous >= Math.Max(floor, 2 * sensitivity * average) && frame - 1 - lastOnset >= 6)
            {
                lastOnset = frame - 1;
                Events.Add(lastOnset);
            }
            average += 0.04 * (older - average);
            older = previous;
            previous = flux;
        }

        public void Clear()
        {
            Events.Clear();
            older = previous = average = 0;
            lastOnset = -10;
        }
    }
}
