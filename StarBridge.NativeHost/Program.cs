using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime.Support;
using StarBridge.HostRuntime.Updates;
using StarBridge.HostRuntime.Wallpapers;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Reminders;
using StarBridge.HostRuntime.Tools;
using StarBridge.HostRuntime.Telemetry;
using StarBridge.NativeHost;
using StarBridge.OverlayRuntime.Windows;
using System.Diagnostics;

// Packaging probe: exit before parent validation, storage, account or UI startup.
if (args is ["--launch-health", var healthRoot, var healthParent] && int.TryParse(healthParent, out var healthPid))
    return await InstalledLaunchHealthBootstrap.RunAsync(healthRoot, healthPid);

if (args is ["--update-probe"])
{
    return UpdateRuntimeProbe.Run();
}

if (args is ["--overlay-source-build-info"])
{
    var flag = System.Reflection.CustomAttributeExtensions.GetCustomAttributes<System.Reflection.AssemblyMetadataAttribute>(
        typeof(OverlayBridgeDispatcher).Assembly)
        .SingleOrDefault(attribute => attribute.Key == "StarBridgeEnableOverlaySourcePresets")?.Value;
    if (!bool.TryParse(flag, out var enabled)) return 2;
    Console.WriteLine("overlay-source-presets=" + enabled.ToString().ToLowerInvariant());
    return 0;
}

if (!NativeHostStartupOptions.TryParse(args, out var options) || options is null)
{
    return 2;
}

Process parent;
try
{
    parent = Process.GetProcessById(options.ParentProcessId);
}
catch (ArgumentException)
{
    return 3;
}

