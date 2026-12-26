using StarBridge.Core.Events;
using StarBridge.Core.Chat;
using StarBridge.Core.Fleets;
using StarBridge.Core.FleetBroadcasts;
using StarBridge.Core.Identity;
using StarBridge.Core.Parsing;
using StarBridge.Core.Presence;
using StarBridge.Core.State;
args = args.Where(a => a is not ("-nodeReuse:false" or "-p:UseSharedCompilation=false" or "--")).ToArray();
if (args.Contains("--activities-only", StringComparer.Ordinal))
{
    if (args is not ["--activities-only"]) throw new ArgumentException("Unexpected argument with --activities-only.");
    StarBridge.Core.Tests.OrganizationActivitiesTests.RunAll();
    Console.WriteLine("SUMMARY Core activities groups: passed=1, failed=0, total=1");
    return;
}
if (args is ["--nightfall-settings-only"]) { StarBridge.Core.Tests.NightfallOptionsTests.Run(); return; }
if (args.Length == 0) StarBridge.Core.Tests.NightfallOptionsTests.Run();
if (args is ["--contract-collaboration-only"]) { StarBridge.Core.Tests.ContractCollaborationTests.Run(); return; }
if (args is ["--cx-polish-ships-only"]) { StarBridge.Core.Tests.PolishShipAliasTests.RunAll(); return; }
if (args is ["--game-markup-only"]) { StarBridge.Core.Tests.ContractLogParserTests.Markup(); return; }
if (args is ["--contract-host-only"]) {
    try { StarBridge.Core.Tests.ContractLogParserTests.RunAll(); }
    catch (Exception e) { Console.WriteLine("FAIL CONTRACT CORE " + e.Message); Environment.ExitCode = 1; }
    return;
}
if (args.Length == 0) StarBridge.Core.Tests.ContractLogParserTests.RunAll();
if (args.Length == 0) StarBridge.Core.Tests.ContractCollaborationTests.Run();
if (args is ["--overlay-fleet-only"])
{
    StarBridge.Core.Tests.OverlayFleetSourceTests.RunAll();
    StarBridge.Core.Tests.OverlayModuleSourcesTests.RunAll();
    StarBridge.Core.Tests.InformationOverlaySourcePolicyTests.RunAll();
    Console.WriteLine("PASS overlay source existing regressions: 2 groups, 0 failed");
    return;
}
if (args is ["--visor-placement-only"]) { StarBridge.Core.Tests.OverlayVisorPlacementTests.RunAll(); StarBridge.Core.Tests.OverlayMemberChangeFloodTests.RunAll(); Console.WriteLine("PASS visor placement and flood control"); return; }
if (args is ["--overlay-layout-geometry-only"]) { StarBridge.Core.Tests.InformationOverlayLayoutGeometryTests.RunAll(); Console.WriteLine("PASS overlay layout geometry"); return; }
if (args.Length == 0 || args is ["--first-death-only"])
{
    StarBridge.Core.Tests.JourneyAchievementPolicyTests.FirstDeath();
    Console.WriteLine("PASS first-death-core");
    if (args.Length != 0) return;
}
if (args is ["--cityhost-only"]) { StarBridge.Core.Tests.JourneyAchievementPolicyTests.RunAll(); return; }
if (args.Length == 0) StarBridge.Core.Tests.JourneyAchievementPolicyTests.RunAll();
if (args is ["--collection-pickup-only"]) { StarBridge.Core.Tests.CollectionPickupTests.Run(); Console.WriteLine("PASS collection pickup (Core): 1 group, 0 failed"); return; }
if (args.Length == 0) StarBridge.Core.Tests.CollectionPickupTests.Run();
if (args is ["--collection-items-only"]) { StarBridge.Core.Tests.CollectionItemTests.Run(); Console.WriteLine("PASS collection items (Core): 1 group, 0 failed"); return; }
if (args.Length == 0) StarBridge.Core.Tests.CollectionItemTests.Run();
if (args is ["--achievement-quality-only"]) { StarBridge.Core.Tests.AchievementQualityPolicyTests.RunAll(); return; }
if (args is ["--scm-achievement-names-only"]) { StarBridge.Core.Tests.ScmAchievementNamesTests.RunAll(); return; }
if (args.Length == 0)
{
    StarBridge.Core.Tests.AchievementQualityPolicyTests.RunAll();
    StarBridge.Core.Tests.ScmAchievementNamesTests.RunAll();
}
if (args is ["--profile-background-reset-only"]) { StarBridge.Core.Tests.ProfileBackgroundResetTests.RunAll(); return; }
if (args.Length == 0) StarBridge.Core.Tests.ProfileBackgroundResetTests.RunAll();
if (args is ["--affiliation-logo-only"]) { StarBridge.Core.Tests.PersonalProfileAffiliationContractTests.RunAll(); return; }
if (args.Length == 0) StarBridge.Core.Tests.PersonalProfileAffiliationContractTests.RunAll();

if (args is ["--organization-only"])
{
    LegacyManageFleetInfoTests.Run();
    StarBridge.Core.Tests.OrganizationAuthorizationTests.RunAll();
    StarBridge.Core.Tests.OrganizationMemberPresenceTests.RunAll();
    StarBridge.Core.Tests.CommunityMemberFieldOverrideTests.RunAll();
    LegacyFleetProfileManagersRetainAnnouncementPermissionOnce();
    Console.WriteLine("PASS Core organization groups and legacy permission compatibility");
    return;
}
if (args is ["--organization-authorization-only"])
{
    LegacyManageFleetInfoTests.Run();
    StarBridge.Core.Tests.OrganizationAuthorizationTests.RunAll();
    LegacyFleetProfileManagersRetainAnnouncementPermissionOnce();
    Console.WriteLine("PASS Existing community announcement permission migration and explicit removal remain unchanged");
    return;
}

if (args.Length == 0) LegacyManageFleetInfoTests.Run();

if (args is ["--ship-image-version-only"]) { StarBridge.Core.Tests.ShipImageVersionTests.RunAll(); return; }

if (args is ["--first-use-identity-line-only"])
{
    StarBridge.Core.Tests.LocalGameIdentityLineTests.RunAll();
    Console.WriteLine("PASS strict first-use identity records preserve canonical format and reject unrelated or damaged evidence");
    return;
}

if (args is ["--overlay-live-preview-policy-only"])
{
    StarBridge.Core.Tests.OverlayLivePreviewRequestPolicyTests.RunAll();
    Console.WriteLine("PASS finite preview requests are accountless without widening neighboring account policy");
    return;
}

if (args is ["--overlay-input-audit-only"])
{
    StarBridge.Core.Tests.OverlayLayoutInputAuditTests.RunAll();
    Console.WriteLine("PASS overlay layout and settings input audit");
    return;
}

if (args is ["--arrival-journey-only"])
{
    StarBridge.Core.Tests.QuantumArrivalJourneyTests.RunAll();
    Console.WriteLine("PASS quantum arrivals cannot reuse consumed or expired targets");
    return;
}

if (args is ["--official-fleet-runtime-scope-only"])
{
    StarBridge.Core.Tests.OfficialFleetRealtimeScopeTests.RunAll();
    return;
}

if (args is ["--location-alias-supplement-only"])
{
    LocationAliasSupplementTests.Run();
    Console.WriteLine("PASS location alias supplement");
    return;
}

