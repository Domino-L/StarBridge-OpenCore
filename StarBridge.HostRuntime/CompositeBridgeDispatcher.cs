namespace StarBridge.HostRuntime;

using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Support;

/// <summary>
/// Routes lifecycle and account requests while presenting one dispatcher seam
/// to the pipe owner. Feature routing remains explicit and fail-closed.
/// </summary>
public sealed class CompositeBridgeDispatcher : IBridgeRequestDispatcher
{
    private readonly IBridgeRequestDispatcher _host;
    private readonly IBridgeRequestDispatcher _account;
    private readonly IBridgeRequestDispatcher _applicationPreferences;
    private readonly IBridgeRequestDispatcher? _hangarSandbox;
    private readonly IBridgeRequestDispatcher? _overlay;
    private readonly IBridgeRequestDispatcher? _appearanceLivePreview;
    private readonly IBridgeRequestDispatcher? _menuHotkeys;
    private readonly IBridgeRequestDispatcher? _menuBrowserResume;
    private readonly IBridgeRequestDispatcher? _menuScreenshotDirectory;
    private readonly IBridgeRequestDispatcher? _audio;
    private readonly Notifications.NotificationDndBridgeDispatcher? _notificationDnd;
    private readonly IBridgeRequestDispatcher? _support;
    private readonly IBridgeRequestDispatcher? _runtimeFacts;
    private readonly IBridgeRequestDispatcher? _clientLicense;
    private readonly IBridgeRequestDispatcher? _updates;
    private readonly IBridgeRequestDispatcher? _helpSupport;
    private readonly Catalog.CatalogBridgeDispatcher? _catalog;
    private readonly Ships.ShipSpecificationsBridgeDispatcher? _shipSpecifications;
    private readonly Marketplace.MarketplacePublicBridgeDispatcher? _marketplacePublic;
    private readonly OfficialFleet.PublicOrganizationBridgeDispatcher? _publicOrganization;
    private readonly OfficialFleet.PublicCitizenBridgeDispatcher? _publicCitizen;
    private readonly Images.PublicImageBridgeDispatcher? _publicImages;
    private readonly IBridgeRequestDispatcher? _storageMigration;
    private readonly IBridgeRequestDispatcher? _notificationPolicies;
    private readonly IBridgeRequestDispatcher? _overlayRuntimeStatus;
    private readonly IBridgeRequestDispatcher? _localHistory;
    private readonly IBridgeRequestDispatcher? _localEventExport;
    private readonly IBridgeRequestDispatcher? _localEventClear;
    private readonly IBridgeRequestDispatcher? _playReminder;
    private readonly IBridgeRequestDispatcher? _execHangar;
    private readonly IBridgeRequestDispatcher? _keyBindings;
    private readonly IBridgeRequestDispatcher? _firstUseDeviceReview;
    private readonly IBridgeRequestDispatcher? _firstUseStatistics;
    private readonly IBridgeRequestDispatcher? _guideState;
    private readonly IBridgeRequestDispatcher? _pointsShopTab;
    private readonly IBridgeRequestDispatcher? _firstUseOverlayObservation;
    private readonly IBridgeRequestDispatcher? _firstUseOnlineReview;
    private readonly IBridgeRequestDispatcher? _firstUseMode;
    private readonly IBridgeRequestDispatcher? _firstUseOnlineInstallation;
    private readonly IBridgeRequestDispatcher? _firstUseStartup;
    private readonly IBridgeRequestDispatcher? _firstUse;
    private readonly Notifications.NotificationSettingsBridgeDispatcher? _notifications;
    private readonly Notifications.PlayerActivityRuntime? _playerActivity;
    private readonly Wallpapers.WallpaperBridge? _wallpapers;
    private Notifications.ContractRecordsReader? _contractRecords;
    internal void ConfigureContractRecords(Notifications.ContractRecordsReader reader) => _contractRecords = reader;
    private bool _disposed;

