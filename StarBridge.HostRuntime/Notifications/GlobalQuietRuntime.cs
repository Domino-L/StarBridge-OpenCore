namespace StarBridge.HostRuntime.Notifications;

public enum QuietKind
{
    Sound, CardDirect, CardFriendRequest, CardRoom, CardCommunity, CardTrade, CardActivity,
    CardPresence, ContinuousPlay, ExecHangar, GameIdentity, StartupHint, Achievement,
    RallyBanner, RallyHotkeys, RallySound, OverlayRoom, OverlayDirect, OverlayChat,
    OverlayMemberActivity, OverlayDirectBadge, OwnGameEvent, TaskbarFlash, TaskbarBadge,
    TrayBalloon, InAppNotice, MenuNotice, StartupPrompt
}

public enum QuietAdmission { Allow, Drop, Hold }

public sealed record GlobalQuietSnapshot(GlobalQuietState State, GlobalQuietEvaluation Current)
{
    public long Activation { get; init; }
}

public sealed class GlobalQuietRuntime : IDisposable
{
    private readonly object _gate = new();
    private readonly object _publicationGate = new();
    private readonly GlobalQuietStore _store;
    private readonly TimeProvider _time;
    private readonly TimeZoneInfo? _timeZone;
    private readonly Func<long> _generation;
    private readonly ITimer _timer;
    private readonly GlobalQuietSummary _summary = new();
    private long _summaryGeneration;
    private readonly Queue<(GlobalQuietSnapshot Changed, GlobalQuietSummarySnapshot? Summary)> _updates = new();
    private GlobalQuietState _state;
    private GlobalQuietSnapshot _snapshot;
    private bool _publishing;
    private bool _disposed;
    private readonly GlobalQuietState _startupState;
    private readonly Clock _startupClock;
    private DateTimeOffset _quietSampleUtc;
    private readonly List<(DateTimeOffset Start, DateTimeOffset End)> _quietIntervals = [];

    public GlobalQuietRuntime(GlobalQuietStore store, TimeProvider? time = null, TimeZoneInfo? timeZone = null)
        : this(store, time, timeZone, static () => 0)
    {
    }

    public GlobalQuietRuntime(GlobalQuietStore store, TimeProvider? time, TimeZoneInfo? timeZone, Func<long> generation)
    {
        _store = store;
        _time = time ?? TimeProvider.System;
        _timeZone = timeZone;
        _generation = generation;
        _summaryGeneration = _generation();
        _state = store.Read();
        var clock = ReadClock();
        _startupClock = clock;
        _startupState = _state;
        _quietSampleUtc = clock.Utc;
        _snapshot = new(_state, GlobalQuiet.Evaluate(_state, clock.Local, clock.Utc, clock.ToUtc));
        _timer = _time.CreateTimer(_ => Refresh(), null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        ArmTimer(clock.Utc, _snapshot.Current.NextBoundaryUtc);
    }

    public event Action<GlobalQuietSnapshot>? Changed;
    public event Action<GlobalQuietSummarySnapshot>? SummaryReady;

    public GlobalQuietEvaluation Current => Refresh().Current;
    public bool IsQuiet => Current.Active;
    public bool RallyException => Refresh().State.RallyException;

    public GlobalQuietSnapshot Refresh()
    {
        GlobalQuietSnapshot result;
        lock (_gate)
        {
            if (_disposed)
                return _snapshot;
            result = RefreshLocked(ReadClock());
        }
        PublishUpdates();
        return result;
    }

    internal DateTimeOffset StartedAtUtc => _startupClock.Utc;

    internal TimeSpan QuietTimeBeforeStartup(DateTimeOffset from) =>
        MeasureQuietTime(_startupState, from, _startupClock);

    // The continuous-play sampler consumes completed intervals through this sample.
    internal (bool Active, TimeSpan Elapsed) ReadQuietClock(DateTimeOffset from, DateTimeOffset through)
    {
        (bool Active, TimeSpan Elapsed) result;
        lock (_gate)
        {
            if (!_disposed) RefreshLocked(ReadClock());
            var elapsed = TimeSpan.Zero;
            foreach (var interval in _quietIntervals)
            {
                var start = interval.Start > from ? interval.Start : from;
                var end = interval.End < through ? interval.End : through;
                if (start < end) elapsed += end - start;
            }
            _quietIntervals.RemoveAll(interval => interval.End <= through);
            result = (_snapshot.Current.Active, elapsed);
        }
        PublishUpdates();
        return result;
    }

    public QuietAdmission Peek(QuietKind kind) => AdmissionFor(Refresh(), kind);

    public bool AllowsDeferredDelivery(QuietKind kind, long activation)
    {
        var snapshot = Refresh();
        return snapshot.Activation == activation && AdmissionFor(snapshot, kind) == QuietAdmission.Allow;
    }

    public QuietAdmission Admit(QuietKind kind, string? rallyId = null, DateTimeOffset? rallyUntilUtc = null,
        long? observedGeneration = null) => Admit(kind, rallyId, rallyUntilUtc, 1, observedGeneration);

    internal QuietAdmission Admit(QuietKind kind, int count) => Admit(kind, null, null, count, null);

    private QuietAdmission Admit(QuietKind kind, string? rallyId, DateTimeOffset? rallyUntilUtc, int count,
        long? observedGeneration)
    {
        var generation = observedGeneration ?? _generation();
        QuietAdmission admission;
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            var snapshot = RefreshLocked(ReadClock());
            var currentGeneration = _generation();
            admission = observedGeneration.HasValue && generation != currentGeneration
                ? QuietAdmission.Drop : AdmissionFor(snapshot, kind);
            if (admission == QuietAdmission.Hold && generation >= 0 && generation == currentGeneration)
            {
                ResetSummaryLocked(generation);
                _summary.Hold(kind, rallyId, rallyUntilUtc, count);
            }
        }
        PublishUpdates();
        return admission;
    }

