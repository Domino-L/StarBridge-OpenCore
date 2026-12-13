using System.Text.Json;
using StarBridge.HostRuntime.Notifications;

internal static partial class GlobalQuietTests
{
    private static readonly DateTimeOffset Monday = new(2026, 11, 23, 10, 0, 0, TimeSpan.Zero);
    private static readonly GlobalQuietSchedule Day = new("day", "09:00", "11:00", [1, 2]);

    public static Task Evaluate()
    {
        var state = GlobalQuietState.Default;
        Check(false, "none", null, null, state, Monday);
        var deadline = Monday.AddMinutes(40);
        var manual = state with { Manual = new(Monday, deadline) };
        Check(true, "manual", deadline, deadline, manual, Monday);
        Check(false, "none", null, null, manual, deadline);
        Check(true, "manual", null, null, state with { Manual = new(Monday, null) }, Monday);

        var scheduled = state with { Schedules = [Day] };
        Check(false, "none", null, Monday.AddHours(-1), scheduled, Monday.AddHours(-2));
        Check(true, "schedule", Monday.AddHours(1), Monday.AddHours(1), scheduled, Monday);
        var overnight = state with { Schedules = [new("night", "23:00", "08:00", [1])] };
        Check(true, "schedule", Monday.AddHours(22), Monday.AddHours(22), overnight, Monday.AddHours(16));
        Equal(false, At(overnight, Monday.AddHours(40)).Active);

        var overlapping = scheduled with { Schedules = [Day, new("longer", "10:00", "12:00", [1])] };
        Check(true, "schedule", Monday.AddHours(2), Monday.AddHours(1), overlapping, Monday);
        Check(true, "manual", Monday.AddHours(2), deadline, overlapping with { Manual = manual.Manual }, Monday);
        Check(true, "manual", Monday.AddHours(3), Monday.AddHours(1),
            overlapping with { Manual = new(Monday, Monday.AddHours(3)) }, Monday);
        Check(true, "manual", null, Monday.AddHours(1), overlapping with { Manual = new(Monday, null) }, Monday);
        var skipped = scheduled with { SkippedOccurrences = [new(Day.Id, Monday.AddHours(1))] };
        Check(false, "none", null, Monday.AddHours(23), skipped, Monday);
        Check(true, "schedule", Monday.AddHours(25), Monday.AddHours(25), skipped, Monday.AddDays(1));
        Check(true, "manual", Monday.AddDays(9), null,
            state with { Manual = new(Monday, Monday.AddDays(9)) }, Monday);
        var fixedOffset = Monday.ToOffset(TimeSpan.FromHours(2));
        Equal(true, GlobalQuiet.Evaluate(state with { Schedules = [new("local", "12:00", "13:00", [1])] },
            fixedOffset, Monday).Active);
        return Task.CompletedTask;
    }

    public static Task Operations()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        (GlobalQuietDuration? Duration, DateTimeOffset? Until)[] durations =
        [
            (null, Monday.AddHours(1)),
            (new("hours1"), Monday.AddHours(1)),
            (new("hours2"), Monday.AddHours(2)),
            (new("tomorrow8"), Monday.AddHours(22)),
            (new("untilOff"), null),
            (new("minutes", 17), Monday.AddMinutes(17)),
            (new("until", Time: "10:01", Day: "today"), Monday.AddMinutes(1)),
            (new("until", Time: "09:30", Day: "tomorrow"), Monday.AddHours(23.5))
        ];
        foreach (var (duration, until) in durations)
            Equal(new GlobalQuietManual(Monday, until), runtime.TurnOn(duration).State.Manual);
        var revision = runtime.Refresh().State.Revision;
        Reject(() => runtime.TurnOn(new("until", Time: "09:59", Day: "today")));
        Reject(() => runtime.TurnOn(new("until", Time: "10:00", Day: "today")));
        foreach (var minutes in new[] { 0, 1441 })
            Reject(() => runtime.SaveSettings(new("minutes", minutes), [], false, revision));
        Reject(() => runtime.SaveSettings(new("until", Time: "24:00", Day: "tomorrow"), [], false, revision));
        Reject(() => runtime.SaveSettings(new("hours1"), [Day with { Start = "9:00" }], false, revision));
        Reject(() => runtime.SaveSettings(new("hours1"), [Day with { Days = [0, 8] }], false, revision));
        Reject(() => runtime.SaveSettings(new("hours1"), [Day with { Days = [] }], false, revision));
        Reject(() => runtime.SaveSettings(new("hours1"), [Day, Day], false, revision));
        Reject(() => runtime.SaveSettings(new("hours1"),
            Enumerable.Range(0, 9).Select(i => Day with { Id = i.ToString() }).ToArray(), false, revision));

