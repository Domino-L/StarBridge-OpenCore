using System.Text.Json;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static partial class GlobalQuietDeliveryTests
{
    private static async Task<BridgeEnvelope> ReminderRequest(NotificationSettingsBridgeDispatcher settings,
        object? save = null) =>
        (await settings.DispatchAsync(BridgeEnvelope.Request(
            save is null ? "notificationSettings.read" : "notificationSettings.save",
            Guid.NewGuid().ToString("N"), 1, save ?? new { schemaVersion = 1 }))).Response;

    private static void CheckReminders(BridgeEnvelope reply, int revision, bool card, bool sound, string corner)
    {
        Equal("ok", reply.Status);
        Equal(revision, reply.Payload.GetProperty("revision").GetInt32());
        Equal(card, reply.Payload.GetProperty("achievementCard").GetBoolean());
        Equal(sound, reply.Payload.GetProperty("achievementSound").GetBoolean());
        Equal(corner, reply.Payload.GetProperty("achievementPosition").GetString());
    }

    internal static async Task AchievementPreferences()
    {
        using var fixture = new Fixture();
        var main = Path.Combine(fixture.Root, "notification-settings.v1.json");
        Directory.CreateDirectory(fixture.Root);
        File.WriteAllText(main, """{"schemaVersion":1,"revision":2,"inAppEnabled":true,"position":"topLeft","preview":"sourceOnly"}""");
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1);
        CheckReminders(await ReminderRequest(settings), 2, true, true, "bottomRight");
        CheckReminders(await ReminderRequest(settings, new
        {
            schemaVersion = 1, expectedRevision = 2, inAppEnabled = true, position = "topLeft", preview = "sourceOnly",
            achievementCard = false, achievementSound = false, achievementPosition = "topRight", eventRemindersEnabled = false
        }), 3, false, false, "topRight");
        CheckReminders(await ReminderRequest(settings, new
        {
            schemaVersion = 1, expectedRevision = 3, inAppEnabled = true, position = "bottomLeft", preview = "sourceOnly"
        }), 4, false, false, "topRight");
        using (var file = JsonDocument.Parse(File.ReadAllBytes(main)))
        {
            Equal(false, file.RootElement.EnumerateObject().Any(p => p.Name.StartsWith("achievement", StringComparison.Ordinal)));
            Equal("bottomLeft", file.RootElement.GetProperty("position").GetString());
        }
        using var reopened = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1);
        CheckReminders(await ReminderRequest(reopened), 4, false, false, "topRight");
        Equal(false, reopened.EventRemindersEnabled());
        CheckReminders(await ReminderRequest(reopened, new
        {
            schemaVersion = 1, expectedRevision = 4, inAppEnabled = true, position = "bottomLeft", preview = "sourceOnly",
            achievementCard = true
        }), 5, true, false, "topRight");
        foreach (var invalid in new object[]
        {
            new { schemaVersion = 1, expectedRevision = 5, inAppEnabled = true, position = "topLeft", preview = "sourceOnly", achievementPosition = "center" },
            new { schemaVersion = 1, expectedRevision = 5, inAppEnabled = true, position = "topLeft", preview = "sourceOnly", achievementSound = 1 },
            new { schemaVersion = 1, expectedRevision = 5, inAppEnabled = true, position = "topLeft", preview = "sourceOnly", achievementCard = "false" }
        }) Equal("notificationSettings.invalid_request", (await ReminderRequest(reopened, invalid)).Error?.Code);
        CheckReminders(await ReminderRequest(reopened), 5, true, false, "topRight");
    }

    internal static async Task AchievementPreferenceRollback()
    {
        using var fixture = new Fixture();
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1);
        CheckReminders(await ReminderRequest(settings), 0, true, true, "bottomRight");
        CheckReminders(await ReminderRequest(settings, new
        {
            schemaVersion = 1, expectedRevision = 0, inAppEnabled = true, position = "topRight", preview = "sourceOnly",
            achievementPosition = "bottomLeft", achievementSound = false, eventRemindersEnabled = false
        }), 1, true, false, "bottomLeft");
        using (File.Open(Path.Combine(fixture.Root, "notification-settings.v1.json"), FileMode.Open, FileAccess.Read, FileShare.Read))
        {
            var failed = await ReminderRequest(settings, new
            {
                schemaVersion = 1, expectedRevision = 1, inAppEnabled = true, position = "topRight", preview = "sourceOnly",
                achievementPosition = "topLeft", achievementSound = true, eventRemindersEnabled = true
            });
            Equal("notificationSettings.write_failed", failed.Error?.Code);
        }
        Equal(false, settings.EventRemindersEnabled());
        Equal(new AchievementReminderSettings(true, false, "bottomLeft"), settings.AchievementReminders());
        using var reopened = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1);
        CheckReminders(await ReminderRequest(reopened), 1, true, false, "bottomLeft");
        Equal(false, reopened.EventRemindersEnabled());
    }

    private sealed class AchievementReminderSink(GlobalQuietRuntime quiet) : IAchievementCelebrationSink
    {
        internal int Submissions, Cards, Sounds;
        internal string? Position;
        public void Submit(AchievementCelebration notice)
        {
            Submissions++;
            if (!notice.TryAdmitPlayback(quiet)) return;
            Cards++;
            if (notice.Reminders.Sound) Sounds++;
            Position = notice.Reminders.Position;
            notice.MarkPresented();
        }
        public void Clear() { }
    }

    internal static async Task AchievementReminderDelivery()
    {
        using var fixture = new Fixture(() => 1);
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1);
        CheckReminders(await ReminderRequest(settings, new
        {
            schemaVersion = 1, expectedRevision = 0, inAppEnabled = true, position = "topRight", preview = "sourceOnly",
            achievementCard = false, achievementPosition = "topLeft"
        }), 1, false, true, "topLeft");
        var owner = new BridgeAccountContext("fixture", "scm", "synthetic-reminders");
        var own = new OwnAchievementCelebrationStore(fixture.Root);
        var scm = new ScmAchievementUnlockStore(fixture.Root);
        var at = DateTimeOffset.UnixEpoch.AddDays(1);
        var sink = new AchievementReminderSink(fixture.Quiet);
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        fixture.Quiet.TurnOn(new("untilOff"));
        using var delivery = new AchievementCelebrationDelivery(() => (owner, 1), scm, own);
        delivery.FirstEntryEarned(1, at);
        Equal(1, own.Read(owner).Pending.Length);
        delivery.Configure(sink, settings.AchievementReminders);
        delivery.SeriesEarned(1, "hangar-home", 1, at);
        delivery.ProgressObserved(1, "journey-stanton", at, new(1, 4));
        Equal(0, own.Read(owner).Pending.Length);
        Equal(true, own.Read(owner).Seen.Contains("first-entry"));
        Equal(true, own.Read(owner).Seen.Contains("hangar-home-1"));

        // Cached SCM unlocks are handed over as a single plus a summary when online again.
        scm.ConfirmOffline(owner, new(1, at, []), () => true);
        scm.ConfirmOffline(owner, new(1, at, Enumerable.Range(1, 3).Select(i =>
            new ScmAchievementItem($"scm-{i}", $"Fixture {i}", null, null, null, null, "RARE", "HOLIDAY",
                true, at, null, null, i)).ToArray()), () => true);
        var pending = ScmAchievementUnlockTests.Pending(fixture.Root, owner);
        Equal(3, pending.Length);
        delivery.ScmEarned(1, "scm-1", at, "Fixture 1", null, pending[0].Receipt);
        delivery.ScmSummary(1, pending.Select(p => p.Receipt).ToArray(), at);
        await CelebrationTestClock.Until(() => ScmAchievementUnlockTests.Pending(fixture.Root, owner).Length == 0);
        using (var lease = scm.Open(owner))
        {
            var state = lease.Read();
            Equal(3, state.Confirmed.Length);
            Equal(3, state.Accepted?.Length ?? 0);
        }
        var offline = new ScmAchievementCatalog(1, at,
            [new("scm-4", "Offline", null, null, null, null, "RARE", "HOLIDAY", true, at, null, null, 4)]);
        scm.ConfirmOffline(owner, offline, () => true, delivery.CardsEnabled);
        using (var lease = scm.Open(owner))
        {
            var state = lease.Read();
            Equal(true, state.Confirmed.Contains("scm-4"));
            Equal(true, state.Accepted!.Contains(state.OwnerHash + ":scm-4"));
        }
        fixture.Quiet.TurnOff();
        Equal(0, summaries.Count);
        Equal(0, sink.Submissions);
        Equal(0, sink.Sounds);

        CheckReminders(await ReminderRequest(settings, new
        {
            schemaVersion = 1, expectedRevision = 1, inAppEnabled = true, position = "topRight", preview = "sourceOnly",
            achievementCard = true, achievementSound = false
        }), 2, true, false, "topLeft");
        delivery.Invalidate(1);
        scm.ConfirmOffline(owner, offline, () => true, delivery.CardsEnabled);
        Equal(0, ScmAchievementUnlockTests.Pending(fixture.Root, owner).Length);
        delivery.FirstEntryEarned(1, at);
        delivery.ScmSummary(1, pending.Select(p => p.Receipt).ToArray(), at);
        Equal(0, sink.Cards);
        delivery.SeriesEarned(1, "hangar-home", 2, at.AddMinutes(1));
        Equal(1, sink.Cards);
        Equal(0, sink.Sounds);
        Equal("topLeft", sink.Position);
        Equal(true, own.Read(owner).Seen.Contains("hangar-home-2"));
    }
}
