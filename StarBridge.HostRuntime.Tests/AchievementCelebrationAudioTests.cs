using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Notifications;
using System.Security.Cryptography;
using System.Text.Json;

internal static class AchievementCelebrationAudioTests
{
    private sealed class Output : INotificationAudioOutput
    {
        internal byte[]? Wave;
        public bool TryPlay(byte[] wave) { Wave = wave; return true; }
        public void Stop() => Wave = null;
        public void Dispose() => Stop();
    }
    internal static void Run()
    {
        FadeEnvelope();
        var root = Path.Combine(Path.GetTempPath(), "sb-achievement-audio-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var waves = new Dictionary<string, byte[]>();
            foreach (var (cue, sample) in new (string Cue, byte Sample)[]
            {
                ("achievement.unlock", 16), ("achievement.unlock.steel", 32),
                ("achievement.unlock.cyan", 48), ("achievement.unlock.gold", 64)
            })
            {
                var wave = NotificationAudioTests.Wave(16);
                wave[^1] = sample;
                waves.Add(cue, wave);
                File.WriteAllBytes(Path.Combine(root, cue + ".wav"), wave);
            }
            File.WriteAllText(Path.Combine(root, "cue-catalog.v1.json"), JsonSerializer.Serialize(new
            {
                schemaVersion = 1,
                assets = waves.Select(pair => new
                {
                    assetId = pair.Key, cueId = pair.Key, fileName = pair.Key + ".wav",
                    tier = "approved", priority = 320, sha256 = Convert.ToHexString(SHA256.HashData(pair.Value))
                })
            }));
            var settings = new NotificationAudioSettingsStore(root);
            var output = new Output();
            using var audio = new NotificationAudioBridgeDispatcher(root, NotificationAudioCatalog.Load(root), output, () => 1,
                canNotify: () => false, canPlaySocial: () => false);
            Require(!audio.TryPlayAchievement(null, () => true), "Explicitly muted sound remains muted");
            settings.Save(0, true, .5, doNotDisturb: true);
            foreach (var (quality, cue) in new (AchievementQuality? Quality, string Cue)[]
            {
                (AchievementQuality.Steel, "achievement.unlock.steel"),
                (AchievementQuality.Cyan, "achievement.unlock.cyan"),
                (AchievementQuality.Gold, "achievement.unlock.gold"),
                (AchievementQuality.Red, "achievement.unlock.gold"),
                (null, "achievement.unlock.steel")
            })
            {
                Require(audio.TryPlayAchievement(quality, () => true), "Achievement ignores DND and ordinary-message environment suppression");
                Require(output.Wave!.SequenceEqual(NotificationWaveGain.Apply(waves[cue], .5)),
                    $"Expected {cue} with global volume applied once and no runtime fade-in");
                Require(!audio.TryPlayAchievement(AchievementQuality.Gold, () => true), "Single achievement sound track cannot overlap itself");
                audio.StopAchievement();
            }
            Require(output.Wave is null && !audio.TryPlayAchievement(null, () => false), "Expired account cannot play and cancellation stops its sound");
            var currentChecks = 0;
            Require(!audio.TryPlayAchievement(AchievementQuality.Cyan, () => ++currentChecks == 1) && currentChecks == 2 && output.Wave is null,
                "Account expiry during preparation cancels before playback");
            settings.Save(1, true, 0, doNotDisturb: true);
            Require(!audio.TryPlayAchievement(null, () => true), "Zero volume still mutes achievement sound");
            settings.Save(2, true, .5);

            var goldPath = Path.Combine(root, "achievement.unlock.gold.wav");
            File.Delete(goldPath);
            Require(audio.TryPlayAchievement(AchievementQuality.Gold, () => true) &&
                output.Wave!.SequenceEqual(NotificationWaveGain.Apply(waves["achievement.unlock"], .5)),
                "A missing quality WAV falls back to F1 with one gain");
            audio.StopAchievement();

            File.WriteAllBytes(goldPath, waves["achievement.unlock"]);
            Require(!audio.TryPlayAchievement(AchievementQuality.Gold, () => true) && output.Wave is null,
                "A valid WAV with the wrong hash must not fall back to F1");
            File.WriteAllBytes(goldPath, [1, 2, 3]);
            Require(!audio.TryPlayAchievement(AchievementQuality.Gold, () => true) && output.Wave is null,
                "A corrupt quality WAV must not fall back to F1");
            File.Delete(goldPath);
            File.WriteAllBytes(Path.Combine(root, "achievement.unlock.wav"), [1, 2, 3]);
            Require(!audio.TryPlayAchievement(AchievementQuality.Gold, () => true), "Corrupt fallback audio cannot bypass verified asset integrity");
        }
        finally { Directory.Delete(root, true); }
    }
    internal static void FadeEnvelope()
    {
        foreach (var bits in new[] { 16, 24 })
        {
            const int rate = 48000, channels = 2, frames = 9600;
            using var stream = new MemoryStream();
            using (var writer = new BinaryWriter(stream, System.Text.Encoding.UTF8, leaveOpen: true))
            {
                var block = channels * bits / 8;
                writer.Write("RIFF"u8); writer.Write(36 + frames * block); writer.Write("WAVEfmt "u8);
                writer.Write(16); writer.Write((ushort)1); writer.Write((ushort)channels); writer.Write(rate);
                writer.Write(rate * block); writer.Write((ushort)block); writer.Write((ushort)bits);
                writer.Write("data"u8); writer.Write(frames * block);
                for (var frame = 0; frame < frames; frame++) for (var channel = 0; channel < channels; channel++)
                    if (bits == 16) writer.Write((short)16000); else writer.Write(new byte[] { 0, 0, 64 });
            }
            var original = stream.ToArray(); var before = (byte[])original.Clone();
            var plain = NotificationWaveGain.Apply(original, .7);
            var faded = NotificationWaveGain.Apply(original, .7, 160);
            var bytes = bits / 8; var fadeEnd = 44 + (rate * 160 / 1000) * channels * bytes;
            Require(faded.AsSpan(44, channels * bytes).ToArray().All(b => b == 0), "Fade starts at silence on both channels");
            Require(faded.AsSpan(44 + 3840 * channels * bytes, bytes).SequenceEqual(faded.AsSpan(44 + 3840 * channels * bytes + bytes, bytes)),
                "Fade uses the same frame envelope for left and right channels");
            Require(!faded.AsSpan(44 + 3840 * channels * bytes, bytes).SequenceEqual(plain.AsSpan(44 + 3840 * channels * bytes, bytes)),
                "Mid-fade samples are attenuated");
            Require(faded.AsSpan(fadeEnd).SequenceEqual(plain.AsSpan(fadeEnd)), "Everything after 160ms is exactly the original one-gain playback");
            Require(faded.Length == original.Length && faded.AsSpan(0, 44).SequenceEqual(original.AsSpan(0, 44)) && original.SequenceEqual(before),
                "Fade preserves source, WAV metadata, duration and timing");
        }
    }
    private static void Require(bool value, string message) { if (!value) throw new Exception(message); }
}