var tests = new (string Name, Action Test)[]
{
    ("CONSENT-STATE #26 event basis effective-scope comparison", StarBridge.Core.Tests.SharedEventBasisTests.RunAll),
    ("Location alias supplement validation and catalog guards", LocationAliasSupplementTests.Run),
    ("Activities capability inheritance, explicit ceilings and leader opt-out", StarBridge.Core.Tests.OrganizationActivitiesTests.RunAll),
    ("Community background selection shares banner authority without selecting other fields", CommunityBackgroundPolicyTests.Run),
    ("Community image headers enforce formats, CRC, dimensions and bounded JPEG scanning", CommunityImageHeaderTests.Run),
    ("Organization authorization binds current membership, root proof, delegation and policy mutation provenance", StarBridge.Core.Tests.OrganizationAuthorizationTests.RunAll),
    ("Official runtime scope rejects malformed target, epoch and implicit consent", StarBridge.Core.Tests.OfficialFleetRealtimeScopeTests.RunAll),
    ("Image versions retain exact shared media and crop bytes", StarBridge.Core.Tests.ShipImageVersionTests.RunAll),
    ("Organization private presence is indistinguishable from offline before pagination", StarBridge.Core.Tests.OrganizationMemberPresenceTests.RunAll),
    ("First-use identity records require complete canonical local evidence", StarBridge.Core.Tests.LocalGameIdentityLineTests.RunAll),
    ("Executive hangar matches SCM timing, indicators and finite reminder crossings", StarBridge.Core.Tests.ExecHangarScheduleTests.RunAll),
    ("First entry achievement requires current matching game and server evidence", StarBridge.Core.Tests.FirstEntryAchievementPolicyTests.RunAll),
    ("Hangar achievement five ranks preserve simultaneous peak semantics", StarBridge.Core.Tests.HangarAchievementPolicyTests.RunAll),
    ("Composition viewport carries immutable physical bounds and per-axis DPI", StarBridge.Core.Tests.OverlayCompositionViewportTests.RunAll),
    ("Finite native preview routes never carry renderer account authority", StarBridge.Core.Tests.OverlayLivePreviewRequestPolicyTests.RunAll),
    ("Appearance options preserve bounded private values without changing legacy settings", StarBridge.Core.Tests.OverlayAppearanceOptionsTests.RunAll),
    ("Calm display settings round-trip, start on for new installs and stay off for older files", StarBridge.Core.Tests.OverlayCalmDisplaySettingsTests.RunAll),
    ("Appearance activity keeps history, source epochs and animation refresh distinct", StarBridge.Core.Tests.OverlayAppearanceActivityTests.RunAll),
    ("Realtime activity presence capability is explicit and backward compatible", StarBridge.Core.Tests.RealtimeActivityContractTests.RunAll),
    ("Room removal requires current host and non-self membership", StarBridge.Core.Tests.PartyRoomMemberRemovalTests.RunAll),
    ("Quantum arrivals retain only the current unconsumed target", StarBridge.Core.Tests.QuantumArrivalJourneyTests.RunAll),
    ("Hidden location reasons are bounded and never become place or arrival facts", StarBridge.Core.Tests.SharedLocationVisibilityTests.RunAll),
    ("Room profile preview gates password and admission without widening individual privacy", StarBridge.Core.Tests.PartyRoomProfilePreviewPolicyTests.RunAll),
    ("Migration hangar preview retains duplicates and unknown sources without merging", StarBridge.Core.Tests.HangarMigrationPreviewTests.RunAll),
    ("Friend sharing six fields remain independent and fail closed", StarBridge.Core.Tests.FriendSharingPolicyTests.RunAll),
    ("Event choices remain independent, membership bound and fail closed", StarBridge.Core.Tests.SharedEventPreferencesTests.RunAll),
    ("Community member exceptions override defaults within the organization field ceiling", StarBridge.Core.Tests.CommunityMemberFieldOverrideTests.RunAll),
    ("Information overlay source priority and explicit target isolation", StarBridge.Core.Tests.InformationOverlaySourcePolicyTests.RunAll),
    ("Module overlay sources resolve once with bounded authorized scope and safe migration", StarBridge.Core.Tests.OverlayModuleSourcesTests.RunAll),
    ("Community realtime scopes bind membership and exclude inventory/events", StarBridge.Core.Tests.CommunityRealtimeScopeTests.RunAll),
    ("Community profile explicit edit limits and independent tag quotas", StarBridge.Core.Tests.CommunityProfileEditingRulesTests.RunAll),
    ("Chat attachment malformed JSON fields fail without throwing", StarBridge.Core.Tests.ChatAttachmentPolicyTests.RunAll),
    ("Event stack animates new lower rows, old upper exits and survivor reflow", StarBridge.Core.Tests.OverlayEventStackLayoutTests.RunAll),
    ("Information overlay layout input excludes non-finite numbers and invalid anchors", StarBridge.Core.Tests.OverlayLayoutInputAuditTests.RunAll),
    ("Information overlay layout geometry matches the shared cross-client samples", StarBridge.Core.Tests.InformationOverlayLayoutGeometryTests.RunAll),
    ("Visor appearance reads its slots from old overlay layouts without rewriting them", StarBridge.Core.Tests.OverlayVisorPlacementTests.RunAll),
    ("Visor teammate changes merge per person and collapse when many people change", StarBridge.Core.Tests.OverlayMemberChangeFloodTests.RunAll),
    ("Gameplay history import eligibility preserves migrated and unknown evidence", StarBridge.Core.Tests.GameplayHistoryImportPolicyTests.RunAll),
    ("Ship presentation uses exact catalog names and explicit combat size only", StarBridge.Core.Tests.ShipPresentationCatalogTests.RunAll),
    ("Shared ship catalog facts recover missing fields without replacing known values", StarBridge.Core.Tests.ShipCatalogMetadataTests.RunAll),
    ("Ship names localize only unambiguous catalog matches and preserve model variants", StarBridge.Core.Tests.ShipNameIndexTests.RunAll),
    ("Ship channel names and runtime exits share catalog identity", StarBridge.Core.Tests.ShipNameIndexTests.CatalogIdentityRelease),
    ("All bundled ship names translate and release without variant guessing", StarBridge.Core.Tests.ShipCatalogCoverageTests.RunAll),
    ("SCM profile contracts separate public, private, patch, and offline cache fields", StarBridge.Core.Tests.ScmProfileContractTests.RunAll),
    ("Profile showcase normalization, bounds and legacy compatibility", StarBridge.Core.Tests.PersonalProfileShowcaseTests.RunAll),
    ("Profile hangar contracts distinguish display placeholders without changing legacy inventory", StarBridge.Core.Tests.PersonalProfileHangarContractTests.RunAll),
    ("SCM profile time zones preserve IANA and map safely on Windows", StarBridge.Core.Tests.ProfileTimeZoneContractTests.RunAll),
    ("SCM RSI identity policy fails closed for identity-sensitive writes", StarBridge.Core.Tests.RsiIdentityPolicyTests.RunAll),
    ("Hangar identity matches only an unambiguous verified account Handle", StarBridge.Core.Tests.RsiHangarIdentityPolicyTests.RunAll),
    ("Hangar scans require stable complete pages and preserve every ship occurrence", StarBridge.Core.Tests.HangarScanSessionTests.RunAll),
    ("Hangar automatic navigation only permits unfiltered sequential pages and first-page recheck", StarBridge.Core.Tests.RsiHangarNavigationPolicyTests.RunAll),
    ("Weak old ship signal does not replace a newer ship channel join", WeakOldShipSignalDoesNotReplaceNewerShipChannelJoin),
    ("Stale exit for previous ship does not clear current ship", StaleExitForPreviousShipDoesNotClearCurrentShip),
    ("Exit for current ship clears current ship", ExitForCurrentShipClearsCurrentShip),
    ("Exit for current ship survives the following online presentation refresh", ExitForCurrentShipSurvivesFollowingOnlineRefresh),
    ("Confirmed immediate-exit vehicles clear ship on control release", ConfirmedImmediateExitVehiclesClearShip),
    ("F8 runtime aliases clear ship on control release", F8RuntimeAliasesClearShipOnControlRelease),
    ("Unconfirmed vehicles keep ship on control release", UnconfirmedVehiclesKeepShipOnControlRelease),
    ("Medical response notification parses player downed", MedicalResponseNotificationParsesPlayerDowned),
    ("Incapacitated evidence stays internal until death is confirmed", IncapacitatedEvidenceStaysInternalUntilDeathIsConfirmed),
    ("Safe-zone and incapacitated notices emit one downed event", DuplicateDownedNotificationsEmitOnce),
    ("Downed slice does not emit death or respawn", DownedSliceDoesNotEmitDeathOrRespawn),
    ("RemoveIgnore confirms immediate death", RemoveIgnoreConfirmsImmediateDeath),
    ("Actor state dead line confirms local death", LocalActorStateDeadEmitsPlayerDied),
    ("Actor state dead line for another player is ignored", RemoteActorStateDeadDoesNotReportLocalDeath),
    ("Actor state dead plus corpse sequence emits one death", ActorStateDeadThenCorpseSequenceEmitsOneDeath),
    ("Actor state dead then rebind and spawn emits respawn", ActorStateDeadThenRebindEmitsRespawn),
    ("Corpse sequence death followed by an actor state dead line stays one death", CorpseSequenceThenActorStateDeadEmitsOneDeath),
    ("Local inventory termination confirms death before entity unbind", InventoryTerminationConfirmsDeathBeforeUnbind),
    ("Natural downed notification removal waits for entity unbind", DownedNotificationRemovalWaitsForEntityUnbind),
    ("Remote player corpse evidence does not report the local player dead", RemotePlayerCorpseEvidenceDoesNotReportLocalDeath),
    ("Non-safe-zone corpse sequence parses death and respawn", NonSafeZoneCorpseSequenceParsesDeathAndRespawn),
    ("Second non-safe-zone corpse sequence parses death and respawn", SecondNonSafeZoneCorpseSequenceParsesDeathAndRespawn),
    ("Recovered hand activity parses player revived", RecoveredHandActivityParsesPlayerRevived),
    ("Unbind without downed context does not parse death", UnbindWithoutDownedContextDoesNotParseDeath),
    ("Respawn sequence parses only after rebind and medical bed", RespawnSequenceParsesOnlyAfterRebindAndMedicalBed),
    ("Respawn completes on client spawn without medical bed notice", RespawnCompletesOnClientSpawnWithoutMedicalBedNotice),
    ("Client spawn alone does not parse respawn", ClientSpawnAloneDoesNotParseRespawn),
    ("Medical bed alone does not parse respawn", MedicalBedAloneDoesNotParseRespawn),
    ("Two sample death cycles parse two deaths and two respawns", TwoSampleDeathCyclesParseTwoDeathsAndTwoRespawns),
    ("Presence becomes away after fifteen inactive minutes", PresenceBecomesAwayAfterFifteenInactiveMinutes),
    ("Running game overrides inactive app presence", RunningGameOverridesInactiveAppPresence),
    ("Presence wire values normalize old and new clients", PresenceWireValuesNormalizeOldAndNewClients),
    ("Invisible presence receives but never publishes realtime state", InvisiblePresenceReceivesWithoutPublishing),
    ("In-game presence publishes game state", InGamePresencePublishesGameState),
    ("Offline presence disables realtime state in both directions", OfflinePresenceDisablesRealtimeState),
    ("Missing visibility scope preserves the fleet default", MissingVisibilityScopePreservesFleetDefault),
    ("Known visibility scopes preserve their policies", KnownVisibilityScopesPreserveTheirPolicies),
    ("Unknown visibility scopes fail closed", UnknownVisibilityScopesFailClosed),
    ("Legacy shared-state payload keeps fleet access and closes the room axis", LegacySharedStatePayloadKeepsFleetAndClosesRoomAxis),
    ("Room visibility recognizes only the room-member scope", RoomVisibilityRecognizesOnlyRoomMemberScope),
    ("Fleet and room grants combine per shared-state field", FleetAndRoomGrantsCombinePerSharedStateField),
    ("Retired private visibility groups never authorize fields", PrivateVisibilityGroupsRequireCurrentAxisRelationship),
    ("Retired group migration preserves only independent administrator grants", LegacySpecifiedMembersMigrateToEquivalentAudienceSources),
    ("Audience summaries project the real policy without mixing event delivery into visible state", AudienceSummariesProjectTheRealPolicy),
    ("Game ID visibility is configurable only when a distinct callsign can replace it", GameIdVisibilityRequiresADistinctCallsign),
    ("Accepted friends receive online presence but not fleet or room state", AcceptedFriendsReceivePresenceOnly),
    ("Self and friend shared-state behavior stays compatible", SelfAndFriendSharedStateBehaviorStaysCompatible),
    ("Shared-state field catalog stays closed", SharedStateFieldCatalogStaysClosed),
    ("Specified member visibility is normalized as a publisher-owned closed list", SpecifiedMemberVisibilityIsPublisherOwnedClosedList),
    ("Unconfirmed game identity requires binding", UnconfirmedGameIdentityRequiresBinding),
    ("Confirmed matching game identity allows synchronization", ConfirmedMatchingGameIdentityAllowsSynchronization),
    ("Confirmed mismatched game identity blocks synchronization", ConfirmedMismatchedGameIdentityBlocksSynchronization),
    ("Quantum arrival retains recovered target without replacing confirmed location", QuantumArrivalUsesRecoveredNavigationTarget),
    ("Quantum context follows local player identity change", QuantumContextFollowsLocalPlayerIdentityChange),
    ("Star map cancellation forgets the selected destination", () => ReplayStoppedRoute("<CMapDisplayStarMap::CancelQuantumRoute> Test cancellation of the quantum route")),
    ("Quantum abort forgets only the affected vehicle destination", ReplayAbortedRoutes),
    ("Quantum arrival parser retains ship identity", QuantumArrivalParserRetainsShipIdentity),
    ("Quantum arrival and confirmed location preserve current ship", QuantumArrivalAndConfirmedLocationPreserveCurrentShip),
    ("Location inventory preserves hub details and respects field boundaries", LocationInventoryHubDetails),
    ("Location inventory outside quantum arrival keeps current ship", LocationInventoryOutsideQuantumArrivalKeepsCurrentShip),
    ("Location inventory 89 s after quantum arrival keeps current ship", LocationInventoryLongAfterQuantumArrivalKeepsCurrentShip),
    ("Leaving the ship channel after a location confirmation clears the ship", ShipChannelLeftClearsShipAfterLocationConfirmation),
    ("Leaving a multi-seat control seat keeps the ship while the channel is open", MultiSeatControlReleaseKeepsShip),
    ("Navigation target never establishes current location", NavigationTargetNeverEstablishesCurrentLocation),
    ("Recent confirmed region wins over quantum arrival", RecentConfirmedRegionWinsOverQuantumArrival),
    ("Recent journey origin yields to beacon arrival", RecentJourneyOriginYieldsToBeaconArrival),
    ("Post-target region confirmation wins over beacon arrival", PostTargetRegionConfirmationWinsOverBeaconArrival),
    ("Old confirmed region remains while quantum arrival awaits confirmation", OldConfirmedRegionYieldsToQuantumArrival),
    ("Location silence keeps the last confirmed location as stale", LocationSilenceKeepsConfirmedLocationStale),
    ("Offline session boundary clears active location state", OfflineSessionBoundaryClearsActiveLocationState),
    ("Chat history pager loads newest then older pages without overlap", ChatHistoryPagerLoadsNewestThenOlderPages),
    ("Chat history pager separates live messages from older history", ChatHistoryPagerSeparatesLiveMessagesFromOlderHistory),
    ("Legacy fleet profile managers retain announcement permission once", LegacyFleetProfileManagersRetainAnnouncementPermissionOnce),
    ("Fleet broadcast policy normalizes sender appearance and content", FleetBroadcastPolicyNormalizesSenderInput),
    ("Fleet invitation policies default to every member and respect restrictions", FleetInvitationPoliciesRespectRestrictions)
};

var failures = new List<string>();
foreach (var (name, test) in tests)
{
    try
    {
        test();
        Console.WriteLine($"PASS {name}");
    }
    catch (Exception ex)
    {
        failures.Add($"{name}: {ex.Message}");
        Console.WriteLine($"FAIL {name}: {ex.Message}");
    }
}

Console.WriteLine($"SUMMARY Core groups: passed={tests.Length - failures.Count}, failed={failures.Count}, total={tests.Length}");
if (failures.Count > 0)
{
    Console.WriteLine();
    Console.WriteLine("Failures:");
    foreach (var failure in failures)
    {
        Console.WriteLine(failure);
    }

    Environment.Exit(1);
}

static void LegacyFleetProfileManagersRetainAnnouncementPermissionOnce()
{
    var legacy = new[] { FleetPermissionPolicy.EditFleetProfile, "members.invite" };
    AssertEqual(
        false,
        FleetPermissionPolicy.UsesAnnouncementPermissionSchema([legacy]),
        "legacy role has no announcement schema marker");

    var migrated = FleetPermissionPolicy.NormalizeRolePermissions(legacy, migrateLegacyProfileManagers: true);
    AssertEqual(true, migrated.Contains(FleetPermissionPolicy.ManageAnnouncements), "legacy manager keeps announcement access");
    AssertEqual(true, migrated.Contains(FleetPermissionPolicy.AnnouncementPermissionSchemaMarker), "migration is marked");
    AssertEqual(false, migrated.Contains(FleetPermissionPolicy.RetiredInviteMembers), "retired invite permission is removed");

    var explicitlyRemoved = FleetPermissionPolicy.NormalizeRolePermissions(
        migrated.Where(id => !id.Equals(FleetPermissionPolicy.ManageAnnouncements, StringComparison.OrdinalIgnoreCase)),
        migrateLegacyProfileManagers: false);
    AssertEqual(false, explicitlyRemoved.Contains(FleetPermissionPolicy.ManageAnnouncements), "explicit removal remains removed");
    AssertEqual(
        true,
        FleetPermissionPolicy.UsesAnnouncementPermissionSchema([explicitlyRemoved]),
        "explicit removal is not mistaken for legacy data");
}

