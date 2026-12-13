namespace StarBridge.HostRuntime.Overlay;

// Only trusted Host events cross this seam; Flutter cannot supply text or ownership.
public sealed record InformationOverlayReminder(Guid Id, int Invitations, int Applications,
    string Preview, Func<bool> IsCurrent)
{
    public Notifications.DirectMessageNotificationContent? DirectMessage { get; init; }
    public InformationOverlayRallyContent? Rally { get; init; }
    /// D389: SCM Core group invitations, apart from room invitations.
    public int GroupInvitations { get; init; }
}

public sealed record InformationOverlayRallyContent(string Text, DateTimeOffset ExpiresAt, bool Sample = false,
    string AcceptBinding = TemporaryHotkeyDefaults.Accept, string DeclineBinding = TemporaryHotkeyDefaults.Decline);

public interface IInformationOverlayReminderSink
{
    // True means submitted to the existing visible renderer, not proof of a visible frame.
    // Never opens a window, queues for later, plays audio, or changes unread/business state.
    ValueTask<bool> TryPresentAsync(InformationOverlayReminder reminder, CancellationToken cancellationToken);
    void ClearReminder();
}

// Unread direct messages as a quiet mark, never a notice. Callsign is empty when the
// preview hides details or more than one conversation is unread.
public sealed record InformationOverlayDirectUnread(int Conversations, string Callsign)
{
    public Func<bool>? CanShow { get; init; }
}

public interface IInformationOverlayDirectUnreadSink
{
    // Null clears the mark: everything read, source muted, signed out or overlay reminders off.
    void UpdateDirectUnread(InformationOverlayDirectUnread? unread);
}
