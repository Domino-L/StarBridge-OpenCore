using System.Text.Json;

namespace StarBridge.HostRuntime.Notifications;

internal sealed record AchievementReminderSettings(bool Card = true, bool Sound = true, string Position = "bottomRight")
{
    internal static readonly AchievementReminderSettings Default = new();
}

public sealed partial class NotificationSettingsBridgeDispatcher
{
    private static readonly string[] AchievementFields = ["achievementCard", "achievementSound", "achievementPosition"];
    private static string AchievementRemindersPath(string root) =>
        Path.Combine(Path.GetFullPath(root), "achievement-reminders.v1.json");

    // Playback reads one immutable snapshot without taking the settings lock on the overlay thread.
    private volatile AchievementReminderSettings _achievementReminders = ReadInitialAchievementReminders(dataRoot);
    internal AchievementReminderSettings AchievementReminders() => _achievementReminders;

    private static AchievementReminderSettings ParseAchievementReminders(JsonElement root, AchievementReminderSettings current)
    {
        var position = root.TryGetProperty("achievementPosition", out var corner) ? corner.GetString() : current.Position;
        if (!ValidPosition(position)) throw new ArgumentException("Invalid achievement position.");
        return new(
            root.TryGetProperty("achievementCard", out var card) ? card.GetBoolean() : current.Card,
            root.TryGetProperty("achievementSound", out var sound) ? sound.GetBoolean() : current.Sound,
            position!);
    }

    private static AchievementReminderSettings ReadInitialAchievementReminders(string root)
    {
        try
        {
            var bytes = ReadReminderFile(AchievementRemindersPath(root));
            if (bytes is null) return AchievementReminderSettings.Default;
            using var json = JsonDocument.Parse(bytes);
            var data = json.RootElement;
            Fields(data, ["schemaVersion", "revision", .. AchievementFields.Where(field => data.TryGetProperty(field, out _))]);
            if (data.GetProperty("schemaVersion").GetInt32() != 1 || !Committed(data, root))
                return AchievementReminderSettings.Default;
            return ParseAchievementReminders(data, AchievementReminderSettings.Default);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException or
            JsonException or InvalidOperationException or ArgumentException or FormatException)
        {
            return AchievementReminderSettings.Default;
        }
    }

    // The main file is the revision commit point for both optional files. Unwind
    // them in reverse order on failure, then publish only a committed snapshot.
    private void WritePreferences(LocalNotificationSettings settings, bool? events, AchievementReminderSettings achievements)
    {
        var root = Path.GetDirectoryName(_path)!;
        var revision = settings.Revision;
        void Commit()
        {
            if (events is not { } enabled) { Write(settings); return; }
            WriteReminderFile(EventRemindersPath(root),
                JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, enabled, revision }),
                () => Write(settings), () => _eventRemindersEnabled = false);
        }

        if (achievements == _achievementReminders) { Commit(); return; }
        WriteReminderFile(AchievementRemindersPath(root), JsonSerializer.SerializeToUtf8Bytes(new
        {
            schemaVersion = 1, revision, achievementCard = achievements.Card,
            achievementSound = achievements.Sound, achievementPosition = achievements.Position
        }), Commit, () => _achievementReminders = new(Card: false));
        _achievementReminders = achievements;
    }
}
