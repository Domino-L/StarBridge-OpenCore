using StarBridge.Core.Events;
using StarBridge.Desktop;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.PartyRooms;
using StarBridge.NativeBridge;

internal static partial class GlobalQuietDeliveryTests
{
    public static async Task DirectRoomAndUnread()
    {
        using var fixture = new Fixture();
        var desktop = new DesktopSink();
        var overlay = new ReminderSink();
        var unread = new UnreadSink();
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1, () => true,
            overlay, desktop, directUnread: unread, quiet: fixture.Quiet);
        Equal(true, settings.MigrateWindowsCardsOn073(new(fixture.Root)));
        var wave = NotificationAudioTests.Wave();
        File.WriteAllBytes(Path.Combine(fixture.Root, "soft.wav"), wave);
        File.WriteAllBytes(Path.Combine(fixture.Root, "fallback.wav"), wave);
        File.WriteAllText(Path.Combine(fixture.Root, "cue-catalog.v1.json"), NotificationAudioTests.Manifest(wave));
        new NotificationAudioSettingsStore(fixture.Root).Save(0, true, .5);
        var output = new AudioOutput();
        using var audio = new NotificationAudioBridgeDispatcher(fixture.Root, NotificationAudioCatalog.Load(fixture.Root),
            output, () => 1, () => true, fixture.Time, quiet: fixture.Quiet);
        var owner = new BridgeAccountContext("fixture", "fixture", "synthetic");
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        var invitations = new List<RoomInvitationView>();

        async Task Direct(int second, int sequence, string callsign)
        {
            var request = BridgeEnvelope.Request("directMessages.read", Guid.NewGuid().ToString("N"), 1,
                new { schemaVersion = 1 }, owner);
            var now = Start.AddSeconds(second);
            fixture.Time.Now = now;
            var response = BridgeEnvelope.Response(request, new
            {
                schemaVersion = 1, serverTime = now,
                conversations = new[] { new { conversationKey = new string('a', 64), latestSequence = sequence,
                    lastMessageIncoming = true, unreadCount = sequence, lastMessageAt = now, callsign, preview = "" } }
            });
            audio.ObserveRoomRead(request, response, default);
            await settings.ObserveAsync(request, response, default);
        }

        async Task<BridgeEnvelope> Room(int second, string? id)
        {
            var now = Start.AddSeconds(second);
            if (id is not null)
                invitations.Add(new(id, "other-room", "Room", "sender", "", "recipient", "", now.AddHours(1))
                { CreatedAt = now.AddMilliseconds(-100) });
            var room = new RoomView("room", "Room", "", 4, true, "everyone", "application", false, "optional",
                "en", now.AddHours(1), null, true, []);
            var view = new RoomDirectoryView("room", now, [room]) { ReceivedInvitations = invitations.ToArray() };
            var request = BridgeEnvelope.Request(AccountBridgeRequestNames.GetPartyRooms, Guid.NewGuid().ToString("N"),
                1, new { schemaVersion = 1 }, owner);
            fixture.Time.Now = now;
            var response = BridgeEnvelope.Response(request, BridgePayload.KeepNulls(view));
            audio.ObserveRoomRead(request, response, default);
            return await settings.ObserveAsync(request, response, default);
        }

        await Direct(0, 1, "initial");
        await Room(0, null);
        fixture.Quiet.TurnOn(new("untilOff"));
        await Direct(1, 2, "latest");
        await Direct(2, 2, "latest");
        Equal(false, (await Room(2, "quiet")).Payload.TryGetProperty("localReminder", out _));
        Equal(false, (await Room(3, null)).Payload.TryGetProperty("localReminder", out _));
        Equal(0, desktop.Notices.Count);
        Equal(0, overlay.Notices.Count);
        Equal(false, unread.Value!.CanShow!());
        Equal(0, output.Plays);

        fixture.Quiet.TurnOff();
        var summary = summaries.Single();
        Equal(1, summary.Counts[GlobalQuietSummaryKind.Direct]);
        Equal(1, summary.Counts[GlobalQuietSummaryKind.Room]);
        Equal(true, unread.Value!.CanShow!());
        Equal("latest", unread.Value.Callsign);
        await Direct(4, 2, "latest");
        Equal(false, (await Room(4, null)).Payload.TryGetProperty("localReminder", out _));
        Equal(0, desktop.Notices.Count);
        Equal(0, overlay.Notices.Count);

