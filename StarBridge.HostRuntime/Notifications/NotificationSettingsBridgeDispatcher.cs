namespace StarBridge.HostRuntime.Notifications;

using System.Text.Json;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Overlay;

internal sealed record LocalNotificationSettings(int SchemaVersion = 1, int Revision = 0,
    bool InAppEnabled = true, string Position = "bottomRight", string Preview = "sourceOnly", bool WindowsEnabled = false,
    bool OverlayEnabled = true, bool DirectMessageWindowsEnabled = false, bool TradeWindowsEnabled = true,
    [property: System.Text.Json.Serialization.JsonPropertyName("rallyAlerts")] bool RallyAlertsEnabled = true,
    string RallyAcceptBinding = TemporaryHotkeyDefaults.Accept, string RallyDeclineBinding = TemporaryHotkeyDefaults.Decline);
internal sealed class NotificationSettingsConflictException : Exception;

// Device-local visual channels. No account/source policy or sound duplication.
public sealed partial class NotificationSettingsBridgeDispatcher(string dataRoot, Func<long> generation, Func<bool>? canNotifyDesktop = null,
    IInformationOverlayReminderSink? overlay = null, IDesktopNotificationSink? desktop = null,
    Func<long, object, BridgeEnvelope>? activationEvent = null,
    Func<long, object, BridgeEnvelope>? socialEvent = null,
    Func<BridgeAccountContext, CancellationToken, Task<GameIdentityNotificationPolicy>>? gameIdentityPolicy = null,
    Func<bool>? canNotifyGameIdentity = null,
    Func<BridgeAccountContext, GameIdentityNotificationPolicy, bool>? isGameIdentityCurrent = null,
    Func<string>? desktopSuppressionReason = null, IRallyBannerSink? rallyBanner = null,
    Func<Func<bool>, bool>? playRally = null, TimeProvider? time = null,
    ISafeHotkeyRuntime? hotkeys = null, Func<long, string, object, BridgeEnvelope>? hostEvent = null,
    IInformationOverlayDirectUnreadSink? directUnread = null,
    Func<string>? tradeSuppressionReason = null, Func<bool, Func<bool>, bool>? playTrade = null,
    // Continuous play: the system part of the trade rule only (no app-foreground or game-state gate); null uses the trade rule.
    Func<string>? continuousPlaySuppressionReason = null,
    Func<string?>? informationHotkeyBinding = null, GlobalQuietRuntime? quiet = null,
    Func<BridgeAccountContext, long, string, bool>? isRallyViewerOnline = null) : IBridgeRequestDispatcher
{
    public static IReadOnlyList<string> AdvertisedCapabilities { get; } = ["notificationSettings.read", "notificationSettings.save",
        "notificationSettings.presentDesktop", "notificationSettings.testDesktop", "notificationSettings.clearDesktop", "notificationSettings.consumeActivation",
        "gameIdentity.notifyMismatch", "notificationSettings.rallyAlerts", "notificationSettings.previewRally", "notificationSettings.rallyHotkeys"];
    private readonly TimeProvider _rallyTime = time ?? TimeProvider.System;
    private readonly string _path = Path.Combine(Path.GetFullPath(dataRoot), "notification-settings.v1.json");
    private readonly object _gate = new();
    private readonly NotificationDeliveryJournal _delivery = new(dataRoot);
    private void RecordDesktop(NotificationDeliveryStage stage) => _delivery.Record(NotificationDeliveryChannel.Desktop, stage);
    private string DesktopSuppressionReason()
    {
        try { return desktopSuppressionReason?.Invoke() ?? (canNotifyDesktop?.Invoke() == true ? "" : "unavailable"); }
        catch { return "unavailable"; }
    }
    private readonly RoomAudioObserver _rooms = new();
    private readonly CoreSpaceReminderObserver _coreSpaces = new();
    private IRoomReminderSource? _activeSource;
    private readonly DirectMessageNotificationObserver _direct = new();
    private readonly FriendRequestNotificationObserver _friends = new();
    internal IReadOnlyList<string> DirectMessageCandidates { get { lock (_gate) return _direct.FreshKeys.ToArray(); } }
    private volatile bool _disposed;
    private long _reminderEpoch;
    private string[] _activeIds = [];
    public event Action<BridgeEnvelope>? EventReady;
    internal void Reset() { lock (_gate) { ResetQuietSummary(); ResetRallies(); Interlocked.Increment(ref _directEpoch); _rooms.Reset(); _coreSpaces.Reset(); _direct.Reset(); _friends.Reset(); _spaceMessages.Reset(); ResetTrade(); ResetIdentityNotifications(); InvalidateReminder(); PublishDirectUnread(null, reset: true); } }
    private void InvalidateReminder() {
        Interlocked.Increment(ref _reminderEpoch);
        _activeIds = [];
        _desktopTicket = null;
        _activation = null;
        desktop?.ClearMessages();
        overlay?.ClearReminder();
    }
    private static string[] SettingFields(JsonElement root, string revision) =>
        ["schemaVersion", revision, "inAppEnabled", "position", "preview",
         .. root.TryGetProperty("windowsEnabled", out _) ? new[] { "windowsEnabled" } : [],
         .. root.TryGetProperty("overlayEnabled", out _) ? new[] { "overlayEnabled" } : [],
         .. root.TryGetProperty("rallyAlerts", out _) ? new[] { "rallyAlerts" } : [],
         .. root.TryGetProperty("rallyAcceptBinding", out _) ? new[] { "rallyAcceptBinding" } : [],
         .. root.TryGetProperty("rallyDeclineBinding", out _) ? new[] { "rallyDeclineBinding" } : [],
         .. root.TryGetProperty("directMessageWindowsEnabled", out _) ? new[] { "directMessageWindowsEnabled" } : [],
         .. root.TryGetProperty("tradeWindowsEnabled", out _) ? new[] { "tradeWindowsEnabled" } : [],
         // Bridge-only: older hosts reject any additional fields in the main file.
         .. AchievementFields.Where(field => revision == "expectedRevision" && root.TryGetProperty(field, out _)),
         .. root.TryGetProperty(EventRemindersField, out _) && revision == "expectedRevision" ? new[] { EventRemindersField } : []];
    private static bool ValidPosition(string? position) => position is "topLeft" or "topRight" or "bottomLeft" or "bottomRight";
    private static bool Valid(LocalNotificationSettings value) => value.SchemaVersion == 1 && value.Revision >= 0 &&
        ValidPosition(value.Position) &&
        value.Preview is "fullContent" or "sourceOnly" or "hiddenDetails";
    private static void Fields(JsonElement root, params string[] fields) {
        var names = root.EnumerateObject().Select(p => p.Name).ToArray();
        if (names.Length != fields.Length || names.Distinct().Count() != fields.Length || names.Except(fields).Any())
            throw new InvalidDataException();
    }
    // R1 P2: fields an earlier build may have left in the file; reading ignores them (the bridge request stays strict)
    // and the next save drops them.
    private static readonly string[] RetiredSettingFields = ["registerHotKey", "useRegisteredHotkey", "safeHotkeys"];
    private RallyKeysInUse RallyKeysNow(LocalNotificationSettings value)
    {
        // R2 known limitation 5: a moment when desktop.config cannot be read must not swallow a rally or fail the read
        string? information;
        try { information = informationHotkeyBinding?.Invoke() ?? OverlayWorkspaceStore.ReadInformationHotkeyBinding(dataRoot); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or JsonException) { information = null; }
        return RallyHotkeyBindings.Resolve(value.RallyAcceptBinding, value.RallyDeclineBinding, information, hotkeys?.MenuHotkeyBinding);
    }
    private LocalNotificationSettings Read() {
        if (!File.Exists(_path)) return new();
        var info = new FileInfo(_path);
        if (info.Length > 4096 || info.Attributes.HasFlag(FileAttributes.ReparsePoint)) throw new InvalidDataException();
        using var json = JsonDocument.Parse(File.ReadAllBytes(_path));
        Fields(json.RootElement, [.. SettingFields(json.RootElement, "revision"),
            .. RetiredSettingFields.Where(field => json.RootElement.TryGetProperty(field, out _))]);
        var value = json.RootElement.Deserialize<LocalNotificationSettings>(BridgeProtocol.JsonOptions);
        if (value == null || !Valid(value) ||
            RallyHotkeyBindings.ValidationError(value.RallyAcceptBinding, value.RallyDeclineBinding, null) != null)
            throw new InvalidDataException();
        return value;
    }
    // Borrow the original device store and lock. Reading must not clear queued
    // notifications, inspect account policy, emit a test, or create a delivery log.
    internal LocalNotificationSettings InspectLocalSetup(CancellationToken cancellationToken = default) {
        lock (_gate) {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();
            return Read();
        }
    }
    private void Write(LocalNotificationSettings value) =>
        WriteSettingsFile(_path, JsonSerializer.SerializeToUtf8Bytes(value, BridgeProtocol.JsonOptions));

    private static void WriteSettingsFile(string path, byte[] contents) {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough)) {
                file.Write(contents);
                file.Flush(true);
            }
            File.Move(temp, path, true);
        } finally { if (File.Exists(temp)) File.Delete(temp); }
    }
    public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) {
        if (request.Name == "notificationSettings.previewRally") return PreviewRallyAsync(request, cancellationToken);
        if (request.Name == "notificationSettings.consumeActivation") return ConsumeActivationAsync(request, cancellationToken);
        if (request.Name == "gameIdentity.notifyMismatch") return DispatchIdentityMismatchAsync(request, cancellationToken);
        if (request.Name is "notificationSettings.presentDesktop" or "notificationSettings.testDesktop" or "notificationSettings.clearDesktop")
            return DispatchDesktopAsync(request, cancellationToken);
        var eventRemindersReenabled = false;
        BridgeEnvelope response;
        lock (_gate) {
            BridgeEnvelope Error(string code) => BridgeEnvelope.ErrorResponse(request, new BridgeError("notificationSettings." + code, "Notification preferences unavailable."));
            try {
                ObjectDisposedException.ThrowIf(_disposed, this);
                cancellationToken.ThrowIfCancellationRequested();
                BridgeEnvelopeValidator.ValidateWireShape(request); BridgeEnvelopeValidator.RequireCurrentVersion(request);
                if (request.SessionGeneration != generation()) throw new BridgeStaleGenerationException(request.SessionGeneration, generation());
                if (request.AccountContext != null || request.MessageType != BridgeMessageTypes.Request ||
                    request.Name is not ("notificationSettings.read" or "notificationSettings.save"))
                    throw new ArgumentException();
                var save = request.Name == "notificationSettings.save";
                Fields(request.Payload, !save ? ["schemaVersion"] : SettingFields(request.Payload, "expectedRevision"));
                if (request.Payload.GetProperty("schemaVersion").GetInt32() != 1) throw new ArgumentException();
                var value = Read();
                if (!save && !value.RallyAlertsEnabled) InvalidateRally();
                bool? eventReminders = save && request.Payload.TryGetProperty(EventRemindersField, out var events) ? events.GetBoolean() : null;
                if (save) {
                    if (request.Payload.GetProperty("expectedRevision").GetInt32() != value.Revision) throw new NotificationSettingsConflictException();
                    var achievements = ParseAchievementReminders(request.Payload, _achievementReminders);
                    var accept = request.Payload.TryGetProperty("rallyAcceptBinding", out var acceptedKey)
                        ? acceptedKey.GetString() ?? "" : value.RallyAcceptBinding;
                    var decline = request.Payload.TryGetProperty("rallyDeclineBinding", out var declinedKey)
                        ? declinedKey.GetString() ?? "" : value.RallyDeclineBinding;
                    if ((accept != value.RallyAcceptBinding || decline != value.RallyDeclineBinding) &&
                        RallyHotkeyBindings.ValidationError(accept, decline,
                            informationHotkeyBinding?.Invoke() ?? OverlayWorkspaceStore.ReadInformationHotkeyBinding(dataRoot),
                            hotkeys?.MenuHotkeyBinding) is { } conflict)
                        return ValueTask.FromResult(new BridgeDispatchBatch(Error(conflict), []));
                    value = new(Revision: checked(value.Revision + 1), InAppEnabled: request.Payload.GetProperty("inAppEnabled").GetBoolean(),
                        Position: request.Payload.GetProperty("position").GetString()!, Preview: request.Payload.GetProperty("preview").GetString()!,
                        WindowsEnabled: request.Payload.TryGetProperty("windowsEnabled", out var windows) ? windows.GetBoolean() : value.WindowsEnabled,
                        OverlayEnabled: request.Payload.TryGetProperty("overlayEnabled", out var inGame) ? inGame.GetBoolean() : value.OverlayEnabled,
                        RallyAlertsEnabled: request.Payload.TryGetProperty("rallyAlerts", out var rallyAlerts) ? rallyAlerts.GetBoolean() : value.RallyAlertsEnabled,
                        DirectMessageWindowsEnabled: request.Payload.TryGetProperty("directMessageWindowsEnabled", out var direct) ? direct.GetBoolean() : value.DirectMessageWindowsEnabled,
                        TradeWindowsEnabled: request.Payload.TryGetProperty("tradeWindowsEnabled", out var trade) ? trade.GetBoolean() : value.TradeWindowsEnabled,
                        RallyAcceptBinding: RallyHotkeyBindings.Normalize(accept)!,
                        RallyDeclineBinding: RallyHotkeyBindings.Normalize(decline)!);
                    if (!Valid(value)) throw new ArgumentException();
                    cancellationToken.ThrowIfCancellationRequested();
                    if (request.SessionGeneration != generation()) throw new BridgeStaleGenerationException(request.SessionGeneration, generation());
                    WritePreferences(value, eventReminders, achievements);
                    if (eventReminders is { } eventsOn) {
                        eventRemindersReenabled = eventsOn && !_eventRemindersEnabled;
                        _eventRemindersEnabled = eventsOn;
                    }
                    if (!value.RallyAlertsEnabled) InvalidateRally();
                    Interlocked.Increment(ref _directEpoch);
                    Interlocked.Increment(ref _tradeEpoch);
                    InvalidateReminder();
                    PublishDirectUnread(null, reset: true);
                }
                var projection = JsonSerializer.SerializeToElement(value, BridgeProtocol.JsonOptions)
                    .Deserialize<Dictionary<string, JsonElement>>()!;
                if (overlay is null) projection.Remove("overlayEnabled");
                projection[EventRemindersField] = JsonSerializer.SerializeToElement(EventRemindersEnabled());
                projection["achievementCard"] = JsonSerializer.SerializeToElement(_achievementReminders.Card);
                projection["achievementSound"] = JsonSerializer.SerializeToElement(_achievementReminders.Sound);
                projection["achievementPosition"] = JsonSerializer.SerializeToElement(_achievementReminders.Position);
                // what a rally uses now: the settings say so when the backup pair stands in, or when no pair can be used
                var inUse = RallyKeysNow(value);
                projection["rallyHotkeysInUse"] = JsonSerializer.SerializeToElement(new
                {
                    accept = inUse.Accept, decline = inUse.Decline,
                    state = inUse.State switch { RallyKeysState.Backup => "backup", RallyKeysState.Unavailable => "unavailable", _ => "saved" },
                    conflict = inUse.Conflict switch { "rally_hotkey_information" => "information", "rally_hotkey_menu" => "menu", _ => null },
                }, BridgeProtocol.JsonOptions);
                response = BridgeEnvelope.Response(request, projection, preserveRequestAccountContext: false);
            } catch (OperationCanceledException) { response = BridgeEnvelope.CancelledResponse(request); }
            catch (BridgeProtocolException e) { response = BridgeEnvelope.ErrorResponse(request, new BridgeError(e.Code, "Preferences request rejected.")); }
            catch (NotificationSettingsConflictException) { response = Error("write_conflict"); }
            catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException) { response = Error(request.Name.EndsWith("save") ? "write_failed" : "read_failed"); }
            catch (Exception e) when (e is ArgumentException or InvalidOperationException or OverflowException or FormatException or KeyNotFoundException) { response = Error("invalid_request"); }
        }
        if (eventRemindersReenabled) EventRemindersReenabled?.Invoke();
        return ValueTask.FromResult(new BridgeDispatchBatch(response, []));
    }
    private bool AdmitQuiet(QuietKind kind, string? rallyId = null, DateTimeOffset? until = null,
        long? observedGeneration = null) =>
        quiet is null || quiet.Admit(kind, rallyId, until, observedGeneration) == QuietAdmission.Allow;

    private bool PeekQuiet(QuietKind kind) => quiet is null || quiet.Peek(kind) == QuietAdmission.Allow;

    internal async ValueTask<BridgeEnvelope> ObserveAsync(BridgeEnvelope request, BridgeEnvelope response, CancellationToken token) {
        if (request.Name == "officialFleet.rally") return await ObserveRallyAsync(request, response, token).ConfigureAwait(false);
        if (request.Name == "directMessages.read") return await ObserveDirectAsync(request, response, token).ConfigureAwait(false);
        if (request.Name == "notificationInbox.read") return await ObserveFriendsAsync(request, response, token).ConfigureAwait(false);
        if (SpaceMessageObserver.Handles(request)) return await ObserveSpaceMessageAsync(request, response, token).ConfigureAwait(false);
        LocalNotificationSettings settings;
        InformationOverlayReminder? reminder;
        Guid reminderId;
        int invitations, applications, groupInvitations;
        bool cardAllowed;
        long epoch;
        lock (_gate) {
            if (_disposed || token.IsCancellationRequested || request.SessionGeneration != generation()) return response;
            // Warm and advance the inbox baseline even when delivery is disabled.
            // Desktop delivery will consume this source; no UI switch is advertised yet.
            // D381: SCM Core invitations and join requests use the Relay room reminder path.
            IRoomReminderSource rooms = CoreSpaceReminderObserver.Handles(request) ? _coreSpaces : _rooms;
            var fresh = rooms.Observe(request, response, generation());
            if (ReferenceEquals(rooms, _activeSource) && !rooms.ContainsAll(_activeIds)) InvalidateReminder();
            if (!fresh) return response;
            cardAllowed = AdmitQuiet(QuietKind.CardRoom);
            var overlayAllowed = AdmitQuiet(QuietKind.OverlayRoom);
            if (!cardAllowed && !overlayAllowed) { InvalidateReminder(); return response; }
            try {
                settings = Read();
                if (request.AccountContext is null) { InvalidateReminder(); return response; }
                // D389: SCM Core group invitations follow their own source mode.
                var policy = _policies.Read(request.AccountContext);
                var roomOn = policy.For("room") != NotificationSourceMode.DoNotDisturb;
                groupInvitations = policy.For(NotificationPolicySnapshot.GroupsSource) != NotificationSourceMode.DoNotDisturb
                    ? rooms.FreshGroupInvitations : 0;
                if ((!roomOn || rooms.FreshInvitations + rooms.FreshApplications == 0) && groupInvitations == 0) {
                    InvalidateReminder(); return response;
                }
                InvalidateReminder();
                epoch = Interlocked.Read(ref _reminderEpoch);
                if ((!settings.InAppEnabled && !settings.WindowsEnabled && !(settings.OverlayEnabled && overlay != null)) ||
                    request.SessionGeneration != generation()) return response;
                invitations = roomOn ? rooms.FreshInvitations : 0; applications = roomOn ? rooms.FreshApplications : 0;
                _activeIds = rooms.FreshIds.ToArray(); _activeSource = rooms;
                var started = System.Diagnostics.Stopwatch.GetTimestamp();
                var lifetime = rooms.FreshLifetime;
                reminderId = Guid.NewGuid();
                reminder = overlayAllowed && settings.OverlayEnabled && overlay != null
                    ? new(Guid.NewGuid(), invitations, applications, settings.Preview,
                        () => epoch == Interlocked.Read(ref _reminderEpoch) && request.SessionGeneration == generation() && PeekQuiet(QuietKind.OverlayRoom) &&
                            System.Diagnostics.Stopwatch.GetElapsedTime(started) < lifetime) { GroupInvitations = groupInvitations } : null;
                if (cardAllowed && settings.WindowsEnabled && desktop != null) {
                    var cardId = Guid.NewGuid();
                    bool CardCurrent() => epoch == Interlocked.Read(ref _reminderEpoch) && request.SessionGeneration == generation() && PeekQuiet(QuietKind.CardRoom) &&
                        System.Diagnostics.Stopwatch.GetElapsedTime(started) < lifetime;
                    var card = CreateDesktop(cardId, false, invitations, applications, settings, CardCurrent) with { GroupInvitations = groupInvitations };
                    // C7: group invitations alone open the messages page, where groups live.
                    _desktopTicket = invitations + applications == 0 && groupInvitations > 0 && activationEvent != null
                        ? card with { Activated = () => Activate(cardId, CardCurrent, "groupChat") } : card;
                }
            } catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException or InvalidOperationException or
                StarBridge.HostRuntime.Settings.ApplicationPreferencesException) { return response; }
        }
        var overlayOutcome = "notShown";
        if (reminder != null) {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(1));
            try { overlayOutcome = await overlay!.TryPresentAsync(reminder, deadline.Token).ConfigureAwait(false) ? "shown" : "notShown"; }
            // D580 suppresses duplicate cards only when the overlay was shown. Keep the card if the outcome is unknown (P5 review).
            catch (OperationCanceledException) { overlayOutcome = "unknown"; }
            catch (Exception) { overlayOutcome = "unknown"; }
        }
        lock (_gate) {
            if (_disposed || token.IsCancellationRequested || epoch != Interlocked.Read(ref _reminderEpoch) ||
                request.SessionGeneration != generation()) return response;
            if (!PeekQuiet(QuietKind.CardRoom)) { _desktopTicket = null; return response; }
            var payload = response.Payload.Deserialize<Dictionary<string, JsonElement>>()!;
            var metadata = new Dictionary<string, object> { ["schemaVersion"] = 1, ["revision"] = settings.Revision,
                ["invitations"] = invitations, ["applications"] = applications,
                // 0.7.3: a room invite or join request is a reminder card even when the overlay showed it
                // (the overlay line is the in-game mark), so the card no longer depends on the overlay.
                ["desktopEligible"] = cardAllowed && settings.WindowsEnabled && CanNotifySocial("roomInvite") };
            metadata["overlayOutcome"] = overlayOutcome;
            if (overlayOutcome == "shown") metadata["overlayHandled"] = true;
            if (groupInvitations > 0) metadata["groupInvitations"] = groupInvitations;
            metadata["reminderId"] = reminderId.ToString("N");
            if (_desktopTicket != null) metadata["desktopTicket"] = _desktopTicket.Id.ToString("N");
            payload["localReminder"] = BridgePayload.From(metadata);
            return response with { Payload = BridgePayload.From(payload) };
        }
    }
    public void Dispose() { lock (_gate) { _disposed = true; ResetQuietSummary(); ResetRallies(); _rooms.Reset(); _coreSpaces.Reset(); _direct.Reset(); _friends.Reset(); _spaceMessages.Reset(); ResetTrade(); InvalidateReminder(); PublishDirectUnread(null, reset: true); } UnsubscribeRallyHotkeys(); desktop?.Dispose(); }
}