    public CompositeBridgeDispatcher(
        IBridgeRequestDispatcher host,
        IBridgeRequestDispatcher account,
        IBridgeRequestDispatcher applicationPreferences,
        IBridgeRequestDispatcher? hangarSandbox = null,
        IBridgeRequestDispatcher? overlay = null,
        IBridgeRequestDispatcher? audio = null,
        Notifications.NotificationSettingsBridgeDispatcher? notifications = null,
        IBridgeRequestDispatcher? support = null,
        IBridgeRequestDispatcher? playReminder = null,
        IBridgeRequestDispatcher? localHistory = null,
        IBridgeRequestDispatcher? localEventExport = null,
        IBridgeRequestDispatcher? localEventClear = null,
        IBridgeRequestDispatcher? runtimeFacts = null,
        IBridgeRequestDispatcher? overlayRuntimeStatus = null,
        IBridgeRequestDispatcher? clientLicense = null,
        Notifications.PlayerActivityRuntime? playerActivity = null,
        IBridgeRequestDispatcher? updates = null,
        IBridgeRequestDispatcher? storageMigration = null,
        IBridgeRequestDispatcher? notificationPolicies = null,
        IBridgeRequestDispatcher? helpSupport = null,
        IBridgeRequestDispatcher? menuHotkeys = null,
        IBridgeRequestDispatcher? menuBrowserResume = null,
        IBridgeRequestDispatcher? menuScreenshotDirectory = null,
        IBridgeRequestDispatcher? appearanceLivePreview = null,
        IBridgeRequestDispatcher? execHangar = null,
        IBridgeRequestDispatcher? firstUseDeviceReview = null,
        IBridgeRequestDispatcher? firstUseStatistics = null,
        IBridgeRequestDispatcher? firstUseOverlayObservation = null,
        IBridgeRequestDispatcher? firstUseOnlineReview = null,
        IBridgeRequestDispatcher? firstUseMode = null,
        IBridgeRequestDispatcher? firstUseOnlineInstallation = null,
        IBridgeRequestDispatcher? firstUseStartup = null,
        IBridgeRequestDispatcher? firstUse = null,
        IBridgeRequestDispatcher? guideState = null,
        IBridgeRequestDispatcher? pointsShopTab = null,
        IBridgeRequestDispatcher? keyBindings = null,
        Wallpapers.WallpaperBridge? wallpapers = null,
        Notifications.NotificationDndBridgeDispatcher? notificationDnd = null,
        Catalog.CatalogBridgeDispatcher? catalog = null,
        Ships.ShipSpecificationsBridgeDispatcher? shipSpecifications = null,
        Marketplace.MarketplacePublicBridgeDispatcher? marketplacePublic = null,
        OfficialFleet.PublicOrganizationBridgeDispatcher? publicOrganization = null,
        OfficialFleet.PublicCitizenBridgeDispatcher? publicCitizen = null,
        Images.PublicImageBridgeDispatcher? publicImages = null)
    {
        _host = host ?? throw new ArgumentNullException(nameof(host));
        _account = account ?? throw new ArgumentNullException(nameof(account));
        _applicationPreferences = applicationPreferences ??
            throw new ArgumentNullException(nameof(applicationPreferences));
        _host.EventReady += Publish;
        _hangarSandbox = hangarSandbox;
        _overlay = overlay;
        if (_overlay != null) _overlay.EventReady += Publish;
        _appearanceLivePreview = appearanceLivePreview;
        _menuHotkeys = menuHotkeys;
        _menuBrowserResume = menuBrowserResume;
        _menuScreenshotDirectory = menuScreenshotDirectory;
        if (_menuHotkeys != null) _menuHotkeys.EventReady += Publish;
        _audio = audio;
        _notificationDnd = notificationDnd;
        if (_notificationDnd != null) _notificationDnd.EventReady += Publish;
        _support = support;
        _runtimeFacts = runtimeFacts;
        _clientLicense = clientLicense;
        _updates = updates;
        if (_updates != null) _updates.EventReady += Publish;
        _helpSupport = helpSupport;
        _catalog = catalog;
        _shipSpecifications = shipSpecifications;
        _marketplacePublic = marketplacePublic;
        _publicOrganization = publicOrganization;
        _publicCitizen = publicCitizen;
        _publicImages = publicImages;
        _storageMigration = storageMigration;
        _notificationPolicies = notificationPolicies;
        _overlayRuntimeStatus = overlayRuntimeStatus;
        _localHistory = localHistory;
        _localEventExport = localEventExport;
        _localEventClear = localEventClear;
        _playReminder = playReminder;
        _execHangar = execHangar;
        _keyBindings = keyBindings;
        _wallpapers = wallpapers;
        if (_wallpapers != null) _wallpapers.EventReady += Publish;
        _firstUseDeviceReview = firstUseDeviceReview;
        _firstUseStatistics = firstUseStatistics;
        _guideState = guideState;
        _pointsShopTab = pointsShopTab;
        _firstUseOverlayObservation = firstUseOverlayObservation;
        _firstUseOnlineReview = firstUseOnlineReview;
        _firstUseMode = firstUseMode;
        if (_firstUseMode != null) _firstUseMode.EventReady += Publish;
        _firstUseOnlineInstallation = firstUseOnlineInstallation;
        _firstUseStartup = firstUseStartup;
        _firstUse = firstUse;
        _playerActivity = playerActivity;
        if (_support != null) _support.EventReady += Publish;
        _notifications = notifications;
        if (_notifications != null) _notifications.EventReady += Publish;
        _account.EventReady += Publish;
        _applicationPreferences.EventReady += Publish;
    }

