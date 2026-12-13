using StarBridge.Desktop;
using StarBridge.HostRuntime.Notifications;

internal static partial class GlobalQuietTests
{
    public static async Task SummarySwitchBeforeShow()
    {
        using var queued = new SummaryWindowFixture();
        await queued.QueueSummary();
        queued.SwitchAccount();
        await queued.Drain();
        Equal(0, queued.ShowCalls);

        using var dequeued = new SummaryWindowFixture();
        await dequeued.QueueSummary();
        await dequeued.Drain(dequeued.SwitchAccount);
        Equal(0, dequeued.ShowCalls);
    }

    public static async Task CurrentSummaryShowsOnce()
    {
        using var fixture = new SummaryWindowFixture();
        await fixture.QueueSummary();
        await fixture.Drain();
        await fixture.Drain();
        Equal(1, fixture.ShowCalls);
        Equal(true, fixture.Visible);

        var desktop = ReadProductionSource("NativeDesktopNotificationRuntime.cs");
        Equal(true, desktop.Contains("DesktopNotificationPresentation.TryShow(notice, window.Show)", StringComparison.Ordinal));
        Equal(true, desktop.Contains("DesktopNotificationPresentation.TryShow(e.Notice, e.Window.Show)", StringComparison.Ordinal));
    }

    public static async Task VisibleSummaryClearedOnAccountSwitch()
    {
        using var fixture = new SummaryWindowFixture();
        await fixture.QueueSummary();
        await fixture.Drain();
        Equal(true, fixture.Visible);

        fixture.SwitchAccount();
        fixture.Notifications.Reset();
        Equal(false, fixture.Visible);
        Equal(1, fixture.CloseCalls);
        await fixture.Drain();
        Equal(1, fixture.ShowCalls);
    }

    private sealed class SummaryWindowFixture : IDesktopNotificationSink
    {
        private readonly Fixture _device = new();
        private readonly Queue<DesktopNotification> _pending = new();
        private long _generation = 1;

        public NotificationSettingsBridgeDispatcher Notifications { get; }
        public int ShowCalls { get; private set; }
        public int CloseCalls { get; private set; }
        public bool Visible { get; private set; }

        public SummaryWindowFixture()
        {
            Notifications = new(_device.Root, () => _generation, desktop: this,
                desktopSuppressionReason: () => "", tradeSuppressionReason: () => "");
            Notifications.MigrateWindowsCardsOn073(new(_device.Root));
        }

        public async Task QueueSummary()
        {
            using var quiet = new GlobalQuietRuntime(_device.Store, _device.Time, TimeZoneInfo.Utc, () => _generation);
            Task presentation = Task.CompletedTask;
            quiet.SummaryReady += summary => presentation = Notifications.PresentGlobalQuietSummaryAsync(summary);
            quiet.TurnOn(new("untilOff"));
            quiet.Admit(QuietKind.CardDirect);
            quiet.TurnOff();
            await presentation;
            Equal<long?>(_generation, _pending.Single().GlobalQuietSummaryGeneration);
        }

        public void SwitchAccount() => _generation++;

        public Task Drain(Action? beforeShow = null) => DesktopNotificationQueue.DrainAsync(
            _pending, () => true, _ => true, () => "", (notice, _) =>
            {
                beforeShow?.Invoke();
                DesktopNotificationPresentation.TryShow(notice, () =>
                {
                    ShowCalls++;
                    Visible = true;
                });
                return Task.CompletedTask;
            });

        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            _pending.Enqueue(notice);
            return ValueTask.FromResult(true);
        }

        void IDesktopNotificationSink.ClearMessages()
        {
            _pending.Clear();
            if (!Visible) return;
            Visible = false;
            CloseCalls++;
        }

        void IDesktopNotificationSink.Clear() => ((IDesktopNotificationSink)this).ClearMessages();
        void IDisposable.Dispose() { }

        public void Dispose()
        {
            Notifications.Dispose();
            _device.Dispose();
        }
    }
}
