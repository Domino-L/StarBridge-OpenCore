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
    private readonly IBridgeRequestDispatcher? _telemetry;
    private readonly IBridgeRequestDispatcher? _runtimeFacts;
    private readonly IBridgeRequestDispatcher? _clientLicense;
    private readonly IBridgeRequestDispatcher? _updates;
    private readonly IBridgeRequestDispatcher? _helpSupport;
    private readonly Catalog.CatalogBridgeDispatcher? _catalog;
    private readonly Ships.ShipSpecificationsBridgeDispatcher? _shipSpecifications;
    private readonly Marketplace.MarketplacePublicBridgeDispatcher? _marketplacePublic;
    private readonly Images.PublicImageBridgeDispatcher? _publicImages;
    private readonly OfficialStatusBridgeDispatcher? _officialStatus;
    private readonly HomeNewsBridgeDispatcher? _homeNews;
    private readonly IBridgeRequestDispatcher? _storageMigration;
    private readonly IBridgeRequestDispatcher? _clientRestart;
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
        IBridgeRequestDispatcher? clientRestart = null,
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
        Images.PublicImageBridgeDispatcher? publicImages = null,
        OfficialStatusBridgeDispatcher? officialStatus = null,
        IBridgeRequestDispatcher? telemetry = null,
        HomeNewsBridgeDispatcher? homeNews = null)
    {
        _host = host ?? throw new ArgumentNullException(nameof(host));
        _account = account ?? throw new ArgumentNullException(nameof(account));
        _applicationPreferences = applicationPreferences ??
            throw new ArgumentNullException(nameof(applicationPreferences));
        _host.EventReady += Publish;
        _telemetry = telemetry;
        if (_telemetry != null) _telemetry.EventReady += Publish;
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
        _publicImages = publicImages;
        _officialStatus = officialStatus;
        _homeNews = homeNews;
        _storageMigration = storageMigration;
        _clientRestart = clientRestart;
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
        // Native keeps the device settings dispatcher alive across account replacements.
        // Resolve the current observer under a slot lease, never capture the startup owner.
        if (_playerActivity != null && account is NativeAccountRuntimeBinding binding)
        {
            _playerActivity.ReadDirectory = () => binding.Read(owner => owner.ReadActivityDirectory(),
                new Notifications.PlayerActivityDirectory());
            _playerActivity.ObservationPreferencesChanged += RefreshActivityObservation;
        }
        if (_support != null) _support.EventReady += Publish;
        _notifications = notifications;
        if (_notifications != null) _notifications.EventReady += Publish;
        _account.EventReady += Publish;
        _applicationPreferences.EventReady += Publish;
    }

    public event Action<BridgeEnvelope>? EventReady;

    private void RefreshActivityObservation()
    {
        if (_account is NativeAccountRuntimeBinding binding)
            binding.Read(owner => owner.RefreshActivityObservation(), false);
    }


    // Shared by dispatch and the Flutter request inventory guard. This describes ownership;
    // availability still depends on the configured module and its own runtime gates.
    internal static bool MatchesRoute(string name, string owner) => owner switch
    {
        "_firstUse" => Onboarding.FirstUseBridgeDispatcher.Handles(name),
        "_firstUseStartup" => name == Onboarding.FirstUseStartupBridgeDispatcher.ReadRequest,
        "_firstUseOnlineInstallation" => Onboarding.FirstUseOnlineInstallationBridgeDispatcher.Handles(name),
        "_firstUseMode" => Onboarding.FirstUseModeBridgeDispatcher.Handles(name),
        "_firstUseOnlineReview" => Onboarding.FirstUseOnlineReviewBridgeDispatcher.Handles(name),
        "_firstUseOverlayObservation" => name == Onboarding.NativeOverlayObservationBridgeDispatcher.ReadRequest,
        "_guideState" => Onboarding.GuideStateBridgeDispatcher.Handles(name),
        "_pointsShopTab" => Onboarding.PointsShopTabBridgeDispatcher.Handles(name),
        "_firstUseStatistics" => Onboarding.LocalStatisticsChoiceBridgeDispatcher.Handles(name),
        "_firstUseDeviceReview" => name is Onboarding.LocalDeviceReviewBridgeDispatcher.ReadRequest or Onboarding.LocalDeviceReviewBridgeDispatcher.ConfirmRequest,
        "_menuScreenshotDirectory" => Settings.MenuScreenshotDirectoryBridgeDispatcher.Capabilities.Contains(name),
        "_menuBrowserResume" => Settings.MenuBrowserResumeBridgeDispatcher.Capabilities.Contains(name),
        "_menuHotkeys" => name.StartsWith("menuHotkey.", StringComparison.Ordinal),
        "_helpSupport" => Support.HelpSupportBridgeDispatcher.Capabilities.Contains(name),
        "_officialStatus" => name == OfficialStatusBridgeDispatcher.Read,
        "_homeNews" => HomeNewsBridgeDispatcher.Capabilities.Contains(name),
        "_storageMigration" => name is Storage.StorageMigrationBridgeDispatcher.ChooseRequest or Storage.StorageMigrationBridgeDispatcher.ConfirmRequest
            or Storage.StorageMigrationBridgeDispatcher.ResultRequest or Storage.StorageMigrationBridgeDispatcher.AcknowledgeRequest,
        "_clientRestart" => name == Updates.ClientRestartBridgeDispatcher.RequestName,
        "_wallpapers" => Wallpapers.WallpaperBridge.Capabilities.Contains(name),
        "_updates" => name is Updates.FlutterUpdateBridgeDispatcher.RequestName or Updates.FlutterUpdateBridgeDispatcher.ReadyRequestName
            or Updates.FlutterUpdateBridgeDispatcher.PrepareRequestName or Updates.FlutterUpdateBridgeDispatcher.HandoffRequestName
            or Updates.FlutterUpdateBridgeDispatcher.HeroReadRequestName
            or Updates.FlutterUpdateBridgeDispatcher.AutoStateRequestName
            or Updates.FlutterUpdateBridgeDispatcher.AutoPreferencesRequestName
            or Updates.SilentUpdateNotices.ReadRequest or Updates.SilentUpdateNotices.SeenRequest
            or Updates.FlutterUpdateBridgeDispatcher.SilentHandoffRequestName
            or Updates.FlutterUpdateBridgeDispatcher.RevokeSilentRequestName,
        "_playerActivity" => Notifications.PlayerActivityRuntime.Capabilities.Contains(name),
        "_clientLicense" => name is Support.ClientLicenseBridgeDispatcher.RequestName
            or Support.ClientLicenseBridgeDispatcher.NoticeRead or Support.ClientLicenseBridgeDispatcher.NoticeAccept,
        "_overlayRuntimeStatus" => name == Support.OverlayRuntimeStatusBridgeDispatcher.RequestName,
        "_telemetry" => Telemetry.TelemetryBridgeDispatcher.Requests.Contains(name),
        "_runtimeFacts" => name == Support.RuntimeFactsBridgeDispatcher.RequestName,
        "_localEventClear" => name == Support.LocalEventClearDispatcher.RequestName,
        "_localEventExport" => name == Support.LocalEventExportDispatcher.RequestName,
        "_localHistory" => name == Support.LocalEventHistoryBridgeDispatcher.RequestName,
        "_playReminder" => Reminders.ContinuousPlayBridgeDispatcher.AdvertisedCapabilities.Contains(name),
        "_execHangar" => Tools.ExecHangarBridgeDispatcher.Capabilities.Contains(name),
        "_keyBindings" => Tools.KeyBindingsBridgeDispatcher.Capabilities.Contains(name),
        "_support" => name.StartsWith("diagnostics.", StringComparison.Ordinal),
        "_notificationPolicies" => name.StartsWith("notificationPolicies.", StringComparison.Ordinal),
        "_notifications" => (name == "gameIdentity.notifyMismatch" ||
            name.StartsWith("notificationSettings.", StringComparison.Ordinal)),
        "_audio" => name.StartsWith("notificationAudio.", StringComparison.Ordinal),
        "_notificationDnd" => name.StartsWith("notificationDnd.", StringComparison.Ordinal),
        "_hangarSandbox" => name.StartsWith("hangarSandbox.", StringComparison.Ordinal),
        "_catalog" => Catalog.CatalogBridgeDispatcher.Handles(name),
        "_shipSpecifications" => name == Ships.ShipSpecificationsBridgeDispatcher.Capability,
        "_marketplacePublic" => name == Marketplace.MarketplacePublicBridgeDispatcher.Capability,
        "_publicImages" => name is (Images.PublicImageBridgeDispatcher.Open or Images.PublicImageBridgeDispatcher.Read),
        "_account" => AccountBridgeRuntime.HandlesLocalRecords(name) ||
            Hangar.HangarImageDraftBridge.Requests.Contains(name) ||
            AccountBridgeRuntime.IsActivityMethod(name) || name.StartsWith("account.", StringComparison.Ordinal) ||
            name is "social.wait" or "communities.wait" or "bridge.cancel" ||
            name is "accountSafety.read" or "accountSafety.appeal" ||
            name is "notificationInbox.read" or "notificationInbox.markRead" ||
            name.StartsWith("overlayScenes.", StringComparison.Ordinal) ||
            name is "overlayRoster.read" or "overlayRoster.update" ||
            name.StartsWith("profile.", StringComparison.Ordinal) ||
            name.StartsWith("personalProfile.", StringComparison.Ordinal) ||
            AccountBridgeRuntime.PointsRequests.Contains(name) ||
            name is AccountBridgeRuntime.AppearanceReadEquipped or AccountBridgeRuntime.AppearanceReadChatBubbles or AccountBridgeRuntime.AppearanceEquip ||
            name is "users.profile" or "users.social" ||
            name.StartsWith("privacy.", StringComparison.Ordinal) ||
            name is "eventSharing.read" or "eventSharing.save" or
                "friendSharing.read" or "friendSharing.save" or
                "gameIdVisibility.read" or "gameIdVisibility.save" or
                "gameIdVisibility.saveCallsign" or "gameIdVisibility.retrySync" or
                "friendRequests.privacyRead" or "friendRequests.privacyWrite" or
                "recentlyPlayed.privacyRead" or "recentlyPlayed.privacyWrite" ||
            name is "presence.read" or "presence.set" or "presence.activity" ||
            name.StartsWith("gameIdentity.", StringComparison.Ordinal) ||
            name.StartsWith("gameplayTime.", StringComparison.Ordinal) ||
            name.StartsWith("gameLog.", StringComparison.Ordinal) ||
            BlueprintRecordsRuntime.Handles(name) ||
            MissionRecordsRuntime.Handles(name) ||
            name.StartsWith("achievements.", StringComparison.Ordinal) ||
            name.StartsWith("scmAchievements.", StringComparison.Ordinal) ||
            name.StartsWith("officialFleet.", StringComparison.Ordinal) ||
            name.StartsWith("friends.", StringComparison.Ordinal) ||
            name.StartsWith("directMessages.", StringComparison.Ordinal) ||
            name.StartsWith("communities.", StringComparison.Ordinal) ||
            name.StartsWith("partyRooms.", StringComparison.Ordinal) ||
            name is Account.AccountBridgeRequestNames.ReadCoreSpaces or Account.AccountBridgeRequestNames.WriteCoreSpaces ||
            name.StartsWith("roomLobby.", StringComparison.Ordinal) ||
            Images.RemoteImageCacheBridge.Requests.Contains(name) ||
            name is "marketplace.read" or "marketplace.preferences" or "marketplace.trade" or
                "marketplace.records" or "marketplace.contracts" or "marketplace.warehouse" or "marketplace.notices" or "marketplace.chat" or "marketplace.listings" or "tradeProfile.read" or "tradeProfile.write" ||
            Account.DailySignBridgeRequestNames.Methods.Contains(name) ||
            name.StartsWith("hangarReader.", StringComparison.Ordinal),
        "_host" => name.StartsWith("host.", StringComparison.Ordinal),
        "_applicationPreferences" => name.StartsWith("applicationPreferences.", StringComparison.Ordinal),
        "_overlay" => name.StartsWith("overlay.", StringComparison.Ordinal),
        "_appearanceLivePreview" => name.StartsWith(Overlay.OverlayAppearanceLivePreviewDispatcher.Capability + ".", StringComparison.Ordinal),
        "_contractRecords" => name == Notifications.ContractRecordsReader.Read,
        _ => false
    };

    public ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request,
        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(request);
        if (_firstUse is Onboarding.FirstUseBridgeDispatcher setup && setup.HandlesLocalAccount(request.Name))
            return setup.DispatchLocalAccountAsync(request, cancellationToken);
        if (_firstUse != null && MatchesRoute(request.Name, "_firstUse"))
            return _firstUse.DispatchAsync(request, cancellationToken);
        if (_firstUseStartup != null && MatchesRoute(request.Name, "_firstUseStartup"))
            return _firstUseStartup.DispatchAsync(request, cancellationToken);
        if (_firstUseOnlineInstallation != null && MatchesRoute(request.Name, "_firstUseOnlineInstallation"))
            return _firstUseOnlineInstallation.DispatchAsync(request, cancellationToken);
        if (_firstUseMode != null && MatchesRoute(request.Name, "_firstUseMode"))
            return _firstUseMode.DispatchAsync(request, cancellationToken);
        if (_firstUseOnlineReview != null && MatchesRoute(request.Name, "_firstUseOnlineReview"))
            return _firstUseOnlineReview.DispatchAsync(request, cancellationToken);
        if (_firstUseOverlayObservation != null && MatchesRoute(request.Name, "_firstUseOverlayObservation"))
            return _firstUseOverlayObservation.DispatchAsync(request, cancellationToken);
        if (_guideState != null && MatchesRoute(request.Name, "_guideState"))
            return _guideState.DispatchAsync(request, cancellationToken);
        if (_pointsShopTab != null && MatchesRoute(request.Name, "_pointsShopTab"))
            return _pointsShopTab.DispatchAsync(request, cancellationToken);
        if (_firstUseStatistics != null && MatchesRoute(request.Name, "_firstUseStatistics"))
            return _firstUseStatistics.DispatchAsync(request, cancellationToken);
        if (_firstUseDeviceReview != null && MatchesRoute(request.Name, "_firstUseDeviceReview"))
            return _firstUseDeviceReview.DispatchAsync(request, cancellationToken);
        if (_menuScreenshotDirectory != null && MatchesRoute(request.Name, "_menuScreenshotDirectory"))
            return _menuScreenshotDirectory.DispatchAsync(request, cancellationToken);
        if (_menuBrowserResume != null && MatchesRoute(request.Name, "_menuBrowserResume"))
            return _menuBrowserResume.DispatchAsync(request, cancellationToken);
        if (_menuHotkeys != null && MatchesRoute(request.Name, "_menuHotkeys"))
            return _menuHotkeys.DispatchAsync(request, cancellationToken);
        if (_helpSupport != null && MatchesRoute(request.Name, "_helpSupport"))
            return _helpSupport.DispatchAsync(request, cancellationToken);
        if (_storageMigration != null && MatchesRoute(request.Name, "_storageMigration"))
            return _storageMigration.DispatchAsync(request, cancellationToken);
        if (_clientRestart != null && MatchesRoute(request.Name, "_clientRestart"))
            return _clientRestart.DispatchAsync(request, cancellationToken);
        if (_wallpapers != null && MatchesRoute(request.Name, "_wallpapers"))
            return _wallpapers.DispatchAsync(request, cancellationToken);
        if (_updates != null && MatchesRoute(request.Name, "_updates"))
            return _updates.DispatchAsync(request, cancellationToken);
        if (_playerActivity != null && MatchesRoute(request.Name, "_playerActivity"))
            return _playerActivity.DispatchAsync(request, cancellationToken);
        if (_clientLicense != null && MatchesRoute(request.Name, "_clientLicense"))
            return _clientLicense.DispatchAsync(request, cancellationToken);
        if (_overlayRuntimeStatus != null && MatchesRoute(request.Name, "_overlayRuntimeStatus"))
            return _overlayRuntimeStatus.DispatchAsync(request, cancellationToken);
        if (_telemetry != null && MatchesRoute(request.Name, "_telemetry"))
            return _telemetry.DispatchAsync(request, cancellationToken);
        if (_runtimeFacts != null && MatchesRoute(request.Name, "_runtimeFacts"))
            return _runtimeFacts.DispatchAsync(request, cancellationToken);
        if (_localEventClear != null && MatchesRoute(request.Name, "_localEventClear"))
            return _localEventClear.DispatchAsync(request, cancellationToken);
        if (_localEventExport != null && MatchesRoute(request.Name, "_localEventExport"))
            return _localEventExport.DispatchAsync(request, cancellationToken);
        if (_localHistory != null && MatchesRoute(request.Name, "_localHistory"))
            return _localHistory.DispatchAsync(request, cancellationToken);
        if (_playReminder != null && MatchesRoute(request.Name, "_playReminder"))
            return _playReminder.DispatchAsync(request, cancellationToken);
        if (_execHangar != null && MatchesRoute(request.Name, "_execHangar"))
            return _execHangar.DispatchAsync(request, cancellationToken);
        if (_keyBindings != null && MatchesRoute(request.Name, "_keyBindings"))
            return _keyBindings.DispatchAsync(request, cancellationToken);
        if (_support != null && MatchesRoute(request.Name, "_support"))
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
        if (MatchesRoute(request.Name, "_contractRecords") && _contractRecords is not null)
            return ValueTask.FromResult(_contractRecords.Dispatch(request, cancellationToken));
        if (request.Name == "notificationInbox.read" && (_audio != null || _notifications != null))
            return ObserveRoomReadAsync(request, cancellationToken);
        if (_notificationPolicies != null && MatchesRoute(request.Name, "_notificationPolicies"))
            return _notificationPolicies.DispatchAsync(request, cancellationToken);
        if (_notifications != null && MatchesRoute(request.Name, "_notifications"))
            return _notifications.DispatchAsync(request, cancellationToken);
        if (_audio != null && MatchesRoute(request.Name, "_audio"))
            return _audio.DispatchAsync(request, cancellationToken);
        if (_notificationDnd != null && MatchesRoute(request.Name, "_notificationDnd"))
            return _notificationDnd.DispatchAsync(request, cancellationToken);
        if (_hangarSandbox != null && MatchesRoute(request.Name, "_hangarSandbox"))
            return _hangarSandbox.DispatchAsync(request, cancellationToken);
        if (MatchesRoute(request.Name, "_host"))
        {
            if (request.Name == "host.shutdown" && _account is AccountBridgeRuntime account)
                return StopAndShutdownAsync(() => account.Generation, account.StopPrivacyPublicationAsync, request, cancellationToken);
            if (request.Name == "host.shutdown" && _account is NativeAccountRuntimeBinding binding)
                return StopAndShutdownAsync(() => binding.Generation, binding.StopPrivacyPublicationAsync, request, cancellationToken);
            return _host.DispatchAsync(request, cancellationToken);
        }

        if (_catalog is not null && MatchesRoute(request.Name, "_catalog"))
            return _catalog.DispatchAsync(request, cancellationToken);
        if (_shipSpecifications is not null && MatchesRoute(request.Name, "_shipSpecifications"))
            return _shipSpecifications.DispatchAsync(request, cancellationToken);
        if (_marketplacePublic is not null && MatchesRoute(request.Name, "_marketplacePublic"))
            return _marketplacePublic.DispatchAsync(request, cancellationToken);
        if (_publicImages is not null && MatchesRoute(request.Name, "_publicImages"))
            return _publicImages.DispatchAsync(request, cancellationToken);
        if (_officialStatus is not null && MatchesRoute(request.Name, "_officialStatus"))
            return _officialStatus.DispatchAsync(request, cancellationToken);
        if (_homeNews is not null && MatchesRoute(request.Name, "_homeNews"))
            return _homeNews.DispatchAsync(request, cancellationToken);
        if (MatchesRoute(request.Name, "_account"))
        {
            return _wallpapers != null && Wallpapers.WallpaperBridge.Observes(request.Name)
                ? ObserveWallpaperAsync(request, cancellationToken)
                : request.Name == Account.AccountBridgeRequestNames.GetCurrent ? DispatchClientReadyAsync(request, cancellationToken)
                : _account.DispatchAsync(request, cancellationToken);
        }

        if (MatchesRoute(request.Name, "_applicationPreferences"))
        {
            return _applicationPreferences.DispatchAsync(request, cancellationToken);
        }

        if (MatchesRoute(request.Name, "_appearanceLivePreview"))
        {
            return _appearanceLivePreview is not null
                ? _appearanceLivePreview.DispatchAsync(request, cancellationToken)
                : ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.ErrorResponse(request,
                    new BridgeError(BridgeErrorCodes.CapabilityUnavailable, "Appearance preview is unavailable.")), []));
        }

        if (_overlay != null && MatchesRoute(request.Name, "_overlay"))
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
            lock (_clientGate) _heldPlace = null;
        }
        if (envelope.Name == Achievements.LeaderboardPlaceDelivery.ClientEvent)
            lock (_clientGate)
                if (!_clientReady || EventReady is null) { _heldPlace = envelope; return; }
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

    // A top-100 place reached while no client can draw it: the latest one waits for the next client.
    private readonly object _clientGate = new();
    private bool _clientReady;
    private BridgeEnvelope? _heldPlace;

    // A client that has read its account can match an account event; before that it would drop it.
    private async ValueTask<BridgeDispatchBatch> DispatchClientReadyAsync(BridgeEnvelope request, CancellationToken token)
    {
        var batch = await _account.DispatchAsync(request, token).ConfigureAwait(false);
        if (batch.Response.Status != BridgeResponseStatuses.Ok) return batch;
        BridgeEnvelope? held;
        lock (_clientGate)
        {
            _clientReady = true;
            held = _heldPlace;
            _heldPlace = null;
        }
        return held is not null && Renumbered(held) is { } place ? batch with { Events = [.. batch.Events, place] } : batch;
    }

    // The client drops an event older than one it has seen, so a held one takes a new number.
    private BridgeEnvelope? Renumbered(BridgeEnvelope held)
    {
        try
        {
            return _account switch
            {
                NativeAccountRuntimeBinding binding => binding.HostEvent(held.SessionGeneration, held.Name, held.Payload),
                AccountBridgeRuntime account => held.SessionGeneration == account.Generation
                    ? account.HostEvent(held.SessionGeneration, held.Name, held.Payload) : null,
                _ => held
            };
        }
        catch (OperationCanceledException) { return null; } // The account it belongs to is gone.
    }

    internal void ClientDisconnected()
    {
        lock (_clientGate) _clientReady = false;
    }

    internal void DisconnectTelemetry() =>
        (_telemetry as Telemetry.TelemetryBridgeDispatcher)?.Disconnect();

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
        if (_playerActivity != null)
        {
            _playerActivity.ObservationPreferencesChanged -= RefreshActivityObservation;
            _playerActivity.ReadDirectory = null;
            _playerActivity.Dispose();
        }
        _runtimeFacts?.Dispose();
        _clientLicense?.Dispose();
        if (_updates != null) _updates.EventReady -= Publish;
        _updates?.Dispose();
        _helpSupport?.Dispose();
        _catalog?.Dispose();
        _shipSpecifications?.Dispose();
        _marketplacePublic?.Dispose();
        _publicImages?.Dispose();
        _officialStatus?.Dispose();
        _homeNews?.Dispose();
        _storageMigration?.Dispose();
        _clientRestart?.Dispose();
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
        if (_telemetry != null) _telemetry.EventReady -= Publish;
        _telemetry?.Dispose();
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