        await Direct(5, 3, "new");
        var normal = await Room(16, "fresh");
        Equal(2, output.Plays);
        Equal(1, desktop.Notices.Count);
        Equal(2, overlay.Notices.Count);
        Equal(true, normal.Payload.GetProperty("localReminder").TryGetProperty("desktopTicket", out _));
    }

    public static Task StaleRallyDoesNotEnterNewSessionSummary()
    {
        long generation = 1;
        using var fixture = new Fixture(() => generation);
        var quiet = fixture.Quiet;
        var summaries = new List<GlobalQuietSummarySnapshot>();
        quiet.SummaryReady += summaries.Add;
        quiet.TurnOn(new("untilOff"));

        var observedGeneration = generation;
        generation++;
        var oldId = new string('a', 32);
        var oldDeadline = Start.AddMinutes(5);
        var banner = quiet.Admit(QuietKind.RallyBanner, oldId, oldDeadline, observedGeneration);
        var hotkeys = quiet.Admit(QuietKind.RallyHotkeys, oldId, oldDeadline, observedGeneration);
        quiet.Admit(QuietKind.CardDirect);
        quiet.TurnOff();

        var summary = summaries.Single();
        Equal(generation, summary.Generation);
        Equal(1, summary.Counts[GlobalQuietSummaryKind.Direct]);
        Equal(false, summary.Counts.ContainsKey(GlobalQuietSummaryKind.Rally));
        Equal<string?>(null, summary.LatestRallyId);
        Equal<DateTimeOffset?>(null, summary.LatestRallyUntilUtc);
        Equal(QuietAdmission.Drop, banner);
        Equal(QuietAdmission.Drop, hotkeys);
        return Task.CompletedTask;
    }

    public static Task QueuedOverlayChatDoesNotReplayAfterQuiet()
    {
        using var fixture = new Fixture();
        var quiet = fixture.Quiet;
        var queue = new Queue<PendingOverlayChatMessage<string>>();
        queue.Enqueue(new("old", Start, quiet.Refresh().Activation));
        quiet.TurnOn(new("untilOff"));
        quiet.TurnOff();

        Equal(false, PendingOverlayChatMessage<string>.TryDequeue(queue, quiet, out _));
        Equal(0, queue.Count);
        queue.Enqueue(new("fresh", Start, quiet.Refresh().Activation));
        Equal(true, PendingOverlayChatMessage<string>.TryDequeue(queue, quiet, out var pending));
        Equal("fresh", pending!.Message);
        return Task.CompletedTask;
    }

    public static async Task RallyException()
    {
        using var fixture = new Fixture(() => 1);
        var banner = new BannerSink();
        var hotkeys = new HotkeySink();
        var output = new AudioOutput();
        using var audio = CreateAudio(fixture, output);
        using var settings = new NotificationSettingsBridgeDispatcher(fixture.Root, () => 1,
            rallyBanner: banner, playRally: audio.TryPlayRally,
            time: fixture.Time, hotkeys: hotkeys, hostEvent: (g, n, p) => BridgeEnvelope.Event(n, g, 7, p), quiet: fixture.Quiet);
        var summaries = new List<GlobalQuietSummarySnapshot>();
        fixture.Quiet.SummaryReady += summaries.Add;
        async Task Observe(string action, object result)
        {
            var request = BridgeEnvelope.Request("officialFleet.rally", Guid.NewGuid().ToString("N"), 1,
                new { action, sourceRef = "fixture", online = true });
            await settings.ObserveAsync(request, BridgeEnvelope.Response(request, BridgePayload.KeepNulls(result)), default);
            await settings.RallyHotkeysIdle;
        }
        Task Read(char id) => Observe("read", new { rally = new { rallyId = new string(id, 32), state = "active",
            response = (string?)null, text = "Fixture rally", expiresAt = Start.AddMinutes(5) } });

        await Observe("eligibility", new { canStart = false });
        fixture.Quiet.TurnOn(new("untilOff"));
        await Read('a');
        await Read('a');
        Equal(0, banner.Notices.Count);
        Equal(0, hotkeys.Routes.Count);
        fixture.Quiet.TurnOff();
        var held = summaries.Single();
        Equal(1, held.Counts[GlobalQuietSummaryKind.Rally]);
        Equal(new string('a', 32), held.RallyIdAt(Start));
        await Read('a');
        Equal(0, banner.Notices.Count);

        var revision = fixture.Quiet.Refresh().State.Revision;
        fixture.Quiet.SaveSettings(new("hours1"), [], true, revision);
        fixture.Quiet.TurnOn(new("untilOff"));
        await Read('b');
        Equal(1, banner.Notices.Count);
        Equal(2, hotkeys.Routes.Count);
        Equal(0, output.Plays);
        fixture.Quiet.TurnOff();
        Equal(1, summaries.Count);
        await Read('c');
        Equal(2, banner.Notices.Count);
        Equal(2, hotkeys.Routes.Count);
        Equal(1, output.Plays);
        settings.Dispose();
        await settings.RallyHotkeysIdle;
    }

    public static async Task SharedActivityDoesNotReplay()
    {
        using var fixture = new Fixture();
        var owner = new BridgeAccountContext("fixture", "fixture", "synthetic");
        var reader = new SharedActivityFeed();
        var sink = new SharedActivitySink();
        using var receiver = new SharedActivityReceiver(reader, sink,
            () => new SharedActivitySubscription(owner, 1, "room", "fixture"), fixture.Time, fixture.Quiet);
        await receiver.TickAsync();
        fixture.Quiet.TurnOn(new("untilOff"));
        reader.Entries.Add(new("quiet", "PlayerDied", Start));
        await receiver.TickAsync();
        await receiver.TickAsync();
        Equal(0, sink.Notices.Count);
        fixture.Quiet.TurnOff();
        await receiver.TickAsync();
        Equal(0, sink.Notices.Count);
        reader.Entries.Add(new("normal", "PlayerDied", Start));
        await receiver.TickAsync();
        Equal("normal", sink.Notices.Single().Event.Id);
        fixture.Quiet.TurnOn(new("untilOff"));
        Equal(false, sink.Notices.Single().IsCurrent());
    }

    private sealed class SharedActivityFeed : ISharedActivityReader
    {
        internal List<SharedActivityEvent> Entries { get; } = [];
        public Task<SharedActivityRead> ReadActivityAsync(BridgeAccountContext owner, long generation, string scope, string id,
            CancellationToken token) => Task.FromResult(new SharedActivityRead(1, Start,
                [new("fixture-member", "Fixture member", Entries.ToArray())]));
    }

    private sealed class SharedActivitySink : ISharedActivitySink
    {
        internal List<SharedActivityNotice> Notices { get; } = [];
        public ValueTask<bool> TryPresentActivityAsync(SharedActivityNotice notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }
    }

    private sealed class BannerSink : IRallyBannerSink
    {
        internal List<RallyBannerNotice> Notices { get; } = [];
        public ValueTask<bool> TryPresentAsync(RallyBannerNotice notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(true);
        }
        public void Clear(Guid id) { }
    }

    private sealed class HotkeySink : ISafeHotkeyRuntime
    {
        internal Dictionary<int, string> Routes { get; } = [];
        public string? MenuHotkeyBinding => null;
        public event Action<int, long>? HostHotkeyTriggered { add { } remove { } }
        public ValueTask ConfigureTemporaryHotkeyAsync(int id, string? binding, CancellationToken token = default) =>
            throw new InvalidOperationException();
        public ValueTask ConfigureHostHotkeyAsync(int id, string? binding, long lease, CancellationToken token = default)
        {
            if (binding is null) Routes.Remove(id);
            else Routes[id] = binding;
            return ValueTask.CompletedTask;
        }
    }

    private sealed class ReminderSink : IInformationOverlayReminderSink
    {
        internal List<InformationOverlayReminder> Notices { get; } = [];
        public ValueTask<bool> TryPresentAsync(InformationOverlayReminder notice, CancellationToken token)
        {
            Notices.Add(notice);
            return ValueTask.FromResult(false);
        }
        public void ClearReminder() { }
    }

    private sealed class UnreadSink : IInformationOverlayDirectUnreadSink
    {
        internal InformationOverlayDirectUnread? Value { get; private set; }
        public void UpdateDirectUnread(InformationOverlayDirectUnread? unread) => Value = unread;
    }
}
