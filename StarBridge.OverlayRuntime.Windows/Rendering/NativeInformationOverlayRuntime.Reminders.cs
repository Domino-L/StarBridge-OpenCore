namespace StarBridge.Desktop;

using System.Windows.Threading;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Notifications;

public sealed partial class NativeInformationOverlayRuntime
{
    // A room reminder holds the top slot; a direct message flies as its own barrage line.
    // Each keeps its own state so one never hides the other from preview revocation.
    private GlobalQuietRuntime? GlobalQuiet { get; }
    private bool QuietAllows(QuietKind kind) => GlobalQuiet is null || GlobalQuiet.Peek(kind) == QuietAdmission.Allow;

    private InformationOverlayReminder? _activeReminder;
    private InformationOverlayReminder? _activeDirectMessage;
    private bool _activeDirectMessageIncludesPreview;
    private static readonly TimeSpan ReminderFrameTimeout = TimeSpan.FromMilliseconds(600);

    public async ValueTask<bool> TryPresentAsync(InformationOverlayReminder reminder, CancellationToken cancellationToken)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return false;
        try
        {
            var operation = dispatcher.InvokeAsync(PresentOnControlThread, DispatcherPriority.Send, cancellationToken);
            var (accepted, drawn) = await operation.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
            if (!accepted || drawn is null) return false;
            return await drawn.WaitAsync(ReminderFrameTimeout, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception)
        {
            cancellationToken.ThrowIfCancellationRequested();
            return false;
        }

        (bool Accepted, Task<bool>? Drawn) PresentOnControlThread()
        {
            cancellationToken.ThrowIfCancellationRequested();
            // A rally holds the top slot until answered or over, open overlay or not.
            if (reminder.Rally != null)
            {
                if (!QuietAllows(QuietKind.RallyBanner)) return (false, null);
                // Only a frame published by this call counts (review: a stale window's frame did).
                var rallyDrawn = PresentRallyFrameOnControlThread(reminder);
                return (rallyDrawn is not null, rallyDrawn);
            }
            if (!QuietAllows(reminder.DirectMessage is null ? QuietKind.OverlayRoom : QuietKind.OverlayDirect)) return (false, null);
            if (_disposed || _workspace is null || _window is not { IsVisible: true } window ||
                !CanPresentReminder(reminder, _workspace.Settings, StarCitizenProcessProbe.IsForeground(), true)) return (false, null);
            var language = _workspace.Language;
            // Direct messages stay out of the top slot: a barrage line, or the unread mark.
            if (reminder.DirectMessage != null)
            {
                var (line, text) = DirectMessageBarrageCopy(reminder, language, _workspace.Settings.CommunicationMessagePreview);
                if (!window.ShowDirectMessage(reminder.Id, line, text)) return (false, null);
                var directMessageFrame = window.LastPublishedFrameDrawn;
                _activeDirectMessage = reminder;
                _activeDirectMessageIncludesPreview = reminder.DirectMessage is { Text.Length: > 0 } &&
                    reminder.Preview == "fullContent" && _workspace.Settings.CommunicationMessagePreview;
                return (true, directMessageFrame);
            }
            if (!ShowRoomReminder(window, reminder, language)) return (false, null);
            var reminderFrame = window.LastPublishedFrameDrawn;
            _activeReminder = reminder;
            return (true, reminderFrame);
        }
    }

    // Room invitations, join requests and group invitations. False when the look does not draw them: the client then shows its card.
    internal static bool ShowRoomReminder(OverlayCompositionHudWindow window, InformationOverlayReminder reminder, string language)
    {
        if (!window.DrawsRoomReminder) return false;
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var traditional = language.Equals("zh-TW", StringComparison.OrdinalIgnoreCase) ||
            language.Equals("zh-Hant", StringComparison.OrdinalIgnoreCase);
        var hidden = reminder.Preview == "hiddenDetails";
        var title = hidden ? traditional ? "SCM 星海艦橋" : zh ? "SCM 星海舰桥" : "SCM StarBridge" : traditional ? "房間提醒" : zh ? "房间提醒" : "Room reminder";
        var detail = hidden ? (traditional ? "你有新的提醒" : zh ? "你有新的提醒" : "You have a new notification")
            : reminder.Preview != "fullContent" ? (traditional ? "有新的房間邀請或加入申請" : zh ? "有新的房间邀请或加入申请" : "New room invitations or join requests")
            : traditional ? $"新邀請 {reminder.Invitations} · 新加入申請 {reminder.Applications}"
            : zh ? $"新邀请 {reminder.Invitations} · 新加入申请 {reminder.Applications}"
            : $"New invitations: {reminder.Invitations} · Join requests: {reminder.Applications}";
        if (reminder.GroupInvitations > 0 && !hidden)
        {
            // D389: group invitations have their own wording; room counts stay when both arrive.
            var groupsOnly = reminder.Invitations + reminder.Applications == 0;
            if (groupsOnly) title = traditional ? "群邀請" : zh ? "群邀请" : "Group invitation";
            detail = reminder.Preview != "fullContent"
                ? groupsOnly ? (traditional ? "有新的群邀請" : zh ? "有新的群邀请" : "New group invitations")
                    : (traditional ? "有新的房間請求或群邀請" : zh ? "有新的房间请求或群邀请" : "New room requests or group invitations")
                : groupsOnly ? (traditional ? $"新群邀請 {reminder.GroupInvitations}" : zh ? $"新群邀请 {reminder.GroupInvitations}" : $"Group invitations: {reminder.GroupInvitations}")
                : detail + (traditional ? $" · 群邀請 {reminder.GroupInvitations}" : zh ? $" · 群邀请 {reminder.GroupInvitations}" : $" · Group invitations: {reminder.GroupInvitations}");
        }
        return window.TryShowLiveCommunicationEvent(reminder.Id, title, detail);
    }

