using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// 0.7.4 (D396): invitations/requests and messages each have their own cue,
// each previews on its own, and both fall back to notify.soft when missing.
internal static class NotificationCueRoutingTests
{
    private sealed class Output : INotificationAudioOutput {
        internal readonly List<byte[]> Played = [];
        public bool TryPlay(byte[] wave) { Played.Add(wave); return true; }
        public void Stop() { }
        public void Dispose() { }
    }
    private sealed class Clock : TimeProvider {
        private long _ticks;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => _ticks;
        internal void Advance(TimeSpan time) => _ticks += time.Ticks;
    }
    private sealed class Domain : IBridgeRequestDispatcher {
        internal object Value = new { };
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default) =>
            ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request, Value), []));
        public void Dispose() { }
    }
    private static void Check(bool value, string message) {
        if (!value) throw new InvalidOperationException(message);
    }
    private static byte[] Variant(byte sample) {
        var wave = NotificationAudioTests.Wave(16);
        wave[44] = sample;
        return wave;
    }

    internal static async Task Run()
    {
        var root = Directory.CreateTempSubdirectory("notify-cue-routing-").FullName;
        try {
            var soft = Variant(1); var invite = Variant(2); var message = Variant(3);
            File.WriteAllBytes(Path.Combine(root, "soft.wav"), soft);
            File.WriteAllBytes(Path.Combine(root, "invite.wav"), invite);
            File.WriteAllBytes(Path.Combine(root, "message.wav"), message);
            object Asset(string id, string cue, string file, byte[] wave) => new {
                assetId = id, cueId = cue, fileName = file, tier = "approved", priority = 320,
                sha256 = Convert.ToHexString(SHA256.HashData(wave)) };
            File.WriteAllText(Path.Combine(root, "cue-catalog.v1.json"), JsonSerializer.Serialize(new { schemaVersion = 1, assets = new[] {
                Asset("soft", NotificationAudioCueIds.Soft, "soft.wav", soft),
                Asset("invite", NotificationAudioCueIds.Invite, "invite.wav", invite),
                Asset("message", NotificationAudioCueIds.Message, "message.wav", message),
            }}));
            var output = new Output(); var time = new Clock();
            using var audio = new NotificationAudioBridgeDispatcher(root, NotificationAudioCatalog.Load(root), output, () => 1,
                time: time, canPlaySocial: () => true, celebration: new StarBridge.HostRuntime.Achievements.AchievementCelebrationActivity());
            new NotificationAudioSettingsStore(root).Save(0, true, 1);
            async Task<byte[]?> Preview(string cue) {
                var before = output.Played.Count;
                var response = (await audio.DispatchAsync(BridgeEnvelope.Request("notificationAudio.preview",
                    Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1, cueId = cue }))).Response;
                Check(response.Status == "ok" && response.Payload.GetProperty("cueId").GetString() == cue, $"Preview {cue} answers for its cue");
                return output.Played.Count > before ? output.Played.Last() : null;
            }

            Check((await Preview(NotificationAudioCueIds.Invite))?.SequenceEqual(invite) == true, "The invite preview plays the invite sound");
            Check((await Preview(NotificationAudioCueIds.Message))?.SequenceEqual(message) == true, "The message preview plays the message sound");
            Check((await Preview(NotificationAudioCueIds.Soft))?.SequenceEqual(soft) == true, "The ordinary preview is unchanged");

            // Automatic sounds wait a second after any playback, previews included.
            time.Advance(TimeSpan.FromSeconds(2));
            Check(audio.TryPlayTrade(true, () => true) && output.Played.Last().SequenceEqual(message), "Trade chat plays the message sound");
            time.Advance(TimeSpan.FromSeconds(2));

            // Observed reads through the real composite dispatcher: a private
            // message plays the message sound, a friend request the invite sound.
            var domain = new Domain();
            using var composite = new CompositeBridgeDispatcher(domain, domain, domain, audio: audio);
            var owner = new BridgeAccountContext("fixture", "fixture", "fixture");
            var start = DateTimeOffset.UtcNow;
            async Task Direct(int second, int sequence) {
                time.Advance(TimeSpan.FromSeconds(2));
                domain.Value = new { schemaVersion = 1, serverTime = start.AddSeconds(second), conversations = new[] {
                    new { conversationKey = new string('a', 64), latestSequence = sequence,
                        unreadCount = 1, lastMessageIncoming = true, lastMessageAt = start.AddSeconds(second) } } };
                await composite.DispatchAsync(BridgeEnvelope.Request("directMessages.read", Guid.NewGuid().ToString("N"), 1,
                    new { schemaVersion = 1 }, owner));
            }
            async Task Friend(int second, char key) {
                time.Advance(TimeSpan.FromSeconds(2));
                domain.Value = new { schemaVersion = 1, updatedAt = start.AddSeconds(second), items = new[] {
                    new { eventKey = new string(key, 64), actionTarget = "friend_requests", createdAt = start.AddSeconds(second), read = false, isAvailable = true } } };
                await composite.DispatchAsync(BridgeEnvelope.Request("notificationInbox.read", Guid.NewGuid().ToString("N"), 1,
                    new { schemaVersion = 1 }, owner));
            }
            await Direct(0, 1);
            var played = output.Played.Count;
            await Direct(1, 2);
            Check(output.Played.Count == played + 1 && output.Played.Last().SequenceEqual(message), "A fresh private message plays the message sound");
            await Friend(2, 'a'); await Friend(3, 'b');
            Check(output.Played.Count == played + 2 && output.Played.Last().SequenceEqual(invite), "A fresh friend request plays the invite sound");

            File.Delete(Path.Combine(root, "invite.wav"));
            File.Delete(Path.Combine(root, "message.wav"));
            Check((await Preview(NotificationAudioCueIds.Invite))?.SequenceEqual(soft) == true, "A missing invite file previews the ordinary sound");
            Check((await Preview(NotificationAudioCueIds.Message))?.SequenceEqual(soft) == true, "A missing message file previews the ordinary sound");
            time.Advance(TimeSpan.FromSeconds(2));
            Check(audio.TryPlayTrade(true, () => true) && output.Played.Last().SequenceEqual(soft), "A missing message file falls back for trade chat");
            Console.WriteLine("PASS notification cue routing: invite and message cues, previews, soft fallback");
        }
        finally { Directory.Delete(root, true); }
        await Rally();
    }

    // 0.7.4: the official fleet rally (and its settings preview, the same path)
    // plays the final notify.rally; without the file it keeps the old borrowed
    // notify.action candidate.
    private static Task Rally()
    {
        var root = Directory.CreateTempSubdirectory("notify-rally-cue-").FullName;
        try {
            var action = Variant(4); var rally = Variant(5);
            File.WriteAllBytes(Path.Combine(root, "action.wav"), action);
            File.WriteAllBytes(Path.Combine(root, "rally.wav"), rally);
            object Asset(string id, string cue, string file, string tier, int priority, byte[] wave) => new {
                assetId = id, cueId = cue, fileName = file, tier, priority,
                sha256 = Convert.ToHexString(SHA256.HashData(wave)) };
            File.WriteAllText(Path.Combine(root, "cue-catalog.v1.json"), JsonSerializer.Serialize(new { schemaVersion = 1, assets = new[] {
                Asset("action", NotificationAudioCueIds.Action, "action.wav", "candidate", 220, action),
                Asset("rally", NotificationAudioCueIds.Rally, "rally.wav", "approved", 340, rally),
            }}));
            var output = new Output(); var time = new Clock();
            using var audio = new NotificationAudioBridgeDispatcher(root, NotificationAudioCatalog.Load(root), output, () => 1,
                time: time, canPlaySocial: () => true, celebration: new StarBridge.HostRuntime.Achievements.AchievementCelebrationActivity());
            new NotificationAudioSettingsStore(root).Save(0, true, 1);
            Check(audio.TryPlayRally(() => true) && output.Played.Last().SequenceEqual(rally), "A rally plays the final rally sound");
            time.Advance(TimeSpan.FromSeconds(30));
            File.Delete(Path.Combine(root, "rally.wav"));
            Check(audio.TryPlayRally(() => true) && output.Played.Last().SequenceEqual(action), "Without the rally file it keeps the old sound");
            Console.WriteLine("PASS rally cue: notify.rally, falling back to the old notify.action");
        }
        finally { Directory.Delete(root, true); }
        return Task.CompletedTask;
    }
}