static void FleetInvitationPoliciesRespectRestrictions()
{
    AssertEqual(FleetInvitationAccessPolicy.AllMembers, FleetInvitationAccessPolicy.Normalize(null), "missing policy defaults to every member");
    AssertEqual(true, FleetInvitationAccessPolicy.Allows(null, true, false, false), "ordinary member may invite by default");
    AssertEqual(false, FleetInvitationAccessPolicy.Allows(null, false, false, false), "non-member may not invite");
    AssertEqual(false, FleetInvitationAccessPolicy.Allows(FleetInvitationAccessPolicy.Management, true, false, false), "ordinary member is blocked by management policy");
    AssertEqual(true, FleetInvitationAccessPolicy.Allows(FleetInvitationAccessPolicy.Management, true, false, true), "manager passes management policy");
    AssertEqual(false, FleetInvitationAccessPolicy.Allows(FleetInvitationAccessPolicy.Commander, true, false, true), "manager does not pass commander policy");
    AssertEqual(true, FleetInvitationAccessPolicy.Allows(FleetInvitationAccessPolicy.Commander, true, true, false), "commander passes commander policy");
}

static void FleetBroadcastPolicyNormalizesSenderInput()
{
    var message = FleetBroadcastPolicy.NormalizeMessage("  全员立即集合  ");
    AssertEqual("全员立即集合", message.Message, "message trimmed");
    AssertEqual<string?>(null, message.Error, "valid message accepted");

    var appearance = FleetBroadcastPolicy.NormalizeAppearance(new FleetBroadcastAppearanceContract(
        "not-a-color",
        "#11223344",
        "#ABCDEF",
        99,
        9,
        0.1));
    AssertEqual(FleetBroadcastPolicy.DefaultAppearance.AccentColor, appearance.AccentColor, "invalid accent falls back");
    AssertEqual("#11223344", appearance.BackgroundColor, "valid ARGB color retained");
    AssertEqual(20d, appearance.DurationSeconds, "duration clamped");
    AssertEqual(3, appearance.RepeatCount, "repeat clamped");
    AssertEqual(0.9d, appearance.FontScale, "font scale clamped");
}

static void QuantumArrivalUsesRecoveredNavigationTarget()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-07-19T04:46:19Z");

    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: time,
        NavigationTarget: "rs_ext_pyro-nyx_jp",
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));

    var player = SinglePlayer(state);
    AssertEqual("Unknown", player.Location, "arrival target is not promoted to current location");
    AssertEqual("None", player.LocationConfidence, "arrival without confirmation has no location confidence");
    AssertEqual(true, player.ArrivalPendingConfirmation, "arrival waits for location confirmation");
    AssertEqual("rs_ext_pyro-nyx_jp", player.ArrivalTargetCode, "recovered arrival target is retained separately");
}

static void ReplayAbortedRoutes()
{
    const string fields = " - HasAuthority: 0 Drive: 771 Vehicle: ";
    const string toggle = "<QT Abort Reason Engage Toggle> [QT][CL] Test toggle during QT. State: Test_In_Flight";
    ReplayStoppedRoute(toggle + fields + "20202", preserve: true);
    ReplayStoppedRoute(toggle + fields + "10101");
    ReplayStoppedRoute("<QT Abort Reason Prep Failed> [QT][CL] Test failure. State: Preparing" + fields + "10101");
    ReplayStoppedRoute("<QT Replica Abort In Flight> [QT][CL] From state: Test_In_Flight LastExitReason: Test abort reason ArrivalFailureFlags: 0 SpoolStatus: Test QTStarted: 1 ElapsedSeconds: 1.0 TotalSeconds: 5.0 Powered: 1 NavTargetValid: 1" + fields + "10101");
    ReplayStoppedRoute("<QT Abort Retry Sent> [QT][CL] Test abort retry. State: Abort AbortRequested: 1" + fields + "10101");
}

static void ReplayStoppedRoute(string stop, bool preserve = false)
{
    var parser = new RegexLogEventParser();
    var context = new QuantumTravelContextTracker();
    var fleet = new FleetState();
    FleetEvent? Replay(int second, string body)
    {
        var parsed = parser.TryParse($"<2026-01-01T00:00:{second:00}.000Z> [Notice] {body}");
        if (parsed is null) return null;
        var resolved = context.Resolve(parsed);
        fleet.Apply(resolved);
        return resolved;
    }

    const string ship = "[ItemNavigation][CL][1] | NOT AUTH | TEST_Voyager_10101[10101]|CSCItemNavigation::";
    Replay(0, "<Calculate Route> " + ship + "CalculateRoute|Successfully calculated route to TestPoint");
    var player = SinglePlayer(fleet);
    AssertEqual("TestPoint", player.NavigationTarget, "route established");
    Replay(1, stop + " [Test][QuantumTravel]");
    AssertEqual(preserve ? "TestPoint" : "None", player.NavigationTarget, stop);
    AssertEqual(preserve, player.NavigationTargetSelectedAt.HasValue, "selection timestamp");
    var arrived = Replay(2, "<Quantum Drive Arrived - Arrived at Final Destination> " + ship + "OnQuantumDriveArrived|Test arrival");
    AssertEqual(FleetEventType.PlayerLocationChanged, arrived?.Type, "arrival parsed");
    AssertEqual<string?>(preserve ? "TestPoint" : null, arrived?.NavigationTarget, "context recovery");
    AssertEqual<string?>(preserve ? "TestPoint" : null, player.ArrivalTargetCode, "fleet fallback");
}

static void QuantumContextFollowsLocalPlayerIdentityChange()
{
    var tracker = new QuantumTravelContextTracker();
    var selectedAt = DateTimeOffset.Parse("2026-07-19T04:42:12Z");
    tracker.Resolve(new FleetEvent(
        FleetEventType.PlayerNavigationTargetChanged,
        "LocalPlayer",
        Ship: "AEGS_Idris_P",
        Timestamp: selectedAt,
        ShipInstanceId: "723200934234",
        NavigationTarget: "rs_ext_pyro-nyx_jp"));

    var arrival = tracker.Resolve(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "pilot_alpha",
        Ship: "AEGS_Idris_P",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: selectedAt.AddMinutes(4),
        ShipInstanceId: "723200934234"));
    AssertEqual("rs_ext_pyro-nyx_jp", arrival.NavigationTarget, "recovered target across player alias");

    var duplicateArrival = tracker.Resolve(arrival with { NavigationTarget = null, Timestamp = selectedAt.AddMinutes(5) });
    AssertEqual<string?>(null, duplicateArrival.NavigationTarget, "arrival consumes the active target");
}

static void QuantumArrivalParserRetainsShipIdentity()
{
    var parser = new RegexLogEventParser();
    var parsed = parser.TryParse("<2026-07-19T04:46:19.586Z> [Notice] <Quantum Drive Arrived - Arrived at Final Destination> [ItemNavigation][CL][6472] | NOT AUTH | AEGS_Idris_P_723200934234[723200934234]|CSCItemNavigation::OnQuantumDriveArrived|Quantum Drive has arrived at final destination [Team_CGP4][QuantumTravel]");

    AssertEqual(FleetEventType.PlayerLocationChanged, parsed?.Type, "arrival event type");
    AssertEqual("AEGS_Idris_P", parsed?.Ship, "arrival ship");
    AssertEqual("723200934234", parsed?.ShipInstanceId, "arrival ship instance");

    var legacyShape = parser.TryParse("<2026-07-19T04:46:19.586Z> <Quantum Drive Arrived - Arrived at Final Destination> CSCItemNavigation::OnQuantumDriveArrived");
    AssertEqual(FleetEventType.PlayerLocationChanged, legacyShape?.Type, "arrival fallback event type");
}

static void QuantumArrivalAndConfirmedLocationPreserveCurrentShip()
{
    var parser = NewParserWithLocalPlayer();
    var state = new FleetState();
    var enteredAt = DateTimeOffset.Parse("2026-07-24T00:40:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerEnteredShip,
        "pilot_alpha",
        Ship: "ANVL_Arrow",
        Timestamp: enteredAt));

    var quantumArrivalEvent = parser.TryParse(
        "<2026-07-24T00:40:05.000Z> [Notice] <Quantum Drive Arrived - Arrived at Final Destination> [ItemNavigation][CL][6472] | NOT AUTH | ANVL_Arrow_723200934234[723200934234]|CSCItemNavigation::OnQuantumDriveArrived|Quantum Drive has arrived at final destination [Team_CGP4][QuantumTravel]");
    if (quantumArrivalEvent is null)
    {
        throw new InvalidOperationException("Quantum arrival event was not parsed.");
    }

    AssertEqual("LocalPlayer", quantumArrivalEvent.Player, "quantum arrival uses the local-player alias");
    state.Apply(quantumArrivalEvent with { Player = "pilot_alpha" });
    AssertEqual("ANVL_Arrow", SinglePlayer(state).Ship, "current ship survives quantum arrival");

    var locationEvent = parser.TryParse(
        "<2026-07-24T00:40:06.000Z> [Notice] <RequestLocationInventory> Player[pilot_alpha] requested inventory for Location[Stanton4_NewBabbage]");
    if (locationEvent is null)
    {
        throw new InvalidOperationException("Confirmed location event was not parsed.");
    }

    state.Apply(locationEvent);

    var player = SinglePlayer(state);
    AssertEqual("Stanton4_NewBabbage", player.Location, "confirmed location");
    AssertEqual("Stanton4_NewBabbage", player.ConfirmedLocationCode, "explicit confirmed location code");
    AssertEqual(false, player.ArrivalPendingConfirmation, "confirmed location completes pending arrival");
    AssertEqual("ANVL_Arrow", player.Ship, "current ship survives location arrival");
    AssertEqual("High", player.ShipConfidence, "ship confidence survives location arrival");
}

static void LocationInventoryHubDetails()
{
    var parser = new RegexLogEventParser();
    const string prefix = "<2000-01-01T00:00:00.000Z> [Notice] <RequestLocationInventory> Player[TestPilot] requested inventory for Location[";
    const string hub = "location_ht_a_extraction_xl_000_hub_core (Test Hub ABC-000)";
    const string tags = " [Team_CoreGameplayFeatures][Inventory]";
    foreach (var malformed in new[] { hub, hub + tags, "]", "   ]" })
        if (parser.TryParse(prefix + malformed) is not null)
            throw new InvalidOperationException("Malformed inventory location was accepted.");

    var parsed = parser.TryParse(prefix + hub + "]" + tags)
        ?? throw new InvalidOperationException("Hub inventory location was not parsed.");
    AssertEqual(FleetEventType.PlayerLocationChanged, parsed.Type, "hub event");
    AssertEqual("TestPilot", parsed.Player, "hub player");
    AssertEqual(hub, parsed.Location, "hub without trailing tags");
    AssertEqual(95, parsed.LocationEvidenceScore, "hub evidence score");
    AssertEqual("Location inventory context", parsed.LocationEvidence, "hub evidence");
}

static void LocationInventoryOutsideQuantumArrivalKeepsCurrentShip()
{
    var parser = new RegexLogEventParser();
    var state = new FleetState();
    var enteredAt = DateTimeOffset.Parse("2026-07-24T00:50:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerEnteredShip,
        "Pilot",
        Ship: "ANVL_Arrow",
        Timestamp: enteredAt));

    var locationEvent = parser.TryParse(
        "<2026-07-24T00:55:00.000Z> [Notice] <RequestLocationInventory> Player[Pilot] requested inventory for Location[Stanton4_NewBabbage]");
    if (locationEvent is null)
    {
        throw new InvalidOperationException("Location inventory event was not parsed.");
    }

    state.Apply(locationEvent);

    var player = SinglePlayer(state);
    AssertEqual("Stanton4_NewBabbage", player.Location, "location inventory updates location");
    // User 11-27: a confirmed location is not evidence of leaving the ship.
    AssertEqual("ANVL_Arrow", player.Ship, "location inventory keeps current ship");
}

