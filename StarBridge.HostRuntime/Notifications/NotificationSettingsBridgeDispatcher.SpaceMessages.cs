namespace StarBridge.HostRuntime.Notifications;

using StarBridge.NativeBridge;

public sealed partial class NotificationSettingsBridgeDispatcher
{
    /// D413: a busy group must not stack cards; one group/room message card per window.
    internal static readonly TimeSpan SpaceMessageCardWindow = TimeSpan.FromSeconds(10);
    private readonly SpaceMessageObserver _spaceMessages = new();
    private long _spaceMessageCardAt;

    // D413: a fresh SCM Core group or room message shows "name · new message" on the
    // desktop card (text only with full-content previews). The sound is the audio
    // dispatcher's; both observe the same completed reads.
    private async ValueTask<BridgeEnvelope> ObserveSpaceMessageAsync(BridgeEnvelope request, BridgeEnvelope response, CancellationToken token)
    {
        string? trace = null;
        void RecordDesktop(NotificationDeliveryStage stage, string? result = null) =>
            _delivery.Record(NotificationDeliveryChannel.Desktop, stage, trace, desktop?.DiagnosticTransport, result);
        DesktopNotification? notice = null;
        lock (_gate) {
            if (_disposed || token.IsCancellationRequested || request.SessionGeneration != generation()) return response;
            // Consume the sequence before any preference, foreground or system gate.
            if (!_spaceMessages.Observe(request, response, generation()) || _spaceMessages.Fresh is not { } fresh) return response;
            trace = NotificationDeliveryJournal.TraceFor(request);
            RecordDesktop(NotificationDeliveryStage.FreshEvent);
            if (_spaceMessageCardAt != 0 && System.Diagnostics.Stopwatch.GetElapsedTime(_spaceMessageCardAt) < SpaceMessageCardWindow) {
                RecordDesktop(NotificationDeliveryStage.Throttled); return response;
            }
            if (!AdmitQuiet(QuietKind.CardDirect)) return response;
            try {
                var settings = Read();
                var owner = request.AccountContext;
                if (owner is null || !NotificationSourcePolicy.Allows(
                    _policies.Read(owner).For(NotificationPolicySnapshot.SpaceMessagesSource), NotificationEventKind.OrganizationChat)) {
                    RecordDesktop(NotificationDeliveryStage.SourceMuted); return response;
                }
                var reason = SocialSuppressionReason("spaceMessage");
                if (!settings.WindowsEnabled || desktop == null) { RecordDesktop(NotificationDeliveryStage.ChannelDisabled); return response; }
                if (reason.Length != 0) { RecordDesktop(NotificationDeliveryStage.EnvironmentSuppressed, reason); return response; }
                var id = Guid.NewGuid();
                var epoch = Interlocked.Read(ref _policyEpoch);
                var started = System.Diagnostics.Stopwatch.GetTimestamp();
                bool Current() => !_disposed && epoch == Interlocked.Read(ref _policyEpoch) &&
                    request.SessionGeneration == generation() &&
                    System.Diagnostics.Stopwatch.GetElapsedTime(started) < TimeSpan.FromSeconds(30) &&
                    PeekQuiet(QuietKind.CardDirect);
                notice = CreateDesktop(id, false, 0, 0, settings, Current) with {
                    Diagnostic = outcome => RecordDesktop(NotificationDeliveryStage.NativeLifecycle, outcome),
                    SpaceMessage = new(settings.Preview == "hiddenDetails" ? "" : fresh.Name ?? "",
                        settings.Preview == "fullContent" ? fresh.Text : "", fresh.Party),
                    // C7: a group opens in the messages page; a room on the Core room page.
                    Activated = activationEvent == null ? null : fresh.Party ? () => Activate(id, Current)
                        : () => Activate(id, Current, "groupChat", reference: fresh.Key["GROUP:".Length..])
                };
                _spaceMessageCardAt = started;
            } catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException or
                InvalidDataException or InvalidOperationException or KeyNotFoundException or
                StarBridge.HostRuntime.Settings.ApplicationPreferencesException) {
                RecordDesktop(NotificationDeliveryStage.Failed);
                return response;
            }
        }
        if (token.IsCancellationRequested || notice == null || !notice.IsCurrent()) return response;
        try {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(1));
            var result = await desktop!.TryPresentDetailedAsync(notice, deadline.Token).ConfigureAwait(false);
            RecordDesktop(result.Submitted ? NotificationDeliveryStage.NativeAccepted : NotificationDeliveryStage.NativeRejected,
                result.DiagnosticOutcome ?? result.Reason);
        } catch (Exception) {
            RecordDesktop(NotificationDeliveryStage.Failed);
            // Uncertain native delivery must never replay a consumed message.
        }
        return response;
    }
}