    private static QuietAdmission AdmissionFor(GlobalQuietSnapshot snapshot, QuietKind kind) =>
        !snapshot.Current.Active ? QuietAdmission.Allow : kind switch
        {
                QuietKind.OwnGameEvent => QuietAdmission.Allow,
                QuietKind.RallyBanner or QuietKind.RallyHotkeys =>
                    snapshot.State.RallyException ? QuietAdmission.Allow : QuietAdmission.Hold,
                QuietKind.CardDirect or QuietKind.CardFriendRequest or QuietKind.CardRoom or QuietKind.CardCommunity
                    or QuietKind.CardTrade or QuietKind.CardActivity or QuietKind.ExecHangar or QuietKind.GameIdentity
                    or QuietKind.Achievement or QuietKind.StartupPrompt => QuietAdmission.Hold,
                _ => QuietAdmission.Drop
        };

    internal void ResetSummaryForSession()
    {
        lock (_gate)
            ResetSummaryLocked(_generation());
    }

    private void ResetSummaryLocked(long generation)
    {
        if (_summaryGeneration == generation)
            return;
        _summary.Clear();
        _summaryGeneration = generation;
    }

    public GlobalQuietSnapshot TurnOn(GlobalQuietDuration? duration = null) =>
        Update(null, (state, clock) => GlobalQuiet.TurnOn(state, duration, clock.Local, clock.Utc, clock.ToUtc))!;

    public GlobalQuietSnapshot TurnOff() =>
        Update(null, (state, clock) => GlobalQuiet.TurnOff(state, clock.Local, clock.Utc, clock.ToUtc))!;

    public GlobalQuietSnapshot? SaveSettings(GlobalQuietDuration defaultDuration,
        IReadOnlyList<GlobalQuietSchedule> schedules, bool rallyException, long expectedRevision)
    {
        if (expectedRevision < 0 || !GlobalQuiet.ValidSettings(defaultDuration, schedules))
            throw new ArgumentException("Invalid global quiet settings.");
        return Update(expectedRevision, (state, _) => state with
        {
            DefaultDuration = defaultDuration, Schedules = schedules, RallyException = rallyException
        });
    }

    private GlobalQuietSnapshot? Update(long? revision, Func<GlobalQuietState, Clock, GlobalQuietState> change)
    {
        try
        {
            lock (_gate)
            {
                ObjectDisposedException.ThrowIf(_disposed, this);
                var clock = ReadClock();
                // Close a quiet period that ended while the timer was delayed before applying a new setting.
                RefreshLocked(clock);
                var saved = _store.Update(revision, state => change(state, clock), clock.Utc);
                if (saved is null)
                    return null;
                _state = saved;
                return RefreshLocked(ReadClock());
            }
        }
        finally
        {
            PublishUpdates();
        }
    }

    private GlobalQuietSnapshot RefreshLocked(Clock clock)
    {
        var previous = _snapshot;
        var elapsed = AccumulateQuietTime(previous, clock);
        var evaluation = GlobalQuiet.Evaluate(_state, clock.Local, clock.Utc, clock.ToUtc);
        var crossedGap = previous.Current.Active && (!evaluation.Active || CrossedQuietGap(previous, clock));
        var activated = previous.Current.Active
            ? evaluation.Active && crossedGap : evaluation.Active || elapsed > TimeSpan.Zero;
        _snapshot = new(_state, evaluation) { Activation = previous.Activation + (activated ? 1 : 0) };
        ArmTimer(clock.Utc, evaluation.NextBoundaryUtc);
        var generation = _generation();
        ResetSummaryLocked(generation);
        var summary = crossedGap ? _summary.Take(generation) : null;
        if (activated || previous.Current != evaluation || previous.State.Revision != _state.Revision || summary is not null)
        {
            _updates.Enqueue((_snapshot, summary));
        }
        return _snapshot;
    }

    private TimeSpan AccumulateQuietTime(GlobalQuietSnapshot previous, Clock clock)
    {
        var cursor = _quietSampleUtc;
        _quietSampleUtc = clock.Utc;
        return MeasureQuietTime(previous.State, cursor, clock, previous.Current, RecordQuietInterval);
    }