static void LocationInventoryLongAfterQuantumArrivalKeepsCurrentShip()
{
    var state = new FleetState();
    var enteredAt = DateTimeOffset.Parse("2026-07-24T01:00:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerEnteredShip,
        "Pilot",
        Ship: "ANVL_Arrow",
        Timestamp: enteredAt));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: enteredAt.AddSeconds(5),
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        // The 11-27 report: arrival 02:50:13, the station's inventory request on
        // landing 89 s later, the pilot still seated until 02:52:39.
        Timestamp: enteredAt.AddSeconds(5 + 89),
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));

    var player = SinglePlayer(state);
    AssertEqual("ANVL_Arrow", player.Ship, "location inventory 89 s after arrival keeps the ship");
    AssertEqual("Stanton4_NewBabbage", player.Location, "later location inventory still updates location");
}

static void ShipChannelLeftClearsShipAfterLocationConfirmation()
{
    var state = new FleetState();
    var at = DateTimeOffset.Parse("2026-07-24T02:00:00Z");
    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: at));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        Timestamp: at.AddSeconds(30),
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    AssertEqual("ANVL_Arrow", SinglePlayer(state).Ship, "confirmation alone keeps the ship");
    state.Apply(new FleetEvent(FleetEventType.PlayerExitedShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: at.AddSeconds(60)));
    AssertEqual("Unknown", SinglePlayer(state).Ship, "leaving the ship channel clears the ship");
}

static void MultiSeatControlReleaseKeepsShip()
{
    var state = new FleetState();
    var at = DateTimeOffset.Parse("2026-07-24T03:00:00Z");
    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "RSI_Perseus", Timestamp: at));
    state.Apply(new FleetEvent(FleetEventType.PlayerControllingShip, "Pilot", Ship: "RSI_Perseus", ShipInstanceId: "950291584216", Timestamp: at.AddSeconds(5)));
    state.Apply(new FleetEvent(FleetEventType.PlayerStoppedDrivingShip, "Pilot", Ship: "RSI_Perseus", ShipInstanceId: "950291584216", Timestamp: at.AddSeconds(60)));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        Timestamp: at.AddSeconds(70),
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    AssertEqual("RSI_Perseus", SinglePlayer(state).Ship, "walking in a multi-seat ship with the channel open keeps it");
}

static void NavigationTargetNeverEstablishesCurrentLocation()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-07-19T05:00:00Z");

    state.Apply(new FleetEvent(
        FleetEventType.PlayerNavigationTargetChanged,
        "Pilot",
        Location: "Checkmate",
        Timestamp: time,
        NavigationTarget: "rs_ext_pyro-nyx_jp",
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum route start location"));

    var player = SinglePlayer(state);
    AssertEqual("Unknown", player.Location, "navigation does not establish current location");
    AssertEqual("rs_ext_pyro-nyx_jp", player.NavigationTarget, "navigation target is retained");
}

static void RecentConfirmedRegionWinsOverQuantumArrival()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "RR_P2_L4",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));

    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: confirmedAt.AddSeconds(5),
        NavigationTarget: "rs_ext_pyro2_l4",
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));

    var player = SinglePlayer(state);
    AssertEqual("RR_P2_L4", player.Location, "recent confirmed region");
    AssertEqual("Location inventory context", player.LocationEvidence, "confirmed evidence remains authoritative");
    AssertEqual(true, player.ArrivalPendingConfirmation, "arrival remains pending after recent confirmed region");
    AssertEqual("rs_ext_pyro2_l4", player.ArrivalTargetCode, "arrival target remains separate");
}

static void OldConfirmedRegionYieldsToQuantumArrival()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "RR_P2_L4",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));

    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: confirmedAt.AddSeconds(16),
        NavigationTarget: "rs_ext_pyro2_l4",
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));

    var player = SinglePlayer(state);
    AssertEqual("RR_P2_L4", player.Location, "old confirmed region is retained");
    AssertEqual("High", player.LocationConfidence, "arrival does not weaken confirmed location immediately");
    AssertEqual(true, player.ArrivalPendingConfirmation, "arrival is pending confirmation");
    AssertEqual("rs_ext_pyro2_l4", player.ArrivalTargetCode, "quantum target is retained separately");
}

static void RecentJourneyOriginYieldsToBeaconArrival()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "RR_P2_L4",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerNavigationTargetChanged,
        "Pilot",
        Timestamp: confirmedAt.AddSeconds(1),
        NavigationTarget: "MISSION_QT_BEACON_720566824111"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "RR_P2_L4",
        Timestamp: confirmedAt.AddSeconds(2),
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: confirmedAt.AddSeconds(5),
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));

    var player = SinglePlayer(state);
    AssertEqual("RR_P2_L4", player.Location, "beacon arrival does not replace the journey origin");
    AssertEqual(true, player.ArrivalPendingConfirmation, "beacon arrival remains pending");
    AssertEqual("MISSION_QT_BEACON_720566824111", player.ArrivalTargetCode, "beacon target is retained separately");
}

static void PostTargetRegionConfirmationWinsOverBeaconArrival()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "RR_P2_L4",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerNavigationTargetChanged,
        "Pilot",
        Timestamp: confirmedAt.AddSeconds(1),
        NavigationTarget: "MISSION_QT_BEACON_720566824111"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        Timestamp: confirmedAt.AddSeconds(4),
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Arrived - awaiting location confirmation",
        Timestamp: confirmedAt.AddSeconds(5),
        LocationEvidenceScore: 45,
        LocationEvidence: "Quantum arrival"));

    var player = SinglePlayer(state);
    AssertEqual("Stanton4_NewBabbage", player.Location, "post-target region confirmation remains authoritative");
    AssertEqual("High", player.LocationConfidence, "confirmed region confidence");
    AssertEqual(true, player.ArrivalPendingConfirmation, "later arrival still requires a following confirmation");
}

static void LocationSilenceKeepsConfirmedLocationStale()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));

    state.RefreshShipInferences(confirmedAt.AddHours(1));

    var player = SinglePlayer(state);
    AssertEqual("Stanton4_NewBabbage", player.Location, "stale location remains visible");
    AssertEqual("Stanton4_NewBabbage", player.ConfirmedLocationCode, "confirmed location remains recorded");
    AssertEqual("Low", player.LocationConfidence, "stale location has low confidence");
    AssertEqual(true, player.IsLocationStale, "stale state is explicit");
}

static void OfflineSessionBoundaryClearsActiveLocationState()
{
    var state = new FleetState();
    var confirmedAt = DateTimeOffset.Parse("2026-07-19T05:10:00Z");
    state.Apply(new FleetEvent(
        FleetEventType.PlayerLocationChanged,
        "Pilot",
        Location: "Stanton4_NewBabbage",
        Timestamp: confirmedAt,
        LocationEvidenceScore: 95,
        LocationEvidence: "Location inventory context"));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerOffline,
        "Pilot",
        Timestamp: confirmedAt.AddMinutes(1)));
    state.Apply(new FleetEvent(
        FleetEventType.PlayerOnline,
        "Pilot",
        Timestamp: confirmedAt.AddMinutes(2)));

    var player = SinglePlayer(state);
    AssertEqual("Unknown", player.Location, "offline boundary clears current location");
    AssertEqual("Unknown", player.ConfirmedLocationCode, "offline boundary clears confirmed location");
    AssertEqual<DateTimeOffset?>(null, player.ConfirmedAtUtc, "offline boundary clears confirmation time");
    AssertEqual(false, player.ArrivalPendingConfirmation, "offline boundary clears pending arrival");
}

static void WeakOldShipSignalDoesNotReplaceNewerShipChannelJoin()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-07-07T20:00:00Z");

    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "AEGS_Sabre", Timestamp: time));
    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: time.AddSeconds(10)));
    state.Apply(new FleetEvent(FleetEventType.PlayerShipControlSignal, "Pilot", Ship: "AEGS_Sabre", Timestamp: time.AddSeconds(20)));

    var player = SinglePlayer(state);
    AssertEqual("ANVL_Arrow", player.Ship, "current ship");
    AssertEqual("High", player.ShipConfidence, "ship confidence");
}

static void StaleExitForPreviousShipDoesNotClearCurrentShip()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-07-07T20:00:00Z");

    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "AEGS_Sabre", Timestamp: time));
    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: time.AddSeconds(10)));
    state.Apply(new FleetEvent(FleetEventType.PlayerExitedShip, "Pilot", Ship: "AEGS_Sabre", Timestamp: time.AddSeconds(20)));

    var player = SinglePlayer(state);
    AssertEqual("ANVL_Arrow", player.Ship, "current ship");
    AssertEqual("High", player.ShipConfidence, "ship confidence");
}

static void ExitForCurrentShipClearsCurrentShip()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-07-07T20:00:00Z");

    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: time));
    state.Apply(new FleetEvent(FleetEventType.PlayerExitedShip, "Pilot", Ship: "ANVL_Arrow", Timestamp: time.AddSeconds(10)));

    var player = SinglePlayer(state);
    AssertEqual("Unknown", player.Ship, "current ship");
    AssertEqual("None", player.ShipConfidence, "ship confidence");
}

static void ExitForCurrentShipSurvivesFollowingOnlineRefresh()
{
    var state = new FleetState();
    var time = DateTimeOffset.Parse("2026-08-14T17:47:52Z");

    state.Apply(new FleetEvent(FleetEventType.PlayerEnteredShip, "Pilot", Ship: "ANVL_F8C_Lightning", Timestamp: time));
    state.Apply(new FleetEvent(FleetEventType.PlayerOffline, "Pilot", Timestamp: time.AddMinutes(1)));
    state.Apply(new FleetEvent(FleetEventType.PlayerOnline, "Pilot", Timestamp: time.AddMinutes(2)));
    state.Apply(new FleetEvent(FleetEventType.PlayerExitedShip, "Pilot", Ship: "ANVL_F8C_Lightning", Timestamp: time.AddMinutes(3)));

    // RenderState refreshes the local player's online flag immediately after applying the log event.
    state.SetPlayerOnlineState("Pilot", online: true, time.AddMinutes(3).AddMilliseconds(1));

    var player = SinglePlayer(state);
    AssertEqual("Unknown", player.Ship, "current ship after online presentation refresh");
    AssertEqual("None", player.ShipConfidence, "ship confidence after online presentation refresh");
}

static void ConfirmedImmediateExitVehiclesClearShip()
{
    var time = DateTimeOffset.Parse("2026-07-07T20:00:00Z");
    var confirmedVehicleCodes = new[]
    {
        "ANVL_Arrow",
        "CRUS_Starfighter_Inferno",
        "CRUS_Starfighter_Ion",
        "RSI_Scorpius",
        "RSI_Scorpius_Antares",
        "ANVL_Hornet_F7CM",
        "ANVL_Hornet_F7CM_Heartseeker_Mk2",
        "RSI_Aurora_MR",
        "CNOU_Mustang_Delta",
        "AEGS_Sabre_Firebird",
        "ANVL_Hurricane",
        "XIAN_Scout",
        "ARGO_ATLS_GEO",
        "TMBL_Cyclone_TR",
        "DRAK_Dragonfly_Yellow",
        "GRIN_ROC_DS"
    };

    foreach (var vehicleCode in confirmedVehicleCodes)
    {
        var state = new FleetState();
        state.Apply(new FleetEvent(FleetEventType.PlayerControllingShip, "Pilot", Ship: vehicleCode, Timestamp: time));
        state.Apply(new FleetEvent(FleetEventType.PlayerStoppedDrivingShip, "Pilot", Ship: vehicleCode, Timestamp: time.AddSeconds(10)));

        var player = SinglePlayer(state);
        AssertEqual("Unknown", player.Ship, $"{vehicleCode} current ship");
        AssertEqual("None", player.ShipConfidence, $"{vehicleCode} ship confidence");
    }
}

static void F8RuntimeAliasesClearShipOnControlRelease()
{
    var time = DateTimeOffset.Parse("2026-08-14T18:54:18Z");
    var aliasPairs = new[]
    {
        (Acquire: "ANVL_F8C_Lightning", Release: "ANVL_Lightning_F8C"),
        (Acquire: "ANVL_Lightning_F8C", Release: "ANVL_F8C_Lightning"),
        (Acquire: "ANVL_F8C_Lightning_Collector_Military", Release: "ANVL_Lightning_F8C_Collector_Military")
    };

    foreach (var (acquire, release) in aliasPairs)
    {
        var state = new FleetState();

        // Game.log uses both identifiers for the same F8C during one flight.
        state.Apply(new FleetEvent(
            FleetEventType.PlayerControllingShip,
            "Pilot",
            Ship: acquire,
            Timestamp: time));
        state.Apply(new FleetEvent(
            FleetEventType.PlayerStoppedDrivingShip,
            "Pilot",
            Ship: release,
            Timestamp: time.AddSeconds(10)));

        var player = SinglePlayer(state);
        AssertEqual("Unknown", player.Ship, $"{acquire} -> {release} current ship");
        AssertEqual("None", player.ShipConfidence, $"{acquire} -> {release} ship confidence");

        // A later online presentation refresh must not restore the ship that
        // the authoritative control-seat release just cleared.
        state.SetPlayerOnlineState("Pilot", true, time.AddSeconds(11));
        AssertEqual("Unknown", SinglePlayer(state).Ship, $"{acquire} -> {release} refresh remains clear");
    }
}

