using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static partial class GlobalQuietTests
{
    public static Task OverlappingOccurrences()
    {
        using var fixture = new Fixture();
        using (var runtime = fixture.Start())
        {
            runtime.SaveSettings(new("hours1"), [Day, new("second", "10:00", "12:00", [1, 2])], false, 0);
            Equal(true, runtime.IsQuiet);
            Equal(false, runtime.TurnOff().Current.Active);
            Equal(false, runtime.TurnOff().Current.Active);
        }
        using var restarted = fixture.Start();
        Equal(false, restarted.IsQuiet);
        fixture.Time.Utc = Monday.AddDays(1);
        Equal(Monday.AddHours(26), restarted.Current.UntilUtc);
        restarted.TurnOn();
        var json = File.ReadAllText(Directory.GetFiles(fixture.Root).Single());
        Equal(true, json.Contains("\"skippedOccurrences\":[]", StringComparison.Ordinal));
        return Task.CompletedTask;
    }

    public static async Task AccountSummaryIsolation()
    {
        using var fixture = new Fixture();
        var generation = 1L;
        using var runtime = new GlobalQuietRuntime(fixture.Store, fixture.Time, TimeZoneInfo.Utc, () => generation);
        var sink = new SummarySink();
        using var notifications = new NotificationSettingsBridgeDispatcher(fixture.Root, () => generation,
            desktop: sink, desktopSuppressionReason: () => "", tradeSuppressionReason: () => "");
        notifications.MigrateWindowsCardsOn073(new(fixture.Root));
        var reports = new List<GlobalQuietSummarySnapshot>();
        runtime.SummaryReady += reports.Add;

        void HoldA()
        {
            runtime.Admit(QuietKind.CardDirect);
            runtime.Admit(QuietKind.CardCommunity);
        }

        runtime.TurnOn(new("untilOff"));
        HoldA();
        generation = 2;
        runtime.TurnOff();
        Equal(0, reports.Count);

        generation = 3;
        runtime.TurnOn(new("untilOff"));
        HoldA();
        generation = 4;
        runtime.Admit(QuietKind.CardDirect);
        runtime.TurnOff();
        var report = reports.Single();
        Equal(new KeyValuePair<GlobalQuietSummaryKind, int>(GlobalQuietSummaryKind.Direct, 1), report.Counts.Single());
        await notifications.PresentGlobalQuietSummaryAsync(report);
        Equal(1, sink.Notices.Count);

        runtime.TurnOn(new("untilOff"));
        runtime.Admit(QuietKind.CardDirect);
        generation = 5;
        runtime.ResetSummaryForSession();
        HoldA();
        generation = 6;
        runtime.ResetSummaryForSession();
        runtime.TurnOff();
        Equal(1, reports.Count);
        Equal(false, sink.Notices.Single().IsCurrent());
        await notifications.PresentGlobalQuietSummaryAsync(report);
        Equal(1, sink.Notices.Count);

        runtime.TurnOn(new("untilOff"));
        HoldA();
        runtime.Changed += _ => generation++;
        runtime.TurnOff();
        Equal(1, reports.Count);
    }

    public static Task SleepAcrossScheduleGap()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        var reports = new List<GlobalQuietSummarySnapshot>();
        runtime.SummaryReady += reports.Add;
        runtime.SaveSettings(new("hours1"), [Day, new("adjacent", "11:00", "11:30", [1]),
            new("second", "12:00", "13:00", [1])], false, 0);
        runtime.Admit(QuietKind.CardDirect);
        fixture.Time.Utc = Monday.AddMinutes(75);
        Equal(true, runtime.IsQuiet);
        Equal(0, reports.Count);
        fixture.Time.Utc = Monday.AddMinutes(150);
        Equal(QuietAdmission.Hold, runtime.Admit(QuietKind.CardCommunity));
        Equal(GlobalQuietSummaryKind.Direct, reports.Single().Counts.Single().Key);
        runtime.TurnOff();
        Equal(GlobalQuietSummaryKind.Community, reports[1].Counts.Single().Key);
        return Task.CompletedTask;
    }

    public static async Task QueuedSummarySurvivesFullscreen()
    {
        using var fixture = new Fixture();
        using var runtime = new GlobalQuietRuntime(fixture.Store, fixture.Time, TimeZoneInfo.Utc, () => 1);
        var sink = new SummarySink();
        using var notifications = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1,
            desktop: sink, desktopSuppressionReason: () => "", tradeSuppressionReason: () => "");
        notifications.MigrateWindowsCardsOn073(new(fixture.Root));
        Task presentation = Task.CompletedTask;
        runtime.SummaryReady += report => presentation = notifications.PresentGlobalQuietSummaryAsync(report);
        runtime.TurnOn(new("untilOff"));
        runtime.Admit(QuietKind.CardDirect);
        runtime.TurnOff();
        await presentation;

        var queue = new Queue<DesktopNotification>(sink.Notices);
        var shown = 0;
        var fullscreen = true;
        var suppressAtShow = true;
        Task Drain() => DesktopNotificationQueue.DrainAsync(queue, () => true, _ => !fullscreen,
            () => "fullscreen", (_, defer) =>
            {
                if (suppressAtShow) defer!();
                else shown++;
                return Task.CompletedTask;
            });

        await Drain();
        Equal(0, shown);
        Equal(1, queue.Count);
        fullscreen = false;
        await Drain();
        Equal(0, shown);
        Equal(1, queue.Count);
        suppressAtShow = false;
        await Drain();
        await Drain();
        Equal(1, shown);
        Equal(0, queue.Count);
    }

    public static Task DisposeDuringChanged()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        runtime.TurnOn(new("untilOff"));
        runtime.Admit(QuietKind.CardDirect);
        var laterChanged = 0;
        var summaries = 0;
        runtime.Changed += _ => runtime.Dispose();
        runtime.Changed += _ => laterChanged++;
        runtime.SummaryReady += _ => summaries++;
        runtime.TurnOff();
        Equal(0, summaries);
        Equal(0, laterChanged);
        return Task.CompletedTask;
    }

    public static Task AdmitRefreshesWallClock()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        runtime.SaveSettings(new("hours1"), [Day with { Start = "10:01" }], false, 0);
        fixture.Time.Utc = Monday.AddMinutes(1);
        Equal(QuietAdmission.Hold, runtime.Admit(QuietKind.CardDirect));
        fixture.Time.Utc = Monday.AddHours(1);
        Equal(QuietAdmission.Allow, runtime.Admit(QuietKind.CardDirect));
        return Task.CompletedTask;
    }

    public static Task NativeHostCapabilities()
    {
        var program = ReadProductionSource("NativeHost.Program.cs");
        Equal(true, System.Text.RegularExpressions.Regex.IsMatch(program,
            @"(?m)^\s*StarBridge\.NativeHost\.NativeHostCapabilities\.Compose\s*\("));
        var capabilities = StarBridge.NativeHost.NativeHostCapabilities.Compose([], []);
        string[] names = ["notificationDnd.read", "notificationDnd.turnOn", "notificationDnd.turnOff", "notificationDnd.save"];
        foreach (var name in names)
            Equal(1, capabilities.Count(capability => capability == name));
        return Task.CompletedTask;
    }

    private static string ReadProductionSource(string name)
    {
        using var source = typeof(GlobalQuietTests).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidOperationException($"Missing production source: {name}");
        using var reader = new StreamReader(source);
        return reader.ReadToEnd();
    }
}