        var saved = runtime.SaveSettings(new("minutes", 1440), [Day], true, revision)!;
        Equal(revision + 1, saved.State.Revision);
        Equal(Monday.AddHours(23.5), saved.State.Manual!.UntilUtc);
        Equal(true, saved.State.RallyException);
        Equal(null, runtime.SaveSettings(new("hours1"), [], false, revision));
        var off = runtime.TurnOff();
        Equal(null, off.State.Manual);
        Equal(new GlobalQuietSkippedOccurrence(Day.Id, Monday.AddHours(1)), off.State.SkippedOccurrences.Single());
        Equal(false, off.Current.Active);
        Equal(Monday.AddDays(1), runtime.TurnOn().State.Manual!.UntilUtc);
        runtime.TurnOff();
        fixture.Time.Utc = Monday.AddDays(1);
        Equal("schedule", runtime.Current.Reason);
        return Task.CompletedTask;
    }

    public static Task Store()
    {
        using var fixture = new Fixture();
        var store = fixture.Store;
        Equal(GlobalQuietState.Default, store.Read());
        var value = GlobalQuietState.Default with { Manual = new(Monday, null), Schedules = [Day], RallyException = true };
        var saved = store.Save(value, 0)!;
        var path = Directory.GetFiles(fixture.Root).Single();
        Equal("notification-dnd.v1.json", Path.GetFileName(path));
        var json = File.ReadAllText(path);
        Equal(json, JsonSerializer.Serialize(store.Read(), GlobalQuietStore.Json));
        File.WriteAllText(path, json.Replace("\"skippedOccurrences\":[]",
            "\"skippedUntilUtc\":\"2026-11-23T11:00:00Z\""));
        Equal(1L, store.Read().Revision);
        Equal(Day.Id, store.Read().Schedules.Single().Id);
        Equal(0, store.Read().SkippedOccurrences.Count);
        File.WriteAllText(path, json.Insert(1, "\"futureField\":{\"nested\":1},"));
        Equal(json, JsonSerializer.Serialize(store.Read(), GlobalQuietStore.Json));
        Equal(null, new GlobalQuietStore(fixture.Root).Save(value, 0));
        Equal(1L, saved.Revision);
        using (var first = fixture.Start())
            Equal(true, first.IsQuiet);
        using (var restarted = fixture.Start())
            Equal("manual", restarted.Current.Reason);
        foreach (var malformed in new[] { "{ broken", "{\"schemaVersion\":1}", json.Replace("\"09:00\"", "\"9:00\"") })
        {
            File.WriteAllText(path, malformed);
            Equal(GlobalQuietState.Default, store.Read());
            Equal(malformed, File.ReadAllText(path));
        }
        return Task.CompletedTask;
    }

    public static Task Runtime()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        var changes = new List<GlobalQuietSnapshot>();
        runtime.Changed += changes.Add;
        runtime.TurnOn(new("minutes", 2));
        Equal(1, changes.Count);
        fixture.Time.Advance(TimeSpan.FromMinutes(1));
        Equal(1, changes.Count);
        fixture.Time.Advance(TimeSpan.FromMinutes(1));
        Equal(2, changes.Count);
        Equal(false, changes[^1].Current.Active);

        runtime.TurnOn(new("minutes", 1));
        fixture.Time.Utc += TimeSpan.FromMinutes(5);
        Equal(false, runtime.IsQuiet);
        Equal(QuietAdmission.Allow, runtime.Admit(QuietKind.Sound));
        Equal(4, changes.Count);

        var zone = TimeZoneInfo.CreateCustomTimeZone("quiet-test", TimeSpan.FromHours(5), "quiet", "quiet");
        using var zoned = new GlobalQuietRuntime(fixture.Store, fixture.Time, zone);
        Equal(Monday.AddHours(17), zoned.TurnOn(new("tomorrow8")).Current.UntilUtc);
        return Task.CompletedTask;
    }

    public static Task Admission()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        Dictionary<QuietAdmission, QuietKind[]> table = new()
        {
            [QuietAdmission.Allow] = [QuietKind.OwnGameEvent],
            [QuietAdmission.Hold] = [QuietKind.CardDirect, QuietKind.CardFriendRequest, QuietKind.CardRoom,
                QuietKind.CardCommunity, QuietKind.CardTrade, QuietKind.CardActivity, QuietKind.ExecHangar,
                QuietKind.GameIdentity, QuietKind.Achievement, QuietKind.RallyBanner, QuietKind.RallyHotkeys,
                QuietKind.StartupPrompt],
            [QuietAdmission.Drop] = [QuietKind.Sound, QuietKind.CardPresence, QuietKind.ContinuousPlay,
                QuietKind.StartupHint, QuietKind.RallySound, QuietKind.OverlayRoom, QuietKind.OverlayDirect,
                QuietKind.OverlayChat, QuietKind.OverlayMemberActivity, QuietKind.OverlayDirectBadge, QuietKind.TaskbarFlash,
                QuietKind.TaskbarBadge, QuietKind.TrayBalloon, QuietKind.InAppNotice, QuietKind.MenuNotice]
        };
        Equal(Enum.GetValues<QuietKind>().Length, table.Values.SelectMany(kinds => kinds).Distinct().Count());
        foreach (var kind in Enum.GetValues<QuietKind>())
            Equal(QuietAdmission.Allow, runtime.Admit(kind));
        runtime.TurnOn(new("untilOff"));
        foreach (var (expected, kinds) in table)
            foreach (var kind in kinds)
                Equal(expected, runtime.Admit(kind));
        runtime.SaveSettings(new("hours1"), [], true, runtime.Refresh().State.Revision);
        foreach (var (expected, kinds) in table)
            foreach (var kind in kinds)
                Equal(kind is QuietKind.RallyBanner or QuietKind.RallyHotkeys ? QuietAdmission.Allow : expected,
                    runtime.Admit(kind));
        return Task.CompletedTask;
    }

    private static GlobalQuietEvaluation At(GlobalQuietState state, DateTimeOffset time) =>
        GlobalQuiet.Evaluate(state, time, time);

    private static void Check(bool active, string reason, DateTimeOffset? until, DateTimeOffset? next,
        GlobalQuietState state, DateTimeOffset time) =>
        Equal(new GlobalQuietEvaluation(active, reason, until, next), At(state, time));

    private static void Reject(Action invoke)
    {
        try { invoke(); }
        catch (ArgumentException) { return; }
        throw new InvalidOperationException("Expected invalid global quiet settings to be rejected.");
    }

    private static void Equal<T>(T expected, T actual)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"Expected {expected}, got {actual}.");
    }

    private sealed class Fixture : IDisposable
    {
        public string Root { get; } = Path.Combine(Path.GetTempPath(), "starbridge-quiet-" + Guid.NewGuid().ToString("N"));
        public Clock Time { get; } = new();
        public GlobalQuietStore Store => new(Root);
        public GlobalQuietRuntime Start() => new(Store, Time, TimeZoneInfo.Utc);

        public void Dispose()
        {
            if (Directory.Exists(Root))
                Directory.Delete(Root, recursive: true);
        }
    }

    private sealed class Clock : TimeProvider
    {
        private readonly List<TestTimer> _timers = new();
        public DateTimeOffset Utc { get; set; } = Monday;
        public override DateTimeOffset GetUtcNow() => Utc;
        public void Advance(TimeSpan duration)
        {
            Utc += duration;
            foreach (var timer in _timers.ToArray())
                timer.Tick();
        }

        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan due, TimeSpan period)
        {
            var timer = new TestTimer(this, callback, state);
            timer.Change(due, period);
            _timers.Add(timer);
            return timer;
        }

        private sealed class TestTimer(Clock clock, TimerCallback callback, object? state) : ITimer
        {
            private DateTimeOffset? _due;
            public bool Change(TimeSpan dueTime, TimeSpan period)
            {
                Equal(Timeout.InfiniteTimeSpan, period);
                _due = dueTime == Timeout.InfiniteTimeSpan ? null : clock.Utc + dueTime;
                return true;
            }

            public void Tick()
            {
                if (_due is not { } due || due > clock.Utc)
                    return;
                _due = null;
                callback(state);
            }

            public void Dispose() => clock._timers.Remove(this);
            public ValueTask DisposeAsync() { Dispose(); return ValueTask.CompletedTask; }
        }
    }
}