static void UnconfirmedVehiclesKeepShipOnControlRelease()
{
    var time = DateTimeOffset.Parse("2026-07-07T20:00:00Z");
    var unconfirmedVehicleCodes = new[]
    {
        "DRAK_Cutlass_Black",
        "AEGS_Avenger_Titan",
        "RSI_Aurora_Mk2",
        "CNOU_Mustang_Beta",
        "ESPR_Blade",
        "ESPR_Stinger"
    };

    foreach (var vehicleCode in unconfirmedVehicleCodes)
    {
        var state = new FleetState();
        state.Apply(new FleetEvent(FleetEventType.PlayerControllingShip, "Pilot", Ship: vehicleCode, Timestamp: time));
        state.Apply(new FleetEvent(FleetEventType.PlayerStoppedDrivingShip, "Pilot", Ship: vehicleCode, Timestamp: time.AddSeconds(10)));

        var player = SinglePlayer(state);
        AssertEqual(vehicleCode, player.Ship, $"{vehicleCode} current ship");
        AssertEqual(true, player.LastControlSeatLeftAt is not null, $"{vehicleCode} control-seat release timestamp");
    }
}

static void MedicalResponseNotificationParsesPlayerDowned()
{
    var parser = NewParserWithLocalPlayer();
    var fleetEvent = parser.TryParse(
        """<2026-07-15T04:54:52.099Z> [Notice] <SHUDEvent_OnNotification> Added notification "请等待，本地急救人员正在赶来的路上。: " [4] to queue.""");

    AssertEqual(FleetEventType.PlayerDowned, fleetEvent?.Type, "event type");
    AssertEqual("LocalPlayer", fleetEvent?.Player, "event player");
}

static void IncapacitatedEvidenceStaysInternalUntilDeathIsConfirmed()
{
    var parser = NewParserWithLocalPlayer();
    var downedEvent = parser.TryParse(
        "<2026-07-23T23:23:15.380Z> [Notice] <SHUDEvent_OnNotification> Added notification \"\u4E27\u5931\u884C\u52A8\u80FD\u529B: \u5F53\u4F60\u5931\u53BB\u884C\u52A8\u80FD\u529B\u65F6\uFF0C\u5728\u201C\u6B7B\u4EA1\u65F6\u95F4\u201D\u8BA1\u65F6\u5668\u7ED3\u675F\u524D\uFF0C\u901A\u8FC7\u4F60\u7684\u961F\u53CB\u8BA9\u4F60\u82CF\u9192\u3002\" [31] to queue.");
    var deathEvent = parser.TryParse(
        "<2026-07-23T23:23:38.720Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=729382953449");

    AssertEqual<FleetEvent?>(null, downedEvent, "non-safe-zone downed event");
    AssertEqual(FleetEventType.PlayerDied, deathEvent?.Type, "confirmed death event");
}

static void DuplicateDownedNotificationsEmitOnce()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-23T23:23:15.365Z> [Notice] <SHUDEvent_OnNotification> Added notification \"\u4E27\u5931\u884C\u52A8\u80FD\u529B: \u5F53\u4F60\u5931\u53BB\u884C\u52A8\u80FD\u529B\u65F6\uFF0C\u5728\u201C\u6B7B\u4EA1\u65F6\u95F4\u201D\u8BA1\u65F6\u5668\u7ED3\u675F\u524D\uFF0C\u901A\u8FC7\u4F60\u7684\u961F\u53CB\u8BA9\u4F60\u82CF\u9192\u3002\" [31] to queue.",
        "<2026-07-23T23:23:15.380Z> [Notice] <SHUDEvent_OnNotification> Added notification \"\u8BF7\u7B49\u5F85\uFF0C\u672C\u5730\u6025\u6551\u4EBA\u5458\u6B63\u5728\u8D76\u6765\u7684\u8DEF\u4E0A\u3002: \" [30] to queue."
    ]);

    AssertEqual(1, events.Count, "downed event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "event type");
    AssertEqual(LifeEventContext.SafeZoneMedicalResponse, events[0].LifeContext, "first evidence context");
}

static void DownedSliceDoesNotEmitDeathOrRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-15T05:49:11.013Z> [Notice] <SHUDEvent_OnNotification> Added notification \"请等待，本地急救人员正在赶来的路上。: \" [44] to queue.",
        "<2026-07-15T05:49:14.038Z> [Notice] <Stream started> Result: OK(0)",
        "<2026-07-15T05:49:21.515Z> [Notice] <CSCLoadingPlatformManager::OnLoadingPlatformStateChanged> Platform state changed to ObstructedAtLoadingPlatformLower"
    ]);

    AssertEqual(1, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "only event");
}

static void InventoryTerminationConfirmsDeathBeforeUnbind()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-23T23:41:35.643Z> [Notice] <SHUDEvent_OnNotification> Added notification \"\u8BF7\u7B49\u5F85\uFF0C\u672C\u5730\u6025\u6551\u4EBA\u5458\u6B63\u5728\u8D76\u6765\u7684\u8DEF\u4E0A\u3002: \" [57] to queue.",
        "<2026-07-23T23:41:40.646Z> [Notice] <UpdateNotificationItem> Notification \"\u8BF7\u7B49\u5F85\uFF0C\u672C\u5730\u6025\u6551\u4EBA\u5458\u6B63\u5728\u8D76\u6765\u7684\u8DEF\u4E0A\u3002: \" [57], Action: Remove",
        "<2026-07-23T23:41:43.927Z> [Notice] <Inventory Terminate Location Container> Player[pilot_alpha] removing location [204721330404:Location:141810852] from cache",
        "<2026-07-23T23:41:53.980Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=729382953449"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "downed event");
    AssertEqual(FleetEventType.PlayerDied, events[1].Type, "death event");
    AssertEqual(DateTimeOffset.Parse("2026-07-23T23:41:43.927Z"), events[1].Timestamp, "early death timestamp");
}

static void RemoveIgnoreConfirmsImmediateDeath()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-23T23:41:35.643Z> [Notice] <SHUDEvent_OnNotification> Added notification \"\u8BF7\u7B49\u5F85\uFF0C\u672C\u5730\u6025\u6551\u4EBA\u5458\u6B63\u5728\u8D76\u6765\u7684\u8DEF\u4E0A\u3002: \" [57] to queue.",
        "<2026-07-23T23:41:35.646Z> [Notice] <UpdateNotificationItem> Notification \"\u8BF7\u7B49\u5F85\uFF0C\u672C\u5730\u6025\u6551\u4EBA\u5458\u6B63\u5728\u8D76\u6765\u7684\u8DEF\u4E0A\u3002: \" [57], Action: RemoveIgnore",
        "<2026-07-23T23:41:53.980Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=729382953449"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "downed event");
    AssertEqual(FleetEventType.PlayerDied, events[1].Type, "death event");
    AssertEqual(DateTimeOffset.Parse("2026-07-23T23:41:35.646Z"), events[1].Timestamp, "immediate death timestamp");
}

static void DownedNotificationRemovalWaitsForEntityUnbind()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-15T05:49:11.013Z> [Notice] <SHUDEvent_OnNotification> Added notification \"请等待，本地急救人员正在赶来的路上。: \" [44] to queue.",
        "<2026-07-15T05:49:39.148Z> [Notice] <UpdateNotificationItem> Notification \"请等待，本地急救人员正在赶来的路上。: \" [44], Action: Remove",
        "<2026-07-15T05:49:57.450Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=204763068604"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "downed event");
    AssertEqual(FleetEventType.PlayerDied, events[1].Type, "death event");
    AssertEqual(DateTimeOffset.Parse("2026-07-15T05:49:57.450Z"), events[1].Timestamp, "death timestamp");
}

static string ActorStateDeadLine(string time, string actor, string actorId) =>
    $"<2026-12-18T{time}Z> [Notice] <[ActorState] Dead> [ACTOR STATE][CSCActorControlStateDead::PrePhysicsUpdate] Actor '{actor}' [{actorId}] ejected from zone 'MISC_Starfarer_Gemini_8500000000001' [8500000000001] to zone 'ab_mine_pyro_regiona_med_5' [900000000002] due to previous zone being in a destroyed vehicle with detached interior. [Team_ActorFeatures][Actor]";

static void LocalActorStateDeadEmitsPlayerDied()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser, [ActorStateDeadLine("05:50:31.000", "pilot_alpha", "204721330404")]);

    AssertEqual(1, events.Count(item => item.Type == FleetEventType.PlayerDied), "death count");
    var death = events.First(item => item.Type == FleetEventType.PlayerDied);
    AssertEqual("LocalPlayer", death.Player, "death player");
    AssertEqual(DateTimeOffset.Parse("2026-12-18T05:50:31.000Z"), death.Timestamp, "death timestamp");
}

static void RemoteActorStateDeadDoesNotReportLocalDeath()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser, [ActorStateDeadLine("05:50:31.000", "pilot_bravo", "204721330999")]);

    AssertEqual(0, events.Count(item => item.Type == FleetEventType.PlayerDied), "another actor is not local death evidence");
}

static void ActorStateDeadThenCorpseSequenceEmitsOneDeath()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        ActorStateDeadLine("00:04:12.000", "pilot_alpha", "204721330404").Replace("2026-12-18", "2026-07-24"),
        "<2026-07-24T00:04:13.313Z> [Notice] <Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> Item 'body_01_noMagicPocket_718228779388 - Class(body_01_noMagicPocket) - Port Name 'Body_ItemPort' [Team_ActorFeatures][Actor]",
        "<2026-07-24T00:04:25.780Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 16183 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=8500000000001 [Team_GameServices]",
        "<2026-07-24T00:04:29.718Z> [Notice] <Recv Bind Batch End Player> Bind Batch End enabled player in batch 16336 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=900000000002 [Team_GameServices]"
    ]);

    AssertEqual(1, events.Count(item => item.Type == FleetEventType.PlayerDied), "one death per cycle");
}

static void CorpseSequenceThenActorStateDeadEmitsOneDeath()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-24T00:04:13.313Z> [Notice] <Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> Item 'body_01_noMagicPocket_718228779388 - Class(body_01_noMagicPocket) - Port Name 'Body_ItemPort' [Team_ActorFeatures][Actor]",
        "<2026-07-24T00:04:25.780Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 16183 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=8500000000001 [Team_GameServices]",
        "<2026-07-24T00:04:29.718Z> [Notice] <Recv Bind Batch End Player> Bind Batch End enabled player in batch 16336 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=900000000002 [Team_GameServices]",
        ActorStateDeadLine("00:04:30.000", "pilot_alpha", "204721330404").Replace("2026-12-18", "2026-07-24")
    ]);

    AssertEqual(1, events.Count(item => item.Type == FleetEventType.PlayerDied), "a late dead line does not add a second death");
}

static void ActorStateDeadThenRebindEmitsRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        ActorStateDeadLine("05:50:31.000", "pilot_alpha", "204721330404"),
        "<2026-12-18T05:50:44.000Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 16183 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=8500000000001 [Team_GameServices]",
        "<2026-12-18T05:50:48.000Z> [Notice] <Recv Bind Batch End Player> Bind Batch End enabled player in batch 16336 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", parentEntityId=900000000002 [Team_GameServices]",
        "<2026-12-18T05:50:48.300Z> [Notice] <Update Inventory Location> Player [pilot_alpha] is changing location. Landing [0] -> [141810852]. Location [0] -> [3310153053]. Pending [0]",
        "<2026-12-18T05:50:48.400Z> [CSessionManager::OnClientSpawned] Spawned!"
    ]);

    AssertEqual(1, events.Count(item => item.Type == FleetEventType.PlayerDied), "death count");
    AssertEqual(1, events.Count(item => item.Type == FleetEventType.PlayerRespawned), "respawn count");
}

static void RemotePlayerCorpseEvidenceDoesNotReportLocalDeath()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-08-02T04:44:35.072Z> [Notice] <Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> Item 'body_01_noMagicPocket_718269573420 - Class(body_01_noMagicPocket) - Context(Streamable Runtime-spawned) - Socpak()', Recorded data is: Port Name 'Body_ItemPort', Class GUID: 'dbaa8a7d-755f-4104-8b24-7b58fd1e76f6', KeptId: '718269573420' [Team_CoreGameplayFeatures][Unknown]"
    ]);

    AssertEqual(
        0,
        events.Count(item => item.Type == FleetEventType.PlayerDied),
        "another player's corpse is not local death evidence");
}