    internal static bool CanPresentReminder(InformationOverlayReminder reminder,
        StarBridge.Core.Overlay.OverlayDisplaySettings settings, bool gameForeground, bool visible) =>
        reminder.IsCurrent() && gameForeground && visible && (reminder.DirectMessage != null || settings.ShowNotice) &&
        (reminder.DirectMessage == null || settings.CommunicationFriendEvents);

    // The barrage line: the sender only, unless both preview switches allow the text.
    internal static (string Title, string Detail) DirectMessageBarrageCopy(
        InformationOverlayReminder reminder, string language, bool includeMessagePreview)
    {
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var traditional = language is "zh-Hant" or "zh-TW";
        if (reminder.Preview == "hiddenDetails")
            return ("✉ StarBridge", zh ? "你有新的提醒" : "You have a new notification");
        var message = reminder.DirectMessage!;
        if (message.Conversations != 1 || string.IsNullOrWhiteSpace(message.Callsign))
            return (traditional ? "✉ 私訊" : zh ? "✉ 私信" : "✉ Direct messages",
                traditional ? $"{message.Conversations} 個對話有新私訊" : zh ? $"{message.Conversations} 个会话有新私信" : $"New messages in {message.Conversations} conversations");
        var detail = includeMessagePreview && reminder.Preview == "fullContent" && !string.IsNullOrWhiteSpace(message.Text)
            ? message.Text : traditional ? "發來新的私訊" : zh ? "发来新的私信" : "sent you a direct message";
        return ("✉ " + message.Callsign, detail);
    }

    public void ClearReminder()
    {
        var dispatcher = _dispatcher;
        if (dispatcher is null || dispatcher.HasShutdownStarted || dispatcher.HasShutdownFinished) return;
        // Never wait while the settings owner is holding its lock.
        dispatcher.BeginInvoke(ClearReminderOnControlThread, DispatcherPriority.Send);
    }

    // The Host's clear covers everything the overlay shows for it.
    private void ClearReminderOnControlThread()
    {
        ClearRoomReminder();
        ClearDirectMessageReminder();
    }

    private void ClearRoomReminder()
    {
        if (_activeReminder is not { } reminder) return;
        _activeReminder = null;
        _window?.ClearLiveCommunicationEvent(reminder.Id);
    }

    private void ClearDirectMessageReminder()
    {
        if (_activeDirectMessage is not { } reminder) return;
        _activeDirectMessage = null;
        _activeDirectMessageIncludesPreview = false;
        _window?.ClearDirectMessage(reminder.Id);
    }

    private void ValidateReminder(bool gameForeground)
    {
        if (_activeReminder is { } reminder && (!gameForeground || !QuietAllows(QuietKind.OverlayRoom) || !reminder.IsCurrent() || _workspace?.Settings.ShowNotice != true))
            ClearRoomReminder();
        if (_activeDirectMessage is { } message && (!gameForeground || !QuietAllows(QuietKind.OverlayDirect) || !message.IsCurrent()))
            ClearDirectMessageReminder();
        RevokeReminderPreview();
    }

    private void RevokeReminderPreview()
    {
        if (_activeDirectMessage is not null && (_workspace?.Settings.CommunicationFriendEvents != true ||
            _activeDirectMessageIncludesPreview && _workspace?.Settings.CommunicationMessagePreview != true))
            ClearDirectMessageReminder();
    }
}
