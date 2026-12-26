using StarBridge.Core.Achievements;

namespace StarBridge.HostRuntime.Achievements;

/// <summary>
/// Confirms "a drink was actually drunk" and matches it with a later lift-off.
/// Inputs are plain values: the log supplies the item class and its time, a gauge
/// source supplies thirst readings, a flight source supplies lift-off times. Nothing
/// here reads a clock; callers pass the time of each fact. Player names and numeric
/// item ids never enter this type. One instance per game session; call
/// <see cref="Reset"/> when the game exits.
/// </summary>
internal sealed class LastDrinkDetector
{
    private const int MaximumCandidates = 8;
    private readonly object _gate = new();
    private readonly List<Candidate> _candidates = [];
    private (float Thirst, DateTimeOffset At)? _lastValid;
    private DateTimeOffset? _confirmedAt;
    private DateTimeOffset _notBefore = DateTimeOffset.MinValue;

    private sealed class Candidate(DateTimeOffset at, float? baseline)
    {
        public DateTimeOffset At { get; } = at;
        public float? Baseline { get; set; } = baseline;
    }

    /// <summary>Time of the latest confirmed drink, or null.</summary>
    internal DateTimeOffset? ConfirmedAt { get { lock (_gate) return _confirmedAt; } }
    /// <summary>The (confirmed, lift-off) pair that qualified; set once.</summary>
    internal (DateTimeOffset ConfirmedAt, DateTimeOffset LiftoffAt)? Qualified { get; private set; }

    /// <summary>A listed drink reached the hand. Unlisted classes are ignored.</summary>
    internal void Pickup(string? itemClass, DateTimeOffset at)
    {
        if (!LastDrinkPolicy.IsDrink(itemClass)) return;
        lock (_gate)
        {
            // The log is read a little later than it is written: a drink taken before
            // the switch was turned back on can still arrive afterwards.
            if (at < _notBefore) return;
            float? baseline = _lastValid is { } last && at - last.At >= TimeSpan.Zero &&
                at - last.At <= LastDrinkPolicy.BaselineMaxAge ? last.Thirst : null;
            _candidates.Add(new(at, baseline));
            if (_candidates.Count > MaximumCandidates) _candidates.RemoveAt(0);
        }
    }

    /// <summary>One gauge reading. <paramref name="valid"/> is false when the source has no fresh data.</summary>
    internal void Sample(bool valid, float thirst, DateTimeOffset at)
    {
        lock (_gate)
        {
            _candidates.RemoveAll(c => at - c.At > LastDrinkPolicy.ConfirmWindow);
            if (!valid || float.IsNaN(thirst)) return;
            _lastValid = (thirst, at);
            foreach (var candidate in _candidates.ToArray())
            {
                if (at < candidate.At) continue;
                if (candidate.Baseline is not { } baseline) { candidate.Baseline = thirst; continue; }
                if (thirst - baseline < LastDrinkPolicy.MinimumThirstRise) continue;
                _confirmedAt = at;
                _candidates.Remove(candidate);
                // A drink confirms all earlier candidates it explains: one sip is one drink.
                _candidates.RemoveAll(c => c.At <= candidate.At);
            }
        }
    }

    /// <summary>A pilot lift-off. Returns true exactly once, when it follows a confirmed drink within ten minutes.</summary>
    internal bool Liftoff(DateTimeOffset at)
    {
        lock (_gate)
        {
            if (Qualified is not null || _confirmedAt is not { } confirmed || !LastDrinkPolicy.Qualifies(confirmed, at))
                return false;
            Qualified = (confirmed, at);
            return true;
        }
    }

    /// <summary>The telemetry switch moved: forget everything, and ignore drinks taken before <paramref name="now"/>.</summary>
    internal void Restart(DateTimeOffset now)
    {
        lock (_gate) { Reset(); _notBefore = now; }
    }

    internal void Reset()
    {
        lock (_gate)
        {
            _candidates.Clear(); _lastValid = null; _confirmedAt = null; Qualified = null;
        }
    }
}