static void NonSafeZoneCorpseSequenceParsesDeathAndRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-24T00:04:13.313Z> [Notice] <Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> Item 'body_01_noMagicPocket_718228779388 - Class(body_01_noMagicPocket) - Context(Streamable Runtime-spawned) - Socpak()', Recorded data is: Port Name 'Body_ItemPort', Class GUID: 'dbaa8a7d-755f-4104-8b24-7b58fd1e76f6', KeptId: '718228779388' [Team_CoreGameplayFeatures][Unknown]",
        "<2026-07-24T00:04:25.780Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 16183 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", classCrc=2961494058, parentEntityId=733628890752",
        "<2026-07-24T00:04:29.718Z> [Notice] <Recv Bind Batch End Player> Bind Batch End enabled player in batch 16336 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", classCrc=2961494058, parentEntityId=729384427710",
        "<2026-07-24T00:04:29.942Z> [Notice] <Update Inventory Location> Player [pilot_alpha] is changing location. Landing [0] -> [141810852]. Location [0] -> [3310153053]. Pending [0]",
        "<2026-07-24T00:04:29.946Z> [CSessionManager::OnClientSpawned] Spawned!"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDied, events[0].Type, "death event");
    AssertEqual(DateTimeOffset.Parse("2026-07-24T00:04:13.313Z"), events[0].Timestamp, "death evidence timestamp");
    AssertEqual(FleetEventType.PlayerRespawned, events[1].Type, "respawn event");
    AssertEqual(DateTimeOffset.Parse("2026-07-24T00:04:29.946Z"), events[1].Timestamp, "respawn timestamp");
}

static void SecondNonSafeZoneCorpseSequenceParsesDeathAndRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-24T00:27:46.906Z> [Notice] <AttachmentReceived> Player[pilot_alpha] Attachment[behr_gren_frag_01_735875763581, behr_gren_frag_01, 735875763581] Status[persistent] Port[weapon_attach_hand_right] Elapsed[6.114184] [Team_CoreGameplayFeatures][Inventory]",
        "<2026-07-24T00:28:48.005Z> [Notice] <Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> Item 'body_01_noMagicPocket_718228779388 - Class(body_01_noMagicPocket) - Context(Streamable Runtime-spawned) - Socpak()', Recorded data is: Port Name 'Body_ItemPort', Class GUID: 'dbaa8a7d-755f-4104-8b24-7b58fd1e76f6', KeptId: '718228779388' [Team_CoreGameplayFeatures][Unknown]",
        "<2026-07-24T00:29:01.324Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 23053 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", classCrc=2961494058, parentEntityId=735571010078",
        "<2026-07-24T00:29:01.324Z> [Notice] <Recv Bind Batch Add Player> Bind Batch Add received for player in batch 23054 playerGEID=204721330404 sessionId=\"session\" entityId=204721330404, className=\"Player\", classCrc=2961494058, parentEntityId=735571014610",
        "<2026-07-24T00:29:02.482Z> [Notice] <Update Inventory Location> Player [pilot_alpha] is changing location. Landing [0] -> [0]. Location [0] -> [2627827560]. Pending [0] [Team_CoreGameplayFeatures][Inventory]",
        "<2026-07-24T00:29:02.487Z> [CSessionManager::OnClientSpawned] Spawned!"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDied, events[0].Type, "death event");
    AssertEqual(DateTimeOffset.Parse("2026-07-24T00:28:48.005Z"), events[0].Timestamp, "death evidence timestamp");
    AssertEqual(FleetEventType.PlayerRespawned, events[1].Type, "respawn event");
    AssertEqual(DateTimeOffset.Parse("2026-07-24T00:29:02.487Z"), events[1].Timestamp, "respawn timestamp");
}

static void RecoveredHandActivityParsesPlayerRevived()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(parser,
    [
        "<2026-07-18T04:47:43.700Z> [Notice] <SHUDEvent_OnNotification> Added notification \"Please wait, local medical responders are on the way.: \" [6] to queue.",
        "<2026-07-18T04:47:48.738Z> [Notice] <UpdateNotificationItem> Notification \"Please wait, local medical responders are on the way.: \" [6], Action: Remove",
        "<2026-07-18T04:48:02.613Z> [Notice] <AttachmentReceived> Player[pilot_alpha] Attachment[crlf_medgun_01_yellow01_718184796345, crlf_medgun_01_yellow01, 718184796345] Status[persistent] Port[weapon_attach_hand_right]",
        "<2026-07-18T04:49:00.000Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=720752916595"
    ]);

    AssertEqual(2, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "downed event");
    AssertEqual(FleetEventType.PlayerRevived, events[1].Type, "revived event");
    AssertEqual(DateTimeOffset.Parse("2026-07-18T04:48:02.613Z"), events[1].Timestamp, "revived timestamp");
    AssertEqual(true, events[1].Harvested is null, "a tool is no harvested item");

    var harvesting = ParseLines(NewParserWithLocalPlayer(),
    [
        "<2026-07-18T04:47:43.700Z> [Notice] <SHUDEvent_OnNotification> Added notification \"Please wait, local medical responders are on the way.: \" [6] to queue.",
        "<2026-07-18T04:47:48.738Z> [Notice] <UpdateNotificationItem> Notification \"Please wait, local medical responders are on the way.: \" [6], Action: Remove",
        "<2026-07-18T04:48:02.613Z> [Notice] <AttachmentReceived> Player[pilot_alpha] Attachment[Harvestable_Decari_42, Harvestable_Decari, 42] Status[persistent] Port[weapon_attach_hand_right] Elapsed[0.05] [Team_CoreGameplayFeatures][Inventory]"
    ]);
    AssertEqual(FleetEventType.PlayerRevived, harvesting[1].Type, "revived while picking up");
    AssertEqual("harvestable_decari", harvesting[1].Harvested!.Single(), "the item is not lost");
}

static void UnbindWithoutDownedContextDoesNotParseDeath()
{
    var parser = NewParserWithLocalPlayer();
    var fleetEvent = parser.TryParse("<2026-07-15T05:49:57.450Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=204763068604");

    AssertEqual<FleetEvent?>(null, fleetEvent, "ordinary unbind");
}

static void RespawnSequenceParsesOnlyAfterRebindAndMedicalBed()
{
    var parser = NewParserWithLocalPlayer();
    var events = ParseLines(
        parser,
        DeathCycleLines("04:54:52.099", "204763068604", "684989414104", "04:55:10.344", "04:55:11.634", "04:55:15.491", "04:55:17.031"));

    AssertEqual(3, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "first event");
    AssertEqual(FleetEventType.PlayerDied, events[1].Type, "second event");
    AssertEqual(FleetEventType.PlayerRespawned, events[2].Type, "third event");
}

static void RespawnCompletesOnClientSpawnWithoutMedicalBedNotice()
{
    var parser = NewParserWithLocalPlayer();
    string[] lines =
    [
        "<2026-07-15T04:54:52.099Z> [Notice] <SHUDEvent_OnNotification> Added notification \"请等待，本地急救人员正在赶来的路上。: \" [4] to queue.",
        "<2026-07-15T04:55:10.344Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=204763068604",
        "<2026-07-15T04:55:11.634Z> [Notice] <Recv Bind Batch Add Player> Bind Batch Add received for player playerGEID=204721330404 entityId=204721330404, className=\"Player\", parentEntityId=684989414104",
        "<2026-07-15T04:55:15.491Z> [Notice] <Initializing Haptic> Initializing haptic component of local player",
        "<2026-07-15T04:55:15.541Z> [Notice] <AttachmentReceived> Player[pilot_alpha] Attachment[body_01, body_01, 200131820647] Status[persistent] Port[Body_ItemPort]",
        "<2026-07-15T04:55:15.549Z> [CSessionManager::OnClientSpawned] Spawned!"
    ];

    var events = ParseLines(parser, lines);
    AssertEqual(3, events.Count, "event count");
    AssertEqual(FleetEventType.PlayerDowned, events[0].Type, "first event");
    AssertEqual(FleetEventType.PlayerDied, events[1].Type, "second event");
    AssertEqual(FleetEventType.PlayerRespawned, events[2].Type, "third event");
}

static void ClientSpawnAloneDoesNotParseRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var fleetEvent = parser.TryParse("<2026-07-15T04:55:15.549Z> [CSessionManager::OnClientSpawned] Spawned!");

    AssertEqual<FleetEvent?>(null, fleetEvent, "ordinary client spawn");
}

static void MedicalBedAloneDoesNotParseRespawn()
{
    var parser = NewParserWithLocalPlayer();
    var fleetEvent = parser.TryParse(MedicalBedLine("2026-07-15T04:57:16.668Z"));

    AssertEqual<FleetEvent?>(null, fleetEvent, "medical bed without rebind");
}

static void TwoSampleDeathCyclesParseTwoDeathsAndTwoRespawns()
{
    var parser = NewParserWithLocalPlayer();
    var lines = DeathCycleLines("04:54:52.099", "204763068604", "684989414104", "04:55:10.344", "04:55:11.634", "04:55:15.491", "04:55:17.031")
        .Concat([MedicalBedLine("2026-07-15T04:57:16.668Z")])
        .Concat(DeathCycleLines("04:57:26.049", "684986838657", "684989415473", "04:57:44.311", "04:57:44.321", "04:57:44.897", "04:57:46.491"));
    var events = ParseLines(parser, lines);

    AssertEqual(2, events.Count(item => item.Type == FleetEventType.PlayerDowned), "downed count");
    AssertEqual(2, events.Count(item => item.Type == FleetEventType.PlayerDied), "death count");
    AssertEqual(2, events.Count(item => item.Type == FleetEventType.PlayerRespawned), "respawn count");
}

static void PresenceBecomesAwayAfterFifteenInactiveMinutes()
{
    var lastInteraction = DateTimeOffset.Parse("2026-07-16T18:00:00Z");

    AssertEqual(
        PlayerPresenceKind.AppOnline,
        PlayerPresence.Resolve(true, false, lastInteraction, lastInteraction.AddMinutes(14).AddSeconds(59)),
        "presence before inactivity threshold");
    AssertEqual(
        PlayerPresenceKind.Away,
        PlayerPresence.Resolve(true, false, lastInteraction, lastInteraction.AddMinutes(15)),
        "presence at inactivity threshold");
}

static void RunningGameOverridesInactiveAppPresence()
{
    var lastInteraction = DateTimeOffset.Parse("2026-07-16T18:00:00Z");
    AssertEqual(
        PlayerPresenceKind.InGame,
        PlayerPresence.Resolve(true, true, lastInteraction, lastInteraction.AddHours(2)),
        "game-running presence");
}

static void PresenceWireValuesNormalizeOldAndNewClients()
{
    AssertEqual(PlayerPresenceKind.InGame, PlayerPresence.Normalize("Active", true), "legacy active status");
    AssertEqual(PlayerPresenceKind.AppOnline, PlayerPresence.Normalize("AppOnline", true), "application-online status");
    AssertEqual(PlayerPresenceKind.Away, PlayerPresence.Normalize("Away", true), "away status");
    AssertEqual(PlayerPresenceKind.Offline, PlayerPresence.Normalize("InGame", false), "offline heartbeat authority");
    AssertEqual(PlayerPresenceKind.Paused, PlayerPresence.Normalize("Paused", false), "privacy-paused status");
}

static void InvisiblePresenceReceivesWithoutPublishing()
{
    var decision = PlayerPresence.DecideSharing(
        PlayerPresenceKind.InGame,
        PlayerPresenceVisibilityMode.Invisible);

    AssertEqual(PlayerPresenceKind.Offline, decision.PublicPresence, "invisible public state");
    AssertEqual(false, decision.CanPublishRealtime, "invisible publishing");
    AssertEqual(true, decision.CanReceiveRealtime, "invisible receiving");
}

static void InGamePresencePublishesGameState()
{
    var decision = PlayerPresence.DecideSharing(
        PlayerPresenceKind.AppOnline,
        PlayerPresenceVisibilityMode.InGame);

    AssertEqual(PlayerPresenceKind.InGame, decision.PublicPresence, "in-game public state");
    AssertEqual(true, decision.CanPublishRealtime, "in-game publishing");
    AssertEqual(true, decision.CanReceiveRealtime, "in-game receiving");
}

