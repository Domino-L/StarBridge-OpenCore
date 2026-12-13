using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Notifications;

public sealed partial class NotificationSettingsBridgeDispatcher
{
    internal const string EventRemindersField = "eventRemindersEnabled";

    // The schedule reminder switch lives in its own file, not in notification-settings.v1.json: that file is
    // read with an exact field list, so an older host rolled back onto it would fail to read every setting.
    private static string EventRemindersPath(string root) =>
        Path.Combine(Path.GetFullPath(root), "activity-event-reminders.v1.json");

    private volatile bool _eventRemindersEnabled = ReadInitialEventReminders(dataRoot);
    internal event Action? EventRemindersReenabled;

    internal bool EventRemindersEnabled() => !_disposed && _eventRemindersEnabled;

    private static bool ReadInitialEventReminders(string root)
    {
        try
        {
            var original = ReadEventRemindersFile(EventRemindersPath(root));
            if (original is null) return true;
            using var json = JsonDocument.Parse(original);
            var settings = json.RootElement;
            return settings.ValueKind == JsonValueKind.Object &&
                settings.EnumerateObject().Count(field => field.NameEquals("schemaVersion") || field.NameEquals("enabled")) == 2 &&
                settings.TryGetProperty("schemaVersion", out var version) && version.ValueKind == JsonValueKind.Number &&
                version.TryGetInt32(out var number) && number == 1 &&
                settings.TryGetProperty("enabled", out var value) && value.ValueKind == JsonValueKind.True &&
                Committed(settings, root);
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or JsonException) { return false; }
    }

    // The switch file records the settings revision it was saved with. A file newer than the main settings
    // file belongs to a save that never completed (process exit or failed rollback): reminders stay off.
    // An older Host saving later only raises the main revision, so the switch is still trusted then.
    private static bool Committed(JsonElement settings, string root)
    {
        if (!settings.TryGetProperty("revision", out var saved)) return true;
        if (saved.ValueKind != JsonValueKind.Number || !saved.TryGetInt32(out var revision) || revision < 0) return false;
        var main = ReadEventRemindersFile(Path.Combine(Path.GetFullPath(root), "notification-settings.v1.json"));
        if (main is null) return revision == 0;
        using var json = JsonDocument.Parse(main);
        return json.RootElement.ValueKind == JsonValueKind.Object &&
            json.RootElement.TryGetProperty("revision", out var current) && current.ValueKind == JsonValueKind.Number &&
            current.TryGetInt32(out var mainRevision) && revision <= mainRevision;
    }

    private static byte[]? ReadEventRemindersFile(string path)
    {
        try
        {
            var attributes = File.GetAttributes(path);
            if ((attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0 ||
                new FileInfo(path).Length > 4096) throw new InvalidDataException();
            return File.ReadAllBytes(path);
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return null; }
    }

    private void WriteWithEventReminders(LocalNotificationSettings settings, bool enabled)
    {
        var path = EventRemindersPath(Path.GetDirectoryName(_path)!);
        var original = ReadEventRemindersFile(path);
        WriteSettingsFile(path, JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, enabled, revision = settings.Revision }));
        try { Write(settings); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            try
            {
                if (original is null) File.Delete(path);
                else WriteSettingsFile(path, original);
            }
            catch (Exception rollbackError) when (rollbackError is IOException or UnauthorizedAccessException)
            {
                _eventRemindersEnabled = false;
                throw new IOException("Activity reminder settings could not be restored.", new AggregateException(error, rollbackError));
            }
            throw;
        }
    }

    internal async Task PresentActivityReminderAsync(ActivityReminderDelivery delivery, CancellationToken token)
    {
        var schedule = delivery.Poll.Key.Event;
        bool DeliveryCurrent() => !token.IsCancellationRequested && delivery.IsCurrent();
        if (desktop is null || !DeliveryCurrent()) return;
        DesktopNotification notice;
        long epoch;
        lock (_gate)
        {
            if (_disposed || !AdmitQuiet(QuietKind.CardActivity)) return;
            epoch = Interlocked.Read(ref _reminderEpoch);
            var settings = Read();
            if (!settings.WindowsEnabled || schedule && !EventRemindersEnabled()) return;
            notice = CreateDesktop(Guid.NewGuid(), false, 0, 0, settings, Current) with
            {
                Activated = null,
                BackgroundOnly = false,
                ShowDuringQuiet = false,
                PresentUntil = delivery.Poll.LocalClose,
                Reminder = schedule
                    ? new("组织活动", "日程即将开始", EventReminderBody(delivery.Poll.Title))
                    : new("组织活动", "投票即将截止", "这项投票将在一小时内截止。")
            };
        }
        if (Current()) await desktop.TryPresentDetailedAsync(notice, token).ConfigureAwait(false);

        bool Current()
        {
            if (!DeliveryCurrent()) return false;
            lock (_gate)
                return !_disposed && epoch == Interlocked.Read(ref _reminderEpoch) && Read().WindowsEnabled &&
                    (!schedule || EventRemindersEnabled());
        }
    }

    private static string EventReminderBody(string? title)
    {
        var name = string.IsNullOrWhiteSpace(title) ? "你报名的日程" : title.Trim();
        if (name.Length > 60) name = name[..59] + "…";
        return name + " 30 分钟后开始";
    }
}
