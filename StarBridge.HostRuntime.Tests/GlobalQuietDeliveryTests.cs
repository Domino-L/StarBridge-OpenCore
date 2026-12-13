using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Reminders;

internal static partial class GlobalQuietDeliveryTests
{
    private static readonly DateTimeOffset Start = new(2026, 11, 23, 10, 0, 0, TimeSpan.Zero);

    public static Task PeekDoesNotCount()
    {
        using var fixture = new Fixture();
        var quiet = fixture.Quiet;
        var summaries = new List<GlobalQuietSummarySnapshot>();
        quiet.SummaryReady += summaries.Add;
        quiet.TurnOn(new("untilOff"));
        for (var i = 0; i < 5; i++)
        {
            Equal(QuietAdmission.Hold, quiet.Peek(QuietKind.CardDirect));
            Equal(QuietAdmission.Drop, quiet.Peek(QuietKind.OverlayDirect));
        }
        Equal(QuietAdmission.Hold, quiet.Admit(QuietKind.CardDirect));
        quiet.TurnOff();
        Equal(1, summaries.Single().Counts[GlobalQuietSummaryKind.Direct]);
        Equal(QuietAdmission.Allow, quiet.Peek(QuietKind.CardDirect));
        return Task.CompletedTask;
    }

    public static Task DesktopFallback()
    {
        using var fixture = new Fixture();
        var quiet = fixture.Quiet;
        var summaryCount = 0;
        quiet.SummaryReady += _ => summaryCount++;
        var generic = new DesktopNotification(Guid.NewGuid(), false, 1, 0, "sourceOnly", "topRight",
            "en-US", "dark", () => true);
        DesktopNotification[] notices =
        [
            generic,
            generic with { DirectMessage = new("", "", 1) },
            generic with { FriendRequests = 1 },
            generic with { Community = new("", "", "", false) },
            generic with { Trade = new("", "") },
            generic with { Reminder = new("", "", "") },
            generic with { Activity = new("", "", "", "") },
            generic with { ExecHangar = new(true, true, Start) },
            generic with { GameIdentityMismatch = true },
            generic with { GameStartupHint = new("F8", 1) },
            generic with { GlobalQuietSummaryGeneration = 0 }
        ];
        foreach (var notice in notices) Equal(true, notice.AllowsGlobalQuiet(quiet));
        quiet.TurnOn(new("untilOff"));
        foreach (var notice in notices)
        {
            Equal(false, notice.AllowsGlobalQuiet(quiet));
            Equal(false, notice.AllowsGlobalQuiet(quiet));
        }
        quiet.TurnOff();
        Equal(0, summaryCount);
        foreach (var notice in notices) Equal(true, notice.AllowsGlobalQuiet(quiet));
        return Task.CompletedTask;
    }

    public static async Task StartupHintDoesNotReplay()
    {
        using var fixture = new Fixture();
        var pid = 17;
        var sink = new DesktopSink();
        using var runtime = new GameStartupHintRuntime(
            () => new("running", pid, fixture.Time.Now), () => new("F8", () => true),
            sink, () => ("en-US", "dark", false), () => fixture.Time.Now, fixture.Quiet);
        fixture.Quiet.TurnOn(new("untilOff"));
        await runtime.TickAsync();
        await runtime.TickAsync();
        Equal(0, sink.Notices.Count);
        fixture.Quiet.TurnOff();
        await runtime.TickAsync();
        Equal(0, sink.Notices.Count);
        pid++;
        await runtime.TickAsync();
        Equal(pid, sink.Notices.Single().GameStartupHint!.ProcessId);
    }

    public static async Task ContinuousPlayPause()
    {
        using var fixture = new Fixture();
        var sink = new PlaySink();
        var store = new PlayStore();
        using var runtime = new ContinuousPlayReminderRuntime(store, () => new("running", Start),
            sink, fixture.Time, fixture.Quiet);
        await runtime.TickAsync();
        fixture.Time.Now = Start.AddMinutes(45);
        fixture.Quiet.TurnOn(new("untilOff"));
        fixture.Time.Now = Start.AddMinutes(75);
        await runtime.TickAsync();
        Equal(0, sink.Durations.Count);
        fixture.Time.Now = Start.AddMinutes(90);
        fixture.Quiet.TurnOff();
        await runtime.TickAsync();
        fixture.Time.Now = Start.AddMinutes(104);
        await runtime.TickAsync();
        Equal(0, sink.Durations.Count);
        fixture.Time.Now = Start.AddMinutes(105);
        await runtime.TickAsync();
        Equal(TimeSpan.FromHours(1), sink.Durations.Single());
    }

    public static async Task ContinuousPlayDoesNotExcludeQuietBeforeGameStart()
    {
        using var fixture = new Fixture();
        var sink = new PlaySink();
        var store = new PlayStore();
        var process = new PlayProcessObservation("stopped");
        using var runtime = new ContinuousPlayReminderRuntime(store, () => process, sink, fixture.Time, fixture.Quiet);

        fixture.Quiet.TurnOn(new("untilOff"));
        await runtime.TickAsync(); // 10:00
        fixture.Time.Now = Start.AddMinutes(2);
        fixture.Quiet.TurnOff(); // 10:02
        var gameStarted = Start.AddMinutes(3);
        process = new("running", gameStarted); // 10:03
        fixture.Time.Now = Start.AddMinutes(5);
        await runtime.TickAsync(); // 10:05

        Equal(TimeSpan.Zero, store.ReadState().QuietTime);
        Equal<DateTimeOffset?>(gameStarted.AddHours(1), store.ReadState().NextReminderAtUtc);
    }

    private static void Equal<T>(T expected, T actual)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"Expected {expected}, got {actual}.");
    }

    private sealed class Fixture : IDisposable
    {
        internal string Root { get; } = Path.Combine(Path.GetTempPath(), "starbridge-quiet-delivery-" + Guid.NewGuid().ToString("N"));
        internal Clock Time { get; } = new();
        internal GlobalQuietRuntime Quiet { get; }
        internal Fixture(Func<long>? generation = null) =>
            Quiet = new(new(Root), Time, TimeZoneInfo.Utc, generation ?? (static () => 0));
        public void Dispose()
        {
            Quiet.Dispose();
            if (Directory.Exists(Root)) Directory.Delete(Root, recursive: true);
        }
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now { get; set; } = Start;
        public override DateTimeOffset GetUtcNow() => Now;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => Now.UtcTicks;
    }

    private sealed class DesktopSink : IDesktopNotificationSink
    {
        internal List<DesktopNotification> Notices { get; } = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    private sealed class PlaySink : IContinuousPlayReminderSink
    {
        internal List<TimeSpan> Durations { get; } = [];
        public ValueTask<bool> TryQueueAsync(ContinuousPlayNotice notice, CancellationToken token)
        {
            Durations.Add(notice.Duration);
            return ValueTask.FromResult(notice.IsCurrent());
        }
    }

    private sealed class PlayStore : IContinuousPlayStore
    {
        private ContinuousPlayState _state = new();
        public ContinuousPlaySettings ReadSettings() => new(FirstReminderMinutes: 60);
        public ContinuousPlayState ReadState() => _state;
        public void SaveState(ContinuousPlayState state) => _state = state;
        public void SaveSettings(ContinuousPlaySettings settings) => throw new NotSupportedException();
    }
}