static void OfflinePresenceDisablesRealtimeState()
{
    var decision = PlayerPresence.DecideSharing(
        PlayerPresenceKind.InGame,
        PlayerPresenceVisibilityMode.Offline);

    AssertEqual(PlayerPresenceKind.Offline, decision.PublicPresence, "offline public state");
    AssertEqual(false, decision.CanPublishRealtime, "offline publishing");
    AssertEqual(false, decision.CanReceiveRealtime, "offline receiving");
}

static void UnconfirmedGameIdentityRequiresBinding()
{
    var assessment = IdentityBindingPolicy.Evaluate("pilot_alpha", null, "pilot_alpha");

    AssertEqual(IdentityVerificationState.BindingRequired, assessment.State, "binding state");
    AssertEqual(false, assessment.CanSynchronize, "sync permission");
}

static void ConfirmedMatchingGameIdentityAllowsSynchronization()
{
    var assessment = IdentityBindingPolicy.Evaluate(
        "pilot_alpha",
        DateTimeOffset.Parse("2026-07-16T20:00:00Z"),
        "PILOT_ALPHA");

    AssertEqual(IdentityVerificationState.Verified, assessment.State, "binding state");
    AssertEqual(true, assessment.CanSynchronize, "sync permission");
}

static void ConfirmedMismatchedGameIdentityBlocksSynchronization()
{
    var assessment = IdentityBindingPolicy.Evaluate(
        "pilot_alpha",
        DateTimeOffset.Parse("2026-07-16T20:00:00Z"),
        "another_pilot");

    AssertEqual(IdentityVerificationState.Mismatch, assessment.State, "binding state");
    AssertEqual(false, assessment.CanSynchronize, "sync permission");

    var previous = new ScmGameIdentitySnapshot(ScmGameIdentityStatus.Verified, "pilot_alpha", "pilot_alpha");
    var renamedObservation = IdentityBindingPolicy.Evaluate(previous, "pilot-alpha");
    AssertEqual(IdentityVerificationState.Mismatch, renamedObservation.State, "punctuation change is not case folding");
    AssertEqual(false, renamedObservation.CanSynchronize, "observing a rename does not authorize sync");
    var confirmed = new ScmGameIdentitySnapshot(ScmGameIdentityStatus.Verified, "pilot-alpha", "pilot-alpha");
    AssertEqual(true, IdentityBindingPolicy.Evaluate(confirmed, "PILOT-ALPHA").CanSynchronize,
        "sync resumes only with authoritative matching identity");
}

static void SpecifiedMemberVisibilityIsPublisherOwnedClosedList()
{
    var input = Enumerable.Range(0, 105)
        .Select(index => index == 1 ? " account-0 " : $"account-{index}")
        .Cast<string?>()
        .Concat([null, "", "ACCOUNT-2"]);
    var normalized = PlayerSharedStateVisibility.NormalizeSpecifiedMemberAccountIds(input);

    AssertEqual(PlayerSharedStateVisibility.MaxSpecifiedMembers, normalized.Length, "server-safe list limit");
    AssertEqual("account-0", normalized[0], "account IDs are trimmed");
    AssertEqual(true, PlayerSharedStateVisibility.IncludesAccount(normalized, "ACCOUNT-2"), "listed viewer is admitted");
    AssertEqual(false, PlayerSharedStateVisibility.IncludesAccount(normalized, "not-listed"), "unlisted viewer is rejected");
    AssertEqual(
        PlayerSharedStateVisibility.SpecifiedMembersScope,
        PlayerSharedStateVisibility.NormalizeScope("Squad"),
        "legacy squad scope becomes a publisher-owned list scope");
    var legacyEmptyPublisherList = PlayerSharedStateVisibility.NormalizeSpecifiedMemberAccountIds(null);
    AssertEqual(0, legacyEmptyPublisherList.Length, "legacy squad scope starts with no publisher-owned viewers");
    AssertEqual(false,
        PlayerSharedStateVisibility.IncludesAccount(legacyEmptyPublisherList, "viewer-account"),
        "legacy squad scope cannot publish to a retired shared container");

    // Red-capability proof: the same predicate distinguishes a missing account
    // instead of merely proving that a list field exists.
    if (PlayerSharedStateVisibility.IncludesAccount(normalized, "synthetic-missing-account"))
    {
        throw new InvalidOperationException("closed-list predicate accepted a synthetic missing account");
    }
}

static void UnknownVisibilityScopesFailClosed()
{
    AssertEqual(
        PlayerSharedStateVisibility.PrivateScope,
        PlayerSharedStateVisibility.NormalizeScope("RoomMembers"),
        "a future non-empty visibility scope cannot inherit fleet-wide access");
}

static void LegacySharedStatePayloadKeepsFleetAndClosesRoomAxis()
{
    var legacyPolicy = new PlayerSharedStatePublicationPolicy(
        FleetScope: null,
        FleetFields: null,
        RoomScope: null,
        RoomFields: null,
        FriendsCanViewPresence: false);

    var fleetFields = PlayerSharedStateAudiencePolicy.Resolve(
        legacyPolicy,
        new PlayerSharedStateViewerFacts(IsFleetMember: true));
    AssertEqual(
        PlayerSharedStateFields.All & ~PlayerSharedStateFields.PersonalHangar,
        fleetFields,
        "missing legacy fleet fields preserve state but not a private hangar");
    AssertEqual(
        PlayerSharedStateFields.All,
        PlayerSharedStateAudiencePolicy.Resolve(
            legacyPolicy with { PersonalHangarSharedWithFleet = true },
            new PlayerSharedStateViewerFacts(IsFleetMember: true)),
        "the legacy hangar switch still grants the hangar field");

    var roomFields = PlayerSharedStateAudiencePolicy.Resolve(
        legacyPolicy,
        new PlayerSharedStateViewerFacts(IsRoomMember: true));
    AssertEqual(
        PlayerSharedStateFields.None,
        roomFields,
        "missing room policy cannot inherit the legacy fleet grant");
}

static void RoomVisibilityRecognizesOnlyRoomMemberScope()
{
    var unknownRoomPolicy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.PrivateScope,
        FleetFields: PlayerSharedStateFields.All,
        RoomScope: "FutureRoomGuests",
        RoomFields: PlayerSharedStateFields.All,
        FriendsCanViewPresence: false);
    var roomViewer = new PlayerSharedStateViewerFacts(IsRoomMember: true);

    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(unknownRoomPolicy, roomViewer),
        "an unrecognized room scope fails closed");

    AssertEqual(
        PlayerSharedStateFields.All,
        PlayerSharedStateAudiencePolicy.Resolve(
            unknownRoomPolicy with { RoomScope = PlayerSharedStateAudiencePolicy.RoomMembersScope },
            roomViewer),
        "the explicit room-member scope grants its configured fields");

    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            unknownRoomPolicy with
            {
                RoomScope = PlayerSharedStateAudiencePolicy.RoomMembersScope,
                RoomFields = null
            },
            roomViewer),
        "missing room field switches default to all fields closed");
}

static void FleetAndRoomGrantsCombinePerSharedStateField()
{
    var policy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.FleetScope,
        FleetFields: PlayerSharedStateFields.Presence | PlayerSharedStateFields.Location,
        RoomScope: PlayerSharedStateAudiencePolicy.RoomMembersScope,
        RoomFields: PlayerSharedStateFields.Ship | PlayerSharedStateFields.Server,
        FriendsCanViewPresence: false);
    var expectedUnion = PlayerSharedStateFields.Presence |
                        PlayerSharedStateFields.Ship |
                        PlayerSharedStateFields.Location |
                        PlayerSharedStateFields.Server;

    AssertEqual(
        expectedUnion,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(IsFleetMember: true, IsRoomMember: true)),
        "fleet and room grants form a field union instead of an all-or-nothing bundle");
    AssertEqual(
        PlayerSharedStateFields.Presence | PlayerSharedStateFields.Location,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(IsFleetMember: true)),
        "a fleet-only viewer receives only fleet-axis fields");
    AssertEqual(
        PlayerSharedStateFields.Ship | PlayerSharedStateFields.Server,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(IsRoomMember: true)),
        "a room-only viewer receives only room-axis fields");

    var wholeBundleMutant = PlayerSharedStateFields.All;
    AssertEqual(
        false,
        wholeBundleMutant == expectedUnion,
        "red-capability control rejects the former whole-bundle grant");
}

static void PrivateVisibilityGroupsRequireCurrentAxisRelationship()
{
    var policy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.FleetScope,
        FleetFields: PlayerSharedStateFields.Presence | PlayerSharedStateFields.Location,
        RoomScope: PlayerSharedStateAudiencePolicy.RoomMembersScope,
        RoomFields: PlayerSharedStateFields.Ship | PlayerSharedStateFields.Server,
        FriendsCanViewPresence: false,
        UsesFleetAudienceSources: true,
        FleetAdministratorsCanView: false,
        FleetMembersCanView: false,
        UsesRoomAudienceSources: true,
        RoomMembersCanView: false);

    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(
                IsFleetMember: true,
                IsSelectedFleetVisibilityGroupMember: true)),
        "retired fleet groups grant no fields even to current members");
    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(IsSelectedFleetVisibilityGroupMember: true)),
        "remaining in a private group cannot outlive fleet membership");

    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(
                IsRoomMember: true,
                IsSelectedRoomVisibilityGroupMember: true)),
        "retired room groups grant no fields even to current members");
    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy,
            new PlayerSharedStateViewerFacts(IsSelectedRoomVisibilityGroupMember: true)),
        "remaining in a private group cannot outlive room membership");

    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy with
            {
                FleetFields = PlayerSharedStateFields.Presence | PlayerSharedStateFields.Location,
                RoomFields = PlayerSharedStateFields.Ship | PlayerSharedStateFields.Server |
                             PlayerSharedStateFields.SharedEvents
            },
            new PlayerSharedStateViewerFacts(
                IsFleetMember: true,
                IsSelectedFleetVisibilityGroupMember: true,
                IsRoomMember: true,
                IsSelectedRoomVisibilityGroupMember: true)),
        "combining two retired groups cannot restore any grant");
}

static void LegacySpecifiedMembersMigrateToEquivalentAudienceSources()
{
    var legacyPolicy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.SpecifiedMembersScope,
        FleetFields: PlayerSharedStateFields.All,
        RoomScope: null,
        RoomFields: null,
        FriendsCanViewPresence: false);
    var migratedPolicy = legacyPolicy with
    {
        UsesFleetAudienceSources = true,
        FleetAdministratorsCanView = true,
        FleetMembersCanView = false
    };

    foreach (var viewer in new[]
             {
                 (IsAdmin: false, IsSpecified: false),
                 (IsAdmin: false, IsSpecified: true),
                 (IsAdmin: true, IsSpecified: false),
                 (IsAdmin: true, IsSpecified: true)
             })
    {
        var legacy = PlayerSharedStateAudiencePolicy.Resolve(
            legacyPolicy,
            new PlayerSharedStateViewerFacts(
                IsFleetMember: true,
                IsFleetPrivacyAdmin: viewer.IsAdmin,
                IsSpecifiedFleetMember: viewer.IsSpecified));
        var migrated = PlayerSharedStateAudiencePolicy.Resolve(
            migratedPolicy,
            new PlayerSharedStateViewerFacts(
                IsFleetMember: true,
                IsFleetPrivacyAdmin: viewer.IsAdmin,
                IsSelectedFleetVisibilityGroupMember: viewer.IsSpecified));

        AssertEqual(
            viewer.IsAdmin ? legacy : PlayerSharedStateFields.None,
            migrated,
            $"retired groups preserve only the independent admin audience: admin={viewer.IsAdmin}, specified={viewer.IsSpecified}");
    }
}

