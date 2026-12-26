using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// D413: SCM Core group and room messages. The Host observes the client's lists and
// newest-message checks; only a passive check of a space seen before, with a newer
// message from someone else, recent and unread, plays the message sound and shows
// one "name · new message" card.
internal static class SpaceMessageTests
{
    private static readonly BridgeAccountContext Owner = new("fixture", "fixture", "fixture");
    private const long Me = 11, Peer = 24;

    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }

    private sealed class Sink : IDesktopNotificationSink {
        internal readonly List<DesktopNotification> Notices = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification value, CancellationToken token)
        { Notices.Add(value); return ValueTask.FromResult(true); }
        public void Clear() { }
        public void Dispose() { }
    }
    private sealed class Output : INotificationAudioOutput {
        internal readonly List<byte[]> Played = [];
        public bool TryPlay(byte[] wave) { Played.Add(wave); return true; }
        public void Stop() { }
        public void Dispose() { }
    }

    internal sealed class Reads(Func<long> generation)
    {
        private DateTimeOffset _now = DateTimeOffset.UtcNow;
        internal void Advance(TimeSpan time) => _now += time;
        internal (BridgeEnvelope Request, BridgeEnvelope Response) List(string kind, params (string Key, string Name)[] spaces)
        {
            var request = BridgeEnvelope.Request("socialSpaces.read", Guid.NewGuid().ToString("N"), generation(),
                new { schemaVersion = 1, operation = "list", kind, limit = 30 }, Owner);
            return (request, BridgeEnvelope.Response(request, new { schemaVersion = 1, data = new {
                items = spaces.Select(s => new { kind, spaceKey = s.Key, name = s.Name, ownerId = Peer, actorId = Me,
                    description = "", joinMode = "OPEN", capacity = 8 }).ToArray(), nextAfter = (long?)null } }));
        }
        internal (BridgeEnvelope Request, BridgeEnvelope Response) History(string kind, string key, long latest,
            long sender = Peer, long lastRead = 0, bool passive = true, TimeSpan? age = null, string body = "fixture body", bool retracted = false)
        {
            object payload = passive
                ? new { schemaVersion = 1, operation = "history", kind, spaceKey = key, limit = 1, passive = true }
                : new { schemaVersion = 1, operation = "history", kind, spaceKey = key, limit = 30 };
            var request = BridgeEnvelope.Request("socialSpaces.read", Guid.NewGuid().ToString("N"), generation(), payload, Owner);
            return (request, BridgeEnvelope.Response(request, new { schemaVersion = 1, data = new {
                conversationId = 5, actorId = Me, latestSequence = latest, lastReadSequence = lastRead,
                messages = latest == 0 ? [] : new[] { new { id = latest, sequence = latest, senderId = sender,
                    clientMessageId = "c" + latest, body, createdAt = _now - (age ?? TimeSpan.Zero), replyToId = (long?)null, retracted } } } }));
        }
    }

    internal static async Task Run()
    {
        Observer();
        await Desktop();
        Sound();
    }

    private static void Observer()
    {
        long generation = 1;
        var reads = new Reads(() => generation);
        var observer = new SpaceMessageObserver();
        bool See((BridgeEnvelope Request, BridgeEnvelope Response) read) => observer.Observe(read.Request, read.Response, generation);

        Check(!See(reads.List("GROUP", ("g1", "Fixture group"))), "A list read is never fresh; it only names spaces");
        Check(!See(reads.History("GROUP", "g1", 4)), "The first sight of a space is its baseline");
        Check(See(reads.History("GROUP", "g1", 5)) && observer.Fresh is { Key: "GROUP:g1", Name: "Fixture group", Party: false, Text: "fixture body" },
            "A newer message from someone else sounds, with the listed name");
        Check(!See(reads.History("GROUP", "g1", 5)), "The same message never sounds twice");
        Check(!See(reads.History("GROUP", "g1", 6, sender: Me)), "Own messages stay quiet");
        Check(!See(reads.History("GROUP", "g1", 7, lastRead: 7)), "A message already read elsewhere stays quiet");
        Check(!See(reads.History("GROUP", "g1", 8, age: TimeSpan.FromMinutes(3))), "A message older than two minutes stays quiet");
        Check(!See(reads.History("GROUP", "g1", 9, passive: false)), "The open page's own read never sounds");
        Check(!See(reads.History("GROUP", "g1", 9)), "...and what the page showed never sounds later");
        Check(!See(reads.History("PARTY", "p1", 2)) && See(reads.History("PARTY", "p1", 3)) &&
            observer.Fresh is { Party: true, Name: null }, "Rooms work the same; an unlisted space has no name");

        Check(!See(reads.History("PARTY", "p1", 4, body: "", retracted: true)), "A message already retracted stays quiet");

        // Failed or foreign reads, and another owner, never sound.
        var failed = reads.History("GROUP", "g1", 10);
        Check(!observer.Observe(failed.Request, BridgeEnvelope.ErrorResponse(failed.Request, new("socialSpaces.unavailable", "x")), generation),
            "A failed read is not fresh");
        Check(See(reads.History("GROUP", "g1", 10)), "A failed read does not move the mark");
        generation = 2;
        Check(!See(reads.History("GROUP", "g1", 12)), "A new session starts from a fresh baseline");
        var stale = reads.History("GROUP", "g1", 13);
        Check(!observer.Observe(stale.Request, stale.Response, 3), "A late read of an older session is ignored");
        Check(!SpaceMessageObserver.Handles(BridgeEnvelope.Request("socialSpaces.read", "x", 1,
            new { schemaVersion = 1, operation = "invitations" }, Owner)), "Invitation pages stay with the room reminder");
        Console.WriteLine("PASS D413 group and room message observer: baseline, others only, unread, recent, page reads quiet");
    }

    private static async Task Desktop()
    {
        var root = Directory.CreateTempSubdirectory("space-message-desktop-").FullName;
        try {
            var sink = new Sink(); var background = true; long generation = 1, sequence = 0;
            using var settings = new NotificationSettingsBridgeDispatcher(root, () => generation, () => background,
                desktop: sink, activationEvent: (g, payload) => BridgeEnvelope.Event("notificationSettings.activated", g, ++sequence, payload),
                desktopSuppressionReason: () => background ? "" : "appForeground");
            async Task Save(int revision, string preview) {
                var result = await settings.DispatchAsync(BridgeEnvelope.Request("notificationSettings.save", Guid.NewGuid().ToString("N"), generation,
                    new { schemaVersion = 1, expectedRevision = revision, inAppEnabled = true, windowsEnabled = true,
                        position = "bottomRight", preview }));
                Check(result.Response.Status == "ok", "Preference write succeeds");
            }
            var reads = new Reads(() => generation);
            Task See((BridgeEnvelope Request, BridgeEnvelope Response) read) => settings.ObserveAsync(read.Request, read.Response, default).AsTask();

            await Save(0, "sourceOnly");
            await See(reads.List("GROUP", ("g1", "Fixture group"), ("g2", "Second group")));
            await See(reads.History("GROUP", "g1", 1)); await See(reads.History("GROUP", "g2", 1));
            await See(reads.History("GROUP", "g1", 2));
            Check(sink.Notices.Count == 1 && sink.Notices[0].SpaceMessage is { Name: "Fixture group", Text: "", Party: false } &&
                sink.Notices[0].QuietDeliveryKind == QuietKind.CardDirect, "Source-only shows the group name, not the text");
            // C7: a group card opens the messages page, not the room page.
            sink.Notices[0].Activated!();
            var consumed = (await settings.DispatchAsync(BridgeEnvelope.Request("notificationSettings.consumeActivation",
                Guid.NewGuid().ToString("N"), generation, new { schemaVersion = 1, activationId = sink.Notices[0].Id.ToString("N") }))).Response;
            Check(consumed.Status == "ok" && consumed.Payload.GetProperty("destination").GetString() == "groupChat",
                "A group message card opens the messages page");
            await See(reads.History("GROUP", "g2", 2));
            Check(sink.Notices.Count == 1, "A second group within ten seconds does not stack another card");

            await Save(1, "fullContent");
            await Task.Delay(NotificationSettingsBridgeDispatcher.SpaceMessageCardWindow + TimeSpan.FromMilliseconds(100));
            await See(reads.History("GROUP", "g1", 3));
            Check(sink.Notices.Count == 2 && sink.Notices[1].SpaceMessage is { Name: "Fixture group", Text: "fixture body" },
                "Full content shows the text");

            var policy = new NotificationPolicyStore(root);
            var snapshot = policy.Read(Owner);
            policy.Save(Owner, snapshot.Revision, Guid.NewGuid().ToString("N"), snapshot.Rules, () => true,
                spaceMessageMode: NotificationSourceMode.DoNotDisturb);
            await Task.Delay(NotificationSettingsBridgeDispatcher.SpaceMessageCardWindow + TimeSpan.FromMilliseconds(100));
            await See(reads.History("GROUP", "g1", 4));
            Check(sink.Notices.Count == 2, "The muted source shows nothing");
            snapshot = policy.Read(Owner);
            policy.Save(Owner, snapshot.Revision, Guid.NewGuid().ToString("N"), snapshot.Rules, () => true,
                spaceMessageMode: NotificationSourceMode.Normal);
            await See(reads.History("GROUP", "g1", 4));
            Check(sink.Notices.Count == 2, "Unmuting never replays a muted message");
            background = false;
            await See(reads.History("GROUP", "g1", 5));
            Check(sink.Notices.Count == 2, "In the foreground no card shows");
            Console.WriteLine("PASS D413 group and room message card: name only, one per 10 s, full content, source mute, foreground");
        } finally { Directory.Delete(root, true); }
    }

    private static void Sound()
    {
        var root = Directory.CreateTempSubdirectory("space-message-sound-").FullName;
        try {
            byte[] Wave(byte sample) { var wave = NotificationAudioTests.Wave(16); wave[44] = sample; return wave; }
            var soft = Wave(1); var message = Wave(3);
            File.WriteAllBytes(Path.Combine(root, "soft.wav"), soft);
            File.WriteAllBytes(Path.Combine(root, "message.wav"), message);
            object Asset(string id, string cue, string file, byte[] wave) => new {
                assetId = id, cueId = cue, fileName = file, tier = "approved", priority = 320,
                sha256 = Convert.ToHexString(SHA256.HashData(wave)) };
            File.WriteAllText(Path.Combine(root, "cue-catalog.v1.json"), JsonSerializer.Serialize(new { schemaVersion = 1, assets = new[] {
                Asset("soft", NotificationAudioCueIds.Soft, "soft.wav", soft),
                Asset("message", NotificationAudioCueIds.Message, "message.wav", message) } }));
            var output = new Output(); var social = true;
            using var audio = new NotificationAudioBridgeDispatcher(root, NotificationAudioCatalog.Load(root), output, () => 1,
                canPlaySocial: () => social, celebration: new StarBridge.HostRuntime.Achievements.AchievementCelebrationActivity());
            new NotificationAudioSettingsStore(root).Save(0, true, 1);
            var reads = new Reads(() => 1);
            void See((BridgeEnvelope Request, BridgeEnvelope Response) read) => audio.ObserveRoomRead(read.Request, read.Response, default);

            See(reads.History("PARTY", "p1", 1));
            Check(output.Played.Count == 0, "The baseline is quiet");
            See(reads.History("PARTY", "p1", 2));
            Check(output.Played.Count == 1 && output.Played[0].SequenceEqual(message), "A new room message plays the message sound");
            social = false;
            Thread.Sleep(1100);
            See(reads.History("PARTY", "p1", 3));
            Check(output.Played.Count == 1, "Where social sounds are not allowed (game, window state) it stays quiet");
            social = true;
            var policy = new NotificationPolicyStore(root);
            var snapshot = policy.Read(Owner);
            policy.Save(Owner, snapshot.Revision, Guid.NewGuid().ToString("N"), snapshot.Rules, () => true,
                spaceMessageMode: NotificationSourceMode.ImportantOnly);
            See(reads.History("PARTY", "p1", 4));
            Check(output.Played.Count == 1, "Important-only mutes chat messages");
            Console.WriteLine("PASS D413 group and room message sound: message cue, social gate, source mode");
        } finally { Directory.Delete(root, true); }
    }
}
