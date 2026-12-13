using System.Text.Json;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static partial class GlobalQuietTests
{
    public static async Task Summary()
    {
        using var fixture = new Fixture();
        using var runtime = new GlobalQuietRuntime(fixture.Store, fixture.Time, TimeZoneInfo.Utc, () => 3);
        var sink = new SummarySink();
        var blocked = true;
        using var notifications = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 3,
            activationEvent: (generation, payload) => BridgeEnvelope.Event("notificationSettings.activated", generation, 1, payload),
            desktop: sink, desktopSuppressionReason: () => blocked ? "fullscreen" : "",
            tradeSuppressionReason: () => blocked ? "fullscreen" : "", time: fixture.Time);
        Equal(true, notifications.MigrateWindowsCardsOn073(new(fixture.Root)));
        var activations = new List<BridgeEnvelope>();
        notifications.EventReady += activations.Add;
        var eligibility = BridgeEnvelope.Request("officialFleet.rally", "eligibility", 3,
            new { action = "eligibility", sourceRef = "room" });
        await notifications.ObserveAsync(eligibility, BridgeEnvelope.Response(eligibility, new { canStart = false }), default);
        var active = BridgeEnvelope.Request("officialFleet.rally", "read-rally", 3,
            new { action = "read", sourceRef = "room", online = true });
        await notifications.ObserveAsync(active, BridgeEnvelope.Response(active, BridgePayload.KeepNulls(new
        {
            rally = new { rallyId = "latest", state = "active", response = (string?)null,
                expiresAt = Monday.AddMinutes(8), text = "Test rally" }
        })), default);

        var summaries = new List<GlobalQuietSummarySnapshot>();
        Task presentation = Task.CompletedTask;
        runtime.SummaryReady += summary =>
        {
            summaries.Add(summary);
            presentation = notifications.PresentGlobalQuietSummaryAsync(summary);
        };
        runtime.TurnOn(new("minutes", 1));
        runtime.Admit(QuietKind.CardDirect);
        runtime.Admit(QuietKind.CardDirect);
        runtime.Admit(QuietKind.StartupPrompt);
        runtime.Admit(QuietKind.OverlayDirect);
        runtime.Admit(QuietKind.RallyBanner, "older", Monday.AddMinutes(1));
        runtime.Admit(QuietKind.RallyBanner, "latest", Monday.AddMinutes(8));
        runtime.Admit(QuietKind.RallyHotkeys, "latest", Monday.AddMinutes(8));
        runtime.Admit(QuietKind.CardFriendRequest);
        runtime.Admit(QuietKind.CardRoom);
        runtime.Admit(QuietKind.CardCommunity);
        runtime.Admit(QuietKind.CardTrade);
        runtime.Admit(QuietKind.CardActivity);
        runtime.Admit(QuietKind.Achievement);
        runtime.Admit(QuietKind.ExecHangar);
        runtime.Admit(QuietKind.GameIdentity);
        fixture.Time.Advance(TimeSpan.FromMinutes(1));
        await presentation;
        Equal(0, sink.Notices.Count);
        var report = summaries.Single();
        Equal(2, report.Counts[GlobalQuietSummaryKind.Rally]);
        Equal(2, report.Counts[GlobalQuietSummaryKind.Direct]);
        Equal(10, report.Counts.Count);
        foreach (var category in Enum.GetValues<GlobalQuietSummaryKind>().Skip(2))
            Equal(1, report.Counts[category]);
        Equal("latest", report.RallyIdAt(fixture.Time.Utc));
        Equal(null, report.RallyIdAt(Monday.AddMinutes(8)));
        Equal(true, report.Format(zh: true).StartsWith("召集 2 次、私信 2 条", StringComparison.Ordinal));

        blocked = false;
        await notifications.DrainGlobalQuietSummariesAsync();
        var card = sink.Notices.Single();
        card.Activated!();
        var activationId = activations.Single(e => e.Name == "notificationSettings.activated")
            .Payload.GetProperty("activationId").GetString();
        var click = await notifications.DispatchAsync(BridgeEnvelope.Request("notificationSettings.consumeActivation",
            "consume-summary", 3, new { schemaVersion = 1, activationId }));
        Equal(BridgeResponseStatuses.Ok, click.Response.Status);
        Equal("roomReminders", click.Response.Payload.GetProperty("destination").GetString());
        Equal("latest", click.Response.Payload.GetProperty("ref").GetString());
        Equal(false, card.BackgroundOnly);
        Equal(true, card.Reminder!.Body.StartsWith("Rallies: 2", StringComparison.Ordinal) ||
            card.Reminder.Body.StartsWith("召集 2 次", StringComparison.Ordinal));
        await notifications.DrainGlobalQuietSummariesAsync();
        runtime.TurnOn(new("untilOff"));
        runtime.Admit(QuietKind.StartupPrompt);
        runtime.TurnOff();
        Equal(1, sink.Notices.Count);
        Equal(1, summaries.Count);

        runtime.TurnOn(new("untilOff"));
        runtime.Admit(QuietKind.CardDirect);
        runtime.TurnOff();
        await presentation;
        Equal(2, sink.Notices.Count);
        Equal(1, summaries[1].Counts.Single().Value);
        Equal(GlobalQuietSummaryKind.Direct, summaries[1].Counts.Single().Key);
    }

    public static async Task Bridge()
    {
        using var fixture = new Fixture();
        using var runtime = fixture.Start();
        using var bridge = new NotificationDndBridgeDispatcher(runtime, () => 7);
        var events = new List<BridgeEnvelope>();
        bridge.EventReady += events.Add;
        string[] names = ["notificationDnd.read", "notificationDnd.turnOn", "notificationDnd.turnOff", "notificationDnd.save"];
        Equal(true, names.All(name => !BridgeRequestPolicy.RequiresAccountContext(name)));

        async Task<BridgeEnvelope> Send(string suffix, object payload, long generation = 7) =>
            (await bridge.DispatchAsync(BridgeEnvelope.Request("notificationDnd." + suffix,
                Guid.NewGuid().ToString("N"), generation, payload))).Response;

        var read = await Send("read", new { schemaVersion = 1 });
        Equal(BridgeResponseStatuses.Ok, read.Status);
        Equal(0L, read.Payload.GetProperty("revision").GetInt64());
        Equal(JsonValueKind.Null, read.Payload.GetProperty("manual").ValueKind);
        Equal("none", read.Payload.GetProperty("current").GetProperty("reason").GetString());

        var saveRequest = new
        {
            schemaVersion = 1, expectedRevision = 0,
            defaultDuration = new { kind = "minutes", minutes = 35 },
            schedules = new[] { new { id = "evening", start = "20:00", end = "23:00", days = new[] { 1 } } },
            rallyException = true
        };
        var saved = await Send("save", saveRequest);
        Equal(BridgeResponseStatuses.Ok, saved.Status);
        Equal(1L, saved.Payload.GetProperty("revision").GetInt64());
        Equal("notificationDnd.write_conflict", (await Send("save", saveRequest)).Error?.Code);

        var enabled = await Send("turnOn", new { schemaVersion = 1 });
        Equal(BridgeResponseStatuses.Ok, enabled.Status);
        Equal(Monday.AddMinutes(35), enabled.Payload.GetProperty("current").GetProperty("untilUtc").GetDateTimeOffset());
        Equal(BridgeResponseStatuses.Ok, (await Send("turnOn", new { schemaVersion = 1, duration = new { kind = "untilOff" } })).Status);
        var off = await Send("turnOff", new { schemaVersion = 1 });
        Equal(BridgeResponseStatuses.Ok, off.Status);
        Equal(false, off.Payload.GetProperty("current").GetProperty("active").GetBoolean());
        Equal(4, events.Count);
        Equal(true, events.All(e => e.Name == NotificationDndBridgeDispatcher.ChangedEvent && e.SessionGeneration == 7));
        var changed = events[2].Payload;
        Equal(true, changed.GetProperty("active").GetBoolean());
        Equal("manual", changed.GetProperty("reason").GetString());
        Equal(JsonValueKind.Null, changed.GetProperty("untilUtc").ValueKind);
        Equal(true, changed.GetProperty("rallyException").GetBoolean());
        Equal(3L, changed.GetProperty("revision").GetInt64());
        Equal(6, changed.EnumerateObject().Count());

        foreach (var (method, payload) in new (string, object)[]
        {
            ("read", new { }), ("read", new { schemaVersion = 1, extra = true }),
            ("turnOn", new { schemaVersion = 2 }),
            ("turnOn", new { schemaVersion = 1, duration = new { kind = "minutes" } }),
            ("turnOn", new { schemaVersion = 1, duration = new { kind = "minutes", minutes = "12" } }),
            ("turnOn", new { schemaVersion = 1, duration = new { kind = "hours1", extra = true } }),
            ("turnOff", new { schemaVersion = 1, duration = "hours1" }),
            ("save", new { schemaVersion = 1, expectedRevision = 4 }),
            ("save", new { schemaVersion = 1, expectedRevision = 4, defaultDuration = new { kind = "hours1" },
                schedules = new[] { new { id = "bad", start = "09:00", end = "10:00", days = new[] { 1 }, extra = 0 } },
                rallyException = false })
        })
            Equal("notificationDnd.invalid_request", (await Send(method, payload)).Error?.Code);
        Equal(true, (await Send("read", new { schemaVersion = 1 }, 6)).Error?.Code.StartsWith("notificationDnd.",
            StringComparison.Ordinal) == true);
        Equal(4, events.Count);
    }

    private sealed class SummarySink : IDesktopNotificationSink
    {
        public List<DesktopNotification> Notices { get; } = new();
        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }

        public void Clear() { }
        public void Dispose() { }
    }
}
