using System.Globalization;
using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Notifications;

public sealed record GlobalQuietDuration(
    [property: JsonRequired] string Kind,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? Minutes = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Time = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Day = null)
{
    internal bool IsValid => Kind switch
    {
        "hours1" or "hours2" or "tomorrow8" or "untilOff" => Minutes is null && Time is null && Day is null,
        "minutes" => Minutes is >= 1 and <= 1440 && Time is null && Day is null,
        "until" => Minutes is null && GlobalQuiet.TryTime(Time, out _) && Day is "today" or "tomorrow",
        _ => false
    };
}

public sealed record GlobalQuietSchedule(
    [property: JsonRequired] string Id,
    [property: JsonRequired] string Start,
    [property: JsonRequired] string End,
    [property: JsonRequired] IReadOnlyList<int> Days)
{
    internal bool IsValid => !string.IsNullOrWhiteSpace(Id)
        && GlobalQuiet.TryTime(Start, out _) && GlobalQuiet.TryTime(End, out _)
        && Days is { Count: >= 1 and <= 7 }
        && Days.All(day => day is >= 1 and <= 7) && Days.Distinct().Count() == Days.Count;
}

public sealed record GlobalQuietManual(
    [property: JsonRequired] DateTimeOffset StartedAtUtc,
    [property: JsonRequired] DateTimeOffset? UntilUtc);

public sealed record GlobalQuietSkippedOccurrence(
    [property: JsonRequired] string ScheduleId,
    [property: JsonRequired] DateTimeOffset EndUtc);

public sealed record GlobalQuietState(
    [property: JsonRequired] int SchemaVersion,
    [property: JsonRequired] long Revision,
    [property: JsonRequired] GlobalQuietManual? Manual,
    [property: JsonRequired] IReadOnlyList<GlobalQuietSchedule> Schedules,
    [property: JsonRequired] GlobalQuietDuration DefaultDuration,
    [property: JsonRequired] bool RallyException)
{
    public static GlobalQuietState Default { get; } = new(1, 0, null,
        Array.Empty<GlobalQuietSchedule>(), new("hours1"), false);

    public IReadOnlyList<GlobalQuietSkippedOccurrence> SkippedOccurrences { get; init; } = [];

    internal bool IsValid => SchemaVersion == 1 && Revision >= 0
        && (Manual?.UntilUtc is not { } end || end > Manual.StartedAtUtc)
        && SkippedOccurrences is not null
        && SkippedOccurrences.All(occurrence => !string.IsNullOrWhiteSpace(occurrence?.ScheduleId))
        && GlobalQuiet.ValidSettings(DefaultDuration, Schedules);

    internal GlobalQuietState Freeze() => this with
    {
        Schedules = Array.AsReadOnly(Schedules.Select(schedule => schedule with
        {
            Days = Array.AsReadOnly(schedule.Days.ToArray())
        }).ToArray()),
        SkippedOccurrences = Array.AsReadOnly(SkippedOccurrences.ToArray())
    };
}

public sealed record GlobalQuietEvaluation(bool Active, string Reason, DateTimeOffset? UntilUtc,
    DateTimeOffset? NextBoundaryUtc);

public static class GlobalQuiet
{
    // A caller supplying only a local offset gets fixed-offset evaluation.
    // The host supplies conversion for the time zone's rules at each boundary.
    public static GlobalQuietEvaluation Evaluate(GlobalQuietState state, DateTimeOffset nowLocal,
        DateTimeOffset nowUtc) =>
        Evaluate(state, nowLocal, nowUtc, time => new DateTimeOffset(time, nowLocal.Offset).ToUniversalTime());