    public event Action<BridgeEnvelope>? EventReady;

    public ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(request);
        if (_firstUse is Onboarding.FirstUseBridgeDispatcher setup && setup.HandlesLocalAccount(request.Name))
            return setup.DispatchLocalAccountAsync(request, cancellationToken);
        if (_firstUse != null && Onboarding.FirstUseBridgeDispatcher.Handles(request.Name))
            return _firstUse.DispatchAsync(request, cancellationToken);
        if (_firstUseStartup != null && request.Name == Onboarding.FirstUseStartupBridgeDispatcher.ReadRequest)
            return _firstUseStartup.DispatchAsync(request, cancellationToken);
        if (_firstUseOnlineInstallation != null && Onboarding.FirstUseOnlineInstallationBridgeDispatcher.Handles(request.Name))
            return _firstUseOnlineInstallation.DispatchAsync(request, cancellationToken);
        if (_firstUseMode != null && Onboarding.FirstUseModeBridgeDispatcher.Handles(request.Name))
            return _firstUseMode.DispatchAsync(request, cancellationToken);
        if (_firstUseOnlineReview != null && Onboarding.FirstUseOnlineReviewBridgeDispatcher.Handles(request.Name))
            return _firstUseOnlineReview.DispatchAsync(request, cancellationToken);
        if (_firstUseOverlayObservation != null && request.Name == Onboarding.NativeOverlayObservationBridgeDispatcher.ReadRequest)
            return _firstUseOverlayObservation.DispatchAsync(request, cancellationToken);
        if (_guideState != null && Onboarding.GuideStateBridgeDispatcher.Handles(request.Name))
            return _guideState.DispatchAsync(request, cancellationToken);
        if (_pointsShopTab != null && Onboarding.PointsShopTabBridgeDispatcher.Handles(request.Name))
            return _pointsShopTab.DispatchAsync(request, cancellationToken);
        if (_firstUseStatistics != null && Onboarding.LocalStatisticsChoiceBridgeDispatcher.Handles(request.Name))
            return _firstUseStatistics.DispatchAsync(request, cancellationToken);
        if (_firstUseDeviceReview != null && request.Name is Onboarding.LocalDeviceReviewBridgeDispatcher.ReadRequest or Onboarding.LocalDeviceReviewBridgeDispatcher.ConfirmRequest)
            return _firstUseDeviceReview.DispatchAsync(request, cancellationToken);
        if (_menuScreenshotDirectory != null && Settings.MenuScreenshotDirectoryBridgeDispatcher.Capabilities.Contains(request.Name))
            return _menuScreenshotDirectory.DispatchAsync(request, cancellationToken);
        if (_menuBrowserResume != null && Settings.MenuBrowserResumeBridgeDispatcher.Capabilities.Contains(request.Name))
            return _menuBrowserResume.DispatchAsync(request, cancellationToken);
        if (_menuHotkeys != null && request.Name.StartsWith("menuHotkey.", StringComparison.Ordinal))
            return _menuHotkeys.DispatchAsync(request, cancellationToken);
        if (_helpSupport != null && Support.HelpSupportBridgeDispatcher.Capabilities.Contains(request.Name))
            return _helpSupport.DispatchAsync(request, cancellationToken);
        if (_storageMigration != null && request.Name is Storage.StorageMigrationBridgeDispatcher.ChooseRequest or Storage.StorageMigrationBridgeDispatcher.ConfirmRequest
            or Storage.StorageMigrationBridgeDispatcher.ResultRequest or Storage.StorageMigrationBridgeDispatcher.AcknowledgeRequest)
            return _storageMigration.DispatchAsync(request, cancellationToken);
        if (_wallpapers != null && Wallpapers.WallpaperBridge.Capabilities.Contains(request.Name))
            return _wallpapers.DispatchAsync(request, cancellationToken);
        if (_updates != null && request.Name is Updates.FlutterUpdateBridgeDispatcher.RequestName or Updates.FlutterUpdateBridgeDispatcher.ReadyRequestName
            or Updates.FlutterUpdateBridgeDispatcher.PrepareRequestName or Updates.FlutterUpdateBridgeDispatcher.HandoffRequestName
            or Updates.FlutterUpdateBridgeDispatcher.HeroReadRequestName
            or Updates.FlutterUpdateBridgeDispatcher.AutoStateRequestName
            or Updates.FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName)
            return _updates.DispatchAsync(request, cancellationToken);
        if (_playerActivity != null && Notifications.PlayerActivityRuntime.Capabilities.Contains(request.Name))
            return _playerActivity.DispatchAsync(request, cancellationToken);
        if (_clientLicense != null && request.Name is Support.ClientLicenseBridgeDispatcher.RequestName
            or Support.ClientLicenseBridgeDispatcher.NoticeRead or Support.ClientLicenseBridgeDispatcher.NoticeAccept)
            return _clientLicense.DispatchAsync(request, cancellationToken);
        if (_overlayRuntimeStatus != null && request.Name == Support.OverlayRuntimeStatusBridgeDispatcher.RequestName)
            return _overlayRuntimeStatus.DispatchAsync(request, cancellationToken);
        if (_runtimeFacts != null && request.Name == Support.RuntimeFactsBridgeDispatcher.RequestName)
            return _runtimeFacts.DispatchAsync(request, cancellationToken);
        if (_localEventClear != null && request.Name == Support.LocalEventClearDispatcher.RequestName)
            return _localEventClear.DispatchAsync(request, cancellationToken);
        if (_localEventExport != null && request.Name == Support.LocalEventExportDispatcher.RequestName)
            return _localEventExport.DispatchAsync(request, cancellationToken);
        if (_localHistory != null && request.Name == Support.LocalEventHistoryBridgeDispatcher.RequestName)
            return _localHistory.DispatchAsync(request, cancellationToken);
        if (_playReminder != null && Reminders.ContinuousPlayBridgeDispatcher.AdvertisedCapabilities.Contains(request.Name))
            return _playReminder.DispatchAsync(request, cancellationToken);
        if (_execHangar != null && Tools.ExecHangarBridgeDispatcher.Capabilities.Contains(request.Name))
            return _execHangar.DispatchAsync(request, cancellationToken);
        if (_keyBindings != null && Tools.KeyBindingsBridgeDispatcher.Capabilities.Contains(request.Name))
            return _keyBindings.DispatchAsync(request, cancellationToken);
        if (_support != null && request.Name.StartsWith("diagnostics.", StringComparison.Ordinal))
            return _support.DispatchAsync(request, cancellationToken);
        if (request.Name == Account.AccountBridgeRequestNames.GetPartyRooms && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        // D381: first pages of SCM Core invitations and join requests feed the room reminder.
        if (Notifications.CoreSpaceReminderObserver.Handles(request) && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        // D413: Core group/room lists and histories feed the group and room message sound.
        if (Notifications.SpaceMessageObserver.Handles(request) && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        if (request.Name == "officialFleet.rally" && _notifications != null)
            return ObserveRallyResponseAsync(request, cancellationToken);
        if (request.Name == "directMessages.read" && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        if (request.Name == Notifications.ContractRecordsReader.Read && _contractRecords is not null)
            return ValueTask.FromResult(_contractRecords.Dispatch(request, cancellationToken));
        if (request.Name == "notificationInbox.read" && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        if (_notificationPolicies != null && request.Name.StartsWith("notificationPolicies.", StringComparison.Ordinal))
            return _notificationPolicies.DispatchAsync(request, cancellationToken);
        if (_notifications != null && (request.Name == "gameIdentity.notifyMismatch" ||
            request.Name.StartsWith("notificationSettings.", StringComparison.Ordinal)))
            return _notifications.DispatchAsync(request, cancellationToken);
        if (_audio != null && request.Name.StartsWith("notificationAudio.", StringComparison.Ordinal))
            return _audio.DispatchAsync(request, cancellationToken);
        if (_notificationDnd != null && request.Name.StartsWith("notificationDnd.", StringComparison.Ordinal))
            return _notificationDnd.DispatchAsync(request, cancellationToken);
        if (_hangarSandbox != null && request.Name.StartsWith("hangarSandbox.", StringComparison.Ordinal))
            return _hangarSandbox.DispatchAsync(request, cancellationToken);
        if (request.Name.StartsWith("host.", StringComparison.Ordinal))
        {
            if (request.Name == "host.shutdown" && _account is AccountBridgeRuntime account)
                return StopAndShutdownAsync(() => account.Generation, account.StopPrivacyPublicationAsync, request, cancellationToken);
            if (request.Name == "host.shutdown" && _account is NativeAccountRuntimeBinding binding)
                return StopAndShutdownAsync(() => binding.Generation, binding.StopPrivacyPublicationAsync, request, cancellationToken);
            return _host.DispatchAsync(request, cancellationToken);
        }

        if (Catalog.CatalogBridgeDispatcher.Handles(request.Name) && _catalog is not null)
            return _catalog.DispatchAsync(request, cancellationToken);
        if (request.Name == Ships.ShipSpecificationsBridgeDispatcher.Capability && _shipSpecifications is not null)
            return _shipSpecifications.DispatchAsync(request, cancellationToken);
        if (request.Name == Marketplace.MarketplacePublicBridgeDispatcher.Capability && _marketplacePublic is not null)
            return _marketplacePublic.DispatchAsync(request, cancellationToken);
        if (request.Name == OfficialFleet.PublicOrganizationBridgeDispatcher.Capability && _publicOrganization is not null)
            return _publicOrganization.DispatchAsync(request, cancellationToken);
        if (request.Name == OfficialFleet.PublicCitizenBridgeDispatcher.Capability && _publicCitizen is not null)
            return _publicCitizen.DispatchAsync(request, cancellationToken);
        if (request.Name is (Images.PublicImageBridgeDispatcher.Open or Images.PublicImageBridgeDispatcher.Read) &&
            _publicImages is not null)
            return _publicImages.DispatchAsync(request, cancellationToken);
        if (AccountBridgeRuntime.IsActivityMethod(request.Name) || request.Name.StartsWith("account.", StringComparison.Ordinal) ||
            request.Name is "social.wait" or "communities.wait" or "bridge.cancel" ||
            request.Name is "accountSafety.read" or "accountSafety.appeal" ||
            request.Name is "notificationInbox.read" or "notificationInbox.markRead" ||
            request.Name.StartsWith("overlayScenes.", StringComparison.Ordinal) ||
            request.Name is "overlayRoster.read" or "overlayRoster.update" ||
            request.Name.StartsWith("profile.", StringComparison.Ordinal) ||
            request.Name.StartsWith("personalProfile.", StringComparison.Ordinal) ||
            AccountBridgeRuntime.PointsRequests.Contains(request.Name) ||
            request.Name is AccountBridgeRuntime.AppearanceReadEquipped or AccountBridgeRuntime.AppearanceReadChatBubbles or AccountBridgeRuntime.AppearanceEquip ||
            request.Name is "users.profile" or "users.social" ||
            request.Name.StartsWith("privacy.", StringComparison.Ordinal) ||
            request.Name is "eventSharing.read" or "eventSharing.save" or
                "friendSharing.read" or "friendSharing.save" or
                "gameIdVisibility.read" or "gameIdVisibility.save" or
                "gameIdVisibility.saveCallsign" or "gameIdVisibility.retrySync" or
                "friendRequests.privacyRead" or "friendRequests.privacyWrite" or
                "recentlyPlayed.privacyRead" or "recentlyPlayed.privacyWrite" ||
            request.Name is "presence.read" or "presence.set" or "presence.activity" ||
            request.Name.StartsWith("gameIdentity.", StringComparison.Ordinal) ||
            request.Name.StartsWith("gameplayTime.", StringComparison.Ordinal) ||
            request.Name.StartsWith("gameLog.", StringComparison.Ordinal) ||
            MissionRecordsRuntime.Handles(request.Name) ||
            request.Name.StartsWith("achievements.", StringComparison.Ordinal) ||
            request.Name.StartsWith("scmAchievements.", StringComparison.Ordinal) ||
            request.Name == "achievementIdeas.pickImage" ||
            request.Name.StartsWith("officialFleet.", StringComparison.Ordinal) ||
            request.Name.StartsWith("friends.", StringComparison.Ordinal) ||
            request.Name.StartsWith("directMessages.", StringComparison.Ordinal) ||
            request.Name.StartsWith("communities.", StringComparison.Ordinal) ||
            request.Name.StartsWith("partyRooms.", StringComparison.Ordinal) ||
            request.Name is Account.AccountBridgeRequestNames.ReadCoreSpaces or Account.AccountBridgeRequestNames.WriteCoreSpaces ||
            request.Name.StartsWith("roomLobby.", StringComparison.Ordinal) ||
            Images.RemoteImageCacheBridge.Requests.Contains(request.Name) ||
            request.Name is "marketplace.read" or "marketplace.preferences" or "marketplace.trade" or
                "marketplace.records" or "marketplace.contracts" or "marketplace.warehouse" or "marketplace.notices" or "marketplace.chat" or "marketplace.listings" or "tradeProfile.read" or "tradeProfile.write" ||
            Account.DailySignBridgeRequestNames.Methods.Contains(request.Name) ||
            request.Name.StartsWith("hangarReader.", StringComparison.Ordinal))
        {
            return _wallpapers != null && Wallpapers.WallpaperBridge.Observes(request.Name)
                ? ObserveWallpaperAsync(request, cancellationToken)
                : _account.DispatchAsync(request, cancellationToken);
        }

        if (request.Name.StartsWith("applicationPreferences.", StringComparison.Ordinal))
        {
            return _applicationPreferences.DispatchAsync(request, cancellationToken);
        }

        if (request.Name.StartsWith(Overlay.OverlayAppearanceLivePreviewDispatcher.Capability + ".", StringComparison.Ordinal))
        {
            return _appearanceLivePreview is not null
                ? _appearanceLivePreview.DispatchAsync(request, cancellationToken)
                : ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.ErrorResponse(request,
                    new BridgeError(BridgeErrorCodes.CapabilityUnavailable, "Appearance preview is unavailable.")), []));
        }

        if (_overlay != null && request.Name.StartsWith("overlay.", StringComparison.Ordinal))
        {
            return _overlay.DispatchAsync(request, cancellationToken);
        }

        return ValueTask.FromResult(
            new BridgeDispatchBatch(
                BridgeEnvelope.ErrorResponse(
                    request,
                    new BridgeError(
                        BridgeErrorCodes.CapabilityUnavailable,
                        "Native Host capability is unavailable.")),
                []));
    }

    private async ValueTask<BridgeDispatchBatch> ObserveWallpaperAsync(BridgeEnvelope request, CancellationToken token)
    {
        var batch = await _account.DispatchAsync(request, token).ConfigureAwait(false);
        _wallpapers!.Observe(request, batch.Response, token);
        return batch;
    }

    private async ValueTask<BridgeDispatchBatch> ObserveRallyResponseAsync(BridgeEnvelope request, CancellationToken token)
    {
        var batch = await _account.DispatchAsync(request, token).ConfigureAwait(false);
        return await NativeHostPipeServer.KeepEventsOnFailureAsync(request, batch, async () =>
            batch with { Response = await _notifications!.ObserveAsync(request, batch.Response, token).ConfigureAwait(false) }).ConfigureAwait(false);
    }

    private async ValueTask<BridgeDispatchBatch> ObserveRoomReadAsync(BridgeEnvelope request, CancellationToken token)
    {
        var batch = await _account.DispatchAsync(request, token).ConfigureAwait(false);
        return await NativeHostPipeServer.KeepEventsOnFailureAsync(request, batch, async () =>
        {
            if (_audio is Notifications.NotificationAudioBridgeDispatcher audio) audio.ObserveRoomRead(request, batch.Response, token);
            var response = _notifications == null ? batch.Response :
                await _notifications.ObserveAsync(request, batch.Response, token).ConfigureAwait(false);
            return batch with { Response = response };
        }).ConfigureAwait(false);
    }

    private void Publish(BridgeEnvelope envelope)
    {
        if (envelope.Name is "account.changed" or "bootstrap.invalidated")
        {
            _notificationDnd?.ResetSummaryForSession();
            _notifications?.Reset();
            if (_audio is Notifications.NotificationAudioBridgeDispatcher audio)
                audio.ResetAutomaticSession();
        }
        EventReady?.Invoke(envelope);
    }

    private async ValueTask<BridgeDispatchBatch> StopAndShutdownAsync(Func<long> generation,
        Func<CancellationToken, Task<bool>> stopPublication,
        BridgeEnvelope request, CancellationToken token)
    {
        BridgeEnvelopeValidator.ValidateWireShape(request);
        BridgeEnvelopeValidator.RequireCurrentVersion(request);
        if (request.MessageType == BridgeMessageTypes.Request && request.SessionGeneration == generation())
            await stopPublication(token).ConfigureAwait(false);
        return await _host.DispatchAsync(request, token).ConfigureAwait(false);
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        if (_menuHotkeys != null) _menuHotkeys.EventReady -= Publish;
        _menuHotkeys?.Dispose();
        _menuBrowserResume?.Dispose();
        _menuScreenshotDirectory?.Dispose();
        _playerActivity?.Dispose();
        _runtimeFacts?.Dispose();
        _clientLicense?.Dispose();
        if (_updates != null) _updates.EventReady -= Publish;
        _updates?.Dispose();
        _helpSupport?.Dispose();
        _catalog?.Dispose();
        _shipSpecifications?.Dispose();
        _marketplacePublic?.Dispose();
        _publicOrganization?.Dispose();
        _publicCitizen?.Dispose();
        _publicImages?.Dispose();
        _storageMigration?.Dispose();
        _overlayRuntimeStatus?.Dispose();
        _localHistory?.Dispose();
        _localEventExport?.Dispose();
        _localEventClear?.Dispose();
        _playReminder?.Dispose();
        _execHangar?.Dispose();
        _keyBindings?.Dispose();
        _firstUseDeviceReview?.Dispose();
        _firstUseStatistics?.Dispose();
        _guideState?.Dispose();
        _pointsShopTab?.Dispose();
        _firstUseOverlayObservation?.Dispose();
        _firstUseOnlineReview?.Dispose();
        _firstUseMode?.Dispose();
        _firstUseOnlineInstallation?.Dispose();
        _firstUseStartup?.Dispose();
        _firstUse?.Dispose();
        _host.EventReady -= Publish;
        _account.EventReady -= Publish;
        _applicationPreferences.EventReady -= Publish;
        if (_notifications != null) _notifications.EventReady -= Publish;
        _host.Dispose();
        _account.Dispose();
        _applicationPreferences.Dispose();
        _hangarSandbox?.Dispose();
        _appearanceLivePreview?.Dispose();
        if (_overlay != null) _overlay.EventReady -= Publish;
        _overlay?.Dispose();
        _audio?.Dispose();
        if (_wallpapers != null) _wallpapers.EventReady -= Publish;
        _wallpapers?.Dispose();
        if (_notificationDnd != null) _notificationDnd.EventReady -= Publish;
        _notificationDnd?.Dispose();
        if (_support != null) _support.EventReady -= Publish;
        _support?.Dispose();
        _notifications?.Dispose();
        _notificationPolicies?.Dispose();
    }
}