static void AudienceSummariesProjectTheRealPolicy()
{
    var policy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.PrivateScope,
        FleetFields: PlayerSharedStateFields.Presence |
                     PlayerSharedStateFields.Ship |
                     PlayerSharedStateFields.SharedEvents,
        RoomScope: PlayerSharedStateVisibility.PrivateScope,
        RoomFields: PlayerSharedStateFields.Location |
                    PlayerSharedStateFields.Server,
        FriendsCanViewPresence: true,
        UsesFleetAudienceSources: true,
        FleetAdministratorsCanView: true,
        FleetMembersCanView: false,
        UsesRoomAudienceSources: true,
        RoomMembersCanView: false);

    var projection = PlayerSharedStateAudienceProjectionPolicy.Project(
        policy,
        hasSelectedFleetGroups: false,
        hasSelectedRoomGroups: true);

    AssertEqual(
        PlayerSharedStateFields.Presence | PlayerSharedStateFields.Ship,
        projection.FleetAdministrators.StatusFields,
        "the administrator summary is the real fleet policy with event delivery removed");
    AssertEqual(true, projection.FleetAdministrators.ReceivesSharedEvents,
        "event delivery remains available as its own projected fact");
    AssertEqual(PlayerSharedStateFields.None, projection.FleetMembers.StatusFields,
        "an ordinary fleet member is not described as visible when only administrators are selected");
    AssertEqual(
        PlayerSharedStateFields.None,
        projection.SelectedRoomGroupMembers.StatusFields,
        "retired room groups are not advertised as an active audience");
    AssertEqual(PlayerSharedStateFields.None, projection.RoomMembers.StatusFields,
        "unselected same-room members remain closed");
    AssertEqual(
        PlayerSharedStateFields.Presence,
        projection.AcceptedFriends.StatusFields,
        "the online-only friend grant is represented by the same authoritative policy");

    var directAdministrator = PlayerSharedStateAudiencePolicy.Resolve(
        policy,
        new PlayerSharedStateViewerFacts(IsFleetMember: true, IsFleetPrivacyAdmin: true));
    AssertEqual(directAdministrator, projection.FleetAdministrators.VisibleFields,
        "the typed projection cannot drift from PlayerSharedStateAudiencePolicy.Resolve");
}

static void GameIdVisibilityRequiresADistinctCallsign()
{
    var legacy = GameIdVisibilityPolicy.Normalize(
        callsign: "Aegis",
        gameId: "pilot_alpha",
        storedLocations: null);
    AssertEqual(GameIdVisibilityLocations.All, legacy.Locations,
        "legacy accounts keep every existing game-ID display surface enabled");
    AssertEqual(true, legacy.CanConfigure,
        "a distinct callsign allows the publisher to configure game-ID display");

    var selected = GameIdVisibilityPolicy.Normalize(
        callsign: "Aegis",
        gameId: "pilot_alpha",
        storedLocations: GameIdVisibilityLocations.Fleet | GameIdVisibilityLocations.Friends);
    AssertEqual(true, GameIdVisibilityPolicy.ShouldShow(selected, GameIdVisibilityLocations.Fleet),
        "fleet display follows the selected surface");
    AssertEqual(false, GameIdVisibilityPolicy.ShouldShow(selected, GameIdVisibilityLocations.PartyRoom),
        "room display remains closed when not selected");
    AssertEqual(true, GameIdVisibilityPolicy.ShouldShow(selected, GameIdVisibilityLocations.Friends),
        "friend display follows the selected surface");
    AssertEqual(false, GameIdVisibilityPolicy.ShouldShow(selected, GameIdVisibilityLocations.PersonalProfile),
        "public profile display remains closed when not selected");

    foreach (var unavailableCallsign in new string?[] { null, "", "pilot_alpha", " PILOT_ALPHA " })
    {
        var locked = GameIdVisibilityPolicy.Normalize(
            unavailableCallsign,
            "pilot_alpha",
            GameIdVisibilityLocations.None);
        AssertEqual(GameIdVisibilityLocations.All, locked.Locations,
            "without a distinct callsign every game-ID surface stays enabled");
        AssertEqual(false, locked.CanConfigure,
            "without a distinct callsign the setting is locked");
    }

    var unknownOnly = GameIdVisibilityPolicy.Normalize(
        "Aegis",
        "pilot_alpha",
        (GameIdVisibilityLocations)128);
    AssertEqual(GameIdVisibilityLocations.None, unknownOnly.Locations,
        "unknown stored bits do not silently broaden game-ID disclosure");
}

static void SelfAndFriendSharedStateBehaviorStaysCompatible()
{
    var privatePolicy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.PrivateScope,
        FleetFields: PlayerSharedStateFields.None,
        RoomScope: null,
        RoomFields: null,
        FriendsCanViewPresence: true);

    AssertEqual(
        PlayerSharedStateFields.All,
        PlayerSharedStateAudiencePolicy.Resolve(
            privatePolicy,
            new PlayerSharedStateViewerFacts(IsSelf: true)),
        "self keeps the complete publisher snapshot");
    AssertEqual(
        PlayerSharedStateFields.Presence,
        PlayerSharedStateAudiencePolicy.Resolve(
            privatePolicy,
            new PlayerSharedStateViewerFacts(IsAcceptedFriend: true)),
        "the accepted-friend grant exposes online presence without fleet or room state");
    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            privatePolicy with { FriendsCanViewPresence = false },
            new PlayerSharedStateViewerFacts(IsAcceptedFriend: true)),
        "disabling the existing friend grant still removes it");
}

static void AcceptedFriendsReceivePresenceOnly()
{
    var policy = new PlayerSharedStatePublicationPolicy(
        FleetScope: PlayerSharedStateVisibility.PrivateScope,
        FleetFields: PlayerSharedStateFields.All,
        RoomScope: PlayerSharedStateAudiencePolicy.RoomMembersScope,
        RoomFields: PlayerSharedStateFields.All,
        FriendsCanViewPresence: true,
        PersonalHangarSharedWithFleet: true);
    var friend = new PlayerSharedStateViewerFacts(IsAcceptedFriend: true);

    AssertEqual(
        PlayerSharedStateFields.Presence,
        PlayerSharedStateAudiencePolicy.Resolve(policy, friend),
        "the friend preference grants online presence without ship location server event or hangar fields");
    AssertEqual(
        PlayerSharedStateFields.Presence,
        PlayerSharedStateAudienceProjectionPolicy.Project(policy).AcceptedFriends.StatusFields,
        "the user-facing summary projects the same presence-only friend grant");
    AssertEqual(
        PlayerSharedStateFields.None,
        PlayerSharedStateAudiencePolicy.Resolve(
            policy with { FriendsCanViewPresence = false },
            friend),
        "turning off friend presence removes the only friend field grant");
}

static void SharedStateFieldCatalogStaysClosed()
{
    AssertEqual(
        "None,Presence,Ship,Location,Server,SharedEvents,PersonalHangar,All",
        string.Join(',', Enum.GetNames<PlayerSharedStateFields>()),
        "the field-mask catalog changes only with an explicit guard update");

    var unknownBit = (PlayerSharedStateFields)(1 << 12);
    var fields = PlayerSharedStateAudiencePolicy.Resolve(
        new PlayerSharedStatePublicationPolicy(
            FleetScope: PlayerSharedStateVisibility.FleetScope,
            FleetFields: unknownBit,
            RoomScope: null,
            RoomFields: null,
            FriendsCanViewPresence: false),
        new PlayerSharedStateViewerFacts(IsFleetMember: true));
    AssertEqual(
        PlayerSharedStateFields.None,
        fields,
        "an unrecognized future field bit cannot become visible by default");
}

static void MissingVisibilityScopePreservesFleetDefault()
{
    AssertEqual(
        PlayerSharedStateVisibility.FleetScope,
        PlayerSharedStateVisibility.NormalizeScope(null),
        "a missing legacy scope keeps the product default");
    AssertEqual(
        PlayerSharedStateVisibility.FleetScope,
        PlayerSharedStateVisibility.NormalizeScope("  \t"),
        "a blank legacy scope keeps the product default");
}

static void KnownVisibilityScopesPreserveTheirPolicies()
{
    (string Input, string Expected)[] cases =
    [
        ("Private", PlayerSharedStateVisibility.PrivateScope),
        ("AdminOnly", PlayerSharedStateVisibility.AdminOnlyScope),
        ("SpecifiedMembers", PlayerSharedStateVisibility.SpecifiedMembersScope),
        ("Fleet", PlayerSharedStateVisibility.FleetScope)
    ];

    foreach (var (input, expected) in cases)
    {
        AssertEqual(expected, PlayerSharedStateVisibility.NormalizeScope(input), $"known scope {input}");
    }
}

static void ChatHistoryPagerLoadsNewestThenOlderPages()
{
    var messages = Enumerable.Range(1, 120).Select(sequence => (long)sequence).ToArray();
    var newest = SequenceHistoryPager.Page(messages, sequence => sequence, limit: 50);
    AssertEqual(50, newest.Items.Length, "newest page size");
    AssertEqual(71L, newest.Items[0], "newest page starts at sequence 71");
    AssertEqual(120L, newest.LatestSequence, "latest sequence");
    AssertEqual(true, newest.HasOlder, "newest page exposes older history");

    var older = SequenceHistoryPager.Page(messages, sequence => sequence, beforeSequence: newest.OldestSequence, limit: 50);
    AssertEqual(50, older.Items.Length, "older page size");
    AssertEqual(21L, older.Items[0], "older page starts at sequence 21");
    AssertEqual(70L, older.Items[^1], "older page ends immediately before the visible page");
    AssertEqual(true, older.HasOlder, "second page still exposes oldest history");

    var oldest = SequenceHistoryPager.Page(messages, sequence => sequence, beforeSequence: older.OldestSequence, limit: 50);
    AssertEqual(20, oldest.Items.Length, "oldest partial page size");
    AssertEqual(1L, oldest.Items[0], "history reaches first message");
    AssertEqual(false, oldest.HasOlder, "history endpoint is explicit");
}

static void ChatHistoryPagerSeparatesLiveMessagesFromOlderHistory()
{
    var messages = Enumerable.Range(1, 260).Select(sequence => (long)sequence).ToArray();
    var live = SequenceHistoryPager.Page(messages, sequence => sequence, afterSequence: 200, limit: 50);
    AssertEqual(50, live.Items.Length, "live page respects limit");
    AssertEqual(201L, live.Items[0], "live page begins after cursor");
    AssertEqual(250L, live.Items[^1], "live page remains incremental");

    var next = SequenceHistoryPager.Page(messages, sequence => sequence, afterSequence: live.Items[^1], limit: 50);
    AssertEqual(10, next.Items.Length, "remaining live page size");
    AssertEqual(260L, next.Items[^1], "live paging reaches newest message");
}

static RegexLogEventParser NewParserWithLocalPlayer()
{
    var parser = new RegexLogEventParser();
    parser.TryParse("""<2026-07-15T04:50:00.000Z> nickname="pilot_alpha" playerGEID=204721330404""");
    return parser;
}

static List<FleetEvent> ParseLines(RegexLogEventParser parser, IEnumerable<string> lines)
{
    var events = new List<FleetEvent>();
    foreach (var line in lines)
    {
        var fleetEvent = parser.TryParse(line);
        if (fleetEvent is not null)
        {
            events.Add(fleetEvent);
        }
    }

    return events;
}

static IEnumerable<string> DeathCycleLines(
    string deathClock,
    string oldParentId,
    string newParentId,
    string unbindClock,
    string bindClock,
    string hapticClock,
    string medicalClock)
{
    yield return $"""<2026-07-15T{deathClock}Z> [Notice] <SHUDEvent_OnNotification> Added notification "请等待，本地急救人员正在赶来的路上。: " [4] to queue.""";
    yield return $"""<2026-07-15T{deathClock}Z> [Notice] <UpdateNotificationItem> Notification "请等待，本地急救人员正在赶来的路上。: " [4], Action: RemoveIgnore""";
    yield return $"""<2026-07-15T{unbindClock}Z> [Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 1 playerGEID=204721330404 sessionId="session" entityId=204721330404, className="Player", classCrc=2961494058, parentEntityId={oldParentId}""";
    yield return $"""<2026-07-15T{bindClock}Z> [Notice] <Recv Bind Batch Add Player> Bind Batch Add received for player in batch 2 playerGEID=204721330404 sessionId="session" entityId=204721330404, className="Player", classCrc=2961494058, parentEntityId={newParentId}""";
    yield return $"""<2026-07-15T{hapticClock}Z> [Notice] <Initializing Haptic> Initializing haptic component of local player""";
    yield return $"""<2026-07-15T{hapticClock}Z> [Notice] <AttachmentReceived> Player[pilot_alpha] Attachment[body_01, body_01, 1] Status[persistent] Port[Body_ItemPort]""";
    yield return $"""<2026-07-15T{hapticClock}Z> [Notice] <Update Inventory Location> Player [pilot_alpha] is changing location. Landing [0] -> [3170699229]. Location [0] -> [2065796676]. Pending [0]""";
    yield return MedicalBedLine($"2026-07-15T{medicalClock}Z");
}

static string MedicalBedLine(string timestamp)
{
    return $"""<{timestamp}> [Notice] <SHUDEvent_OnNotification> Added notification "医疗床: 医疗床恢复了你的健康，重置了你的血药浓度。" [12] to queue.""";
}

static FleetPlayer SinglePlayer(FleetState state)
{
    return state.Players.Single();
}

static void AssertEqual<T>(T expected, T actual, string label)
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
    {
        throw new InvalidOperationException($"{label}: expected {expected}, got {actual}");
    }
}
