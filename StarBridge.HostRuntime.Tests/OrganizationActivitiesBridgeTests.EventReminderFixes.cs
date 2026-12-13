using System.Collections.Concurrent;
using System.Net.Http;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task<BridgeEnvelope> SaveEventReminderSwitchAsync(NotificationSettingsBridgeDispatcher settings,
        long generation, int revision, bool enabled) =>
        (await settings.DispatchAsync(BridgeEnvelope.Request("notificationSettings.save", Guid.NewGuid().ToString("N"),
            generation, new
            {
                schemaVersion = 1, expectedRevision = revision, inAppEnabled = true, windowsEnabled = true,
                position = "bottomRight", preview = "sourceOnly", eventRemindersEnabled = enabled
            }))).Response;

    private static async Task FailedSettingsSaveRestoresEventReminderFileAsync()
    {
        foreach (var hadFile in new[] { false, true })
        {
            using var fixture = new Fixture();
            using var desktop = new EventReminderTestDesktop();
            var mainPath = Path.Combine(fixture.DataRoot, "notification-settings.v1.json");
            var switchPath = Path.Combine(fixture.DataRoot, "activity-event-reminders.v1.json");
            var previous = """{ "schemaVersion": 1, "enabled": false, "futureField": 42 }"""u8.ToArray();
            if (hadFile) File.WriteAllBytes(switchPath, previous);
            using var settings = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => 1, desktop: desktop);
            var seed = BridgeEnvelope.Request("notificationSettings.save", Guid.NewGuid().ToString("N"), 1, new
            {
                schemaVersion = 1, expectedRevision = 0, inAppEnabled = true,
                position = "topLeft", preview = "sourceOnly"
            });
            Ok((await settings.DispatchAsync(seed)).Response);
            var mainBefore = File.ReadAllBytes(mainPath);
            var clearsBefore = desktop.Clears;
            var wakes = 0;
            settings.EventRemindersReenabled += () => wakes++;
            // Compatible with settings reads. On Windows it denies replacement of the destination.
            using (File.Open(mainPath, FileMode.Open, FileAccess.Read, FileShare.Read))
                Error(await SaveEventReminderSwitchAsync(settings, 1, 1, hadFile), "notificationSettings.write_failed");
            Check(File.ReadAllBytes(mainPath).SequenceEqual(mainBefore) && settings.InspectLocalSetup().Revision == 1,
                "the failed replacement preserves the main file and its revision");
            Check(hadFile ? File.ReadAllBytes(switchPath).SequenceEqual(previous) : !File.Exists(switchPath),
                "the original switch contents or absence are restored");
            Check(settings.EventRemindersEnabled() == !hadFile && desktop.Clears == clearsBefore && wakes == 0,
                "the rejected save leaves live settings and delivery state alone");
        }
    }

    private static async Task EventReminderSettingsAndPresentationDoNotDeadlockAsync()
    {
        using var fixture = new Fixture();
        using var desktop = new EventReminderTestDesktop();
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => 1, desktop: desktop);
        Ok(await SaveEventReminderSwitchAsync(settings, 1, 0, true));
        var activityGate = new object();
        Func<bool> current = () => true;
        var poll = new ActivityReminderPoll(new("COMMUNITY", CommunityCode, EventId, Event: true),
            PollTime.AddMinutes(30), 0, TimeSpan.FromMinutes(30), true, PollTime.AddMinutes(30));
        var delivery = new ActivityReminderDelivery(poll, () => current());
        using var activityHeld = new ManualResetEventSlim();
        using var checkingDelivery = new ManualResetEventSlim();
        var timeout = TimeSpan.FromSeconds(3);

        async Task ExerciseAsync(Func<Task> present)
        {
            activityHeld.Reset();
            checkingDelivery.Reset();
            current = () =>
            {
                checkingDelivery.Set();
                Check(Monitor.TryEnter(activityGate, timeout), "delivery validation can enter the activity gate");
                Monitor.Exit(activityGate);
                return true;
            };
            var scheduling = Task.Run(() =>
            {
                lock (activityGate)
                {
                    activityHeld.Set();
                    Check(checkingDelivery.Wait(timeout), "presentation reached the delivery validation");
                    Check(settings.EventRemindersEnabled(), "the switch is readable while the activity gate is held");
                }
            });
            var presenting = Task.Run(async () =>
            {
                Check(activityHeld.Wait(timeout), "scheduling acquired the activity gate");
                await present();
            });
            await Task.WhenAll(scheduling, presenting).WaitAsync(timeout * 2);
        }

        await ExerciseAsync(() => settings.PresentActivityReminderAsync(delivery, CancellationToken.None));
        var notice = desktop.Notice ?? throw new InvalidOperationException("Expected a desktop reminder.");
        await ExerciseAsync(async () =>
            Check(await notice.CanPresentAsync(CancellationToken.None), "a queued notice can also be revalidated"));
    }

    private static async Task EventReminderReschedulesAfterDueReadAsync()
    {
        using var fixture = new Fixture();
        var clock = fixture.ActivityClock;
        var delivered = new ConcurrentQueue<DateTimeOffset?>();
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (delivery, _) =>
        {
            if (delivery.IsCurrent()) delivered.Enqueue(delivery.Poll.Start);
            return Task.CompletedTask;
        });
        var scopeRef = await fixture.OpenAsync();
        var original = PollTime.AddMinutes(45);
        var moved = PollTime.AddMinutes(75);
        var start = original;
        var reads = 0;
        fixture.Wire.Reply = _ =>
        {
            Interlocked.Increment(ref reads);
            return Response(EventRead(clock.GetUtcNow(), [EventRow(start, "GOING")]));
        };
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        start = moved;
        clock.Advance(TimeSpan.FromMinutes(15));
        await WaitForAsync(() => Volatile.Read(ref reads) == 2 && clock.TimerArmed,
            "the original due check finds a later start and arms a new timer");
        Check(delivered.Count == 0, "the original start produces no reminder");
        clock.Advance(TimeSpan.FromMinutes(29));
        Check(Volatile.Read(ref reads) == 2, "the new timer waits for the 30-minute window");
        clock.Advance(TimeSpan.FromMinutes(1));
        await WaitForAsync(() => delivered.Count == 1, "the new start produces a reminder");
        clock.Advance(TimeSpan.FromMinutes(1));
        Check(delivered.SequenceEqual([moved]), "only the moved start is reminded");
    }

    private static async Task QueuedEventReminderRejectsChangedStartAsync()
    {
        using var fixture = new Fixture();
        var clock = fixture.ActivityClock;
        var queued = new TaskCompletionSource<ActivityReminderDelivery>(TaskCreationOptions.RunContinuationsAsynchronously);
        var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var next = new TaskCompletionSource<ActivityReminderDelivery>(TaskCreationOptions.RunContinuationsAsynchronously);
        var original = PollTime.AddMinutes(45);
        var moved = PollTime.AddMinutes(75);
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, async (delivery, token) =>
        {
            if (delivery.Poll.Start == original)
            {
                queued.TrySetResult(delivery);
                await resume.Task.WaitAsync(token);
            }
            else next.TrySetResult(delivery);
        });
        var scopeRef = await fixture.OpenAsync();
        var start = original;
        fixture.Wire.Reply = _ => Response(EventRead(clock.GetUtcNow(), [EventRow(start, "GOING")]));
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        clock.Advance(TimeSpan.FromMinutes(15));
        var timeout = TimeSpan.FromSeconds(5);
        try
        {
            var originalDelivery = await queued.Task.WaitAsync(timeout);
            Check(originalDelivery.IsCurrent(), "the original queued reminder is initially valid");
            start = moved;
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            Check(!originalDelivery.IsCurrent(), "the queued reminder expires immediately on a changed start");
        }
        finally { resume.TrySetResult(); }
        await WaitForAsync(() => clock.TimerArmed, "the changed start gets its own timer");
        clock.Advance(TimeSpan.FromMinutes(30));
        var movedDelivery = await next.Task.WaitAsync(timeout);
        Check(movedDelivery.Poll.Start == moved && movedDelivery.IsCurrent(), "the moved reminder is current");
    }

    private static async Task ReenabledEventReminderRunsWithoutAnotherClientReadAsync()
    {
        using var fixture = new Fixture();
        using var desktop = new EventReminderTestDesktop();
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => 1, desktop: desktop);
        Ok(await SaveEventReminderSwitchAsync(settings, 1, 0, false));
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, settings.PresentActivityReminderAsync);
        var clock = fixture.ActivityClock;
        var scopeRef = await fixture.OpenAsync();
        var start = PollTime.AddMinutes(50);
        var reads = 0;
        fixture.Wire.Reply = _ =>
        {
            Interlocked.Increment(ref reads);
            return Response(EventRead(clock.GetUtcNow(), [EventRow(start, "GOING")]));
        };
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        Check(!clock.TimerArmed, "the disabled switch leaves the reminder timer unarmed");
        clock.Advance(TimeSpan.FromMinutes(5));
        Ok(await SaveEventReminderSwitchAsync(settings, 1, 1, true));
        Check(clock.TimerArmed && Volatile.Read(ref reads) == 1, "reenabling arms the timer from the existing snapshot");
        clock.Advance(TimeSpan.FromMinutes(14));
        Check(desktop.Notice is null && Volatile.Read(ref reads) == 1, "nothing is presented before the reminder window");
        clock.Advance(TimeSpan.FromMinutes(1));
        await WaitForAsync(() => desktop.Notice is not null, "the scheduler confirms and presents the reminder");
        Check(desktop.Notice!.PresentUntil == start && Volatile.Read(ref reads) == 2,
            "the only additional read is the scheduled confirmation");
    }

    private static async Task OlderActivityReadCannotReplaceGoingPageRowAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        var oldStart = PollTime.AddHours(2);
        var newStart = PollTime.AddHours(3);
        var newer = EventRow(newStart);
        newer["eventRevision"] = 2;
        var calls = 0;
        fixture.Wire.Send = (request, _) =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            if (Interlocked.Increment(ref calls) == 1)
            {
                entered.SetResult();
                return release.Task;
            }
            return Task.FromResult(Response(EventRead(PollTime, [newer])));
        };
        var olderRead = fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef });
        var timeout = TimeSpan.FromSeconds(5);
        try
        {
            await entered.Task.WaitAsync(timeout);
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }).WaitAsync(timeout));
        }
        finally { release.TrySetResult(Response(EventRead(PollTime, [EventRow(oldStart)]))); }
        Ok(await olderRead.WaitAsync(timeout));
        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, EventPath + "going" + EventScopeQuery + "&eventId=" + EventId);
            return Response(new
            {
                schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode, eventId = EventId,
                goingDisplayNames = new[] { "流星" }, goingAccountsComplete = true, goingNamesComplete = true,
                nextGoingAfter = (string?)null
            });
        };
        var page = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId } }));
        var row = page.GetProperty("organizations")[0].GetProperty("events")[0];
        Check(row.GetProperty("startsAt").ValueEquals(Utc(newStart)) && row.GetProperty("eventRevision").GetInt32() == 2 &&
            row.GetProperty("goingDisplayNames")[0].ValueEquals("流星"), "the going page uses the latest accepted event row");
    }

    private sealed class EventReminderTestDesktop : IDesktopNotificationSink
    {
        private volatile DesktopNotification? _notice;
        internal DesktopNotification? Notice => _notice;
        internal int Clears { get; private set; }

        public async ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            if (!await notice.CanPresentAsync(token)) return false;
            _notice = notice;
            return true;
        }

        public void Clear() => Clears++;
        public void Dispose() { }
    }
}