    public static GlobalQuietEvaluation Evaluate(GlobalQuietState state, DateTimeOffset nowLocal,
        DateTimeOffset nowUtc, Func<DateTime, DateTimeOffset> toUtc)
    {
        var manualEnd = state.Manual?.UntilUtc;
        var manualActive = state.Manual is not null && (manualEnd is null || nowUtc < manualEnd);
        DateTimeOffset? scheduleEnd = null;
        DateTimeOffset? next = null;
        var horizon = nowUtc.AddDays(8);

        void Consider(DateTimeOffset boundary)
        {
            if (boundary > nowUtc && boundary <= horizon && (next is null || boundary < next))
                next = boundary;
        }

        if (manualEnd is { } deadline)
            Consider(deadline);

        foreach (var (start, occurrence) in Occurrences(state, nowLocal, toUtc, 9))
        {
            if (state.SkippedOccurrences.Contains(occurrence))
                continue;
            var end = occurrence.EndUtc;
            Consider(start);
            Consider(end);
            if (start <= nowUtc && nowUtc < end && (scheduleEnd is null || end > scheduleEnd))
                scheduleEnd = end;
        }

        var until = manualActive
            ? (manualEnd is null || scheduleEnd is null || manualEnd >= scheduleEnd ? manualEnd : scheduleEnd)
            : scheduleEnd;
        return new(manualActive || scheduleEnd is not null,
            manualActive ? "manual" : scheduleEnd is not null ? "schedule" : "none", until, next);
    }

    private static IEnumerable<(DateTimeOffset Start, GlobalQuietSkippedOccurrence Occurrence)> Occurrences(
        GlobalQuietState state, DateTimeOffset nowLocal, Func<DateTime, DateTimeOffset> toUtc, int lastDay)
    {
        // Yesterday covers overnight occurrences. Evaluation also scans future boundaries.
        for (var offset = -1; offset <= lastDay; offset++)
        {
            var date = nowLocal.Date.AddDays(offset);
            var weekday = ((int)date.DayOfWeek + 6) % 7 + 1;
            foreach (var schedule in state.Schedules)
            {
                if (!schedule.Days.Contains(weekday))
                    continue;

                TryTime(schedule.Start, out var startTime);
                TryTime(schedule.End, out var endTime);
                var start = toUtc(date.Add(startTime.ToTimeSpan()));
                var endDate = endTime <= startTime ? date.AddDays(1) : date;
                var end = toUtc(endDate.Add(endTime.ToTimeSpan()));
                if (end > start)
                    yield return (start, new(schedule.Id, end));
            }
        }
    }

    internal static GlobalQuietState TurnOn(GlobalQuietState state, GlobalQuietDuration? requested,
        DateTimeOffset nowLocal, DateTimeOffset nowUtc, Func<DateTime, DateTimeOffset> toUtc)
    {
        var duration = requested ?? state.DefaultDuration;
        if (!duration.IsValid)
            throw new ArgumentException("Invalid quiet duration.");

        var until = duration.Kind switch
        {
            "hours1" => nowUtc.AddHours(1),
            "hours2" => nowUtc.AddHours(2),
            "tomorrow8" => toUtc(nowLocal.Date.AddDays(1).AddHours(8)),
            "minutes" => nowUtc.AddMinutes(duration.Minutes!.Value),
            "until" => toUtc(nowLocal.Date.AddDays(duration.Day == "tomorrow" ? 1 : 0)
                .Add(TimeOnly.ParseExact(duration.Time!, "HH:mm", CultureInfo.InvariantCulture).ToTimeSpan())),
            _ => (DateTimeOffset?)null
        };
        if (until <= nowUtc)
            throw new ArgumentException("The quiet deadline must be in the future.");

        return state with { Manual = new(nowUtc, until) };
    }

    internal static GlobalQuietState TurnOff(GlobalQuietState state, DateTimeOffset nowLocal,
        DateTimeOffset nowUtc, Func<DateTime, DateTimeOffset> toUtc)
    {
        var active = Occurrences(state, nowLocal, toUtc, 0)
            .Where(item => item.Start <= nowUtc && nowUtc < item.Occurrence.EndUtc)
            .Select(item => item.Occurrence);
        return state with { Manual = null, SkippedOccurrences = state.SkippedOccurrences.Union(active).ToArray() };
    }

    internal static bool ValidSettings(GlobalQuietDuration? duration, IReadOnlyList<GlobalQuietSchedule>? schedules) =>
        duration?.IsValid == true && schedules is { Count: <= 8 }
        && schedules.All(schedule => schedule?.IsValid == true)
        && schedules.Select(schedule => schedule.Id).Distinct(StringComparer.Ordinal).Count() == schedules.Count;

    internal static bool TryTime(string? value, out TimeOnly time) =>
        TimeOnly.TryParseExact(value, "HH:mm", CultureInfo.InvariantCulture, DateTimeStyles.None, out time);
}