using (parent)
using (var lifetime = new CancellationTokenSource())
{
    string? flutterExecutablePath = null;
    try
    {
        flutterExecutablePath = parent.MainModule?.FileName;
    }
    catch
    {
        // Application preferences remain available, but startup registration
        // will fail closed if Windows does not expose the Flutter parent path.
    }

    var updateReporter = FlutterUpdateStartupReporter.FromEnvironment(parent.Id, flutterExecutablePath);
    // The sandbox folder comes only from the environment; without a usable one the
    // Host starts normally and logs why (no developer path is built in).
    var hangarSandbox = StarBridge.HostRuntime.Hangar.HangarSandboxLocation.Resolve(
        Environment.GetEnvironmentVariable, out var hangarSandboxRefusal);
    if (hangarSandboxRefusal is not null)
        StarBridge.HostRuntime.Hangar.HangarSandboxLocation.ReportRefusal(HostDataRoot.BootstrapDirectory, hangarSandboxRefusal);
    var isolatedHangar = hangarSandbox is not null;
    await using var telemetry = isolatedHangar ? null : StarBridge.HostRuntime.Telemetry.GameTelemetryRuntime.Start();
    if (hangarSandbox is not null)
        HostDataRoot.UsePreparedRoot(hangarSandbox.DataRoot);
    if (!isolatedHangar)
    {
        await StarBridge.HostRuntime.Storage.StorageStartupPreflight.RunAsync(HostDataRoot.BootstrapDirectory, lifetime.Token,
            installDirectory: flutterExecutablePath is null ? null : Path.GetDirectoryName(flutterExecutablePath));
    }
    // Acquire before resolving the locator or constructing any product stores.
    // Reverse using order retains this until journals and dispatchers are closed.
    using var storageActivity = isolatedHangar ? null :
        StarBridge.HostRuntime.Storage.StorageActivityLease.AcquireWriter(HostDataRoot.BootstrapDirectory);
    StarBridge.HostRuntime.Auth.ScmEnvironmentSettings? publicEndpoints = null;
    if (!isolatedHangar)
    {
        try { publicEndpoints = StarBridge.HostRuntime.Auth.ScmEnvironmentSettings.Load(); }
        catch (InvalidOperationException) { /* Invalid endpoint configuration leaves public services unavailable. */ }
    }
    if (publicEndpoints is not null && (publicEndpoints.ApiBaseUri.UserInfo.Length != 0 ||
        publicEndpoints.RelayBaseUri.UserInfo.Length != 0))
        publicEndpoints = null;
    var relayUri = publicEndpoints?.RelayBaseUri;
    var releaseAssembly = System.Reflection.Assembly.GetExecutingAssembly();
    var firstUseEnabled = bool.TryParse(System.Reflection.CustomAttributeExtensions.GetCustomAttributes<System.Reflection.AssemblyMetadataAttribute>(releaseAssembly)
        .SingleOrDefault(attribute => attribute.Key == "StarBridgeEnableFirstUse")?.Value, out var enableFirstUse) && enableFirstUse;
    if (firstUseEnabled && !isolatedHangar)
        StarBridge.HostRuntime.Onboarding.FirstUseModeStore.MigrateRetainedOfflineAtStartup(HostDataRoot.CurrentRoot);
    var updateVersion = new ApplicationRuntimeFactsReader(HostDataRoot.CurrentRoot, flutterExecutablePath).Read().ApplicationVersion;
    using var launchHealth = isolatedHangar ? null : InstalledLaunchHealthMonitor.TryCreate(parent, flutterExecutablePath, HostDataRoot.CurrentRoot);
    var updatePlatform = System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture == System.Runtime.InteropServices.Architecture.X64
        ? "windows-x64" : "unsupported";
    NativeAccountRuntimeBinding? updateBinding = null;
    bool? ReadRegion() => updateBinding?.Read(owner => owner.RouteState?.Classification, (bool?)null);
    var updateSource = FlutterReleaseUpdateSource.FromRelease(releaseAssembly,
        updateVersion, updatePlatform, ReadRegion, HostDataRoot.CurrentRoot);
    using var installedUpdates = !isolatedHangar && FlutterReleaseUpdateSource.InstallationEnabled(releaseAssembly)
        ? FlutterInstalledUpdateInstallation.TryCreate(updateSource, parent, HostDataRoot.CurrentRoot) : null;
    using var legacyCleanup = isolatedHangar ? null :
        LegacyCleanupLauncher.TryCreate(releaseAssembly, parent, HostDataRoot.CurrentRoot);
    var firstUseStartupReader = isolatedHangar || !firstUseEnabled ? null : new StarBridge.HostRuntime.Onboarding.FirstUseStartupReader(
        HostDataRoot.CurrentRoot, () => StarBridge.HostRuntime.Onboarding.FirstUseStartupReader.ReadInstalledSource(
            flutterExecutablePath, Environment.ProcessPath!, HostDataRoot.CurrentRoot));
    // Shared non-UI WPF journal; no new Game.log watcher. Dispose after the pipe stops.
    using var eventJournal = isolatedHangar ? null : new LocalGameEventJournal(
        Path.Combine(HostDataRoot.CurrentRoot, "local-event-log.json"));
    eventJournal?.Load();
    await using var contractHistory = isolatedHangar ? null : new LocalContractHistory(HostDataRoot.CurrentRoot);
    if (installedUpdates is not null) AutoUpdateScheduler.RestoreServiceStatus(HostDataRoot.CurrentRoot, updateVersion!);
    var account = isolatedHangar
        ? AccountBridgeRuntime.CreateIsolatedSandboxShell()
        : await AccountBridgeRuntime.CreateDefaultAsync(cancellationToken: lifetime.Token,
            eventJournal: eventJournal?.IsWritable == true ? eventJournal : null, enableFirstUseModes: firstUseEnabled,
            contractHistory: contractHistory);
    await using var accountBinding = new NativeAccountRuntimeBinding(account);
    StarBridge.HostRuntime.Telemetry.TelemetryBridgeDispatcher? telemetrySettings = null;
    using var lastDrinkFeed = new TelemetryLastDrinkFeed(telemetry, account.LastDrinkDetector,
        () => telemetrySettings?.AchievementsEnabled == true);
    lastDrinkFeed.Qualified += (_, _) => account.NoteLastDrinkQualified();
    account.TelemetryAchievementsEnabled = () => telemetrySettings?.AchievementsEnabled == true;
    updateBinding = accountBinding;
    using var globalQuiet = new GlobalQuietRuntime(new GlobalQuietStore(HostDataRoot.CurrentRoot),
        time: null, timeZone: null, generation: () => accountBinding.Generation);
    await using var autoUpdates = installedUpdates is null ? null : AutoUpdateScheduler.Create(releaseAssembly,
        HostDataRoot.CurrentRoot, updateVersion!, updatePlatform, account.PublicNetwork, ReadRegion);
    await using var wallpaperHost = isolatedHangar ? null :
        new WallpaperHost(releaseAssembly, HostDataRoot.CurrentRoot, flutterExecutablePath, accountBinding, account.PublicNetwork);

    StarBridge.NativeBridge.BridgeAccountContext? LocalHistoryOwner() => accountBinding.Read(
        owner => owner.LocalEventHistoryOwner, (StarBridge.NativeBridge.BridgeAccountContext?)null);
    var localHistoryReader = new LocalEventJournalReader(HostDataRoot.CurrentRoot,
        contractDataRoot: () => contractHistory?.DirectoryFor(LocalHistoryOwner()));
    using var firstUseModeDispatcher = isolatedHangar || !firstUseEnabled ? null : accountBinding.CreateModeDispatcher();
    var exportPicker = new WindowsGameplayExportPicker(() =>
    {
        parent.Refresh();
        return parent.HasExited ? 0 : parent.MainWindowHandle;
    });
    var storagePicker = new WindowsStorageFolderPicker(() =>
    {
        parent.Refresh();
        return parent.HasExited ? 0 : parent.MainWindowHandle;
    });
    var storageHelperPath = Path.Combine(AppContext.BaseDirectory, "maintenance", "StarBridge.UpdateHelper.exe");
    var storageMigration = isolatedHangar || !File.Exists(storageHelperPath) ? null :
        new StarBridge.HostRuntime.Storage.StorageMigrationBridgeDispatcher(
            new StarBridge.HostRuntime.Storage.StorageMigrationSelection(
                HostDataRoot.BootstrapDirectory, () => HostDataRoot.CurrentRoot,
                storagePicker.ChooseAsync,
                new StarBridge.HostRuntime.Storage.StorageMigrationInstallation(
                    HostDataRoot.BootstrapDirectory, storageHelperPath, parent).HandoffAsync,
                installDirectory: flutterExecutablePath is null ? null : Path.GetDirectoryName(flutterExecutablePath)),
            () => accountBinding.Generation,
            new StarBridge.HostRuntime.Storage.StorageMigrationResultStore(HostDataRoot.BootstrapDirectory));
    var clientRestart = isolatedHangar || !firstUseEnabled || !File.Exists(storageHelperPath) ? null :
        new ClientRestartBridgeDispatcher(account, new ClientRestartInstallation(storageHelperPath, parent));
    var applicationPreferences = new ApplicationPreferencesBridgeDispatcher(
        HostDataRoot.CurrentRoot,
        () => accountBinding.Generation,
        flutterExecutablePath);
    var menuBrowserResume = new MenuBrowserResumeBridgeDispatcher(
        HostDataRoot.CurrentRoot, () => accountBinding.DeviceOverlayScope);
    var screenshotPicker = new WindowsStorageFolderPicker(() =>
    {
        parent.Refresh();
        return parent.HasExited ? 0 : WindowsStorageFolderPicker.ClientOwner(parent.Id, parent.MainWindowHandle);
    });
    var menuScreenshotDirectory = isolatedHangar ? null : new MenuScreenshotDirectoryBridgeDispatcher(
        HostDataRoot.CurrentRoot, () => accountBinding.Generation, screenshotPicker.ChooseAsync);
    var localGamePresence = new StarBridge.HostRuntime.Presence.LocalGamePresenceReader(
        trustedVersion: () => accountBinding.Read(owner => owner.ConfirmedGameVersion, (string?)null),
        journal: eventJournal?.IsWritable == true ? eventJournal : null);
    IReadOnlyList<string> ReadOverlayEntitlements() =>
        accountBinding.Read(owner => owner.CurrentOverlayEntitlements, Array.Empty<string>());
    var overlayRuntime = WindowsInformationOverlayRuntimeFactory.Create(
        () => accountBinding.Read(owner => owner.CurrentGameSession, StarBridge.HostRuntime.Presence.GameLogSessionSnapshot.Empty),
        ReadOverlayEntitlements,
        () => accountBinding.Read(owner => owner.CurrentRoomOverlay, (InformationOverlayRoomContent?)null),
        () => accountBinding.Read(owner => owner.CurrentCommunityOverlay, (InformationOverlayCommunityContent?)null),
        () => accountBinding.Read(owner => owner.CurrentOverlaySceneMode, (string?)null),
        () => applicationPreferences.CurrentLocaleOverride,
        () => accountBinding.Read(owner => owner.CurrentOverlayRosterPreferences, InformationOverlayRosterPreferences.Empty),
        localGamePresence.Read,
        token => accountBinding.RunAsync((owner, cancellation) => owner.PrepareCommunityOverlayAsync(cancellation), token),
        workspace => accountBinding.Read(owner => owner.ReadOverlayModules(workspace), new InformationOverlayModuleReadResult(null, "overlay.identity_unavailable")),
        installedAppearanceDataRoot: HostDataRoot.CurrentRoot,
        installedAppearanceProgress: isolatedHangar ? null : account.CreateInstalledAppearanceProgress(),
        localSource: account.FirstUseOverlaySource, quiet: globalQuiet, accountBinding: accountBinding);
    var reminderSink = overlayRuntime as IContinuousPlayReminderSink;
    var menuHotkeys = !isolatedHangar && overlayRuntime is IMenuHotkeyRuntime menuRuntime
        ? new MenuHotkeyBridgeDispatcher(menuRuntime, () => accountBinding.DeviceOverlayScope,
            accountBinding.DeviceMenuHotkeyIntent, parent.Id, applicationPreferences.MenuHotkeyPreferences) : null;
    if (menuHotkeys is not null) account.ConfigureMenuHotkeys(menuHotkeys);
    var desktopNotifications = WindowsInformationOverlayRuntimeFactory.CreateDesktopNotifications(parent.Id, globalQuiet);
    var activityEnvironment = new WindowsNotificationActivity(parent.Id);
    // One device-only preferences/test entry also exists on a local cold start.
    // It never receives social observations; those belong to each account graph.
    var playerActivity = isolatedHangar ? null : new PlayerActivityRuntime(
        HostDataRoot.CurrentRoot, () => accountBinding.Generation, desktopNotifications,
        () => activityEnvironment.ReadPlayerActivity(overlayRuntime as IRuntimeOverlayStatusReader), quiet: globalQuiet);
    var previewClient = new WindowsOverlayPreviewRegisteredClient(parent.Id, Environment.ProcessId, () => !parent.HasExited);
    var appearanceLivePreview = !isolatedHangar && overlayRuntime is IInformationOverlayLivePreviewRuntime previewRuntime &&
        overlayRuntime is IInformationOverlayLivePreviewControls && overlayRuntime is IInformationOverlayLivePreviewPlayback
        ? new OverlayAppearanceLivePreviewDispatcher(previewRuntime, () => accountBinding.Generation,
            () => accountBinding.DeviceOverlayScope, previewClient.Resolve, previewClient.Capture) : null;
    var lifecycle = new HostBridgeDispatcher(
        Guid.NewGuid().ToString("N"),
        () => accountBinding.Generation,
        StarBridge.NativeHost.NativeHostCapabilities.Compose(
        [
            .. firstUseEnabled && firstUseModeDispatcher is not null && reminderSink is not null
                ? new[] { StarBridge.HostRuntime.Onboarding.FirstUseBridgeDispatcher.Capability } : Array.Empty<string>(),
            .. firstUseStartupReader is null ? Array.Empty<string>() : new[] { StarBridge.HostRuntime.Onboarding.FirstUseStartupBridgeDispatcher.Capability },
            .. menuHotkeys is null ? Array.Empty<string>() : new[] { MenuHotkeyBridgeDispatcher.Capability, MenuHotkeyBridgeDispatcher.CompanionCapability },
            .. playerActivity is null ? Array.Empty<string>() : PlayerActivityRuntime.Capabilities,
            "host.gamePresence",
            "communities.logo",
            "communities.wideImage",
            "account.avatarImages",
            .. AccountBridgeRuntime.AdvertisedCapabilities,
            StarBridge.HostRuntime.Images.PublicImageBridgeDispatcher.Open,
            StarBridge.HostRuntime.Images.PublicImageBridgeDispatcher.Read,
            OfficialStatusBridgeDispatcher.Read,
            .. HomeNewsBridgeDispatcher.Capabilities,
            .. publicEndpoints is null ? Array.Empty<string>() : new[] { StarBridge.HostRuntime.Ships.ShipSpecificationsBridgeDispatcher.Capability },
            .. publicEndpoints is null ? Array.Empty<string>() : StarBridge.HostRuntime.Catalog.CatalogBridgeDispatcher.Capabilities,
            .. ApplicationPreferencesBridgeDispatcher.AdvertisedCapabilities,
            .. MenuBrowserResumeBridgeDispatcher.Capabilities,
            .. menuScreenshotDirectory is null ? Array.Empty<string>() : MenuScreenshotDirectoryBridgeDispatcher.Capabilities,
            .. OverlayBridgeDispatcher.AdvertisedCapabilities,
            .. appearanceLivePreview is null ? Array.Empty<string>() : new[] { OverlayAppearanceLivePreviewDispatcher.Capability },
        ],
        [
            .. ApplicationSupportBridgeDispatcher.AdvertisedCapabilities,
            .. storageMigration is null ? Array.Empty<string>() : new[] {
                StarBridge.HostRuntime.Storage.StorageMigrationBridgeDispatcher.ChooseRequest,
                StarBridge.HostRuntime.Storage.StorageMigrationBridgeDispatcher.ConfirmRequest,
                StarBridge.HostRuntime.Storage.StorageMigrationBridgeDispatcher.ResultRequest,
                StarBridge.HostRuntime.Storage.StorageMigrationBridgeDispatcher.AcknowledgeRequest },
            .. clientRestart is null ? Array.Empty<string>() : new[] { ClientRestartBridgeDispatcher.Capability },
            .. RuntimeFactsBridgeDispatcher.AdvertisedCapabilities,
            .. StarBridge.HostRuntime.Telemetry.TelemetryBridgeDispatcher.Requests,
            .. ClientLicenseBridgeDispatcher.AdvertisedCapabilities,
            "legal.testBuildNotice",
            .. FlutterUpdateBridgeDispatcher.AdvertisedCapabilities,
            .. SilentUpdateNotices.Capabilities,
            .. FlutterUpdateBridgeDispatcher.SourceCapabilities(updateSource),
            .. installedUpdates is null ? Array.Empty<string>() : new[] { FlutterUpdateBridgeDispatcher.PrepareRequestName, FlutterUpdateBridgeDispatcher.HandoffRequestName },
            .. autoUpdates is null ? Array.Empty<string>() : FlutterUpdateBridgeDispatcher.AutoCapabilities,
            .. HelpSupportBridgeDispatcher.Capabilities,
            .. updateReporter is null && legacyCleanup is null && launchHealth is null ? Array.Empty<string>() : new[] { FlutterUpdateBridgeDispatcher.ReadyRequestName },
            .. overlayRuntime is IRuntimeOverlayStatusReader
                ? OverlayRuntimeStatusBridgeDispatcher.AdvertisedCapabilities
                : Array.Empty<string>(),
            .. LocalEventHistoryBridgeDispatcher.AdvertisedCapabilities,
            .. eventJournal?.IsWritable == true ? LocalEventClearDispatcher.AdvertisedCapabilities : Array.Empty<string>(),
            .. isolatedHangar ? Array.Empty<string>() : LocalEventExportDispatcher.AdvertisedCapabilities,
            .. reminderSink is null ? Array.Empty<string>() : ContinuousPlayBridgeDispatcher.AdvertisedCapabilities,
            .. wallpaperHost is null ? Array.Empty<string>() : WallpaperBridge.Capabilities,
            .. firstUseEnabled && !isolatedHangar && reminderSink is not null ? new[] { StarBridge.HostRuntime.Onboarding.LocalDeviceReviewBridgeDispatcher.Capability } : Array.Empty<string>(),
            .. account.GuideStateDispatcher is not null ? new[] { StarBridge.HostRuntime.Onboarding.GuideStateBridgeDispatcher.Capability } : Array.Empty<string>(),
            .. StarBridge.HostRuntime.Onboarding.PointsShopTabBridgeDispatcher.AdvertisedCapabilities(account.GuideStateDispatcher, account.PointsShopTabDispatcher),
            .. account.FirstUseStatisticsDispatcher is not null ? new[] { StarBridge.HostRuntime.Onboarding.LocalStatisticsChoiceBridgeDispatcher.Capability,
                StarBridge.HostRuntime.Onboarding.LocalStatisticsChoiceBridgeDispatcher.HistoryCapability,
                StarBridge.HostRuntime.Onboarding.LocalStatisticsChoiceBridgeDispatcher.ResetCapability,
                StarBridge.HostRuntime.Onboarding.LocalStatisticsChoiceBridgeDispatcher.RecognitionCapability } : Array.Empty<string>(),
            .. !isolatedHangar && account.FirstUseOnlineReviewDispatcher is not null ? StarBridge.HostRuntime.Onboarding.FirstUseOnlineReviewBridgeDispatcher.AdvertisedCapabilities : Array.Empty<string>(),
            .. firstUseModeDispatcher is not null ? new[] { StarBridge.HostRuntime.Onboarding.FirstUseModeBridgeDispatcher.Capability,
                StarBridge.HostRuntime.Onboarding.FirstUseModeBridgeDispatcher.OrganizationsCapability } : Array.Empty<string>(),
            .. firstUseModeDispatcher is not null ? new[] { StarBridge.HostRuntime.Onboarding.FirstUseOnlineInstallationBridgeDispatcher.Capability } : Array.Empty<string>(),
            .. firstUseEnabled && !isolatedHangar && overlayRuntime is StarBridge.HostRuntime.Onboarding.INativeOverlayObservationReader
                ? new[] { StarBridge.HostRuntime.Onboarding.NativeOverlayObservationBridgeDispatcher.Capability } : Array.Empty<string>(),
            .. ExecHangarBridgeDispatcher.Capabilities,
            .. KeyBindingsBridgeDispatcher.Capabilities,
            .. isolatedHangar ? Array.Empty<string>() : GameplayDataExportDispatcher.AdvertisedCapabilities
        ]), gamePresence: localGamePresence, additionalCapabilities: () =>
            [.. accountBinding.Read(owner => owner.AdditionalHostCapabilities, (IReadOnlyList<string>)Array.Empty<string>()),
                OverlayBridgeDispatcher.NightfallSettingsSaveRequest]);
    var hangarSandboxDispatcher = StarBridge.HostRuntime.Hangar.HangarSandboxDispatcher.FromLocation(
        hangarSandbox, () => accountBinding.Generation);
    var overlay = new OverlayBridgeDispatcher(
        HostDataRoot.CurrentRoot,
        () => accountBinding.Generation,
        () => accountBinding.Read(owner => owner.CurrentGameSession, StarBridge.HostRuntime.Presence.GameLogSessionSnapshot.Empty),
        overlayRuntime,
        () => accountBinding.Read(owner => owner.CurrentOverlayPresetTrigger, (OverlayPresetTrigger?)null),
        () => accountBinding.Read(owner => owner.CurrentOverlaySourceScope, (OwnerKey: (string?)null, Generation: -1L)),
        hasLegacyAppearance: skin => StarBridge.Core.Overlay.OverlayVisorAppearanceTable.HasLegacyEntitlement(
            skin, ReadOverlayEntitlements()));
    await overlay.InitializeRuntimeAsync(lifetime.Token);
    if (installedUpdates is not null)
    {
        installedUpdates.Installation.RevokeSilentHandoff = installedUpdates.RevokeSilentHandoff;
        installedUpdates.Installation.SilentHandoffAsync = token => installedUpdates.TrySilentHandoffAsync(
            ct => SilentUpdateEnvironment.AllowsAsync(overlayRuntime as IRuntimeOverlayStatusReader, ct), token);
        if (autoUpdates is not null) installedUpdates.StageAfterDownload(autoUpdates);
    }
    var audio = NotificationAudioBridgeDispatcher.CreateDefault(HostDataRoot.CurrentRoot,
        Path.Combine(AppContext.BaseDirectory, "Assets", "Audio"), () => accountBinding.Generation,
        activityEnvironment.CanNotify,
        activityEnvironment.CanPlaySocialSound, () => menuHotkeys?.IsMenuVisible == true, quiet: globalQuiet);
    using var achievementCelebration = new NativeAchievementCelebrationRuntime(
        () => applicationPreferences.CurrentLocaleOverride,
        () => applicationPreferences.CurrentAppearanceMode == "light",
        () => applicationPreferences.CurrentReduceMotion,
        play: audio.TryPlayAchievement, stop: audio.StopAchievement, quiet: globalQuiet);
    var playReminder = reminderSink is null ? null : new ContinuousPlayReminderRuntime(
        HostDataRoot.CurrentRoot, () =>
        {
            var process = StarBridge.HostRuntime.Presence.GameLogIdentityReader.Probe();
            return new PlayProcessObservation(process.State, process.StartedAt);
        }, reminderSink, quiet: globalQuiet);
    var notifications = new NotificationSettingsBridgeDispatcher(HostDataRoot.CurrentRoot, () => accountBinding.Generation,
        activityEnvironment.CanNotify, overlayRuntime as IInformationOverlayReminderSink,
        desktopNotifications, accountBinding.DeviceNotificationActivation, accountBinding.SocialNotification,
        gameIdentityPolicy: (context, token) => accountBinding.ReadAsync((owner, cancellation) => owner.ReadGameIdentityNotificationPolicyAsync(context, cancellation), token),
        canNotifyGameIdentity: activityEnvironment.CanNotifyGameIdentity,
        quiet: globalQuiet,
        isGameIdentityCurrent: (context, expected) => accountBinding.Read(owner => owner.IsGameIdentityNotificationCurrent(context, expected), false),
        desktopSuppressionReason: activityEnvironment.DesktopSuppressionReason,
        rallyBanner: overlayRuntime as IRallyBannerSink, playRally: audio.TryPlayRally,
        hotkeys: overlayRuntime as ISafeHotkeyRuntime, hostEvent: accountBinding.HostEvent,
        directUnread: overlayRuntime as IInformationOverlayDirectUnreadSink,
        tradeSuppressionReason: activityEnvironment.TradeSuppressionReason, playTrade: audio.TryPlayTrade,
        continuousPlaySuppressionReason: activityEnvironment.ContinuousPlaySuppressionReason,
        isRallyViewerOnline: (context, generation, source) =>
            accountBinding.Read(owner => owner.IsRallyViewerOnline(context, generation, source), false));
    // 0.7.3: Windows cards and direct-message cards switch on once per device; cards show through
    // quiet time by default (notification-cards.v1.json). A failure leaves the old settings as they were.
    try { notifications.MigrateWindowsCardsOn073(new NotificationCardPreferencesStore(HostDataRoot.CurrentRoot)); }
    catch (Exception exception) when (exception is IOException or UnauthorizedAccessException) { }
    // The continuous-play reminder is a card; the overlay event stays as the fallback.
    if (overlayRuntime is StarBridge.Desktop.NativeInformationOverlayRuntime overlayCards)
        overlayCards.ContinuousPlayCard = notifications.TryPresentReminderCardAsync;
    if (firstUseEnabled && !isolatedHangar && playReminder is not null)
        account.ConfigureFirstUseDeviceSetup(applicationPreferences, overlay, notifications, playReminder);
    var contractNotices = isolatedHangar ? null : new ContractCollaborationNotices(HostDataRoot.CurrentRoot);
    var accountComposition = isolatedHangar ? null : new AccountBridgeRuntime.NativeBusinessComposition(
        HostDataRoot.CurrentRoot, () => new WindowsCommunityLogoPicker(parent.Id), exportPicker,
        owner => new PlayerActivityRuntime(HostDataRoot.CurrentRoot, () => owner.Generation, desktopNotifications,
            () => activityEnvironment.ReadPlayerActivity(overlayRuntime as IRuntimeOverlayStatusReader), quiet: globalQuiet),
        overlayRuntime as IInformationOverlayLiveUpdateSink,
        overlayRuntime as StarBridge.HostRuntime.Privacy.ISharedActivitySink,
        achievementCelebration, notifications, audio, contractNotices, overlayRuntime as ILocalGameOverlayEventSink, quiet: globalQuiet,
        leaderboardPlaces: overlayRuntime as ILeaderboardPlaceSink)
        { TelemetryAchievementsEnabled = () => telemetrySettings?.AchievementsEnabled == true };
    if (accountComposition is not null) account.TryConfigureAccountBusiness(accountComposition.Configure);
    var firstUse = firstUseEnabled && firstUseModeDispatcher is not null && firstUseStartupReader is not null &&
        accountComposition is not null && account.FirstUseCompletion is not null
        ? account.CreateFirstUseDispatcher(accountBinding, firstUseStartupReader, new WindowsFirstUseLogPicker(parent.Id),
            accountComposition, () => applicationPreferences.CurrentLocaleOverride ?? "zh-CN") : null;
    using var execConfigClient = new ExecHangarConfigClient(
        StarBridge.HostRuntime.Auth.ScmOAuthOptions.CreateDefault().AuthorizationServerBaseUri,
        domesticBase: accountBinding.PublicDomesticApiBase);
    var execHangar = new ExecHangarRuntime(HostDataRoot.CurrentRoot, execConfigClient, async (delivery, token) => {
        var state = await notifications.PresentExecHangarAsync(delivery, activityEnvironment.CanNotifyExecHangar, token);
        var played = audio.TryPlayExecHangar(delivery.IsCurrent, activityEnvironment.CanNotifyExecHangar);
        return state == "submitted" ? state : played ? "soundOnly" : state;
    }, game: StarBridge.HostRuntime.Presence.GameLogIdentityReader.Probe, network: account.PublicNetwork);
    using var execHangarGameOverlay = new ExecHangarGameOverlay(
        token => execHangar.ReadAsync(false, token),
        new NativeExecHangarGameOverlay(() => menuHotkeys?.IsMenuVisible == true, () => applicationPreferences.CurrentLocaleOverride),
        () => accountBinding.Generation);
    var appStatsCapability = new AppStatsHeartbeatRuntime.RelayCapability();
    void PublishQuietSummary(GlobalQuietSummarySnapshot summary) => _ = notifications.PresentGlobalQuietSummaryAsync(summary);
    using var dispatcher = new CompositeBridgeDispatcher(
        lifecycle,
        accountBinding,
        applicationPreferences,
        hangarSandboxDispatcher,
        overlay,
        audio,
        notifications,
        catalog: publicEndpoints is null ? null : new StarBridge.HostRuntime.Catalog.CatalogBridgeDispatcher(
            publicEndpoints.ApiBaseUri, account.PublicNetwork, () => accountBinding.Generation,
            offline: () => account.FirstUseMode?.Current.State == "offline", domesticBase: accountBinding.PublicDomesticApiBase),
        shipSpecifications: publicEndpoints is null ? null : new StarBridge.HostRuntime.Ships.ShipSpecificationsBridgeDispatcher(
            publicEndpoints.ApiBaseUri, account.PublicNetwork, () => accountBinding.Generation),
        marketplacePublic: publicEndpoints is null ? null : new StarBridge.HostRuntime.Marketplace.MarketplacePublicBridgeDispatcher(
            publicEndpoints.ApiBaseUri, account.PublicNetwork, () => accountBinding.Generation, accountBinding,
            () => accountBinding.Read(owner => owner.HasSignedInAccount, false)),
        publicImages: new StarBridge.HostRuntime.Images.PublicImageBridgeDispatcher(
            account.PublicNetwork, () => accountBinding.Generation, account.CanReadPublicImagesOffline),
        officialStatus: new OfficialStatusBridgeDispatcher(publicEndpoints?.ApiBaseUri, account.PublicNetwork, () => accountBinding.Generation,
            connected: () => account.FirstUseMode?.Current.State != "offline" &&
                System.Net.NetworkInformation.NetworkInterface.GetIsNetworkAvailable()),
        homeNews: new HomeNewsBridgeDispatcher(publicEndpoints?.ApiBaseUri, account.PublicNetwork, () => accountBinding.Generation,
            connected: () => account.FirstUseMode?.Current.State != "offline" &&
                System.Net.NetworkInformation.NetworkInterface.GetIsNetworkAvailable()),
        notificationDnd: new NotificationDndBridgeDispatcher(globalQuiet, () => accountBinding.Generation),
        menuHotkeys: menuHotkeys,
        menuBrowserResume: menuBrowserResume,
        menuScreenshotDirectory: menuScreenshotDirectory,
        notificationPolicies: accountBinding.CreateNotificationPolicyDispatcher(notifications),
        playerActivity: playerActivity,
        localEventClear: eventJournal?.IsWritable == true ? new LocalEventClearDispatcher(eventJournal,
            () => accountBinding.Generation, contractHistory, LocalHistoryOwner) : null,
        localEventExport: isolatedHangar ? null : new LocalEventExportDispatcher(
            localHistoryReader, () => accountBinding.Generation,
            exportPicker, HostDataRoot.CurrentRoot),
        localHistory: new LocalEventHistoryBridgeDispatcher(
            localHistoryReader, () => accountBinding.Generation),
        overlayRuntimeStatus: overlayRuntime is IRuntimeOverlayStatusReader statusReader
            ? new OverlayRuntimeStatusBridgeDispatcher(statusReader, () => accountBinding.Generation)
            : null,
        clientLicense: new ClientLicenseBridgeDispatcher(
            new ClientLicenseReader(AppContext.BaseDirectory), () => accountBinding.Generation,
            new TestBuildNoticeStore(HostDataRoot.CurrentRoot)),
        helpSupport: new HelpSupportBridgeDispatcher(relayUri, () => accountBinding.Generation,
            network: account.PublicNetwork, appStatsCapability: appStatsCapability,
            readFeedback: () => accountBinding.Read(owner =>
                (owner.SupportResourceBaseUri ?? publicEndpoints?.ResourceBaseUri, owner.SupportFeedbackBearer),
                (publicEndpoints?.ResourceBaseUri, (string?)null))),
        // Installed updates require explicit compiled release opt-in AND exact
        // per-user installer ownership; development/portable previews remain read-only.
        updates: new FlutterUpdateBridgeDispatcher(updateSource,
            () => new ApplicationRuntimeFactsReader(HostDataRoot.CurrentRoot, flutterExecutablePath).Read().ApplicationVersion,
            () => accountBinding.Generation, updateReporter, installedUpdates?.Installation,
            autoUpdate: autoUpdates, autoEvent: accountBinding.DeviceAutoUpdateChanged, progressEvent: accountBinding.DeviceUpdateProgress,
            firstFrameReady: () => { legacyCleanup?.FirstFrameReady(); launchHealth?.FirstFrameReady(); }, network: account.PublicNetwork,
            terms: new TestBuildNoticeStore(HostDataRoot.CurrentRoot)) {
                SilentNotices = new(HostDataRoot.CurrentRoot,
                    () => new ApplicationRuntimeFactsReader(HostDataRoot.CurrentRoot, flutterExecutablePath).Read().ApplicationVersion)
            },
        telemetry: telemetrySettings = new StarBridge.HostRuntime.Telemetry.TelemetryBridgeDispatcher(
            telemetry, applicationPreferences, () => accountBinding.Generation, accountBinding.DeviceTelemetryChanged,
            facts => (overlayRuntime as StarBridge.Desktop.NativeInformationOverlayRuntime)?.ReportTelemetry(facts)),
        runtimeFacts: new RuntimeFactsBridgeDispatcher(
            new ApplicationRuntimeFactsReader(HostDataRoot.CurrentRoot, flutterExecutablePath, () => relayUri?.AbsoluteUri),
            () => accountBinding.Generation),
        support: new ApplicationSupportBridgeDispatcher(HostDataRoot.CurrentRoot, flutterExecutablePath,
            () => accountBinding.Read(owner => owner.SelectedGameLogPathForDiagnostics, (string?)null), () => accountBinding.Generation, relayUri, network: account.PublicNetwork,
            clearImageReadCaches: () => { accountBinding.Read(owner => { owner.ClearDownloadableImageReadCaches(); return true; }, false); }),
        playReminder: playReminder is null ? null : new ContinuousPlayBridgeDispatcher(playReminder, () => accountBinding.Generation),
        storageMigration: storageMigration,
        clientRestart: clientRestart,
        appearanceLivePreview: appearanceLivePreview,
        execHangar: new ExecHangarBridgeDispatcher(execHangar, () => accountBinding.Generation, execHangarGameOverlay),
        wallpapers: wallpaperHost?.Bridge,
        keyBindings: new KeyBindingsBridgeDispatcher(HostDataRoot.CurrentRoot, () => accountBinding.Read(owner => owner.SelectedGameLogPathForDiagnostics, (string?)null), () => accountBinding.Generation),
        firstUseDeviceReview: account.FirstUseDeviceReviewDispatcher,
        firstUseStatistics: account.FirstUseStatisticsDispatcher,
        guideState: account.GuideStateDispatcher,
        pointsShopTab: account.GuideStateDispatcher is null ? null : account.PointsShopTabDispatcher,
        firstUseOnlineReview: isolatedHangar ? null : account.FirstUseOnlineReviewDispatcher,
        firstUseMode: firstUseModeDispatcher,
        firstUse: firstUse,
        firstUseStartup: firstUseStartupReader is null ? null : new StarBridge.HostRuntime.Onboarding.FirstUseStartupBridgeDispatcher(firstUseStartupReader, () => accountBinding.Generation),
        firstUseOnlineInstallation: !firstUseEnabled || accountComposition is null ? null : accountBinding.CreateOnlineInstallationDispatcher(accountComposition),
        firstUseOverlayObservation: firstUseEnabled && !isolatedHangar && overlayRuntime is StarBridge.HostRuntime.Onboarding.INativeOverlayObservationReader overlayObservation
            ? new StarBridge.HostRuntime.Onboarding.NativeOverlayObservationBridgeDispatcher(overlayObservation, () => accountBinding.Generation) : null);
    telemetrySettings.AchievementsSwitched += lastDrinkFeed.SwitchChanged;
    void ResumeLastDrinkUpload() => accountBinding.Read(owner => { owner.TelemetryAchievementsSwitched(); return true; }, false);
    telemetrySettings.AchievementsSwitched += ResumeLastDrinkUpload;
    // The saved switch is known only now: release a drink that has been waiting on this PC.
    ResumeLastDrinkUpload();
    if (contractNotices is not null)
        dispatcher.ConfigureContractRecords(new ContractRecordsReader(contractNotices,
            () => accountBinding.Read(owner => owner.NativeNotificationOwner, (null, -1L))));
    if (!isolatedHangar && overlayRuntime is ILocalInformationOverlayUsage localOverlayUsage)
        localOverlayUsage.LocalUsageSample = open => accountBinding.Read(owner =>
        {
            owner.SampleLocalOverlayUsage(open);
            return true;
        }, false);
    // Reverse using order stops ticks and invalidates callbacks before overlay disposal.
    using var appStatsHeartbeat = isolatedHangar ? null : new AppStatsHeartbeatRuntime(
        relayUri, overlayRuntime as IInformationOverlayUsageMeter, account.PublicNetwork,
        new ApplicationRuntimeFactsReader(HostDataRoot.CurrentRoot, flutterExecutablePath).Read().ApplicationVersion,
        TimeProvider.System, HostDataRoot.CurrentRoot,
        visibility: () => accountBinding.Read(owner => owner.AppStatsPresenceVisibilityMode,
            StarBridge.Core.Presence.PlayerPresenceVisibilityMode.Offline), capability: appStatsCapability,
        usageScope: () => accountBinding.Read(owner => owner.AppStatsHeartbeatScope, (long?)null))
    {
        AccountCancellation = generation => accountBinding.Read(
            owner => owner.AppStatsHeartbeatCancellation(generation), new CancellationToken(true))
    };
    using var localOverlayEvents = eventJournal?.IsWritable == true && overlayRuntime is ILocalGameOverlayEventSink localEventSink
        ? new LocalGameOverlayEventSource(eventJournal, localEventSink, () => accountBinding.Generation) : null;
    using var ownedPlayReminder = playReminder;
    using var playReminderDriver = playReminder is null ? null : new ContinuousPlayReminderDriver(playReminder);
    using var ownedExecHangar = execHangar;
    using var execHangarDriver = new ExecHangarDriver(execHangar);
    using var execHangarGameOverlayDriver = new ExecHangarGameOverlayDriver(execHangarGameOverlay);
    using var gameStartupHint = new GameStartupHintRuntime(WindowsInformationOverlayRuntimeFactory.ReadGameStartupSession,
        () => menuHotkeys?.ReadGameStartupHint(), desktopNotifications,
        () => (applicationPreferences.CurrentLocaleOverride ?? "zh-CN", applicationPreferences.CurrentAppearanceMode, applicationPreferences.CurrentReduceMotion),
        quiet: globalQuiet, log: WindowsInformationOverlayRuntimeFactory.WriteStartupHintDiagnostic,
        isGameForeground: WindowsInformationOverlayRuntimeFactory.IsGameForeground);
    using var gameStartupHintDriver = new GameStartupHintDriver(gameStartupHint);
    // "读取自己的血量" (default off): captures the bottom-left HUD only while the switch is on,
    // the game runs and its window is in front (or, with "游戏在后台时也读取" on, shown and not
    // minimized); stops and releases everything otherwise.
    using var ownHealth = isolatedHangar ? null : new StarBridge.OverlayRuntime.Windows.HealthReading.SelfHealthReadingRuntime(
        () => applicationPreferences.CurrentReadOwnHealth, overlayRuntime,
        () => applicationPreferences.CurrentReadOwnHealthInBackground,
        eventJournal?.IsWritable == true ? eventJournal : null, HostDataRoot.CurrentRoot,
        menuOpen: () => menuHotkeys?.IsMenuVisible == true, clientProcessId: parent.Id,
        // 11-17: the game log says the player is in a server now (published only while the log is read and identified;
        // the log page's "stop" clears it; back at the main menu it says notConnected): otherwise the log-based full
        // for a new life ends
        gameLogLive: () => accountBinding.Read(owner => owner.CurrentGameSession, StarBridge.HostRuntime.Presence.GameLogSessionSnapshot.Empty)
            .Server.State == "connected");
    await using var server = new NativeHostPipeServer(options.PipeName, dispatcher);
    void RefreshQuietHotkeys(GlobalQuietSnapshot snapshot)
    {
        if (snapshot.Current.Active && !snapshot.State.RallyException)
            _ = Task.Run(notifications.RefreshGlobalQuietRally);
    }
    globalQuiet.Changed += RefreshQuietHotkeys;
    globalQuiet.SummaryReady += PublishQuietSummary;
    try
    {
        var parentExit = parent.WaitForExitAsync();
        var hostRun = server.RunAsync(lifetime.Token);
        autoUpdates?.Start();
        var completed = await Task.WhenAny(parentExit, hostRun);
        lifetime.Cancel();
        await hostRun;
        return completed == parentExit ? 0 : 4;
    }
    finally
    {
        globalQuiet.Changed -= RefreshQuietHotkeys;
        globalQuiet.SummaryReady -= PublishQuietSummary;
        // Parent cancellation/pipe errors must still attempt the bounded clear.
        Exception? shutdownFailure = null;
        try { if (autoUpdates is not null) await autoUpdates.DisposeAsync(); }
        catch (Exception error) { shutdownFailure = error; }
        try { await accountBinding.StopPrivacyPublicationAsync(); }
        catch (Exception error)
        { shutdownFailure = shutdownFailure is null ? error : new AggregateException(shutdownFailure, error); }
        // Composite owns borrowed device resources. Await the actual account
        // consumers/configuration here, before Composite's synchronous Dispose.
        try { await accountBinding.DisposeAsync(); }
        catch (Exception error)
        { shutdownFailure = shutdownFailure is null ? error : new AggregateException(shutdownFailure, error); }
        if (shutdownFailure is not null) throw shutdownFailure;
    }
}
