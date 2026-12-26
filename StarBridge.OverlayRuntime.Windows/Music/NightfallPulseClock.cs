namespace StarBridge.OverlayRuntime.Windows.Music;

/// <summary>One clock per detector. Only real onsets train the clock. All times are audio seconds.</summary>
internal sealed class NightfallPulseClock
{
    private const double DetectionLag = 0.020;
    private const double DisplayLag = 0.050;
    private const double Window = 0.090;
    private double first, second, third;
    private double origin;
    private int cycles;
    private int samples;
    private double target, period, correction;
    private bool confirmed, sent;
    private int misses;
    private double last = double.NegativeInfinity;
    private float strength;
    private long count;
    private bool predicted;

    internal bool Locked => period > 0;

    internal static double StablePeriod(double a, double b, double c, double d)
    {
        double mean = (d - a) / 3;
        const double tolerance = 0.040 - 1e-9;
        return mean < OverlayTempoEstimator.StopSeconds && Math.Abs(b - a - mean) < tolerance &&
            Math.Abs(c - b - mean) < tolerance && Math.Abs(d - c - mean) < tolerance ? mean : 0;
    }

    internal void Clear()
    {
        samples = misses = 0;
        period = 0;
        last = double.NegativeInfinity;
        strength = 0;
        count = 0;
    }

    internal (double Age, float Strength, long Count, bool Predicted) Advance(double now, bool onset, float power)
    {
        double measured = now - DetectionLag;
        if (Locked && measured > target + Window + 1e-9)
        {
            misses = confirmed ? 0 : misses + 1;
            if (misses == 2)
            {
                period = 0;
                samples = 0;
            }
            else
            {
                cycles++;
                Schedule(target + period + correction);
            }
        }

        if (!Locked && onset)
        {
            Emit(now, power);
            // Require three consecutive, mutually consistent intervals. Do not span a stop.
            if (samples == 3)
            {
                double mean = StablePeriod(first, second, third, now);
                if (mean > 0)
                {
                    period = mean;
                    origin = measured;
                    cycles = 0;
                    misses = 0;
                    Schedule(measured + period);
                }
            }
            (first, second, third) = (second, third, now);
            samples = Math.Min(3, samples + 1);
        }
        else if (Locked && onset && !confirmed)
        {
            double error = measured - target;
            if (Math.Abs(error) <= Window + 1e-9)
            {
                confirmed = true;
                correction = 0.12 * error;
                // Remove initial hop quantization bias without following an abrupt tempo change.
                double refined = (measured - origin) / (cycles + 1);
                if (Math.Abs(error) < 0.040 && Math.Abs(refined - period) < 0.040)
                    period = refined;
            }
        }

        // Publish on the nearest 20 ms hop. An early confirmation must not flash twice.
        if (Locked && !sent && now + DisplayLag + 0.010 >= target - 1e-9)
        {
            Emit(target, 1);
            sent = true;
        }
        return (now - last, strength, count, predicted);
    }

    private void Schedule(double time)
    {
        target = time;
        confirmed = sent = false;
        correction = 0;
    }

    private void Emit(double time, float power)
    {
        predicted = Locked;
        last = time;
        strength = power;
        count++;
    }
}
