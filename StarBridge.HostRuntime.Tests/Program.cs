using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.LegacyRelay;
using StarBridge.NativeBridge;
using StarBridge.Core.Profiles;
using System.Net;
using System.Net.Http.Json;
if (args is ["--hold-authority-lock", var authorityLockRoot])
    return await FirstUseUnreadableModeTests.HoldAuthorityLockChild(authorityLockRoot);

// A failing group must report FAIL and exit non-zero, never crash: an unhandled
// crash leaves a topmost "Application Error" dialog on the user's desktop.
// Process-local only; no system or error-reporting settings.
AppDomain.CurrentDomain.UnhandledException += (_, e) =>
{
    Console.Out.Flush();
    Console.Error.WriteLine("FAIL unhandled test exception: " + e.ExceptionObject);
    Console.Error.Flush();
    Environment.Exit(1);
};
args = args.Where(a => a is not ("-nodeReuse:false" or "-p:UseSharedCompilation=false" or "--")).ToArray();
if (!HostDataRoot.IsIsolatedTestProcess || !Path.GetFullPath(HostDataRoot.CurrentRoot).StartsWith(
    Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath())) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
{ Console.Error.WriteLine("Host test data root is outside TEMP; refusing to run."); return 97; }
if (args is ["--sanction-only"]) return await SanctionTests.Run();
if (args is ["--ingame-evidence-only"])
{
    var failedEvidence = false;
    foreach (var (caseName, runCase) in InGameEvidenceTests.Cases)
    {
        try { await runCase(); Console.WriteLine($"PASS {caseName}"); }
        catch (Exception error)
        {
            failedEvidence = true;
            Console.Error.WriteLine($"FAIL {caseName}: {error.Message}");
        }
    }
    return failedEvidence ? 1 : 0;
}
if (args is ["--verify-flutter-manifest-v3", var manifestV3, var publicKeyV3, var payloadV3])
{
    try
    {
        FlutterInstallerManifestV3Tests.VerifyScriptOutput(manifestV3, publicKeyV3, payloadV3);
        return 0;
    }
    catch
    {
        Console.Error.WriteLine("FAIL Flutter manifest v3 verification.");
        return 1;
    }
}
if (args is ["--flutter-manifest-v3-only"]) { await FlutterInstallerManifestV3Tests.Verify(); return 0; }
if (args is ["--login-diagnostics-only"]) return await LoginDiagnosticsTests.Run();
if (args is ["--service-notice-only"]) { await FlutterServiceNoticeTests.Verify(); return 0; }
if (args.Contains("--activities-only", StringComparer.Ordinal))
{
    if (args is not ["--activities-only"]) { Console.Error.WriteLine("Unexpected argument with --activities-only."); return 1; }
    return await OrganizationActivitiesBridgeTests.RunAsync();
}
if (args is ["--export-activities-rollback", var rollbackSamplePath])
{
    await OrganizationActivitiesBridgeTests.ExportActivitiesRollbackRequestsAsync(rollbackSamplePath);
    return 0;
}
if (args is ["--wallpaper-downloads-only"])
{
    await WallpaperDownloadTests.Run(report: true);
    await WallpaperDownloadTests.ProfileUnlocksFirstListBackfillsSilently();
    await WallpaperDownloadTests.ProfileUnlocksQueueAndEvent();
    return 0;
}
if (args is ["--profile-account-facts-only"]) { await ProfileAccountFactsTests.Run(); return 0; }
if (args is ["--overlay-rows-only"]) { await OverlayRowsCompatibilityTests.Run(); return 0; }
if (args is ["--oauth-callback-only"])
{
    var callbackTests = new (string Name, Func<Task> Run)[]
    {
        ("LoginWaitsForResolvedRoute", ScmRouteStateTests.LoginWaitsForResolvedRoute),
        ("GetCurrentWithoutAcceptsRestoringIsByteIdentical", ScmRouteStateTests.GetCurrentWithoutAcceptsRestoringIsByteIdentical),
        ("PendingRestoreReturnsDisplayOnly", ScmRouteStateTests.PendingRestoreReturnsDisplayOnly),
        ("RestoringGrantsNoPermissions", ScmRouteStateTests.RestoringGrantsNoPermissions),
        ("LateRestoreDoesNotOverrideSignOut", ScmRouteStateTests.LateRestoreDoesNotOverrideSignOut),
        ("closed connection", LoopbackCallbackListenerTests.ClosedEmptyConnection),
        ("silent connection", LoopbackCallbackListenerTests.SilentOpenConnection),
        ("favicon", LoopbackCallbackListenerTests.FaviconBeforeCallback),
        ("non-GET", LoopbackCallbackListenerTests.NonGetBeforeCallback),
        ("malformed", LoopbackCallbackListenerTests.MalformedBeforeCallback),
        ("state mismatch", LoopbackCallbackListenerTests.StateMismatch),
        ("cancel accepting", LoopbackCallbackListenerTests.CancelWhileAccepting),
        ("cancel reading", LoopbackCallbackListenerTests.CancelWhileReading),
        ("Loopback missing code keeps waiting", LoopbackCallbackListenerTests.MissingCodeBeforeCallback),
        ("Loopback wrong-state code is rejected", LoopbackCallbackListenerTests.WrongStateCodeBeforeCallback),
        ("Loopback HEAD keeps waiting", LoopbackCallbackListenerTests.HeadBeforeCallback),
        ("Loopback missing state keeps waiting", LoopbackCallbackListenerTests.MissingStateBeforeCallback),
        ("Loopback response failures preserve cancellation", LoopbackCallbackListenerTests.ResponseWriteFailures),
        ("Loopback disconnected wrong state keeps waiting", LoopbackCallbackListenerTests.DisconnectedWrongState),
        ("Loopback disconnected success keeps code", LoopbackCallbackListenerTests.DisconnectedSuccess),
        ("Identity link HTTP 400 maps to expired", OAuthCallbackFailureTests.ExpiredIdentityLink),
        ("Identity link denied maps to cancelled", OAuthCallbackFailureTests.DeniedIdentityLink),
        ("Compatibility provision HTTP 400 maps to expired", OAuthCallbackFailureTests.ExpiredProvision),
        ("Compatibility provision denied maps to cancelled", OAuthCallbackFailureTests.DeniedProvision),
        ("Automatic route transport schedules restart", OAuthCallbackFailureTests.AutomaticTransport),
        ("Token 502 schedules restart", OAuthCallbackFailureTests.TokenBadGateway),
        ("Overseas transport keeps route hint", OAuthCallbackFailureTests.OverseasTransport),
        ("Automatic route me timeout keeps timeout", OAuthCallbackFailureTests.AutomaticTimeout),
        ("Proxy statuses schedule restart", OAuthCallbackFailureTests.ProxyStatuses),
        ("OAuth me transport retries once and signs in", OAuthCallbackFailureTests.MeTransportRecovers),
        ("OAuth me second 502 schedules restart", OAuthCallbackFailureTests.MeBadGatewayTwice),
        ("OAuth me 502 sends one request on restore and two on login", AccountSessionRestoreTests.Me502RetriesOnlyDuringLogin),
        ("OAuth me TimeoutException does not retry", OAuthCallbackFailureTests.MeTimeoutNoRetry),
        ("OAuth exchange retries refused connection", OAuthCallbackFailureTests.ExchangeRefusedRecovers),
        ("OAuth exchange retries TLS handshake failure", OAuthCallbackFailureTests.ExchangeHandshakeRecovers),
        ("OAuth exchange never retries after response headers", OAuthCallbackFailureTests.ExchangeResponseInterrupted),
        ("OAuth exchange never replays reset or written requests", OAuthCallbackFailureTests.ExchangeUncertainNoRetry),
        ("OAuth retries device registration during login but not the subsequent status check", OAuthCallbackFailureTests.OnlyLoginDeviceRegistrationRetries),
        ("Server forbidden and protocol failures unchanged", OAuthCallbackFailureTests.ServerFailuresUnchanged),
        ("OAuth other token HTTP 400 failures stay unchanged", OAuthCallbackFailureTests.OtherTokenBadRequests),
        ("OAuth incomplete then callback HEAD maps to timeout", OAuthCallbackFailureTests.IncompleteThenHead),
        ("OAuth incomplete then other path stays incomplete", OAuthCallbackFailureTests.IncompleteThenOtherPath),
        ("OAuth invalid_grant HTTP 400 maps to expired login", OAuthCallbackFailureTests.ExpiredLogin),
        ("OAuth expired exception preserves HTTP status", OAuthCallbackFailureTests.ExpiredStatusCode),
        ("OAuth incomplete callback timeout", OAuthCallbackFailureTests.IncompleteTimeout),
        ("OAuth incomplete result maps to incomplete login", OAuthCallbackFailureTests.IncompleteLogin),
        ("OAuth denied result maps to cancelled login", OAuthCallbackFailureTests.DeniedLogin),
        ("OAuth empty callback timeout stays cancelled", OAuthCallbackFailureTests.EmptyTimeout),
        ("OAuth caller cancellation stays cancelled", OAuthCallbackFailureTests.CallerCancellation),
        ("OAuth route domestic reset after retry selects overseas", OAuthLoginRouteTests.Reset),
        ("OAuth route 403 challenge selects overseas", OAuthLoginRouteTests.Challenge),
        ("OAuth route 200 HTML selects overseas", OAuthLoginRouteTests.Html),
        ("OAuth route domestic DNS miss skips retry", OAuthLoginRouteTests.Dns),
        ("OAuth route domestic DNS no data skips retry", OAuthLoginRouteTests.NoData),
        ("OAuth route token HTML selects overseas", OAuthLoginRouteTests.TokenHtml),
        ("OAuth route device 403 HTML selects overseas", OAuthLoginRouteTests.DeviceHtml),
        ("OAuth route overseas failure selects domestic", OAuthLoginRouteTests.Reverse),
        ("OAuth route second failure reports interrupted", OAuthLoginRouteTests.BothUnavailable),
        ("OAuth route manual domestic stays fixed", OAuthLoginRouteTests.ManualDomestic),
        ("OAuth route timeouts keep current endpoints", OAuthLoginRouteTests.Timeout),
        ("OAuth route success cancels pending switch", OAuthLoginRouteTests.SuccessClears),
        ("OAuth route failed persistence does not promise restart", OAuthLoginRouteTests.WriteFailure),
        ("Local mode permits SCM route settings", ScmRouteStateTests.LocalModeRoutes),
        ("Local cold startup permits SCM route settings and blocks account.getCurrent", ScmRouteStateTests.LocalColdStartRoutes),
        ("First-use candidate permits SCM route settings", ScmRouteStateTests.FirstUseCandidateRoutes),
        ("Local mode still blocks account.getCurrent", ScmRouteStateTests.LocalModeBlocksAccountRead),
    };
    var failed = 0;
    foreach (var (name, run) in callbackTests)
    {
        try { await run(); Console.WriteLine("PASS " + name); }
        catch (Exception error) { failed++; Console.WriteLine("FAIL " + name + ": " + error.GetType().Name + " " + error.Message); }
    }
    Console.WriteLine($"SUMMARY oauth-callback passed={callbackTests.Length - failed} failed={failed}");
    return failed == 0 ? 0 : 1;
}
if (args is ["--catalog-only"]) { await ScmCatalogReaderTests.Run(); return 0; }
if (args is ["--public-read-route-only"]) { await ScmPublicReadRouteTests.Run(); return 0; }
if (args is ["--unasked-consent-only"]) { await UnaskedSharingConsentTests.Run(); UnaskedSharingConsentTests.FriendOnlineScopeDefault(); Console.WriteLine("PASS unasked consent + activity scope"); return 0; }
if (args is ["--public-account-r4-only"])
{
    await PublicR4Tests.Images();
    await PublicR4Tests.Retirement();
    await RemoteImageCacheBridgeTests.PrivateAccountIsolation();
    Console.WriteLine("R4 public reads and private isolation: 3 passed.");
    return 0;
}
if (args is ["--visitor-gameplay-time-only"]) { await VisitorGameplayTimeTests.Run(); return 0; }
if (args.Contains("--daily-sign-only", StringComparer.Ordinal))
{
    if (args is not ["--daily-sign-only"]) { Console.Error.WriteLine("Unexpected argument with --daily-sign-only."); return 1; }
    return await DailySignBridgeTests.RunAsync();
}
if (args is ["--gameplay-owner-only"])
{
    // Gameplay owner-continuity groups, run directly so a failure keeps its stack trace.
    var ownerGroups = new (string, Func<Task>)[] {
        ("transient", () => GameplayTransient073Tests.Run()),
        ("owner recovery notifications", GameplayTransient073Tests.OwnerRecoveryNotifications),
        ("owner probe read failure backoff", GameplayTransient073Tests.OwnerProbeReadFailureBackoff),
        ("early owner gap", () => GameplayTimeRuntimeTests.EarlyOwnerGapResumesWithSavedConsent()),
        ("missing recording owner", GameplayTimeRuntimeTests.MissingRecordingOwnerIsPending),
        ("history once-only", () => GameplayHistoryRuntimeTests.OnceOnlyAndMigration()),
        ("reset recovery", () => GameplayHistoryRuntimeTests.ResetRecovery()),
        ("reset confirmation", () => GameplayHistoryRuntimeTests.ResetBridgeConfirmation()) };
    var ownerFailed = 0;
    foreach (var (name, run) in ownerGroups)
    {
        try { await run(); Console.WriteLine($"PASS {name}"); }
        catch (Exception error) { ownerFailed++; Console.WriteLine($"FAIL {name}: {error}"); }
    }
    Console.WriteLine($"SUMMARY gameplay owner groupsPassed={ownerGroups.Length - ownerFailed} groupsFailed={ownerFailed}");
    return ownerFailed == 0 ? 0 : 1;
}
if (args is ["--blueprint-records-only"]) {
    await BlueprintRecordsTests.Run();
    await BlueprintRecordsTests.BridgeLargeFramePaging();
    Console.WriteLine("PASS blueprint records");
    return 0;
}
if (args is ["--mission-records-only"]) {
    await LocalMissionRecordsTests.Run();
    await AccountLifecycleIsEnabled();
    using var signedOut = new AccountBridgeRuntime(new LifecycleAccountHost());
    var unavailable = (await signedOut.DispatchAsync(BridgeEnvelope.Request("missionRecords.importStart",
        "mission-records-signed-out", 0, new { schemaVersion = 1 }))).Response;
    AssertEqual("missionRecords.unavailable", unavailable.Error?.Code, "signed-out mission import");
    AssertEqual("signedOut", unavailable.Payload.GetProperty("reason").GetString(), "signed-out mission reason");
    Console.WriteLine("PASS mission records: account capability list and lifecycle");
    return 0;
}
if (args is ["--cx-mission-accept-only"]) {
    var acceptGroups = new (string Name, Func<Task> Run)[] {
        ("mission records", LocalMissionRecordsTests.Run),
        ("live timestamped physical notifications", ContractAchievementTests.TimestampedPhysicalLines),
        ("history clear invalidates objective text", LocalContractHistoryTests.ClearInvalidatesObjectiveText),
        ("history continuation clear invalidates objective text", LocalContractHistoryTests.ContinuationClearInvalidatesObjectiveText),
        ("history missing contracts read", LocalContractHistoryTests.MissingContractsPreserveUnavailableLegacyRead),
        ("history missing contracts export", LocalContractHistoryTests.MissingContractsPreserveUnavailableLegacyExport),
        ("history retries leases", LocalContractHistoryTests.LeaseRetryAndNonBlockingObserve),
        ("history source failures", LocalContractHistoryTests.SourceAvailabilityReadAndExport),
        ("history background recovery", LocalContractHistoryTests.BackgroundFaultRecovers),
        ("history retirement and disposal", LocalContractHistoryTests.PendingRetirementAndDispose),
        ("history clear during backoff", LocalContractHistoryTests.ClearDuringBackoffPreventsRetryCommit),
        ("history clear barrier", LocalContractHistoryTests.ClearBarrierAndScope),
        ("history bounded queue and dedup", LocalContractHistoryTests.QueueBoundAndUncommittedDedup),
        ("history fault isolation", LocalContractHistoryTests.HistoryFaultsPreserveAuthority),
        ("history real timeline", LocalContractHistoryTests.RealTimeline),
        ("history historical acceptance", LocalContractHistoryTests.HistoricalAcceptanceLiveEvidence),
        ("history corrupt source", LocalContractHistoryTests.CorruptContractsDoNotBlockLegacy),
        ("history stages and outcomes", LocalContractHistoryTests.StageTextAndOutcomes),
        ("history legacy recovery", LocalContractHistoryTests.MissingCorruptRecoveryAndLegacy),
        ("history pagination and filter", LocalContractHistoryTests.MergePaginationRevisionAndFilter),
        ("history clear isolation", LocalContractHistoryTests.ClearIsolationAndWriteFailure),
    };
    var acceptFailed = 0;
    var acceptSkipped = 0;
    foreach (var acceptGroup in acceptGroups) {
        try { await acceptGroup.Run(); Console.WriteLine("PASS MISSION ACCEPT GROUP " + acceptGroup.Name); }
        catch (RestrictedSampleAbsentException e) { acceptSkipped++; e.Report(acceptGroup.Name); }
        catch (Exception e) { acceptFailed++; Console.WriteLine("FAIL MISSION ACCEPT GROUP " + acceptGroup.Name + ": " + e.Message); }
    }
    Console.WriteLine($"SUMMARY MISSION ACCEPT groupsPassed={acceptGroups.Length - acceptFailed - acceptSkipped} groupsFailed={acceptFailed} groupsSkipped={acceptSkipped}");
    return acceptFailed == 0 ? 0 : 1;
}
if (args is ["--application-preferences-only"]) { await ApplicationPreferencesTests.PreviewGuidePersistsIndependently(); await ApplicationPreferencesTests.HolidayAppearancePersistsIndependently(); await ApplicationPreferencesTests.HolidayAppearanceRejectsInvalidPatches(); await ApplicationPreferencesTests.PerformanceModeDefaultsOffAndPersists(); return 0; }
if (args is ["--help-support-only"]) { await HelpSupportTests.RunAll(); return 0; }
if (args is ["--old-feedback-group-only"])
{
    try
    {
        await OldFeedbackGroupTests.Verify();
        Console.WriteLine("PASS old feedback group is absent");
        return 0;
    }
    catch (Exception error)
    {
        Console.Error.WriteLine("FAIL old feedback group: " + error.Message);
        return 1;
    }
}
if (args is ["--marketplace-quality-spec-only"]) { await MarketplaceQualitySpecTests.Run(); return 0; }
if (args is ["--marketplace-listing-only"]) { await MarketplaceListingTests.Run(); return 0; }
if (args is ["--visor-cards-only"]) { await NotificationCardPreferencesTests.Run(); return 0; }
if (args is ["--appearance-options-only"]) { await OverlayAppearanceOptionsTests.Run(); return 0; }
if (args is ["--points-shop-tab-only"]) { await PointsShopTabStoreTests.RunAll(); return 0; }
if (args is ["--points-catalog-only"])
{
    await AccountSessionRestoreTests.PointsBridgeTests.LiveCatalogReachesTheShopUnchanged();
    await AccountSessionRestoreTests.PointsBridgeTests.CatalogKeepsBackgroundSetFields();
    await AccountSessionRestoreTests.PointsBridgeTests.CatalogProjectsOptionalTestPeriodPricing();
    Console.WriteLine("PASS points catalog 3/3"); return 0;
}
if (args is ["--hud-health-only"])
{
    await HudHealthTests.Run();
    await ApplicationPreferencesTests.ReadOwnHealthIsOffByDefaultAndPersists();
    await ApplicationPreferencesTests.ReadOwnHealthRejectsInvalidPatches();
    await ApplicationPreferencesTests.ReadOwnHealthInBackgroundIsOffByDefaultAndPersists();
    return 0;
}
if (args is ["--player-activity-targets-only"]) { await PlayerActivityTargetTests.Run(); return 0; }
if (args is ["--activity-settle-only"]) { await PlayerActivityOfflineSettleTests.Run(); return 0; }
if (args is ["--visor-switch-only"]) { await OverlayVisorSwitchTests.Run(); await OverlayVisorAppearanceStoreTests.Run(); await OverlayVisorRollbackTests.Run(); await OverlaySettingsTests.SavesWorkspaceLoadedFromLegacyExperimentalRenderMode(); await OverlaySettingsTests.WritesFullWorkspaceWithBackupAndRevisionGuard(); await PlayerActivityGroupTests.Run(); return 0; }
if (args is ["--cx-announce-cold-worker", var coldRoot, var phase]) return await AnnouncementPersistenceTests.ColdWorker(coldRoot, phase);
if (args is ["--cx-announce-default-follow-only"]) {
    var groups = new (string Name, Func<Task> Run)[] {
        ("default follow policy and persistence", AnnouncementDefaultFollowTests.Run),
        ("notification repair d218 runs once", NotificationRepairD218Tests.Run),
        ("notification reconciliation writes", AnnouncementDefaultFollowTests.Reconciliation),
        ("announcement alerts", AnnouncementNotificationTests.Run),
        ("announcement summaries", AnnouncementSummaryTests.Run),
        ("announcement persistence", AnnouncementPersistenceTests.Run),
        ("announcement revisions", AnnouncementRevisionTests.Run),
        ("notification v2 and quiet hours", FleetPrivacyNotificationTests.Run),
        ("community notification delivery", CommunityNotificationDeliveryTests.Run),
    };
    var failed = 0;
    foreach (var group in groups) {
        try { await group.Run(); Console.WriteLine("PASS default follow group: " + group.Name); }
        catch (Exception e) { failed++; Console.WriteLine("FAIL default follow group: " + group.Name + ": " + e.Message); }
    }
    Console.WriteLine($"Default follow Host groups: {groups.Length - failed} passed, {failed} failed");
    return failed == 0 ? 0 : 1;
}
if (args is ["--cx-announce-f3-only"]) { await AnnouncementPersistenceTests.Run(); await AnnouncementSummaryTests.Run(); return 0; }
if (args is ["--cx-announce-summary-only"]) {
    try { await AnnouncementSummaryTests.Run(); return 0; }
    catch (Exception e) { Console.Error.WriteLine(e); return 1; }
}
if (args is ["--cx-announce-f2-only"]) { await AnnouncementRevisionTests.Run(); return 0; }
if (args is ["--cx-announce-alerts-only"]) {
    try { await AnnouncementNotificationTests.Run(); return 0; }
    catch (Exception e) { Console.Error.WriteLine(e); return 1; }
}
if (args is ["--cx-announce-affected-only"]) {
    var groups = new (string Name, Func<Task> Run)[] {
        ("announcement alerts", AnnouncementNotificationTests.Run),
        ("announcement summaries", AnnouncementSummaryTests.Run),
        ("community notification reads", CommunityNotificationTests.Run),
        ("community notification delivery", CommunityNotificationDeliveryTests.Run),
        ("community notification audio", CommunityNotificationAudioTests.Run),
        ("official fleet notifications", OfficialFleetNotificationTests.Run),
        ("notification policy bridge", NotificationPolicyBridgeTests.Run),
        ("notification v2 and quiet hours with rally isolation", FleetPrivacyNotificationTests.Run),
        ("notification settings", NotificationSettingsTests.Run),
        ("notification audio", NotificationAudioTests.Run),
        ("desktop notifications", DesktopNotificationTests.Run),
        ("rally overlay", OverlayRallyTests.Run),
        ("official fleet rally", OfficialFleetRallyClientTests.RunAsync),
    };
    var failed = 0;
    foreach (var group in groups) {
        try { await group.Run(); Console.WriteLine("PASS announcement affected group: " + group.Name); }
        catch (Exception e) { failed++; Console.WriteLine("FAIL announcement affected group: " + group.Name + " [" + e.GetType().Name + "] " + e.Message); }
    }
    Console.WriteLine($"Announcement affected Host groups: {groups.Length-failed} passed, {failed} failed");
    return failed == 0 ? 0 : 1;
}
if (args is ["--cx-notify-v2-f2-only"]) { await NotificationRollbackAvailabilityTests.Run(); return 0; }
if (args is ["--cx-notify-v2-f-only"]) { await NotificationRollbackRecoveryTests.Run(); return 0; }
if (args is ["--cx-polish-b-only"]) { await PolishRsiRefreshTests.Run(); return 0; }
if (args is ["--cx-onboard-r4-only"]) { await FirstUseBusinessOwnerTests.RunReturningUsageMode(); await FirstUseStartupTests.Run(); return 0; }
if (args is ["--cx-onboard-r3-only"]) { await FirstUseLogSearchTests.Run(); return 0; }
if (args.Length == 0) await FirstUseLogSearchTests.Run();
if (args is ["--points-ownership-log-only"])
{
    await OverlaySettingsTests.ExposesRuntimeLifecycle();
    Console.WriteLine("PASS overlay workspace appearance ownership contract");
    return await AccountSessionRestoreTests.PointsBridgeTests.RunOwnershipLogTests();
}
if (args is ["--points-credit-only"])
{
    (string Name, Func<Task> Run)[] cases =
    [
        ("ledger", PointsCreditNoticesTests.Ledger),
        ("isolation and recovery", PointsCreditNoticesTests.IsolationAndRecovery),
        ("polling and retention", PointsCreditNoticesTests.PollAndRetention),
        ("inbox shape", PointsCreditNoticesTests.InboxShape),
        ("realtime", PointsCreditNoticesTests.Realtime)
    ];
    var pointsCreditFailures = 0;
    foreach (var test in cases)
    {
        try { await test.Run(); Console.WriteLine("PASS points credit " + test.Name); }
        catch (Exception error) { pointsCreditFailures++; Console.WriteLine("FAIL points credit " + test.Name + ": " + error); }
    }
    Console.WriteLine($"Points credit Host groups: {cases.Length - pointsCreditFailures} passed, {pointsCreditFailures} failed");
    return pointsCreditFailures == 0 ? 0 : 1;
}
if (args is ["--first-use-log-failures-only"]) { FirstUseLogFailureTests.Run(); return 0; }
if (args.Length == 0) FirstUseLogFailureTests.Run();
if (args.Length == 0) await PolishRsiRefreshTests.Run();
if (args.Length == 0) await GameplayRecordingGateTests.Run();
if (args is ["--gameplay-recording-gate-only"]) { await GameplayRecordingGateTests.Run(); return 0; }
if (args is ["--hall-realtime-only"]) { await ScmHallRealtimeTests.Protocol(); await ScmHallRealtimeTests.TicketFailures(); await ScmHallRealtimeTests.RefusalBackoff(); await ScmHallRealtimeTests.Projection(); await ScmHallRealtimeTests.HostInbox(); Console.WriteLine("PASS SCM hall realtime tests"); return 0; }
if (args is ["--chat-mentions-only"]) { await ChatMentionsTests.Verify(); return 0; }
if (args is ["--data-continuity-new-only"]) { await DataContinuityTests.Run(); return 0; }
if (args is ["--data-continuity-only"]) {
    var groups = new (string Name, Func<Task> Run)[] {
        ("new continuity regressions", DataContinuityTests.Run),
        ("account total transport", AccountTotalTransportTests.Run),
        ("runtime consent/reopen", GameplayTimeRuntimeTests.ConsentAndReopen),
        ("runtime ownership", GameplayTimeRuntimeTests.OwnershipAndProtocol),
        ("runtime missing recording owner", GameplayTimeRuntimeTests.MissingRecordingOwnerIsPending),
        ("runtime storage", GameplayTimeRuntimeTests.StorageFailures),
        ("runtime failure log/backoff", GameplayTimeRuntimeTests.FailuresLogAndRecoverOnBackoff),
        ("runtime suspended reopen backoff", GameplayTimeRuntimeTests.SuspendedReopenWaitsForBackoff),
        ("runtime owner gate flips", GameplayTimeRuntimeTests.OwnerGateFlipsDoNotFlood),
        ("runtime recording gate", GameplayRecordingGateTests.Run),
        ("linked account ownership", CompatibilityGameplayTimeTests.Verify),
        ("local statistics", LocalGameplayTimeTests.Run),
        ("first-use completion", FirstUseCompletionRuntimeTests.Run),
        ("history once/migration", GameplayHistoryRuntimeTests.OnceOnlyAndMigration),
        ("reset recovery", GameplayHistoryRuntimeTests.ResetRecovery),
        ("reset bridge", GameplayHistoryRuntimeTests.ResetBridgeConfirmation),
        ("history failure/ownership", GameplayHistoryRuntimeTests.FailureAndOwnership),
        ("old snapshot preferences", GameplayHistoryRuntimeTests.OldSnapshotCompatibility),
    };
    var failed = 0;
    foreach (var group in groups) {
        try { await group.Run(); Console.WriteLine("PASS affected group: " + group.Name); }
        catch (Exception e) { failed++; Console.WriteLine("FAIL affected group: " + group.Name + " [" + e.GetType().Name + "] " + e.Message); }
    }
    Console.WriteLine($"Affected Host groups: {groups.Length-failed} passed, {failed} failed");
    return failed == 0 ? 0 : 1;
}
if (args is ["--cx-owner-gate-073-contract"]) return await ContractAchievementTests.OwnerGate073Contracts() == 0 ? 0 : 1;
if (args.Length == 0 && await ContractAchievementTests.OwnerGate073Contracts() != 0) return 1;
if (args is ["--contract-diag-only"]) { await ContractAchievementTests.Diagnostics(); Console.WriteLine("PASS contract diagnostics (3/3)"); return 0; }
if (args is ["--contract-collaboration-only"]) { await ContractCollaborationNoticeTests.VerifyAsync(); Console.WriteLine("PASS contract collaboration records (D650)"); return 0; }
if (args is ["--contract-outcomes-only"]) { await ContractOutcomeNoticeTests.VerifyAsync(); Console.WriteLine("PASS contract outcome records"); return 0; }
if (args is ["--contract-prerequisites-only"]) { await ContractAchievementTests.GauntletObservation(); return 0; }
static Task RunContractHostTests() => ContractAchievementTests.Run([
    ("Orison full run and mid-join", ContractAchievementTests.OrisonFull),
    ("Orison deaths from first evidence", ContractAchievementTests.OrisonDeaths),
    ("Orison reading gap and restart", ContractAchievementTests.OrisonContinuity),
    ("Orison non-live replay", ContractAchievementTests.OrisonReplay),
    ("Orison restart coverage and replay deduplication", ContractAchievementTests.OrisonRestart),
    ("Orison voluntary leave and return", ContractAchievementTests.OrisonReturn),
    ("Orison reconnect and local death counts", ContractAchievementTests.OrisonReconnect),
    ("Orison game restart and log rotation", ContractAchievementTests.OrisonRotation),
    ("Orison evidence and outcomes", ContractAchievementTests.OrisonEvidence),
    ("Orison three-line start and local end", ContractAchievementTests.OrisonReader),
    ("Orison receipts and veteran counts", ContractAchievementTests.OrisonReceipts),
    ("local run without shard evidence", ContractAchievementTests.LocalRunWithoutShard),
    ("disconnected death and deathless eligibility", ContractAchievementTests.DisconnectedDeath),
    ("local actor and handle required without shard evidence", ContractAchievementTests.LocalEvidenceOnly),
    ("historical acceptance after sharing", ContractAchievementTests.HistoricalSharedAcceptance),
    ("late heartbeat preserves consumed batch", ContractAchievementTests.LateHeartbeatBatch),
    ("late heartbeat covers events through the preceding sample", ContractAchievementTests.LateHeartbeatBatchBoundary),
    ("late heartbeat splits a multiline acceptance", ContractAchievementTests.LateHeartbeatSplitAcceptance),
    ("historical end without live acceptance", ContractAchievementTests.HistoricalEndWithoutAcceptance),
    ("rejected history stays discarded after identity match", ContractAchievementTests.RejectedHistoryBatch),
    ("repeated contract discard journal", ContractAchievementTests.RepeatedDiscardJournal),
    ("contract batch discard journal", ContractAchievementTests.ContractDiscardJournal),
    ("contract history identity and replay gates", ContractAchievementTests.LocalHistoryRuntimeGates)
]);
if (args is ["--hyperion-pending-owner-only"]) {
    await ContractAchievementTests.HyperionPendingOwner();
    Console.WriteLine("PASS Hyperion pending owner");
    return 0;
}
if (args is ["--owner-unavailable-codes-only"]) {
    foreach (var (name, run) in OwnerUnavailableCodeTests.Cases) {
        await run();
        Console.WriteLine($"PASS {name}");
    }
    return 0;
}
if (args is ["--contract-host-only"]) {
    try { await RunContractHostTests(); return 0; }
    catch (Exception e) { Console.WriteLine("FAIL CONTRACT HOST " + e.Message); return 1; }
}
if (args is ["--cx-owner-gate-073"]) return await OwnerGate073Tests.Run() == 0 ? 0 : 1;
if (args is ["--owner-alias-073"]) return await OwnerAlias073Tests.Run() == 0 ? 0 : 1;
if (args.Length == 0 && await OwnerAlias073Tests.Run() != 0) return 1;
if (args is ["--migration-entry-073"]) return await MigrationEntry073Tests.Run() == 0 ? 0 : 1;
if (args.Length == 0 && await MigrationEntry073Tests.Run() != 0) return 1;
if (args.Length == 0 && await OwnerGate073Tests.Run() != 0) return 1;
if (args is ["--cx-owner-gate-073-city"]) return await OwnerGate073CityTests.Run() == 0 ? 0 : 1;
if (args.Length == 0 && await OwnerGate073CityTests.Run() != 0) return 1;
if (args is ["--squad-board-only"]) { await SquadLeaderboardTests.Run(); return 0; }
if (args is ["--leaderboard-only"]) { await LeaderboardTests.Run(); return 0; }
if (args is ["--achievement-rarity-record-only"]) { await AchievementRarityRecordTests.Run(); return 0; }
if (args is ["--last-drink-only"]) { await LastDrinkTests.Run(); Console.WriteLine("PASS last drink: 1 group, 0 failed"); return 0; }
if (args is ["--official-fleet-realtime-text-only"]) { await OfficialFleetRealtimeTextParsingTests.Run(); return 0; }
if (args is ["--cx-gov-3-only"]) { await ActivityWaitLaneTests.RunAsync(); await AccountDispatchConcurrencyTests.VerifyOfficialActivityLane(); return 0; }
if (args is ["--stalled-read-only"])
{
    await AccountPreferenceActionTests.StalledCurrentPipeCancellationReleasesAccountGate();
    Console.WriteLine("PASS stalled account current pipe cancellation and account gate release");
    foreach (var row in new[] { 1, 2, 3 })
    {
        await AccountSessionRestoreTests.StalledRestoreDisplayPipeCancellationReleasesAccountGate(row);
        Console.WriteLine($"PASS stalled restore state-table row {row}");
    }
    await AccountSessionRestoreTests.LoginWaitsForMutationGate(timeoutExpected: false);
    Console.WriteLine("PASS login enters after a short account write");
    await AccountSessionRestoreTests.LoginWaitsForMutationGate(timeoutExpected: true);
    Console.WriteLine("PASS login reports busy at the mutation admission deadline");
    await AccountSessionRestoreTests.LoginSupersedesHeldRestore(failCommit: false);
    Console.WriteLine("PASS stalled restore rows 4, 7: login and both readers finish before held refresh");
    await AccountSessionRestoreTests.LoginSupersedesHeldRestore(failCommit: false, sameOwner: true);
    Console.WriteLine("PASS stalled restore row 7: same-account login replaces the credential version");
    await AccountSessionRestoreTests.HeldRestoreExpiresAtIo(holdIdentity: false);
    Console.WriteLine("PASS stalled restore rows 6, 7: deadline at refresh I/O");
    await AccountSessionRestoreTests.HeldRestoreExpiresAtIo(holdIdentity: true);
    Console.WriteLine("PASS stalled restore rows 6, 7: deadline at identity I/O");
    await AccountSessionRestoreTests.AbandonedRotationSavesLateSuccess(retryFirst: false);
    Console.WriteLine("PASS an abandoned refresh saves a late success without installing a session");
    await AccountSessionRestoreTests.RotationDeadlineDefersReleaseDuringCommit();
    Console.WriteLine("PASS the rotation deadline keeps the reservation during a vault commit");
    await AccountSessionRestoreTests.AbandonedRotationSavesLateSuccess(retryFirst: true);
    Console.WriteLine("PASS a late success leaves the vault bytes from a newer rotation intact");
    await AccountSessionRestoreTests.FirstUseResumeWaitsForAnotherClientsRotation();
    Console.WriteLine("PASS first-use resume waits for the pending rotation in the same vault");
    await AccountSessionRestoreTests.CancelledFirstUseResumeSettlesRotation(replacementLogin: false);
    Console.WriteLine("PASS cancelled first-use resume saves a late rotation for the next restore");
    await AccountSessionRestoreTests.CancelledFirstUseResumeSettlesRotation(replacementLogin: true);
    Console.WriteLine("PASS cancelled first-use resume preserves a newer same-owner login");
    await AccountSessionRestoreTests.AbandonedRotationSavesLateSuccess(retryFirst: false, rejectTakeover: true);
    Console.WriteLine("PASS takeover invalid_grant preserves the credential until the expired rotation saves");
    await AccountSessionRestoreTests.ExpiredRotationStopsDeferringRejectionAtCleanupDeadline();
    Console.WriteLine("PASS takeover invalid_grant retires the credential after the expired rotation record is cleaned up");
    await AccountSessionRestoreTests.LoginSupersedesHeldRestore(failCommit: true);
    Console.WriteLine("PASS stalled restore rows 7, 11: vault failure preserves the late rotation");
    await AccountSessionRestoreTests.LoginSupersedesHeldRestore(failCommit: true, holdIdentity: true);
    Console.WriteLine("PASS stalled restore rows 7, 11: vault failure preserves the already saved rotation");
    await AccountSessionRestoreTests.LoginSupersedesHeldRestore(failCommit: true, retryWhileHeld: true);
    Console.WriteLine("PASS stalled restore row 11: an early retry waits for the pending rotation");
    await AccountSessionRestoreTests.LoginStopsRestoreBeforeTokenSend();
    Console.WriteLine("PASS stalled restore rows 4, 11: login stops restore before it sends a refresh");
    return 0;
}
if (args is ["--cx-gov-3-read-cancel-only"]) {
    await AccountPreferenceActionTests.StagedPipeCancellationReachesHttp();
    Console.WriteLine("PASS GOV3 read: active profile HTTP cancellation");
    await AccountPreferenceActionTests.StagedPipeCancelsBeforeQueueAdmission();
    Console.WriteLine("PASS GOV3 read: queued profile cancellation");
    await AccountPreferenceActionTests.StagedPipeCancellationCannotCrossConnectionOrWrite();
    Console.WriteLine("PASS GOV3 read: connection and write boundaries");
    return 0;
}
if (args.Length == 0) await ActivityWaitLaneTests.RunAsync();
if (args is ["--cx-gov-2-only"]) { await OfficialFleetGov2ClientTests.RunAsync(); await OfficialFleetCommunicationBridgeTests.Run(); await AccountDispatchConcurrencyTests.VerifyOfficialActivityLane(); return 0; }
if (args.Length == 0) await OfficialFleetGov2ClientTests.RunAsync();
if (args is ["--official-fleet-role-edit-only"]) { await OfficialFleetRoleEditProjectionTests.ReasonsAndCompatibility(); return 0; }
if (args is ["--official-fleet-governance-management-only"]) { await OfficialFleetGovernanceManagementClientTests.RunAsync(); return 0; }
if (args.Length == 0) await OfficialFleetGovernanceManagementClientTests.RunAsync();
if (args.Length == 0)
{
    OfficialFleetIdentityObservationTests.NegotiatedBlockedEntries();
    OfficialFleetIdentityObservationTests.NegotiatedUnavailableRows();
    await OverlayFleetReaderTests.RunExpiredEarlierPage();
    await OverlayFleetReaderTests.RunCrossPagePresenceRevoked();
    await OverlayFleetReaderTests.RunRosterDeadlineTolerance();
    await OverlayFleetReaderTests.RunExpiredViewerPageClearsSameServerProof();
    await OverlayFleetReaderTests.RunRosterExpiresDuringChatMerge();
    await OverlayFleetReaderTests.RunModeratedWithoutSharing();
    await OverlayFleetReaderTests.RunBlockedRuntimeIdentity();
    await OverlayFleetReaderTests.RunRallyPrivacy();
    await OverlayFleetReaderTests.RunRallyConsentRevoked();
    await OverlayFleetReaderTests.RunRallyVisibilityBeforeSend();
    await OverlayFleetReaderTests.RunRallyVisibilityDuringRead();
    await OverlayFleetReaderTests.RunRallyOnlineResumes();
    await OfficialFleetPreviewAuthorTests.NegotiatedBlockedAuthor();
}
if (args is ["--achfu-only"]) { await FirstUseBusinessOwnerTests.RunAchievementConcurrencyRegression(); return 0; }
if (args is ["--cx-announce-f4-only"]) {
    try { await AccountRuntimeSubscriptionTests.Run(); return 0; }
    catch (Exception error) { Console.Error.WriteLine(error); return 1; }
}
if (args is ["--cx-074-mainfleet-chat-author-only"])
{
    (string Name, Func<Task> Run)[] authorTests =
    [
        ("Main fleet overlay author display, proof, and Host logout", OfficialFleetPreviewAuthorTests.OverlayChatAuthorDisplay),
        ("Author capability withdrawn before overlay publication", OfficialFleetPreviewAuthorTests.OverlayChatAuthorRevokedBeforePublication),
        ("Hidden chat detail fences earlier visible reads", OfficialFleetPreviewAuthorTests.OverlayChatAuthorHiddenInDetail)
    ];
    var authorFailures = 0;
    foreach (var (authorName, runAuthorTest) in authorTests)
    {
        try { await runAuthorTest(); Console.WriteLine($"PASS {authorName}"); }
        catch (Exception error) { authorFailures++; Console.WriteLine($"FAIL {authorName}: {error}"); }
    }
    Console.WriteLine($"CX-074 main fleet chat author: {authorTests.Length - authorFailures} passed, {authorFailures} failed");
    return authorFailures == 0 ? 0 : 1;
}
if (args is ["--overlay-fleet-only"]) { await OverlayFleetSourceTests.Run(); return 0; }
if (args.Length == 0) await OverlayFleetSourceTests.Run();
if (args is ["--overlay-fleet-affected-only"])
{
    await OverlaySceneChoiceTests.BridgeAndPersistence();
    await OverlaySceneChoiceTests.StoreGuards();
    await OverlaySceneChoiceTests.ClosedOverlayKeepsOrganizationSources();
    await OverlaySceneChoiceTests.LocalChoiceBypassesSlowCatalog();
    await OverlaySceneChoiceTests.LaterFocusWinsOverSlowEarlierFocus();
    await OverlaySceneChoiceTests.ArrivalOrderBeatsDispatchOrder();
    await OverlayModuleFrameTests.Run();
    await OverlayPresetSourceBridgeTests.Run();
    await OverlayTemporarySourceBridgeTests.Run();
    await OverlayPresetMigrationTests.Run();
    await OverlaySettingsTests.PassesSavedModuleSourcesToRuntime();
    await OfficialFleetReadTests.Run();
    await OverlayFleetSourceTests.RecentFleetPageSurvivesRestart();
    await OverlayFleetSourceTests.AutomaticWithoutPresets();
    await OverlayFleetSourceTests.AutomaticFleetMembershipRecheck();
    await OverlayFleetSourceTests.AutomaticPresetWaitsForFleetLease();
    await OverlayFleetSourceTests.AutomaticOrganizationFailureEndsLoading();
    await OverlayFleetSourceTests.AutomaticPresetReportsLoading();
    Console.WriteLine("PASS overlay fleet affected: 16 groups, 0 failed");
    return 0;
}
#if STARBRIDGE_LOCATION_CATALOG
if (args is ["--outbox-compat-only"]) {
    try { await CityOutboxCompatibilityTests.Run(); return 0; }
    catch (Exception e) { Console.WriteLine("FAIL OUTBOX " + e.Message); return 1; }
}
if (args is ["--collection-only"]) { await CityAchievementTests.CollectionRun(); Console.WriteLine("PASS collection achievements (Host): 1 group, 0 failed"); return 0; }
if (args.Length == 0) await CityAchievementTests.CollectionRun();
if (args is ["--collection-items-only"]) return await RunCityCases("COLLECTION ITEMS",
    ("CityAchievementTests.CollectionItemsRun", CityAchievementTests.CollectionItemsRun),
    ("CityAchievementTests.CollectionItemsOldServerRun", CityAchievementTests.CollectionItemsOldServerRun));
if (args.Length == 0) { await CityAchievementTests.CollectionItemsRun(); await CityAchievementTests.CollectionItemsOldServerRun(); }
static async Task<int> RunCityCases(string group, params (string Name, Func<Task> Run)[] cases)
{
    var failed = 0;
    foreach (var (name, run) in cases)
    {
        try { await run(); Console.WriteLine($"PASS {group} {name}"); }
        catch (Exception e) { failed++; Console.WriteLine($"FAIL {group} {name}: {e.Message}"); }
    }
    Console.WriteLine($"SUMMARY {group} passed={cases.Length - failed} failed={failed} skipped=0");
    return failed == 0 ? 0 : 1;
}
if (args is ["--narrow-escape-only"]) return await RunCityCases("NARROW ESCAPE",
    ("CityAchievementTests.EscapeRun", CityAchievementTests.EscapeRun),
    ("CityAchievementRemoteTests.Run", CityAchievementRemoteTests.Run));
if (args is ["--first-death-only"]) return await RunCityCases("FIRST DEATH",
    [.. CityAchievementTests.FirstDeathCases, ("CityAchievementRemoteTests.Run", CityAchievementRemoteTests.Run)]);
if (args.Length == 0) foreach (var test in CityAchievementTests.FirstDeathCases) await test.Run();
if (args.Length == 0) await CityAchievementTests.EscapeRun();
if (args is ["--fatal-collision-only"]) return await RunCityCases("FATAL COLLISION",
    ("CityAchievementTests.CrashRun", CityAchievementTests.CrashRun),
    ("CityAchievementTests.CrashSecondEvidence", () => { CityAchievementTests.CrashSecondEvidence(); return Task.CompletedTask; }),
    ("CityAchievementRemoteTests.Run", CityAchievementRemoteTests.Run));
if (args.Length == 0) { await CityAchievementTests.CrashRun(); CityAchievementTests.CrashSecondEvidence(); }
if (args is ["--cityhost-only"]) { await CityAchievementTests.Run(); await CityAchievementTests.OutboxFaultRun(); return 0; }
#endif
if (args is ["--achievement-contract-only"]) { await AchievementReadContractTests.Run(); return 0; }
if (args is ["--game-identity-only"])
{
    try { await GameIdentityBridgeTests.Run(); return 0; }
    catch { return 1; }
}
if (args is ["--first-use-game-identity-only"])
{
    try { await FirstUseGameIdentityTests.Run(); return 0; }
    catch { return 1; }
}
#if STARBRIDGE_LOCATION_CATALOG
if (args.Length == 0) { await CityAchievementTests.Run(); await CityAchievementTests.OutboxFaultRun(); }
#endif
if (args is ["--scm-achievement-unlocks-only"]) { await ScmAchievementUnlockTests.Run(); return 0; }
if (args is ["--achievement-celebration-delivery-only"]) { AchievementCelebrationTests.Run(); return 0; }
if (args is ["--own-achievement-seen-only"]) { await OwnAchievementSeenTests.Run(); return 0; }
if (args is ["--scm-achievement-composition-only"]) { await ScmAchievementCompositionTests.Run(); return 0; }
if (args is ["--achcel-first-use-only"]) { await FirstUseBusinessOwnerTests.RunAchievementRefreshRegression(); return 0; }
if (args is ["--first-use-401-events-only"])
{
    try { await FirstUseBusinessOwnerTests.InstallationUnauthorizedKeepsAccountChanged(); }
    catch (Exception failure) { Console.WriteLine("FAIL First-use installation 401 keeps the current account.changed (TODO 119): " + failure.Message); return 1; }
    Console.WriteLine("PASS First-use installation 401 keeps the current account.changed (TODO 119)");
    return 0;
}
if (args is ["--celebration-audio-queue-only"]) { await CelebrationNotificationAudioTests.Run(); return 0; }
if (args is ["--notify-cues-only"]) { await NotificationCueRoutingTests.Run(); return 0; }
if (args is ["--space-hints-only"]) { await SocialChatHintCoalescerTests.Run(); return 0; }
if (args is ["--space-messages-only"]) { await SocialChatHintCoalescerTests.Run(); await SpaceMessageTests.Run(); await NotificationPolicyBridgeTests.Run(); return 0; }
if (args is ["--achcel-only"])
{
    var cases = new (string Name, Func<Task> Run)[] {
        ("SCM detection/schedule", ScmAchievementUnlockTests.Run),
        ("First-use refresh and publication exit", FirstUseBusinessOwnerTests.RunAchievementRefreshRegression),
        ("First-use Native installation graph", FirstUseBusinessOwnerTests.RunNativeInstallation),
        ("First-use product installation graph", FirstUseBusinessOwnerTests.RunProductOnlineProtocol),
        ("SCM composed startup/delivery", ScmAchievementCompositionTests.Run),
        ("Celebration audio queue", CelebrationNotificationAudioTests.Run),
        ("Trusted native delivery", () => { AchievementCelebrationTests.Run(); return Task.CompletedTask; }),
        ("Achievement audio policy", () => { AchievementCelebrationAudioTests.Run(); return Task.CompletedTask; }),
        ("SCM catalog/HTTP", ScmAchievementTests.Run),
        ("SCM shared resource business codes", ScmSpecHostTests.Run),
        ("Rally lifecycle", OverlayRallyTests.Run),
        ("Social audio", SocialNotificationAudioTests.Run),
        ("Community audio", CommunityNotificationAudioTests.Run),
        ("Room audio", RoomAudioTests.Run),
        ("Device audio", NotificationAudioTests.Run)
    };
    var failed = 0;
    foreach (var (name, run) in cases) {
        try { await run(); Console.WriteLine("PASS ACHCEL " + name); }
        catch (Exception error) { failed++; Console.WriteLine("FAIL ACHCEL " + name + ": " + error.Message); }
    }
    Console.WriteLine($"SUMMARY ACHCEL passed={cases.Length - failed} failed={failed}");
    return failed == 0 ? 0 : 1;
}
// Keep these slices isolated when dotnet run forwards MSBuild switches.
if (args.Contains("--market-trader-profile-only", StringComparer.Ordinal)) return await MarketTraderProfileTests.Run();
if (args.Contains("--marketplace-only", StringComparer.Ordinal)) args = ["--marketplace-only"];
if (args is ["--app-stats-heartbeat-only"]) args = ["--filter", "App stats heartbeat"];
if (args is ["--official-fleet-connected-only"]) args = ["--filter", "Official fleet connected members (r54)"];
if (args is ["--inbox-push-only"]) { await NotificationInboxPushTests.Run(); await NotificationInboxScmMessagesTests.Run(); return 0; }
if (args is ["--trade-notifications-only"]) { await TradeNotificationTests.Run(); return 0; }
if (args is ["--lane-recovery-only"]) { await PrivacyLaneRecoveryTests.Isolation(); await PrivacyLaneRecoveryTests.OwnerRecovery(); await PrivacyLaneRecoveryTests.FailureAndPrivacy(); await PrivacyLaneRecoveryTests.ExplicitResume(); return 0; }
if (args is ["--owner-recovery-only"]) { await PrivacyLaneRecoveryTests.OwnerRecovery(); await PrivacyLaneRecoveryTests.FailureAndPrivacy(); await PrivacyLaneRecoveryTests.ExplicitResume(); return 0; }
if (args is ["--official-sharing-defaults-only"]) { await OfficialSharingDefaultsTests.Run(); return 0; }
if (args is ["--privacy-rejected-only"]) { await PrivacyPublicationTests.RejectedBackoff(); return 0; }
if (args is ["--consent409-only"]) { await ConsentChoiceChangedTests.Run(); return 0; }
if (args is ["--sharing-review-only"])
{
    await SharingReviewRegressionTests.Run();
    // Continue through the ordinary runner for the visibility receipt regressions.
    args = ["--filter", "CX-L11"];
}
if (args is ["--archived-appearance-only"]) { OverlayArchivedAppearanceMigrationTests.Run(); return 0; }
if (args is ["--opacity-migration-only"]) { OverlayOpacityMigrationTests.Run(); return 0; }
if (args is ["--background-scale-only"]) { OverlayBackgroundScaleTests.Run(); return 0; }
if (args.Length == 0) { await PrivacyLaneRecoveryTests.Isolation(); await PrivacyLaneRecoveryTests.OwnerRecovery(); await PrivacyLaneRecoveryTests.FailureAndPrivacy(); await PrivacyLaneRecoveryTests.ExplicitResume(); OverlayArchivedAppearanceMigrationTests.Run(); OverlayOpacityMigrationTests.Run(); OverlayBackgroundScaleTests.Run(); }
if (args is ["--visitor-decoration-races-only"]) { await VisitorDecorationRaceTests.Run(); return 0; }
if (args is ["--affiliation-logo-only"]) { await PublicOrganizationLogoTests.Run(); await LegacyPasswordLoginTests.VisitorOrganizationLogos(); await VisitorDecorationRaceTests.Run(); return 0; }
if (args.Length == 0) { await PublicOrganizationLogoTests.Run(); await LegacyPasswordLoginTests.VisitorOrganizationLogos(); await VisitorDecorationRaceTests.Run(); }
if (args is ["--community-wide-image-only"])
{
    await CommunityLogoBridgeTests.Verify();
    await CompositeBridgeDispatcherTests.RoutesCommunityRequests();
    Console.WriteLine("PASS wide image and existing logo routing regression: 2 groups, 0 failed");
    return 0;
}
// dotnet run can forward MSBuild switches as application arguments. Keep the
// explicitly requested local regression slice isolated in that case as well.
if (args.Contains("--sharing-m04k-only", StringComparer.Ordinal))
{
    try { await SharingReviewRegressionTests.M04k(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL M04k suite: " + error.Message); return 1; }
}
if (args.Contains("--sharing-m04j-only", StringComparer.Ordinal))
{
    try { await SharingReviewRegressionTests.M04j(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL M04j suite: " + error.Message); return 1; }
}
if (args.Contains("--sharing-m04h-only", StringComparer.Ordinal))
{
    try { await SharingReviewRegressionTests.M04h(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL M04h suite: " + error.Message); return 1; }
}
if (args.Contains("--sharing-m04g-only", StringComparer.Ordinal))
{
    try { await SharingReviewRegressionTests.M04g(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL M04g suite: " + error.Message); return 1; }
}
if (args.Contains("--sharing-m04f-only", StringComparer.Ordinal))
{
    await SharingReviewRegressionTests.M04f();
    return 0;
}
if (args.Contains("--sharing-m04e-only", StringComparer.Ordinal))
{
    await SharingReviewRegressionTests.M04e();
    return 0;
}
if (args.Contains("--sharing-auto-resume-only", StringComparer.Ordinal))
{
    var sharingTests = new (string Name, Func<Task> Run)[] {
        ("SharingReviewRegressionTests.M04k", () => SharingReviewRegressionTests.M04k()),
        ("SharingReviewRegressionTests.M04j", () => SharingReviewRegressionTests.M04j()),
        ("SharingReviewRegressionTests.M04h", () => SharingReviewRegressionTests.M04h()),
        ("FriendSharingPublicationTests.Verify", () => FriendSharingPublicationTests.Verify()),
        ("FriendSharingRuntimeTests.Run", () => FriendSharingRuntimeTests.Run()),
        ("FriendSharingRuntimeTests.VerifyVisibilityStops", FriendSharingRuntimeTests.VerifyVisibilityStops),
        ("FriendSharingRuntimeTests.VerifyExceptionalPublishWithdrawal", FriendSharingRuntimeTests.VerifyExceptionalPublishWithdrawal),
        ("FriendSharingRuntimeTests.VerifyStopGrace", FriendSharingRuntimeTests.VerifyStopGrace),
        ("FriendSharingRuntimeTests.VerifyExplicitVisibilityStops", FriendSharingRuntimeTests.VerifyExplicitVisibilityStops),
        ("SharingDefaultsTests.Run", () => SharingDefaultsTests.Run()),
        ("EventSharingRuntimeTests.Run", () => EventSharingRuntimeTests.Run()),
        ("EventSharingTransportTests.Run", () => EventSharingTransportTests.Run()),
        ("SharingReviewRegressionTests.M04g", () => SharingReviewRegressionTests.M04g()),
        ("SharingReviewRegressionTests.M04f", () => SharingReviewRegressionTests.M04f()),
        ("SharingReviewRegressionTests.M04e", () => SharingReviewRegressionTests.M04e()),
        ("SharingReviewRegressionTests.Run", () => SharingReviewRegressionTests.Run()),
        ("AccountSessionRestoreTests.PrivacyRefresh", () => AccountSessionRestoreTests.PrivacyRefresh()),
        ("AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh", () => AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh()),
        ("LocalPrivacyTests.Storage", () => LocalPrivacyTests.Storage()),
        ("LocalPrivacyTests.FailClosed", () => LocalPrivacyTests.FailClosed()),
        ("LocalPrivacyTests.Contract", () => LocalPrivacyTests.Contract()),
        ("LegacyPasswordLoginTests.PrivacyQueueTimeoutKeepsConsent", () => LegacyPasswordLoginTests.PrivacyQueueTimeoutKeepsConsent()),
        ("PrivacyPublicationRecoveryTests.ServerAndSessionRecovery", () => PrivacyPublicationRecoveryTests.ServerAndSessionRecovery()),
        ("PrivacyPublicationRecoveryTests.SessionAndFailureBoundaries", () => PrivacyPublicationRecoveryTests.SessionAndFailureBoundaries()),
        ("SharingStatusDetailTests.Run", () => SharingStatusDetailTests.Run()),
        ("PrivacyPublicationRecoveryTests.AutomaticTimerRecovery", () => PrivacyPublicationRecoveryTests.AutomaticTimerRecovery()),
        ("PrivacyPublicationRecoveryTests.RevokedConsentRestart", () => PrivacyPublicationRecoveryTests.RevokedConsentRestart()),
        ("PrivacyPublicationRecoveryTests.SilentHeartbeat", () => PrivacyPublicationRecoveryTests.SilentHeartbeat()),
        ("PrivacyPublicationRecoveryTests.TransientDisconnect", () => PrivacyPublicationRecoveryTests.TransientDisconnect()),
        ("PrivacyPublicationRecoveryTests.Restart", () => PrivacyPublicationRecoveryTests.Restart()),
        ("PrivacyPublicationRecoveryTests.Guards", () => PrivacyPublicationRecoveryTests.Guards()),
        ("PrivacyPublicationTests.Lifecycle", () => PrivacyPublicationTests.Lifecycle()),
        ("PrivacyPublicationTests.Ordering", () => PrivacyPublicationTests.Ordering()),
        ("PrivacyPublicationTests.FailClosed", () => PrivacyPublicationTests.FailClosed()),
        ("PrivacyPublicationTests.Wire", () => PrivacyPublicationTests.Wire()),
        ("PrivacyPublicationTests.RejectedBackoff", () => PrivacyPublicationTests.RejectedBackoff()),
        ("PrivacyPublicationTests.Projection", () => PrivacyPublicationTests.Projection()),
        ("CommunitySharingTests.Verify", () => CommunitySharingTests.Verify()),
        ("PrivacyConsentTests.Verify", () => PrivacyConsentTests.Verify()),
        ("ManualPresenceIntegrationTests.Verify", () => ManualPresenceIntegrationTests.Verify()),
        ("AccountSessionRestoreTests.RejectedCredentialProjectsReauthorization", () => AccountSessionRestoreTests.RejectedCredentialProjectsReauthorization()),
        ("AccountSessionRestoreTests.UnavailableIdentityReusesCommittedRefresh", () => AccountSessionRestoreTests.UnavailableIdentityReusesCommittedRefresh()),
        ("AccountSessionRestoreTests.RestoreCallerCancellationRemainsCancelled", () => AccountSessionRestoreTests.RestoreCallerCancellationRemainsCancelled()),
    };
    var sharingFailures = 0;
    foreach (var (name, run) in sharingTests)
    {
        try { await run(); Console.WriteLine("PASS sharing group " + name); }
        catch (Exception error) { sharingFailures++; Console.WriteLine("FAIL sharing group " + name + ": " + error.Message); }
    }
    Console.WriteLine($"CX-M04g: {sharingTests.Length - sharingFailures} test groups passed, {sharingFailures} failed");
    return sharingFailures == 0 ? 0 : 1;
}
if (args is ["--guide-state-only"]) { await GuideStateTests.Run(); return 0; }
if (args.Length == 0)
{
    // GuideStateTests moves the process data root; restore it for the rest of the run.
    var guidePreviousRoot = StarBridge.HostRuntime.HostDataRoot.CurrentRoot;
    try { await GuideStateTests.Run(); }
    finally { StarBridge.HostRuntime.HostDataRoot.UsePreparedRoot(guidePreviousRoot); }
}
if (args is ["--safe-hotkeys-only"]) { SafeHotkeyPreferencesTests.Run(); return 0; }
if (args.Length == 0) SafeHotkeyPreferencesTests.Run();
if (args is ["--spec9-only"]) { await ScmSpecSection9Tests.Run(); return 0; }
if (args is ["--cx48-only"]) { await ScmSpecHostTests.Run(); return 0; }
if (args is ["--overlay-rally-only"]) { await OverlayRallyTests.Run(); return 0; }
if (args.Length == 0) await OverlayRallyTests.Run();
if (args is ["--image-cache-runtime-only"]) { await AccountSessionRestoreTests.ImageCacheRuntimeContracts(); return 0; }
if (args is ["--image-cache-runtime-worker", var imageWorkerRoot]) { await AccountSessionRestoreTests.ImageCacheRuntimeWorker(imageWorkerRoot); return 0; }
if (args is ["--remote-image-cache-worker", var imageCacheRoot, var imageCacheKey, var imageCacheHash]) return RemoteImageCacheStorageTests.Worker(imageCacheRoot, imageCacheKey, imageCacheHash);
if (args is ["--remote-image-cache-only"]) { RemoteImageCacheStorageTests.Run(); return 0; }
if (args is ["--remote-image-cache-races-only"]) { RemoteImageCacheRaceTests.Run(); return 0; }
if (args is ["--remote-image-cache-index-only"]) { RemoteImageCacheIndexTests.Run(); return 0; }
if (args is ["--remote-image-cache-wire-only"]) { await RemoteImageCacheBridgeTests.Run(); return 0; }
if (args is ["--profile-write-session-only"]) { await ProfileWriteSessionTests.Run(); return 0; }
if (args is ["--scm-achievements-only"]) { await ScmAchievementTests.Run(); return 0; }
if (args is ["--official-chat-archive-p0", var mode]) { if (mode == "isolated") await OfficialFleetChatArchiveTests.RunIsolated(); else await OfficialFleetChatArchiveTests.Run(mode); return 0; }
if (args is ["--hangar-read-failure-wire"])
{
    Console.Write(LocalHangarReadFailureTests.Wire());
    return 0;
}
if (args is ["--cold-first-content-observe" or "--cold-first-content-require", var coldContentStage])
{
    var probe = await AccountSessionRestoreTests.ColdFirstContent(coldContentStage);
    Console.WriteLine(probe.Json);
    if (args[0] == "--cold-first-content-require" && !probe.LocalFirstObserved)
    {
        Console.Error.WriteLine("FAIL Native restore display: cached profile is unavailable before the held root network request completes. This probe does not certify Flutter or whole-app G1.");
        return 1;
    }
    return 0;
}
if (args is ["--offline-community-pagination-wire"])
{
    Console.Write(OfflineCommunityPaginationTests.Wire());
    return 0;
}
if (args is ["--retained-display-renewal-wire"])
{
    Console.Write(await AccountSessionRestoreTests.RetainedDisplayRenewalWire());
    return 0;
}
if (args is ["--organization-policy-worker", var organizationRoot, var organizationOwner])
    return await FirstUseModeTests.OrganizationPolicyWorker(organizationRoot, organizationOwner);
if (args is ["--cx78-native-exit-259-child"]) { Console.ReadLine(); return 259; }
if (args is ["--cx78-idle-only"])
{
    try { await HostIdleTests.Processes(); await HostIdleTests.Diagnostics(); await AccountDispatchConcurrencyTests.CurrentDiagnostics(); return 0; }
    catch (Exception error) { Console.Error.WriteLine("FAIL CX78 idle: " + error.Message); return 1; }
}
if (args is ["--cx78-diagnostics-exit-child"]) { using var diagnostic = new AccountCurrentDiagnostics { Projected = true, Reason = CurrentProjectionReason.none }; return 0; }
if (args is ["--current-projection-diag-only"]) { await AccountDispatchConcurrencyTests.CurrentDiagnostics(); return 0; }
if (args is ["--pipe-request-guard-only"]) { await PipeRequestGuardTests.Run(); return 0; }
if (args is ["--community-member-avatars-only"]) { await CommunityMemberAvatarsTests.Verify(); await CommunityWorkspaceClientTests.Verify(); await CommunityWpfS2Tests.Verify(); await AccountDispatchConcurrencyTests.Verify(); Console.WriteLine("PASS community member avatars"); return 0; }
if (args is ["--account-dispatch-only"]) { await AccountDispatchConcurrencyTests.Verify(); return 0; }
if (args is ["--trade-profile-only"]) { await TradeProfileTests.Run(); return 0; }
if (args is ["--visitor-utc-offset-only"]) { await VisitorAccountFactsTests.RunAvailabilityOffset(); return 0; }
if (args is ["--profile-public-header-only"]) { await ProfilePublicHeaderTests.Run(); return 0; }
if (args is ["--jp-source-isolation-only"])
{
    await SharingReviewRegressionTests.PausedPresenceKeepsJavaVisibility();
    await HangarImageScopeTests.PausedImagesKeepJavaScope();
    await NotificationInboxScmMessagesTests.PausedInboxKeepsScmReads();
    await OrganizationActivitiesBridgeTests.PausedInboxKeepsJavaActivities();
    return 0;
}
if (args is ["--notification-inbox-scm-only"]) { await NotificationInboxScmMessagesTests.Run(); return 0; }
if (args is ["--marketplace-write-only"]) { await MarketplaceWriteTests.Run(); return 0; }
if (args is ["--marketplace-chat-only"]) { await MarketplaceChatTests.Run(); return 0; }
if (args is ["--marketplace-only"]) { await MarketplaceWriteTests.Run(); await ScmSpecHostTests.Run(); await MarketplaceTests.Run(); await MarketplaceListingTests.Run(); await TradeProfileTests.Run(); await ProfilePublicHeaderTests.Run(); await MarketplaceRecordsTests.Run(); await MarketplaceChatTests.Run(); await MarketplaceContractsTests.Run(); await MarketplaceWarehouseTests.Run(); await MarketplaceNoticesTests.Run(); await AccountDispatchConcurrencyTests.LiveEventSkipsDispatchWaitWithoutOvertaking(); Console.WriteLine("PASS trade-chat live pushes skip the dispatch wait without overtaking queued events"); await CompositeBridgeDispatcherTests.RoutesMarketplaceRequests(); Console.WriteLine("PASS composed Native Host routes every marketplace request to the account owner"); return 0; }
if (args is ["--ship-specifications-only"]) { await ShipSpecificationTests.Run(); return 0; }
if (args is ["--ship-specifications-renamed-only"]) { await ShipSpecificationRenamedKeywordTests.Run(); return 0; }
if (args is ["--ship-specifications-identities", var shipCatalogue]) { await ShipSpecificationRenamedKeywordTests.Report(shipCatalogue); return 0; }
if (args is ["--ship-specifications-live"]) { await ShipSpecificationTests.Live(); return 0; }
if (args is ["--ship-specifications-approved-live"]) { await ShipSpecificationApprovedMappingTests.Live(); return 0; }
if (args is ["--ship-specifications-audit", var cataloguePath]) { ShipSpecificationTests.Audit(cataloguePath); return 0; }
if (args is ["--ship-specifications-client-coverage", var clientCatalogue, var runtimeNames, var coverageOutput])
{ await ShipSpecificationCoverageAudit.Run(clientCatalogue, runtimeNames, coverageOutput); return 0; }
if (args is ["--profile-cache-storage-worker", var cacheMode, var cacheRoot])
{
    return await ScmProfileCacheStorageTests.Worker(cacheMode, cacheRoot);
}
if (args is ["--unknown-host-fault-wire"])
{
    Console.Write(await PersonalProfileReadFailureTests.UnknownFailureWire());
    return 0;
}
if (args is ["--fleet-read-failure-wire"])
{
    Console.Write(await OfficialFleetReadTests.FailureWire());
    return 0;
}
if (args is ["--fleet-profile-read-wire"])
{
    Console.Write(await OfficialFleetReadTests.ProfileReadWire());
    return 0;
}
if (args is ["--fleet-deferred-profile-wire"])
{
    Console.Write(await OfficialFleetReadTests.DeferredProfileWire());
    return 0;
}
if (args is ["--account-profile-cache-wire"])
{
    Console.Write(await AccountPreferenceActionTests.ReadCacheWire());
    return 0;
}
if (args is ["--preference-confirmation-wire"])
{
    Console.Write(await AccountPreferenceActionTests.PreferenceConfirmationWire());
    return 0;
}
if (args is ["--staged-account-profile-wire"])
{
    Console.Write(await AccountPreferenceActionTests.StagedProfileWire());
    return 0;
}
if (args is ["--profile-read-failures-only"])
{
    await PersonalProfileReadFailureTests.Run();
    return 0;
}
if (args is ["--official-fleet-runtime-ready-only"]) { await FirstUseBusinessOwnerTests.RunRuntimeReady(); return 0; }
if (args is ["--official-fleet-announcement-client-only"]) { await OfficialFleetAnnouncementManagementClientTests.RunAsync(); return 0; }
if (args is ["--official-fleet-rally-only"]) { await OfficialFleetRallyClientTests.RunAsync(); return 0; }
if (args is ["--official-fleet-activation-only"]) { await OfficialFleetActivationClientTests.RunAsync(); return 0; }
if (args is ["--official-fleet-projection-only"])
{
    try { await OfficialFleetProjectionNegotiationTests.RunAsync(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL CX-L03b " + error); return 1; }
}
if (args is ["--official-fleet-announcement-recovery-only"]) { await OfficialFleetAnnouncementRecoveryTests.RunAsync(); return 0; }
if (args is ["--official-fleet-communication-only"])
{
    await OfficialFleetCommunicationBridgeTests.Run();
    Console.WriteLine("PASS official fleet communication dispatcher, scope, command whitelist and account retirement");
    return 0;
}

if (args.Length is 1 or 2 && args[0] == "--official-fleet-identity-observations-only")
{
    await OfficialFleetIdentityObservationTests.Run(args.Length == 2 ? args[1] : null);
    return 0;
}
if (args is ["--official-fleet-notifications-only"])
{
    await OfficialFleetNotificationTests.Run();
    await NotificationPolicyBridgeTests.Run();
    await CommunityNotificationAudioTests.Run();
    Console.WriteLine("PASS official fleet notifications");
    return 0;
}

if (args is ["--official-fleet-0742-b2-only"])
{
    await OfficialFleetNotificationAuthorTests.Run();
    await OfficialFleetIdentityTests.SocialMenus();
    Console.WriteLine("PASS official fleet 0742 B2 notification authors and social menus");
    return 0;
}

if (args is ["--official-fleet-activity-only"])
{
    await OfficialFleetCommunicationBridgeTests.Run();
    await SocialActivityReadTests.Run();
    Console.WriteLine("PASS official activity dispatcher plus existing social activity reader regression");
    return 0;
}

if (args is ["--official-fleet-only"])
{
    await OfficialFleetReadTests.Run();
    await OfficialFleetHangarSharingClientTests.Run();
    await OfficialFleetSharedShipsClientTests.Run();
    Console.WriteLine("PASS official fleet existing SCM reads, scope, privacy and retirement");
    return 0;
}

if (args is ["--account-lifecycle-only"])
{
    await AccountLifecycleIsEnabled();
    Console.WriteLine("PASS account lifecycle capability contract and retired-operation gate");
    return 0;
}

if (args is ["--visitor-profile-wire-fixture"])
{
    Console.InputEncoding = new System.Text.UTF8Encoding(false, true);
    Console.OutputEncoding = new System.Text.UTF8Encoding(false, true);
    var input = await Console.In.ReadToEndAsync();
    if (System.Text.Encoding.UTF8.GetByteCount(input) > 64 * 1024) return 2;
    await LegacyPasswordLoginTests.VisitorProfileWireFixture(input);
    return 0;
}

if (args is ["--page-edit-wire-fixture"])
{
    // Synthetic stdin/stdout transform only; no account, vault or network access.
    Console.InputEncoding = new System.Text.UTF8Encoding(false, true);
    Console.OutputEncoding = new System.Text.UTF8Encoding(false, true);
    var input = await Console.In.ReadToEndAsync();
    if (System.Text.Encoding.UTF8.GetByteCount(input) > 64 * 1024) return 2;
    using var json = System.Text.Json.JsonDocument.Parse(input);
    var edit = PageEditBridgeContract.Read(json.RootElement);
    Console.Write(System.Text.Encoding.UTF8.GetString(OAuthPkceClient.EncodePageEdit(edit)));
    return 0;
}

if (args is ["--profile-import-journal-only"]) { await ProfileImportJournalTests.Run(); return 0; }
if (args is ["--profile-sidefile-only"]) { await ProfileShowcaseSidefileTests.Run(); return 0; }
if (args is ["--profile-showcases-only"]) { await ProfileShowcaseTests.Run(); return 0; }
if (args is ["--page-presentation-only"])
{
    await PagePresentationClientTests.Verify();
    await LegacyPasswordLoginTests.ScmPagePresentationWrite();
    await LegacyPasswordLoginTests.ScmPagePresentationTimeZone();
    await LegacyPasswordLoginTests.ScmPagePresentationCanonicalReadback();
    await LegacyPasswordLoginTests.ScmPagePresentationLossyFailure();
    await LocalPersonalProfileTests.TimeZones();
    Console.WriteLine("PASS page presentation transport, authorization and readback");
    return 0;
}

if (args is ["--local-privacy-runtime-only"])
{
    await LocalPrivacyRuntimeScope();
    Console.WriteLine("PASS local privacy runtime routing and retirement");
    return 0;
}

if (args is ["--first-use-mode-recovery-child", var firstUseRecoveryRoot])
{ await FirstUseModeRecoveryTests.WriteCompletedStop(firstUseRecoveryRoot); return 0; }
if (args is ["--first-use-credential-checkpoint-child", var firstUseCheckpointRoot, var firstUseCheckpointScenario])
{ await FirstUseCredentialCheckpointTests.WriteChild(firstUseCheckpointRoot, firstUseCheckpointScenario); return 0; }

if (args is ["--first-use-local-store-only"]) { LocalFirstUseStoreTests.Run(); return 0; }
if (args is ["--first-use-startup-only"]) { await FirstUseStartupTests.Run(); return 0; }
if (args is ["--first-use-completion-store-only"]) { FirstUseCompletionStoreTests.Run(); return 0; }
if (args is ["--first-use-completion-runtime-only"]) { await FirstUseCompletionRuntimeTests.Run(); return 0; }
if (args is ["--first-use-product-online-protocol-only"]) { await FirstUseBusinessOwnerTests.RunProductOnlineProtocol(); return 0; }
if (args is ["--first-use-reauthorization-only"]) { await FirstUseBusinessOwnerTests.RunReauthorizationProtocol(); return 0; }
if (args is ["--device-network-offline-only"]) { await DeviceNetworkOfflineTests.Run(); return 0; }
if (args is ["--first-use-cold-online-recovery-only"]) { await FirstUseColdOnlineRecoveryTests.Run(); return 0; }
if (args is ["--first-use-online-recovery-child", var coldOnlineRoot]) { await FirstUseColdOnlineRecoveryTests.Child(coldOnlineRoot); return 0; }
if (args is ["--first-use-identity-discovery-only"]) { LocalIdentityDiscoveryTests.Run(); return 0; }
if (args is ["--first-use-evidence-owner-only"]) { LocalLogEvidenceOwnerTests.Run(); return 0; }
if (args is ["--local-game-status-only"])
{
    LocalGameLogRuntimeTests.StatusIdentityConfirmation();
    await LocalGameStatusProtocolTests.IdentityConfirmation();
    return 0;
}
if (args is ["--first-use-local-game-only"]) { LocalGameLogRuntimeTests.Run(); LocalGameLogRuntimeTests.StatusIdentityConfirmation(); return 0; }
if (args is ["--first-use-device-setup-only"]) { await LocalDeviceSetupReaderTests.Run(); return 0; }
if (args is ["--first-use-device-review-only"]) { await LocalDeviceSetupReviewTests.Run(); return 0; }
if (args is ["--first-use-device-review-bridge-only"]) { await LocalDeviceReviewBridgeTests.Run(); return 0; }
if (args is ["--first-use-statistics-choice-bridge-only"]) { await LocalStatisticsChoiceBridgeTests.Run(); return 0; }
if (args is ["--first-use-local-history-only"]) { await LocalHistoryImportTests.Run(); return 0; }
if (args is ["--first-use-recognition-only"]) { await LocalRecognitionCheckTests.Run(); return 0; }
if (args is ["--first-use-native-observation-only"]) { await NativeOverlayObservationBridgeTests.Run(); return 0; }
if (args is ["--first-use-account-stop-only"]) { await LocalAccountStopTests.Run(); return 0; }
if (args is ["--first-use-credential-retirement-only"]) { await ScmCredentialRetirementTests.Run(); return 0; }
if (args is ["--first-use-credential-checkpoint-only"]) { await FirstUseCredentialCheckpointTests.Run(); return 0; }
if (args is ["--first-use-background-stop-only"]) { await BackgroundRetirementTests.Run(); return 0; }
if (args is ["--first-use-sampling-stop-only"]) { await LocalSamplingRetirementTests.Run(); return 0; }
if (args is ["--first-use-log-lifetime-only"]) { await GameLogLifetimeTests.Run(); return 0; }
if (args is ["--first-use-deferred-timer-only"]) { await DeferredWorkTimerTests.Run(); return 0; }
if (args is ["--first-use-deferred-driver-only"]) { await DeferredAsyncDriverTests.Run(); return 0; }
if (args is ["--publication-retirement-only"]) { await PublicationRetirementTests.Run(); return 0; }
if (args is ["--first-use-online-candidate-only"]) { await FirstUseOnlineCandidateTests.Run(); return 0; }
if (args is ["--first-use-online-return-only"]) { await FirstUseOnlineReturnTests.Run(); return 0; }
if (args is ["--first-use-online-identity-only"]) { await FirstUseOnlineIdentityTests.Run(); return 0; }
if (args is ["--first-use-online-review-bridge-only"]) { await FirstUseOnlineReviewBridgeTests.Run(); return 0; }
if (args is ["--first-use-online-handoff-only"]) { await FirstUseOnlineHandoffTests.Run(); return 0; }
if (args is ["--first-use-business-owner-only"]) { await FirstUseBusinessOwnerTests.Run(); return 0; }
if (args is ["--first-use-cold-completion-only"]) { await FirstUseBusinessOwnerTests.RunColdCompletion(); return 0; }
if (args is ["--first-use-installation-only"]) { await FirstUseBusinessOwnerTests.RunInstallation(); return 0; }
if (args is ["--first-use-native-installation-only"]) { await FirstUseBusinessOwnerTests.RunNativeInstallation(); return 0; }
if (args is ["--first-use-candidate-shutdown-only"]) { await FirstUseBusinessOwnerTests.RunCandidateShutdown(); return 0; }
if (args is ["--first-use-online-commit-only"]) { await FirstUseBusinessOwnerTests.RunOnlineCommit(); return 0; }
if (args is ["--first-use-online-installation-flow-only"]) { await FirstUseBusinessOwnerTests.RunOnlineInstallationFlow(); return 0; }
if (args is ["--first-use-online-installation-bridge-only"]) { await FirstUseBusinessOwnerTests.RunOnlineInstallationBridge(); return 0; }
if (args is ["--first-use-native-composition-only"]) { await FirstUseBusinessOwnerTests.RunNativeComposition(); return 0; }
if (args is ["--first-use-offline-only"]) { await FirstUseBusinessOwnerTests.RunOffline(); return 0; }
if (args is ["--first-use-retained-online-only"]) { await FirstUseBusinessOwnerTests.RunRetainedOnline(); return 0; }
if (args is ["--first-use-retained-account-first-only"]) { await FirstUseBusinessOwnerTests.RunRetainedAccountFirst(); return 0; }
if (args is ["--first-use-session-resume-only"]) { await FirstUseSessionResumeTests.Run(); return 0; }
if (args is ["--first-use-generation-only"]) { await FirstUseGenerationTests.Run(); return 0; }
if (args is ["--first-use-composition-only"]) { await FirstUseCompositionTests.Run(); return 0; }
if (args is ["--first-use-scm-owner-compatibility-only"]) { await FirstUseOnlineCandidateTests.OriginalScmLifecycle(); return 0; }
if (args is ["--first-use-local-statistics-only"]) { await LocalGameplayTimeTests.Run(); return 0; }
if (args is ["--first-use-local-overlay-only"]) { await LocalOverlaySourceTests.Run(); return 0; }
if (args is ["--first-use-disabled-host-only"]) { await FirstUseDisabledHostTests.Run(); return 0; }
if (args is ["--first-use-existing-user-only"]) { await FirstUseExistingUserUpgradeTests.Run(); return 0; }
if (args is ["--first-use-mode-only"]) { await FirstUseModeTests.Run(); return 0; }
if (args is ["--first-use-unreadable-only"]) { await FirstUseUnreadableModeTests.Run(); return 0; }
if (args is ["--cx-account-public-default-on-only"]) { await FirstUsePublicDefaultOnTests.Run(); return 0; }
if (args is ["--offline-account-only"]) { await FirstUseModeTests.RunRootOffline(); return 0; }
if (args is ["--offline-avatar-wire"]) { Console.WriteLine(await FirstUseModeTests.OfflineAvatarWire()); return 0; }
if (args is ["--offline-community-wire"]) { Console.WriteLine(await FirstUseModeTests.OfflineCommunityWire()); return 0; }
if (args is ["--offline-community-denial-wire"]) { Console.WriteLine(await FirstUseModeTests.OfflineCommunityDenialWire()); return 0; }
if (args is ["--community-directory-failure-wire"]) { Console.WriteLine(await CommunityDirectoryFailureTests.Wire()); return 0; }
if (args is ["--data-root-isolation-only"]) { HostDataRootIsolationTests.Verify(); return 0; }
if (args is ["--expired-session-only"]) { await AccountSessionRestoreTests.RejectedCredentialAsksToSignInAgainAfterRestart(); return 0; }
if (args is ["--retained-refresh-only"]) { await AccountSessionRestoreTests.UnavailableIdentityReusesCommittedRefresh(); return 0; }
if (args is ["--offline-display-selection-only"]) { await AccountSessionRestoreTests.OfflineDisplaySelection(); return 0; }
if (args is ["--restore-account-race-only"]) { await AccountSessionRestoreTests.RestoreCannotReplaceConcurrentLogin(); return 0; }
if (args is ["--account-restore-only"])
{
    await EmptyVaultProjectsSignedOut();
    await TransientRestoreProjectsRecoverableState();
    await AccountSessionRestoreTests.RejectedCredentialProjectsReauthorization();
    await AccountSessionRestoreTests.IdentityMismatchProjectsReauthorization();
    await AccountSessionRestoreTests.UnauthorizedIdentityProjectsReauthorization();
    await AccountSessionRestoreTests.RuntimeInvalidationProjectsReauthorization();
    await AccountSessionRestoreTests.PersonalProfileOutagePreservesAccount();
    await AccountSessionRestoreTests.RestoreTimeoutIsRecoverable();
    await AccountSessionRestoreTests.RestoreCallerCancellationRemainsCancelled();
    await AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh();
    await AccountSessionRestoreTests.OfflineDisplaySelection();
    await AccountSessionRestoreTests.UnavailableIdentityReusesCommittedRefresh();
    await AccountSessionRestoreTests.RejectedCredentialAsksToSignInAgainAfterRestart();
    await AccountSessionRestoreTests.NetworkOutageRetainsDisplayThroughBridge();
    await AccountSessionRestoreTests.RestoreCannotReplaceConcurrentLogin();
    await AccountSessionRestoreTests.ManualOfflineCredentialSelection();
    Console.WriteLine("PASS 14 account restoration regression cases including 30 concurrent credential changes");
    return 0;
}
if (args is ["--first-use-installation-diagnostics-only"]) { await FirstUseBusinessOwnerTests.RunInstallationFailureDiagnostics(); return 0; }
if (args is ["--first-use-mode-bridge-only"]) { await FirstUseModeTests.RunModeBridge(); return 0; }
if (args is ["--first-use-mode-recovery-only"]) { await FirstUseModeRecoveryTests.Run(); return 0; }
if (args is ["--first-use-missing-mode-only"]) { await FirstUseMissingModeTests.Run(); return 0; }
if (args is ["--first-use-recovery-guide-only"]) { await FirstUseRecoveryGuideTests.Run(); return 0; }
if (args is ["--first-use-background-owner-compatibility-only"])
{
    await HangarAutoSyncTests.Verify();
    await HangarAutoSyncIntegrationTests.Verify();
    await SharedActivityReceiverTests.Run();
    await CommunityNotificationTests.Run();
    await CommunityNotificationDeliveryTests.Run();
    await CommunityNotificationAudioTests.Run();
    await PlayerActivityTransitionReliabilityTests.Run();
    await PlayerActivityPolicyTests.Run();
    Console.WriteLine("PASS first-use background owners retain their original publication, delivery and policy contracts");
    return 0;
}
if (args is ["--first-use-foundations-only"])
{
    LocalFirstUseStoreTests.Run();
    LocalIdentityDiscoveryTests.Run();
    LocalLogEvidenceOwnerTests.Run();
    LocalGameLogRuntimeTests.Run();
    await LocalDeviceSetupReaderTests.Run();
    await LocalDeviceSetupReviewTests.Run();
    await LocalDeviceReviewBridgeTests.Run();
    await LocalStatisticsChoiceBridgeTests.Run();
    await LocalHistoryImportTests.Run();
    await LocalRecognitionCheckTests.Run();
    await NativeOverlayObservationBridgeTests.Run();
    await LocalAccountStopTests.Run();
    await ScmCredentialRetirementTests.Run();
    await FirstUseCredentialCheckpointTests.Run();
    await BackgroundRetirementTests.Run();
    await LocalSamplingRetirementTests.Run();
    await GameLogLifetimeTests.Run();
    await DeferredWorkTimerTests.Run();
    await DeferredAsyncDriverTests.Run();
    await PublicationRetirementTests.Run();
    await FirstUseOnlineCandidateTests.Run();
    await FirstUseOnlineReturnTests.Run();
    await FirstUseSessionResumeTests.Run();
    await FirstUseOnlineIdentityTests.Run();
    await FirstUseOnlineReviewBridgeTests.Run();
    await FirstUseOnlineHandoffTests.Run();
    await FirstUseBusinessOwnerTests.Run();
    await FirstUseGenerationTests.Run();
    await FirstUseCompositionTests.Run();
    await LocalGameplayTimeTests.Run();
    await LocalOverlaySourceTests.Run();
    await FirstUseModeTests.Run();
    await FirstUseModeRecoveryTests.Run();
    await FirstUseMissingModeTests.Run();
    await FirstUseRecoveryGuideTests.Run();
    return 0;
}

if (args is ["--first-use-device-owner-compatibility-only"])
{
    await ApplicationPreferencesTests.DefaultsAndPersistence();
    await ApplicationPreferencesTests.LegacyApplicationBehaviorIsProjectedWithoutWpf();
    await ApplicationPreferencesTests.InvalidUpdateFailsClosed();
    await ApplicationPreferencesTests.CorruptFileRecoversToDefaults();
    await ApplicationPreferencesTests.RevisionConflictFailsClosed();
    await ApplicationPreferencesTests.ReadFailureIsExplicitAndRetryable();
    await ApplicationPreferencesTests.StartupRegistrationRollsBackWhenSaveFails();
    await ApplicationPreferencesTests.StartupRegistrationWaitsForTheFirstChoice();
    await ApplicationPreferencesTests.DecliningStartupIsAppliedOnlyOnContinue();
    await OverlayPresetMigrationTests.Run();
    await OverlaySettingsTests.DefaultHotkeyPreservesSavedBindings();
    await NotificationSettingsTests.Run();
    await ContinuousPlayReminderTests.DefaultsAndRepeat();
    await ContinuousPlayReminderTests.DisabledAndReenabled();
    await ContinuousPlayReminderTests.BridgePersistsWithRevisionAndRejectsAccount();
    await ContinuousPlayReminderTests.WpfSettingsCompatibilityAndCorruption();
    await OverlayRuntimeStatusTests.ReadOnlyBoundaryAndExactRouting();
    await OverlayRuntimeStatusTests.StaleCancelledDisposedAndFailure();
    Console.WriteLine("PASS first-use device owners retain their original settings and runtime contracts");
    return 0;
}

if (args is ["--regional-fallback-only"] or ["--route-state-only"])
{
    var routeStateCases = new (string Name, Func<Task> Run)[]
    {
        ("PendingRouteAllowsStartupAndReads", ScmRouteStateTests.PendingRouteAllowsStartupAndReads),
        ("FiveConsumersWaitBeforeHttp", ScmRouteStateTests.FiveConsumersWaitBeforeHttp),
        ("ScmRouteReadWithoutAcceptsCheckingIsLegacyShape", ScmRouteStateTests.ScmRouteReadWithoutAcceptsCheckingIsLegacyShape),
        ("ScmRouteReadReportsChecking", ScmRouteStateTests.ScmRouteReadReportsChecking),
        ("redetection", ScmRouteStateTests.RedetectionAndForcedDomestic),
        ("login route errors", ScmRouteStateTests.LoginRouteErrors),
        ("login", ScmRouteStateTests.LoginFailures),
        ("bridge", ScmRouteStateTests.PreferencesAndBridge)
    };
    (string Name, Func<Task> Run)[] regionalCases = args is ["--route-state-only"] ? routeStateCases :
    [
        ("defaults", UnconfiguredHostUsesProductionDefaults),
        .. routeStateCases,
        ("routing", ScmRegionFallbackTests.Verify),
        ("DomesticWebSocketBase", ScmRegionFallbackTests.DomesticWebSocketBase),
        ("DiscoveryFailureUsesDomestic", ScmRegionFallbackTests.DiscoveryFailureUsesDomestic),
        ("CnUsesDomestic", ScmRegionFallbackTests.CnUsesDomestic),
        ("DomesticFallbackLoginFailure", ScmRegionFallbackTests.DomesticFallbackLoginFailure),
        ("NonCnUsesEnvironment", ScmRegionFallbackTests.NonCnUsesEnvironment),
        ("old region files", ScmRegionFallbackTests.OldRegionFileIgnoredAcrossStarts),
        ("websites", ScmWebsiteRoutingTests.Verify),
        ("runtime environment", ScmRegionalRoutePreservesStableEnvironment)
    ];
    var regionalFailed = 0;
    foreach (var regional in regionalCases)
    {
        try { await regional.Run(); }
        catch (Exception error) { regionalFailed++; Console.WriteLine($"FAIL regional {regional.Name}: {error.Message}"); }
        finally { StarBridge.HostRuntime.Auth.ScmWebsiteRouting.SetActive(null); }
    }
    Console.WriteLine($"SUMMARY PASS {regionalCases.Length - regionalFailed}/{regionalCases.Length}; FAIL {regionalFailed}");
    return regionalFailed == 0 ? 0 : 1;
}

if (args is ["--friends-read-probe-only"]) { await FriendsReadProbeTests.Verify(); return 0; }
if (args is ["--build128-fix3-friends-only"]) { await FriendsReadProbeTests.Build128Fix3AllIdentitiesTransient(); return 0; }
if (args is ["--friends-read-probe-disabled-only"]) { await FriendsReadProbeTests.VerifyDisabled(); return 0; }

if (args is ["--exec-hangar-game-overlay-only"]) { await ExecHangarGameOverlayTests.Run(); return 0; }
if (args is ["--exec-hangar-only"]) { await ExecHangarTests.Run(); await ExecHangarGameOverlayTests.Run(); return 0; }
if (args is ["--key-bindings-only"]) { await KeyBindingsTests.Run(); return 0; }

if (args is ["--daily-support-only"])
{
    await DailySupportTests.Verify();
    return 0;
}

if (args is ["--bound-legacy-login-only"])
{
    await LegacyPasswordLoginTests.BoundLoginRequiresScm();
    return 0;
}

if (args is ["--achievement-sync-only"]) { await AchievementSyncTests.Run(); return 0; }
if (args is ["--achievement-last-drink-only"]) { await LastDrinkUploadTests.Run(); Console.WriteLine("PASS last drink upload lane: " + LastDrinkUploadTests.Cases.Length + " cases"); return 0; }
if (args is ["--leaderboard-place-only"]) { await LeaderboardPlaceNotifierTests.Run(); await LeaderboardPlaceDeliveryTests.Run(); return 0; }
if (args is ["--achievements-only"])
{
    await AchievementRarityRecordTests.Run();
    await LastDrinkTests.Run();
    await AchievementRuntimeTests.ConfirmedCacheNeverFlashesLocked();
    await HangarAchievementTests.Run();
    AchievementCelebrationTests.Run();
    AchievementCelebrationAudioTests.Run();
    await AchievementRemoteTests.Run();
    await CompositeBridgeDispatcherTests.RoutesAchievementRequests();
    await AchievementRuntimeTests.RecognitionAndDevices();
    await AchievementRuntimeTests.NewGrantSurvivesOutboxCleanupFailure();
    await AchievementRuntimeTests.InvalidGameEvidence();
    await AchievementRuntimeTests.OfflineRestartAndLostAcknowledgement();
    await AchievementRuntimeTests.AccountChangeDuringReadAndProtocol();
    await AchievementRuntimeTests.CorruptOutboxAndIsolation();
    await AchievementRuntimeTests.ShortEntryAndRetryBackoff();
    await AccountLifecycleIsEnabled();
    Console.WriteLine("PASS account achievements: game entry, cloud restore, offline restart and account isolation");
    return 0;
}

if (args is ["--compatibility-owner-sharing-recovery-only"])
{
    await S2CompatibilityReadTests.VerifySharingAfterOwnerRecovery();
    return 0;
}

if (args is ["--compatibility-local-inheritance-only"])
{
    await S2CompatibilityReadTests.VerifyLocalPrivacyInheritance();
    Console.WriteLine("PASS verified linked account inherits local data and stopped choices without migration");
    return 0;
}

if (args is ["--compatibility-gameplay-time-only"])
{
    await CompatibilityGameplayTimeTests.Verify();
    await GameplayTimeRuntimeTests.ConsentAndReopen();
    await GameplayTimeRuntimeTests.OwnershipAndProtocol();
    await GameplayTimeRuntimeTests.MissingRecordingOwnerIsPending();
    await GameplayTimeRuntimeTests.StorageFailures();
    await GameplayTimeRuntimeTests.FailuresLogAndRecoverOnBackoff();
    await GameplayTimeRuntimeTests.EarlyOwnerGapResumesWithSavedConsent();
    await GameplayTimeRuntimeTests.SuspendedReopenWaitsForBackoff();
    await GameplayTimeRuntimeTests.OwnerGateFlipsDoNotFlood();
    Console.WriteLine("PASS compatible gameplay time ownership, consent and file leases");
    return 0;
}

if (args is ["--cx-074-presence-owner-grace-only"])
{
    var failed = 0;
    foreach (var (name, run) in GameLogRuntimeTests.OwnerGraceCases)
    {
        try { await run(); Console.WriteLine($"PASS {name}"); }
        catch (Exception error) { failed++; Console.WriteLine($"FAIL {name}: {error}"); }
    }
    Console.WriteLine($"SUMMARY CX074 passed={GameLogRuntimeTests.OwnerGraceCases.Length - failed} failed={failed}");
    return failed == 0 ? 0 : 1;
}
if (args is ["--event-log-presentation-only"])
{
    try
    {
        await GameLogJournalSourceTests.WpfPresentationParity();
        await SharedLocalEventJournalTests.InterleavedNavigationDuplicates();
        Console.WriteLine("SUMMARY event-log-presentation passed=2 failed=0");
        return 0;
    }
    catch (Exception error)
    {
        Console.WriteLine("FAIL event-log-presentation: " + error);
        Console.WriteLine("SUMMARY event-log-presentation passed=0 failed=1");
        return 1;
    }
}
if (args is ["--compatibility-game-log-only"])
{
    await GameLogRuntimeTests.PublicationWake();
    await GameLogRuntimeTests.OfflineRecentIdentity();
    await GameLogRuntimeTests.Recognition();
    await GameLogRuntimeTests.AutomaticVersions();
    await GameLogRuntimeTests.Lifecycle();
    await GameLogRuntimeTests.SessionContext();
    await GameLogRuntimeTests.OwnershipAndFailures();
    await GameLogRuntimeTests.DiagnosticsSelection();
    foreach (var (_, run) in GameLogRuntimeTests.OwnerGraceCases) await run();
    Console.WriteLine("PASS game log recognition, stopped choices, ownership and lifecycle");
    return 0;
}

if (args is ["--compatibility-community-only"])
{
    await CommunityDeferredLogoTests.Verify();
    await CommunityWorkspaceClientTests.Verify();
    await CommunityWpfS2Tests.Verify();
    Console.WriteLine("PASS compatibility community directory, workspace, media and isolation");
    return 0;
}

if (args is ["--compatibility-login-only"])
{
    CompatibilityPublicationIdentityTests.Verify();
    await IdentityLinkProofOutageTests.Verify();
    await S2CompatibilityReadTests.Verify();
    await S2ExistingAccountLinkTests.Verify();
    Console.WriteLine("PASS compatibility binding, original business reads and revoked access");
    return 0;
}

if (args is ["--selected-profile-import-only"])
{
    await ProfileImportJournalTests.Run();
    await FullProfilePresentationImportTests.Run();
    await SelectedProfileImportTests.Run();
    await SelectedLocalProfileImportTests.Run();
    await SelectedProfileImportRecoveryTests.Run();
    await LocalPersonalProfileTests.Collaboration();
    return 0;
}

if (args is ["--overlay-preset-sharing-only"])
{
    await OverlaySharedPresetTests.Sharing();
    Console.WriteLine("PASS legacy and source-aware preset sharing");
    return 0;
}

if (args is ["--menu-hotkeys-only"])
{
    await OverlaySettingsTests.DefaultHotkeyPreservesSavedBindings();
    await MenuHotkeyBridgeTests.Run();
    await GameStartupHintTests.Run();
    return 0;
}

if (args is ["--overlay-source-build-gate", var expectedSourceGate])
{
    await OverlaySourceBuildGateTests.Run(bool.Parse(expectedSourceGate));
    return 0;
}
if (args is ["--overlay-runtime-events-only"])
{
    await OverlayRuntimeEventTests.Run();
    return 0;
}
if (args is ["--overlay-startup-isolation-only"])
{
    await OverlayStartupIsolationTests.Run();
    return 0;
}
if (args is ["--hangar-acquired-date-only"])
{
    await HangarAcquiredDateTests.Run();
    return 0;
}

if (args is ["--interaction-preferences-only"])
{
    await ApplicationInteractionPreferencesTests.Run();
    await ApplicationPreferencesTests.DefaultsAndPersistence();
    await ApplicationPreferencesTests.PreviewGuidePersistsIndependently();
    return 0;
}

if (args is ["--preview-guide-only"])
{
    await ApplicationPreferencesTests.PreviewGuidePersistsIndependently();
    await ApplicationPreferencesTests.OlderV1PreferencesRemainReadable();
    await ApplicationPreferencesTests.RevisionConflictFailsClosed();
    await ApplicationPreferencesTests.ReadFailureIsExplicitAndRetryable();
    return 0;
}

if (args is ["--privacy-queue-timeout-only"])
{
    try { await LegacyPasswordLoginTests.PrivacyQueueTimeoutKeepsConsent(); Console.WriteLine("PASS actual Host queue timeout retains consent"); return 0; }
    catch (Exception error) { Console.Error.WriteLine("FAIL privacy queue timeout: " + error.Message); return 1; }
}

if (args is ["--overlay-management-latency-only"])
{
    try { await LegacyPasswordLoginTests.OverlayRosterDoesNotWaitForManagementIdentity(); return 0; }
    catch (Exception error) { Console.Error.WriteLine("FAIL overlay management latency: " + error.GetType().Name + ": " + error.Message); return 1; }
}

if (args is ["--overlay-workspace-reuse-only"])
{
    try
    {
    await LegacyPasswordLoginTests.OverlayReusesWorkspace();
    await OverlayWorkspaceReuseTests.Run();
    Console.WriteLine("PASS client workspace and first overlay frame share authorized members");
    return 0;
    }
    catch (Exception error) { Console.Error.WriteLine("FAIL overlay roster reuse: " + error.Message); return 1; }
}

if (args is ["--overlay-sync-latency-only"])
{
    await OverlaySyncLatencyTests.Run();
    return 0;
}
if (args is ["--location-compatibility-only", var expectedCompatibility])
{
    await LocationDisplayCompatibilityTests.Run();
    LocationDisplayCompatibilityTests.CheckResource(bool.Parse(expectedCompatibility));
    return 0;
}

if (args is ["--navigation-stations-only"])
{
    await NavigationStationDisplayTests.Run();
    return 0;
}
if (args is ["--quantum-point-numbers-only"])
{
    await QuantumPointNumberTests.Run();
    Console.WriteLine("PASS quantum point numbers");
    return 0;
}
if (args is ["--location-catalog-only"])
{
    await GameLogLocationCatalogTests.SyntheticAndAbsentCatalog();
    await GameLogLocationCatalogTests.KingaQuantumTarget();
    await GameLogLocationCatalogTests.SupplementAliases();
    await GameLogLocationCatalogTests.StationAliasesWithCompatibilityNames();
    Console.WriteLine("PASS location catalog display names");
    return 0;
}

if (args is ["--overlay-config-audit-only"])
{
    await OverlayConfigurationAuditTests.Run();
    await OverlayPresetMigrationTests.Run();
    Console.WriteLine("PASS legacy overlay configuration recovery");
    return 0;
}

if (args is ["--overlay-appearance-options-only"])
{
    await OverlayAppearanceOptionsTests.Run();
    return 0;
}

if (args is ["--overlay-appearance-preview-only"])
{
    await OverlayAppearancePreviewTests.Run();
    await OverlayAppearanceLivePreviewTests.Run();
    return 0;
}

if (args is ["--chat-room-invitation-only"])
{
    try { await DirectMessageReadTests.RoomInvitationCards(); Console.WriteLine("PASS room invitation bridge cards"); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL room invitation bridge cards: " + error); return 1; }
}

if (args is ["--local-game-overlay-only"])
{
    await LocalGameOverlayEventTests.Verify();
    await GameLogJournalSourceTests.LifeEvidenceUsesSameParser();
    await GameLogJournalSourceTests.ServerNavigationAndPrivateProjection();
    Console.WriteLine("PASS live local game events reach the overlay sink without remote sharing");
    return 0;
}

if (args is ["--room-overlay-identity-only"])
{
    await LegacyPasswordLoginTests.RoomSelfAvatar();
    await LegacyPasswordLoginTests.RoomOverlayIdentityPipeline();
    Console.WriteLine("PASS room read/chat identity and presence reach Native overlay");
    return 0;
}

if (args is ["--party-room-keepalive-only"])
{
    await PartyRoomKeepaliveTests.Transport();
    return 0;
}

if (args is ["--party-room-chat-only"])
{
    await PartyRoomChatTests.Chat();
    await PartyRoomChatTests.Attachments();
    Console.WriteLine("PASS room chat identity, cursors, membership and uncertain-send regression");
    return 0;
}

if (args is ["--room-overlay-transient-only"])
{
    await LegacyPasswordLoginTests.RoomOverlayTransientReadPipeline();
    await RoomOverlaySessionTests.Revocation();
    Console.WriteLine("PASS transient room reads preserve only the still-authorized bounded snapshot");
    return 0;
}

if (args is ["--runtime-ship-labels-only"])
{
    try { await RuntimeShipLabelsTests.Verify(); return 0; }
    catch (Exception error) { Console.WriteLine("FAIL runtime ship labels: " + error); return 1; }
}

if (args is ["--ship-identity-only"])
{
    await GameLogJournalSourceTests.ShipNamesAndRelease();
    Console.WriteLine("PASS ship names and cross-format release use the same catalog identity");
    return 0;
}

if (args is ["--overlay-arrival-only"])
{
    QuantumOwnShipTests.DisconnectReplay();
    QuantumOwnShipTests.SilentAfterSwitch();
    QuantumOwnShipTests.ActiveAfterSwitch();
    QuantumOwnShipTests.LocalRespawnAfterSwitch();
    QuantumOwnShipTests.ForeignRespawnAfterSwitch();
    QuantumOwnShipTests.StoppedRouteReplay();
    QuantumOwnShipTests.UnplannedAfterReplan();
    await QuantumOwnShipTests.OtherShipWithoutNavigation();
    await QuantumOwnShipTests.MatchingNavigation();
    await QuantumOwnShipTests.CurrentShipWithoutNavigation();
    await QuantumOwnShipTests.ReleasedControlWithoutNavigation();
    await QuantumOwnShipTests.NavigationThenExitRejectsArrival();
    await QuantumOwnShipTests.DrivingThenExitRejectsArrival();
    await QuantumOwnShipTests.GroundInventoryRejectsLaterArrival();
    await QuantumOwnShipTests.InventoryConfirmsAcceptedArrival();
    await QuantumOwnShipTests.ForeignExitAndInventoryPreserveProof();
    await QuantumOwnShipTests.ForeignOwnedChannelExitRevokesProof();
    await QuantumOwnShipTests.ClearDriverRespectsCoreDisembarkation();
    await QuantumOwnShipTests.ReboardingDoesNotRestoreOldTarget();
    await QuantumOwnShipTests.DifferentChannelCannotRestoreExitedInstance();
    await QuantumOwnShipTests.DifferentChannelCannotRestoreInventoryInstance();
    await QuantumOwnShipTests.SameInstanceDrivingRestoresArrival();
    await QuantumOwnShipTests.SameInstanceNavigationRestoresArrival();
    await QuantumOwnShipTests.DifferentModelExitPreservesCurrentJourney();
    await QuantumOwnShipTests.MatchingOrUnknownModelExitRevokesCurrentJourney();
    await QuantumOwnShipTests.DifferentModelExitRevokesOnlyMatchingLastKnown();
    await QuantumOwnShipTests.WeakControlCannotRestoreRevokedInstance();
    await QuantumOwnShipTests.TwoJourneysWithInventoryConfirmation();
    await QuantumOwnShipTests.PassengerChannelRejectsMatchingModelWithoutInstance();
    await QuantumOwnShipTests.PassengerChannelRejectsDifferentModel();
    await QuantumOwnShipTests.PassengerChannelExitRejectsMatchingModel();
    await QuantumOwnShipTests.PassengerChannelRejectsConflictingInstance();
    await QuantumOwnShipTests.PassengerInventoryRevokesChannel();
    await QuantumOwnShipTests.ExpiredOrFutureNavigation();
    await QuantumOwnShipTests.MissingInstanceNeverAccepted();
    await QuantumOwnShipTests.ForeignArrivalPreservesNavigation();
    await QuantumOwnShipTests.LatestNavigationWins();
    await QuantumOwnShipTests.RepeatedNavigationRefreshesProof();
    await QuantumOwnShipTests.SessionBoundariesClearNavigation();
    await QuantumOwnShipTests.RecentLastKnownShipOnly();
    await GameLogJournalSourceTests.ServerNavigationAndPrivateProjection();
    await GameLogJournalSourceTests.CurrentF8CMatchesJournal();
    Console.WriteLine("PASS current local session preserves quantum arrival confirmation");
    return 0;
}

if (args is ["--overlay-roster-route-only"])
{
    await CompositeBridgeDispatcherTests.RoutesPersonalProfileRequests();
    await OverlayRosterPreferencesTests.Run();
    Console.WriteLine("PASS composite roster read/write route and persistence");
    return 0;
}

if (args is ["--overlay-source-latency-only"])
{
    await OverlaySceneChoiceTests.LocalChoiceBypassesSlowCatalog();
    await OverlaySceneChoiceTests.ClosedOverlayKeepsOrganizationSources();
    await OverlaySceneChoiceTests.BridgeAndPersistence();
    Console.WriteLine("PASS local scene selection remains responsive during pending catalog IO");
    return 0;
}

if (args is ["--local-self-source-only"])
{
    await LocalGamePresenceTests.Verify();
    await RoomOverlaySessionTests.Membership();
    await RoomOverlaySessionTests.Revocation();
    await RoomOverlaySessionTests.Presence();
    await RoomOverlaySessionTests.Chat();
    Console.WriteLine("PASS local process confirmation and authorized self source");
    return 0;
}

if (args is ["--production-core-only"])
{
    ScmOAuthProductionCoreTests.Verify();
    Console.WriteLine("PASS Production SCM options always use Core chat; the retired TEST variables change nothing");
    return 0;
}

if (args is ["--others-chat-bubbles-only"])
{
    await AccountSessionRestoreTests.OthersChatBubblesTests.Run();
    Console.WriteLine("PASS Others' chat bubbles: refs resolve in the Host, five-minute answers per account, failures never kept");
    return 0;
}

if (args is ["--friend-identity-cache-only"])
{
    await FriendIdentityCacheTests.Run();
    Console.WriteLine("PASS Friends identity cache: one Hong Kong read per friend in two minutes, emptied with the owner");
    return 0;
}

if (args is ["--room-lobby-only"])
{
    await RoomLobbyTests.Verify();
    return 0;
}

if (args is ["--core-room-reminders-only"])
{
    await CoreSpaceReminderTests.Run();
    Console.WriteLine("PASS Core room invitations and join requests reach the room sound and reminder card");
    return 0;
}
if (args is ["--core-friend-chat-only"])
{
    await CoreFriendChatTests.Verify();
    Console.WriteLine("PASS Core chat: a Relay friend row opens the same Core peer and keeps its profile avatar");
    return 0;
}
if (args is ["--unified-direct-only"])
{
    await UnifiedDirectTests.Verify();
    Console.WriteLine("PASS local unified Direct chat through StarBridge Java (HTTP fixture)");
    return 0;
}
if (args is ["--unified-direct-real-only"])
{
    var fixture = Environment.GetEnvironmentVariable("STARBRIDGE_SCM_UNIFIED_DIRECT_SMOKE_FIXTURE");
    if (string.IsNullOrWhiteSpace(fixture)) { Console.Error.WriteLine("Missing private synthetic TEST fixture."); return 1; }
    try
    {
        await UnifiedDirectRealTests.Verify(fixture);
        Console.WriteLine("PASS native unified Direct REST, Web roundtrip, Java WS hint and offline cursor; zero Relay attempts");
        return 0;
    }
    catch (UnifiedDirectRealTests.AcceptanceException error) { Console.Error.WriteLine(error.Message); return 1; }
    catch (Exception error) { Console.Error.WriteLine($"Native unified Direct acceptance failed ({error.GetType().Name})."); return 1; }
}
if (args is ["--core-spaces-only"])
{
    await CoreSpacesTests.Verify();
    Console.WriteLine("PASS local Core GROUP and PARTY chat, lifecycle and no Relay fallback");
    return 0;
}
if (args is ["--core-spaces-real-only"])
{
    var fixture = Environment.GetEnvironmentVariable("STARBRIDGE_SCM_CORE_SPACES_SMOKE_FIXTURE");
    if (string.IsNullOrWhiteSpace(fixture)) { Console.Error.WriteLine("Missing private synthetic TEST fixture."); return 1; }
    await CoreSpacesTests.VerifyReal(fixture);
    Console.WriteLine("PASS native GROUP and PARTY via real Core OAuth; zero Relay attempts");
    return 0;
}
if (args is ["--direct-overlay-only"])
{
    await DirectMessageOverlayTests.Run();
    Console.WriteLine("PASS direct-message overlay delivery and privacy gates");
    return 0;
}

if (args is ["--overlay-communication-only"])
{
    await AccountLifecycleIsEnabled();
    await OverlayCommunitySourceTests.Communication();
    await OverlayRosterPreferencesTests.Run();
    await OverlayCommunitySourceTests.Selection();
    await OverlayCommunitySourceTests.AccountAndLateResponses();
    Console.WriteLine("PASS authorized overlay communication and source isolation");
    return 0;
}
if (args is ["--overlay-community-schedule-only"])
{
    try
    {
        await OverlayCommunityRefreshScheduleTests.Run();
        await OverlayCommunityProgressiveReadTests.Run();
        await OverlayCommunitySourceTests.Recovery();
        await OverlayCommunitySourceTests.AccountAndLateResponses();
        await OverlayCommunitySourceTests.DemandAndDisposal();
        Console.WriteLine("PASS organization driver retries within unchanged authority lease and still revokes immediately");
        return 0;
    }
    catch (Exception error) { Console.WriteLine("FAIL organization refresh schedule: " + error.Message); return 1; }
}
if (args is ["--party-room-transfer-host-only"])
{
    await PartyRoomHostTransferTests.Authority();
    await PartyRoomHostTransferTests.Confirmation();
    await PartyRoomHostTransferTests.Unknown();
    Console.WriteLine("PASS party room host transfer contract regression");
    return 0;
}
if (args is ["--party-room-readback-only"])
{
    await PartyRoomReaderTests.PublicTwoMemberCreateReadback();
    await PartyRoomReaderTests.Projection();
    await PartyRoomReaderTests.InvalidData();
    await PartyRoomReaderTests.Commands();
    await PartyRoomReaderTests.CommandValidation();
    await PartyRoomReaderTests.HttpBoundary();
    Console.WriteLine("PASS party room create/readback contract regression");
    return 0;
}
if (args is ["--party-room-invitations-only"])
{
    await PartyRoomInvitationTests.Invitations();
    Console.WriteLine("PASS party room invitation target regression");
    return 0;
}

if (args is ["--friend-presence-read-only"])
{
    await LegacyPasswordLoginTests.VerifyBackgroundPlayerActivity();
    await GameLogLocationCatalogTests.SyntheticAndAbsentCatalog();
    await LegacyPasswordLoginTests.VerifyPlayerActivity();
    await FriendsReaderTests.HttpAndRequest();
    await PlayerActivitySourcesTests.Verify();
    Console.WriteLine("PASS friend presence and sharing read regression");
    return 0;
}
if (args is ["--scm-participant-enrollment-only"])
{
    await LegacyPasswordLoginTests.ScmParticipantEnrollment();
    Console.WriteLine("PASS SCM participant lifecycle enrollment");
    return 0;
}
if (args is ["--friend-search-privacy-only"])
{
    await LegacyPasswordLoginTests.ScmFriendDiscovery();
    await FriendsReaderTests.Projection();
    await FriendsReaderTests.HttpAndRequest();
    Console.WriteLine("PASS friend search privacy projection and request boundary");
    return 0;
}

if (args is ["--handle-mismatch-only"])
{
    await LegacyPasswordLoginTests.HandleMismatchProjection();
    await LegacyPasswordLoginTests.HandleChangeCompatibility();
    await LegacyPasswordLoginTests.OfflineHandleChange();
    await GameIdentityNotificationTests.Run();
    return 0;
}

if (args is ["--social-notifications-only"])
{
    await CommunityNotificationAudioTests.Run();
    await LocalGamePresenceTests.Verify();
    await SocialNotificationAudioTests.Run();
    await SocialActivityReadTests.Run();
    await FriendRequestNotificationTests.Run();
    await AccountDispatchConcurrencyTests.Verify();
    await DirectMessageDesktopTests.Run();
    await RoomAudioTests.Run();
    Console.WriteLine("PASS social notification delivery regression");
    return 0;
}

if (args is ["--local-chat-history-only"])
{
    await LocalChatHistoryTests.Verify();
    await DirectMessageReadTests.Paging();
    await DirectMessageReadTests.Guards();
    await CommunityChatClientTests.Verify();
    await CommunityChatSendTests.Verify();
    Console.WriteLine("PASS direct and community chat transport, scope and send regression");
    return 0;
}

if (args is ["--menu-preferences-only"])
{
    await MenuPreferencesTests.Verify();
    await MenuStartupTests.Verify();
    await MenuRecoveryTests.Verify();
    await MenuBrowserResumeTests.Verify();
    await MenuExternalBrowserTests.Verify();
    await MenuScreenshotDirectoryTests.Verify();
    return 0;
}

if (args is ["--first-use-notice-only"])
{
    await TestBuildNoticeTests.Verify();
    return 0;
}

if (args is ["--applicant-identity-only"])
{
    await CommunityWpfS2ManagementTests.Verify();
    await AvatarInteractionTests.Verify();
    Console.WriteLine("PASS applicant identity references and avatar interaction regression");
    return 0;
}

if (args is ["--friend-request-privacy-only"])
{
    await FriendRequestPrivacyTests.Verify();
    Console.WriteLine("PASS friend request privacy transport and pure SCM runtime");
    return 0;
}

if (args is ["--profile-visibility-only"])
{
    await LegacyPasswordLoginTests.ProfileVisibility();
    Console.WriteLine("PASS profile visibility bridge ownership and transport");
    return 0;
}

if (args is ["--visitor-profile-only"])
{
    await VisitorReadDiagnosticsTests.Verify();
    await LegacyPasswordLoginTests.VisitorProfile();
    await AvatarInteractionTests.Verify();
    await CommunityWorkspaceClientTests.Verify();
    Console.WriteLine("PASS visitor profile reference, read-only transport, privacy and account isolation");
    return 0;
}

if (args is ["--community-profile-only"])
{
    await CommunityProfileClientTests.Verify();
    Console.WriteLine("PASS community profile bridge and Unicode name edits");
    return 0;
}

if (args is ["--avatar-only"])
{
    await LegacyPasswordLoginTests.AvatarUpdate();
    await LegacyPasswordLoginTests.ScmAvatarWrite();
    await LegacyPasswordLoginTests.ScmAvatarSync();
    await LegacyPasswordLoginTests.RoomSelfAvatar();
    await FirstUseModeTests.OfflineAvatarSurvivesDownloadOutage();
    await FirstUseModeTests.OfflineAvatarConfirmedAbsent();
    await CommunityLogoBridgeTests.Verify();
    await AccountLifecycleIsEnabled();
    Console.WriteLine("PASS account avatar update, authority, failure and invalidation checks");
    return 0;
}

if (args is ["--callsign-only"])
{
    await LegacyPasswordLoginTests.ScmCallSignWrite();
    await LegacyPasswordLoginTests.ScmSingleCallsign();
    await LegacyPasswordLoginTests.ScmSingleCallsignImportGuards();
    await LegacyPasswordLoginTests.ScmSingleCallsignImportGuardsSaves();
    await LegacyPasswordLoginTests.ScmCallsignPresentationEvent();
    Console.WriteLine("PASS SCM callsign owner, scope, CAS, acknowledgement and invalidation checks");
    return 0;
}

if (args is ["--community-read-efficiency-only"])
{
    await CommunityReadEfficiencyTests.Verify();
    return 0;
}

if (args is ["--installed-appearance-progress-boundary-only"])
{
    StarBridge.HostRuntime.Tests.InstalledAppearanceProgressBoundaryTests.Verify();
    await OverlayAppearanceProgressTests.Run();
    return 0;
}

if (args is ["--account-dispatch-concurrency-only"])
{
    await AccountDispatchConcurrencyTests.Verify();
    return 0;
}

if (args is ["--legacy-login-retirement-only"])
{
    await LegacyPasswordLoginTests.Retirement();
    await LegacyPasswordLoginTests.Verify();
    Console.WriteLine("PASS retired login transport/Bridge/session isolation and existing legacy login compatibility");
    return 0;
}

if (args is ["--sharing-queue-probe-only"])
{
    await LegacyPasswordLoginTests.SharingQueueProbe();
    Console.WriteLine("PASS sharing lanes preserve mutation barriers and independent renewal");
    return 0;
}

if (args is ["--concurrent-auth-refresh-only"])
{
    await AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh();
    Console.WriteLine("PASS delayed unauthorized response reuses refreshed SCM session");
    return 0;
}

if (args is ["--selected-import-java-client", var importFixtureAddress])
{
    await SelectedImportJavaClient.Run(importFixtureAddress);
    return 0;
}

if (args is ["--compatibility-login-only"])
{
    await IdentityLinkProofOutageTests.Verify();
    await S2CompatibilityReadTests.Verify();
    await S2ExistingAccountLinkTests.Verify();
    Console.WriteLine("PASS compatibility binding, original business reads and revoked access");
    return 0;
}

if (args is ["--selected-profile-import-only"])
{
    await SelectedProfileImportTests.Run();
    await SelectedLocalProfileImportTests.Run();
    await SelectedProfileImportRecoveryTests.Run();
    await LocalPersonalProfileTests.Collaboration();
    return 0;
}

if (args is ["--scm-community-wire-client", var fixtureAddress])
{
    await ScmCommunityWireClient.Run(fixtureAddress);
    return 0;
}

if (args is ["--community-announcements-only"])
{
    await CommunityAnnouncementsClientTests.Verify();
    Console.WriteLine("PASS community announcement pages, detail and pure SCM redaction");
    return 0;
}

if (args is ["--community-admission-only"])
{
    await CommunityClientTests.Verify();
    await CommunityAdmissionsClientTests.Verify();
    await CommunityAdmissionCommandTests.Verify();
    Console.WriteLine("PASS community admission authority and bounded generation receipts");
    return 0;
}

if (args is ["--hangar-media-only"])
{
    await HangarMediaTransportTests.Verify();
    Console.WriteLine("PASS hangar media transport ownership, cancellation and uncertain writes");
    return 0;
}


if (args is ["--menu-hotkeys-only"])
{
    await OverlaySettingsTests.DefaultHotkeyPreservesSavedBindings();
    await MenuHotkeyBridgeTests.Run();
    return 0;
}










if (args is ["--room-overlay-identity-only"])
{
    await LegacyPasswordLoginTests.RoomOverlayIdentityPipeline();
    await PartyRoomKeepaliveTests.Transport();
    Console.WriteLine("PASS room read/chat identity and presence reach Native overlay");
    return 0;
}












if (args is ["--social-notifications-only"])
{
    await LocalGamePresenceTests.Verify();
    await SocialNotificationAudioTests.Run();
    await SocialActivityReadTests.Run();
    await FriendRequestNotificationTests.Run();
    await AccountDispatchConcurrencyTests.Verify();
    await DirectMessageDesktopTests.Run();
    await RoomAudioTests.Run();
    Console.WriteLine("PASS social notification delivery regression");
    return 0;
}






if (args is ["--visitor-profile-only"])
{
    await LegacyPasswordLoginTests.VisitorProfile();
    await AvatarInteractionTests.Verify();
    Console.WriteLine("PASS visitor profile reference, read-only transport, privacy and account isolation");
    return 0;
}


if (args is ["--avatar-only"])
{
    await LegacyPasswordLoginTests.AvatarUpdate();
    await CommunityLogoBridgeTests.Verify();
    await AccountLifecycleIsEnabled();
    Console.WriteLine("PASS account avatar update, authority, failure and invalidation checks");
    return 0;
}



if (args is ["--release-configuration-only"])
{
    await UnconfiguredHostUsesProductionDefaults();
    await ProductionHostRejectsLoopbackRoutes();
    await ProductionAccountAccessCanBeExplicitlyDisabled();
    await ScmRuntimeIsolatesProductionAndDevelopment();
    await WpfMigrationPreflightTests.Verify();
    await WpfMigrationConfirmationTests.Verify();
    await FlutterStartupReceiptTests.Verify();
    Console.WriteLine("PASS 7 release configuration and migration safety groups; isolated fixtures only.");
    return 0;
}

if (args is ["--profile-account-facts-only"]) { await ProfileAccountFactsTests.Run(); return 0; }
if (args is ["--help-support-only"])
{
    await HelpSupportTests.RunAll();
    return 0;
}

if (args is ["--hangar-migration-bridge-only"])
{
    await LegacyPasswordLoginTests.HangarMigrationBridge();
    return 0;
}

if (args is ["--hangar-selection-only"])
{
    await LegacyHangarSelectionTests.Verify();
    return 0;
}

if (args is ["--diagnostics-open-directory-only"])
{
    await ApplicationSupportTests.ReusedExplorerWindowReportsOpenSuccess();
    Console.WriteLine("PASS reused Explorer window is acknowledged; shell errors remain failures");
    return 0;
}

if (args is ["--flutter-installation-inspect-only", var auditDirectory, var expectedMode])
{
    FlutterInstallationMaintenanceTests.InspectIsolatedInstallation(auditDirectory, expectedMode);
    Console.WriteLine("PASS isolated Flutter installation read: " + expectedMode);
    return 0;
}
if (args is ["--flutter-installation-clean-isolated", var staleAuditDirectory])
{
    FlutterInstallationMaintenanceTests.CleanIsolatedStaleInstallation(staleAuditDirectory);
    Console.WriteLine("PASS isolated Flutter stale registration cleanup");
    return 0;
}

if (args is ["--privacy-wire-only"])
{
    void RequireFields(object value, int expected)
    {
        var json = System.Text.Json.JsonSerializer.SerializeToElement(value, BridgeProtocol.JsonOptions);
        if (json.EnumerateObject().Count() != expected)
            throw new Exception("Bridge privacy payload omitted required nullable fields: " + value.GetType().Name);
    }
    RequireFields(new StarBridge.HostRuntime.Privacy.EventSharingRemoteSnapshot(1, 0, null, null, false, null), 6);
    RequireFields(new StarBridge.HostRuntime.Privacy.FriendSharingRemoteSnapshot(1, 0, null, null, null), 5);
    RequireFields(new StarBridge.HostRuntime.Friends.FriendRequestPrivacyView(true, null), 3);
    RequireFields(new StarBridge.HostRuntime.Friends.RecentlyPlayedPrivacyView(false, null, null, 0), 5);
    await LegacyPasswordLoginTests.Verify();
    await LegacyPasswordLoginTests.Verify();
    Console.WriteLine("PASS privacy Bridge wire preserves required nullable fields");
    return 0;
}
if (args is ["--event-widening-probe-only"])
{
    var checks = new (string Name, Func<Task> Run)[] {
        ("EventWideningProbeTests.Run", EventWideningProbeTests.Run),
        ("EventSharingBasisTests.H1", EventSharingBasisTests.H1),
        ("EventSharingBasisTests.H2", EventSharingBasisTests.H2),
        ("EventSharingBasisTests.H3", EventSharingBasisTests.H3),
        ("EventSharingBasisTests.H4", EventSharingBasisTests.H4),
        ("EventSharingBasisTests.H5", EventSharingBasisTests.H5),
        ("EventSharingBasisTests.H6", EventSharingBasisTests.H6),
        ("EventSharingBasisTests.H7", EventSharingBasisTests.H7),
        ("SharingDefaultsTests.Run", SharingDefaultsTests.Run),
        ("EventSharingRuntimeTests.AutomaticCommunityEventSaveRechecksPublication", EventSharingRuntimeTests.AutomaticCommunityEventSaveRechecksPublication),
        ("EventSharingRuntimeTests.CloseSettingsWhenStopFails", EventSharingRuntimeTests.CloseSettingsWhenStopFails),
        ("EventSharingRuntimeTests.MixedSettingsNarrowWhenStopFails", EventSharingRuntimeTests.MixedSettingsNarrowWhenStopFails)
    };
    foreach (var check in checks) {
        Console.WriteLine("RUN " + check.Name);
        await check.Run();
        Console.WriteLine("PASS " + check.Name);
    }
    Console.WriteLine($"SUMMARY event-widening-probe passed={checks.Length} failed=0 (groups)");
    return 0;
}
if (args is ["--event-preferences-only"])
{
    var checks = new (string Name, Func<Task> Run)[] {
        ("SharedActivityEventSourceTests.Run", SharedActivityEventSourceTests.Run),
        ("EventSharingRuntimeTests.Run", EventSharingRuntimeTests.Run),
        ("SharedActivityReceiverTests.Run", SharedActivityReceiverTests.Run),
        ("GameLogJournalSourceTests.WarmupThenRealEvents", GameLogJournalSourceTests.WarmupThenRealEvents),
        ("GameLogJournalSourceTests.InvalidIdentityAndAccountDoNotCommit", GameLogJournalSourceTests.InvalidIdentityAndAccountDoNotCommit),
        ("EventSharingTransportTests.Run", EventSharingTransportTests.Run),
        ("SharedEventPreferencesStoreTests.Run", SharedEventPreferencesStoreTests.Run),
        ("LocalPrivacyTests.Storage", LocalPrivacyTests.Storage),
        ("LocalPrivacyTests.FailClosed", LocalPrivacyTests.FailClosed),
        ("LocalPrivacyTests.Contract", LocalPrivacyTests.Contract)
    };
    var failed = 0;
    foreach (var check in checks) {
        Console.WriteLine("RUN " + check.Name);
        try {
            await check.Run();
            Console.WriteLine("PASS " + check.Name);
        }
        catch (Exception error) {
            failed++;
            Console.WriteLine("FAIL " + check.Name + ": " + error);
        }
    }
    Console.WriteLine($"SUMMARY event-preferences passed={checks.Length - failed} failed={failed} (groups)");
    return failed == 0 ? 0 : 1;
}
if (args is ["--isolated-storage-helper", var storageHelper, var storageFixture])
{
    await StorageMigrationHelperIntegration.Run(storageHelper, storageFixture);
    return 0;
}
if (args is ["--legacy-entitlements-only"])
{
    await LegacyEntitlementTests.Verify();
    await LegacyPasswordLoginTests.EntitlementLifecycle();
    Console.WriteLine("PASS legacy entitlement transport boundaries");
    return 0;
}
if (args is ["--compatibility-entitlements-only"])
{
    await LegacyEntitlementTests.Verify();
    await LegacyPasswordLoginTests.EntitlementLifecycle();
    await ScmBootstrapProjectsOverlayEntitlements();
    Console.WriteLine("PASS compatibility entitlement authority, original account and expiry boundaries");
    return 0;
}
if (args is ["--overlay-entitlement-refresh-only"])
{
    await OverlayEntitlementRefreshTests.Verify();
    return 0;
}
if (args is ["--gameplay-history-only"])
{
    await GameplayHistoryRuntimeTests.ResetBridgeConfirmation();
    await LegacyPasswordLoginTests.GameplayResetTransport();
    await GameplayHistoryRuntimeTests.ResetRecovery();
    await GameplayHistoryScannerTests.Verify();
    await GameplayHistoryRuntimeTests.OnceOnlyAndMigration();
    await GameplayHistoryRuntimeTests.FailureAndOwnership();
    await GameplayHistoryRuntimeTests.OldSnapshotCompatibility();
    return 0;
}
if (args is ["--storage-migration-only"])
{
    var storageGroups = new (string Name, Func<Task> Run)[] {
        ("Storage top-down ancestors", StorageStartupPreflightTests.AncestorsAreTopDown),
        ("Storage abandon during blocked publish", StorageStartupPreflightTests.AbandonDuringBlockedPublish),
        ("Storage attribute timeout", StorageStartupPreflightTests.AttributeTimeout),
        ("Storage write probe timeout", StorageStartupPreflightTests.WriteProbeTimeout),
        ("Storage recovery locator timeout", StorageStartupPreflightTests.RecoveryLocatorTimeout),
        ("Storage recovery journal timeout", StorageStartupPreflightTests.RecoveryJournalTimeout),
        ("Storage successful startup", StorageStartupPreflightTests.SuccessfulStartup),
        ("HostDataRoot pending", HostDataRootPendingTests.Verify),
        ("Storage destination", StorageMigrationDestinationTests.ValidateWithoutMutation),
        ("Storage verified copy", StorageMigrationDestinationTests.VerifiedCopyPreservesSource),
        ("Storage transaction", StorageMigrationTransactionTests.Verify),
        ("Storage completed recovery", StorageMigrationCompletedRecoveryTests.Verify),
        ("Storage selection", StorageMigrationSelectionTests.Verify),
        ("Storage protocol", StorageMigrationProtocolTests.Verify),
        ("Client restart", ClientRestartTests.Verify),
    };
    var failed = 0;
    foreach (var group in storageGroups)
    {
        try { await group.Run(); Console.WriteLine("PASS " + group.Name); }
        catch (Exception error) { failed++; Console.Error.WriteLine("FAIL " + group.Name + ": " + error); }
    }
    Console.WriteLine($"Storage regression groups: {storageGroups.Length - failed} passed, {failed} failed");
    return failed == 0 ? 0 : 1;
}

if (args is ["--isolated-update-helper", var helperPath, var fixturePath])
{
    await FlutterUpdateHelperIntegration.Run(helperPath, fixturePath);
    Console.WriteLine("PASS isolated helper processes: upgrade receipt and startup-failure rollback");
    return 0;
}

if (args is ["--update-hero-only"])
{
    await FlutterUpdateHeroTests.Verify();
    return 0;
}
if (args is ["--jz-review-only"]) { await InstalledUpdateJzTests.Verify(); return 0; }
if (args is ["--jy-review-only"]) { await InstalledUpdateJyTests.Verify(); return 0; }
if (args is ["--jw-core-only"]) { await InstalledUpdateJwTests.VerifyCore(); return 0; }
if (args is ["--silent-review-regressions"])
{
    var groups = new (string Name, Func<Task> Run)[] {
        ("KA", InstalledUpdateKaTests.Verify), ("JZ", InstalledUpdateJzTests.Verify), ("JY", InstalledUpdateJyTests.Verify), ("JW", InstalledUpdateJwTests.Verify),
        ("preservation-review", UpdatePreservationReviewTests.Verify),
        ("launch-health-review", LaunchHealthReviewTests.Verify),
        ("review", SilentUpdateReviewTests.Verify),
        ("package-failure-storage", () => { SilentUpdateReviewTests.VerifyStorage(); return Task.CompletedTask; }), ("policy", () => SilentUpdateTests.Verify(includeStorage: false)),
        ("S3", InstalledLaunchHealthTests.Verify), ("D1-D2", DeltaUpdateTests.Verify),
        ("patch", InstalledDeltaPatchTests.Verify), ("D3", InstalledUpdateD3Tests.Verify),
        ("S4", SilentUpdateNoticeTests.Verify), ("recovery", InstalledUpdateRecoveryTests.Verify),
        ("transactions", InstalledUpdateTransactionTests.Verify), ("bridge", FlutterUpdateBridgeTests.Verify) };
    var reviewFailures = 0;
    foreach (var (name, run) in groups) {
        try { await run(); Console.WriteLine("PASS review regression " + name); }
        catch (Exception error) { reviewFailures++; Console.WriteLine("FAIL review regression " + name + ": " + error); }
    }
    Console.WriteLine($"Review regression groups: {groups.Length - reviewFailures} passed, {reviewFailures} failed.");
    return reviewFailures == 0 ? 0 : 1;
}
if (args is ["--health-read-sharing-only"]) { await LaunchHealthReviewTests.VerifyReadSharing(); return 0; }
if (args is ["--silent-policy-only"]) { await SilentUpdateTests.Verify(includeStorage: false); return 0; }
if (args is ["--silent-review-only"]) { await SilentUpdateReviewTests.Verify(); return 0; }
if (args is ["--installed-d3-only"]) { await InstalledUpdateD3Tests.Verify(); return 0; }
if (args is ["--delta-updates-only"]) { await DeltaUpdateTests.Verify(); await InstalledDeltaPatchTests.Verify(); await InstalledUpdateD3Tests.Verify(); return 0; }
if (args is ["--s4-updates-only"]) { await SilentUpdateNoticeTests.Verify(); return 0; }
if (args is ["--s3-updates-only"])
{
    await UpdatePreservationReviewTests.Verify();
    await LaunchHealthReviewTests.Verify();
    await InstalledLaunchHealthTests.Verify();
    await SilentUpdateTests.Verify();
    await InstalledUpdateRecoveryTests.Verify();
    await InstalledUpdateTransactionTests.Verify();
    await FlutterUpdateBridgeTests.Verify();
    return 0;
}
if (args is ["--s2-updates-only"])
{
    await SilentUpdateTests.Verify();
    await InstalledUpdateTransactionTests.Verify();
    await FlutterUpdateBridgeTests.Verify();
    return 0;
}
if (args is ["--s1-updates-only"]) return await InstalledUpdateRecoveryTests.VerifyAffected();
if (args is ["--flutter-updates-only"])
{
    await InstalledUpdateRecoveryTests.Verify();
    await InstalledUpdateTransactionTests.VerifyOriginalVersionReinstall();
    await InstalledUpdateTransactionTests.VerifyReinstallRecoveryGuards();
    await InstalledUpdateTransactionTests.Verify();
    await FlutterInstallerUpdateTests.Verify();
    await FlutterUpdateMirrorTests.Verify();
    await FlutterUpdateMirrorTests.MirrorClassificationIsProcessLocal();
    await FlutterInstallerManifestV3Tests.Verify();
    await FlutterServiceNoticeTests.Verify();
    await AutoUpdateBackgroundTests.Verify();
    await FlutterInstallerDownloadTests.Verify();
    await FlutterInstallerDownloadTests.VerifyPreparationDiagnostics();
    await UpdatePrepareCancellationTests.Verify();
    await FlutterUpdateTests.Verify();
    await FlutterUpdateTransactionTests.Verify();
    await FlutterUpdateBridgeTests.Verify();
    Console.WriteLine("PASS Flutter signed manifest, isolated package staging and transport guards");
    return 0;
}

if (args is ["--verify-flutter-update-publisher", var signedFile, var signedVersion, var binaryKind])
{
    if (binaryKind == "installer") await StarBridge.HostRuntime.Updates.FlutterInstallerPublisherVerifier.VerifyAsync(signedFile, signedVersion, CancellationToken.None);
    else if (binaryKind == "binary") await StarBridge.HostRuntime.Updates.FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(signedFile, signedVersion, CancellationToken.None);
    else return 2;
    Console.WriteLine("PASS read-only publisher, timestamp and release-version verification; no executable launched");
    return 0;
}

if (args is ["--account-safety-only"])
{
    await AccountSafetyRequestTests.Verify();
    await AccountSafetyClientTests.Projection();
    await AccountSafetyClientTests.Transport();
    await AccountSafetyClientTests.Submission();
    await NotificationInboxTests.Verify();
    await CompositeBridgeDispatcherTests.RoutesPersonalProfileRequests();
    await AccountLifecycleIsEnabled();
    if (!AccountBridgeRuntime.AdvertisedCapabilities.Contains("accountSafety.read"))
        throw new Exception("Account safety capability missing.");
    Console.WriteLine("PASS Account safety requests, S2 reads, transport and composition");
    return 0;
}

if (args is ["--hangar-cards-only"])
{
    await LocalHangarStoreTests.Verify();
    await LocalHangarBridgeTests.Verify();
    await HangarReaderDispatcherTests.ReadOnlyPreviewMatrix();
    Console.WriteLine("PASS Hangar instance bookmarks, persistence, guarded bridge and reader");
    return 0;
}

if (args is ["--hangar-cloud-only"]) { await HangarCloudSyncTests.Verify(); return 0; }
if (args is ["--hangar-auto-sync-only"])
{
    try
    {
        await LocalHangarBridgeTests.Verify();
        await LocalHangarStoreTests.Verify();
        await HangarReaderDispatcherTests.ReadOnlyPreviewMatrix();
        await HangarAutoSyncIntegrationTests.Verify();
        await HangarAutoSyncTests.Verify();
        await HangarCloudSyncTests.Verify();
        await CommunityHangarSharingClientTests.Verify();
        Console.WriteLine("PASS Local hangar automatic publication lifecycle");
        return 0;
    }
    catch (Exception error) { Console.Error.WriteLine("FAIL Hangar auto sync: " + error); return 1; }
}

if (args is ["--hangar-review-only"])
{
    await HangarReaderDispatcherTests.ReadOnlyPreviewMatrix();
    Console.WriteLine("PASS Hangar ship-only extraction and read-only isolation");
    return 0;
}

if (args is ["--probe-wpf-ships", "--production-relay-read-only"])
    return await WpfCommunityShipsProbe.Run();

if (args is ["--probe-hangar-sharing", "--production-relay-read-only"])
    return await HangarSharingReadProbe.Run();

if (args is ["--probe-community-sharing", "--production-relay-read-only"])
    return await CommunitySharingReadProbe.Run();

if (args is ["--probe-wpf-community-contract", "--production-relay-read-only"])
{
    return await WpfCommunityContractProbe.Run();
}

if (args is ["--desktop-notifications-only"])
{
    await CommunityNotificationAudioTests.Run();
    await PlayerActivitySourcesTests.Verify();
    await RoomAudioTests.Run();
    await CommunityNotificationTests.Run();
    await CommunityNotificationDeliveryTests.Run();
    await NotificationPolicyBridgeTests.Run();
    await DirectMessageNotificationObserverTests.Run();
    await DirectMessageDesktopTests.Run();
    await DirectMessageReadTests.NotificationMetadata();
    await DirectMessageReadTests.Paging();
    await DirectMessageReadTests.Guards();
    await CompositeBridgeDispatcherTests.ObservesDirectMessages();
    await DesktopNotificationTests.Run();
    Console.WriteLine("PASS Desktop notification tickets and shared sink isolation");
    return 0;
}

if (args is ["--realtime-client-only"]) { await RealtimeClientRecoveryTests.Verify(); return 0; }
if (args is ["--scm-realtime-only", "--in-memory"])
{
    await ScmRegionalRoutePreservesStableEnvironment();
    await ScmRealtimeLifecycleTests.VerifyStartup();
    await IdleHeartbeatTests.DeadlineAndSubscriptionWake();
    await IdleHeartbeatTests.AcknowledgementTimeout();
    Console.WriteLine("PASS SCM realtime routes, startup and heartbeats (4 groups, no loopback listener)");
    return 0;
}
if (args is ["--scm-realtime-only"])
{
    await ScmRealtimeLifecycleTests.Verify();
    return 0;
}
if (args is ["--vault-concurrency-only"]) { await WindowsTokenVaultConcurrencyTests.Verify(); return 0; }
if (args is ["--store-file-commit-only"]) { await StoreFileCommitTests.Verify(); return 0; }

if (args is ["--session-probe-only"])
{
    await ScmSessionProbeTests.Verify();
    return 0;
}

if (args is ["--account-read-timing-only"])
{
    await AccountDispatchConcurrencyTests.ReadTiming();
    return 0;
}

if (args is ["--session-probe-disabled-only"])
{
    await ScmSessionProbeTests.VerifyDisabled();
    return 0;
}

if (args is ["--manual-presence-only"])
{
    await ScmRealtimeLifecycleTests.Verify();
    await AccountLifecycleIsEnabled();
    await CompositeBridgeDispatcherTests.RoutesPersonalProfileRequests();
    await ManualPresenceIntegrationTests.Verify();
    Console.WriteLine("PASS Manual presence routing and integrated publication");
    return 0;
}

if (args is ["--sharing-queue-probe-only"])
{
    await AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh();
    await LegacyPasswordLoginTests.SharingQueueProbe();
    Console.WriteLine("PASS sharing queue isolation");
    return 0;
}
if (args is ["--game-id-settings-only"])
{
    await GameIdSettingsTests.Run();
    await LegacyPasswordLoginTests.ScmHandlePrivacy();
    Console.WriteLine("PASS game ID settings transport guards legacy servers, lost receipts and account changes");
    return 0;
}
if (args is ["--location-confidence-hidden-only"])
{
    try
    {
        await PrivacyPublicationTests.Projection();
        await PartyRoomReaderTests.Projection();
        Console.WriteLine("PASS confidence-hidden location reason preserves privacy boundaries");
        return 0;
    }
    catch (Exception exception)
    {
        Console.Error.WriteLine("FAIL confidence-hidden location reason: " + exception.Message);
        return 1;
    }
}
if (args is ["--community-sharing-only"])
{
    await CommunitySharingTests.Verify();
    Console.WriteLine("PASS Community sharing failure isolation");
    return 0;
}
if (args is ["--presence-recovery-only"])
{
    await PrivacyPublicationRecoveryTests.ServerAndSessionRecovery();
    await PrivacyPublicationRecoveryTests.SessionAndFailureBoundaries();
    await SharingStatusDetailTests.Run();
    await PrivacyPublicationRecoveryTests.AutomaticTimerRecovery();
    await PrivacyPublicationRecoveryTests.RevokedConsentRestart();
    await GameLogRuntimeTests.PublicationWake();
    await PresenceChangeWakesFriendPublication();
    await PrivacyPublicationRecoveryTests.SilentHeartbeat();
    await FriendSharingPublicationTests.Verify();
    await FriendSharingRuntimeTests.Run();
    await CommunitySharingTests.Verify();
    await PrivacyPublicationRecoveryTests.Restart();
    await PrivacyConsentTests.Verify();
    await PrivacyPublicationRecoveryTests.TransientDisconnect();
    await PrivacyPublicationRecoveryTests.Guards();
    await PrivacyPublicationTests.Projection();
    await PrivacyPublicationTests.Lifecycle();
    await PrivacyPublicationTests.Ordering();
    await PrivacyPublicationTests.FailClosed();
    await PrivacyPublicationTests.Wire();
    Console.WriteLine("PASS Presence recovers without manual apply");
    return 0;
}
if (args is ["--sharing-status-only"])
{
    await SharingStatusDetailTests.Run();
    Console.WriteLine("PASS sharing status detail and recovery contract");
    return 0;
}

if (args is ["--player-activity-sources-only"])
{
    await PlayerActivitySourcesTests.Verify();
    await CommunityWpfS2Tests.Verify();
    await LegacyPasswordLoginTests.VerifyPlayerActivity();
    Console.WriteLine("PASS Player activity complete-source, privacy, ordering and account gates");
    return 0;
}

if (args is ["--player-activity-transition-reliability-only"])
{
    await PlayerActivityTransitionReliabilityTests.Run();
    await PlayerActivityPolicyTests.Run();
    await PlayerActivityGroupTests.Run();
    await PlayerActivityOfficialFleetTests.Run();
    Console.WriteLine("PASS Player activity transitions and audience policy gates");
    return 0;
}

if (args is ["--communities-only"])
{
    try
    {
        await CommunityClientTests.Verify();
        await HangarAutoSyncTests.Verify();
        await HangarAutoSyncIntegrationTests.Verify();
        await PlayerActivitySourcesTests.Verify();
        await CommunityWpfS2Tests.Verify();
        await CommunityWpfS2DiscoveryTests.Verify();
        await CommunityWpfS2CommunicationTests.Verify();
        await CommunityWpfS2WriteTests.Verify();
        await CommunityWpfS2ShipTests.Verify();
        await CommunityWpfS2AdmissionTests.Verify();
        await CommunityWpfS2InviteTests.Verify();
        await CommunityWpfS2LeaveTests.Verify();
        await CommunityCreationClientTests.Verify();
        await CommunityRelayRefusalTests.Verify();
        await CommunityWpfS2CreationTests.Verify();
        await CommunityWpfS2InvitationSendTests.Verify();
        await CommunityWpfS2ProfileTests.Verify();
        await CommunityWpfS2ManagementTests.Verify();
        await CommunityWpfS2GovernanceTests.Verify();
        await CommunityWorkspaceClientTests.Verify();
        await CommunityLogsClientTests.Verify();
        await CommunityDisbandClientTests.Verify();
        await CommunityChatClientTests.Verify();
        await CommunityAnnouncementsClientTests.Verify();
        await CommunityShipsClientTests.Verify();
        await CommunityAnnouncementWriteClientTests.Verify();
        await CommunityChatSendTests.Verify();
        await CommunityProfileClientTests.Verify();
        await CommunityHangarSharingClientTests.Verify();
        await CommunityRolesClientTests.Verify();
        await CommunityMemberRoleClientTests.Verify();
        await CommunityMemberRemovalClientTests.Verify();
        await CommunityOwnershipTransferClientTests.Verify();
        await CommunityOwnershipTransferClientTests.VerifyExit();
        await CommunityInviteClientTests.Verify();
        await CommunityAdmissionsClientTests.Verify();
        await CommunityAdmissionCommandTests.Verify();
        await CommunityInvitationGenerationTests.Verify();
        await CommunityInvitationDeliveryTests.Verify();
        await InvitationSendWorkflowTests.Verify();
        await InvitationAccountBridgeTests.Verify();
        await CompositeBridgeDispatcherTests.RoutesCommunityRequests();
        await CommunityLogoBridgeTests.Verify();
        Console.WriteLine("PASS Communities bounded reads and scoped membership commands");
        return 0;
    }
    catch (Exception exception)
    {
        Console.Error.WriteLine($"FAIL Communities regression: {exception}");
        return 1;
    }
}

if (args.Length == 2 && args[0] == "--java-personal-profile-wire")
{
    return await JavaPersonalProfileWireCheck.RunAsync(args[1]);
}
if (args.Length == 1 && args[0] == "--hangar-sandbox-probe")
{
    await HangarSandboxTests.LiveProbe();
    return 0;
}
if (args.Length == 1 && args[0] == "--hangar-locked-scan")
{
    await HangarLockedScanTests.Verify();
    return 0;
}
if (args.Length == 1 && args[0] == "--hangar-ship-presentation")
{
    await HangarShipNameTests.Verify();
    await HangarShipNameTests.FullRsiTitles();
    return 0;
}
if (args.Length == 2 && args[0] == "--hangar-reader-probe")
{
    return await HangarIdentityGuardTests.RunNativeProbe(args[1]);
}
if (args.Length == 2 && args[0] is "--hangar-interaction-probe" or "--hangar-interaction-window")
{
    return await HangarInteractionProbe.RunAsync(args[1], args[0] == "--hangar-interaction-window");
}
if (args.Length == 2 && args[0] == "--hangar-catalog-bundle")
{
    HangarCatalogTests.Bundle(args[1]);
    return 0;
}
if (args is ["--idle-wakeups-only"]) args = ["--filter", "Idle wakeups:"];
if (args is ["--journal-only"]) args = ["--filter", "Journal read:"];
if (args is ["--vehicle-destroyed-owner-only"]) args = ["--filter", "Local detailed records match a destroyed vehicle owner"];
var tests = new (string Name, Func<Task> Test)[]
{
    LoginDiagnosticsTests.Cases[0],
    LoginDiagnosticsTests.Cases[1],
    LoginDiagnosticsTests.Cases[2],
    LoginDiagnosticsTests.Cases[3],
    LoginDiagnosticsTests.Cases[4],
    LoginDiagnosticsTests.Cases[5],
    LoginDiagnosticsTests.Cases[6],
    LoginDiagnosticsTests.Cases[7],
    ("CX0742 relogin owner recovery", ReloginOwnerTests.Run),
    ("Composite Host Flutter request inventory stays current", FlutterRequestRoutingTests.InventoryIsCurrent),
    ("Composite Host profile zone mapping", CompositeBridgeDispatcherTests.MapsProfileZone),
    ("Composite Host profile zone request", CompositeBridgeDispatcherTests.ReadsLocalZone),
    ("Composite Host official status parsing", OfficialStatusTests.Parse),
    ("Composite Host official status cache and failure", OfficialStatusTests.CacheAndFailure),
    ("Composite Host official status fixed link", OfficialStatusTests.StatusLink),
    ("Composite Host home news validation and projection", HomeNewsTests.Projection),
    ("Composite Host home news editions and links", HomeNewsTests.Editions),
    ("Composite Host home news admission and sources", HomeNewsTests.Admission),
    ("Composite Host routes home news requests", CompositeBridgeDispatcherTests.RoutesHomeNews),
    ("Composite Host routes every Flutter request", FlutterRequestRoutingTests.EveryRequestHasAnOwner),
    ("Composite Host routes local records requests", CompositeBridgeDispatcherTests.RoutesLocalRecordsRequests),
    ("Composite Host local records reaches the real account runtime and preserves retirement", CompositeBridgeDispatcherTests.LocalRecordsReachesAccountRuntime),
    ("Composite Host routes hangar image requests", CompositeBridgeDispatcherTests.RoutesHangarImageRequests),
    ("Journal read: states and request validation", JournalReadTests.States),
    ("Journal read: monthly projection and read-only storage", JournalReadTests.Month),
    ("Journal read: cross-month highlights and legacy coverage", JournalReadTests.Highlights),
    ("Journal read: account isolation and generation change", JournalReadTests.Isolation),
    ("Journal read: ordering and output limits", JournalReadTests.Limits),
    ("Journal read: exact location artwork", JournalReadTests.PlaceArt),
    ("Local detailed records ship days accumulate models and deduplicate", LocalDetailedGameplayRecordsTests.ShipDayAccumulation),
    ("Local detailed records ship days split midnight", LocalDetailedGameplayRecordsTests.ShipDayMidnight),
    ("Local detailed records ship days preserve legacy coverage", LocalDetailedGameplayRecordsTests.ShipDayLegacyCoverage),
    ("Local detailed records ship days survive rollback conservatively", LocalDetailedGameplayRecordsTests.ShipDayRollback),
    ("Local detailed records ship days import verified history", LocalDetailedGameplayRecordsTests.ShipDayHistory),
    ("Local detailed records ship days retain and isolate data", LocalDetailedGameplayRecordsTests.ShipDayRetentionIsolation),
    ("CX-074 H8 Event pruned last grant closes publication and blocks defaults", LocalPrivacyPublicationGuardTests.EventPrunedLastGrantClosesPublication),
    ("CONSENT-STATE #26 events basis H1 split writes", EventSharingBasisTests.H1),
    ("CONSENT-STATE #28 events basis H2 legacy downgrade", EventSharingBasisTests.H2),
    ("CONSENT-STATE #28 events basis H3 no other downgrade", EventSharingBasisTests.H3),
    ("CONSENT-STATE #28 events basis H4 widening never downgrades", EventSharingBasisTests.H4),
    ("CONSENT-STATE #28 events basis H5 authoritative reduction downgrades", EventSharingBasisTests.H5),
    ("CONSENT-STATE #28 events basis H6 defaults carry zero basis", EventSharingBasisTests.H6),
    ("CONSENT-STATE #28 events basis H7 uncertain snapshot never downgrades", EventSharingBasisTests.H7),
    ("Idle wakeups: historical log does not reopen", IdleWakeupTests.HistoricalLogDoesNotReopen),
    ("Idle wakeups: pending files do not reparse", IdleWakeupTests.PendingFilesDoNotReparse),
    ("Idle wakeups: privacy round reads one snapshot", IdleWakeupTests.PrivacyRoundReadsOneSnapshot),
    ("Idle wakeups: unpinned hangar has no timer", IdleHostDemandTests.HangarUnpinnedHasNoTimer),
    ("Idle wakeups: empty wallpaper queue has no timer", IdleHostDemandTests.EmptyWallpaperQueueHasNoTimer),
    ("RTDIAG timeout and cancellation timing", RealtimeDiagnosticTests.Timing),
    ("RTDIAG ticket HTTP handshake and TLS", RealtimeDiagnosticTests.Http),
    ("RTDIAG socket causes close frames and redaction", RealtimeDiagnosticTests.Transport),
    ("RTDIAG sliding limit and suppression summary", RealtimeDiagnosticTests.Rate),
    ("RTDIAG first recovery ACK and downtime", RealtimeDiagnosticTests.Recovery),
    ("RTHINT path zone and failure matrix", RealtimeTakeoverTests.Conditions),
    ("RTHINT rolling recovery and notifications", RealtimeTakeoverTests.Recovery),
    ("RTHINT route reselection clears history", RealtimeTakeoverTests.Reselect),
    ("RTHINT idle has no timer", RealtimeTakeoverTests.Idle),
    ("ROOMLEASE legacy disconnect, recovery and cadence", SharingReviewRegressionTests.LegacyRoomLease),
    ("ROOMLEASE CoreSpaces disconnect, recovery and cadence", CoreSpacesTests.CoreRoomLease),
    ("ROOMLEASE invisible and paused stay blocked", SharingReviewRegressionTests.RoomLeasePrivacy),
    ("RT4000GRACE Recovery", SharingReviewRegressionTests.RenewalRecovery),
    ("RT4000GRACE Expiry", SharingReviewRegressionTests.RenewalExpiry),
    ("RT4000GRACE Transient", SharingReviewRegressionTests.RenewalTransient),
    ("RT4000GRACE OtherClose", SharingReviewRegressionTests.RenewalOtherClose),
    ("RT4000GRACE Refusal(401)", () => SharingReviewRegressionTests.RenewalRefusal(401)),
    ("RT4000GRACE Refusal(403)", () => SharingReviewRegressionTests.RenewalRefusal(403)),
    ("RT4000GRACE Retire(invisible)", () => SharingReviewRegressionTests.RenewalRetire("invisible")),
    ("RT4000GRACE Retire(offline)", () => SharingReviewRegressionTests.RenewalRetire("offline")),
    ("RT4000GRACE Retire(logout)", () => SharingReviewRegressionTests.RenewalRetire("logout")),
    ("RT4000GRACE Retire(force)", () => SharingReviewRegressionTests.RenewalRetire("force")),
    ("RT4000GRACE Retire(switch)", () => SharingReviewRegressionTests.RenewalRetire("switch")),
    ("RTGRACE display expiry and immediate withdrawal", SharingReviewRegressionTests.GraceExpiry),
    ("RTGRACE only reads use display fallback", SharingReviewRegressionTests.GraceReadOnly),
    ("RTGRACE same ACK cancels grace", SharingReviewRegressionTests.GraceRecovery),
    ("RTGRACE invisible and explicit clear", SharingReviewRegressionTests.GraceInvisible),
    ("RTGRACE switch logout and force logout", SharingReviewRegressionTests.GraceRetirement),
    ("RTGRACE ACK at 14.9 seconds", RealtimeGraceHeartbeatTests.LateAck),
    ("RTGRACE missing ACK at 15 seconds", IdleHeartbeatTests.AcknowledgementTimeout),
    ("RTGRACE blocked send at 15 seconds", RealtimeGraceHeartbeatTests.BlockedSend),
    ("Idle wakeups: heartbeat deadline and subscription wake", IdleHeartbeatTests.DeadlineAndSubscriptionWake),
    ("Idle wakeups: heartbeat acknowledgement timeout at 15 seconds", IdleHeartbeatTests.AcknowledgementTimeout),
    ("Idle wakeups: pending module batch does not poll", IdleModuleBatchTests.PendingBatchDoesNotPoll),
    ("Idle wakeups: rejected module retries are bounded", IdleModuleBatchTests.RepeatedDenialIsBounded),
    ("Idle wakeups: invalid module retries are bounded", IdleModuleBatchTests.RepeatedInvalidDataIsBounded),
    ("Global quiet: Peek leaves the delivery summary unchanged", GlobalQuietDeliveryTests.PeekDoesNotCount),
    ("Global quiet: desktop fallback suppresses unguarded cards", GlobalQuietDeliveryTests.DesktopFallback),
    ("Global quiet: startup hint does not replay", GlobalQuietDeliveryTests.StartupHintDoesNotReplay),
    ("Global quiet: continuous play pauses across boundaries", GlobalQuietDeliveryTests.ContinuousPlayPause),
    ("Global quiet: automatic audio is silent while preview plays", GlobalQuietDeliveryTests.AudioAndPreview),
    ("Global quiet: friend and trade reminders are consumed once", GlobalQuietDeliveryTests.FriendAndTradeDoNotReplay),
    ("Global quiet: direct and room delivery are consumed and the unread badge is restored", GlobalQuietDeliveryTests.DirectRoomAndUnread),
    ("Global quiet: rally exception preserves banner and hotkeys", GlobalQuietDeliveryTests.RallyException),
    ("Global quiet: stale rally never enters the new session summary", GlobalQuietDeliveryTests.StaleRallyDoesNotEnterNewSessionSummary),
    ("Global quiet: deferred audio does not replay after quiet", GlobalQuietDeliveryTests.DeferredAudioDoesNotReplayAfterQuiet),
    ("Global quiet: queued overlay chat does not replay after quiet", GlobalQuietDeliveryTests.QueuedOverlayChatDoesNotReplayAfterQuiet),
    ("Global quiet: continuous play excludes no quiet time before game start", GlobalQuietDeliveryTests.ContinuousPlayDoesNotExcludeQuietBeforeGameStart),
    ("Global quiet: business cards are held at source", GlobalQuietDeliveryTests.BusinessCards),
    ("Global quiet: presence keeps its baseline through suppression", GlobalQuietDeliveryTests.PresenceKeepsItsBaseline),
    ("Global quiet: achievement receipts are consumed and counted once", GlobalQuietDeliveryTests.AchievementReceiptsAreConsumed),
    ("CX-0743 achievement reminder defaults, partial saves and reopen", GlobalQuietDeliveryTests.AchievementPreferences),
    ("CX-0743 achievement and event reminder rollback", GlobalQuietDeliveryTests.AchievementPreferenceRollback),
    ("CX-0743 achievement reminder delivery, backlog, SCM summary and mute", GlobalQuietDeliveryTests.AchievementReminderDelivery),
    ("Global quiet: shared activity consumes suppressed entries", GlobalQuietDeliveryTests.SharedActivityDoesNotReplay),
    ("Global quiet: evaluate schedules and boundaries", GlobalQuietTests.Evaluate),
    ("Global quiet: validate and save operations", GlobalQuietTests.Operations),
    ("Global quiet: persist and reload device state", GlobalQuietTests.Store),
    ("Global quiet: refresh on timer and wall-clock reads", GlobalQuietTests.Runtime),
    ("Global quiet: admit every notification kind", GlobalQuietTests.Admission),
    ("Global quiet: P3 deliver the held summary and consume its activation", GlobalQuietTests.Summary),
    ("Global quiet: dispatch device bridge requests and events", GlobalQuietTests.Bridge),
    ("Global quiet: P1-1 skip overlapping occurrences", GlobalQuietTests.OverlappingOccurrences),
    ("Global quiet: P1-2 isolate account summaries", GlobalQuietTests.AccountSummaryIsolation),
    ("Global quiet: P2-1 close a period across a sleep gap", GlobalQuietTests.SleepAcrossScheduleGap),
    ("Global quiet: P2-3 retain a queued summary across fullscreen", GlobalQuietTests.QueuedSummarySurvivesFullscreen),
    ("Global quiet: P2-5 stop callbacks during disposal", GlobalQuietTests.DisposeDuringChanged),
    ("Global quiet: P3 admit directly after a wall-clock jump", GlobalQuietTests.AdmitRefreshesWallClock),
    ("Global quiet: P3 advertise DND in NativeHost", GlobalQuietTests.NativeHostCapabilities),
    ("Global quiet: switched summaries never call Show", GlobalQuietTests.SummarySwitchBeforeShow),
    ("Global quiet: current summary shows once", GlobalQuietTests.CurrentSummaryShowsOnce),
    ("Global quiet: account switch clears the visible summary", GlobalQuietTests.VisibleSummaryClearedOnAccountSwitch),
    ("Present malformed restricted sample fails JSON parsing", RestrictedSamplesTests.MalformedSampleFails),
    ("TOKEN-BACKOFF 404AndConcurrency", AccountSessionRestoreTests.Backoff404AndConcurrency),
    ("TOKEN-BACKOFF DoublingAndCap", AccountSessionRestoreTests.BackoffDoublingAndCap),
    ("TOKEN-BACKOFF JitterBounds", AccountSessionRestoreTests.BackoffJitterBounds),
    ("TOKEN-BACKOFF SuccessResets", AccountSessionRestoreTests.BackoffSuccessResets),
    ("TOKEN-BACKOFF InvalidGrantResets", AccountSessionRestoreTests.BackoffInvalidGrantResets),
    ("TOKEN-BACKOFF TransportAndTimeout", AccountSessionRestoreTests.BackoffTransportAndTimeout),
    ("TOKEN-BACKOFF IdentityReusesRotation", AccountSessionRestoreTests.BackoffIdentityReusesRotation),
    ("TOKEN-BACKOFF SwitchAndLogoutReset", AccountSessionRestoreTests.BackoffSwitchAndLogoutReset),
    ("TOKEN-BACKOFF HostProjection", AccountSessionRestoreTests.BackoffHostProjection),
    ("TOKEN-BACKOFF Bootstrap", AccountSessionRestoreTests.BackoffBootstrap),
    ("TOKEN-BACKOFF DeviceStatus", AccountSessionRestoreTests.BackoffDeviceStatus),
    ("CX-ROWS20 0.7.2.1 compatibility and local rows extension", OverlayRowsCompatibilityTests.Run),
    ("CX-LAST-ONLINE-073 negotiated days and legacy compatibility", LastOnlineDaysTests.Run),
    ("CX-POLL-NAV-F2 leave during G1 stops following requests and member return", OfficialFleetNavigationTests.LeaveDuringG1),
    ("CX-POLL-NAV-F2 leave during self identity rejects final member return", OfficialFleetNavigationTests.LeaveDuringSelf),
    ("CX-POLL-NAV-F2 runtime and activity revocation stops reads and final hints", OfficialFleetNavigationTests.LeaveDuringRuntimeAndWait),
    ("CX-POLL-NAV-F2 equivalent TTL refresh survives G1 self relay and activity stages", OfficialFleetNavigationTests.EquivalentRefreshAtLaterStages),
    ("CX-POLL-NAV-F2 revoked 401 cannot refresh or retry later requests", OfficialFleetNavigationTests.RevokedAuthenticationDoesNotRefresh),
    ("CX-POLL-NAV-F1 cached source cannot restore announcement or overlay membership", OfficialFleetNavigationTests.ObservationOrder),
    ("0.7.4 main fleet activity source: whole-fleet reads only, viewer excluded, opaque keys", OfficialFleetNavigationTests.MainFleetActivitySource),
    ("CX-POLL-NAV-F1 bootstrap response keeps its actual session version", OfficialFleetNavigationTests.BootstrapSessionRotation),
    ("CX-POLL-NAV-F1 equivalent TTL refresh preserves in-flight public page", OfficialFleetNavigationTests.EquivalentRefresh),
    ("CX-POLL-NAV-F1 failed old read only clears its own navigation entry", OfficialFleetNavigationTests.FailureOwnsOnlyItsEntry),
    ("CX-POLL-NAV-F1 same source observation allows pending bootstrap without caching it", OfficialFleetNavigationTests.SameSourceObservationDuringBootstrap),
    ("CX-POLL-NAV-F1 real 401 refresh and reauthorization preserve owner fences", OfficialFleetNavigationTests.UnauthorizedRefreshAndReauthorization),
    ("CX-POLL-NAV-F1 activity waits refresh G1 and preserve replacement owner", OfficialFleetNavigationTests.ActivityWaitRefreshAndOwner),
    ("CX-POLL-MEMBER-NAV one-hour navigation read budget", OfficialFleetNavigationTests.Hour),
    ("CX-POLL-MEMBER-NAV account generation session fleet retirement boundaries", OfficialFleetNavigationTests.Boundaries),
    ("CX-POLL-MEMBER-NAV only authority failures invalidate navigation", OfficialFleetNavigationTests.Failures),
    ("CX-POLL-MEMBER-NAV equivalent refresh cannot shield an explicit revocation", OfficialFleetNavigationTests.EquivalentRefreshCannotShieldRevocation),
    ("Fleet runtime waits keep a concurrent member read on transient failure", OfficialFleetNavigationTests.TransientWaitKeepsMemberRead),
    ("Fleet visitor targets follow navigation revocation", OfficialFleetNavigationTests.ProfileTargetFollowsNavigation),
    ("CX-POLL-MEMBER-NAV TTL expiry and refresh boundaries", OfficialFleetNavigationTests.Lifetime),
    ("CX-POLL-MEMBER-NAV runtime one-hour independent authorization", OfficialFleetNavigationTests.RuntimeHour),
    ("CX-POLL-MEMBER-NAV notification overlay and concurrent invalidation", OfficialFleetNavigationTests.NotificationsAndRaces),
    ("CX-POLL-MEMBER-NAV self lookup and final G1 deadlines stay independent", OfficialFleetNavigationTests.AuthorizationIsNotCached),
    ("Manual updates use current terms independently of device mode", UpdateTermsAdmissionTests.Run),
    ("SCM game identity bridge, session and participant enrollment", GameIdentityBridgeTests.Run),
    ("Visitor fleet affiliation status and old-server compatibility", VisitorFleetAffiliationTests.Run),
    ("Official sharing defaults require explicit choice and preserve fail-closed storage", OfficialSharingDefaultsTests.Run),
    ("CX78 game process observations", HostIdleTests.Processes),
    ("CX78 account diagnostic aggregation", HostIdleTests.Diagnostics),
    ("SCM inbox push acknowledgements and reconnect", NotificationInboxPushTests.Run),
    ("SCM messages merge into notification inbox with isolated leases", NotificationInboxScmMessagesTests.Run),
    ("BUILD128 friend identity failure is row-local and release diagnostics are redacted", FriendsReadProbeTests.VerifyBuild128),
    ("BUILD128 FIX3 all transient friend identities still recheck relationships", FriendsReadProbeTests.Build128Fix3AllIdentitiesTransient),
    ("Current projection diagnostics are bounded and private", AccountDispatchConcurrencyTests.CurrentDiagnostics),
    ("PIPE OVERFLOW event queue retires only the current connection", PipeOverflowTests.EventOverflowReconnect),
    ("PIPE OVERFLOW server cancellation closes the active connection", PipeOverflowTests.ServerCancellation),
    ("One failing bridge request answers alone and keeps the pipe session", PipeRequestGuardTests.Run),
    ("Trading hall trader references read a visitor page without exposing an identity", async () => { if (await MarketTraderProfileTests.Run() != 0) throw new InvalidOperationException("market trader profile failed"); }),
    ("D566 market profile refs for hall trade patches", MarketTraderProfileTests.HallTradeReferences),
    ("D566 hall blocked counterparty gets no profile ref", MarketTraderProfileTests.HallBlockedCounterpartyReference),
    ("D566 market profile refs for trade chat conversations", MarketTraderProfileTests.ChatConversationReferences),
    ("D566 activity profile refs for native fleet authors", OrganizationActivitiesBridgeTests.NativeActivityProfileReferencesAsync),
    ("D566 activity profile refs are absent on the relay", OrganizationActivitiesBridgeTests.RelayActivityProfileReferencesAsync),
    ("D566 activity read source native", OrganizationActivitiesBridgeTests.NativeActivityReadSourceAsync),
    ("D566 activity read source relay", OrganizationActivitiesBridgeTests.RelayActivityReadSourceAsync),
    ("D566 oversized activity read keeps pipe open", OrganizationActivitiesBridgeTests.OversizedActivityReadKeepsPipeOpenAsync),
    ("D566 oversized activity write refresh keeps pipe open", OrganizationActivitiesBridgeTests.OversizedActivityWriteRefreshKeepsPipeOpenAsync),
    ("Marketplace write wire contracts and failure matrix", MarketplaceWriteTests.Run),
    ("Trade profile privacy, merge, permissions and authoritative read-back", TradeProfileTests.Run),
    ("Composed Native Host routes every marketplace request to the account owner", CompositeBridgeDispatcherTests.RoutesMarketplaceRequests),
    ("Profile writes reuse refreshable daily login without temporary grants", ProfileWriteSessionTests.Run),
    ("Browser launch failure publishes ephemeral link and keeps callback waiting", AuthorizationScopeUpgradeTests.BrowserFallbackWaitsAndClears),
    ("Browser fallback listener exceptions preserve login and sibling deliveries", AuthorizationScopeUpgradeTests.BrowserFallbackListenerExceptions),
    ("Account preference network failure is retryable and preserves cache", AccountPreferenceActionTests.NetworkSaveFailureKeepsCacheAndCanRetry),
    ("Loopback missing code keeps waiting", LoopbackCallbackListenerTests.MissingCodeBeforeCallback),
    ("Loopback wrong-state code is rejected", LoopbackCallbackListenerTests.WrongStateCodeBeforeCallback),
    ("Loopback HEAD keeps waiting", LoopbackCallbackListenerTests.HeadBeforeCallback),
    ("Loopback missing state keeps waiting", LoopbackCallbackListenerTests.MissingStateBeforeCallback),
    ("Loopback response failures preserve cancellation", LoopbackCallbackListenerTests.ResponseWriteFailures),
    ("Loopback disconnected wrong state keeps waiting", LoopbackCallbackListenerTests.DisconnectedWrongState),
    ("Loopback disconnected success keeps code", LoopbackCallbackListenerTests.DisconnectedSuccess),
    ("Identity link HTTP 400 maps to expired", OAuthCallbackFailureTests.ExpiredIdentityLink),
    ("Identity link denied maps to cancelled", OAuthCallbackFailureTests.DeniedIdentityLink),
    ("Compatibility provision HTTP 400 maps to expired", OAuthCallbackFailureTests.ExpiredProvision),
    ("Compatibility provision denied maps to cancelled", OAuthCallbackFailureTests.DeniedProvision),
    ("Automatic route transport schedules restart", OAuthCallbackFailureTests.AutomaticTransport),
    ("Token 502 schedules restart", OAuthCallbackFailureTests.TokenBadGateway),
    ("Overseas transport keeps route hint", OAuthCallbackFailureTests.OverseasTransport),
    ("Automatic route me timeout keeps timeout", OAuthCallbackFailureTests.AutomaticTimeout),
    ("Proxy statuses schedule restart", OAuthCallbackFailureTests.ProxyStatuses),
    ("OAuth me transport retries once and signs in", OAuthCallbackFailureTests.MeTransportRecovers),
    ("OAuth me second 502 schedules restart", OAuthCallbackFailureTests.MeBadGatewayTwice),
    ("OAuth me 502 sends one request on restore and two on login", AccountSessionRestoreTests.Me502RetriesOnlyDuringLogin),
    ("OAuth me TimeoutException does not retry", OAuthCallbackFailureTests.MeTimeoutNoRetry),
    ("OAuth exchange retries refused connection", OAuthCallbackFailureTests.ExchangeRefusedRecovers),
    ("OAuth exchange retries TLS handshake failure", OAuthCallbackFailureTests.ExchangeHandshakeRecovers),
    ("OAuth exchange never retries after response headers", OAuthCallbackFailureTests.ExchangeResponseInterrupted),
    ("OAuth exchange never replays reset or written requests", OAuthCallbackFailureTests.ExchangeUncertainNoRetry),
    ("OAuth retries device registration during login but not the subsequent status check", OAuthCallbackFailureTests.OnlyLoginDeviceRegistrationRetries),
    ("Server forbidden and protocol failures unchanged", OAuthCallbackFailureTests.ServerFailuresUnchanged),
    ("OAuth other token HTTP 400 failures stay unchanged", OAuthCallbackFailureTests.OtherTokenBadRequests),
    ("OAuth incomplete then callback HEAD maps to timeout", OAuthCallbackFailureTests.IncompleteThenHead),
    ("OAuth incomplete then other path stays incomplete", OAuthCallbackFailureTests.IncompleteThenOtherPath),
    ("OAuth invalid_grant HTTP 400 maps to expired login", OAuthCallbackFailureTests.ExpiredLogin),
    ("OAuth expired exception preserves HTTP status", OAuthCallbackFailureTests.ExpiredStatusCode),
    ("OAuth incomplete callback timeout", OAuthCallbackFailureTests.IncompleteTimeout),
    ("OAuth incomplete result maps to incomplete login", OAuthCallbackFailureTests.IncompleteLogin),
    ("OAuth denied result maps to cancelled login", OAuthCallbackFailureTests.DeniedLogin),
    ("OAuth empty callback timeout stays cancelled", OAuthCallbackFailureTests.EmptyTimeout),
    ("OAuth caller cancellation stays cancelled", OAuthCallbackFailureTests.CallerCancellation),
    ("OAuth route domestic reset after retry selects overseas", OAuthLoginRouteTests.Reset),
    ("OAuth route 403 challenge selects overseas", OAuthLoginRouteTests.Challenge),
    ("OAuth route 200 HTML selects overseas", OAuthLoginRouteTests.Html),
    ("OAuth route domestic DNS miss skips retry", OAuthLoginRouteTests.Dns),
    ("OAuth route domestic DNS no data skips retry", OAuthLoginRouteTests.NoData),
    ("OAuth route token HTML selects overseas", OAuthLoginRouteTests.TokenHtml),
    ("OAuth route device 403 HTML selects overseas", OAuthLoginRouteTests.DeviceHtml),
    ("OAuth route overseas failure selects domestic", OAuthLoginRouteTests.Reverse),
    ("OAuth route second failure reports interrupted", OAuthLoginRouteTests.BothUnavailable),
    ("OAuth route manual domestic stays fixed", OAuthLoginRouteTests.ManualDomestic),
    ("OAuth route timeouts keep current endpoints", OAuthLoginRouteTests.Timeout),
    ("OAuth route success cancels pending switch", OAuthLoginRouteTests.SuccessClears),
    ("OAuth route failed persistence does not promise restart", OAuthLoginRouteTests.WriteFailure),
    ("Local mode permits SCM route settings", ScmRouteStateTests.LocalModeRoutes),
    ("Local cold startup permits SCM route settings and blocks account.getCurrent", ScmRouteStateTests.LocalColdStartRoutes),
    ("First-use candidate permits SCM route settings", ScmRouteStateTests.FirstUseCandidateRoutes),
    ("Local mode still blocks account.getCurrent", ScmRouteStateTests.LocalModeBlocksAccountRead),
    ("Loopback callback ignores a closed empty connection", LoopbackCallbackListenerTests.ClosedEmptyConnection),
    ("Loopback callback bounds a silent open connection", LoopbackCallbackListenerTests.SilentOpenConnection),
    ("Loopback callback ignores favicon requests", LoopbackCallbackListenerTests.FaviconBeforeCallback),
    ("Loopback callback ignores non-GET requests", LoopbackCallbackListenerTests.NonGetBeforeCallback),
    ("Loopback callback ignores malformed requests", LoopbackCallbackListenerTests.MalformedBeforeCallback),
    ("Loopback callback state mismatch keeps waiting", LoopbackCallbackListenerTests.StateMismatch),
    ("Loopback callback cancellation while accepting", LoopbackCallbackListenerTests.CancelWhileAccepting),
    ("Loopback callback cancellation while reading", LoopbackCallbackListenerTests.CancelWhileReading),
    ("SCM scopes project after restore, refresh and login", AuthorizationScopeUpgradeTests.RestoreRefreshAndLogin),
    ("Missing profile scope rejects layout write without HTTP", AuthorizationScopeUpgradeTests.PageWriteMissingScopeDoesNotSendHttp),
    ("Friends command paging preserves accepted ACK and bounded complete directory with one POST", AccountSessionRestoreTests.FriendsCommandPagingFrame),
    ("Friends command paging preserves small legacy shapes and bounds large legacy acknowledgements", AccountSessionRestoreTests.FriendsCommandPagingCompatibility),
    ("Friends command paging rejects nonboolean options before POST", AccountSessionRestoreTests.FriendsCommandPagingValidation),
    ("Friends command paging result snapshots require original owner generation and live binding", AccountSessionRestoreTests.FriendsCommandPagingResultFences),
    ("Friends paged large directory respects frame bounds without repeated HTTP", AccountSessionRestoreTests.FriendsPagedDirectory),
    ("Friends paged command boundary retires both existing and in-flight snapshots", AccountSessionRestoreTests.FriendsPagedCommandRetirement),
    ("Friends paged snapshots enforce scope capacity expiry and complete rows", AccountSessionRestoreTests.FriendsPagedStoreBoundaries),
    ("Friends paged online cache stays bounded and tied to original directory HTTP", AccountSessionRestoreTests.FriendsPagedOnlineDisplay),
    ("Friends paged retained directory reuses verified disk data within original readId", AccountSessionRestoreTests.FriendsPagedRetainedDirectory),
    ("Friends paged retained directory fences selection credential policy and cancellation", AccountSessionRestoreTests.FriendsPagedRetainedFences),
    ("Friends online cached display arrives before original directory HTTP completes", AccountSessionRestoreTests.FriendsOnlineDisplay),
    ("Friends online cached display rejects invalid scopes options cache and cancellation", AccountSessionRestoreTests.FriendsOnlineDisplayBoundaries),
    ("Friends online cached display honors original refusal outage and abandonment", AccountSessionRestoreTests.FriendsOnlineDisplayOutcomes),
    ("Friends online cached display cannot overtake queued invalidations", AccountDispatchConcurrencyTests.DisplayProgressPreservesInvalidations),
    ("Friends online cached display capture preserves pending and refusal epoch fences", AccountSessionRestoreTests.FriendsOnlineDisplayLeaseEpoch),
    ("Friends online cached display respects the original transport frame budget", AccountDispatchConcurrencyTests.DisplayProgressFrameBudget),
    ("Trade-chat live pushes skip the dispatch wait without overtaking queued events", AccountDispatchConcurrencyTests.LiveEventSkipsDispatchWaitWithoutOvertaking),
    ("Friends snapshot accepted command updates the next cold display without replay", AccountSessionRestoreTests.FriendsSnapshotAcceptedCommand),
    ("Friends snapshot unknown command quarantines the next cold display without replay", AccountSessionRestoreTests.FriendsSnapshotUnknownCommand),
    ("Friends snapshot rejected command preserves the prior cold directory without replay", AccountSessionRestoreTests.FriendsSnapshotRejectedCommand),
    ("Friends snapshot command guard failure prevents POST and reports definite rejection", AccountSessionRestoreTests.FriendsSnapshotCommandGuard),
    ("Friends snapshot is readable during original cold authentication without granting authority", AccountSessionRestoreTests.FriendsSnapshotColdRead),
    ("Friends snapshot protection bounds overlapping reads refusal retirement and owner changes", FriendsSnapshotStoreTests.Run),
    ("Friends snapshot retained reads reject forged cancelled corrupt and replaced scopes", AccountSessionRestoreTests.FriendsSnapshotReadBoundaries),
    ("Directory compression actual HTTP fixture roundtrips gzip deflate and Brotli", DirectoryCompressionTests.FixtureControl),
    ("Directory compression friends negotiates and preserves decoded limits and denial", DirectoryCompressionTests.Friends),
    ("Directory compression communities negotiates and preserves decoded limits and denial", DirectoryCompressionTests.Communities),
    ("Directory compression rooms negotiates and preserves decoded limits and denial", DirectoryCompressionTests.Rooms),
    ("Unknown Host faults are distinct from retryable transport failure", PersonalProfileReadFailureTests.UnexpectedHostFailure),
    ("Friends loading cache failures preserve authorization and classify only recoverable HTTP status", FriendsLoadingFailureTests.Run),
    ("Friends relationship recheck failures quarantine cached directory while initial outages retain it", AccountSessionRestoreTests.FriendsRelationshipRecheckFailures),
    ("Friends relationship recheck preserves 401 identity rejection and clears cache", AccountSessionRestoreTests.FriendsRelationshipRecheck401),
    ("Friends relationship recheck preserves 403 permission rejection and clears cache", AccountSessionRestoreTests.FriendsRelationshipRecheck403),
    ("Friends relationship recheck preserves invalid JSON rejection and clears cache", AccountSessionRestoreTests.FriendsRelationshipRecheckDataInvalid),
    ("Friends relationship recheck rejection retires previously fresh pages", AccountSessionRestoreTests.FriendsRelationshipRecheckPageRetirement),
    ("Personal profile reads classify transient failure separately from authorization and protocol failure", PersonalProfileReadFailureTests.Run),
    ("First-use local profiles preserve independent identity, protection and explicit progress", () => { LocalFirstUseStoreTests.Run(); return Task.CompletedTask; }),
    ("Publication owners retain physical callback and timer retirement receipts", PublicationRetirementTests.Run),
    ("First-use identity discovery requires complete consistent bounded log scope", () => { LocalIdentityDiscoveryTests.Run(); return Task.CompletedTask; }),
    ("CX-0751 sign-in evidence: scan failures and process priority", LocalLogEvidenceOwnerTests.SignInScanFailures),
    ("CX-0751 sign-in evidence: game_not_running", () => LocalLogEvidenceOwnerTests.SignInBlocked("notRunning", "firstUse.game_not_running")),
    ("CX-0751 sign-in evidence: game_process_unreadable", () => LocalLogEvidenceOwnerTests.SignInBlocked("unknown", "firstUse.game_process_unreadable")),
    ("CX-0751 sign-in evidence: game_other_folder", () => LocalLogEvidenceOwnerTests.SignInBlocked("running", "firstUse.game_other_folder", otherFolder: true)),
    ("CX-0751 sign-in evidence: game_not_ready", () => LocalLogEvidenceOwnerTests.SignInBlocked("running", "firstUse.game_not_ready")),
    ("First-use source gates survive reopening and require real session evidence before profile confirmation", () => { LocalLogEvidenceOwnerTests.Run(); return Task.CompletedTask; }),
    ("Local game status reports explicit identity confirmation", () => { LocalGameLogRuntimeTests.StatusIdentityConfirmation(); return Task.CompletedTask; }),
    ("Local gameLog.read reports source identity confirmation", LocalGameStatusProtocolTests.IdentityConfirmation),
    ("First-use local game recognition shares one sampler without account authority or implicit collection", () => { LocalGameLogRuntimeTests.Run(); return Task.CompletedTask; }),
    ("First-use local device setup inspects real settings without applying or granting completion", LocalDeviceSetupReaderTests.Run),
    ("First-use device review requires explicit current choices without granting functional readiness", LocalDeviceSetupReviewTests.Run),
    ("First-use device review bridge exposes only actual shared choices", LocalDeviceReviewBridgeTests.Run),
    ("First-use local statistics bridge requires explicit scoped choice", LocalStatisticsChoiceBridgeTests.Run),
    ("First-use local history import is explicit, previewed, once only and never clears saved time", LocalHistoryImportTests.Run),
    ("First-use recognition check is read-only and honest", LocalRecognitionCheckTests.Run),
    ("First-use Native observations never grant functional or human acceptance", NativeOverlayObservationBridgeTests.Run),
    ("First-use account retirement drains foreground requests and actual SCM session loops", LocalAccountStopTests.Run),
    ("First-use credential retirement fences the original stored login version", ScmCredentialRetirementTests.Run),
    ("First-use credential checkpoint recovers real exited owners without restoring authorization", FirstUseCredentialCheckpointTests.Run),
    ("First-use business background retirement waits for actual transports and native submissions", BackgroundRetirementTests.Run),
    ("First-use account sampling drains before the single local log sampler takes over", LocalSamplingRetirementTests.Run),
    ("First-use runtime replacement awaits the original log timer and both sampling slots", GameLogLifetimeTests.Run),
    ("Deferred work starts and drains exactly one original physical timer", DeferredWorkTimerTests.Run),
    ("Deferred async drivers activate once and drain their original physical work", DeferredAsyncDriverTests.Run),
    ("First-use login candidate has no business startup or online feature authority", FirstUseOnlineCandidateTests.Run),
    ("First-use pending sign-in preserves local functions and awaits actual candidate cancellation", FirstUseOnlineReturnTests.Run),
    ("First-use retained session resume stays deferred and preserves credential ownership", FirstUseSessionResumeTests.Run),
    ("First-use authoritative identity review and confirmation preserve independent owners", FirstUseOnlineIdentityTests.Run),
    ("First-use candidate game verification preserves authentication and installation ownership", FirstUseGameIdentityTests.Run),
    ("First-use online review bridge exposes actual auth and identity without installation authority", FirstUseOnlineReviewBridgeTests.Run),
    ("First-use handoff seals and drains the actual confirmed authentication owner", FirstUseOnlineHandoffTests.Run),
    ("Official runtime Ready follows the actual installed Native owner", FirstUseBusinessOwnerTests.RunRuntimeReady),
    ("Account runtime subscriptions retire without overwriting overlay or notification observers", AccountRuntimeSubscriptionTests.Run),
    ("First-use business preparation reads current existing storage ownership and drains physical IO", FirstUseBusinessOwnerTests.Run),
    ("First-use candidate lifecycles retain noncolliding actual account generations", FirstUseGenerationTests.Run),
    ("First-use Native composition skips sealed account consumers and retains device routes", FirstUseCompositionTests.Run),
    ("First-use local statistics preserve explicit consent and independent profile ownership", LocalGameplayTimeTests.Run),
    ("First-use local overlay reads actual local facts without account source authority", LocalOverlaySourceTests.Run),
    ("First-use mode intent guards cold startup and requires actual account retirement", FirstUseModeTests.Run),
    ("A Host built without first-use ignores saved modes without rewriting them", FirstUseDisabledHostTests.Run),
    ("An upgrading existing user meets no automatic setup and keeps account startup", FirstUseExistingUserUpgradeTests.Run),
    ("First-use cold recovery requires durable real retirement and actual process exit", FirstUseModeRecoveryTests.Run),
    ("Missing original mode is unknown and cannot restore account startup", FirstUseMissingModeTests.Run),
    ("CX-ACCOUNT-PUBLIC-DEFAULT-ON: public admission is open in every startup state", FirstUsePublicDefaultOnTests.Run),
    ("First-use unreadable authority lock Relay survives SCM cancellation and cold start", FirstUseUnreadableModeTests.AuthorityLockRelayWins),
    ("First-use unreadable authority lock initial contention preserves disk", FirstUseUnreadableModeTests.AuthorityLockInitialContention),
    ("First-use unreadable authority lock older cancellation preserves newer pending", FirstUseUnreadableModeTests.AuthorityLockNewPendingWins),
    ("First-use unreadable authority lock rollback contention retains pending", FirstUseUnreadableModeTests.AuthorityLockRollbackContention),
    ("First-use unreadable authority lock logout contention and normal logout", FirstUseUnreadableModeTests.AuthorityLockLogout),
    ("First-use unreadable authority lock is released when the holder process is killed", FirstUseUnreadableModeTests.AuthorityLockHolderKilled),
    ("First-use unreadable switch pending final write blocks both restores", FirstUseUnreadableModeTests.SwitchPendingFinalWrite),
    ("First-use unreadable switch pending write failure preserves stores", FirstUseUnreadableModeTests.SwitchPendingWriteFailure),
    ("First-use unreadable switch pending cancelled and failed login restores previous selection", FirstUseUnreadableModeTests.SwitchPendingCancellation),
    ("First-use unreadable switch pending normal SCM and Relay restore", FirstUseUnreadableModeTests.SwitchPendingNormal),
    ("First-use unreadable switch pending rollback failure stays signed out", FirstUseUnreadableModeTests.SwitchPendingRollbackFailure),
    ("First-use unreadable clock preserves temporarily unavailable mode", FirstUseUnreadableModeTests.FutureClock),
    ("First-use unreadable clock corrected during startup keeps signed-out start", FirstUseUnreadableModeTests.ClockCorrectedDuringStartup),
    ("First-use unreadable clock startup rejects replacement with identical choice", FirstUseUnreadableModeTests.ClockStartupReplacement),
    ("Signed-out heartbeat stops as soon as logout starts", SignedOutHeartbeatTests.LogoutStarts),
    ("First-use unreadable manual login publishes while mode writer is busy", FirstUseUnreadableModeTests.ManualWriterBusy),
    ("First-use unreadable manual login publishes after unexpected mode phase", FirstUseUnreadableModeTests.ManualUnexpectedPhase),
    ("First-use unreadable SCM and Relay login contain notification failures", FirstUseUnreadableModeTests.ManualNotificationFailure),
    ("First-use unreadable newer SCM login wins cold restore after Relay forget failure", FirstUseUnreadableModeTests.RelayForgetColdRestore),
    ("First-use unreadable recovered history is consumed after fresh write", FirstUseUnreadableModeTests.RecoveredHistoryConsumed),
    ("First-use unreadable quarantine re-reads valid state under writer locks", FirstUseUnreadableModeTests.QuarantineLockedReread),
    ("First-use unreadable mode quarantines content failures and requires manual sign-in", FirstUseUnreadableModeTests.Run),
    ("The actual guide recovers only an explicitly chosen originally stopped local owner", FirstUseRecoveryGuideTests.Run),
        ("SCM public ship specifications preserve exact model identity", ShipSpecificationTests.Run),
        ("SCM renamed vehicle keys keep every ship on its own record", ShipSpecificationRenamedKeywordTests.Run),
        ("Polish SCM ship thumbnails preserve exact model identity", PolishShipThumbnailTests.Run),
    ("Executive hangar schedules independent device reminders", ExecHangarTests.Run),
    ("Key bindings read one fixed file and merge the player choices", KeyBindingsTests.Run),
    ("Executive hangar game overlay display grants", ExecHangarGameOverlayTests.Run),
    ("Achievement weak connection recovery", AchievementSyncTests.Run),
    ("Achievement last drink upload lane", LastDrinkUploadTests.Run),
    ("Leaderboard place notifications", LeaderboardPlaceNotifierTests.Run),
    ("Leaderboard place delivery", LeaderboardPlaceDeliveryTests.Run),
    ("Achievement authenticated SCM transport and cloud receipt", AchievementRemoteTests.Run),
    ("Achievement read sample shared with Flutter and the server", AchievementReadContractTests.Run),
    ("First-use startup distinguishes fresh install, update and saved use", FirstUseStartupTests.Run),
    ("First-use completion records survive reopen without granting domain permission", () => { FirstUseCompletionStoreTests.Run(); return Task.CompletedTask; }),
    ("First-use completion checks actual installed mode, identity and domain choices", FirstUseCompletionRuntimeTests.Run),
    ("First-use product online protocol installs original owners and persists completion", FirstUseBusinessOwnerTests.RunProductOnlineProtocol),
    ("First-use retained reauthorization binds original account and credential version", FirstUseBusinessOwnerTests.RunReauthorizationProtocol),
    ("Offline mode drains original device network and preserves local cache", DeviceNetworkOfflineTests.Run),
    ("First-use cold online recovery preserves unknown credentials and requires original process exit", FirstUseColdOnlineRecoveryTests.Run),
    ("SCM achievement unlock detection and bounded daily refresh", ScmAchievementUnlockTests.Run),
    ("SCM achievement composed startup and native sink delivery", ScmAchievementCompositionTests.Run),
    ("Celebration queues private and rally audio until complete", CelebrationNotificationAudioTests.Run),
    ("Achievement new-grant delivery, deduplication and account expiry", () => { AchievementCelebrationTests.Run(); return Task.CompletedTask; }),
    ("Own achievement durable presentation and confirmed reconciliation", OwnAchievementSeenTests.Run),
    ("Achievement sound bypasses DND but preserves explicit mute and verified gain", () => { AchievementCelebrationAudioTests.Run(); return Task.CompletedTask; }),
    ("Achievement composed route preserves account authority", CompositeBridgeDispatcherTests.RoutesAchievementRequests),
    ("Achievement confirmed cache survives refresh without locked-image flash", AchievementRuntimeTests.ConfirmedCacheNeverFlashesLocked),
    ("Achievement live game entry and another-device cloud restore", AchievementRuntimeTests.RecognitionAndDevices),
    ("Squad leaderboard validation and bridge", SquadLeaderboardTests.Run),
    ("Hangar achievement five ranks and simultaneous inventory ownership", HangarAchievementTests.Run),
    ("Achievement trusted grant survives local outbox cleanup failure", AchievementRuntimeTests.NewGrantSurvivesOutboxCleanupFailure),
    ("Achievement rejects mismatched or historical game evidence", AchievementRuntimeTests.InvalidGameEvidence),
    ("Achievement offline restart and lost cloud acknowledgement", AchievementRuntimeTests.OfflineRestartAndLostAcknowledgement),
    ("Achievement account transition and read-only Bridge protocol", AchievementRuntimeTests.AccountChangeDuringReadAndProtocol),
    ("Achievement pending storage corruption and owner isolation", AchievementRuntimeTests.CorruptOutboxAndIsolation),
    ("Achievement short game entry survives exit and respects retry backoff", AchievementRuntimeTests.ShortEntryAndRetryBackoff),
    ("Menu preferences keep versioned tool data and the 0.7.3 layout", MenuPreferencesTests.Verify),
    ("Browser resume has encrypted explicit consent and current account isolation", MenuBrowserResumeTests.Verify),
    ("Default-browser window choice is device-local and invisible to 0.7.3", MenuExternalBrowserTests.Verify),
    ("Screenshot directory uses native selection, encrypted local persistence and current-generation CAS", MenuScreenshotDirectoryTests.Verify),
    ("Menu hotkey lease lifecycle", MenuHotkeyBridgeTests.Run),
    ("Game startup shortcut hint", GameStartupHintTests.Run),
    ("Handle correction from existing offline game log", LegacyPasswordLoginTests.OfflineHandleChange),
    ("Handle mismatch remains actionable without inventing SCM binding", LegacyPasswordLoginTests.HandleMismatchProjection),
    ("Compatibility Handle change uses explicit one-use confirmation and verified readback", LegacyPasswordLoginTests.HandleChangeCompatibility),
    ("Identity mismatch desktop notifications are current and deduplicated", GameIdentityNotificationTests.Run),
    ("Social audio reaches authenticated private and friend events", SocialNotificationAudioTests.Run),
    ("RTLONGPOLL social activity", OfficialFleetConnectedTests.LongPollSocial),
    ("RTLONGPOLL community activity", OfficialFleetConnectedTests.LongPollCommunity),
    ("RTLONGPOLL official activity", OfficialFleetConnectedTests.LongPollOfficial),
    ("RTLONGPOLL connected members", OfficialFleetConnectedTests.LongPollConnected),
    ("RTLONGPOLL transport classification", OfficialFleetConnectedTests.LongPollClassification),
    ("Social activity cursor uses authenticated cancellable waits", SocialActivityReadTests.Run),
    ("Friend requests notify once with privacy-safe delivery", FriendRequestNotificationTests.Run),
    ("Community media and directory reads avoid duplicate upstream work", CommunityReadEfficiencyTests.Verify),
    ("Independent account reads retain mutation barriers and session isolation", AccountDispatchConcurrencyTests.Verify),
    ("Account timing separates queued roots without changing admission", AccountDispatchConcurrencyTests.ReadTiming),
    ("Help support history and public endpoints", HelpSupportTests.RunAll),
    ("Old feedback group is absent from product text", OldFeedbackGroupTests.Verify),
    ("Help support opens the public RSI citizen page", HelpSupportTests.OpenRsiCitizen),
    ("Mission and blueprint catalogue reads (27 synthetic cases)", ScmCatalogReaderTests.Run),
    ("Anonymous catalogue and executive hangar route fallback", ScmPublicReadRouteTests.Run),
    ("Public profile header reads the shared sample and visitor facts", ProfilePublicHeaderTests.Run),
    ("Visitor pages carry the owner's current UTC offset, never a hidden one", VisitorAccountFactsTests.RunAvailabilityOffset),
    ("Legacy visitor profile with callsign matches the shared sample",
        () => ProfilePublicHeaderTests.LegacyVisitorFoundMatchesTheHongKongSample("visitor-legacy-found.json", "Old Pilot")),
    ("Legacy visitor profile without callsign matches the shared sample",
        () => ProfilePublicHeaderTests.LegacyVisitorFoundMatchesTheHongKongSample("visitor-legacy-found-no-callsign.json", "成员")),
    ("Marketplace reads: hall, item offers (single or checklist), masked traders", MarketplaceTests.Run),
    ("Marketplace listing drafts and publish checks", MarketplaceListingTests.Run),
    ("Marketplace quality: old and new SCM shapes", MarketplaceQualitySpecTests.Run),
    ("Marketplace trade records and masked counterparties", MarketplaceRecordsTests.Run),
    ("Marketplace chat: full handles, opaque peers, one-shot sends", MarketplaceChatTests.Run),
    ("Marketplace contracts: masked people, validated publish, one-shot writes", MarketplaceContractsTests.Run),
    ("Marketplace warehouse: personal read-only spaces and ledger", MarketplaceWarehouseTests.Run),
    ("Marketplace notices: categories, counts, read marks only", MarketplaceNoticesTests.Run),
    ("Independent event preferences reuse isolated revisioned persistence", SharedEventPreferencesStoreTests.Run),
    ("Independent event transport confirms one write without fallback or replay", EventSharingTransportTests.Run),
    ("Live event source excludes history and discards withdrawn session events", SharedActivityEventSourceTests.Run),
    ("Independent event runtime sends new events and confirms withdrawal before recovery", EventSharingRuntimeTests.Run),
    ("Automatic organization event save rechecks publication authority after feed withdrawal", EventSharingRuntimeTests.AutomaticCommunityEventSaveRechecksPublication),
    ("Event receiver baselines and revokes queued notifications", SharedActivityReceiverTests.Run),
    ("Storage startup ancestors are top-down", StorageStartupPreflightTests.AncestorsAreTopDown),
    ("Storage startup abandon during blocked publish", StorageStartupPreflightTests.AbandonDuringBlockedPublish),
    ("Storage startup attribute timeout", StorageStartupPreflightTests.AttributeTimeout),
    ("Storage startup write probe timeout", StorageStartupPreflightTests.WriteProbeTimeout),
    ("Storage startup recovery locator timeout", StorageStartupPreflightTests.RecoveryLocatorTimeout),
    ("Storage startup recovery journal timeout", StorageStartupPreflightTests.RecoveryJournalTimeout),
    ("Storage startup successful preflight", StorageStartupPreflightTests.SuccessfulStartup),
    ("Storage migration destination preflight is non-mutating", StorageMigrationDestinationTests.ValidateWithoutMutation),
    ("HostDataRoot applies installer pending path before stores open", HostDataRootPendingTests.Verify),
    ("Storage migration switches locator only after verified copy and recovers interruptions", StorageMigrationTransactionTests.Verify),
    ("Storage completed recovery is read-only while retiring writers hold shared activity", StorageMigrationCompletedRecoveryTests.Verify),
    ("Storage selection confirms exact source and destination once without mutating data", StorageMigrationSelectionTests.Verify),
    ("Storage migration plan and durable result use a strict acknowledged protocol", StorageMigrationProtocolTests.Verify),
    ("Client restart is offered once for an account change and starts only after both exits", ClientRestartTests.Verify),
    ("WPF migration confirmation binds consent and prevents install replay", WpfMigrationConfirmationTests.Verify),
    ("WPF migration preflight is read-only and never authorizes removal", WpfMigrationPreflightTests.Verify),
    ("Flutter startup receipt rejects incomplete or mismatched evidence", FlutterStartupReceiptTests.Verify),
    ("Flutter updates isolate package identity, signatures and staging", FlutterUpdateTests.Verify),
    ("Interrupted installed updates recover safely with bounded attempts", InstalledUpdateRecoveryTests.Verify),
    ("Update manifest deadlines preserve mirror and v1 fallback", InstalledUpdateRecoveryTests.VerifyCheckBudget),
    ("Delta updates select, verify and fall back", DeltaUpdateTests.Verify),
    ("Delta installer transactions verify, roll back and recover", InstalledDeltaPatchTests.Verify),
    ("D3 installer interruption and directory identity guards", InstalledUpdateD3Tests.Verify),
    ("Silent updates enforce ready policy and quiet transaction rollback", SilentUpdateTests.Verify),
    ("Silent update preferences and notices persist without an account", SilentUpdateNoticeTests.Verify),
    ("RunOnce recovery fits Windows limits and survives rollback authorization interruption", InstalledUpdateJzTests.Verify),
    ("Silent launch health recovers committed updates with bounded rollback", InstalledLaunchHealthTests.Verify),
    ("Installed updates retain registry, uninstaller and recoverable startup", InstalledUpdateTransactionTests.Verify),
    ("Installed updates archive committed transactions after reinstalling the original version", InstalledUpdateTransactionTests.VerifyOriginalVersionReinstall),
    ("Installed updates retain unresolved or damaged recovery records", InstalledUpdateTransactionTests.VerifyReinstallRecoveryGuards),
    ("Wallpaper packs verify, download and manage signed originals", WallpaperDownloadTests.Run),
    ("Wallpaper manifest without a verified manifest omits result on the wire", WallpaperDownloadTests.NullResultIsOmittedOnTheWire),
    ("Wallpaper manifest says when the build has no download sites", WallpaperDownloadTests.UnconfiguredSitesAreSaidOnTheWire),
    ("Wallpaper settings list the configured download lines", WallpaperDownloadTests.SettingsListConfiguredLines),
    ("Bridge null fields stay on the wire for local statistics, data location and presence", BridgeNullFieldWireTests.Verify),
    ("Bridge null fields stay on the wire for community log rows", BridgeNullFieldWireTests.VerifyCommunities),
    ("Profile unlocks response and 404 downgrade", AccountSessionRestoreTests.ProfileUnlocksResponseAndDowngrade),
    ("Profile unlocks 401 preserves login with a rejecting refresh endpoint", AccountSessionRestoreTests.ProfileUnlocksUnauthorizedWithRejectedRefresh),
    ("Profile unlocks 401 preserves login with an unavailable refresh endpoint", AccountSessionRestoreTests.ProfileUnlocksUnauthorizedWithUnavailableRefresh),
    ("Profile unlocks refresh an expired session before reading", AccountSessionRestoreTests.ProfileUnlocksExpiredSessionRefreshesBeforeRead),
    ("Appearance read projects equipped and default slots", AccountSessionRestoreTests.AppearanceBridgeTests.ReadProjectsSlotsAndDefault),
    ("Appearance read classifies HTTP status and invalid replies", AccountSessionRestoreTests.AppearanceBridgeTests.ReadClassifiesStatusAndInvalidReplies),
    ("Appearance equip projects success and publishes a changed event", AccountSessionRestoreTests.AppearanceBridgeTests.EquipProjectsAndPublishesChange),
    ("Appearance equip classifies rejections and invalid replies", AccountSessionRestoreTests.AppearanceBridgeTests.EquipClassifiesRejectionsAndInvalidReplies),
    ("Appearance equip rejects invalid input before HTTP", AccountSessionRestoreTests.AppearanceBridgeTests.InvalidEquipNeverSendsHttp),
    ("Appearance dispatcher handshake and routing follow session scopes", AccountSessionRestoreTests.AppearanceBridgeTests.ScopedCapabilitiesAndDispatcherHandshake),
    ("Appearance equip retry limit preserves the refreshed session", AccountSessionRestoreTests.AppearanceBridgeTests.EquipRetryLimitPreservesRefreshedSession),
    ("Appearance equip second 401 preserves the account and refresh credential", AccountSessionRestoreTests.AppearanceBridgeTests.EquipSecondUnauthorizedKeepsAccount),
    ("Appearance read discards a reply after the account generation retires", AccountSessionRestoreTests.AppearanceBridgeTests.ReadRejectsReplyAfterGenerationRetires),
    ("Appearance read discards errors after the account generation retires", AccountSessionRestoreTests.AppearanceBridgeTests.ReadRejectsErrorsAfterGenerationRetires),
    ("Appearance reads return reauthorization after a shared 401 refresh rejection", AccountSessionRestoreTests.AppearanceBridgeTests.ReadsReturnReauthorizationAfterSharedRefreshRejection),
    ("Appearance queued equip follows dispatcher stale generation handling", AccountSessionRestoreTests.AppearanceBridgeTests.QueuedEquipUsesDispatcherStaleGeneration),
    ("First-use Appearance handshake follows installation admission", FirstUseBusinessOwnerTests.FirstUseAppearanceCapabilitiesFollowInstallation),
    ("Points Appearance catalog projects bundles and bubble motion", AccountSessionRestoreTests.AppearanceBridgeTests.PointsCatalogProjectsBundlesAndBubbleMotion),
    ("Profile unlocks capability follows SCM session scope", AccountSessionRestoreTests.ProfileUnlocksCapabilityFollowsScmSession),
    ("Points credits baseline, whitelist and balance update", PointsCreditNoticesTests.Ledger),
    ("Points credit accounts and corrupt file recovery", PointsCreditNoticesTests.IsolationAndRecovery),
    ("Points credit poll serialization and retention", PointsCreditNoticesTests.PollAndRetention),
    ("Points credit notification inbox wire shape", PointsCreditNoticesTests.InboxShape),
    ("Realtime points.changed triggers a points credit refresh", PointsCreditNoticesTests.Realtime),
    ("Points summary classifies HTTP responses and projects the reply", AccountSessionRestoreTests.PointsBridgeTests.StatusAndProjection),
    ("Points catalog, owned items, entries and SCM sync use the documented routes", AccountSessionRestoreTests.PointsBridgeTests.RoutesAndChanges),
    ("Points owned projects both legacy entitlements and preserves ledger rows", AccountSessionRestoreTests.PointsBridgeTests.OwnedProjectsBothLegacyEntitlements),
    ("Points owned omits legacy entitlements for an empty SCM snapshot", AccountSessionRestoreTests.PointsBridgeTests.OwnedOmitsMissingLegacyEntitlements),
    ("Points owned canonicalizes individual legacy entitlements and ignores expired grants", AccountSessionRestoreTests.PointsBridgeTests.OwnedProjectsIndividualLegacyEntitlements),
    ("Points owned ignores unrelated and remote legacy entitlements", AccountSessionRestoreTests.PointsBridgeTests.OwnedIgnoresUnrelatedAndRemoteLegacyEntitlements),
    ("Points only projects legacy entitlements on successful owned reads", AccountSessionRestoreTests.PointsBridgeTests.LegacyEntitlementsAreOwnedOnly),
    ("Points owned discards legacy entitlements after its account generation retires", AccountSessionRestoreTests.PointsBridgeTests.OwnedRetiredWhenGenerationChanges),
    ("Points owned projection deduplicates active grants", () => { AccountSessionRestoreTests.PointsBridgeTests.OwnedProjectionDeduplicatesActiveGrants(); return Task.CompletedTask; }),
    ("Points owned projection rechecks generation after reading grants", () => { AccountSessionRestoreTests.PointsBridgeTests.OwnedProjectionRejectsGenerationChangeAfterReadingGrants(); return Task.CompletedTask; }),
    ("Points catalog projects optional test-period pricing", AccountSessionRestoreTests.PointsBridgeTests.CatalogProjectsOptionalTestPeriodPricing),
    ("Live points catalog reaches the shop unchanged", AccountSessionRestoreTests.PointsBridgeTests.LiveCatalogReachesTheShopUnchanged),
    ("Points catalog keeps background set fields", AccountSessionRestoreTests.PointsBridgeTests.CatalogKeepsBackgroundSetFields),
    ("Points zero-point claim reply succeeds without a redemption ID", AccountSessionRestoreTests.PointsBridgeTests.ZeroPointClaimReplyWithoutRedemptionId),
    ("Points redemption rejects a negative expected price before HTTP", AccountSessionRestoreTests.PointsBridgeTests.NegativeExpectedPriceIsRejectedBeforeHttp),
    ("Points redemption validates fields and classifies rejections", AccountSessionRestoreTests.PointsBridgeTests.RedemptionValidationAndRejections),
    ("Points redemption replays the same request once after authorization refresh", AccountSessionRestoreTests.PointsBridgeTests.RedemptionReplayedAfterRefreshingAuthorization),
    ("Points redemption retry limit preserves the superseding session", AccountSessionRestoreTests.PointsBridgeTests.RedemptionRetryLimitKeepsSupersedingSession),
    ("Points SCM sync replays the same empty POST once after authorization refresh", AccountSessionRestoreTests.PointsBridgeTests.ScmSyncReplayedAfterRefreshingAuthorization),
    ("Points duplicate redemption returns the original successful redemption", AccountSessionRestoreTests.PointsBridgeTests.DuplicateRedemptionReturnsOriginalSuccess),
    ("Points read forbidden does not refresh authorization", AccountSessionRestoreTests.PointsBridgeTests.ReadForbiddenDoesNotRefresh),
    ("Points write forbidden does not refresh authorization", AccountSessionRestoreTests.PointsBridgeTests.WriteForbiddenDoesNotRefresh),
    ("Points summary discards a reply after its account generation retires", AccountSessionRestoreTests.PointsBridgeTests.ReadRetiredWhenGenerationChanges),
    ("Points capabilities are scoped and included in the host handshake", AccountSessionRestoreTests.PointsBridgeTests.ConditionalCapabilities),
    ("First-use Points handshake follows installation and admits summary reads", FirstUseBusinessOwnerTests.FirstUsePointsCapabilitiesFollowInstallation),
    ("First-use Points writes reach transport only while installed", FirstUseBusinessOwnerTests.FirstUsePointsWritesFollowInstallation),
    ("Points ownership publishes only changed ledger snapshots and isolates subscribers", AccountSessionRestoreTests.PointsBridgeTests.OwnershipUsesLedgerSnapshot),
    ("Points ownership preserves the last read on failure and clears on 404", AccountSessionRestoreTests.PointsBridgeTests.OwnershipReadFailuresAndNotLive),
    ("Points ownership refreshes after paid and zero-point redemptions", AccountSessionRestoreTests.PointsBridgeTests.OwnershipRefreshesAfterRedemption),
    ("Points ownership waits for a reader before any HTTP", AccountSessionRestoreTests.PointsBridgeTests.OwnershipWaitsForAReader),
    ("Points ownership reads a ready session once asked and notifies", AccountSessionRestoreTests.PointsBridgeTests.OwnershipReadsWhenSessionIsReady),
    ("First-use activation reads Points ownership once and notifies", FirstUseBusinessOwnerTests.InstallationReadsPointsOwnershipOnce),
    ("First-use installation 401 keeps the current account.changed (TODO 119)", FirstUseBusinessOwnerTests.InstallationUnauthorizedKeepsAccountChanged),
    ("Points ownership startup 401 during a same-generation refresh preserves authorization", AccountSessionRestoreTests.PointsBridgeTests.OwnershipStartupUnauthorizedDuringRefresh),
    ("Points ownership reads once when read capability appears", AccountSessionRestoreTests.PointsBridgeTests.OwnershipReadsOnceWhenCapabilityAppears),
    ("Points ownership automatic read leaves handshake, requests and account switch unblocked", AccountSessionRestoreTests.PointsBridgeTests.OwnershipAutoReadDoesNotBlockHandshakeRequestsOrSwitch),
    ("Points ownership automatic read is cancelled by host disposal", AccountSessionRestoreTests.PointsBridgeTests.OwnershipAutoReadCancelsOnDispose),
    ("Points ownership background reads discard out-of-order and retired replies", AccountSessionRestoreTests.PointsBridgeTests.OwnershipBackgroundRejectsOutOfOrderAndRetiredReplies),
    ("Points ownership refresh outlives its redemption caller and stops with the host", AccountSessionRestoreTests.PointsBridgeTests.OwnershipRefreshOutlivesRedemptionCaller),
    ("Points ownership clears when read scope is revoked until a fresh read succeeds", AccountSessionRestoreTests.PointsBridgeTests.OwnershipClearsWhenReadScopeIsRevoked),
    ("Points ownership rejects a larger read sequence from a retired generation", AccountSessionRestoreTests.PointsBridgeTests.OwnershipRejectsHigherReadFromRetiredGeneration),
    ("Points ownership late invalidation notification observes the new generation", AccountSessionRestoreTests.PointsBridgeTests.OwnershipLateInvalidationNotificationReadsNewSnapshot),
    ("Points ownership preserves the latest read when replies finish out of order", AccountSessionRestoreTests.PointsBridgeTests.OwnershipPublishesLatestReadWhenRepliesFinishOutOfOrder),
    ("Profile locked wallpaper saves preserve ordinary conflict mappings", LegacyPasswordLoginTests.ProfileUnlocksSaveErrors),
    ("Profile favourite showcase limit maps to a stable save error", LegacyPasswordLoginTests.FavoriteShowcaseLimitSaveError),
    ("Profile unlocks queue new packs and publish owner-generation events", WallpaperDownloadTests.ProfileUnlocksQueueAndEvent),
    ("Profile unlocks first list silently backfills owned images", WallpaperDownloadTests.ProfileUnlocksFirstListBackfillsSilently),
    ("Profile unlocks observation retries transient reads with bounded backoff", WallpaperDownloadTests.ProfileUnlocksObservationRetriesWithBackoff),
    ("Profile unlocks save conflicts preserve response transport failures", LegacyPasswordLoginTests.ProfileUnlocksSaveConflictBodyReadFails),
    ("Flutter installer update checks preserve release identity and trust", FlutterInstallerUpdateTests.Verify),
    ("Flutter update mirrors preserve signed regional fallback and cleanup", FlutterUpdateMirrorTests.Verify),
    ("Update mirrors use only the current instance classification", FlutterUpdateMirrorTests.MirrorClassificationIsProcessLocal),
    ("Flutter installer manifest v3 signing, mirrors and decisions", FlutterInstallerManifestV3Tests.Verify),
    ("Blocked versions persist and service notices verify independently", FlutterServiceNoticeTests.Verify),
    ("PausedPresenceKeepsJavaVisibility", SharingReviewRegressionTests.PausedPresenceKeepsJavaVisibility),
    ("PausedImagesKeepJavaScope", HangarImageScopeTests.PausedImagesKeepJavaScope),
    ("PausedInboxKeepsJavaActivities", OrganizationActivitiesBridgeTests.PausedInboxKeepsJavaActivities),
    ("PausedInboxKeepsScmReads", NotificationInboxScmMessagesTests.PausedInboxKeepsScmReads),
    ("Corrupt status cache recovers without rollback", FlutterServiceStatusTests.CorruptCacheRecovery),
    ("Account routes ignore presence pause and follow account or full retirement", FlutterServiceStatusTests.AccountIsolation),
    ("Relay shutdown blocks statistics but preserves Java feedback", FlutterServiceStatusTests.StatsAndFeedback),
    ("Heartbeat respects relay shutdown", AppStatsHeartbeatTests.ShutdownBackoff),
    ("Moved service is recognized only by status and code", RelayMigrationReplyTests.RecognizesOnlyAgreedReply),
    ("Offline is not a moved service", RelayMigrationReplyTests.OfflineIsNotMigration),
    ("Timeout is not a moved service", RelayMigrationReplyTests.TimeoutIsNotMigration),
    ("503 is not a moved service", RelayMigrationReplyTests.Status503IsNotMigration),
    ("410 without a code is not a moved service", RelayMigrationReplyTests.Plain410IsNotMigration),
    ("Moved communities stop reads and writes", RelayMigrationReplyTests.ReadsAndWritesStop),
    ("Moved communities leave rooms, friends and shared routes open", RelayMigrationReplyTests.OtherServicesContinue),
    ("Moved service reopens after a manual retry", RelayMigrationReplyTests.ManualRetryReopens),
    ("Moved service ignores late answers", RelayMigrationReplyTests.LateAnswersChangeNothing),
    ("Moved service's refused upload changes nothing", RelayMigrationReplyTests.RefusedUploadChangesNothing),
    ("Moved services keep their retries apart", RelayMigrationReplyTests.RetryRoundsAreSeparate),
    ("Moved service answers signed-out clients quietly", RelayMigrationReplyTests.SignedOutReplyIsQuiet),
    ("Moved communities keep friend and room sharing", RelayMigrationReplyTests.FriendsAndRoomsKeepSharing),
    ("Moved communities do not block closing activity sharing", RelayMigrationReplyTests.ActivitySharingStillCloses),
    ("Moved main fleet keeps its sharing lane quiet", RelayMigrationReplyTests.FleetSharingLaneIsQuiet),
    ("Moved service is reported to the client", RelayMigrationReplyTests.ClientIsTold),
    ("Retired relay does not bypass SCM link verification", S2CompatibilityReadTests.RetiredRelay),
    ("Retired relay transports send no requests", OwnerAlias073Tests.RetiredTransports),
    ("Signed service status persists and isolates relay traffic", FlutterServiceStatusTests.Verify),
    ("Automatic updates check and prepare in the background", AutoUpdateBackgroundTests.Verify),
    ("Flutter installer downloads preserve integrity, cancellation and publisher gates", FlutterInstallerDownloadTests.Verify),
    ("Flutter update preparation logs safe failure steps once per request", FlutterInstallerDownloadTests.VerifyPreparationDiagnostics),
    ("Flutter update preparation is cancellable from the dialog; installation is not", UpdatePrepareCancellationTests.Verify),
    ("Flutter update transaction preserves rollback and recovers interrupted renames", FlutterUpdateTransactionTests.Verify),
    ("Flutter update checks enforce strict generation and read-only contracts", FlutterUpdateBridgeTests.Verify),
    ("Storage verified copy preserves source and rejects unsafe publication", StorageMigrationDestinationTests.VerifiedCopyPreservesSource),
    ("Exact client license and no writes", ClientLicenseTests.PreservesDocumentAndDoesNotWrite),
    ("First-use notice persists and reuses WPF acknowledgement", TestBuildNoticeTests.Verify),
    ("Missing client license never searches parent", ClientLicenseTests.MissingNeverSearchesParent),
    ("Invalid oversized and locked license is unreadable", ClientLicenseTests.RejectsInvalidOversizeAndLockedFiles),
    ("Client license is fixed and bounded", ClientLicenseTests.FixedFileOnlyAndReadOnlySharing),
    ("Client license strict device protocol", ClientLicenseTests.StrictDeviceProtocol),
    ("Client license cancellation generation and lifetime", ClientLicenseTests.CancellationGenerationAndLifetime),
    ("Overlay snapshot is read-only and routed exactly", OverlayRuntimeStatusTests.ReadOnlyBoundaryAndExactRouting),
    ("Overlay snapshot rejects stale cancelled disposed and failed reads", OverlayRuntimeStatusTests.StaleCancelledDisposedAndFailure),
    ("Composite routes runtime facts exactly", ApplicationRuntimeFactsTests.CompositeRoutesOnlyExactRuntimeRequest),
    ("Runtime facts use the configured executable without creating folders", ApplicationRuntimeFactsTests.ReadsOnlyConfiguredExecutableAndDoesNotCreateFolders),
    ("Runtime facts sanitize versions and server origins", ApplicationRuntimeFactsTests.VersionAndEndpointNeverLeakUntrustedText),
    ("Runtime facts Bridge is accountless and strict", ApplicationRuntimeFactsTests.BridgeIsAccountlessReadOnlyAndStrict),
    ("Runtime facts reject stale cancelled and disposed reads", ApplicationRuntimeFactsTests.StaleCancelledAndDisposedNeverReturnFacts),
    ("Runtime facts tolerate missing metadata", ApplicationRuntimeFactsTests.MissingMetadataDoesNotHideOtherFacts),
    ("Process journal ConfirmedLifecyclePersists", LocalGameProcessJournalTests.ConfirmedLifecyclePersists),
    ("Process journal UnknownRestartsExitConfirmation", LocalGameProcessJournalTests.UnknownRestartsExitConfirmation),
    ("Process journal UnknownRecoveryDoesNotInventStart", LocalGameProcessJournalTests.UnknownRecoveryDoesNotInventStart),
    ("Process journal FailedProbeIsNotExit", LocalGameProcessJournalTests.FailedProbeIsNotExit),
    ("Process journal ConcurrentReadsAreSerialized", LocalGameProcessJournalTests.ConcurrentReadsAreSerialized),
    ("Process journal ClearDuringProbeDoesNotResurrect", LocalGameProcessJournalTests.ClearDuringProbeDoesNotResurrect),
    ("Process journal AccountAndVersionDoNotDriveLifecycle", LocalGameProcessJournalTests.AccountAndVersionDoNotDriveLifecycle),
    ("Process journal DisposalDoesNotEmitExitOrOwnJournal", LocalGameProcessJournalTests.DisposalDoesNotEmitExitOrOwnJournal),
    ("Process journal StorageAndVersionFailuresDoNotBreakObservation", LocalGameProcessJournalTests.StorageAndVersionFailuresDoNotBreakObservation),
    ("Process journal BackwardClockAndSharedGameLogJournal", LocalGameProcessJournalTests.BackwardClockAndSharedGameLogJournal),
    ("GameLog journal WarmupThenRealEvents", GameLogJournalSourceTests.WarmupThenRealEvents),
    ("GameLog crash merge same read and presentation", GameLogJournalSourceTests.CrashMergeSameRead),
    ("GameLog crash merge across reads", GameLogJournalSourceTests.CrashMergeAcrossReads),
    ("GameLog crash merge inclusive anchor window", GameLogJournalSourceTests.CrashMergeInclusiveWindow),
    ("GameLog crash merge missing FatalCollision", () => GameLogJournalSourceTests.CrashMergeFallback("missing collision")),
    ("GameLog crash merge missing ClearDriver", () => GameLogJournalSourceTests.CrashMergeFallback("missing release")),
    ("GameLog crash merge missing death", () => GameLogJournalSourceTests.CrashMergeFallback("missing death")),
    ("GameLog crash merge missing Vehicle Destroyed", () => GameLogJournalSourceTests.CrashMergeFallback("missing destroyed")),
    ("GameLog crash merge ClearDriver outside window", () => GameLogJournalSourceTests.CrashMergeFallback("outside window")),
    ("GameLog crash merge same model different instance", () => GameLogJournalSourceTests.CrashMergeFallback("other instance")),
    ("GameLog crash merge other owner GEID", () => GameLogJournalSourceTests.CrashMergeFallback("other owner")),
    ("GameLog crash merge other player death", () => GameLogJournalSourceTests.CrashMergeFallback("other player death")),
    ("GameLog crash merge passenger", () => GameLogJournalSourceTests.CrashMergeFallback("passenger")),
    ("GameLog crash merge PlayerPilot zero", () => GameLogJournalSourceTests.CrashMergeFallback("non-pilot collision")),
    ("GameLog crash merge unrelated entry immediate", GameLogJournalSourceTests.CrashMergeUnrelatedEntryIsImmediate),
    ("GameLog crash merge legacy timeout", GameLogJournalSourceTests.CrashMergeLegacyTimeout),
    ("GameLog crash merge flush after clear", () => GameLogJournalSourceTests.CrashMergeFlushOnBoundary("clear")),
    ("GameLog crash merge flush on identity change", () => GameLogJournalSourceTests.CrashMergeFlushOnBoundary("identity")),
    ("GameLog crash merge flush on source change", () => GameLogJournalSourceTests.CrashMergeFlushOnBoundary("source")),
    ("GameLog crash merge startup replay silent", GameLogJournalSourceTests.CrashMergeWarmupIsSilent),
    ("Quantum point numbers never reach users", QuantumPointNumberTests.Run),
    ("Quantum own ship rejects unrelated arrivals", QuantumOwnShipTests.OtherShipWithoutNavigation),
    ("Quantum own ship matches recent local navigation", QuantumOwnShipTests.MatchingNavigation),
    ("Quantum own ship accepts current ship without navigation", QuantumOwnShipTests.CurrentShipWithoutNavigation),
    ("Quantum own ship accepts arrival after control release", QuantumOwnShipTests.ReleasedControlWithoutNavigation),
    ("Quantum own ship rejects arrival after navigation then exit", QuantumOwnShipTests.NavigationThenExitRejectsArrival),
    ("Quantum own ship rejects arrival after driving then exit", QuantumOwnShipTests.DrivingThenExitRejectsArrival),
    ("Quantum own ship ground inventory invalidates proof", QuantumOwnShipTests.GroundInventoryRejectsLaterArrival),
    ("Quantum own ship inventory confirms accepted arrival", QuantumOwnShipTests.InventoryConfirmsAcceptedArrival),
    ("Quantum own ship foreign exit and inventory preserve proof", QuantumOwnShipTests.ForeignExitAndInventoryPreserveProof),
    ("Quantum own ship foreign-owned channel exit revokes proof", QuantumOwnShipTests.ForeignOwnedChannelExitRevokesProof),
    ("Quantum own ship ClearDriver respects Core disembarkation", QuantumOwnShipTests.ClearDriverRespectsCoreDisembarkation),
    ("Quantum own ship reboarding cannot restore old target", QuantumOwnShipTests.ReboardingDoesNotRestoreOldTarget),
    ("Quantum own ship DifferentChannelCannotRestoreExitedInstance", QuantumOwnShipTests.DifferentChannelCannotRestoreExitedInstance),
    ("Quantum own ship DifferentChannelCannotRestoreInventoryInstance", QuantumOwnShipTests.DifferentChannelCannotRestoreInventoryInstance),
    ("Quantum own ship SameInstanceDrivingRestoresArrival", QuantumOwnShipTests.SameInstanceDrivingRestoresArrival),
    ("Quantum own ship SameInstanceNavigationRestoresArrival", QuantumOwnShipTests.SameInstanceNavigationRestoresArrival),
    ("Quantum own ship different-model exit preserves current journey", QuantumOwnShipTests.DifferentModelExitPreservesCurrentJourney),
    ("Quantum own ship matching or unknown exit revokes current journey", QuantumOwnShipTests.MatchingOrUnknownModelExitRevokesCurrentJourney),
    ("Quantum own ship different-model exit revokes only matching LastKnown", QuantumOwnShipTests.DifferentModelExitRevokesOnlyMatchingLastKnown),
    ("Quantum own ship weak control cannot restore revoked instance", QuantumOwnShipTests.WeakControlCannotRestoreRevokedInstance),
    ("Quantum own ship two journeys confirm inventory locations", QuantumOwnShipTests.TwoJourneysWithInventoryConfirmation),
    ("Quantum passenger channel rejects matching model without instance", QuantumOwnShipTests.PassengerChannelRejectsMatchingModelWithoutInstance),
    ("Quantum passenger channel rejects different model", QuantumOwnShipTests.PassengerChannelRejectsDifferentModel),
    ("Quantum passenger channel exit rejects matching model", QuantumOwnShipTests.PassengerChannelExitRejectsMatchingModel),
    ("Quantum passenger channel rejects conflicting instance", QuantumOwnShipTests.PassengerChannelRejectsConflictingInstance),
    ("Quantum passenger inventory revokes channel", QuantumOwnShipTests.PassengerInventoryRevokesChannel),
    ("Quantum own ship rejects expired or future navigation", QuantumOwnShipTests.ExpiredOrFutureNavigation),
    ("Quantum own ship requires instance identity", QuantumOwnShipTests.MissingInstanceNeverAccepted),
    ("Quantum own ship rejection preserves navigation", QuantumOwnShipTests.ForeignArrivalPreservesNavigation),
    ("Quantum own ship uses latest navigation", QuantumOwnShipTests.LatestNavigationWins),
    ("Quantum own ship repeated navigation refreshes proof", QuantumOwnShipTests.RepeatedNavigationRefreshesProof),
    ("Quantum own ship clears evidence at session boundaries", QuantumOwnShipTests.SessionBoundariesClearNavigation),
    ("Quantum own ship bounds LastKnown fallback", QuantumOwnShipTests.RecentLastKnownShipOnly),
    ("GameLog journal LifeEvidenceUsesSameParser", GameLogJournalSourceTests.LifeEvidenceUsesSameParser),
    ("GameLog journal InvalidIdentityAndAccountDoNotCommit", GameLogJournalSourceTests.InvalidIdentityAndAccountDoNotCommit),
    ("GameLog journal PauseResetAndPartialLines", GameLogJournalSourceTests.PauseResetAndPartialLines),
    ("GameLog catalog synthetic and absent data", GameLogLocationCatalogTests.SyntheticAndAbsentCatalog),
    ("GameLog catalog Kinga quantum target", GameLogLocationCatalogTests.KingaQuantumTarget),
    ("GameLog catalog supplement aliases", GameLogLocationCatalogTests.SupplementAliases),
    ("GameLog catalog Stanton relay names with legacy list", GameLogLocationCatalogTests.StationAliasesWithCompatibilityNames),
    ("GameLog disconnect reason and quit merge", () => { DisconnectReasonTests.Verify(); return Task.CompletedTask; }),
    ("GameLog journal ServerNavigationAndPrivateProjection", GameLogJournalSourceTests.ServerNavigationAndPrivateProjection),
    ("GameLog journal ClearAndAccountRace", GameLogJournalSourceTests.ClearAndAccountRace),
    ("GameLog journal RecoveryAndBoundedQueue", GameLogJournalSourceTests.RecoveryAndBoundedQueue),
    ("GameLog journal WpfPresentationParity", GameLogJournalSourceTests.WpfPresentationParity),
    ("GameLog journal MultiReadBatchPreservesEvents", GameLogJournalSourceTests.MultiReadBatchPreservesEvents),
    ("Local clear confirms device scope and uses shared writer", LocalEventClearBridgeTests.ExactScopeConfirmationAndSharedOwner),
    ("Local clear cancellation and disposal preserve records", LocalEventClearBridgeTests.CancellationAndDisposedAreNotSuccess),
    ("Shared WPF journal retains rules and one writer", SharedLocalEventJournalTests.ReusesWpfRulesAndSingleWriter),
    ("Navigation journal suppresses interleaved confirmations", SharedLocalEventJournalTests.InterleavedNavigationDuplicates),
    ("Shared journal clear commits primary and backup", SharedLocalEventJournalTests.ClearCommitsBothFilesAndNeverResurrects),
    ("Shared journal clear failures retain history", SharedLocalEventJournalTests.FailureAndCancellationKeepReadableHistory),
    ("Shared journal handles backup and corruption honestly", SharedLocalEventJournalTests.BackupOnlyAndCorruptionAreHonest),
    ("Shared journal queued saves do not resurrect cleared history", SharedLocalEventJournalTests.PendingPersistsCannotRestorePreClearState),
    ("Local event export has exact route and device scope", LocalEventExportTests.CompositeAndAccountlessPolicy),
    ("Local event export writes complete fresh UTF8 history", LocalEventExportTests.ExportsFreshCompleteHistoryWithBom),
    ("Local event export handles empty corrupt and backup sources", LocalEventExportTests.MissingEmptyCorruptAndBackup),
    ("Local event export rejects cancelled stale and cleared snapshots", LocalEventExportTests.CancelSwitchAndChangedSourceWriteNothing),
    ("Local event export protects destinations and failed commits", LocalEventExportTests.DestinationProtectionAndFailedCommit),
    ("Local event export serializes pickers and cancels lifetime", LocalEventExportTests.BusyCancellationAndDispose),
    ("Local event export validates device scoped requests", LocalEventExportTests.StrictDeviceScopeAndCancelledRequests),
    ("Local journal supports BOM and rejects torn writer reads", LocalEventJournalReaderTests.Utf8BomAndBusyWriterAreHandled),
    ("Local journal distinguishes missing and unreadable", LocalEventJournalReaderTests.MissingAndMalformedRemainDistinct),
    ("Local journal preserves WPF history without rewriting", LocalEventJournalReaderTests.WpfCompatibilityRetentionFilteringAndNoRewrite),
    ("Local journal reports backup without restoring", LocalEventJournalReaderTests.BackupIsExplicitAndNeverRestored),
    ("Local journal preserves identity dedup and bounded history", LocalEventJournalReaderTests.IdentityDedupAndBoundedLatestHistory),
    ("Local journal rejects untrusted and oversized data", LocalEventJournalReaderTests.LargeOrUntrustedDataDoesNotBecomeExportable),
    ("Blueprint records Bridge large-frame paging", BlueprintRecordsTests.BridgeLargeFramePaging),
    ("Local blueprint records storage, live, import and bridge", BlueprintRecordsTests.Run),
    ("Local mission records storage, live, import and bridge", LocalMissionRecordsTests.Run),
    ("Local detailed records replay corrupt UTF-8 and rotated logs through the live reader and archive scanner", LocalDetailedGameplayRecordsTests.RawReaderReplay),
    ("Local detailed records preserve LF delivery for existing live consumers", LocalDetailedGameplayRecordsTests.LegacyLfDelivery),
    ("Local detailed records keep the file fingerprint across a game quit", LocalDetailedGameplayRecordsTests.QuitKeepsFileFingerprint),
    ("Local detailed records match a destroyed vehicle owner given as the numeric playerGEID", LocalDetailedGameplayRecordsTests.DestroyedOwnerIsNumericPlayerId),
    ("Local detailed records count a routed ship without any seat log", LocalDetailedGameplayRecordsTests.RoutedShipCountsWithoutSeatLog),
    ("Journal month and history ignore archived logs", LocalDetailedGameplayRecordsTests.JournalIgnoresArchives),
    ("Local detailed records reject oversized and invalid archive evidence before any write", LocalDetailedGameplayRecordsTests.InvalidArchiveEvidence),
    ("Local detailed records unassign former ships after a partial hangar scan", LocalDetailedGameplayRecordsTests.PartialHangarUnassign),
    ("Local detailed records report archives held open by a writer", LocalDetailedGameplayRecordsTests.ArchiveWriteSharing),
    ("Local detailed records defer ship labels while archive batches are running", LocalDetailedGameplayRecordsTests.ImportLabelBoundary),
    ("Local detailed records retain pending legs after an unrelated channel exit", LocalDetailedGameplayRecordsTests.UnrelatedExit),
    ("Local detailed records serialize ship bridge requests and fixture responses", LocalDetailedGameplayRecordsTests.SerializedBridgeFixture),
    ("Local detailed records recheck hangar changes and preserve removed and cleared bindings", LocalDetailedGameplayRecordsTests.InventoryCommit),
    ("Local detailed records isolate W1 saves and backfill from W2 faults and repair projections", LocalDetailedGameplayRecordsTests.FileIsolationAndRecovery),
    ("Local detailed records keep driver dates without channels and persist canonical locations", LocalDetailedGameplayRecordsTests.NoChannelAndCanonicalPlaces),
    ("Local detailed records retain labels after eviction and compact expired receipts", LocalDetailedGameplayRecordsTests.StableLabelsAndRetention),
    ("Local detailed records batch backfills and reject late commits after stop switch or disable", LocalDetailedGameplayRecordsTests.LateCommitAndBatchBoundaries),
    ("Local detailed records parse modern and legacy gameplay formats", LocalDetailedGameplayRecordsTests.Formats),
    ("Local detailed records discard interrupted flight legs", LocalDetailedGameplayRecordsTests.InterruptedLegs),
    ("Local detailed records deduplicate verified archive replays", LocalDetailedGameplayRecordsTests.ArchiveReplay),
    ("Local detailed records match the shared flight bridge fixture", LocalDetailedGameplayRecordsTests.BridgeFixture),
    ("Local detailed records and account isolation", LocalDetailedRecordsTests.Run),
    ("Local detailed records inherit local onboarding opt-out after online installation", FirstUseBusinessOwnerTests.LocalDetailedRecordsLocalFinish),
    ("Local detailed records inherit offline onboarding opt-in without notice", FirstUseBusinessOwnerTests.LocalDetailedRecordsOfflineFinish),
    ("Local detailed records save online onboarding choice to the installed account", FirstUseBusinessOwnerTests.LocalDetailedRecordsOnlineFinish),
    ("Local detailed records online opt-out survives a failed device completion", FirstUseBusinessOwnerTests.LocalDetailedRecordsAfterFailedCompletion),
    ("Local detailed records online write failure leaves no completion and resumes onboarding", FirstUseBusinessOwnerTests.LocalDetailedRecordsWriteFailure),
    ("Local detailed records online opt-out resolves an unconfirmed account choice", FirstUseBusinessOwnerTests.LocalDetailedRecordsRepairUnconfirmed),
    ("Local detailed records online finish and later account inheritance without a records module", FirstUseBusinessOwnerTests.LocalDetailedRecordsFinishWithoutModule),
    ("Local detailed records device choice write failure without a records module leaves no receipt", FirstUseBusinessOwnerTests.LocalDetailedRecordsDeviceWriteFailureWithoutModule),
    ("Local detailed records online finish rejects a read-only account choice", FirstUseBusinessOwnerTests.LocalDetailedRecordsReadOnly),
    ("Local detailed records online finish preserves an explicit settings opt-in", FirstUseBusinessOwnerTests.LocalDetailedRecordsPreserveExplicitOn),
    ("Local detailed records accepted choice survives restart before activation", FirstUseLocalRecordsChoiceTests.AcceptedChoiceBeforeActivation),
    ("Local detailed records online opt-out replaces inherited on", FirstUseBusinessOwnerTests.LocalDetailedRecordsReplaceInheritance),
    ("Local detailed records online opt-out replaces inherited on after restart", FirstUseBusinessOwnerTests.LocalDetailedRecordsReplaceInheritanceAfterRestart),
    ("Local detailed records returning startup preserves explicit on", FirstUseBusinessOwnerTests.LocalDetailedRecordsReturningStartupOn),
    ("Local detailed records returning startup preserves explicit off", FirstUseBusinessOwnerTests.LocalDetailedRecordsReturningStartupOff),
    ("Local detailed records returning online finish without a choice preserves inheritance", FirstUseBusinessOwnerTests.LocalDetailedRecordsReturningFinishWithoutChoice),
    ("Local detailed records preserve existing choices and keep account edits separate", FirstUseLocalRecordsChoiceTests.AccountIsolation),
    ("Local detailed records pause for corrupt or unknown device choices", FirstUseLocalRecordsChoiceTests.UnconfirmedDeviceChoice),
    ("Local detailed records pause after losing the first device choice", FirstUseLocalRecordsChoiceTests.MissingFirstDeviceChoice),
    ("Local detailed records persist the upgrade receipt after a write failure", FirstUseLocalRecordsChoiceTests.NoticeReceiptRecovery),
    ("Local detailed records retain ship instances across assignment and replacement", LocalDetailedShipRecordsTests.Assignment),
    ("Local detailed records persist opaque ship references by account", LocalDetailedShipRecordsTests.ShipStorage),
    ("Contract collaboration records stay in log recognition outside the inbox", ContractCollaborationNoticeTests.VerifyAsync),
    ("Contract outcome notices: completion time, record, failure and merge", ContractOutcomeNoticeTests.VerifyAsync),
    ("Contract history clear invalidates objective text", LocalContractHistoryTests.ClearInvalidatesObjectiveText),
    ("Contract history continuation clear invalidates objective text", LocalContractHistoryTests.ContinuationClearInvalidatesObjectiveText),
    ("Contract history missing contracts preserves unavailable legacy read", LocalContractHistoryTests.MissingContractsPreserveUnavailableLegacyRead),
    ("Contract history missing contracts preserves unavailable legacy export", LocalContractHistoryTests.MissingContractsPreserveUnavailableLegacyExport),
    ("Contract history retries leases without blocking Observe", LocalContractHistoryTests.LeaseRetryAndNonBlockingObserve),
    ("Contract history reports source failures in reads and exports", LocalContractHistoryTests.SourceAvailabilityReadAndExport),
    ("Contract history recovers after background faults", LocalContractHistoryTests.BackgroundFaultRecovers),
    ("Contract history pending retirement switch close and dispose complete", LocalContractHistoryTests.PendingRetirementAndDispose),
    ("Contract history clear during backoff prevents retry commit", LocalContractHistoryTests.ClearDuringBackoffPreventsRetryCommit),
    ("Contract history clear barrier rejects old reads and queued retries", LocalContractHistoryTests.ClearBarrierAndScope),
    ("Contract history queue is bounded and seen requires commit", LocalContractHistoryTests.QueueBoundAndUncommittedDedup),
    ("Contract history faults preserve independent achievements and authority cancellation", LocalContractHistoryTests.HistoryFaultsPreserveAuthority),
    ("Contract history production callers share one owner and clear barrier", ContractAchievementTests.LocalHistoryProductionComposition),
    ("Contract history real reader clear prevents original batch commit", ContractAchievementTests.LocalHistoryReadClearCommit),
    ("Contract history uses real parsed timeline", LocalContractHistoryTests.RealTimeline),
    ("Contract history historical acceptance admits live evidence", LocalContractHistoryTests.HistoricalAcceptanceLiveEvidence),
    ("Contract history corrupt source preserves legacy operations", LocalContractHistoryTests.CorruptContractsDoNotBlockLegacy),
    ("Contract history records completed named stages and whole endings", LocalContractHistoryTests.StageTextAndOutcomes),
    ("Contract history preserves legacy reads and recovery states", LocalContractHistoryTests.MissingCorruptRecoveryAndLegacy),
    ("Contract history merges sort pages revisions and category", LocalContractHistoryTests.MergePaginationRevisionAndFilter),
    ("Contract history clears both stores and isolates failures", LocalContractHistoryTests.ClearIsolationAndWriteFailure),
    ("Contract diagnostics", ContractAchievementTests.Diagnostics),
    ("Contract achievement host groups (contract-host-only)", RunContractHostTests),
    ("Contract achievement settlement: recent 400 retries and safe diagnostics", ContractAchievementTests.RecentRejection),
    ("Contract achievement settlement: ordered gauntlet retries and release", ContractAchievementTests.GauntletQueue),
    ("Contract achievement settlement: gauntlet acknowledgement", ContractAchievementTests.GauntletObservation),
    ("Contract notification lines: live and archive three-line title", ContractAchievementTests.ThreeLineTitle),
    ("Contract notification lines: interrupted titles and length limit", ContractAchievementTests.InterruptedTitle),
    ("Contract notification lines: Hyperion three-line arrival", ContractAchievementTests.HyperionThreeLineArrival),
    ("Hyperion accepts appended during pending owner recovery", ContractAchievementTests.HyperionPendingOwner),
    ("Local history paginates and filters within bounds", LocalEventHistoryBridgeTests.PaginationAndFilter),
    ("Local history rejects mixed revisions", LocalEventHistoryBridgeTests.RevisionChangesNeverMixPages),
    ("Local history preserves missing corrupt and backup states", LocalEventHistoryBridgeTests.MissingCorruptBackupAndRejectedQueries),
    ("Local history rejects cancelled stale and disposed reads", LocalEventHistoryBridgeTests.CancellationGenerationAndDispose),
    ("Local game events have an independent overlay source", LocalGameOverlayEventTests.Verify),
    ("Continuous play passive card, quiet bypass and rollback compatibility", ContinuousPlayCardTests.Run),
    ("Visor size of a preset never saved follows the screen", OverlayVisorAutoSizeTests.Run),
    ("Play reminder preserves WPF defaults and repeat", ContinuousPlayReminderTests.DefaultsAndRepeat),
    ("Play reminder disabling and reenabling", ContinuousPlayReminderTests.DisabledAndReenabled),
    ("Play reminder interval changes", ContinuousPlayReminderTests.IntervalChangeUsesSessionAndLastAccepted),
    ("Play reminder short restart and 15 minute reset", ContinuousPlayReminderTests.ShortRestartAndFifteenMinuteReset),
    ("Play reminder restores checkpoint", ContinuousPlayReminderTests.RestartRecoversCheckpoint),
    ("Play reminder suppression and failure backoff", ContinuousPlayReminderTests.SuppressionAndFailureAreBounded),
    ("Play reminder unknown and storage failure", ContinuousPlayReminderTests.UnknownAndStorageFailureDoNotNotify),
    ("Play reminder save invalidates pending queue", ContinuousPlayReminderTests.SaveInvalidatesPendingQueue),
    ("Play reminder Bridge revision and device scope", ContinuousPlayReminderTests.BridgePersistsWithRevisionAndRejectsAccount),
    ("Play reminder WPF file compatibility", ContinuousPlayReminderTests.WpfSettingsCompatibilityAndCorruption),
    ("Device audio preferences, integrity, gain and scoped preview", NotificationAudioTests.Run),
    ("Room audio observes authenticated fresh events without replay", RoomAudioTests.Run),
    ("Core room invitations and join requests reach the room sound and reminder card", CoreSpaceReminderTests.Run),
    ("Trade Windows notifications use live pushes with privacy and account fencing", TradeNotificationTests.Run),
    ("Direct message notice source suppresses history, own sends and stale accounts", DirectMessageNotificationObserverTests.Run),
    ("Local notification settings persist and gate authenticated room reminders", NotificationSettingsTests.Run),
    ("0.7.3 card preferences keep a separate file and switch Windows cards on once", NotificationCardPreferencesTests.Run),
    ("0.7.3 activity cards: the third member onward within a minute shares one card", PlayerActivityGroupTests.Run),
    ("0.7.4 main fleet activity cards: own key default on, 2-person groups, 5-minute grouped cap", PlayerActivityOfficialFleetTests.Run),
    ("CX-0742 role edit projection: reasons and compatibility", OfficialFleetRoleEditProjectionTests.ReasonsAndCompatibility),
    ("CX-0742 connected projection: counts privacy and scope", OfficialFleetConnectedProjectionTests.CountsPrivacyAndScope),
    ("CX-0742 connected projection: Host fences and identity batches", OfficialFleetReadTests.ConnectedProjectionHostFencesAndBatches),
    ("CX-0742 connected cards: fleet beyond one page still presents card", OfficialFleetConnectedActivityTests.FleetBeyondOnePageStillPresentsCard),
    ("CX-074 fleet cards: subscription and fallback", OfficialFleetConnectedActivityTests.SubscriptionAndFallback),
    ("CX-074 fleet cards: complete snapshots and cards", OfficialFleetConnectedActivityTests.CompleteSnapshotsAndCards),
    ("CX-074 fleet cards: friend priority", OfficialFleetConnectedActivityTests.FriendsKeepPriority),
    ("CX-074 fleet cards: friend offline before fleet drop", OfficialFleetConnectedActivityTests.FriendOfflineBeforeFleetDrop),
    ("CX-074 fleet cards: fleet drop before friend offline", OfficialFleetConnectedActivityTests.FleetDropBeforeFriendOffline),
    ("CX-074 fleet cards: failed lookup keeps budget", OfficialFleetConnectedActivityTests.FailedLookupKeepsBudget),
    ("CX-074 fleet cards: bounded identity lookups", OfficialFleetConnectedActivityTests.BoundedIdentityLookups),
    ("CX-074 fleet cards: identity revocation and expiry", OfficialFleetConnectedActivityTests.IdentityRevocationAndExpiry),
    ("CX-074 fleet cards: in-flight authorization cannot undo revocation", OfficialFleetConnectedActivityTests.InFlightAuthorizationCannotUndoRevocation),
    ("CX-074 fleet cards: forward UTC expiry survives rollback", OfficialFleetConnectedActivityTests.ForwardUtcExpirySurvivesRollback),
    ("CX-074 fleet cards: account and generation fences", OfficialFleetConnectedActivityTests.AccountAndGenerationFences),
    ("CX-074 fleet cards: real member page fallback and takeover", OfficialFleetReadTests.ConnectedActivityTakesOverRealMemberPage),
    ("0.7.3 overlay v2 storage: own folder from defaults, earlier files untouched", OverlayVisorSwitchTests.Run),
    ("0.7.4 W5 visor appearance storage: 夜影 kept through a 0.7.3 save, earlier 夜影 switched once", OverlayVisorAppearanceStoreTests.Run),
    ("0.7.3 visor rollback: v2 documents stay 0.7.2.1-readable", OverlayVisorRollbackTests.Run),
    ("Desktop notification tickets enforce privacy, expiry and single delivery", DesktopNotificationTests.Run),
    ("Friend publication gates consent and retires uncertain sessions", FriendSharingPublicationTests.Verify),
    ("Friend sharing runtime binds real source lifecycle and remote policy", FriendSharingRuntimeTests.Run),
    ("FriendSharing privacy withdraws immediately and restarts when visible", FriendSharingRuntimeTests.VerifyVisibilityStops),
    ("FriendSharing privacy withdraws in the same tick when publish fails", FriendSharingRuntimeTests.VerifyExceptionalPublishWithdrawal),
    ("FriendSharing privacy withdraws stopped sessions during relay grace", FriendSharingRuntimeTests.VerifyStopGrace),
    ("FriendSharing privacy sends offline on explicit stop and after narrowing", FriendSharingRuntimeTests.VerifyExplicitVisibilityStops),
    ("Sharing defaults save absent policies and preserve publication consent", SharingDefaultsTests.Run),
    ("Community roster handle source preserves SCM spelling", CommunityWpfS2RosterOrderTests.VerifyScmRosterHandle),
    ("Community roster handle source falls back to relay spelling", CommunityWpfS2RosterOrderTests.VerifyRelayOnlyHandle),
    ("Community roster preserves the visible RSI handle casing", CommunityWpfS2RosterOrderTests.VerifyDisplayHandle),
    ("Community roster handle casing uses pinned later pages without revealing hidden handles", CommunityWpfS2RosterOrderTests.VerifyLaterPageHandle),
    ("Game ID settings reuse guarded profile transport without unrelated writes", GameIdSettingsTests.Run),
    ("SCM Handle privacy uses Java consent and preserves account authority", LegacyPasswordLoginTests.ScmHandlePrivacy),
    ("Room pause without policy persists and retries failed storage", SharingReviewRegressionTests.M04k),
    ("Room pause restart and admission timeout retry", SharingReviewRegressionTests.M04j),
    ("Cross-publisher pause, final admission and empty handle withdrawal", SharingReviewRegressionTests.M04h),
    ("Invisible observations survive missing presence and owner changes", SharingReviewRegressionTests.M04g),
    ("Privacy visibility observations persist across every read boundary", SharingReviewRegressionTests.M04f),
    ("Invisible snapshots, clear backoff and refresh rejection", SharingReviewRegressionTests.M04e),
    ("Privacy publication projects independent realtime axes without inventory writes", PrivacyPublicationTests.Projection),
    ("Queued friend and organization writes recheck game evidence", PrivacyPublicationTests.QueuedGameEvidenceIsRechecked),
    ("Privacy publication requires explicit consent and retries withdrawal only", PrivacyPublicationTests.Lifecycle),
    ("Privacy publication serializes stop after in-flight writes", PrivacyPublicationTests.Ordering),
    ("Privacy publication validates S2 group ownership and policy acknowledgement", PrivacyPublicationTests.Wire),
    ("Official fleet diagnostic operation names", OfficialFleetDiagnosticOperationNames),
    ("Organization sharing binds membership, preserves account grants and verifies acknowledgments", CommunitySharingTests.Verify),
    ("Communities bounded reads and scoped membership commands", CommunityClientTests.Verify),
    ("SCM community omitted logos retain bounded media loading", CommunityDeferredLogoTests.Verify),
    ("SCM account and sharing identity policy agree before game launch", () => { CompatibilityPublicationIdentityTests.Verify(); return Task.CompletedTask; }),
    ("Player activity target overrides and migration", PlayerActivityTargetTests.Run),
    ("Player activity sources require complete authorized identities", PlayerActivitySourcesTests.Verify),
    ("Player activity preserves every real transition without replay", PlayerActivityTransitionReliabilityTests.Run),
    ("Player activity settles offline for 20 seconds and suppresses brief reconnects", PlayerActivityOfflineSettleTests.Run),
    ("Background social activity observes friends without a page", LegacyPasswordLoginTests.VerifyBackgroundPlayerActivity),
    ("Manual presence shares publication gate and preserves consent", ManualPresenceIntegrationTests.Verify),
    ("SCM realtime Host lifecycle and authority observation", ScmRealtimeLifecycleTests.Verify),
    ("SCM hall realtime wire protocol and heartbeat", ScmHallRealtimeTests.Protocol),
    ("SCM hall realtime ticket backoff and authorization refusal", ScmHallRealtimeTests.TicketFailures),
    ("SCM hall realtime refusal retries slowly and names its reason", ScmHallRealtimeTests.RefusalBackoff),
    ("SCM hall realtime projection privacy", ScmHallRealtimeTests.Projection),
    ("SCM hall realtime station dispatch and disconnect", ScmHallRealtimeTests.HostInbox),
    ("Windows token vault lease and commit under concurrency", WindowsTokenVaultConcurrencyTests.Verify),
    ("Store commits under lease-free readers", StoreFileCommitTests.Verify),
    ("Realtime client retries after an unexpected attempt failure", RealtimeClientRecoveryTests.Verify),
    ("Direct message push hints preserve REST authority and legacy fallback", DirectMessageRealtimeHintTests.Verify),
    ("Community WPF S2 membership and roster read compatibility", CommunityWpfS2Tests.Verify),
    ("Community WPF S2 discovery preserves filters and public visibility", CommunityWpfS2DiscoveryTests.Verify),
    ("Image cache directory references rebind after actual Native maintenance", CommunityWpfS2DiscoveryTests.ImageMaintenanceReferences),
    ("Community WPF S2 multi-organization admission preserves other memberships", CommunityWpfS2DiscoveryTests.AdmissionCommands),
    ("Community WPF S2 chat and announcements reuse existing reads", CommunityWpfS2CommunicationTests.Verify),
    ("Community WPF S2 communication writes reuse original receipts", CommunityWpfS2WriteTests.Verify),
    ("Community WPF S2 ships preserve instances and existing filters", CommunityWpfS2ShipTests.Verify),
    ("Community WPF S2 admission reuses original membership flow", CommunityWpfS2AdmissionTests.Verify),
    ("Community WPF S2 invitations reuse original preview and confirmed admission", CommunityWpfS2InviteTests.Verify),
    ("Community WPF S2 ordinary exit verifies identity and never replays uncertainty", CommunityWpfS2LeaveTests.Verify),
    ("Community WPF S2 creation reuses the original snapshot contract and confirms ownership", CommunityWpfS2CreationTests.Verify),
    ("Community WPF S2 invitation cards reuse original generation and chat routes without unsafe replay", CommunityWpfS2InvitationSendTests.Verify),
    ("Community WPF S2 profile editing reuses the original full update without unsafe replay", CommunityWpfS2ProfileTests.Verify),
    ("Community WPF S2 admissions expose bounded management and reuse original decisions", CommunityWpfS2ManagementTests.Verify),
    ("Community WPF S2 governance preserves original permissions and one-shot mutations", CommunityWpfS2GovernanceTests.Verify),
    ("Community creation preserves WPF options and never replays an uncertain write", CommunityCreationClientTests.Verify),
    ("Community writes explain relay 428 and named 409 identity refusals without forwarding relay text", CommunityRelayRefusalTests.Verify),
    ("CX-L13 workspace member identity survives authorization lease expiry", CommunityMemberReferenceTests.WorkspaceLease),
    ("CX-L13b invisible announcement authors omit retained member references", CommunityMemberReferenceAuthorTests.InvisibleAnnouncementAuthors),
    ("CX-L13b full mapping reuses oldest member before adding a new member", CommunityMemberReferenceTests.CapacityReusesOldestBatch),
    ("CX-L13b official chat messages and author updates share usable sender references", CommunityMemberReferenceAuthorTests.ChatReferencesAgree),
    ("CX-L13 ships announcements and chat reuse workspace member identity", CommunityMemberReferenceTests.OtherIssuers),
    ("CX-L13 rejected reads cannot renew member authorization", CommunityMemberReferenceTests.RejectedReadsDoNotRenew),
    ("CX-L13 member references isolate organization and account generation", CommunityMemberReferenceTests.Isolation),
    ("CX-L13 leaving retires retained identities before rejoining", CommunityMemberReferenceTests.LeaveClears),
    ("CX-L13 member identities have sliding 24 hour retention", CommunityMemberReferenceTests.Retention),
    ("CX-L13 member identity capacity and disposal stay bounded", CommunityMemberReferenceTests.Capacity),
    ("CX-L13 official author identity lookup cannot authorize media", CommunityMemberReferenceTests.AuthorLookupDoesNotAuthorize),
    ("Community workspace protects identity, scope, pagination and media chunks", CommunityWorkspaceClientTests.Verify),
    ("Community member avatars legacy batch reads the roster once", CommunityMemberAvatarsTests.LegacyBatch),
    ("Community member avatars share four relay reads across batches", CommunityMemberAvatarsTests.ModernConcurrency),
    ("Community member avatars reject malformed and foreign references before HTTP", CommunityMemberAvatarsTests.Rejections),
    ("Community member avatars isolate missing and broken pictures", CommunityMemberAvatarsTests.ItemOutcomes),
    ("Community member avatars fail the whole batch on 401 and 403", CommunityMemberAvatarsTests.Denied),
    ("Community member avatars withdraw a batch overtaken by leaving", CommunityMemberAvatarsTests.LeaveDuringRead),
    ("Community member avatars keep large batches below the Bridge limit", CommunityMemberAvatarsTests.LargePictures),
    ("Community member avatars return without a stuck picture", CommunityMemberAvatarsTests.SlowPicture),
    ("Room and workspace ship labels use the Native vocabulary without expanding sharing", RuntimeShipLabelsTests.Verify),
    ("Community logs preserve bounded history, scope and single-attempt deletion", CommunityLogsClientTests.Verify),
    ("Community disband preserves credential authority and single-attempt confirmation", CommunityDisbandClientTests.Verify),
    ("Official chat archive keeps identities out of durable display", OfficialFleetChatArchiveTests.RunIsolated),
    ("Community chat preserves scoped pages and bounded original details", CommunityChatClientTests.Verify),
    ("Community chat polling renews only current scoped message references", CommunityChatClientTests.VerifyReadLeaseRenewal),
    ("Community announcements preserve scoped history and bounded original avatars", CommunityAnnouncementsClientTests.Verify),
    ("Community ships preserve private scoped instances and coherent pages", CommunityShipsClientTests.Verify),
    ("Official announcement native codec rejects uncorrelated outcomes", OfficialFleetAnnouncementManagementClientTests.RunAsync),
    ("Official announcement days are advertised only with the native resource",
        OrganizationActivitiesBridgeTests.AnnouncementDaysCapabilitiesAsync),
    ("Official fleet rally bridge keeps the counts-only projection", OfficialFleetRallyClientTests.RunAsync),
    ("Official fleet governance activation and account boundaries", OfficialFleetActivationClientTests.RunAsync),
    ("Official fleet projection negotiation preserves legacy Flutter shapes", OfficialFleetProjectionNegotiationTests.RunAsync),
    ("Official announcement durable recovery is protected bounded and non-replayed", OfficialFleetAnnouncementRecoveryTests.RunAsync),
    ("Community announcement writes bind intent and never replay uncertain operations", CommunityAnnouncementWriteClientTests.Verify),
    ("Community chat sending binds intent and reconciles lost replies without reposting", CommunityChatSendTests.Verify),
    ("Chat mentions and replies resolve leases, drop silently and keep account IDs in the Host", ChatMentionsTests.Verify),
    ("Community profile preserves WPF fields and protects scoped editing intents", CommunityProfileClientTests.Verify),
    ("Community hangar sharing preserves scoped explicit choices and verifies saves", CommunityHangarSharingClientTests.Verify),
    ("Community hangar sharing rejects a replaced membership before PUT", CommunityHangarSharingClientTests.VerifyMembershipChanged),
    ("Official own-sharing protects scoped inventory and one-shot grants", OfficialFleetHangarSharingClientTests.Run),
    ("Hangar sharing defaults preserve choices and publish once", HangarSharingDefaultsAndInventoryTests.DefaultsPreserveChoicesAndPublishOnce),
    ("Official hangar inventory uses published keys and a read-only cache", HangarSharingDefaultsAndInventoryTests.OfficialInventoryUsesPublishedKeysAndCachedObservation),
    ("Hangar sharing defaults never replace another route's published list", HangarSharingDefaultsAndInventoryTests.DefaultsNeverReplaceAnotherRoutesPublishedList),
    ("Official hangar sharing page keeps a null name for a missing ship", OfficialHangarBridgeWireTests.MissingShipKeepsNullName),
    ("Official public ships preserve typed source, identity deadlines and complete query semantics", OfficialFleetSharedShipsClientTests.Run),
    ("Official ships read failures clear presentation without claiming identity changes", OfficialFleetShipsReadFailureTests.Run),
    ("Hangar background publication retries only safe failures and cancels obsolete work", HangarAutoSyncTests.Verify),
    ("Hangar account copy uploads, restores only empty accounts and deletes on request", HangarCloudSyncTests.Verify),
    ("Visitor gameplay time publishes only the current SCM account snapshot", VisitorGameplayTimeTests.Run),
    ("Local hangar save returns before remote publication and emits an isolated refresh", HangarAutoSyncIntegrationTests.Verify),
    ("Community roles protect definitions, revisions and uncertain writes", CommunityRolesClientTests.Verify),
    ("Community member role assignment protects identities and uncertain writes", CommunityMemberRoleClientTests.Verify),
    ("Community member removal scopes confirmation and uncertain writes", CommunityMemberRemovalClientTests.Verify),
    ("Community ownership transfer scopes confirmation and uncertain writes", CommunityOwnershipTransferClientTests.Verify),
    ("Community ownership exit binds intent and never replays uncertain departure", CommunityOwnershipTransferClientTests.VerifyExit),
    ("Community invitation preview and admission use scoped non-replayed intents", CommunityInviteClientTests.Verify),
    ("Community management queues and applicant media are scoped and bounded", CommunityAdmissionsClientTests.Verify),
    ("Community admission commands recheck authority and never replay uncertain writes", CommunityAdmissionCommandTests.Verify),
    ("Community invitation generation reconciles the same durable intent and enforces card permission", CommunityInvitationGenerationTests.Verify),
    ("Community invitation delivery verifies server support and confirms without replay", CommunityInvitationDeliveryTests.Verify),
    ("Invitation send journal survives failures and restarts without automatic replay", InvitationSendWorkflowTests.Verify),
    ("Invitation account Bridge binds current identity and safely projects recovery", InvitationAccountBridgeTests.Verify),
    ("Privacy publication fails closed on invalid acknowledgements and unreadable policy", PrivacyPublicationTests.FailClosed),
    ("Privacy publication rejection uses long backoff and accurate status", PrivacyPublicationTests.RejectedBackoff),
    ("Consent conflict requires explicit local confirmation", ConsentChoiceChangedTests.Run),
    ("Verified local owner recovery resumes only remembered sharing", S2CompatibilityReadTests.VerifySharingAfterOwnerRecovery),
    ("Privacy publication production timer automatically recovers", PrivacyPublicationRecoveryTests.AutomaticTimerRecovery),
    ("Privacy publication HTTP restart and session recovery", PrivacyPublicationRecoveryTests.ServerAndSessionRecovery),
    ("Privacy publication session failure retains user consent", PrivacyPublicationRecoveryTests.SessionAndFailureBoundaries),
    ("Sharing status distinguishes causes and bounds authorized recovery", SharingStatusDetailTests.Run),
    ("Privacy publication healthy heartbeat is silent", PrivacyPublicationRecoveryTests.SilentHeartbeat),
    ("Host queue timeout preserves remembered sharing consent", LegacyPasswordLoginTests.PrivacyQueueTimeoutKeepsConsent),
    ("Privacy publication automatically recovers from transport loss", PrivacyPublicationRecoveryTests.TransientDisconnect),
    ("Privacy publication remembers explicit account consent across restart", PrivacyPublicationRecoveryTests.Restart),
    ("Privacy publication revoked consent stays stopped across restart", PrivacyPublicationRecoveryTests.RevokedConsentRestart),
    ("Privacy consent storage, revocation and invisibility remain account-scoped", PrivacyConsentTests.Verify),
    ("Privacy publication recovery preserves consent and security boundaries", PrivacyPublicationRecoveryTests.Guards),
    ("CX-CONSENT-FIX organization saves preserve consent and durable pause", LocalPrivacyConsentSaveTests.OrganizationSave),
    ("CX-CONSENT-FIX global off transition revokes consent and preserves pause", LocalPrivacyConsentSaveTests.GlobalTransitions),
            ("CONSENT-STATE #5: Guarded local privacy save accepts matching publication", LocalPrivacyPublicationGuardTests.MatchingPublicationSaves),
            ("CONSENT-STATE #5: Guarded local privacy save rejects a late pause or withdrawal", LocalPrivacyPublicationGuardTests.PauseOrWithdrawalBeforeCommitRejects),
            ("CONSENT-STATE #5: Guarded local privacy save rejects a different publication revision", LocalPrivacyPublicationGuardTests.DifferentPublicationRevisionRejects),
            ("CONSENT-STATE #23: Manual local privacy save does not read publication", LocalPrivacyPublicationGuardTests.ManualSaveIgnoresPublication),
            ("CONSENT-STATE #6: Invisible observation fences guarded file replacement retries", LocalPrivacyPublicationGuardTests.InvisibleObservationFencesReplacement),
            ("CONSENT-STATE #6: realtime invisible observed after final recheck blocks the guarded default", LocalPrivacyPublicationGuardTests.RealtimeInvisibleAfterFinalRecheckRejects),
            ("CONSENT-STATE #22: Privacy withdrawal while invisible cancels a queued D93 default", LocalPrivacyPublicationGuardTests.WithdrawWhileInvisibleDoesNotReleaseQueuedDefault),
            ("CONSENT-STATE #26: Hangar expansion rechecks consent while closing still sends", LocalPrivacyPublicationGuardTests.HangarConsentAtSend),
            ("CONSENT-STATE #26: Hangar image upload rechecks consent after preparation", LocalPrivacyPublicationGuardTests.HangarImageUploadChecksConsentAtSend),
            ("CONSENT-STATE #28: Hangar explicit save rechecks the editor membership", LocalPrivacyPublicationGuardTests.HangarExplicitSaveChecksMembership),
            ("CONSENT-STATE #28: Event explicit save rechecks the submitted membership", LocalPrivacyPublicationGuardTests.EventExplicitSaveChecksMembership),
            ("CONSENT-STATE #35: Blocked automatic hangar save never sends or retries", LocalPrivacyPublicationGuardTests.AutoHangarSaveConsent),
            ("CONSENT-STATE #36: Official hangar image save rechecks consent and allows clearing", LocalPrivacyPublicationGuardTests.OfficialImageSaveConsent),
            ("CONSENT-STATE #43: Official hangar removes A before rejecting C", LocalPrivacyPublicationGuardTests.OfficialMixedSelectionConsent),
            ("CONSENT-STATE #43: Official hangar removes A before rejecting images", LocalPrivacyPublicationGuardTests.OfficialMixedImagesConsent),
            ("CONSENT-STATE #43: Official hangar mixed save reduces then publishes when allowed", LocalPrivacyPublicationGuardTests.OfficialMixedSelectionAllowed),
            ("CONSENT-STATE #26: OfficialFleet mixed selection commits removal before send-time pause", LocalPrivacyPublicationGuardTests.OfficialMixedPauseBeforeSend),
            ("CONSENT-STATE #26: OfficialFleet mixed images commit removal before send-time pause", LocalPrivacyPublicationGuardTests.OfficialMixedImagesPauseBeforeSend),
            ("CONSENT-STATE #37: Official hangar expansion rechecks consent and allows closing", LocalPrivacyPublicationGuardTests.OfficialHangarSaveConsent),
            ("CONSENT-STATE #38: Native hangar media upload rechecks consent and allows deletion", LocalPrivacyPublicationGuardTests.NativeMediaUploadConsent),
            ("CONSENT-STATE #39: Positive event settings recheck consent and allow refusal", LocalPrivacyPublicationGuardTests.EventSettingsSaveConsent),
            ("CONSENT-STATE #40: Friend field expansion rechecks consent and allows a subset", LocalPrivacyPublicationGuardTests.FriendSettingsSaveConsent),
            ("CONSENT-STATE #34: Hangar image rechecks membership after admission", LocalPrivacyPublicationGuardTests.HangarImageChecksMembershipAfterAdmission),
            ("CONSENT-STATE #26: Hangar closes A before rejecting B after withdrawal", LocalPrivacyPublicationGuardTests.HangarSplitAfterWithdrawal),
            ("CONSENT-STATE #26: Hangar withdraws A despite expired retained C then shares only B", LocalPrivacyPublicationGuardTests.HangarSplitWithExpiredRetainedMembership),
            ("CONSENT-STATE #26: Hangar withdrawal rebases membership conflict without expansion", LocalPrivacyPublicationGuardTests.HangarWithdrawalRebasesMembershipConflict),
            ("CONSENT-STATE #26: Hangar mixed save preserves concurrent withdrawal", LocalPrivacyPublicationGuardTests.HangarMixedKeepsConcurrentWithdrawal),
            ("CONSENT-STATE #26: Hangar mixed images preserve concurrent withdrawal", LocalPrivacyPublicationGuardTests.HangarMixedImagesKeepConcurrentWithdrawal),
            ("CONSENT-STATE #26: Hangar mixed save preserves completed withdrawal", LocalPrivacyPublicationGuardTests.HangarMixedKeepsCompletedWithdrawal),
            ("CONSENT-STATE #26: Hangar mixed images preserve completed withdrawal", LocalPrivacyPublicationGuardTests.HangarMixedImagesKeepCompletedWithdrawal),
            ("CONSENT-STATE #26: Event room closes despite expired retained C including live mixed save", LocalPrivacyPublicationGuardTests.EventReductionWithExpiredRetainedMembership),
            ("CONSENT-STATE #26: Event last active scope closes despite unrelated departed B", LocalPrivacyPublicationGuardTests.EventLastScopeClosesWithDepartedMembership),
            ("CONSENT-STATE #26: Hangar closes A without uploading after withdrawal", LocalPrivacyPublicationGuardTests.HangarImagesAfterWithdrawal),
            ("CONSENT-STATE #26: Paused hangar closes A before rejecting B", LocalPrivacyPublicationGuardTests.HangarSplitWhilePaused),
            ("CONSENT-STATE #26: Realtime invisible hangar closes A before rejecting B", LocalPrivacyPublicationGuardTests.HangarSplitWhileInvisible),
            ("CONSENT-STATE #28: Hangar PUT rechecks membership after admission", LocalPrivacyPublicationGuardTests.HangarPutChecksMembershipAfterAdmission),
            ("CONSENT-STATE #39: Closing event settings persists when feed stop fails", EventSharingRuntimeTests.CloseSettingsWhenStopFails),
    ("CONSENT-STATE #39: Mixed event save narrows when feed stop fails", EventSharingRuntimeTests.MixedSettingsNarrowWhenStopFails),
    ("CONSENT-STATE #40: Friend settings narrow when live stop is cancelled", FriendSharingRuntimeTests.NarrowSettingsWhenStopIsCancelled),
            ("CONSENT-STATE #39: Mixed event save removes fields before consent rejection", LocalPrivacyPublicationGuardTests.MixedEventSaveAfterWithdrawal),
            ("CONSENT-STATE #40: Mixed friend save removes fields before consent rejection", LocalPrivacyPublicationGuardTests.MixedFriendSaveAfterWithdrawal),
            ("CONSENT-STATE #40: Blocked friend default leaves no pending write or history", LocalPrivacyPublicationGuardTests.BlockedFriendDefaultLeavesNoPendingWrite),
            ("CONSENT-STATE #37: Official hangar default fences an invisible observation", LocalPrivacyPublicationGuardTests.OfficialDefaultInvisibleAfterRecheck),
            ("CONSENT-STATE #39: Event live send fences an invisible observation", LocalPrivacyPublicationGuardTests.EventLiveInvisibleAfterRecheck),
            ("CONSENT-STATE #40: Friend live send fences an invisible observation", LocalPrivacyPublicationGuardTests.FriendLiveInvisibleAfterRecheck),
            ("CONSENT-STATE #5: D93 reads the real host publication status", LocalPrivacyPublicationGuardTests.D93UsesHostPublicationStatus),
            ("CONSENT-STATE #23: Invisible explicit organization privacy save publishes only after resume", LocalPrivacyPublicationGuardTests.InvisibleExplicitSavePublishesSavedChoiceOnResume),
            ("CONSENT-STATE #29: Resuming privacy publication requires a fresh guard receipt", LocalPrivacyPublicationGuardTests.ResumingRequiresFreshPublicationReceipt),
    ("CX-CONSENT-FIX2 organization apply rejects concurrent pause", OrganizationApplyConcurrencyTests.ConcurrentPause),
    ("CX-CONSENT-FIX2 organization apply rejects concurrent withdrawal", OrganizationApplyConcurrencyTests.ConcurrentWithdrawal),
    ("CX-CONSENT-FIX2 organization apply without concurrent changes is unchanged", OrganizationApplyConcurrencyTests.NoConcurrentChange),
    ("CONSENT-STATE #1: OfficialFleet first defaults never grant consent or open rooms", OfficialFirstDefaultConsentTests.Run),
    ("CONSENT-STATE #2: first consent creating the file opens the four room defaults", OfficialFleetRoomDefaultTests.FirstConsentCreatesRoomDefaults),
    ("CONSENT-STATE #7: Event missing-row default rechecks local refusal after admission", LocalPrivacyPublicationGuardTests.EventDefaultRechecksLocalRefusalAfterAdmission),
    ("CONSENT-STATE #3: OfficialFleet background default commit shares the observation gate", LocalPrivacyPublicationGuardTests.OfficialBackgroundCommitSharesObservationGate),
    ("CONSENT-STATE #7: Event missing-row default rejects a newer local refusal", LocalPrivacyPublicationGuardTests.EventDefaultRejectsNewLocalRefusal),
    ("CONSENT-STATE #8: Event missing-row default rechecks consent at send admission", LocalPrivacyPublicationGuardTests.EventDefaultRechecksConsentAtSend),
    ("OfficialFleet first default before the first answer saves nothing", OfficialFleetRoomDefaultTests.FreshDefaults),
    ("CONSENT-STATE #4: OfficialFleet first default preserves manual room settings", OfficialFleetRoomDefaultTests.PreservesManualSettings),
    ("CONSENT-STATE #3: OfficialFleet background default waits for consent", OfficialFleetBackgroundDefaultTests.WaitsForFirstChoiceThenSavesWithoutPage),
    ("CONSENT-STATE #3: OfficialFleet background default rechecks shared consent", LocalPrivacyPublicationGuardTests.OfficialBackgroundRechecksSharedConsent),
    ("CONSENT-STATE #21: OfficialFleet background default uses the legacy saved file format", OfficialFleetBackgroundDefaultTests.BackgroundDefaultUsesLegacySavedFileFormat),
    ("CONSENT-STATE #4: OfficialFleet background default preserves existing choices after a fleet change", OfficialFleetBackgroundDefaultTests.PreservesExistingChoice),
    ("JOIN-SHARING FIX6: background fleet default requires sign-in and confirmed membership", OfficialFleetBackgroundDefaultTests.RequiresConfirmedMembership),
    ("JOIN-SHARING FIX6: an in-flight background fleet default preserves the page save", OfficialFleetBackgroundDefaultTests.PageSaveWinsWhileBackgroundReads),
    ("D563 never-asked sharing consent turns on once; refusal, pause and invisible stay", UnaskedSharingConsentTests.Run),
    ("ASK-FIRST a new installation is asked before sharing", NewInstallAsksFirstTests.Fresh),
    ("ASK-FIRST changing the overlay before signing in is still a new installation", NewInstallAsksFirstTests.OverlayFirst),
    ("ASK-FIRST changing the overlay, then restarting, is still a new installation", NewInstallAsksFirstTests.OverlayFirstThenRestart),
    ("ASK-FIRST deleting the data, then changing the overlay, is a new installation again", NewInstallAsksFirstTests.DataDeletedThenOverlayFirst),
    ("ASK-FIRST installing twice before the first start is a new installation", NewInstallAsksFirstTests.InstalledTwice),
    ("ASK-FIRST a new user who could not be recorded is asked in this run", NewInstallAsksFirstTests.MarkNotWritten),
    ("ASK-FIRST a returning user is not asked", NewInstallAsksFirstTests.ReturningUserIsNotAsked),
    ("ASK-FIRST an upgrade with data, moved data or unreadable data is never a new installation", NewInstallAsksFirstTests.UpgradesAreNotNew),
    ("ASK-FIRST the setup guide decides as before", NewInstallAsksFirstTests.GuideIsUnchanged),
    ("ASK-FIRST sharing that is already on stays on", NewInstallAsksFirstTests.SharingAlreadyOnStaysOn),
    ("D564 friend online reminders default to community + friends when never saved", () => { UnaskedSharingConsentTests.FriendOnlineScopeDefault(); return Task.CompletedTask; }),
    ("CX-CONSENT-B2 organization apply requires first default intent", OfficialDefaultIntentTests.MissingIntent),
    ("CX-CONSENT-B2 explicit first default protects both publication lanes", OfficialDefaultIntentTests.ExplicitIntent),
    // CONSENT-STATE #1: grant observation coverage now uses the explicit D563 path.
    ("CX-CONSENT-B3 D563 grant rejects invisible observation during admission", FirstDefaultAdmissionObservationTests.InvisibleObservation),
    ("CX-CONSENT-B3 D563 grant rejects pause observation during admission", FirstDefaultAdmissionObservationTests.PauseObservation),
    ("CX-CONSENT-B3 D563 grant rechecks current visibility during admission", FirstDefaultAdmissionObservationTests.CurrentVisibility),
    ("CX-CONSENT-B3 D563 grant without observation is unchanged", FirstDefaultAdmissionObservationTests.NoObservation),
    ("CX-CONSENT-B3 D563 grant ignores observations for other owners or generations", FirstDefaultAdmissionObservationTests.UnrelatedObservation),
    ("Local privacy isolates owners and persists independent WPF axes", LocalPrivacyTests.Storage),
    ("Local privacy preserves corrupt records and rejects invalid audiences", LocalPrivacyTests.FailClosed),
    ("Local privacy bridge rejects stale consent without publication", LocalPrivacyTests.Contract),
    ("Local privacy account runtime routes and revokes local access", LocalPrivacyRuntimeScope),
    ("Confirmed visibility change wakes friend publication without heartbeat", PresenceChangeWakesFriendPublication),
    ("Overlay community source selects stable authorized targets", OverlayCommunitySourceTests.Selection),
    ("Overlay community communication baselines history and clears withdrawals", OverlayCommunitySourceTests.Communication),
    ("Overlay roster preferences persist and reject revoked or stale writes", OverlayRosterPreferencesTests.Run),
    ("Overlay community source recovers silently and revokes stale content", OverlayCommunitySourceTests.Recovery),
    ("Overlay community source rejects account and selection races", OverlayCommunitySourceTests.AccountAndLateResponses),
    ("Overlay community source coalesces reads and preserves redaction", OverlayCommunitySourceTests.CoalescingAndProjection),
    ("Overlay community source reads on demand and cancels on disposal", OverlayCommunitySourceTests.DemandAndDisposal),
    ("Overlay community driver recovers within bounded authorization", OverlayCommunityRefreshScheduleTests.Run),
    ("Overlay community roster does not wait for communication", OverlayCommunityProgressiveReadTests.Run),
    ("Overlay first frame reuses the client authorized workspace", LegacyPasswordLoginTests.OverlayReusesWorkspace),
    ("Overlay roster does not depend on management identity", LegacyPasswordLoginTests.OverlayRosterDoesNotWaitForManagementIdentity),
    ("Overlay shared workspace preserves lifetime, ordering and authority", OverlayWorkspaceReuseTests.Run),
    ("Overlay live changes avoid periodic sampling, publication and roster delays", OverlaySyncLatencyTests.Run),
    ("Optional WPF location display overrides preserve English and independent canonical locations", LocationDisplayCompatibilityTests.Run),
    ("Navigation targets use actual station names across the Host and Flutter bridge", NavigationStationDisplayTests.Run),
    ("Overlay scene choice bridge persistence and account isolation", OverlaySceneChoiceTests.BridgeAndPersistence),
    ("Overlay runtime reader verifies viewer identity", OverlayFleetReaderTests.Run),
    ("Overlay runtime reader deduplicates a same-page account", OverlayFleetReaderTests.RunDuplicateAccount),
    ("Overlay runtime reader keeps roster after viewer identity timeout", OverlayFleetReaderTests.RunViewerTimeout),
    ("Overlay automatic fleet page persists across restarts", OverlayFleetSourceTests.RecentFleetPageSurvivesRestart),
    ("Overlay automatic without source presets", OverlayFleetSourceTests.AutomaticWithoutPresets),
    ("Overlay automatic rechecks negative fleet membership", OverlayFleetSourceTests.AutomaticFleetMembershipRecheck),
    ("Overlay automatic preset waits for a fleet lease", OverlayFleetSourceTests.AutomaticPresetWaitsForFleetLease),
    ("Overlay failed automatic organization read ends loading", OverlayFleetSourceTests.AutomaticOrganizationFailureEndsLoading),
    ("Overlay automatic source preset reports loading", OverlayFleetSourceTests.AutomaticPresetReportsLoading),
    ("Overlay local choice bypasses slow catalog", OverlaySceneChoiceTests.LocalChoiceBypassesSlowCatalog),
    ("Overlay later page focus wins over a slow earlier focus", OverlaySceneChoiceTests.LaterFocusWinsOverSlowEarlierFocus),
    ("Overlay page focus follows pipe arrival order", OverlaySceneChoiceTests.ArrivalOrderBeatsDispatchOrder),
    ("Overlay closed overlay keeps organization sources", OverlaySceneChoiceTests.ClosedOverlayKeepsOrganizationSources),
    ("Overlay F8C journal matches current session", GameLogJournalSourceTests.CurrentF8CMatchesJournal),
    ("Overlay scene choice store guards corruption and late writes", OverlaySceneChoiceTests.StoreGuards),
    ("Party rooms actual Host identity pipeline", LegacyPasswordLoginTests.RoomOverlayIdentityPipeline),
    ("Party room keepalive carries only Host-owned current membership", PartyRoomKeepaliveTests.Transport),
    ("Transient room reads preserve only the original valid overlay lease", LegacyPasswordLoginTests.RoomOverlayTransientReadPipeline),
    ("Game log ship names and cross-format release share catalog identity", GameLogJournalSourceTests.ShipNamesAndRelease),
    ("Party rooms actual Host peer avatar pipeline", LegacyPasswordLoginTests.RoomAvatarPipeline),
    ("D566 SCM inviter profile rejects expiry during decoration", LegacyPasswordLoginTests.ScmInviterProfileExpiredDuringDecoration),
    ("D566 legacy inviter profile rejects removal during read", LegacyPasswordLoginTests.LegacyInviterProfileRemovedDuringRead),
    ("Party rooms overlay only accepts current authorized membership", RoomOverlaySessionTests.Membership),
    ("Party rooms overlay clears revoked stale and expired content", RoomOverlaySessionTests.Revocation),
    ("Party rooms overlay chat baselines history and bounds live messages", RoomOverlaySessionTests.Chat),
    ("Party rooms overlay draws a room state it does not know as unknown, never app online", RoomOverlaySessionTests.Presence),
    ("Public two-member room create and dual-view readback", PartyRoomReaderTests.PublicTwoMemberCreateReadback),
    ("Party rooms read projection protects membership and private fields", PartyRoomReaderTests.Projection),
    ("Party rooms display projects bounded avatars and explicit leader versions", PartyRoomDisplayTests.Projection),
    ("Party rooms rejects incomplete and contradictory data", PartyRoomReaderTests.InvalidData),
    ("Party rooms HTTP uses scoped bearer and safe bounded reads", PartyRoomReaderTests.HttpBoundary),
    ("Party rooms bridge requires current account and generation", PartyRoomsBridgeScope),
    ("Daily support receipts and authenticated non-replayed transport", DailySupportTests.Verify),
    ("Account safety reuses S2 appeal validation and rejects foreign fields", AccountSafetyRequestTests.Verify),
    ("Account safety reads preserve S2 facts without private report fields", AccountSafetyClientTests.Projection),
    ("Account safety transport is bounded scoped and cancellation safe", AccountSafetyClientTests.Transport),
    ("Account appeals reuse S2 intent and never replay uncertain writes", AccountSafetyClientTests.Submission),
    ("Selected profile import preserves explicit selection across transport", SelectedProfileImportTests.Run),
    ("Selected local profile import preserves unrelated fields and inventory references", SelectedLocalProfileImportTests.Run),
    ("Selected profile import recovery survives restart and preserves local edits", SelectedProfileImportRecoveryTests.Run),
    ("Profile import journal preserves old disk contract and complete recovery intent", ProfileImportJournalTests.Run),
    ("Interaction style persists; 0.7.3 moves a never-chosen standard to scan once", ApplicationInteractionPreferencesTests.Run),
    ("Friends read projection bounds data and hides private fields", FriendsReaderTests.Projection),
    ("SCM participant discovery and friend action preflight respect identity and privacy", LegacyPasswordLoginTests.ScmFriendDiscovery),
    ("Friend search avatars (D590)", FriendSearchAvatarTests.Run),
    ("Friends identity cache: one Hong Kong read per friend in two minutes, emptied with the owner", FriendIdentityCacheTests.Run),
    ("Others' chat bubbles: refs resolve in the Host, five-minute answers per account, failures never kept", AccountSessionRestoreTests.OthersChatBubblesTests.Run),
    ("SCM session enrolls only itself without replaying uncertain registration", LegacyPasswordLoginTests.ScmParticipantEnrollment),
    ("SCM participant root read does not wait for background discovery", LegacyPasswordLoginTests.ScmParticipantRootReadDoesNotWaitForDiscovery),
    ("SCM root does not wait on the relay or grant unconfirmed ownership", LegacyPasswordLoginTests.RootDoesNotWaitOnRelay),
    ("SCM participant root read still waits for verified local owner", LegacyPasswordLoginTests.ScmParticipantRootReadStillWaitsForOwner),
    ("Avatar menus resolve authoritative scoped users without writes", AvatarInteractionTests.Verify),
    ("Friends read HTTP is scoped read-only and cancellation safe", FriendsReaderTests.HttpAndRequest),
    ("Friends read bridge enforces account and generation", FriendsBridgeScope),
    ("Friends commands cover all seven authoritative transitions", FriendCommandTests.Lifecycle),
    ("Friends commands reject stale targets and changed accounts before writing", FriendCommandTests.Guards),
    ("Friends commands never replay uncertain or concurrent writes", FriendCommandTests.FailureAndConcurrency),
    ("Direct messages enforce read-only paging and opaque targets", DirectMessageReadTests.Paging),
    ("Local TEST directs inbox, listing cards, history and read receipts through StarBridge Java to one Core peer", UnifiedDirectTests.Verify),
    ("CX-074 users.social gives the Core chat target when unified direct is on", UnifiedDirectTests.UserSocialCoreTarget),
    ("CX-074 users.social gives no chat target when Core has no such friend", UnifiedDirectTests.UserSocialMissingCoreTarget),
    ("CX-074 unknown Core chat target reports not_migrated", UnifiedDirectTests.UnknownCoreTarget),
    ("CX-074 forgotten A target read by B reports target_changed", UnifiedDirectTests.ForgottenTargetAcrossOwners),
    ("CX-074 previous login generation target reports target_changed", UnifiedDirectTests.ForgottenTargetAcrossGenerations),
    ("CX-074 A target after B registers reports target_changed", UnifiedDirectTests.ReplacedOwnerTarget),
    ("CX-074 new owner never-issued target reports not_migrated", UnifiedDirectTests.NewOwnerUnknownTarget),
    ("CX-074 users.social strips chat targets for none incoming outgoing", UnifiedDirectTests.UserSocialNonFriends),
    ("Core chat: a Relay friend row opens the same Core peer and keeps its profile avatar", CoreFriendChatTests.Verify),
    ("Production SCM options always use Core chat; the retired TEST variables change nothing", () => { ScmOAuthProductionCoreTests.Verify(); return Task.CompletedTask; }),
    ("Local TEST sends GROUP and PARTY lifecycle and chat through Core without Relay", CoreSpacesTests.Verify),
    ("D566 Core spaces sender and member profile references", CoreSpacesTests.ProfileReferences),
    ("CX-074 Core space bridge projection", CoreSpacesTests.BridgeProjection),
    ("CX-074 Core space write reference bindings", CoreSpacesTests.WriteRefBindings),
    ("CX-074 Core space bubble reference bindings", CoreSpacesTests.BubbleRefBindings),
    ("CX-074 Core space block after roster revokes old memberRef profile", CoreSpacesTests.BlockAfterRosterRevokesOldMemberRefProfile),
    ("CX-074 Core space block before profile read", CoreSpacesTests.BlockBeforeProfileRead),
    ("CX-074 Core space block before profile return", CoreSpacesTests.BlockBeforeProfileReturn),
    ("CX-074 Core space bubble privacy revocation", CoreSpacesTests.BubblePrivacyRevocation),
    ("CX-074 Core space blocked member management", CoreSpacesTests.BlockedMemberManagement),
    ("CX-074 Core space missing profile scope", CoreSpacesTests.MissingSpaceProfileScope),
    ("D962 Core space RSI avatar priority and cache", CoreSpacesTests.AvatarPriority),
    ("D962 Core space RSI avatar fallback and retry", CoreSpacesTests.AvatarFallback),
    ("D962 Core space RSI avatar visibility and scope", CoreSpacesTests.AvatarVisibility),
    ("D962 Core space RSI avatar response validation", CoreSpacesTests.AvatarValidation),
    ("D962 Core space RSI avatar batches and eviction", CoreSpacesTests.AvatarBatches),
    ("D962 Core space RSI avatar deadline and late block", CoreSpacesTests.AvatarDeadline),
    ("D962 room lobby RSI owner avatars", RoomLobbyTests.OwnerAvatars),
    ("D434 room lobby bridges Hong Kong discover, join and listing with strict payloads", RoomLobbyTests.Verify),
    ("D566 room lobby owner profile references", RoomLobbyTests.OwnerProfileReferences),
    ("D413 Core chat hints coalesce into socialSpaces.changed", SocialChatHintCoalescerTests.Run),
    ("D413 Core group and room messages: observer, card and sound", SpaceMessageTests.Run),
    ("Composed inbox reads reach the notification observer", CompositeBridgeDispatcherTests.ObservesDirectMessages),
    ("Private desktop messages honor settings and activation boundaries", DirectMessageDesktopTests.Run),
    ("Private messages reach enabled information overlay without replay or privacy leaks", DirectMessageOverlayTests.Run),
    ("CX81 direct unread counts, deduplication and read receipts", DirectUnreadOverlayTests.Summaries),
    ("CX81 direct unread preview and callsign limits", DirectUnreadOverlayTests.Privacy),
    ("CX81 direct unread account, source policy and overlay gates", DirectUnreadOverlayTests.Gates),
    ("CX81 direct unread full response and generation boundaries", DirectUnreadOverlayTests.ResponseBoundaries),
    ("CX81 direct unread lifecycle invalidation and sink failures", DirectUnreadOverlayTests.LifecycleAndFailures),
    ("Official fleet notifications reuse current authorized reads and the shared lifecycle", OfficialFleetNotificationTests.Run),
    ("Official fleet 0742 B2 notification author visibility", OfficialFleetNotificationAuthorTests.Run),
    ("Official fleet 0742 B2 social menu identity and privacy", OfficialFleetIdentityTests.SocialMenus),
    ("Announcement notifications consume stable IDs before output", AnnouncementNotificationTests.Run),
    ("Announcement startup summaries consume before output", AnnouncementSummaryTests.Run),
    ("Announcement membership persists and output reuses the current read", AnnouncementPersistenceTests.Run),
    ("Announcement quiet recovery, membership revisions and deferred audio revalidation", AnnouncementRevisionTests.Run),
    ("Organization announcements follow the reminder mode by default and persist the choice", AnnouncementDefaultFollowTests.Run),
    ("Notification repair D218 restores the written triple once", NotificationRepairD218Tests.Run),
    ("Organization notification presets preserve tasks and invalidate queued delivery", FleetPrivacyNotificationTests.OrganizationPresets),
    ("Announcement default follow reconciles notification writes", AnnouncementDefaultFollowTests.Reconciliation),
    ("Organization notification reads and source importance are bounded", CommunityNotificationTests.Run),
    ("Organization background delivery honors saved source policy", CommunityNotificationDeliveryTests.Run),
    ("Organization management sound honors saved policy and freshness", CommunityNotificationAudioTests.Run),
    ("Notification source policy bridge validates membership and account", NotificationPolicyBridgeTests.Run),
    ("Fleet privacy notification v2 compatibility and local quiet hours", FleetPrivacyNotificationTests.Run),
    ("Notification rollback recovery keeps extensions and bridge availability", NotificationRollbackRecoveryTests.Run),
    ("Notification rollback availability keeps settings usable when either file is readable", NotificationRollbackAvailabilityTests.Run),
    ("Direct messages reject cross-account and malformed history", DirectMessageReadTests.Guards),
    ("Direct message privacy uses the existing account-scoped Relay contract", DirectMessagePrivacyTests.Verify),
    ("Friend request privacy defaults open and remains account scoped", FriendRequestPrivacyTests.Verify),
    ("Recently played privacy is revisioned and account scoped", RecentlyPlayedPrivacyTests.Verify),
    ("Direct messages confirm plain text sends and deduplicate intents", DirectMessageSendTests.Confirmation),
    ("Direct messages preserve uncertain outcomes without replay", DirectMessageSendTests.Failures),
    ("Direct messages recheck permission and identity before sending", DirectMessageSendTests.Guards),
    ("Party rooms commands avoid replay and re-read authoritative membership", PartyRoomReaderTests.Commands),
    ("Party rooms host transfer checks advertised capability and fresh authority", PartyRoomHostTransferTests.Authority),
    ("Party rooms host transfer confirms once and safely handles readback failure", PartyRoomHostTransferTests.Confirmation),
    ("Party rooms host transfer never replays unknown writes", PartyRoomHostTransferTests.Unknown),
    ("Party rooms command validation and uncertain responses fail safely", PartyRoomReaderTests.CommandValidation),
    ("Party rooms management protects host scope and password semantics", PartyRoomReaderTests.Management),
    ("Party rooms invitations scope targets and never replay writes", PartyRoomInvitationTests.Invitations),
    ("Party rooms chat protects membership cursors and uncertain sends", PartyRoomChatTests.Chat),
    ("Party rooms preset sharing preserves WPF format and additive import", OverlaySharedPresetTests.Sharing),
    ("Party rooms preset attachments validate before HTTP and retain unknown outcome", PartyRoomChatTests.Attachments),
    ("Overlay legacy configuration recovers finite complete rendering modules", OverlayConfigurationAuditTests.Run),
    ("Overlay v2 preset migration preserves policies and isolates transferred organizations", OverlayPresetMigrationTests.Run),
    ("Overlay appearance options follow local preset transactions and runtime", OverlayAppearanceOptionsTests.Run),
    ("Live appearance preview is isolated and session-owned", OverlayAppearancePreviewTests.Run),
    ("Common appearance preview preserves finite leases and receipt ownership", OverlayAppearanceLivePreviewTests.Run),
    ("Overlay module frames share reads and preserve per-source authority", OverlayModuleFrameTests.Run),
    ("Overlay module sources are named for the HUD without new authority", OverlayModuleSourceDisplayTests.Run),
    ("Overlay actual Host names module sources and account states", LegacyPasswordLoginTests.OverlaySourceDisplay),
    ("Overlay preset source Bridge preserves policy and draft isolation", OverlayPresetSourceBridgeTests.Run),
    ("Overlay temporary source session preserves draft and account isolation", OverlayTemporarySourceBridgeTests.Run),
    ("Overlay event subscription follows module source", LegacyPasswordLoginTests.OverlayEventSources),
    ("Overlay multi-community demand loads without a page", OverlaySyncLatencyTests.ModuleCommunityDemandWithoutFirstFrame),
    ("Overlay multi-community healthy sources renew through slow peers", OverlayCommunityModuleRefreshTests.SlowPeerDoesNotBlockRenewal),
    ("Overlay and client page share in-flight roster HTTP", LegacyPasswordLoginTests.OverlayAndPageShareInflightRoster),
    ("Overlay multi-community resources update and revoke independently", OverlayCommunityModuleRefreshTests.Run),
    ("Overlay shared workspace does not swallow new chat", OverlayCommunityModuleRefreshTests.WorkspaceObservationDoesNotSwallowChat),
    ("Overlay default Alt+O preserves saved bindings", OverlaySettingsTests.DefaultHotkeyPreservesSavedBindings),
    ("Overlay workspace reads every WPF setting and preset without mutation", OverlaySettingsTests.ReadsFullLegacyWorkspaceWithoutMutation),
    ("Overlay workspace defaults without creating legacy files", OverlaySettingsTests.DefaultsFullWorkspaceWithoutWriting),
    ("Overlay workspace saves legacy experimental render mode", OverlaySettingsTests.SavesWorkspaceLoadedFromLegacyExperimentalRenderMode),
    ("Overlay workspace writes atomically with backup and revision guard", OverlaySettingsTests.WritesFullWorkspaceWithBackupAndRevisionGuard),
    ("Overlay workspace supports every preset action", OverlaySettingsTests.ManagesEveryPresetAction),
    ("Overlay settings persist and reuse the current game session", OverlaySettingsTests.PersistsAndProjectsCurrentSession),
    ("Overlay runtime exposes native lifecycle and saved workspace", OverlaySettingsTests.ExposesRuntimeLifecycle),
    ("Overlay startup isolates incompatible migrated workspace", OverlayStartupIsolationTests.Run),
    ("Overlay runtime changes are pushed with the getState payload", OverlayRuntimeEventTests.Run),
    ("Overlay runtime carries saved module sources without trusting draft authority", OverlaySettingsTests.PassesSavedModuleSourcesToRuntime),
    ("Overlay settings reject stale writes and unavailable previews", OverlaySettingsTests.RejectsStaleAndUnsupportedRequests),
    ("Game log publication wakes only on meaningful live changes", GameLogRuntimeTests.PublicationWake),
    ("Gameplay presence stays confirmed during append, rediscovery and watched uncertainty", GameLogRuntimeTests.PresenceCatchUp),
    ("Gameplay presence invalidates at identity, file, process, slot and age boundaries", GameLogRuntimeTests.PresenceHardBoundaries),
    ("Gameplay presence rechecks the consumed log tail", GameLogRuntimeTests.PresenceRechecksConsumedTail),
    ("Gameplay presence cannot republish an old verified handle", GameLogRuntimeTests.PresenceRejectsOldVerifiedHandleAfterCompleteRead),
    ("Held gameplay presence respects process exit and account lifecycle", GameLogRuntimeTests.HeldPresenceLifecycle),
    ("Game log offline recent identity without starting game", GameLogRuntimeTests.OfflineRecentIdentity),
    ("Game log current-session identity recognition", GameLogRuntimeTests.Recognition),
    ("Game log malformed UTF8 lines recover without false identity", GameLogRuntimeTests.MalformedUtf8Lines),
    ("Application support borrows scoped Game log selection", GameLogRuntimeTests.DiagnosticsSelection),
    ("Game log displays authoritative Handle casing", GameLogExpectedHandlePreservesCase),
    ("Game log automatic LIVE PTU selection and preserved choices", GameLogRuntimeTests.AutomaticVersions),
    ("Game log lifecycle, persistent choice and expiry", GameLogRuntimeTests.Lifecycle),
    ("Game log server and current ship stay local, scoped and evidence-based", GameLogRuntimeTests.SessionContext),
    ("Game log ownership, protocol and storage failures", GameLogRuntimeTests.OwnershipAndFailures),
    ("Game log bounded snapshots and rotation", GameLogRuntimeTests.LargeAndRotatedLogs),
    ("Gameplay transient owner continuity and bounded reconciliation", GameplayTransient073Tests.Run),
    ("Gameplay owner recovery notifications and current-login admission", GameplayTransient073Tests.OwnerRecoveryNotifications),
    ("Gameplay owner probe read failure respects backoff", GameplayTransient073Tests.OwnerProbeReadFailureBackoff),
    ("Gameplay time runtime consent, independent timer and reopen", GameplayTimeRuntimeTests.ConsentAndReopen),
    ("Compatible time preserves old ownership without duplicate leases", CompatibilityGameplayTimeTests.Verify),
    ("Gameplay time runtime ownership and protocol guards", GameplayTimeRuntimeTests.OwnershipAndProtocol),
    ("Gameplay time missing recording owner is pending", GameplayTimeRuntimeTests.MissingRecordingOwnerIsPending),
    ("Gameplay time runtime storage failures, retry and exclusive writer", GameplayTimeRuntimeTests.StorageFailures),
    ("Gameplay time failures log a reason and reload on a backoff", GameplayTimeRuntimeTests.FailuresLogAndRecoverOnBackoff),
    ("Gameplay time resumes with saved consent after an early owner gap", GameplayTimeRuntimeTests.EarlyOwnerGapResumesWithSavedConsent),
    ("Gameplay time reopen after an account switch waits out its backoff", GameplayTimeRuntimeTests.SuspendedReopenWaitsForBackoff),
    ("Gameplay time recording-owner gate flips are counted, not repeated", GameplayTimeRuntimeTests.OwnerGateFlipsDoNotFlood),
    ("Gameplay time consent and ownership isolate account samples", GameplayTimeAccumulatorTests.ConsentAndOwnership),
    ("Gameplay time sampling excludes sleep and preserves WPF boundaries", GameplayTimeAccumulatorTests.Sampling),
    ("Gameplay time uncertainty and invalid storage stop accumulation", GameplayTimeAccumulatorTests.Uncertainty),
    ("Gameplay history one-time confirmation and migrated opportunity", GameplayHistoryRuntimeTests.OnceOnlyAndMigration),
    ("Gameplay reset journal and restored LIVE import", GameplayHistoryRuntimeTests.ResetRecovery),
    ("Gameplay reset requires scoped one-use confirmation", GameplayHistoryRuntimeTests.ResetBridgeConfirmation),
    ("Legacy entitlement transport and owner boundary", LegacyEntitlementTests.Verify),
    ("Legacy entitlement account lifecycle", LegacyPasswordLoginTests.EntitlementLifecycle),
    ("Global account avatar update and owner isolation", LegacyPasswordLoginTests.AvatarUpdate),
    ("SCM avatar comes from RSI only; custom upload refused", LegacyPasswordLoginTests.ScmAvatarWrite),
    ("SCM avatar found later updates the top bar once", LegacyPasswordLoginTests.ScmAvatarSync),
    ("Room self avatar follows the active account source and preserves peer images", LegacyPasswordLoginTests.RoomSelfAvatar),
    ("SCM callsign Java ownership, grant and CAS", LegacyPasswordLoginTests.ScmCallSignWrite),
    ("SCM single callsign: Relay first, Hong Kong in step", LegacyPasswordLoginTests.ScmSingleCallsign),
    ("SCM single callsign: first rename and unreadable Hong Kong keep the import", LegacyPasswordLoginTests.ScmSingleCallsignImportGuards),
    ("SCM single callsign: revision-0 saves import first; a failed import pushes nothing", LegacyPasswordLoginTests.ScmSingleCallsignImportGuardsSaves),
    ("SCM single callsign: Settings rename and sync retry refresh the account name like the profile editor", LegacyPasswordLoginTests.ScmCallsignPresentationEvent),
    ("Profile showcases and public achievements", ProfileShowcaseTests.Run),
    ("Page presentation bounded transport and provenance", PagePresentationClientTests.Verify),
    ("D918 profile reset on owner read", ProfileBackgroundResetTests.Owner),
    ("D918 profile reset excluded from visitors and saves", ProfileBackgroundResetTests.Private),
    ("D918 absent or malformed reset preserves the page", ProfileBackgroundResetTests.Optional),
    ("Profile bridge preserves nullable page provenance", ProfilePresentationBridgeResponseTests.Verify),
    ("Page presentation normal authority readback and isolation", LegacyPasswordLoginTests.ScmPagePresentationWrite),
    ("Page presentation sends the schedule time zone as IANA (TODO 41)", LegacyPasswordLoginTests.ScmPagePresentationTimeZone),
    ("Page presentation confirms lossless canonical readback", LegacyPasswordLoginTests.ScmPagePresentationCanonicalReadback),
    ("Page presentation translates only complete lossy refusals", LegacyPasswordLoginTests.ScmPagePresentationLossyFailure),
    ("Local personal profile lists only supported time zones", LocalPersonalProfileTests.TimeZones),
    ("Hangar media transport preserves ownership and uncertain write outcomes", HangarMediaTransportTests.Verify),
    ("Catalog image scope persists, removes media, and filters both publications", HangarImageScopeTests.CatalogScopePersistsAndFiltersPublication),
    ("Own image scope allows the next publication to upload again", HangarImageScopeTests.OwnScopePublishesAgain),
    ("Unavailable image scope relay and failed deletion retry on inventory save", HangarImageScopeTests.UnavailableRelayAndDeleteRetryOnSave),
    ("Image scope revision conflict refreshes exactly once", HangarImageScopeTests.RevisionConflictRefreshesExactlyOnce),
    ("Unset image scope preserves legacy bytes and stays out of public profiles", HangarImageScopeTests.UnsetScopeKeepsLegacyBytesAndPublicProjection),
    ("Two computers merge their image scope lists", HangarImageScopeTests.TwoComputersMergeTheirLists),
    ("Unconfirmed image scope merge keeps the latest choice", HangarImageScopeTests.UnconfirmedMergeKeepsTheLatestChoice),
    ("Lost image scope relay list and missing ship key keep local choices", HangarImageScopeTests.LostRelayListAndMissingKeyKeepLocalChoices),
    ("Image scope key changes keep catalog choices", HangarImageScopeTests.KeyChangesKeepCatalogChoices),
    ("Image scope never used leaves the local file untouched", HangarImageScopeTests.NeverUsedSettingLeavesTheFileUntouched),
    ("Image scope inventory flags support only with a key", HangarImageScopeTests.InventoryFlagsSupportOnlyWithAKey),
    ("Hong Kong scope and Japanese publication use their own IDs", HangarImageScopeTests.HongKongScopeAndJapanPublicationUseTheirOwnIds),
    ("Unsupported Hong Kong keys and legacy sign-in allow Japanese publication", HangarImageScopeTests.UnsupportedKeyLeavesPublicationAvailable),
    ("Stable ship keys match across computers and survive upgrades", HangarStableKeyTests.KeysMatchAcrossComputersAndSurviveUpgrades),
    ("Japan publishes local IDs and Hong Kong scope uses stable keys", HangarStableKeyTests.PublicationUsesLocalIdAndListUsesStableKey),
    ("Ship key store keeps only Hong Kong keys", HangarStableKeyTests.KeyStoreKeepsOnlyScmKeys),
    ("Stable ship key client accepts only the exact reply", HangarStableKeyTests.KeyClientAcceptsOnlyTheExactReply),
    ("Stable ship key backup written here restores with the 0.7.3 reader", HangarStableKeyTests.BackupWrittenHereRestoresWithThe073Reader),
    ("Unavailable Hong Kong ship keys do not enable image scope", HangarStableKeyTests.UnavailableKeyDoesNotEnableImageScope),
    ("Official fleet connected members (r54) request matches the contract sample and never sends invisible", OfficialFleetConnectedTests.RequestMatchesContractAndNeverSendsInvisible),
    ("Official fleet connected members (r54) withdraw at once and never report after", OfficialFleetConnectedTests.WithdrawsAtOnceAndNeverReportsAfter),
    ("Official fleet connected members (r54) hidden looks only from time to time", OfficialFleetConnectedTests.HiddenLooksOnlyFromTimeToTime),
    ("Official fleet connected members (r54) capability is always on", OfficialFleetConnectedTests.CapabilityIsAlwaysOn),
    ("Official fleet connected members (r54) HK 404 stays quiet", OfficialFleetConnectedTests.Quiet404),
    ("Official fleet connected members (r54) send only ticked fields and the saved rank", OfficialFleetConnectedTests.SendsOnlyTickedFieldsAndRank),
    ("Official fleet connected members (r54) stop on 404 and back off on Retry-After", OfficialFleetConnectedTests.StopsOn404AndBacksOffOnRetryAfter),
    ("Official fleet connected members (r54) long poll reads the list only when the version moves", OfficialFleetConnectedTests.LongPollReadsListOnlyWhenVersionMoves),
    ("Official fleet connected members (r54) list retry publishes and resumes at the higher cursor", OfficialFleetConnectedTests.ListRetryResumesAtHigherCursor),
    ("Official fleet connected members (r54) list retry backs off without another wait", OfficialFleetConnectedTests.ListRetryBacksOffWithoutWaiting),
    ("Official fleet connected members (r54) list retry drops stale context", OfficialFleetConnectedTests.ListRetryDropsStaleContext),
    ("Official fleet connected members (r54) host withdrawal uses the report bearer", OfficialFleetConnectedTests.HostWithdrawalUsesTheReportBearer),
    ("Official fleet connected members (r54) closing sharing withdraws at once", OfficialFleetConnectedTests.ClosingSharingWithdrawsAtOnce),
    ("Official fleet connected members (r54) a PUT on the wire gets one follow-up DELETE", OfficialFleetConnectedTests.PutOnTheWireGetsOneFollowUpDelete),
    ("Official fleet connected members (r54) pre-send check refuses closed conditions", OfficialFleetConnectedTests.PreSendCheckRefusesClosedConditions),
    ("Official fleet connected members (r54) exit withdraws even when earlier waits fail", OfficialFleetConnectedTests.ExitWithdrawsEvenWhenEarlierWaitsFail),
    ("Official fleet connected members (r54) membership epoch gates reporting", OfficialFleetConnectedTests.MembershipEpochGatesReporting),
    ("Official fleet connected members (r54) a stale choice waits for a new save", OfficialFleetConnectedTests.StaleChoiceWaitsForResave),
    ("Official fleet connected members (r54) the DELETE seq follows every PUT and a late PUT is superseded", OfficialFleetConnectedTests.DeleteSeqFollowsEveryPutAndLatePutIsSuperseded),
    ("Official fleet connected members (r54) seq survives a restart and a clock moved back", OfficialFleetConnectedTests.SeqSurvivesRestartAndClockGoingBack),
    ("Official fleet connected members (r54) a PUT timeout resends with a new seq", OfficialFleetConnectedTests.PutTimeoutResendsWithANewSeq),
    ("Official fleet connected members (r54) OAuth refresh paths recheck PUT and retry DELETE once", OfficialFleetConnectedTests.OAuthRefreshPathsRecheckAndRetryOnce),
    ("Official fleet connected members (r54) per-account withdrawal and one follow-up", OfficialFleetConnectedTests.PerAccountWithdrawalAndOneFollowUp),
    ("Official fleet connected members (r54) real Bridge entries withdraw or not", OfficialFleetConnectedTests.RealBridgeEntriesWithdrawOrNot),
    ("Official fleet connected members (r54) long poll runs only while a consumer is registered", OfficialFleetConnectedTests.LongPollRunsOnlyWithConsumers),
    ("Restored image scope reads the relay list and keeps local when unreadable", HangarImageScopeTests.RestoreReadsTheRelayListAndKeepsLocalWhenUnreadable),
    ("Profile visibility and background publication preserve owner boundaries", LegacyPasswordLoginTests.ProfileVisibility),
    ("Gameplay reset legacy transport and owner boundary", LegacyPasswordLoginTests.GameplayResetTransport),
    ("Gameplay history storage failure, cancellation and account guards", GameplayHistoryRuntimeTests.FailureAndOwnership),
    ("Gameplay history old snapshot and explicit preference compatibility", GameplayHistoryRuntimeTests.OldSnapshotCompatibility),
    ("Gameplay history scanner bounds, identity and interval semantics", GameplayHistoryScannerTests.Verify),
    ("Local game presence is independent, versioned and confirms process exit", LocalGamePresenceTests.Verify),
    ("Saved hangar catalog and exact-hash bundled images are safe optional display facts", HangarCatalogTests.Verify),
    ("Personal hangar shows the official pledge date, never the import time", HangarAcquiredDateTests.Run),
    ("Local hangar log filters, resumes and projects without publication", HangarLogTests.Verify),
    ("Local personal profile preserves ownership and atomic saves", LocalPersonalProfileTests.Storage),
    ("Profile hangar presentation preserves explicit inventory and display-only status", ProfileHangarPresentationTests.Verify),
    ("Local favorite modules enforce capacity, global uniqueness and reopen", LocalPersonalProfileTests.FavoriteModules),
    ("Local collaboration validates roles, schedules, exact days and reopen", LocalPersonalProfileTests.Collaboration),
    ("Local profile reads pre-collaboration files without changing integrity", LocalPersonalProfileTests.PreviousFormat),
    ("Local personal profile bridge validates current owner and favorite references", LocalPersonalProfileTests.Contract),
    ("Real reader saves a verified local scan and reopens it without leaking source keys", LocalHangarBridgeTests.Verify),
    ("Local hangar storage protects identity, revisions and atomic persistence", LocalHangarStoreTests.Verify),
    ("CX-074 hangar rollback writes a strict 0.7.3 main file", HangarRollback073Tests.Writes073Format),
    ("CX-074 hangar rollback migrates inline fields and retries a busy migration", HangarRollback073Tests.MigratesInlineFields),
    ("CX-074 hangar rollback reapplies ship extensions by ID", HangarRollback073Tests.ReopensAfter073Write),
    ("CX-074 hangar rollback sends pending sync work until confirmed", HangarRollback073Tests.RetriesPendingWorkAfter073Write),
    ("CX-074 hangar rollback retired catalog intent becomes pending deletion", HangarRollback073Tests.RetiredCatalogIntent),
    ("CX-074 hangar rollback retired own intent only removes the list entry", HangarRollback073Tests.RetiredOwnIntent),
    ("CX-074 hangar rollback retired pending deletion is confirmed independently", HangarRollback073Tests.RetiredPendingDelete),
    ("CX-074 hangar rollback retired catalog intent without a key stays pending", HangarRollback073Tests.RetiredCatalogWithoutKey),
    ("CX-074 hangar rollback unmarked withdrawal cannot send stale deletions", HangarRollback073Tests.UnmarkedWithdrawalSurvives073Write),
    ("CX-074 hangar rollback repairs an unmarked matching commit on locked retry", HangarRollback073Tests.RepairsUnmarkedCommitOnLockedRetry),
    ("CX-074 hangar rollback stages latest-only ambiguous catalog work for review", HangarRollback073Tests.UnmarkedCatalogKeepsLatestOnlyWork),
    ("CX-074 hangar rollback retries a mismatched read after two writes", HangarRollback073Tests.RetriesMismatchedReadAfterTwoWrites),
    ("CX-074 hangar rollback interrupted main commit preserves the previous work", HangarRollback073Tests.InterruptedCommitKeepsPreviousWork),
    ("CX-074 hangar rollback ignores invalid extension integrity and ownership", HangarRollback073Tests.IgnoresInvalidSidecar),
    ("Official hangar names stay private through reconciliation, archive and bridge", HangarOfficialNameTests.Verify),
    ("Local hangar read failure separates busy storage from hard rejection", LocalHangarReadFailureTests.Verify),
    ("Hangar sandbox isolates credentials and rejects stale requests", HangarSandboxTests.GuardsAndProjection),
    ("Hangar sandbox folder comes only from the environment and refuses without one", HangarSandboxTests.LocationFromEnvironmentOnly),
    ("Hangar live and complete previews use the bundled Chinese name catalog", HangarShipNameTests.Verify),
    ("Full RSI titles retain their Chinese model names", HangarShipNameTests.FullRsiTitles),
    ("Hangar verifies identity once and confines the locked scan", HangarLockedScanTests.Verify),
    ("Hangar in-app read-only preview rejects mismatches, stale callbacks and writes", HangarReaderDispatcherTests.ReadOnlyPreviewMatrix),
    ("Hangar reader compares the current SCM verified Handle without Game.log", HangarIdentityGuardTests.MatchesVerifiedSession),
    ("Hangar reader invalidates stale navigation observations", HangarIdentityGuardTests.NavigationInvalidatesObservation),
    ("Hangar reader cancels imports on account and environment changes", HangarIdentityGuardTests.AccountSwitchAndCancelInvalidateImport),
    ("Hangar reader rejects public profiles and malformed observations", HangarIdentityGuardTests.UntrustedDocumentsAndMessagesAreRejected),
    ("Headless Host negotiates Bridge v1 without WPF", HostNegotiatesVersionOne),
    ("Headless Host rejects incompatible protocol ranges", HostRejectsIncompatibleVersion),
    ("Composite Host routes personal profile reads and writes to the account owner", CompositeBridgeDispatcherTests.RoutesPersonalProfileRequests),
    ("Composite Host routes organization reads, writes and image selection", CompositeBridgeDispatcherTests.RoutesCommunityRequests),
    ("Organization logo bridge rejects paths and stale or concurrent image requests", CommunityLogoBridgeTests.Verify),
    ("Composite Host preserves settings routing and rejects unknown capabilities", CompositeBridgeDispatcherTests.PreservesOtherRoutes),
    ("CX-074-SURVEY startup sync failure still reads saved preferences", ApplicationPreferencesTests.StartupSyncFailureStillReadsSavedPreferences),
    ("CX-074-SURVEY startup sync failure still saves language", ApplicationPreferencesTests.StartupSyncFailureStillSavesLanguage),
    ("CX-074-SURVEY startup sync failure still rejects explicit startup change", ApplicationPreferencesTests.StartupSyncFailureStillRejectsExplicitStartupChange),
    ("CX-074-SURVEY startup sync failure is attempted only once", ApplicationPreferencesTests.StartupSyncFailureIsAttemptedOnlyOnce),
    ("Application preferences default and persist through the Host", ApplicationPreferencesTests.DefaultsAndPersistence),
    ("Application preferences persist holiday appearance independently", ApplicationPreferencesTests.HolidayAppearancePersistsIndependently),
    ("Application preferences reject invalid holiday values and unknown fields", ApplicationPreferencesTests.HolidayAppearanceRejectsInvalidPatches),
    ("Application preferences performance mode defaults off and persists", ApplicationPreferencesTests.PerformanceModeDefaultsOffAndPersists),
    ("Application preferences keep read own health off by default and persist it", ApplicationPreferencesTests.ReadOwnHealthIsOffByDefaultAndPersists),
    ("Organization sidebar presence defaults on and persists", ApplicationPreferencesTests.OrganizationSidebarPresenceDefaultsOnAndPersists),
    ("Sidebar mute projection publishes nothing for a damaged saved policy", SidebarMuteConfirmedReadTests.Run),
    ("Application preferences reject invalid read own health values", ApplicationPreferencesTests.ReadOwnHealthRejectsInvalidPatches),
    ("Application preferences keep read own health in background off by default and persist it", ApplicationPreferencesTests.ReadOwnHealthInBackgroundIsOffByDefaultAndPersists),
    ("Own health reading: display rules, capture lifecycle, model file and privacy", HudHealthTests.Run),
    ("Preview help acknowledgement preserves independent local preferences", ApplicationPreferencesTests.PreviewGuidePersistsIndependently),
    ("Application preferences publish committed native presentation language", ApplicationPreferencesTests.LivePresentationLanguage),
    ("Application preferences project legacy WPF behavior without a Desktop dependency", ApplicationPreferencesTests.LegacyApplicationBehaviorIsProjectedWithoutWpf),
    ("Application preferences keep older v1 files readable", ApplicationPreferencesTests.OlderV1PreferencesRemainReadable),
    ("Application preferences reject unsupported values without mutation", ApplicationPreferencesTests.InvalidUpdateFailsClosed),
    ("Application preferences recover corrupt local JSON to safe defaults", ApplicationPreferencesTests.CorruptFileRecoversToDefaults),
    ("Application preferences reject stale revisions without mutation", ApplicationPreferencesTests.RevisionConflictFailsClosed),
    ("Application preferences expose retryable read failures", ApplicationPreferencesTests.ReadFailureIsExplicitAndRetryable),
    ("Application preferences reject account context", ApplicationPreferencesTests.AccountContextIsRejected),
    ("Application preferences roll back Windows startup when saving fails", ApplicationPreferencesTests.StartupRegistrationRollsBackWhenSaveFails),
    ("Application preferences do not touch Windows startup before the first choice", ApplicationPreferencesTests.StartupRegistrationWaitsForTheFirstChoice),
    ("Application preferences apply an explicit startup decline only on continue", ApplicationPreferencesTests.DecliningStartupIsAppliedOnlyOnContinue),
    ("Windows startup command targets the Flutter client", () =>
    {
        ApplicationPreferencesTests.StartupCommandTargetsTheFlutterExecutable();
        return Task.CompletedTask;
    }),
    ("Flutter installation enforces ownership, confirmation and replay guards", FlutterInstallationMaintenanceTests.OwnershipConfirmationAndReplayGuards),
    ("Reused Explorer window reports open success", ApplicationSupportTests.ReusedExplorerWindowReportsOpenSuccess),
    ("Diagnostic connection probe is bounded and unauthenticated", ApplicationSupportTests.ConnectionProbeIsBoundedAndDoesNotAuthenticate),
    ("Cache cleanup preserves user and unknown files", () => { ApplicationSupportTests.CacheCleanupPreservesUserAndUnknownFiles(); return Task.CompletedTask; }),
    ("Image cache safety preserves prefix lookalikes", () => { ImageCacheMaintenanceSafetyTests.PrefixLookalikesArePreserved(); return Task.CompletedTask; }),
    ("Image cache safety preserves imported and user asset locations", () => { ImageCacheMaintenanceSafetyTests.ManagedTypesDoNotIncludeImportedOrUserAssets(); return Task.CompletedTask; }),
    ("Image cache safety handles an unused root without creation", () => { ImageCacheMaintenanceSafetyTests.MissingRootDoesNotCreateData(); return Task.CompletedTask; }),
    ("Image cache safety rejects invalid directory shapes", () => { ImageCacheMaintenanceSafetyTests.InvalidDirectoryShapesAreNotReportedAsEmpty(); return Task.CompletedTask; }),
    ("Image cache safety preflights linked candidates", () => { ImageCacheMaintenanceSafetyTests.LinksAreRejectedBeforeAnyCandidateIsRemoved(); return Task.CompletedTask; }),
    ("Image cache organization maintenance preserves metadata and excluded sources", ImageCacheOrganizationMaintenanceTests.ProtectedImagesAreClearedWithoutRemovingDirectory),
    ("Image cache organization maintenance rejects pre-clear directory images", ImageCacheOrganizationMaintenanceTests.OldDirectoryCannotRepersistImage),
    ("Image cache organization maintenance fences empty pending work", ImageCacheOrganizationMaintenanceTests.ZeroCountStillFencesPendingImages),
    ("Image cache organization maintenance preserves refusal and offline selection", ImageCacheOrganizationMaintenanceTests.RefusalAndOfflineSelectionRemainAuthoritative),
    ("Image cache organization maintenance rejects old media observation", ImageCacheOrganizationMaintenanceTests.OldMediaObservationCannotRepersistImage),
    ("Image cache organization maintenance fences late Native directory images", ImageCacheOrganizationMaintenanceTests.SlowNativeDirectoryCannotRefillMemory),
    ("Image cache organization maintenance retains pagination through image-only change", ImageCacheOrganizationMaintenanceTests.ContinuationSurvivesImageOnlyChange),
    ("Image cache organization maintenance rejects corrupt policy before file deletion", ImageCacheOrganizationMaintenanceTests.CorruptPolicyDoesNotReportSuccessOrDeleteLegacyFiles),
    ("Image cache organization maintenance fences media before first directory", ImageCacheOrganizationMaintenanceTests.MediaAdmittedBeforeFirstDirectoryIsFenced),
    ("Image cache organization maintenance uses actual Native multi-chunk media fence", FirstUseModeTests.ActualNativeMediaMaintenanceFence),
    ("Image cache organization maintenance rejects writer contention", ImageCacheOrganizationMaintenanceTests.WriterContentionCannotConfirmCleanup),
    ("Image cache organization maintenance rejects protected directory junction", ImageCacheOrganizationMaintenanceTests.ProtectedDirectoryJunctionIsRejectedBeforeDeletion),
    ("Application support projects a path-free diagnostic snapshot", ApplicationSupportTests.DispatcherProjectsStructuredSafeSnapshot),
    ("Data location is explicit and read-only", ApplicationSupportTests.DataLocationIsExplicitAndDoesNotCreateOrEnumerateData),
    ("Gameplay export whitelists current owner statistics", GameplayDataExportTests.ExportsOnlyWhitelistedCurrentStatistics),
    ("Gameplay export cancellation and account switch write nothing", GameplayDataExportTests.CancellationAndAccountSwitchWriteNothing),
    ("Gameplay export rejects unreadable statistics before picker", GameplayDataExportTests.InvalidDataDoesNotOpenPicker),
    ("Gameplay export protects existing files and owned storage", GameplayDataExportTests.ExistingFilesAndOwnedStorageAreProtected),
    ("Gameplay export prevents duplicate dialogs", GameplayDataExportTests.DuplicateRequestsDoNotOpenAnotherPicker),
    ("Gameplay export responds to cancellation", GameplayDataExportTests.CancellationTokenStopsBeforeWrite),
    ("Gameplay export rejects unsigned and injected requests", GameplayDataExportTests.RequestRequiresCurrentAccountAndNoInjectedData),
    ("Gameplay export removes uncommitted temporary files", () => { GameplayDataExportTests.FailedCommitCleansTemporaryFile(); return Task.CompletedTask; }),
    ("Gameplay export canonical route reuses statistics and cancels on switch", GameplayExportIntegrationTests.ReusesAccountOwner),
    ("Application support checks writable data and readable Game.log", () =>
    {
        ApplicationSupportTests.WindowsInspectorChecksFilesWithoutReturningPaths();
        return Task.CompletedTask;
    }),
    ("Application support distinguishes missing Game.log selection", () =>
    {
        ApplicationSupportTests.WindowsInspectorDistinguishesMissingLogSelection();
        return Task.CompletedTask;
    }),
    ("Application support opens only the owned data root", () =>
    {
        ApplicationSupportTests.WindowsInspectorOpensOnlyItsOwnedDataRoot();
        return Task.CompletedTask;
    }),
    ("Application support preserves valid portable installations", () =>
    {
        ApplicationSupportTests.InstallationClassificationPreservesPortableMode();
        return Task.CompletedTask;
    }),
    ("Application support parses the Flutter startup command", () =>
    {
        ApplicationSupportTests.StartupCommandParserAcceptsFlutterExecutable();
        return Task.CompletedTask;
    }),
    ("Application support inspection fails closed", ApplicationSupportTests.DispatcherFailsClosed),
    ("Application support rejects paths supplied by Flutter", ApplicationSupportTests.DispatcherOpensOwnedDirectoryWithoutAcceptingAPath),
    ("Named Pipe owner accepts a fresh Flutter connection after disconnect", PipeOwnerAcceptsReconnect),
    ("Long-running login does not block cancellation on the same connection", LongRunningLoginAcceptsCancellation),
    ("Saturated request queue returns explicit backpressure", SaturatedQueueReturnsBackpressure),
    ("Legacy proof HTTP outage retains its distinct failure classification", IdentityLinkProofOutageTests.Verify),
    ("S2 compatibility read preserves identity, isolation and closed provisioning", S2CompatibilityReadTests.Verify),
    ("Verified compatible login inherits local privacy without migration", S2CompatibilityReadTests.VerifyLocalPrivacyInheritance),
    ("S2 existing account link reuses proof, preserves manual choice and cancellation", S2ExistingAccountLinkTests.Verify),
    ("S2 account password recovery preserves anonymous WPF contract and secret boundaries", PasswordRecoveryTests.Verify),
    ("Retired legacy login projects a stable hint without writing credentials or changing SCM", LegacyPasswordLoginTests.Retirement),
    ("S2 legacy account login preserves credentials without granting SCM access", LegacyPasswordLoginTests.Verify),
    ("Bound legacy login and restart require SCM", LegacyPasswordLoginTests.BoundLoginRequiresScm),
    ("Legacy hangar migration Bridge isolates pages and account changes", LegacyPasswordLoginTests.HangarMigrationBridge),
    ("Legacy hangar selection requires explicit owner consent without writes", LegacyHangarSelectionTests.Verify),
    ("Headless account owner restores an empty vault as signed out", EmptyVaultProjectsSignedOut),
    ("Transient SCM restore failure preserves credentials and projects a retry state", TransientRestoreProjectsRecoverableState),
    ("Rejected SCM refresh credential is deleted and requires authorization", AccountSessionRestoreTests.RejectedCredentialProjectsReauthorization),
    ("Explicit refresh invalid_grant retires credentials without retry", AccountSessionRestoreTests.RefreshStatusRejection),
    ("Ambiguous refresh failures retain credentials and recover", AccountSessionRestoreTests.RefreshStatusTransient),
    ("Privacy refresh preserves transient credentials and existing backoff", () => AccountSessionRestoreTests.PrivacyRefresh()),
    ("SCM identity mismatch is contained as a reauthorization state", AccountSessionRestoreTests.IdentityMismatchProjectsReauthorization),
    ("First restored account root persists display at its Native generation", async () => { await AccountSessionRestoreTests.ColdFirstContent("none"); }),
    ("Authenticated cached avatar stays owner-scoped and optional", AccountSessionRestoreTests.AuthenticatedCachedAvatarGuards),
    ("First restored account display observes cancellation retirement and optional storage failure", AccountSessionRestoreTests.FirstRootDisplayObservationGuards),
    ("Restore display reads actual cached profile while token and identity requests are pending", async () =>
    {
        foreach (var stage in new[] { "token", "identity" })
        {
            var result = await AccountSessionRestoreTests.ColdFirstContent(stage);
            if (!result.LocalFirstObserved) throw new InvalidOperationException("Cached profile was not published while " + stage + " was held.");
        }
    }),
    ("Restore display withdraws cancelled retired and replaced credentials before late replies", AccountSessionRestoreTests.RestoreDisplayBoundaries),
    ("Restore display remains read-only through its own authenticated owner preparation", AccountSessionRestoreTests.RestoreDisplayOwnerPreparation),
    ("Restore display requires original credential and matching saved owner admission", AccountSessionRestoreTests.RestoreDisplayAdmission),
    ("Restore display completion preserves actual outage and rejection boundaries", AccountSessionRestoreTests.RestoreDisplayOutcomes),
    ("Restore display retires historical files when fresh local storage ownership changes", AccountSessionRestoreTests.RestoreDisplayStorageOwnerChange),
    ("Restore display opt-in validates finite schema without selecting an account", AccountSessionRestoreTests.RestoreDisplayOptionValidation),
    ("Cold SCM identity 401 rejects only the original credential and respects its writer", AccountSessionRestoreTests.UnauthorizedIdentityProjectsReauthorization),
    ("Runtime SCM invalidation advances generation and requires authorization", AccountSessionRestoreTests.RuntimeInvalidationProjectsReauthorization),
    ("Personal profile verification outage preserves the account without credential refresh", AccountSessionRestoreTests.PersonalProfileOutagePreservesAccount),
    ("SCM restore timeout is recoverable and never reports user cancellation", AccountSessionRestoreTests.RestoreTimeoutIsRecoverable),
    ("SCM offline display selection follows exact retained credential version", AccountSessionRestoreTests.OfflineDisplaySelection),
    ("SCM restore reuses a committed refresh while identity is temporarily unavailable", AccountSessionRestoreTests.UnavailableIdentityReusesCommittedRefresh),
    ("SCM rejected credential asks to sign in again after restart", AccountSessionRestoreTests.RejectedCredentialAsksToSignInAgainAfterRestart),
    ("Host test processes never fall back to the configured data root", () => { HostDataRootIsolationTests.Verify(); return Task.CompletedTask; }),
    ("Manual offline selection requires original retained credential", AccountSessionRestoreTests.ManualOfflineCredentialSelection),
    ("Offline avatar bytes survive avatar-only preparation and cold restart", FirstUseModeTests.OfflineAvatarSurvivesColdStart),
    ("Offline avatar read failure distinguishes denial from transient outage", FirstUseModeTests.OfflineAvatarReadFailure),
    ("Offline avatar survives a download outage after restart", FirstUseModeTests.OfflineAvatarSurvivesDownloadOutage),
    ("Offline avatar confirmed absent keeps the saved profile", FirstUseModeTests.OfflineAvatarConfirmedAbsent),
    ("Offline avatar cache preserves ownership protection and byte budgets", FirstUseModeTests.OfflineAvatarCacheGuards),
    ("Offline organization directory and logo bytes survive actual warm and cold reads", FirstUseModeTests.OfflineCommunityColdRead),
    ("Offline organization denial withdraws persisted display before warm and cold reads", FirstUseModeTests.OfflineCommunityDenialWithdraws),
    ("Offline organization denial withdraws locked persisted display before warm and cold reads", FirstUseModeTests.OfflineCommunityLockedDenialWithdraws),
    ("Offline organization read policy retains transient data and survives failed withdrawal writes", FirstUseModeTests.OfflineCommunityPolicyFaults),
    ("Offline organization read policy fences older success and refusal races", FirstUseModeTests.OfflineCommunityPolicyReadRaces),
    ("Offline organization read policy bounds consumers and isolates owner admission", FirstUseModeTests.OfflineCommunityPolicyBounds),
    ("Offline organization read policy preserves failed withdrawal across independent stores", FirstUseModeTests.OfflineCommunityCrossStoreFailedWithdrawal),
    ("Offline organization actual reads preserve transient cache and guard admission failures", FirstUseModeTests.OfflineCommunityReadAdmissionAndTransient),
    ("Offline organization writer contention waits for a brief ordinary cache write", FirstUseModeTests.OfflineCommunityWriterContention),
    ("Offline organization writer contention preserves cancellation before remote IO", FirstUseModeTests.OfflineCommunityWriterWaitCancellation),
    ("Offline organization writer contention rechecks retirement before remote IO", FirstUseModeTests.OfflineCommunityWriterWaitRetirement),
    ("Offline organization writer contention remains bounded without unprotected HTTP", FirstUseModeTests.OfflineCommunityWriterWaitBounded),
    ("Offline organization actual late HTTP success cannot revive a refusal", FirstUseModeTests.OfflineCommunityLateHttpSuccess),
    ("Offline organization read policy survives actual process exit and failed refusal publication", FirstUseModeTests.OfflineCommunityPolicyActualProcess),
    ("Offline organization display isolates owners and retired writes, bounds pages and media, and heals corruption", FirstUseModeTests.OfflineCommunityGuards),
    ("Offline organization deferred media publishes only complete matching content", FirstUseModeTests.OfflineCommunityDeferredLogo),
    ("Organization directory read failures classify modern and legacy transport without retaining caller cancellation", CommunityDirectoryFailureTests.Classify),
    ("Organization directory read failures cross the actual runtime without retiring the root owner", CommunityDirectoryFailureTests.ActualRuntime),
    ("Network-outage Bridge retains only exact-owner display", AccountSessionRestoreTests.NetworkOutageRetainsDisplayThroughBridge),
    ("Offline organization pagination keeps exact snapshot and missing-page semantics", OfflineCommunityPaginationTests.Run),
    ("SCM restore cannot replace a concurrent login", AccountSessionRestoreTests.RestoreCannotReplaceConcurrentLogin),
    ("SCM restore caller cancellation remains cancelled", AccountSessionRestoreTests.RestoreCallerCancellationRemainsCancelled),
    ("Concurrent delayed unauthorized responses reuse the refreshed session", AccountSessionRestoreTests.ConcurrentUnauthorizedRefresh),
    ("Account completion allows bounded slow upstream responses", AccountCompletionTimeoutTests.SlowCompletionCanFinish),
    ("Account completion preserves cancellation and finite HTTP deadlines", AccountCompletionTimeoutTests.CancellationAndHttpDeadlineStillStop),
    ("Resource reads deliver slow valid profiles through their real callers", ResourceReadTimeoutTests.SlowReadsReachTheirCallers),
    ("Resource reads report timeout as retryable and retain the signed-in account", ResourceReadTimeoutTests.TimeoutIsRetryableWithoutLosingAccount),
    ("Resource reads preserve explicit caller cancellation", ResourceReadTimeoutTests.CallerCancellationStillStopsRead),
    ("Resource reads bound deadlines and preserve writes and queued account context", ResourceReadTimeoutTests.FiniteBudgetsAndQueueKeepTheirBoundaries),
    ("Unconfigured Host defaults to the production environment", UnconfiguredHostUsesProductionDefaults),
    ("RTNETPATH Classification", RtNetPathTests.Classification),
    ("RTNETPATH ProxyAndPrivacy", RtNetPathTests.ProxyAndPrivacy),
    ("RTNETPATH Failures", RtNetPathTests.Failures),
    ("RTNETPATH Timeout", RtNetPathTests.Timeout),
    ("SCM-BLOCK Detects", ScmBlockTests.Detects),
    ("SCM-BLOCK OrdinaryRedirects", ScmBlockTests.OrdinaryRedirects),
    ("SCM-BLOCK SingleTrial", ScmBlockTests.SingleTrial),
    ("SCM-BLOCK ParallelBlocksShareOneStep", ScmBlockTests.ParallelBlocksShareOneStep),
    ("SCM-BLOCK Backoff", ScmBlockTests.Backoff),
    ("SCM-BLOCK TrialRelease", ScmBlockTests.TrialRelease),
    ("SCM-BLOCK OnlyReadsBlocked", ScmBlockTests.OnlyReadsBlocked),
    ("SCM-BLOCK OnlyWritesBlocked", ScmBlockTests.OnlyWritesBlocked),
    ("SCM-BLOCK MalformedRedirect", ScmBlockTests.MalformedRedirect),
    ("SCM-BLOCK PresenceWriteSentOnce", ScmBlockTests.PresenceWriteSentOnce),
    ("SCM-BLOCK TradeProfileWriteSentOnce", ScmBlockTests.TradeProfileWriteSentOnce),
    ("SCM-BLOCK DailySignWriteSentOnce", DailySignBridgeTests.BlockedDraw),
    ("SCM-BLOCK IndependentOrigins", ScmBlockTests.IndependentOrigins),
    ("SCM-BLOCK Diagnostics", ScmBlockTests.Diagnostics),
    ("SCM-BLOCK OwnerLinkTraffic", ScmBlockTests.OwnerLinkTraffic),
    ("SCM-BLOCK DomesticRefreshRecordedOnce", ScmBlockTests.DomesticRefreshRecordedOnce),
    ("SCM-BLOCK LoginWhileCooling", ScmBlockTests.LoginWhileCooling),
    ("SCM-BLOCK LoginExchangeBlocked", ScmBlockTests.LoginExchangeBlocked),
    ("SCM-BLOCK KeepsCredentials", AccountSessionRestoreTests.ScmBlockKeepsCredentials),
    ("SCM-BLOCK ReadBlockKeepsCredentials", AccountSessionRestoreTests.ScmReadBlockKeepsCredentials),
    ("SCM-BLOCK HeldRestoreFollowsBrake", AccountSessionRestoreTests.HeldRestoreFollowsBrake),
    ("SCM-BLOCK BackoffWindowLogsOnce", AccountSessionRestoreTests.BackoffWindowLogsOnce),
    ("SCM-BLOCK FirstUseLoginNamesBlock", FirstUseBusinessOwnerTests.FirstUseLoginNamesBlock),
    ("SCM-BLOCK OnlineReviewLoginNamesBlock", FirstUseBusinessOwnerTests.OnlineReviewLoginNamesBlock),
    ("SCM-BLOCK RetainedSignInNamesBlock", FirstUseBusinessOwnerTests.RetainedSignInNamesBlock),
    ("SCM-BLOCK ReauthorizeNamesBlock", FirstUseBusinessOwnerTests.ReauthorizeNamesBlock),
    ("SCM-BLOCK InstalledIdentityReadBlocked", FirstUseBusinessOwnerTests.InstalledIdentityReadBlocked),
    ("RTROUTE MarketBurst", RtRouteTests.MarketBurst),
    ("RTROUTE SuccessBreaksStreak", RtRouteTests.SuccessBreaksStreak),
    ("RTROUTE RecoveredRoute", RtRouteTests.RecoveredRoute),
    ("RTROUTE MarketDeadline", RtRouteTests.MarketDeadline),
    ("RTROUTE CallerCancel", RtRouteTests.CallerCancel),
    ("RTROUTE BodyFailure", RtRouteTests.BodyFailure),
    ("RTROUTE StaleLogin", RtRouteTests.StaleLogin),
    ("RTROUTE StaleRevision", RtRouteTests.StaleRevision),
    ("RTROUTE StrictProbe", RtRouteTests.StrictProbe),
    ("RTROUTE SuccessDuringProbe", RtRouteTests.SuccessDuringProbe),
    ("RTROUTE ManualDuringProbe", RtRouteTests.ManualDuringProbe),
    ("RTROUTE ResourceFailures", RtRouteTests.ResourceFailures),
    ("RTROUTE DirectHandler", RtRouteTests.DirectHandler),
    ("RTROUTE ChinaZoneOnly", RtRouteTests.ChinaZoneOnly),
    ("RTROUTE ChinaHomeOnly", RtRouteTests.ChinaHomeOnly),
    ("RTROUTE Healthy", RtRouteTests.Healthy),
    ("RTROUTE RestartRedetects", RtRouteTests.RestartRedetects),
    ("RTROUTE LegacyPreferenceIgnored", RtRouteTests.LegacyPreferenceIgnored),
    ("RTROUTE Cooldown", RtRouteTests.Cooldown),
    ("RTROUTE RollbackIgnores299Seconds", RtRouteTests.RollbackIgnores299Seconds),
    ("RTROUTE RollbackCounts300Seconds", RtRouteTests.RollbackCounts300Seconds),
    ("RTROUTE StaleHeartbeatSuccess", RtRouteTests.StaleHeartbeatSuccess),
    ("RTROUTE ConcurrentConnectRevisions", RtRouteTests.ConcurrentConnectRevisions),
    ("RTROUTE RealtimeRedetect", RtRouteTests.RealtimeRedetect),
    ("RTROUTE RealtimeMode", RtRouteTests.RealtimeMode),
    ("RTROUTE LateTicketFailure", RtRouteTests.LateTicketFailure),
    ("RTROUTE Manual", RtRouteTests.Manual),
    ("RTROUTE Denied", RtRouteTests.Denied),
    ("RTROUTE Redetect", RtRouteTests.Redetect),
    ("RTROUTE ChangeMode", RtRouteTests.ChangeMode),
    ("RTROUTE Expired", RtRouteTests.Expired),
    ("RTROUTE ManualRoutes", RtRouteTests.ManualRoutes),
    ("RTROUTE TaipeiAndOtherZones", RtRouteTests.TaipeiAndOtherZones),
    ("RTROUTE DomesticOnly", RtRouteTests.DomesticOnly),
    ("RTROUTE OverseasOnly", RtRouteTests.OverseasOnly),
    ("RTROUTE FastDomestic", RtRouteTests.FastDomestic),
    ("RTROUTE BothFailed", RtRouteTests.BothFailed),
    ("RTROUTE DiscoveryFailure", RtRouteTests.DiscoveryFailure),
    ("RTROUTE SelectionOnly", RtRouteTests.SelectionOnly),
    ("RTROUTE Takeover", RtRouteTests.Takeover),
    ("RTROUTE SlowDomestic", RtRouteTests.SlowDomestic),
    ("RTROUTE NonMainlandHome", RtRouteTests.NonMainlandHome),
    ("Regional discovery uses one classifier and direct domestic fallback", ScmRegionFallbackTests.Verify),
    ("DomesticWebSocketBase", ScmRegionFallbackTests.DomesticWebSocketBase),
    ("DiscoveryFailureUsesDomestic", ScmRegionFallbackTests.DiscoveryFailureUsesDomestic),
    ("CnUsesDomestic", ScmRegionFallbackTests.CnUsesDomestic),
    ("DomesticFallbackLoginFailure", ScmRegionFallbackTests.DomesticFallbackLoginFailure),
    ("NonCnUsesEnvironment", ScmRegionFallbackTests.NonCnUsesEnvironment),
    ("Regional startup ignores old files", ScmRegionFallbackTests.OldRegionFileIgnoredAcrossStarts),
    ("Regional login failures select overseas on next startup", ScmRouteStateTests.LoginFailures),
    ("PendingRouteAllowsStartupAndReads", ScmRouteStateTests.PendingRouteAllowsStartupAndReads),
    ("LoginWaitsForResolvedRoute", ScmRouteStateTests.LoginWaitsForResolvedRoute),
    ("FiveConsumersWaitBeforeHttp", ScmRouteStateTests.FiveConsumersWaitBeforeHttp),
    ("GetCurrentWithoutAcceptsRestoringIsByteIdentical", ScmRouteStateTests.GetCurrentWithoutAcceptsRestoringIsByteIdentical),
    ("PendingRestoreReturnsDisplayOnly", ScmRouteStateTests.PendingRestoreReturnsDisplayOnly),
    ("RestoringGrantsNoPermissions", ScmRouteStateTests.RestoringGrantsNoPermissions),
    ("LateRestoreDoesNotOverrideSignOut", ScmRouteStateTests.LateRestoreDoesNotOverrideSignOut),
    ("ScmRouteReadWithoutAcceptsCheckingIsLegacyShape", ScmRouteStateTests.ScmRouteReadWithoutAcceptsCheckingIsLegacyShape),
    ("ScmRouteReadReportsChecking", ScmRouteStateTests.ScmRouteReadReportsChecking),
    ("Regional preferences and safe bridge projections", ScmRouteStateTests.PreferencesAndBridge),
    ("Regional redetection preserves mode and forced domestic does not fall back", ScmRouteStateTests.RedetectionAndForcedDomestic),
    ("SCM login classifies route failures after authorization", ScmRouteStateTests.LoginRouteErrors),
    ("Regional website roots preserve identity and URL paths", ScmWebsiteRoutingTests.Verify),
    ("SCM section 9 offline Host contracts", ScmSpecSection9Tests.Run),
    ("SCM spec H1-H3: stable chat ids, business codes on direct DTOs, no server text in logs", ScmSpecHostTests.Run),
    ("Production Host rejects retained loopback service routes", ProductionHostRejectsLoopbackRoutes),
    ("Production account access can be explicitly disabled", ProductionAccountAccessCanBeExplicitlyDisabled),
    ("SCM runtime isolates production and IDEA development accounts", ScmRuntimeIsolatesProductionAndDevelopment),
    ("SCM regional routing preserves the stable account environment", ScmRegionalRoutePreservesStableEnvironment),
    ("Account lifecycle and scoped profile actions retain the retired-operation gate", AccountLifecycleIsEnabled),
    ("Profile salute: composite POST and escaped path", ProfileSaluteTests.Created),
    ("Profile salute: already today is fresh", ProfileSaluteTests.AlreadyToday),
    ("Profile salute: self", () => ProfileSaluteTests.Error(HttpStatusCode.BadRequest, "profile.salute_self")),
    ("Profile salute: denied", () => ProfileSaluteTests.Error(HttpStatusCode.Forbidden, "profile.salute_denied")),
    ("Profile salute: unauthorized without replay", () => ProfileSaluteTests.Error(HttpStatusCode.Unauthorized, "account.reauthorization_required")),
    ("Profile salute: unavailable", () => ProfileSaluteTests.Error(HttpStatusCode.ServiceUnavailable, "profile.visitor_unavailable")),
    ("Profile salute: timeout", () => ProfileSaluteTests.TransportFailure(new TaskCanceledException())),
    ("Profile salute: network failure", () => ProfileSaluteTests.TransportFailure(new HttpRequestException())),
    ("Profile salute: signed out", ProfileSaluteTests.SignedOut),
    ("Profile salute: account and generation guards", ProfileSaluteTests.ContextGuards),
    ("Profile salute: stale replies", ProfileSaluteTests.StaleReplies),
    ("Profile salute: caller cancellation", ProfileSaluteTests.CallerCancellation),
    ("Profile salute: invalid targets", ProfileSaluteTests.InvalidTargets),
    ("Profile salute: malformed success", ProfileSaluteTests.InvalidResult),
    ("Account preference action crosses the real runtime gate", AccountPreferenceRuntimeRoute),
    ("Account profile cache action crosses the real runtime gate", AccountProfileCacheRuntimeRoute),
    ("Account preference write confirms without replacing the login", AccountPreferenceActionTests.SaveConfirmsWithoutReplacingLogin),
    ("Account preference confirmed write survives cache persistence failure", AccountPreferenceActionTests.ConfirmedWriteSurvivesCacheFailure),
    ("Account preference confirmed write does not reread auxiliary directory", AccountPreferenceActionTests.ConfirmedWriteDoesNotReadDirectory),
    ("Account preference cancellation reconciles the remote value without replay", AccountPreferenceActionTests.CancelledConfirmationDoesNotReplayWrite),
    ("Account preference authorization failures never write", AccountPreferenceActionTests.AuthorizationFailuresDoNotWrite),
    ("Account preference invalid inputs and stale contexts fail closed", AccountPreferenceActionTests.BadRequestsNeverAuthorize),
    ("Account preference write failure preserves cache and supports retry", AccountPreferenceActionTests.SaveFailureKeepsCacheAndCanRetry),
    ("Account profile cache clear is local and account-isolated", AccountPreferenceActionTests.ClearIsLocalAndIsolated),
    ("Account profile cache failure remains visible and retryable", AccountPreferenceActionTests.ClearFailureIsNotReportedAsSuccess),
    ("Account preference unconfirmed writes recover through a normal read", AccountPreferenceActionTests.UnconfirmedSaveNeverReplacesCache),
    ("Account preference browser decline retains callback state validation", AccountPreferenceActionTests.BrowserDeclineKeepsCallbackStateProtection),
    ("Account settings profile cache retains only explicitly transient read failures", AccountPreferenceActionTests.ReadCacheFailureMatrix),
    ("Account settings profile cache preserves fresh network content on disk failure", AccountPreferenceActionTests.ReadCacheWriteFailure),
    ("Account settings profile cache cannot revive rejected content after a failed delete", AccountPreferenceActionTests.ReadCacheHardDenial),
    ("Account settings profile read cancellation and retirement do not restore authorization", AccountPreferenceActionTests.ReadCacheLifecycle),
    ("Account settings profile cache follows confirmed preference writes and explicit clears", AccountPreferenceActionTests.ReadCacheMutations),
    ("Account profile persistent cache cleans only owned temporary files and isolates subjects", ScmProfileCacheStorageTests.Storage),
    ("Account profile persistent cache coordinates independent writer processes without blocking readers", ScmProfileCacheStorageTests.Processes),
    ("Account profile persistent cache validates bounded opaque owner data", ScmProfileCacheStorageTests.OwnerAndBounds),
    ("Account profile persistent cache recovers its owned files after an interrupted writer", ScmProfileCacheStorageTests.InterruptedWriter),
    ("Account staged profile cached display is local and strictly scoped", AccountPreferenceActionTests.StagedCacheIsLocalAndScoped),
    ("Account staged profile fresh display does not read auxiliary directory", AccountPreferenceActionTests.StagedLiveDoesNotReadDirectory),
    ("Account staged profile public directory neither blocks account IO nor survives retirement", AccountPreferenceActionTests.StagedDirectoryIsIndependentAndRetired),
    ("Account staged profile cancellation reaches actual pipe HTTP and frees private account queue", AccountPreferenceActionTests.StagedPipeCancellationReachesHttp),
    ("Stalled account current pipe cancellation releases the account gate", AccountPreferenceActionTests.StalledCurrentPipeCancellationReleasesAccountGate),
    ("Stalled restore row 1: retry and another read share a pending restore", () => AccountSessionRestoreTests.StalledRestoreDisplayPipeCancellationReleasesAccountGate(1)),
    ("Stalled restore row 2: login reaches authorization while restore is pending", () => AccountSessionRestoreTests.StalledRestoreDisplayPipeCancellationReleasesAccountGate(2)),
    ("Stalled restore row 3: a pending retry does not block the login barrier", () => AccountSessionRestoreTests.StalledRestoreDisplayPipeCancellationReleasesAccountGate(3)),
    ("Login waits for a short account mutation", () => AccountSessionRestoreTests.LoginWaitsForMutationGate(timeoutExpected: false)),
    ("Login reports busy when the mutation gate wait expires", () => AccountSessionRestoreTests.LoginWaitsForMutationGate(timeoutExpected: true)),
    ("Account staged profile cancellation prevents queued private IO before worker admission", AccountPreferenceActionTests.StagedPipeCancelsBeforeQueueAdmission),
    ("Account staged profile bounded local display retains capacity with every ordinary pipe worker held", AccountPreferenceActionTests.StagedPipeLocalDisplayHasCapacity),
    ("Account staged profile canceled work still delivers independent real account retirement", AccountPreferenceActionTests.StagedPipePreservesIndependentRootRetirement),
    ("Account staged profile cancellation cannot cross pipe connections or cancel writes", AccountPreferenceActionTests.StagedPipeCancellationCannotCrossConnectionOrWrite),
    ("Account staged profile public directory failures never retire or clear independent private data", AccountPreferenceActionTests.StagedDirectoryFailuresStayIndependent),
    ("Account staged profile cancellation keeps ownership through actual callback completion", AccountPreferenceActionTests.StagedReadCancellationOwnsCallbackExit),
    ("Account staged profile confirmed memory remains visible while older disk data is suppressed", AccountPreferenceActionTests.StagedConfirmedMemorySurvivesSuppressedDisk),
    ("Account staged profile confirmed preference response and cache share the real observation time", AccountPreferenceActionTests.StagedConfirmedWriteObservationIsShared),
    ("Official fleet V2 observations retain original per-row deadlines", () => OfficialFleetIdentityObservationTests.Run()),
    ("Official fleet existing SCM reads preserve scope and unknown private facts", OfficialFleetReadTests.Run),
    ("Official fleet read failures distinguish transient transport and invalid authorization or data", OfficialFleetReadTests.Failures),
    ("Official fleet optional profile failures preserve identity with independent read metadata", OfficialFleetReadTests.ProfileReads),
    ("Official fleet identity and other reads do not wait for deferred public profile IO", OfficialFleetReadTests.DeferredProfile),
    ("Official fleet production Runtime admits existing member and communication routes", OfficialFleetReadTests.RuntimeFleetRoutes),
    ("Official fleet deferred public read cannot delay logout events or cross retirement", OfficialFleetReadTests.DeferredProfileLifecycle),
    ("Official fleet communication dispatcher preserves scope and retirement", OfficialFleetCommunicationBridgeTests.Run),
    ("CX-PREVIEW-BRAKE context, single read, references, validation and error mapping", OfficialFleetPreviewAuthorTests.Run),
    ("CX-CHAT-COST surfaces, bounds, references and old relay compatibility", OfficialFleetPreviewAuthorTests.ChatRenewalContract),
    ("CX-CHAT-COST archive and uncertain send confirmation", OfficialFleetPreviewAuthorTests.ChatRenewalArchiveAndConfirmation),
    ("CX-CHAT-COST exact brake fallback and unavailable renewal", OfficialFleetPreviewAuthorTests.ChatAuthorsBrakeFallback),
    ("CX-074 main fleet overlay chat author display and proof", OfficialFleetPreviewAuthorTests.OverlayChatAuthorDisplay),
    ("CX-074 author capability withdrawn before overlay publication", OfficialFleetPreviewAuthorTests.OverlayChatAuthorRevokedBeforePublication),
    ("CX-074 hidden chat detail fences earlier visible reads", OfficialFleetPreviewAuthorTests.OverlayChatAuthorHiddenInDetail),
    ("CX-CHAT-LAPSED announcements expired remain unavailable", () => CommunityMemberReferenceAuthorTests.LapsedAnnouncementAuthors(-16)),
    ("CX-CHAT-LAPSED announcements future remain unavailable", () => CommunityMemberReferenceAuthorTests.LapsedAnnouncementAuthors(11)),
    ("Official fleet projection preserves SCM authority and rejects invalid ranks", OfficialFleetProjectionPreservesAuthority),
    ("Official fleet projection distinguishes missing and conflicting membership", OfficialFleetProjectionRejectsAmbiguousMembership),
    ("SCM bootstrap projects only account-scoped active overlay appearances", ScmBootstrapProjectsOverlayEntitlements),
    ("Automatic token refresh revalidates overlay qualification without stale or cross-account grants", OverlayEntitlementRefreshTests.Verify),
    ("Personal profile reads from the Java resource service without Relay", JavaPersonalProfileReadsWithoutRelay),
    ("Personal profile writes to Java with optimistic revision", JavaPersonalProfileWritesWithRevision),
    ("Manual migration uses Java and preserves scoped confirmation payload", LegacyProfileMigrationWire),
    ("Manual migration crosses the real runtime gate before reaching the account owner", LegacyProfileMigrationRuntimeRoute),
    ("Legacy Relay lease uses SCM bearer and reads the owner profile", LegacyRelayLeaseReadsOwnerProfile),
    ("Legacy Relay lease rejects a mismatched linked account", LegacyRelayLeaseRejectsAccountMismatch),
    ("Final Host layers remain independent from Desktop and WPF", HostLayersRemainWpfIndependent)
}.Concat(OrganizationActivitiesBridgeTests.Cases).ToArray();

tests = tests.Concat(LocalDetailedRecordsFixTests.Cases).Concat(FirstUseBusinessOwnerTests.LocalRecordsMatrixCases)
    .Concat(PrivacyIdentityLoopTests.Cases).Concat(AppStatsHeartbeatTests.Cases).Concat(SignedOutHeartbeatTests.Cases).Concat(SharingReviewRegressionTests.VisibilityResumeCases)
    .Concat(OfficialHangarDiagnosticTests.Cases).Concat(PublicationReceiptDiagnosticTests.Cases)
    .Concat(OfficialFleetReadTests.MemberDiagnosticCases())
    .Concat(OfficialFleetEntryDiagnosticTests.Cases()).Concat(OfficialFleetActivationDiagnosticTests.Cases())
    .Concat(OfficialHangarShapeDiagnosticTests.Cases()).Concat(OfficialAnnouncementDiagnosticTests.Cases())
    .Concat(OfficialChatAuthorDiagnosticTests.Cases()).Concat(new (string, Func<Task>)[] { ("CX-CLOCK-SKEW ten-second identity grace and bounded fields", OfficialFleetServerClockTests.Run), ("CX-CLOCK-SKEW Host display text parsing", OfficialFleetRealtimeTextParsingTests.Run) }).ToArray();

tests = tests.Concat(DailySignBridgeTests.Cases).ToArray();
tests = tests.Concat(HangarSharingUnavailableCodeTests.Cases).ToArray();
tests = tests.Concat(PointsShopTabStoreTests.Cases).ToArray();
tests = tests.Concat(AccountSessionRestoreTests.PointsBridgeTests.OwnershipLogCases
    .Select(test => ("Points ownership log " + test.Name, test.Run))).ToArray();
tests = tests.Append(("First-use installed activities reach Hong Kong and recover writes", FirstUseBusinessOwnerTests.ActivitiesInstalled)).ToArray();
tests = tests.Concat(GameLogRuntimeTests.OwnerGraceCases).ToArray();
tests = tests.Concat(InGameEvidenceTests.Cases).ToArray();
tests = tests.Concat(GameTelemetryTests.Cases).ToArray();
tests = tests.Concat(OwnerUnavailableCodeTests.Cases).ToArray();
tests = args is ["--auth-log-rotate-only"]
    ? ScmAuthLogRotationTests.Cases
    : tests.Concat(ScmAuthLogRotationTests.Cases).ToArray();

var failures = new List<string>();
var executed = 0;
var skipped = 0;
foreach (var (name, test) in tests)
{
    if (args is ["--global-quiet-only"] && !name.StartsWith("Global quiet: ", StringComparison.Ordinal)) continue;
    if (args is ["--crash-merge-only"] && !name.StartsWith("GameLog crash merge", StringComparison.Ordinal)) continue;
    if (args is ["--token-backoff-only"] && !name.StartsWith("TOKEN-BACKOFF ", StringComparison.Ordinal)) continue;
    if (args.Length == 2 && args[0] == "--filter" &&
        !name.Contains(args[1], StringComparison.OrdinalIgnoreCase))
    {
        continue;
    }
    executed++;
    try
    {
        await test();
        Console.WriteLine($"PASS {name}");
    }
    catch (RestrictedSampleAbsentException exception)
    {
        skipped++;
        exception.Report(name);
    }
    catch (Exception exception)
    {
        failures.Add($"{name}: {exception}");
        Console.WriteLine($"FAIL {name}: {exception.Message}");
    }
    // A test that resolves a domestic route must not leak the published SCM website root.
    finally { StarBridge.HostRuntime.Auth.ScmWebsiteRouting.SetActive(null); }
}

if (executed == 0)
{
    Console.Error.WriteLine("No test matched the requested filter.");
    return 1;
}
Console.WriteLine($"SUMMARY PASS {executed - failures.Count - skipped}/{executed}");
if (skipped != 0) Console.WriteLine($"SUMMARY SKIP {skipped}/{executed}");
if (failures.Count != 0)
{
    Console.WriteLine();
    foreach (var failure in failures)
    {
        Console.WriteLine(failure);
    }

    return 1;
}

return 0;

static async Task HostNegotiatesVersionOne()
{
    using var dispatcher = new HostBridgeDispatcher("host-test", () => 7);
    var request = HelloRequest("hello-1");
    var batch = await dispatcher.DispatchAsync(request);
    AssertEqual(BridgeResponseStatuses.Ok, batch.Response.Status, "response status");
    AssertEqual(1, batch.Response.Payload.GetProperty("selectedProtocol").GetInt32(), "selected protocol");
    AssertEqual("host-test", batch.Response.Payload.GetProperty("hostInstanceId").GetString(), "host instance");
    AssertEqual(7L, batch.Response.Payload.GetProperty("sessionGeneration").GetInt64(), "generation");
    AssertEqual(1, batch.Response.Payload.GetProperty("hostCapabilities").GetArrayLength(), "capability count");
}

static async Task HostRejectsIncompatibleVersion()
{
    using var dispatcher = new HostBridgeDispatcher("host-test");
    var request = BridgeEnvelope.Request(
        "host.hello",
        "hello-incompatible",
        0,
        new
        {
            protocols = new { minimum = 2, maximum = 3 },
            capabilities = Array.Empty<string>()
        });
    var batch = await dispatcher.DispatchAsync(request);
    AssertEqual(BridgeResponseStatuses.Error, batch.Response.Status, "response status");
    AssertEqual(
        BridgeErrorCodes.ProtocolIncompatible,
        batch.Response.Error?.Code,
        "stable error code");
}

static async Task PipeOwnerAcceptsReconnect()
{
    var pipeName = $"starbridge-host-test-{Guid.NewGuid():N}";
    using var dispatcher = new HostBridgeDispatcher("host-reconnect");
    await using var server = new NativeHostPipeServer(pipeName, dispatcher);
    using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(10));
    var serverTask = server.RunAsync(lifetime.Token);

    await RoundTrip(pipeName, "first");
    await RoundTrip(pipeName, "second");

    lifetime.Cancel();
    await serverTask;
}

static async Task LongRunningLoginAcceptsCancellation()
{
    var pair = InMemoryBridgeConnection.CreatePair();
    using var dispatcher = new CancellableLoginDispatcher();
    using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(5));
    var server = NativeHostPipeServer.ServeConnectionAsync(
        pair.Right,
        dispatcher,
        lifetime.Token);

    await pair.Left.SendAsync(
        BridgeEnvelope.Request(
            "account.login",
            "login-pending",
            0,
            new { schemaVersion = 1 }),
        lifetime.Token);
    await dispatcher.LoginStarted.Task.WaitAsync(TimeSpan.FromSeconds(2));
    await pair.Left.SendAsync(
        BridgeEnvelope.Request(
            "account.cancelLogin",
            "login-cancel",
            0,
            new { schemaVersion = 1 }),
        lifetime.Token);

    var responses = new Dictionary<string, BridgeEnvelope>(StringComparer.Ordinal);
    await foreach (var response in pair.Left
        .ReadAllAsync(lifetime.Token)
        .WithCancellation(lifetime.Token))
    {
        responses[response.CorrelationId!] = response;
        if (responses.Count == 2)
        {
            break;
        }
    }

    AssertEqual(BridgeResponseStatuses.Ok, responses["login-cancel"].Status, "cancel status");
    AssertEqual(BridgeResponseStatuses.Error, responses["login-pending"].Status, "login status");
    AssertEqual(
        "account.login_cancelled",
        responses["login-pending"].Error?.Code,
        "login cancellation code");

    lifetime.Cancel();
    await pair.Left.DisposeAsync();
    try
    {
        await server;
    }
    catch (OperationCanceledException) when (lifetime.IsCancellationRequested)
    {
        // Expected when the test closes the synthetic connection.
    }
}

static async Task SaturatedQueueReturnsBackpressure()
{
    var pair = InMemoryBridgeConnection.CreatePair(capacity: 512);
    using var dispatcher = new BlockingRequestDispatcher(requiredStarts: NativeHostPipeServer.RequestWorkerCount);
    using var lifetime = new CancellationTokenSource(TimeSpan.FromSeconds(5));
    var server = NativeHostPipeServer.ServeConnectionAsync(
        pair.Right,
        dispatcher,
        lifetime.Token);

    for (var index = 0; index < NativeHostPipeServer.RequestWorkerCount; index++)
    {
        await pair.Left.SendAsync(
            BridgeEnvelope.Request(
                "test.blocking",
                $"running-{index}",
                0,
                new { schemaVersion = 1 }),
            lifetime.Token);
    }

    await dispatcher.RequiredRequestsStarted.Task.WaitAsync(TimeSpan.FromSeconds(2));

    for (var index = 0; index <= BridgeProtocol.DefaultQueueCapacity; index++)
    {
        await pair.Left.SendAsync(
            BridgeEnvelope.Request(
                "test.blocking",
                $"queued-{index}",
                0,
                new { schemaVersion = 1 }),
            lifetime.Token);
    }

    var response = await ReadNext(pair.Left);
    AssertEqual(
        $"queued-{BridgeProtocol.DefaultQueueCapacity}",
        response.CorrelationId,
        "rejected request correlation");
    AssertEqual(BridgeResponseStatuses.Error, response.Status, "backpressure response status");
    AssertEqual(
        BridgeErrorCodes.Backpressure,
        response.Error?.Code,
        "stable backpressure code");
    AssertEqual(true, response.Error?.Retryable, "backpressure retryable flag");

    dispatcher.Release();
    await pair.Left.DisposeAsync();
    await server;
}

static async Task PresenceChangeWakesFriendPublication()
{
    var root = CreateIsolatedDataRoot();
    try {
        var host = new LifecycleAccountHost();
        await host.LoginAsync(default);
        using var runtime = new AccountBridgeRuntime(host);
        var store = new StarBridge.HostRuntime.Settings.PresenceVisibilityStore(root);
        store.Save(StarBridge.Core.Presence.PlayerPresenceVisibilityMode.Invisible, store.Read().Revision, () => {});
        var bridge = new StarBridge.HostRuntime.Settings.PresenceVisibilityBridge(store,
            () => (host.CurrentContext, host.Generation),
            async (_, _, change, token) => { await change(token); return true; },
            (_, _, mode, _) => Task.FromResult(mode));
        var remote = new FriendSharingRuntimeTests.Remote();
        var publisher = new StarBridge.HostRuntime.Privacy.FriendSharingRuntime(remote,
            () => new(host.CurrentContext!, host.Generation, "Fixture", true, null,
                StarBridge.HostRuntime.Presence.GameLogSessionSnapshot.Empty),
            () => true, () => bridge.PublicationMode, false);
        // Inject timer-free, synthetic authority at the composition seam. The
        // production DispatchAsync route must do the wake; no test wake is sent.
        const System.Reflection.BindingFlags flags = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        typeof(AccountBridgeRuntime).GetField("_presenceVisibility", flags)!.SetValue(runtime, bridge);
        typeof(AccountBridgeRuntime).GetField("_friendSharing", flags)!.SetValue(runtime, publisher);
        var request = BridgeEnvelope.Request("presence.set", "wake-fixture", host.Generation,
            new { schemaVersion = 1, expectedRevision = store.Read().Revision, mode = "online" }, host.CurrentContext);
        var reply = await runtime.DispatchAsync(request);
        AssertEqual("ready", reply.Response.Payload.GetProperty("state").GetString(), "visibility confirmed");
        AssertEqual(1, remote.Sources.Count, "confirmed online wakes friends without waiting for timer");
        AssertEqual("AppOnline", remote.Sources.Single().Presence, "fresh friend source");
        var before = remote.Calls.Count;
        await runtime.DispatchAsync(request); // stale revision must not publish
        AssertEqual(before, remote.Calls.Count, "rejected visibility write does not wake publication");
    } finally { Directory.Delete(root, true); }
}

static Task OfficialFleetDiagnosticOperationNames()
{
    static void Check(HttpMethod method, string path, string expected)
    {
        using var request = new HttpRequestMessage(method, "https://privacy.invalid/api/official-fleets/" + path);
        AssertEqual(expected, StarBridge.HostRuntime.Privacy.PrivacyRelayWriter.DiagnosticOperation(request), $"{method} {path}");
    }

    Check(HttpMethod.Post, "realtime/read", "official-read");
    Check(HttpMethod.Post, "realtime/activity", "official-activity");
    Check(HttpMethod.Get, "realtime/context", "official-context");
    Check(HttpMethod.Get, "realtime/consent", "official-consent-read");
    Check(HttpMethod.Put, "realtime/consent", "official-consent-save");
    Check(HttpMethod.Post, "realtime/publish", "official-publish");
    Check(HttpMethod.Get, "x", "official-other");
    return Task.CompletedTask;
}

static async Task LocalPrivacyRuntimeScope()
{
    var directory = CreateIsolatedDataRoot();
    try
    {
        var host = new LifecycleAccountHost();
        await host.LoginAsync(default);
        using var runtime = new AccountBridgeRuntime(host, privacy: new StarBridge.HostRuntime.Privacy.LocalPrivacyStore(directory));
        var request = BridgeEnvelope.Request("privacy.localRead", "privacy-scope", host.Generation,
            new { schemaVersion = 1 }, host.CurrentContext);
        AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(request)).Response.Status, "local privacy routed");
        AssertEqual(true, AccountBridgeRuntime.AdvertisedCapabilities.Contains("privacy.local"), "local capability advertised");
        var save = BridgeEnvelope.Request("privacy.localSave", "privacy-save", host.Generation,
            new { schemaVersion = 1, expectedRevision = 0, operationId = Guid.NewGuid().ToString("N"),
                settings = StarBridge.HostRuntime.Privacy.LocalPrivacySettings.EditorDefaults }, host.CurrentContext);
        AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(save)).Response.Status, "local save routed");
        AssertEqual(0, host.PreferenceWrites, "no remote preference writer");
        AssertEqual(0, host.RoomCommands, "no room publication command");
        var status = BridgeEnvelope.Request("privacy.publicationStatus", "privacy-status", host.Generation,
            new { schemaVersion = 1 }, host.CurrentContext);
        AssertEqual("inactive", (await runtime.DispatchAsync(status)).Response.Payload.GetProperty("state").GetString(), "saved settings never activate publication");
        var injected = status with { Payload = System.Text.Json.JsonSerializer.SerializeToElement(new { schemaVersion = 1, online = true }) };
        AssertEqual("privacy_publication.invalid_request", (await runtime.DispatchAsync(injected)).Response.Error?.Code, "Flutter cannot author live state");
        await host.LogoutAsync(host.CurrentContext!, default);
        AssertEqual("privacy_publication.account_changed", (await runtime.DispatchAsync(status)).Response.Error?.Code, "logout revokes publication status");
        AssertEqual("privacy_local.account_changed", (await runtime.DispatchAsync(request)).Response.Error?.Code, "logout revokes local access");
        await host.LoginAsync(default);
        AssertEqual("privacy_local.account_changed", (await runtime.DispatchAsync(save)).Response.Error?.Code, "relogin rejects old lease");
        var latest = request with { SessionGeneration = host.Generation, AccountContext = host.CurrentContext };
        AssertEqual(1L, (await runtime.DispatchAsync(latest)).Response.Payload.GetProperty("revision").GetInt64(), "same owner reopens local record");
        runtime.Dispose();
        // The runtime-wide retirement gate rejects before any local dispatcher.
        AssertEqual("account.local_mode", (await runtime.DispatchAsync(latest)).Response.Error?.Code, "disposed runtime cannot read settings");
    }
    finally { Directory.Delete(directory, recursive: true); }
}

static async Task FriendsBridgeScope()
{
    var host = new LifecycleAccountHost();
    await host.LoginAsync(default);
    using var runtime = new AccountBridgeRuntime(host);
    AssertEqual(true, AccountBridgeRuntime.AdvertisedCapabilities.Contains("friends.read"), "Friends advertised");
    var activity = BridgeEnvelope.Request("presence.activity", "activity", host.Generation,
        new { schemaVersion = 1, away = true }, host.CurrentContext);
    AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(activity)).Response.Status,
        "Account-scoped app inactivity is accepted without changing settings.");
    foreach (var invalid in new[] {
        activity with { SessionGeneration = host.Generation - 1 },
        activity with { AccountContext = new BridgeAccountContext("test", "scm", "other") },
        activity with { Payload = System.Text.Json.JsonSerializer.SerializeToElement(new { schemaVersion = 1, away = "true" }) },
        activity with { Payload = System.Text.Json.JsonSerializer.SerializeToElement(new { schemaVersion = 1, away = true, handle = "injected" }) }
    }) AssertEqual("presence.activity_invalid", (await runtime.DispatchAsync(invalid)).Response.Error?.Code,
        "Stale, foreign or overbroad activity reports are rejected.");
    var response = await runtime.DispatchAsync(BridgeEnvelope.Request("friends.read", "friends", host.Generation,
        new { schemaVersion = 1 }, host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, response.Response.Status, "Friends wired");
    foreach (var request in new[] {
        BridgeEnvelope.Request("friends.read", "missing", host.Generation, new { schemaVersion = 1 }),
        BridgeEnvelope.Request("friends.read", "stale", host.Generation - 1, new { schemaVersion = 1 }, host.CurrentContext),
        BridgeEnvelope.Request("friends.read", "other", host.Generation, new { schemaVersion = 1 }, new BridgeAccountContext("test", "scm", "other")),
        BridgeEnvelope.Request("friends.execute", "write", host.Generation, new { schemaVersion = 1 }, host.CurrentContext) })
        AssertEqual(BridgeResponseStatuses.Error, (await runtime.DispatchAsync(request)).Response.Status, "Scope and read-only guard");
    AssertEqual(1, host.FriendsReads, "No invalid request reached reader");
    var command = new { schemaVersion = 1, action = "remove", targetRef = "00000000000000000000000000000001" };
    foreach (var request in new[] {
        BridgeEnvelope.Request("friends.execute", "cmd-missing", host.Generation, command),
        BridgeEnvelope.Request("friends.execute", "cmd-stale", host.Generation - 1, command, host.CurrentContext),
        BridgeEnvelope.Request("friends.execute", "cmd-other", host.Generation, command, new BridgeAccountContext("test", "scm", "other")) })
        AssertEqual(BridgeResponseStatuses.Error, (await runtime.DispatchAsync(request)).Response.Status, "Command scope guard");
    AssertEqual(0, host.FriendCommands, "Invalid scope never reaches command owner");
    AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(BridgeEnvelope.Request("friends.execute", "cmd-current", host.Generation, command, host.CurrentContext))).Response.Status, "Command routed");
    AssertEqual(1, host.FriendCommands, "One valid command");
    foreach (var request in new[] {
        BridgeEnvelope.Request("directMessages.read", "chat-missing", host.Generation, new { schemaVersion = 1 }),
        BridgeEnvelope.Request("directMessages.read", "chat-stale", host.Generation - 1, new { schemaVersion = 1 }, host.CurrentContext),
        BridgeEnvelope.Request("directMessages.read", "chat-other", host.Generation, new { schemaVersion = 1 }, new BridgeAccountContext("test", "scm", "other")) })
        AssertEqual(BridgeResponseStatuses.Error, (await runtime.DispatchAsync(request)).Response.Status, "Chat scope guard");
    AssertEqual(0, host.DirectReads, "Invalid chat context never reaches owner");
    AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(BridgeEnvelope.Request("directMessages.read", "chat-current", host.Generation, new { schemaVersion = 1 }, host.CurrentContext))).Response.Status, "Chat routed");
    AssertEqual(1, host.DirectReads, "One chat read");
    foreach (var request in new[] {
        BridgeEnvelope.Request("directMessages.send", "send-missing", host.Generation, command),
        BridgeEnvelope.Request("directMessages.send", "send-stale", host.Generation - 1, command, host.CurrentContext),
        BridgeEnvelope.Request("directMessages.send", "send-other", host.Generation, command, new BridgeAccountContext("test", "scm", "other")) })
        AssertEqual(BridgeResponseStatuses.Error, (await runtime.DispatchAsync(request)).Response.Status, "Send scope guard");
    AssertEqual(0, host.DirectSends, "Invalid send context never reaches owner");
    var send = new { schemaVersion = 1, targetRef = "00000000000000000000000000000001", clientMessageId = "00000000000000000000000000000002", text = "example" };
    AssertEqual(BridgeResponseStatuses.Ok, (await runtime.DispatchAsync(BridgeEnvelope.Request("directMessages.send", "send-current", host.Generation, send, host.CurrentContext))).Response.Status, "Send routed");
    AssertEqual(1, host.DirectSends, "One valid send");
}

static async Task PartyRoomsBridgeScope()
{
    var host = new LifecycleAccountHost();
    await host.LoginAsync(default);
    using var runtime = new AccountBridgeRuntime(host);
    // 0.7.4 (D371 B): rooms are SCM Core; the Relay room capabilities are no
    // longer advertised. The retired Relay request routes still dispatch to the
    // account owner (test hosts) until 0.8.0 removes them.
    AssertEqual(true, AccountBridgeRuntime.AdvertisedCapabilities.Contains("socialSpaces.core"), "Core spaces advertised");
    AssertEqual(false, AccountBridgeRuntime.AdvertisedCapabilities.Contains("partyRooms.read"), "Relay room read not advertised");
    AssertEqual(false, AccountBridgeRuntime.AdvertisedCapabilities.Contains("partyRooms.commands"), "Relay room commands not advertised");
    AssertEqual(false, AccountBridgeRuntime.AdvertisedCapabilities.Contains("partyRooms.manage"), "Relay room management not advertised");
    var ok = await runtime.DispatchAsync(BridgeEnvelope.Request("partyRooms.getDirectory", "room-read", host.Generation,
        new { schemaVersion = 1 }, host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, ok.Response.Status, "room read routed");
    AssertEqual(0, ok.Response.Payload.GetProperty("rooms").GetArrayLength(), "real empty projection");
    foreach (var request in new[] {
        BridgeEnvelope.Request("partyRooms.getDirectory", "missing-account", host.Generation, new { schemaVersion = 1 }),
        BridgeEnvelope.Request("partyRooms.getDirectory", "stale", host.Generation - 1, new { schemaVersion = 1 }, host.CurrentContext),
        BridgeEnvelope.Request("partyRooms.getDirectory", "other-account", host.Generation, new { schemaVersion = 1 }, new BridgeAccountContext("test", "scm", "other")) })
    {
        var rejected = await runtime.DispatchAsync(request);
        AssertEqual(BridgeResponseStatuses.Error, rejected.Response.Status, "invalid room scope rejected");
    }
    var command = new { schemaVersion = 1, operation = "leave", data = new { roomId = "one" } };
    var executed = await runtime.DispatchAsync(BridgeEnvelope.Request("partyRooms.execute", "room-command", host.Generation, command, host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, executed.Response.Status, "room command routed");
    AssertEqual(1, host.RoomCommands, "one scoped command");
    foreach (var request in new[] {
        BridgeEnvelope.Request("partyRooms.execute", "missing-command-account", host.Generation, command),
        BridgeEnvelope.Request("partyRooms.execute", "stale-command", host.Generation - 1, command, host.CurrentContext),
        BridgeEnvelope.Request("partyRooms.execute", "other-command-account", host.Generation, command, new BridgeAccountContext("test", "scm", "other")) })
    {
        var rejected = await runtime.DispatchAsync(request);
        AssertEqual(BridgeResponseStatuses.Error, rejected.Response.Status, "invalid command scope rejected");
    }
    AssertEqual(1, host.RoomCommands, "invalid scope never reaches room command host");
}

static async Task EmptyVaultProjectsSignedOut()
{
    var directory = CreateIsolatedDataRoot();
    try
    {
        var settings = CreateEnvironmentSettings("development");
        var configuration = await ScmRuntimeConfiguration.ResolveAsync(
            settings,
            directory,
            static (current, _) => Task.FromResult(new ScmRegionRoute(
                current.ApiBaseUri,
                current.ResourceBaseUri,
                "test",
                DateTimeOffset.UtcNow)),
            CancellationToken.None);
        using var account = CreateAccountRuntime(configuration);
        var batch = await account.DispatchAsync(
            BridgeEnvelope.Request(
                "account.getCurrent",
                "account-read",
                0,
                new { schemaVersion = 1 }));
        AssertEqual(BridgeResponseStatuses.Ok, batch.Response.Status, "account response status");
        AssertEqual("signedOut", batch.Response.Payload.GetProperty("state").GetString(), "account state");
        var wire = System.Text.Json.JsonSerializer.Serialize(
            batch.Response,
            BridgeProtocol.JsonOptions);
        AssertEqual(false, wire.Contains("token", StringComparison.OrdinalIgnoreCase), "token excluded");
    }
    finally
    {
        Directory.Delete(directory, recursive: true);
    }
}

static async Task TransientRestoreProjectsRecoverableState()
{
    var settings = CreateEnvironmentSettings("development");
    var options = RelayTestOptions.From(settings);
    var accountKey = $"{options.AuthorityId}:subject-1";
    var vault = new MemoryTokenVault();
    vault.SaveRefreshToken(accountKey, "refresh-offline");
    var handler = new ScriptedHttpMessageHandler(
        _ => throw new HttpRequestException("offline"));
    var (clock, advance) = AccountSessionRestoreTests.ManualClock();
    var oauth = new OAuthPkceClient(
        new ScmHttpClient(handler),
        vault,
        options) { SessionClock = clock, RestoreBackoffRandom = () => 0.5 };
    using var account = new AccountBridgeRuntime(
        new ScmAccountBridgeHost(
            oauth,
            new ScmProfileCacheStore(),
            settings.EnvironmentName,
            () => null));

    var first = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.getCurrent",
            "account-temporarily-unavailable",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Ok, first.Response.Status, "temporary restore response status");
    AssertEqual(
        "credentialTemporarilyUnavailable",
        first.Response.Payload.GetProperty("state").GetString(),
        "temporary restore state");
    AssertEqual<BridgeAccountContext?>(null, first.Response.AccountContext,
        "temporary restore account context");
    AssertEqual("refresh-offline", vault.LoadRefreshToken(accountKey),
        "temporary restore retained credential");

    var requestsAfterFirstAttempt = handler.Requests.Count;
    var second = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.getCurrent",
            "account-temporarily-unavailable-retry",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Ok, second.Response.Status, "retry response status");
    AssertEqual("credentialTemporarilyUnavailable", second.Response.Payload.GetProperty("state").GetString(),
        "immediate retry stays temporarily unavailable");
    // 11-15 backoff: an immediate retry inside the 5-second window sends nothing.
    AssertEqual(requestsAfterFirstAttempt, handler.Requests.Count,
        "immediate retry is held by the backoff window");

    advance(TimeSpan.FromSeconds(6));
    var third = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.getCurrent",
            "account-temporarily-unavailable-after-window",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Ok, third.Response.Status, "post-window retry response status");
    AssertEqual(true, handler.Requests.Count > requestsAfterFirstAttempt,
        "retry after the window performs a fresh restore attempt");
}

static Task UnconfiguredHostUsesProductionDefaults()
{
    var names = new[]
    {
        "STARBRIDGE_ENVIRONMENT",
        "STARBRIDGE_SCM_REGION_DISCOVERY_ENABLED",
        "STARBRIDGE_SCM_REGION_API_URL",
        "STARBRIDGE_SCM_WS_BASE_URL",
        "STARBRIDGE_SCM_WEB_BASE_URL",
        "STARBRIDGE_SCM_API_BASE_URL",
        "STARBRIDGE_SCM_RESOURCE_BASE_URL",
        "STARBRIDGE_RELAY_BASE_URL",
        "STARBRIDGE_SCM_TRUSTED_REGION_HOSTS",
        "STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED"
    };
    var previous = names.ToDictionary(
        name => name,
        Environment.GetEnvironmentVariable,
        StringComparer.Ordinal);
    try
    {
        foreach (var name in names)
        {
            Environment.SetEnvironmentVariable(name, null);
        }

        var settings = ScmEnvironmentSettings.Load();
        AssertEqual("production", settings.EnvironmentName, "default environment");
        AssertEqual(true, settings.AccountAccessEnabled, "production account access");
        AssertEqual(true, settings.RegionDiscoveryEnabled, "region discovery defaults on with domestic fallback");
        AssertEqual("scms.flowcld.com", settings.RegionApiUri?.Host, "region endpoint");
        AssertEqual(1, typeof(ScmEnvironmentSettings).GetProperties().Count(p => p.PropertyType == typeof(Uri) &&
            p.Name.StartsWith("Region", StringComparison.Ordinal)), "single region endpoint");
        AssertEqual("scm.flowcld.com", settings.EffectiveWebSocketBaseUri.Host, "default WS host");
        AssertEqual(false, settings.TrustedRegionHosts.Contains("ws.flowcld.xyz"), "retired WS excluded by default");
        AssertEqual(true, settings.TrustedRegionHosts.Contains("flowcld.xyz"), "domestic root trusted by default");
        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_TRUSTED_REGION_HOSTS", "scm.flowcld.com");
        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_WS_BASE_URL", "https://ws.flowcld.xyz/");
        var normalized = ScmEnvironmentSettings.Load();
        AssertEqual(new Uri("https://flowcld.xyz/"), normalized.WebSocketBaseUri, "normalized environment WS base");
        AssertEqual(true, normalized.TrustedRegionHosts.Contains("flowcld.xyz"), "normalized host trusted");
        AssertEqual(false, normalized.TrustedRegionHosts.Contains("ws.flowcld.xyz"), "retired WS not added");
        CheckScmSockets(RelayTestOptions.From(normalized), "flowcld.xyz");
        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_WS_BASE_URL", null);
        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_TRUSTED_REGION_HOSTS", null);
        AssertEqual("scm.flowcld.com", settings.WebBaseUri.Host, "SCM web endpoint");
        AssertEqual("scm.flowcld.com", settings.ApiBaseUri.Host, "SCM API fallback endpoint");
        AssertEqual("scm.flowcld.com", settings.ResourceBaseUri.Host, "SCM resource fallback endpoint");
        AssertEqual("api.scstarbridge.com", settings.RelayBaseUri.Host, "legacy relay endpoint");
        Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "development");
        var development = ScmEnvironmentSettings.Load();
        AssertEqual(false, development.RegionDiscoveryEnabled, "development discovery remains disabled by default");
        AssertEqual<Uri?>(null, development.RegionApiUri, "development has no default classifier");
        AssertEqual("127.0.0.1", development.EffectiveWebSocketBaseUri.Host, "development WS host");
        AssertEqual(18081, development.EffectiveWebSocketBaseUri.Port, "development WS port");
        AssertEqual("ws", RelayTestOptions.From(development).WebSocketEndpoint.Scheme, "development WS scheme");
    }
    finally
    {
        foreach (var (name, value) in previous)
        {
            Environment.SetEnvironmentVariable(name, value);
        }
    }

    return Task.CompletedTask;
}

static Task ProductionHostRejectsLoopbackRoutes()
{
    var routes = new[] { "STARBRIDGE_RELAY_BASE_URL", "STARBRIDGE_SCM_WEB_BASE_URL",
        "STARBRIDGE_SCM_API_BASE_URL", "STARBRIDGE_SCM_RESOURCE_BASE_URL", "STARBRIDGE_SCM_REGION_API_URL",
        "STARBRIDGE_SCM_WS_BASE_URL" };
    var names = routes.Append("STARBRIDGE_ENVIRONMENT").ToArray();
    var previous = names.ToDictionary(name => name, Environment.GetEnvironmentVariable, StringComparer.Ordinal);
    try
    {
        foreach (var name in routes) Environment.SetEnvironmentVariable(name, null);
        foreach (var route in routes)
        foreach (var address in new[] { "http://127.0.0.1:5058/", "https://localhost/", "http://[::1]/" })
        {
            Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "production");
            Environment.SetEnvironmentVariable(route, address);
            try
            {
                _ = ScmEnvironmentSettings.Load();
                throw new Exception("Production accepted a retained loopback service route.");
            }
            catch (InvalidOperationException error)
            {
                AssertEqual(true, error.Message.Contains("loopback", StringComparison.Ordinal),
                    "production loopback rejection");
            }
            Environment.SetEnvironmentVariable(route, null);
        }

        Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "development");
        Environment.SetEnvironmentVariable("STARBRIDGE_RELAY_BASE_URL", "http://127.0.0.1:5058/");
        AssertEqual("127.0.0.1", ScmEnvironmentSettings.Load().RelayBaseUri.Host,
            "development loopback relay remains available for explicit local tests");
    }
    finally
    {
        foreach (var (name, value) in previous)
        {
            Environment.SetEnvironmentVariable(name, value);
        }
    }

    return Task.CompletedTask;
}

static async Task ProductionAccountAccessCanBeExplicitlyDisabled()
{
    var previousEnvironment = Environment.GetEnvironmentVariable("STARBRIDGE_ENVIRONMENT");
    var previousOptIn = Environment.GetEnvironmentVariable(
        "STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED");
    try
    {
        Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", "production");
        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED", null);
        AssertEqual(true, ScmEnvironmentSettings.Load().AccountAccessEnabled,
            "production access default");

        Environment.SetEnvironmentVariable("STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED", "false");
        AssertEqual(false, ScmEnvironmentSettings.Load().AccountAccessEnabled,
            "production access explicit opt-out");
    }
    finally
    {
        Environment.SetEnvironmentVariable("STARBRIDGE_ENVIRONMENT", previousEnvironment);
        Environment.SetEnvironmentVariable(
            "STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED",
            previousOptIn);
    }

    var routeResolutionCalled = false;
    var lockedSettings = CreateEnvironmentSettings("production") with
    {
        AccountAccessEnabled = false,
        RegionDiscoveryEnabled = true
    };
    var configuration = await ScmRuntimeConfiguration.ResolveAsync(
        lockedSettings,
        Path.GetTempPath(),
        (_, _) =>
        {
            routeResolutionCalled = true;
            throw new InvalidOperationException("Locked production must not resolve a route.");
        },
        CancellationToken.None);
    AssertEqual(false, routeResolutionCalled, "locked production route resolution");
    AssertEqual(false, configuration.AccountAccessEnabled, "locked production configuration");
    AssertEqual("environment-locked", configuration.RouteSource, "locked route source");

    using var account = new AccountBridgeRuntime(
        new EnvironmentLockedAccountBridgeHost("production"));

    var current = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.getCurrent",
            "production-current",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Ok, current.Response.Status, "locked current response status");
    AssertEqual("signedOut", current.Response.Payload.GetProperty("state").GetString(),
        "locked environment projects signed out");

    var login = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.login",
            "production-login",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Error, login.Response.Status, "locked login response status");
    AssertEqual(
        AccountBridgeStableErrors.EnvironmentNotEnabled,
        login.Response.Error?.Code,
        "locked login error code");
}

static async Task ScmRuntimeIsolatesProductionAndDevelopment()
{
    var root = Path.Combine(Path.GetTempPath(), $"starbridge-runtime-config-{Guid.NewGuid():N}");
    var production = await ScmRuntimeConfiguration.ResolveAsync(
        CreateEnvironmentSettings("production"),
        root,
        static (settings, _) => Task.FromResult(new ScmRegionRoute(
            settings.ApiBaseUri,
            settings.ResourceBaseUri,
            "test-production",
            DateTimeOffset.UtcNow)),
        CancellationToken.None);
    var development = await ScmRuntimeConfiguration.ResolveAsync(
        CreateEnvironmentSettings("development"),
        root,
        static (settings, _) => Task.FromResult(new ScmRegionRoute(
            settings.ApiBaseUri,
            settings.ResourceBaseUri,
            "test-development",
            DateTimeOffset.UtcNow)),
        CancellationToken.None);

    AssertEqual("production", production.EnvironmentId, "production environment identity");
    AssertEqual("development", development.EnvironmentId, "development environment identity");
    AssertEqual("scm-production", production.OAuthOptions.AuthorityId, "production authority");
    AssertEqual("scm-development", development.OAuthOptions.AuthorityId, "development authority");
    AssertEqual(false, production.TokenVaultPath.Equals(
        development.TokenVaultPath,
        StringComparison.OrdinalIgnoreCase), "environment token vault isolation");
    AssertEqual("scm-token-vault.json", Path.GetFileName(production.TokenVaultPath),
        "production vault compatibility path");
    AssertEqual("scm-token-vault.development.json", Path.GetFileName(development.TokenVaultPath),
        "IDEA development vault path");
    AssertEqual(false, production.LegacyMigrationCredentialPath.Equals(
        development.LegacyMigrationCredentialPath,
        StringComparison.OrdinalIgnoreCase), "legacy migration credential isolation");
    AssertEqual("legacy-migration-credential.dat", Path.GetFileName(
        production.LegacyMigrationCredentialPath), "production migration credential compatibility path");
    AssertEqual("legacy-migration-credential.development.dat", Path.GetFileName(
        development.LegacyMigrationCredentialPath), "IDEA development migration credential path");

    var productionRoute = AccountRouteIdentity.Create(
        production.EnvironmentId,
        production.OAuthOptions.AuthorityId,
        "shared-subject",
        null);
    var developmentRoute = AccountRouteIdentity.Create(
        development.EnvironmentId,
        development.OAuthOptions.AuthorityId,
        "shared-subject",
        null);
    AssertEqual(false, productionRoute.CacheNamespace.Equals(
        developmentRoute.CacheNamespace,
        StringComparison.Ordinal), "environment cache isolation");
}

static async Task ScmRegionalRoutePreservesStableEnvironment()
{
    var root = Path.Combine(Path.GetTempPath(), $"starbridge-runtime-route-{Guid.NewGuid():N}");
    var settings = CreateEnvironmentSettings("production");
    var regionalApi = new Uri("https://scm.flowcld.com/");
    var configuration = await ScmRuntimeConfiguration.ResolveAsync(
        settings,
        root,
        (_, _) => Task.FromResult(new ScmRegionRoute(
            regionalApi,
            regionalApi,
            "region-api",
            DateTimeOffset.UtcNow,
            new Uri("https://flowcld.xyz/"))),
        CancellationToken.None);

    AssertEqual("production", configuration.EnvironmentId, "stable environment identity");
    AssertEqual("scm-production", configuration.OAuthOptions.AuthorityId, "stable authority identity");
    AssertEqual(regionalApi, configuration.OAuthOptions.ResourceServerBaseUri,
        "resolved resource endpoint");
    AssertEqual("flowcld.xyz", configuration.OAuthOptions.WebSocketEndpoint.Host,
        "headless Host regional WS endpoint");
    AssertEqual("wss", configuration.OAuthOptions.WebSocketEndpoint.Scheme, "headless Host WS scheme");
    AssertEqual("scm.flowcld.com", configuration.OAuthOptions.WebSocketTicketEndpoint.Host,
        "headless Host HTTP ticket endpoint");
    AssertEqual(settings.WebBaseUri, configuration.OAuthOptions.WebBaseUri, "stable web UI endpoint");
    AssertEqual(settings.RelayBaseUri, configuration.LegacyRelayBaseUri, "stable legacy relay endpoint");
    AssertEqual("region-api", configuration.RouteSource, "route source");

    var forced = ScmRegionRouter.ForcedDomestic();
    AssertEqual(new Uri("https://flowcld.xyz/"), forced.WebSocketBaseUri, "forced domestic WS base");
    CheckScmSockets(ScmOAuthOptions.Create(settings, forced), "flowcld.xyz");
    CheckScmSockets(configuration.OAuthOptions, "flowcld.xyz");
    // Public options can also be constructed without going through the route factory.
    var retired = new Uri("https://ws.flowcld.xyz/");
    CheckScmSockets(configuration.OAuthOptions with { WebSocketServerBaseUri = retired }, "flowcld.xyz");
    CheckScmSockets(configuration.OAuthOptions with { WebSocketServerBaseUri = null, ResourceServerBaseUri = retired }, "flowcld.xyz");
}

static void CheckScmSockets(ScmOAuthOptions options, string host)
{
    using var handler = new ScriptedHttpMessageHandler(_ => throw new InvalidOperationException("Unexpected HTTP"));
    var client = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), options);
    AssertEqual($"wss://{host}/infra/ws/starbridge", options.WebSocketEndpoint.AbsoluteUri, "StarBridge socket");
    AssertEqual($"wss://{host}/infra/ws/chat", client.ChatEndpoint.AbsoluteUri, "chat socket");
    AssertEqual($"wss://{host}/infra/ws/realtime", client.HallRealtimeEndpoint.AbsoluteUri, "hall socket");
}

static ScmEnvironmentSettings CreateEnvironmentSettings(string environment) => new(
    environment,
    AccountAccessEnabled: true,
    RegionDiscoveryEnabled: false,
    RegionApiUri: null,
    WebBaseUri: environment == "production"
        ? new Uri("https://scm.flowcld.com/")
        : new Uri("http://127.0.0.1:3000/"),
    ApiBaseUri: environment == "production"
        ? new Uri("https://flowcld.xyz/")
        : new Uri("http://127.0.0.1:18080/"),
    ResourceBaseUri: environment == "production"
        ? new Uri("https://flowcld.xyz/")
        : new Uri("http://127.0.0.1:18081/"),
    RelayBaseUri: environment == "production"
        ? new Uri("https://api.scstarbridge.com/")
        : new Uri("http://127.0.0.1:5058/"),
    TrustedRegionHosts: new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        environment == "production" ? "flowcld.xyz" : "127.0.0.1",
        "scm.flowcld.com"
    },
    RegionRequestTimeout: TimeSpan.FromSeconds(1));

static AccountBridgeRuntime CreateAccountRuntime(ScmRuntimeConfiguration configuration)
{
    var oauth = new OAuthPkceClient(
        new ScmHttpClient(),
        new WindowsTokenVault(configuration.TokenVaultPath),
        configuration.OAuthOptions,
        () => "host-runtime-test-device");
    return new AccountBridgeRuntime(
        new ScmAccountBridgeHost(
            oauth,
            new ScmProfileCacheStore(),
            configuration.EnvironmentId,
            () => null));
}

static async Task GameLogExpectedHandlePreservesCase()
{
    var root = Path.Combine(Path.GetTempPath(), "starbridge-handle-case-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(root);
    try
    {
        var host = new LifecycleAccountHost();
        using var account = new AccountBridgeRuntime(host,
            gameLog: new StarBridge.HostRuntime.Presence.GameLogSettingsStore(root));
        await account.DispatchAsync(BridgeEnvelope.Request("account.login", "case-login", 0,
            new { schemaVersion = 1 }));
        var owner = host.CurrentContext!;
        var response = (await account.DispatchAsync(BridgeEnvelope.Request("gameLog.read", "case-read",
            host.Generation, new { schemaVersion = 1 }, owner))).Response;
        AssertEqual("domino_CN", response.Payload.GetProperty("expectedHandle").GetString(),
            "authoritative Handle display casing");
    }
    finally { Directory.Delete(root, true); }
}

static async Task AccountLifecycleIsEnabled()
{
    AssertEqual(
        true,
        AccountBridgeRuntime.AdvertisedCapabilities.SequenceEqual(
            [
                "overlayScenes.read",
                "overlayScenes.select",
                "overlayScenes.focusCommunity",
                "overlayScenes.focusFleet",
                "overlayScenes.fleet",
                "overlayRoster.read",
                "overlayRoster.update",
                "account.read",
                "account.offlineData.read",
                "imageCache.resources.v1",
                "account.restoreDisplay",
                "gameIdentity.prepareHandleChange",
                "gameIdentity.confirmHandleChange",
                "gameIdentity.cancelHandleChange",
                "account.avatar",
                "account.avatar.read",
                "account.callSign",
                "account.compatibility.read",
                "account.passwordRecovery",
                "account.legacyLogin",
                "account.redeemLegacyEntitlements",
                "account.legacySession",
                "account.compatibility.linkExisting",
                "account.migration",
                "account.lifecycle",
                "account.scmRouteRead",
                "account.scmRouteSave",
                "account.scmRouteRedetect",
                "account.preferences.write",
                "account.profileCache.clear",
                "profile.stagedRead",
                "personalProfile.read",
                "personalProfile.accountFacts.read.v1",
                "personalProfile.visitorAccountFacts.v1",
                "personalProfile.salute",
                "personalProfile.write",
                "personalProfile.presentation.write.v1",
                "officialFleet.read",
                "officialFleet.deferredProfile",
                "officialFleet.ships",
                "officialFleet.social",
                "officialFleet.shipImage",
                "officialFleet.reportShipImage",
                "officialFleet.shipImageReportStatus",
                "officialFleet.hangarSharing",
                "officialFleet.hangarSharingPage",
                "officialFleet.saveHangarSharing",
                "socialSpaces.core",
                "roomLobby.core",
                "friends.read",
                "friends.readDisplay",
                "friends.readPages",
                "friends.commandPages",
                "accountSafety.read",
                "account.supportRead",
                "account.supportClaim",
                "notificationInbox.read",
                "notificationInbox.markRead",
                "organizationActivities.setScope",
                "organizationActivities.read",
                "organizationActivities.createPoll",
                "organizationActivities.submitBallot",
                "organizationActivities.endPoll",
                "organizationActivities.deletePoll",
                "organizationActivities.readReminder",
                "organizationActivities.setReminder",
                "notificationInbox.resolveActivity",
                "communities.readActivityPermissions",
                "communities.saveActivityPermissions",
                "organizationActivities.createEvent",
                "organizationActivities.signupEvent",
                "organizationActivities.updateEvent",
                "organizationActivities.cancelEvent",
                "organizationActivities.deleteEvent",
                "organizationActivities.events",
                "officialFleet.activityPermissions",
                // officialFleet.announcementDays is conditional and exercised by the live hello test.
                "accountSafety.appeal",
                "communities.read",
                "communities.sidebarMuteChanged",
                "communities.commands",
                "communities.create",
                "communities.workspace",
                "communities.memberPersonalProfile",
                "users.interaction",
                "communities.logs",
                "communities.deleteLog",
                "communities.disbandPreview",
                "communities.chat",
                "communities.announcements",
                "communities.ships",
                "communities.hangarSharing",
                "communities.saveHangarSharing",
                "communities.shipImage",
                "communities.reportShipImage",
                "communities.announcementDetail",
                "communities.manageAnnouncements",
                "communities.chatDetail",
                "communities.markChatRead",
                "officialFleet.communication",
                "officialFleet.communication.authorIdentities",
                "officialFleet.communication.previewAuthors",
                "officialFleet.communication.chatAuthorRenewal",
                "officialFleet.readGovernanceContext",
                "officialFleet.governanceCapabilitiesV2",
                "officialFleet.rolePolicyV2",
                "officialFleet.readRankPolicy",
                "officialFleet.writeRankPolicy",
                "officialFleet.updateRolePermissions",
                "officialFleet.readMemberRoles",
                "officialFleet.assignRole",
                "officialFleet.revokeRole",
                "officialFleet.readGovernanceAudit",
                "officialFleet.readGovernanceOutcome",
                "officialFleet.wait",
                "officialFleet.governanceRole",
                "account.refreshRsiData",
                "officialFleet.readRoleTemplates",
                "officialFleet.manageRoleTemplates",
                "officialFleet.readRoleTemplateOutcome",
                "officialFleet.readAnnouncementEditor",
                "officialFleet.manageAnnouncements",
                "officialFleet.readAnnouncementOutcome",
                "officialFleet.rally",
                "officialFleet.rallyStarter",
                "communities.sendChat",
                "communities.chatFeatures",
                "communities.disband",
                "communities.media",
                "communities.memberAvatars",
                "communities.profile",
                "communities.roles",
                "communities.saveRoles",
                "communities.memberRole",
                "communities.saveMemberRole",
                "communities.memberRemoval",
                "communities.removeMember",
                "communities.ownershipTransfer",
                "communities.transferOwnership",
                "communities.ownershipExit",
                "communities.leaveWithSuccessor",
                "communities.invites",
                "communities.sendInvite",
                "communities.admissions",
                "communities.manageAdmissions",
                "friends.commands",
                "directMessages.read",
                "directMessages.core",
                "social.wait",
                "communities.wait",
                "directMessages.send",
                "directMessages.markRead",
                "directMessages.privacyRead",
                "directMessages.privacyWrite",
                "friendRequests.privacyRead",
                "friendRequests.privacyWrite",
                "recentlyPlayed.privacyRead",
                "recentlyPlayed.privacyWrite",
                "hangarReader.preview",
                "hangar.local",
                "hangar.localImages",
                "hangar.localFavorites",
                "hangar.localReconciliation",
                "hangar.localPersonalData",
                "hangar.cloud",
                // Ship specifications and catalog moved to public dispatchers (D537).
                "marketplace.read",
                "marketplace.trade",
                "marketplace.records",
                "marketplace.notices",
                "marketplace.warehouse",
                "marketplace.contracts",
                "marketplace.chat",
                "marketplace.listings",
                "tradeProfile.read",
                "tradeProfile.write",
                "marketplace.preferences",
                "personalProfile.local",
                "privacy.local",
                "eventSharing.settings",
                "friendSharing.settings",
                "privacy.sharingDefaultsNotice",
                "gameIdVisibility.settings",
                "gameIdVisibility.callsign",
                "privacy.publication",
                "privacy.publicationEvents",
                "privacy.communityScopes",
                "privacy.locationConfidence",
                "privacy.communityMemberScopes",
                "presence.visibility",
                "presence.activity",
                "gameplayTime.local",
                "gameplayTime.history",
                "gameplayTime.historyProgress",
                "gameplayTime.reset",
                "missionRecords.read",
                "missionRecords.import",
                "blueprintRecords.read",
                "blueprintRecords.import",
                "localRecords.settings",
                "localRecords.ship.read",
                "localRecords.ship.assign",
                "localRecords.ship.unassign",
                "localRecords.setEnabled",
                "localRecords.noticeShown",
                "localRecords.summary",
                "localRecords.journal.month",
                "localRecords.journal.history",
                "localRecords.import",
                "gameLog.local",
                "achievements.read",
                "achievements.leaderboard.read",
                "achievements.leaderboard.squad.read",
                "achievements.leaderboard.consent.read",
                "achievements.leaderboard.consent.write",
                "scmAchievements.read"
                , "dailySign.read", "dailySign.detail", "dailySign.draw", "dailySign.probabilities"
            ],
            StringComparer.Ordinal),
        "advertised account capabilities");

    var host = new LifecycleAccountHost();
    using var account = new AccountBridgeRuntime(host);
    var login = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.login",
            "account-login",
            0,
            new { schemaVersion = 1 }));
    AssertEqual(BridgeResponseStatuses.Ok, login.Response.Status, "login response status");
    AssertEqual("signedIn", login.Response.Payload.GetProperty("state").GetString(), "login state");
    AssertEqual(1, login.Events.Count, "login invalidation count");
    AssertEqual(1L, login.Events[0].SessionGeneration, "login generation");

    foreach (var inviteName in new[] { "communities.previewInvite", "communities.acceptInvite", "communities.admissions", "communities.manageAdmissions", "communities.roles", "communities.saveRoles", "communities.memberRole", "communities.saveMemberRole", "communities.memberRemoval", "communities.removeMember", "communities.ownershipTransfer", "communities.transferOwnership", "communities.ownershipExit", "communities.leaveWithSuccessor", "communities.logs", "communities.deleteLog", "communities.disbandPreview", "communities.disband", "communities.chat", "communities.chatDetail", "communities.markChatRead", "communities.sendChat" })
    {
        var dispatched = await account.DispatchAsync(BridgeEnvelope.Request(inviteName,
            Guid.NewGuid().ToString("N"), host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
        AssertEqual("communities.unavailable", dispatched.Response.Error?.Code,
            "Enabled invitation request reaches the account contract, not capability-missing: " + inviteName);
    }

    foreach (var announcementName in new[] { "communities.announcements", "communities.announcementDetail", "communities.manageAnnouncements", "communities.ships", "communities.shipImage", "communities.reportShipImage", "communities.hangarSharing", "communities.saveHangarSharing" })
    {
        var result = await account.DispatchAsync(BridgeEnvelope.Request(announcementName, Guid.NewGuid().ToString("N"),
            host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
        AssertEqual("communities.unavailable", result.Response.Error?.Code, "Announcement read reaches account contract: " + announcementName);
    }

    foreach (var retiredName in new[] { "account.createCompatibilityIdentity" })
    {
        var retired = await account.DispatchAsync(BridgeEnvelope.Request(
            retiredName, "retired-compatibility", host.Generation,
            new { schemaVersion = 1 }, host.CurrentContext));
        AssertEqual(BridgeErrorCodes.CapabilityUnavailable, retired.Response.Error?.Code,
            "Retired compatibility must not run: " + retiredName);
    }

    AssertEqual<AccountBridgeLegacyCredential?>(null, host.LastLegacyCredential,
        "Retired operations never forward old credentials");

    var officialFleet = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "officialFleet.getCurrent",
            "official-fleet-current",
            host.Generation,
            new { schemaVersion = 1 },
            host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, officialFleet.Response.Status,
        "official fleet response status");
    AssertEqual("member", officialFleet.Response.Payload.GetProperty("state").GetString(),
        "official fleet membership state");
    var fleet = officialFleet.Response.Payload.GetProperty("fleet");
    AssertEqual("officialFleet:7", fleet.GetProperty("sourceRef").GetString(),
        "official fleet stable source reference");
    AssertEqual("TEST", fleet.GetProperty("sid").GetString(), "official fleet SID");
    AssertEqual(4, fleet.GetProperty("officialRankValue").GetInt32(),
        "official RSI rank value");
    AssertEqual(false, fleet.TryGetProperty("capabilities", out _),
        "raw SCM capabilities stay inside the Host");

    var profileWrite = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "profile.patchPreferences",
            "profile-write",
            host.Generation,
            new
            {
                schemaVersion = 1,
                patch = new { locale = "en-US" }
            },
            host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, profileWrite.Response.Status, "scoped profile write status");
    AssertEqual(1, host.PreferenceWrites, "only the requested scoped action is delegated");

    var logout = await account.DispatchAsync(
        BridgeEnvelope.Request(
            "account.logout",
            "account-logout",
            host.Generation,
            new { schemaVersion = 1 },
            host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, logout.Response.Status, "logout response status");
    AssertEqual("signedOut", logout.Response.Payload.GetProperty("state").GetString(), "logout state");
    AssertEqual(2L, logout.Events[0].SessionGeneration, "logout generation");
}

static async Task AccountPreferenceRuntimeRoute()
{
    var host = new LifecycleAccountHost();
    await host.LoginAsync(CancellationToken.None);
    using var runtime = new AccountBridgeRuntime(host);
    using var dispatcher = new CompositeBridgeDispatcher(
        new HostBridgeDispatcher("preference-route-test"), runtime,
        new HostBridgeDispatcher("unused-local-settings"));
    var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
        "profile.patchPreferences", "preference-route", host.Generation,
        new { schemaVersion = 1, patch = new { locale = "en-US" } },
        host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status,
        "Saving preferences through the product route; error=" + result.Response.Error?.Code);
    AssertEqual(1, host.PreferenceWrites, "Exactly one delegated preference write");
    AssertEqual("en-US", result.Response.Payload.GetProperty("profile").GetProperty("locale").GetString(),
        "Authoritative preference result returns to Flutter");
}

static async Task AccountProfileCacheRuntimeRoute()
{
    var host = new LifecycleAccountHost();
    await host.LoginAsync(CancellationToken.None);
    using var runtime = new AccountBridgeRuntime(host);
    using var dispatcher = new CompositeBridgeDispatcher(
        new HostBridgeDispatcher("cache-route-test"), runtime,
        new HostBridgeDispatcher("unused-local-settings"));
    var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
        "profile.clearLocalCache", "cache-route", host.Generation,
        new { schemaVersion = 1 }, host.CurrentContext));
    AssertEqual(BridgeResponseStatuses.Ok, result.Response.Status,
        "Clearing profile cache through the product route; error=" + result.Response.Error?.Code);
    AssertEqual(1, host.CacheClears, "Exactly one delegated cache clear");
    AssertEqual(true, result.Response.Payload.GetProperty("cleared").GetBoolean(), "Cache result");
    AssertEqual(1L, host.Generation, "Clearing a profile cache does not sign out");
}

static Task OfficialFleetProjectionPreservesAuthority()
{
    var snapshot = new ScmBootstrapSnapshot(
        new ScmBootstrapProfile("subject", "Aster Lin", null, true),
        new ScmBootstrapIdentityLink(false, null),
        [new ScmBootstrapFleet(7, "ASTER", "Aster's Wing", null, true, "Officer", 4, ["raw.manage"])],
        new ScmBootstrapFleet(7, "ASTER", "Aster's Wing", null, true, "Officer", 4, ["raw.manage"]),
        0,
        12,
        new Dictionary<string, long> { ["fleets"] = 11 },
        DateTimeOffset.Parse("2026-09-01T12:00:00Z"),
        ["bootstrap.raw"]);
    var projection = ScmAccountBridgeHost.ProjectOfficialFleet(
        snapshot,
        DateTimeOffset.Parse("2026-09-01T12:01:00Z"));
    AssertEqual("member", projection.State, "official fleet state");
    AssertEqual("officialFleet:7", projection.Fleet?.SourceRef, "official fleet source reference");
    AssertEqual<int?>(null, projection.Fleet?.OfficialRankValue, "raw SCM rank is not an RSI star projection");
    AssertEqual("Officer", projection.Fleet?.OfficialRankName, "official title is preserved");
    AssertEqual(11L, projection.ResourceVersion, "official fleet resource version");

    foreach (var rawRank in new int?[] { null, 0, 1, 4, 5, 6, 99, 127 })
    {
        var rawFleet = snapshot.Fleets[0] with { RankValue = rawRank };
        var current = ScmAccountBridgeHost.ProjectOfficialFleet(
            snapshot with { Fleets = [rawFleet], PrimaryFleet = rawFleet }, DateTimeOffset.UtcNow);
        AssertEqual("member", current.State, "valid raw rank does not erase membership");
        AssertEqual<int?>(null, current.Fleet?.OfficialRankValue, "raw rank is not a star count");
        AssertEqual("Officer", current.Fleet?.OfficialRankName, "rank name remains available");
    }

    var invalid = snapshot with
    {
        Fleets = [new ScmBootstrapFleet(7, "ASTER", "Aster's Wing", null, true, "Owner", 128, [])],
        PrimaryFleet = null
    };
    try
    {
        _ = ScmAccountBridgeHost.ProjectOfficialFleet(invalid, DateTimeOffset.UtcNow);
        throw new InvalidOperationException("Invalid RSI rank was accepted.");
    }
    catch (AccountBridgeHostException exception)
    {
        AssertEqual(
            AccountBridgeStableErrors.OfficialFleetDataInvalid,
            exception.Code,
            "invalid official fleet stable error");
    }

    return Task.CompletedTask;
}

static Task OfficialFleetProjectionRejectsAmbiguousMembership()
{
    var fleet = new ScmBootstrapFleet(7, "ASTER", "Aster's Wing", null, true, "Officer", 4, []);
    var snapshot = new ScmBootstrapSnapshot(
        new ScmBootstrapProfile("subject", "Test viewer", null, true),
        new ScmBootstrapIdentityLink(false, null), [fleet], fleet, 0, 0,
        new Dictionary<string, long> { ["fleets"] = 11 }, DateTimeOffset.UtcNow, []);
    foreach (var invalid in new[]
    {
        snapshot with { Fleets = null!, PrimaryFleet = null },
        snapshot with { Fleets = [null!], PrimaryFleet = null },
        snapshot with { Fleets = [] },
        snapshot with { Fleets = [fleet, fleet with { Id = 8 }] },
        snapshot with { PrimaryFleet = fleet with { Id = 8 } },
        snapshot with { PrimaryFleet = fleet with { RankValue = 5 } },
        snapshot with { PrimaryFleet = fleet with { Sid = "OTHER" } },
        snapshot with { PrimaryFleet = fleet with { Name = "Other fleet" } },
        snapshot with { ResourceVersions = new Dictionary<string, long> { ["fleets"] = -1 } },
        snapshot with { Fleets = [fleet with { LogoUrl = "https://user:password@example.invalid/logo" }], PrimaryFleet = null },
        snapshot with { Fleets = [fleet with { LogoUrl = "http://example.invalid/logo" }], PrimaryFleet = null }
    })
    {
        try
        {
            _ = ScmAccountBridgeHost.ProjectOfficialFleet(invalid, DateTimeOffset.UtcNow);
        }
        catch (AccountBridgeHostException exception)
        {
            AssertEqual(AccountBridgeStableErrors.OfficialFleetDataInvalid, exception.Code,
                "ambiguous official fleet identity must be unavailable");
            continue;
        }
        throw new InvalidOperationException("Ambiguous official fleet identity was accepted.");
    }

    var empty = ScmAccountBridgeHost.ProjectOfficialFleet(
        snapshot with { Fleets = [], PrimaryFleet = null }, DateTimeOffset.UtcNow);
    AssertEqual("notMember", empty.State, "explicit empty membership is known absence");
    var unknownRank = ScmAccountBridgeHost.ProjectOfficialFleet(
        snapshot with { Fleets = [fleet with { RankName = null, RankValue = null }], PrimaryFleet = null },
        DateTimeOffset.UtcNow);
    AssertEqual("member", unknownRank.State, "unknown rank does not erase valid membership");
    AssertEqual<int?>(null, unknownRank.Fleet?.OfficialRankValue, "unknown rank remains unknown");
    return Task.CompletedTask;
}

static async Task ScmBootstrapProjectsOverlayEntitlements()
{
    var now = DateTimeOffset.UtcNow;
    var settings = CreateEnvironmentSettings("development");
    var handler = new ScriptedHttpMessageHandler(
        request => request.RequestUri?.AbsolutePath == "/app-api/starbridge/v1/bootstrap"
            ? JsonResponse(CreateOverlayBootstrapPayload("legacy-42", now))
            : new HttpResponseMessage(HttpStatusCode.NotFound));
    var oauth = new OAuthPkceClient(
        new ScmHttpClient(handler),
        new MemoryTokenVault(),
        RelayTestOptions.From(settings));

    var result = await oauth.LoadBootstrapAsync(
        CreateRelaySession("synthetic-scm-bearer"),
        CancellationToken.None);

    AssertEqual(
        "overlay.skin.night-shadow|overlay.skin.verdict",
        string.Join('|', result.ActiveSession.ActiveOverlayEntitlements),
        "active permanent and temporary appearances");

    var original = LegacyPasswordLoginClient.ParseLegacyEntitlements(System.Text.Json.JsonSerializer.SerializeToElement(new
    {
        accountId = "legacy-42",
        entitlements = new[] { "overlay.skin.night-shadow" },
        temporaryEntitlements = new[] {
            new { entitlement = "overlay.skin.verdict", expiresAt = now.AddHours(1) },
            new { entitlement = "overlay.skin.expired", expiresAt = now.AddMinutes(-1) }
        }
    }), "legacy-42");
    foreach (var instant in new[] { now, now.AddHours(1).AddTicks(-1), now.AddHours(1), now.AddDays(1) })
        AssertEqual(string.Join('|', original.ResolveActive(instant)),
            string.Join('|', result.ActiveSession.OverlayEntitlements!.ResolveActive(instant)),
            "same original grants retain exact expiry through SCM projection");

    // No client-side fallback to a previous login's grants when Java cannot confirm them.
    var withoutGrants = System.Text.Json.Nodes.JsonNode.Parse(System.Text.Json.JsonSerializer.Serialize(CreateOverlayBootstrapPayload("legacy-42", now)))!.AsObject();
    withoutGrants.Remove("overlayEntitlements");
    var missingOAuth = new OAuthPkceClient(new ScmHttpClient(new ScriptedHttpMessageHandler(_ => JsonResponse(withoutGrants))),
        new MemoryTokenVault(), RelayTestOptions.From(settings));
    var missing = await missingOAuth.LoadBootstrapAsync(result.ActiveSession, CancellationToken.None);
    AssertEqual(0, missing.ActiveSession.ActiveOverlayEntitlements.Count, "missing fresh grant projection cannot retain previous authorizations");

    var mismatchHandler = new ScriptedHttpMessageHandler(
        _ => JsonResponse(CreateOverlayBootstrapPayload("different-account", now)));
    var mismatchOAuth = new OAuthPkceClient(
        new ScmHttpClient(mismatchHandler),
        new MemoryTokenVault(),
        RelayTestOptions.From(settings));
    try
    {
        _ = await mismatchOAuth.LoadBootstrapAsync(
            CreateRelaySession("synthetic-scm-bearer"),
            CancellationToken.None);
        throw new InvalidOperationException("Cross-account overlay entitlements were accepted.");
    }
    catch (InvalidOperationException exception)
    {
        AssertEqual(
            true,
            exception.Message.Contains("外观资格", StringComparison.Ordinal),
            "mismatched overlay qualification is rejected explicitly");
    }
}

static object CreateOverlayBootstrapPayload(string entitlementAccountId, DateTimeOffset now) => new
{
    profile = new
    {
        subject = "scm-subject",
        displayName = "Aster Lin",
        gameIdentityVerified = false
    },
    identityLink = new { linked = true, legacyAccountId = "legacy-42" },
    fleets = Array.Empty<object>(),
    primaryFleet = (object?)null,
    unreadNotifications = 0,
    blacklistVersion = 1,
    resourceVersions = new Dictionary<string, long>(),
    serverTime = now,
    capabilities = Array.Empty<string>(),
    overlayEntitlements = new
    {
        status = "ready",
        accountId = entitlementAccountId,
        entitlements = new[] { "overlay.skin.night-shadow" },
        temporaryEntitlements = new[]
        {
            new { entitlement = "overlay.skin.verdict", expiresAt = now.AddHours(1) },
            new { entitlement = "overlay.skin.expired", expiresAt = now.AddMinutes(-1) }
        },
        observedAt = now
    }
};

static async Task LegacyRelayLeaseReadsOwnerProfile()
{
    const string bearer = "synthetic-scm-bearer";
    var profile = CreatePersonalProfileDocument();
    var handler = new ScriptedHttpMessageHandler(
        request => request.RequestUri?.AbsolutePath switch
        {
            "/api/auth/session" => JsonResponse(
                new { accountId = "legacy-account-one" }),
            "/api/profile/me" => JsonResponse(profile),
            _ => new HttpResponseMessage(HttpStatusCode.NotFound)
        });
    using var http = StarBridge.HostRuntime.Support.RelayClientVersion.NewClient(TimeSpan.FromSeconds(8), handler);
    using var relay = new LegacyRelayAccountClient(
        http,
        new Uri("http://127.0.0.1:5058/"));
    var session = CreateRelaySession(bearer);

    var established = await relay.EstablishAsync(
        session,
        "legacy-account-one",
        CancellationToken.None);
    var cachedEstablishment = await relay.EstablishAsync(
        session,
        "legacy-account-one",
        CancellationToken.None);
    var result = await relay.ReadOwnProfileAsync(
        session,
        "legacy-account-one",
        CancellationToken.None);

    AssertEqual(LegacyRelayAccessState.Ready, established, "relay lease state");
    AssertEqual(LegacyRelayAccessState.Ready, cachedEstablishment, "cached relay lease state");
    AssertEqual(LegacyRelayAccessState.Ready, result.State, "personal profile relay state");
    AssertEqual("Aster Lin", result.Profile?.Identity.Callsign, "personal profile callsign");
    AssertEqual(2, handler.Requests.Count, "one probe and one profile request");
    AssertEqual(
        true,
        handler.Requests.All(request => request.Scheme == "Bearer" && request.Parameter == bearer),
        "SCM bearer stays on Host-owned Relay requests");
}

static async Task JavaPersonalProfileReadsWithoutRelay()
{
    const string bearer = "synthetic-scm-bearer";
    var settings = CreateEnvironmentSettings("development");
    var handler = new ScriptedHttpMessageHandler(
        request => request.RequestUri?.AbsolutePath == "/app-api/starbridge/v1/personal-profile"
            ? JsonResponse(CreatePersonalProfileDocument())
            : new HttpResponseMessage(HttpStatusCode.NotFound));
    var oauth = new OAuthPkceClient(
        new ScmHttpClient(handler),
        new MemoryTokenVault(),
        RelayTestOptions.From(settings));

    var result = await oauth.LoadPersonalProfileAsync(
        CreateRelaySession(bearer),
        CancellationToken.None);

    AssertEqual("Aster Lin", result.Profile.Identity.Callsign, "Java personal profile callsign");
    AssertEqual(1, handler.Requests.Count, "one Java personal profile request");
    AssertEqual(
        "/app-api/starbridge/v1/personal-profile",
        handler.Requests.Single().Path,
        "personal profile route excludes legacy Relay");
    AssertEqual("Bearer", handler.Requests.Single().Scheme, "SCM bearer remains Host-owned");
}

static async Task LegacyProfileMigrationWire()
{
    var bodies = new List<string>();
    var settings = CreateEnvironmentSettings("development");
    var handler = new ScriptedHttpMessageHandler(request =>
    {
        bodies.Add(request.Content?.ReadAsStringAsync().GetAwaiter().GetResult() ?? "");
        return JsonResponse(new LegacyProfileMigrationView("completed", CompletedRevision: 1));
    });
    var oauth = new OAuthPkceClient(new ScmHttpClient(handler), new MemoryTokenVault(), RelayTestOptions.From(settings));
    var readSession = CreateRelaySession("synthetic-read-bearer");
    await oauth.ExecuteLegacyProfileMigrationAsync(readSession, "preview", null, false, CancellationToken.None,
        new LegacyProfileCredential("synthetic-old", " synthetic-only "));
    var grant = readSession with { AccessToken = "synthetic-write-grant", Capabilities = ["profile.write"] };
    var result = await oauth.ExecuteLegacyProfileMigrationAsync(grant, "confirm", "synthetic-preview", true, CancellationToken.None);
    AssertEqual("completed", result.View.State, "Migration result");
    AssertEqual("/app-api/starbridge/v1/legacy-profile-migration/preview", handler.Requests[0].Path, "Only Java receives preview");
    AssertEqual("/app-api/starbridge/v1/legacy-profile-migration/selected-confirm", handler.Requests[1].Path, "Only selected Java previews can be confirmed");
    using var previewPayload = System.Text.Json.JsonDocument.Parse(bodies[0]);
    AssertEqual("synthetic-old", previewPayload.RootElement.GetProperty("accountName").GetString(), "Manual old account");
    AssertEqual(" synthetic-only ", previewPayload.RootElement.GetProperty("password").GetString(), "Password preserved exactly");
    AssertEqual(false, bodies[1].Contains("synthetic-only"), "No password in confirmation");
    using var payload = System.Text.Json.JsonDocument.Parse(bodies[1]);
    AssertEqual("synthetic-preview", payload.RootElement.GetProperty("previewId").GetString(), "Preview ticket");
    AssertEqual(true, payload.RootElement.GetProperty("replaceExisting").GetBoolean(), "Explicit conflict decision");
    AssertEqual(false, payload.RootElement.TryGetProperty("legacyAccountId", out _), "No client-selected legacy id");
    AssertEqual(false, payload.RootElement.TryGetProperty("profile", out _), "No caller-supplied import data");
    var restored = await oauth.TryRestoreSessionAsync(CancellationToken.None);
    AssertEqual(readSession.AccessToken, restored?.AccessToken, "The one-time write grant must not replace login");
}

static async Task LegacyProfileMigrationRuntimeRoute()
{
    var host = new LifecycleAccountHost();
    await host.LoginAsync(CancellationToken.None);
    using var runtime = new AccountBridgeRuntime(host);
    var context = host.CurrentContext!;
    var preview = await runtime.DispatchAsync(BridgeEnvelope.Request(
        "personalProfile.migrationPreview", "migration-preview-test", host.Generation,
        new { schemaVersion = 1, accountName = "synthetic-old", password = " synthetic-only " }, context));
    AssertEqual(BridgeResponseStatuses.Ok, preview.Response.Status,
        "Click Verify and preview must reach the account owner; error=" + preview.Response.Error?.Code);
    AssertEqual("previewed", preview.Response.Payload.GetProperty("migration").GetProperty("state").GetString(),
        "Preview result must return through the actual runtime");
    AssertEqual(1, host.MigrationCalls.Count, "Exactly one preview request");
    AssertEqual(" synthetic-only ", host.LastMigrationCredential?.Password, "Password is forwarded unchanged");
    AssertEqual(false, preview.Response.Payload.GetRawText().Contains("synthetic-only"), "No credential in response");

    var status = await runtime.DispatchAsync(BridgeEnvelope.Request(
        "personalProfile.migrationStatus", "migration-status-test", host.Generation,
        new { schemaVersion = 1 }, context));
    AssertEqual(BridgeResponseStatuses.Ok, status.Response.Status, "Status route is enabled");
    var confirm = await runtime.DispatchAsync(BridgeEnvelope.Request(
        "personalProfile.migrationConfirm", "migration-confirm-test", host.Generation,
        new { schemaVersion = 1, previewId = "synthetic-ticket", replaceExisting = true }, context));
    AssertEqual(BridgeResponseStatuses.Ok, confirm.Response.Status, "Explicit confirmation route is enabled");
    AssertEqual(3, host.MigrationCalls.Count, "Preview, status, confirmation reach the owner");
    AssertEqual(1, confirm.Events.Count, "Completed import publishes profile invalidation");

    var stale = await runtime.DispatchAsync(BridgeEnvelope.Request(
        "personalProfile.migrationPreview", "migration-stale-test", host.Generation - 1,
        new { schemaVersion = 1, accountName = "synthetic-old", password = "synthetic-only" }, context));
    AssertEqual(BridgeResponseStatuses.Error, stale.Response.Status, "Stale account is still rejected");
    AssertEqual(3, host.MigrationCalls.Count, "Rejected request never verifies credentials");
}

static async Task JavaPersonalProfileWritesWithRevision()
{
    string? requestBody = null;
    var settings = CreateEnvironmentSettings("development");
    var handler = new ScriptedHttpMessageHandler(request =>
    {
        requestBody = request.Content?.ReadAsStringAsync().GetAwaiter().GetResult();
        return request.RequestUri?.AbsolutePath == "/app-api/starbridge/v1/personal-profile"
            ? JsonResponse(CreatePersonalProfileDocument())
            : new HttpResponseMessage(HttpStatusCode.NotFound);
    });
    var oauth = new OAuthPkceClient(
        new ScmHttpClient(handler),
        new MemoryTokenVault(),
        RelayTestOptions.From(settings));
    var session = CreateRelaySession("synthetic-scm-bearer") with
    {
        Capabilities = ["profile.write"]
    };
    var update = new PersonalProfilePresentationUpdateContract(
        4,
        "friendsOnly",
        "Domino",
        2,
        "stanton-orbit",
        "远征与协作。",
        [new PersonalProfileModuleContract("favorite-ships", 3, true, 0, 0)]);

    var result = await oauth.UpdatePersonalProfileAsync(session, update, CancellationToken.None);

    AssertEqual("Aster Lin", result.Profile.Identity.Callsign, "updated personal profile response");
    AssertEqual(
        "/app-api/starbridge/v1/personal-profile",
        handler.Requests.Single().Path,
        "personal profile write route");
    using var json = System.Text.Json.JsonDocument.Parse(requestBody!);
    AssertEqual(4L, json.RootElement.GetProperty("expectedRevision").GetInt64(),
        "optimistic revision wire value");
    AssertEqual("stanton-orbit", json.RootElement.GetProperty("wallpaperId").GetString(),
        "wallpaper wire value");
}

static async Task LegacyRelayLeaseRejectsAccountMismatch()
{
    var handler = new ScriptedHttpMessageHandler(
        _ => JsonResponse(new { accountId = "different-account" }));
    using var http = StarBridge.HostRuntime.Support.RelayClientVersion.NewClient(TimeSpan.FromSeconds(8), handler);
    using var relay = new LegacyRelayAccountClient(
        http,
        new Uri("http://127.0.0.1:5058/"));
    var session = CreateRelaySession("synthetic-scm-bearer");

    var state = await relay.EstablishAsync(
        session,
        "expected-account",
        CancellationToken.None);
    var profile = await relay.ReadOwnProfileAsync(
        session,
        "expected-account",
        CancellationToken.None);

    AssertEqual(LegacyRelayAccessState.AccountMismatch, state, "mismatch state");
    AssertEqual(LegacyRelayAccessState.NotEstablished, profile.State, "mismatch blocks profile read");
    AssertEqual(1, handler.Requests.Count, "profile endpoint not called after mismatch");
}

static ScmOAuthSession CreateRelaySession(string bearer) => new(
    "scm-development",
    "scm-subject",
    "Aster Lin",
    bearer,
    DateTimeOffset.UtcNow.AddHours(1),
    [],
    CorrelationId: "relay-test-correlation");

static PersonalProfileDocumentContract CreatePersonalProfileDocument() => new(
    PersonalProfileContractPolicy.CurrentSchemaVersion,
    "public-profile-id",
    true,
    4,
    DateTimeOffset.UtcNow,
    new PersonalProfileIdentityContract("Aster Lin", "Aster-Lin"),
    PersonalProfileContentContract.Empty with
    {
        Introduction = "Synthetic profile",
        SkilledRoles = ["驾驶员"]
    },
    null,
    new PersonalProfileHangarContract([]),
    new PersonalProfileGameplayStatisticsContract(3600, 0, 0, DateTimeOffset.UtcNow),
    true);

static HttpResponseMessage JsonResponse<T>(T payload) => new(HttpStatusCode.OK)
{
    Content = JsonContent.Create(payload)
};

static Task HostLayersRemainWpfIndependent()
{
    var root = HostTestSource.Root;
    foreach (var relativeProject in new[]
             {
                 "StarBridge.NativeHost/StarBridge.NativeHost.csproj",
                 "StarBridge.HostRuntime/StarBridge.HostRuntime.csproj"
             })
    {
        var project = File.ReadAllText(Path.Combine(root, relativeProject));
        AssertEqual(false, project.Contains("<UseWPF>", StringComparison.OrdinalIgnoreCase),
            $"{relativeProject} UseWPF");
        // Pure, conditionally-namespaced source catalogs are shared with WPF via
        // Compile/Link. Check actual assembly/project dependencies, not filenames.
        var references = System.Xml.Linq.XDocument.Parse(project).Descendants()
            .Where(element => element.Name.LocalName is "ProjectReference" or "Reference")
            .Select(element => (string?)element.Attribute("Include") ?? "");
        AssertEqual(false, references.Any(reference => reference.Contains("StarBridge.Desktop", StringComparison.OrdinalIgnoreCase)),
            $"{relativeProject} Desktop dependency");
    }

    AssertEqual(false, typeof(AccountBridgeRuntime).Assembly.GetReferencedAssemblies().Any(reference =>
        reference.Name is "StarBridge.Desktop" or "PresentationFramework" or "PresentationCore"),
        "compiled Host has no Desktop or WPF assembly dependency");

    foreach (var relativeDirectory in new[] { "StarBridge.NativeHost", "StarBridge.HostRuntime" })
    {
        foreach (var sourcePath in Directory.EnumerateFiles(
                     Path.Combine(root, relativeDirectory),
                     "*.cs",
                     SearchOption.AllDirectories))
        {
            if (sourcePath.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}", StringComparison.OrdinalIgnoreCase) ||
                sourcePath.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            var source = File.ReadAllText(sourcePath);
            AssertEqual(false, source.Contains("using System.Windows", StringComparison.Ordinal),
                $"{Path.GetRelativePath(root, sourcePath)} WPF namespace");
            AssertEqual(false, source.Contains("namespace StarBridge.Desktop", StringComparison.Ordinal),
                $"{Path.GetRelativePath(root, sourcePath)} Desktop namespace");
        }
    }

    return Task.CompletedTask;
}

static string CreateIsolatedDataRoot()
{
    var directory = Path.Combine(
        Path.GetTempPath(),
        $"starbridge-host-account-{Guid.NewGuid():N}");
    Directory.CreateDirectory(directory);
    HostDataRoot.UsePreparedRoot(directory);
    return directory;
}

static async Task RoundTrip(string pipeName, string correlationId)
{
    var connector = new NamedPipeBridgeConnector(pipeName);
    await using var connection = await connector.ConnectAsync(TimeSpan.FromSeconds(3));
    await connection.SendAsync(HelloRequest(correlationId));
    var response = await ReadNext(connection);
    AssertEqual(correlationId, response.CorrelationId, "correlation");
    AssertEqual(BridgeResponseStatuses.Ok, response.Status, "response status");
}

static BridgeEnvelope HelloRequest(string correlationId) =>
    BridgeEnvelope.Request(
        "host.hello",
        correlationId,
        0,
        new
        {
            protocols = new { minimum = 1, maximum = 1 },
            capabilities = new[] { "account.read" }
        });

static async Task<BridgeEnvelope> ReadNext(IBridgeConnection connection)
{
    await foreach (var envelope in connection.ReadAllAsync())
    {
        return envelope;
    }

    throw new InvalidOperationException("Connection closed before a response arrived.");
}

static void AssertEqual<T>(T expected, T actual, string label)
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
    {
        throw new InvalidOperationException($"{label}: expected {expected}, got {actual}");
    }
}

file sealed class CancellableLoginDispatcher : IBridgeRequestDispatcher
{
    private readonly TaskCompletionSource<bool> _cancelled =
        new(TaskCreationOptions.RunContinuationsAsynchronously);

    internal TaskCompletionSource<bool> LoginStarted { get; } =
        new(TaskCreationOptions.RunContinuationsAsynchronously);

    public event Action<BridgeEnvelope>? EventReady
    {
        add { }
        remove { }
    }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request,
        CancellationToken cancellationToken = default)
    {
        if (request.Name == "account.login")
        {
            LoginStarted.TrySetResult(true);
            await _cancelled.Task.WaitAsync(cancellationToken);
            return new BridgeDispatchBatch(
                BridgeEnvelope.ErrorResponse(
                    request,
                    new BridgeError("account.login_cancelled", "Sign-in was cancelled.")),
                []);
        }

        if (request.Name == "account.cancelLogin")
        {
            _cancelled.TrySetResult(true);
            return new BridgeDispatchBatch(
                BridgeEnvelope.Response(request, new { schemaVersion = 1, cancelled = true }),
                []);
        }

        throw new InvalidOperationException($"Unexpected request {request.Name}.");
    }

    public void Dispose() => _cancelled.TrySetCanceled();
}

file sealed class BlockingRequestDispatcher : IBridgeRequestDispatcher
{
    private readonly int _requiredStarts;
    private readonly TaskCompletionSource<bool> _release =
        new(TaskCreationOptions.RunContinuationsAsynchronously);
    private int _started;

    internal BlockingRequestDispatcher(int requiredStarts)
    {
        _requiredStarts = requiredStarts;
    }

    internal TaskCompletionSource<bool> RequiredRequestsStarted { get; } =
        new(TaskCreationOptions.RunContinuationsAsynchronously);

    public event Action<BridgeEnvelope>? EventReady
    {
        add { }
        remove { }
    }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(
        BridgeEnvelope request,
        CancellationToken cancellationToken = default)
    {
        if (Interlocked.Increment(ref _started) == _requiredStarts)
        {
            RequiredRequestsStarted.TrySetResult(true);
        }

        await _release.Task.WaitAsync(cancellationToken);
        return new BridgeDispatchBatch(
            BridgeEnvelope.Response(request, new { schemaVersion = 1 }),
            []);
    }

    internal void Release() => _release.TrySetResult(true);

    public void Dispose()
    {
        RequiredRequestsStarted.TrySetCanceled();
        _release.TrySetResult(true);
    }
}

file sealed class LifecycleAccountHost : StarBridge.HostRuntime.Account.IAccountBridgeHost
{
    public int FriendsReads { get; private set; }
    public int DirectSends { get; private set; }
    public Task<object> SendDirectMessageAsync(BridgeAccountContext context, System.Text.Json.JsonElement payload, CancellationToken token)
    {
        StarBridge.HostRuntime.Friends.FriendsReader.ParseChatSend(payload); DirectSends++;
        return Task.FromResult<object>(new StarBridge.HostRuntime.Friends.DirectSendView("00000000000000000000000000000001", "rejected", "forbidden"));
    }
    public int DirectReads { get; private set; }
    public Task<object> ReadDirectMessagesAsync(BridgeAccountContext context, System.Text.Json.JsonElement payload, CancellationToken token)
    {
        StarBridge.HostRuntime.Friends.FriendsReader.ParseChatRead(payload); DirectReads++;
        return Task.FromResult<object>(new StarBridge.HostRuntime.Friends.ConversationsView([], 0, DateTimeOffset.UtcNow));
    }
    public int FriendCommands { get; private set; }
    public Task<StarBridge.HostRuntime.Friends.FriendCommandView> ExecuteFriendAsync(
        BridgeAccountContext context, System.Text.Json.JsonElement payload, CancellationToken token)
    {
        StarBridge.HostRuntime.Friends.FriendsReader.ParseCommand(payload);
        FriendCommands++;
        return Task.FromResult(new StarBridge.HostRuntime.Friends.FriendCommandView("rejected", "targetChanged"));
    }
    public Task<StarBridge.HostRuntime.Friends.FriendsView> ReadFriendsAsync(
        BridgeAccountContext context, System.Text.Json.JsonElement payload, CancellationToken token)
    {
        FriendsReads++;
        return Task.FromResult(StarBridge.HostRuntime.Friends.FriendsReader.Parse(FriendsReaderTests.Directory()));
    }
    public int RoomCommands { get; private set; }
    public Task<StarBridge.HostRuntime.PartyRooms.RoomCommandView> ExecutePartyRoomAsync(
        BridgeAccountContext context, System.Text.Json.JsonElement payload, CancellationToken cancellationToken)
    {
        RoomCommands++;
        return Task.FromResult(new StarBridge.HostRuntime.PartyRooms.RoomCommandView("left", null,
            new StarBridge.HostRuntime.PartyRooms.RoomDirectoryView(null, DateTimeOffset.UtcNow, []), null));
    }
    public Task<StarBridge.HostRuntime.PartyRooms.RoomDirectoryView> GetPartyRoomsAsync(
        BridgeAccountContext context, CancellationToken cancellationToken) =>
        Task.FromResult(new StarBridge.HostRuntime.PartyRooms.RoomDirectoryView(null, DateTimeOffset.UtcNow, []));
    private bool _signedIn;
    public int PreferenceWrites { get; private set; }
    public int CacheClears { get; private set; }
    public List<string> MigrationCalls { get; } = [];
    public LegacyProfileCredential? LastMigrationCredential { get; private set; }

    public Task<LegacyProfileMigrationView> MigrateLegacyProfileAsync(
        BridgeAccountContext context, string action, string? previewId, bool replaceExisting,
        CancellationToken cancellationToken, LegacyProfileCredential? credentials = null,
        LegacyProfileImportSelection? selection = null)
    {
        MigrationCalls.Add(action);
        LastMigrationCredential = credentials;
        var summary = new LegacyProfileMigrationSummary("Synthetic captain", "", 0, 0, null);
        return Task.FromResult(action switch
        {
            "preview" => new LegacyProfileMigrationView("previewed", "synthetic-ticket", "Synthetic-Handle",
                ExpiresAt: DateTimeOffset.UtcNow.AddMinutes(15), Source: summary, Target: summary),
            "confirm" => new LegacyProfileMigrationView("completed", CompletedRevision: 1),
            _ => new LegacyProfileMigrationView("credentialRequired")
        });
    }

    public long Generation { get; private set; }

    public BridgeAccountContext? CurrentContext => _signedIn
        ? new BridgeAccountContext("test", "scm", "subject")
        : null;

    public StarBridge.HostRuntime.Hangar.HangarAccountIdentity? HangarIdentity => !_signedIn
        ? null
        : new(CurrentContext!, Generation, new StarBridge.Core.Identity.ScmGameIdentitySnapshot(
            StarBridge.Core.Identity.ScmGameIdentityStatus.Verified, "domino_CN", "domino_cn"));

    public event Action<long>? AccountChanged;

    public StarBridge.HostRuntime.Account.AccountBridgeLegacyCredential? LastLegacyCredential
    {
        get;
        private set;
    }

    public Task<StarBridge.HostRuntime.Account.AccountBridgeSessionProjection> GetCurrentAsync(
        CancellationToken cancellationToken) => Task.FromResult(Project());

    public Task<StarBridge.HostRuntime.Account.AccountBridgeSessionProjection> LoginAsync(
        CancellationToken cancellationToken)
    {
        _signedIn = true;
        PublishChange();
        return Task.FromResult(Project());
    }

    public Task CancelLoginAsync() => Task.CompletedTask;

    public Task LogoutAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
    {
        _signedIn = false;
        PublishChange();
        return Task.CompletedTask;
    }

    public Task<StarBridge.HostRuntime.Account.AccountBridgeProfileProjection> GetProfileAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => throw Unexpected();

    public Task<StarBridge.Core.Profiles.PersonalProfileDocumentContract> GetPersonalProfileAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => throw Unexpected();

    public Task<StarBridge.Core.Profiles.PersonalProfileDocumentContract> UpdatePersonalProfileAsync(
        BridgeAccountContext context,
        StarBridge.Core.Profiles.PersonalProfilePresentationUpdateContract update,
        CancellationToken cancellationToken) => throw Unexpected();

    public Task<StarBridge.HostRuntime.Account.AccountBridgeOfficialFleetProjection> GetOfficialFleetAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => Task.FromResult(
            new StarBridge.HostRuntime.Account.AccountBridgeOfficialFleetProjection(
                "member",
                new StarBridge.HostRuntime.Account.AccountBridgeOfficialFleetSummary(
                    "officialFleet:7",
                    "TEST",
                    "Test Fleet",
                    null,
                    "Officer",
                    4),
                "live",
                11,
                DateTimeOffset.Parse("2026-09-01T12:00:00Z")));

    public Task<StarBridge.HostRuntime.Account.AccountBridgeCompatibilityProjection> GetCompatibilityStateAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => throw Unexpected();

    public Task<StarBridge.HostRuntime.Account.AccountBridgeCompatibilityProjection> LinkLegacyAccountAsync(
        BridgeAccountContext context,
        StarBridge.HostRuntime.Account.AccountBridgeLegacyCredential? credential,
        CancellationToken cancellationToken)
    {
        LastLegacyCredential = credential;
        return Task.FromResult(LinkedCompatibility());
    }

    public Task<StarBridge.HostRuntime.Account.AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => Task.FromResult(LinkedCompatibility());

    public Task<StarBridge.HostRuntime.Account.AccountBridgeProfileProjection> PatchPreferencesAsync(
        BridgeAccountContext context,
        StarBridge.HostRuntime.Account.AccountBridgePreferencePatch patch,
        CancellationToken cancellationToken)
    {
        PreferenceWrites++;
        return Task.FromResult(new AccountBridgeProfileProjection(
            new AccountBridgeProfile("Test User", null, null, patch.Locale.Value, "UTC"),
            "scm", null, ["en-US"], []));
    }

    public Task<bool> ClearProfileCacheAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken)
    {
        CacheClears++;
        return Task.FromResult(true);
    }

    public Task<StarBridge.HostRuntime.Account.AccountBridgeIdentityProjection> GetGameIdentityPolicyAsync(
        BridgeAccountContext context,
        CancellationToken cancellationToken) => throw Unexpected();

    private StarBridge.HostRuntime.Account.AccountBridgeSessionProjection Project() => new(
        _signedIn ? "signedIn" : "signedOut",
        Generation,
        CurrentContext,
        _signedIn ? "Test User" : null,
        null);

    private static StarBridge.HostRuntime.Account.AccountBridgeCompatibilityProjection LinkedCompatibility() =>
        new(
            "linked",
            "notEstablished",
            false,
            false,
            [],
            "host-internal-legacy-id");

    private void PublishChange()
    {
        Generation++;
        AccountChanged?.Invoke(Generation);
    }

    private static InvalidOperationException Unexpected() =>
        new("Profile and identity methods must not be called by this lifecycle test.");
}

file sealed class ScriptedHttpMessageHandler(
    Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
{
    internal List<(string? Scheme, string? Parameter, string? Path)> Requests { get; } = [];

    protected override Task<HttpResponseMessage> SendAsync(
        HttpRequestMessage request,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        Requests.Add((
            request.Headers.Authorization?.Scheme,
            request.Headers.Authorization?.Parameter,
            request.RequestUri?.AbsolutePath));
        return Task.FromResult(respond(request));
    }
}

file sealed class MemoryTokenVault : ITokenVault
{
    private readonly Dictionary<string, string> _tokens = new(StringComparer.Ordinal);
    private string? _activeAccountKey;

    public void SaveRefreshToken(string accountKey, string refreshToken)
    {
        _tokens[accountKey] = refreshToken;
        _activeAccountKey = accountKey;
    }

    public string? LoadRefreshToken(string accountKey) =>
        _tokens.TryGetValue(accountKey, out var refreshToken) ? refreshToken : null;

    public string? LoadActiveAccountKey() => _activeAccountKey;

    public void DeleteRefreshToken(string accountKey)
    {
        _tokens.Remove(accountKey);
        if (string.Equals(_activeAccountKey, accountKey, StringComparison.Ordinal))
        {
            _activeAccountKey = null;
        }
    }
}

file sealed class TestCompatibilityReader : IAccountCompatibilityCoordinator
{
    public Task<AccountBridgeCompatibilityProjection> ReadAsync(
        ScmOAuthSession session,
        CancellationToken cancellationToken) => Task.FromResult(
            new AccountBridgeCompatibilityProjection(
                "unlinked",
                "notApplicable",
                false,
                false,
                ["linkExistingAccount", "createCompatibilityIdentity"],
                null));

    public Task<AccountBridgeCompatibilityProjection> LinkExistingAsync(
        ScmOAuthSession session,
        LegacyIdentityLinkPasswordCredential? credential,
        CancellationToken cancellationToken) => throw new InvalidOperationException(
            "Compatibility mutation is outside this read-only host test.");

    public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(
        ScmOAuthSession session,
        CancellationToken cancellationToken) => throw new InvalidOperationException(
            "Compatibility mutation is outside this read-only host test.");
}