    private void RecordQuietInterval(DateTimeOffset start, DateTimeOffset end)
    {
        if (_quietIntervals.Count != 0 && _quietIntervals[^1].End == start)
            _quietIntervals[^1] = (_quietIntervals[^1].Start, end);
        else
            _quietIntervals.Add((start, end));
    }

    private static TimeSpan MeasureQuietTime(GlobalQuietState state, DateTimeOffset cursor, Clock clock,
        GlobalQuietEvaluation? initial = null, Action<DateTimeOffset, DateTimeOffset>? record = null)
    {
        var elapsed = TimeSpan.Zero;
        while (cursor < clock.Utc)
        {
            var futureManual = state.Manual is { } manual && cursor < manual.StartedAtUtc ? manual : null;
            var evaluation = initial ?? GlobalQuiet.Evaluate(futureManual is null ? state : state with { Manual = null },
                TimeZoneInfo.ConvertTime(cursor, clock.Zone), cursor, clock.ToUtc);
            var end = evaluation.NextBoundaryUtc is { } boundary && boundary < clock.Utc ? boundary : clock.Utc;
            if (futureManual is { } upcoming && upcoming.StartedAtUtc < end) end = upcoming.StartedAtUtc;
            if (end <= cursor) break;
            if (evaluation.Active)
            {
                elapsed += end - cursor;
                record?.Invoke(cursor, end);
            }
            cursor = end;
            initial = null;
        }
        return elapsed;
    }

    private bool CrossedQuietGap(GlobalQuietSnapshot previous, Clock clock)
    {
        // Until-off cannot contain a gap. A finite manual period guarantees coverage up to its deadline.
        if (previous.State.Manual is { UntilUtc: null })
            return false;
        var boundary = previous.Current.NextBoundaryUtc;
        if (previous.State.Manual?.UntilUtc is { } manualEnd && (boundary is null || manualEnd > boundary))
            boundary = manualEnd;
        while (boundary is { } crossed && crossed <= clock.Utc)
        {
            var atBoundary = GlobalQuiet.Evaluate(previous.State,
                TimeZoneInfo.ConvertTime(crossed, clock.Zone), crossed, clock.ToUtc);
            if (!atBoundary.Active)
                return true;
            boundary = atBoundary.NextBoundaryUtc;
        }
        return false;
    }

    private void ArmTimer(DateTimeOffset nowUtc, DateTimeOffset? boundary) =>
        _timer.Change(boundary is { } next ? next - nowUtc : Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);

    private Clock ReadClock()
    {
        var utc = _time.GetUtcNow().ToUniversalTime();
        var zone = _timeZone ?? TimeZoneInfo.Local;
        return new(utc, TimeZoneInfo.ConvertTime(utc, zone), zone, local => LocalToUtc(local, zone));
    }

    private static DateTimeOffset LocalToUtc(DateTime local, TimeZoneInfo zone)
    {
        // Use the first valid wall time after a spring gap and the first occurrence in a fall fold.
        while (zone.IsInvalidTime(local))
            local = local.AddMinutes(1);
        var offset = zone.IsAmbiguousTime(local) ? zone.GetAmbiguousTimeOffsets(local).Max() : zone.GetUtcOffset(local);
        return new DateTimeOffset(local, offset).ToUniversalTime();
    }

    // Drain in commit order while keeping subscribers outside the runtime lock.
    private void PublishUpdates()
    {
        lock (_gate)
        {
            if (_publishing || _updates.Count == 0)
                return;
            _publishing = true;
        }

        while (true)
        {
            (GlobalQuietSnapshot Changed, GlobalQuietSummarySnapshot? Summary) update;
            lock (_gate)
            {
                if (!_updates.TryDequeue(out update))
                {
                    _publishing = false;
                    return;
                }
            }
            Notify(Changed, update.Changed);
            if (update.Summary is { } summary)
                Notify(SummaryReady, summary, () => summary.Generation == _generation());
        }
    }

    private void Notify<T>(Action<T>? handlers, T value, Func<bool>? current = null)
    {
        if (handlers is null)
            return;
        foreach (Action<T> handler in handlers.GetInvocationList())
        {
            lock (_publicationGate)
            {
                if (_disposed || current?.Invoke() == false)
                    return;
                try { handler(value); }
                catch (Exception error)
                {
                    System.Diagnostics.Trace.TraceWarning("Global quiet observer failed ({0}).", error.GetType().Name);
                }
            }
        }
    }

    public void Dispose()
    {
        lock (_publicationGate)
        lock (_gate)
        {
            if (_disposed)
                return;
            _disposed = true;
            _timer.Dispose();
            _updates.Clear();
        }
    }

    private readonly record struct Clock(DateTimeOffset Utc, DateTimeOffset Local, TimeZoneInfo Zone,
        Func<DateTime, DateTimeOffset> ToUtc);
}
