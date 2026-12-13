using System.Net;
using System.Net.Http.Json;
using System.Reflection;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string ActivityPath = "/api/organizations/activities";
    private const string CommunityPermissionsPath = ActivityPath + "/community-permissions";
    private const string ActivityNotificationReadPath = ActivityPath + "/notifications/read";
    private const string CommunityCode = "Fixture+Community";
    private const string Read = "organizationActivities.read";
    private const string Scope = "organizationActivities.setScope";
    private const string ReadPermissions = "communities.readActivityPermissions";
    private const string SavePermissions = "communities.saveActivityPermissions";
    private const string Invalidation = "organizationActivities.invalidated";
    private const string VersionHeader = "X-StarBridge-Activities-Version";
    private const string HostReady = "host.ready";
    private const string HostInstance = "fixture-host";
    private const string FixtureBearer = "synthetic-activity-session";
    private static readonly Uri Origin = new("https://relay.example.test");
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    internal static (string Name, Func<Task> Test)[] Cases { get; } =
    [
        (nameof(ReadActivityEnvelopeAndErrorsAsync), ReadActivityEnvelopeAndErrorsAsync),
        (nameof(DiscardResponsesAfterOwnerScopeOrHostChangesAsync), DiscardResponsesAfterOwnerScopeOrHostChangesAsync),
        (nameof(RejectScopeReuseAcrossAccountsAndGenerationsAsync), RejectScopeReuseAcrossAccountsAndGenerationsAsync),
        (nameof(RejectActivityResponseAfterDispatchBeforePipeSendAsync), RejectActivityResponseAfterDispatchBeforePipeSendAsync),
        (nameof(RealtimeConnectionPreservesLegacyCursorsAndInvalidatesScopeAsync), RealtimeConnectionPreservesLegacyCursorsAndInvalidatesScopeAsync),
        (nameof(OfficialFleetGovernanceCompatibilityAsync), OfficialFleetGovernanceCompatibilityAsync),
        (nameof(DefaultRankReadPreservesFlutter073RowsAsync), DefaultRankReadPreservesFlutter073RowsAsync),
        (nameof(CommunityPermissionsRoundTripAndErrorsAsync), CommunityPermissionsRoundTripAndErrorsAsync),
        (nameof(RolledBackRelayNeverReceivesProfileWriteAsync), RolledBackRelayNeverReceivesProfileWriteAsync),
        (nameof(CommunityPermissionWriteOutcomeUnknownIsNeverRetriedAsync), CommunityPermissionWriteOutcomeUnknownIsNeverRetriedAsync),
        (nameof(InboxPreservesActivityTargetAndReadKeyAsync), InboxPreservesActivityTargetAndReadKeyAsync),
        (nameof(ClosedInboxMatches073WithoutActivityLockAsync), ClosedInboxMatches073WithoutActivityLockAsync),
        (nameof(InboxFallsBackToOrdinaryBeforeWritingRevokedProjectionAsync), InboxFallsBackToOrdinaryBeforeWritingRevokedProjectionAsync),
        (nameof(MixedInboxReadKeepsOrdinaryConfirmationDuringRollbackAsync), MixedInboxReadKeepsOrdinaryConfirmationDuringRollbackAsync),
        (nameof(MixedInboxReadConfirmsRelayAndScmDuringActivitiesRollbackAsync), MixedInboxReadConfirmsRelayAndScmDuringActivitiesRollbackAsync),
        (nameof(MixedInboxReadConfirmsRelayAndScmDuringActivitiesClosureAsync), MixedInboxReadConfirmsRelayAndScmDuringActivitiesClosureAsync),
        (nameof(Build128Fix3MixedInboxReturnsPartialConfirmationsAsync), Build128Fix3MixedInboxReturnsPartialConfirmationsAsync),
        (nameof(Build128Fix3ShortActivityReceiptAsync), Build128Fix3ShortActivityReceiptAsync),
        (nameof(LateActivityMarkReadAvailabilitySurvivesReconnectAsync), LateActivityMarkReadAvailabilitySurvivesReconnectAsync),
        (nameof(MarkInboxReadKeepsOrdinaryReferencesDuringDetachAsync), MarkInboxReadKeepsOrdinaryReferencesDuringDetachAsync),
        (nameof(PollWritesUseDedicatedRoutesAndRefreshOnceAsync), PollWritesUseDedicatedRoutesAndRefreshOnceAsync),
        (nameof(PollWriteFailuresPreserveOperationAndNeverReplayAsync), PollWriteFailuresPreserveOperationAndNeverReplayAsync),
        (nameof(PollWritesDiscardRetiredScopeAccountAndConnectionAsync), PollWritesDiscardRetiredScopeAccountAndConnectionAsync),
        (nameof(PollHistoryUsesCurrentOrganizationAsync), PollHistoryUsesCurrentOrganizationAsync),
        (nameof(CommunityPermissionPagesReadBackConflictsAsync), CommunityPermissionPagesReadBackConflictsAsync),
        (nameof(ActivityNotificationResolvesPollAndVisibilityAsync), ActivityNotificationResolvesPollAndVisibilityAsync),
        (nameof(ReminderSessionBatchesConfirmsAndPersistsAsync), ReminderSessionBatchesConfirmsAndPersistsAsync),
        (nameof(ReminderDefaultsToEnabledAndRetiresOnAccountChangeAsync), ReminderDefaultsToEnabledAndRetiresOnAccountChangeAsync),
        (nameof(ReminderReadBudgetSurvivesReconnectAsync), ReminderReadBudgetSurvivesReconnectAsync),
        (nameof(ReminderConfirmationCannotCrossDeadlineAsync), ReminderConfirmationCannotCrossDeadlineAsync),
        (nameof(ReminderAuthorityRevokesOnActivityClosureAsync), ReminderAuthorityRevokesOnActivityClosureAsync),
        (nameof(ReminderAuthorityRevokesOnAccountDeletionAsync), ReminderAuthorityRevokesOnAccountDeletionAsync),
        (nameof(ReminderAuthorityRevokesOnOrganizationExitAsync), ReminderAuthorityRevokesOnOrganizationExitAsync),
        (nameof(ClosedActivitiesSuppressFlutterRetryAndRealtimeRefreshAsync), ClosedActivitiesSuppressFlutterRetryAndRealtimeRefreshAsync),
        (nameof(RealtimeHandshakeFinishesStartedActivityFrameAsync), RealtimeHandshakeFinishesStartedActivityFrameAsync),
        (nameof(PendingActivityRegistrationDoesNotBlockRealtimeHandshakeAsync), PendingActivityRegistrationDoesNotBlockRealtimeHandshakeAsync),
        (nameof(ReconnectedActivityEntrypointsRespectAuthorityAsync), ReconnectedActivityEntrypointsRespectAuthorityAsync),
        (nameof(LateUnauthorizedAfterReconnectBlocksActivityRequestsAsync), LateUnauthorizedAfterReconnectBlocksActivityRequestsAsync),
        (nameof(ManagementAndInboxDenialsKeepActivityAuthorityAsync), ManagementAndInboxDenialsKeepActivityAuthorityAsync),
        (nameof(RevocationSuppressesPermissionsConflictReadBackAsync), RevocationSuppressesPermissionsConflictReadBackAsync),
        (nameof(RejectActivityHttpProjectionAfterRevocationAsync), RejectActivityHttpProjectionAfterRevocationAsync),
        (nameof(RejectSelectedActivityProjectionAfterRevocationAsync), RejectSelectedActivityProjectionAfterRevocationAsync),
        (nameof(LegacyRealtimeWaitMatches073WithActivitiesOpenAsync), LegacyRealtimeWaitMatches073WithActivitiesOpenAsync),
        (nameof(LegacyRealtimeWaitMatches073WithActivitiesClosedAsync), LegacyRealtimeWaitMatches073WithActivitiesClosedAsync),
        (nameof(LegacyRealtimeWaitMatches073WithoutActivityCallbackAsync), LegacyRealtimeWaitMatches073WithoutActivityCallbackAsync),
        (nameof(FinishStartedActivityResponseDuringTransportAsync), FinishStartedActivityResponseDuringTransportAsync),
        (nameof(PollDisconnectDoesNotReplayAsync), PollDisconnectDoesNotReplayAsync),
        (nameof(CommunityPermissionFullSaveReadsBackFailuresAsync), CommunityPermissionFullSaveReadsBackFailuresAsync),
        (nameof(ColdInboxRequestMatches073Async), ColdInboxRequestMatches073Async),
        (nameof(SessionRetirementDetachesActivitiesAsync), SessionRetirementDetachesActivitiesAsync),
        (nameof(AccountReplacementDetachesActivitiesAsync), AccountReplacementDetachesActivitiesAsync),
        (nameof(UnauthorizedDetachesActivitiesAsync), UnauthorizedDetachesActivitiesAsync),
        (nameof(UnsupportedDetachesActivitiesAsync), UnsupportedDetachesActivitiesAsync),
        (nameof(ConfirmedClosureDetachesActivitiesAsync), ConfirmedClosureDetachesActivitiesAsync),
        (nameof(LateColdAvailabilityCancelsReplacementScopeAsync), LateColdAvailabilityCancelsReplacementScopeAsync),
        (nameof(UnsupportedAvailabilityIsScopedToAccountSessionAsync), UnsupportedAvailabilityIsScopedToAccountSessionAsync),
        (nameof(LateColdAvailabilityCannotDetachNewOwnerAsync), LateColdAvailabilityCannotDetachNewOwnerAsync),
        (nameof(AccountReplacementFencesFirstAttachmentAsync), AccountReplacementFencesFirstAttachmentAsync),
        (nameof(ActivityFrameCompletesAfterHeaderAndDetachAsync), ActivityFrameCompletesAfterHeaderAndDetachAsync),
        (nameof(ColdScopeReceiptDrainsOnSessionRetirementAsync), ColdScopeReceiptDrainsOnSessionRetirementAsync),
        (nameof(BlockedActivityWriteUsesOrdinaryConnectionCancellationAsync), BlockedActivityWriteUsesOrdinaryConnectionCancellationAsync),
        (nameof(ActivityReadsKeepTheirOwnCancellationCapacityAsync), ActivityReadsKeepTheirOwnCancellationCapacityAsync),
        (nameof(EventMainReadValidatesRowsAndForwardsFeaturesAsync), EventMainReadValidatesRowsAndForwardsFeaturesAsync),
        (nameof(EventWritesForwardCommandsAndRefreshOnceAsync), EventWritesForwardCommandsAndRefreshOnceAsync),
        (nameof(EventWriteFailuresKeepOperationAndRejectLooseCommandsAsync), EventWriteFailuresKeepOperationAndRejectLooseCommandsAsync),
        (nameof(EventPagesShareReadBudgetAndScopeAsync), EventPagesShareReadBudgetAndScopeAsync),
        (nameof(EventPageNotFoundIsNotEventsUnavailableAsync), EventPageNotFoundIsNotEventsUnavailableAsync),
        (nameof(EventWritesAndPagesDiscardRetiredOwnersAsync), EventWritesAndPagesDiscardRetiredOwnersAsync),
        (nameof(EventRemindersFollowSignupAndGlobalSwitchAsync), EventRemindersFollowSignupAndGlobalSwitchAsync),
        (nameof(EventReminderSwitchComesFromNotificationSettingsAsync), EventReminderSwitchComesFromNotificationSettingsAsync),
        (nameof(EventNotificationsProjectAndResolveHistoryAsync), EventNotificationsProjectAndResolveHistoryAsync),
        (nameof(FailedSettingsSaveRestoresEventReminderFileAsync), FailedSettingsSaveRestoresEventReminderFileAsync),
        (nameof(EventReminderSettingsAndPresentationDoNotDeadlockAsync), EventReminderSettingsAndPresentationDoNotDeadlockAsync),
        (nameof(EventReminderReschedulesAfterDueReadAsync), EventReminderReschedulesAfterDueReadAsync),
        (nameof(QueuedEventReminderRejectsChangedStartAsync), QueuedEventReminderRejectsChangedStartAsync),
        (nameof(ReenabledEventReminderRunsWithoutAnotherClientReadAsync), ReenabledEventReminderRunsWithoutAnotherClientReadAsync),
        (nameof(OlderActivityReadCannotReplaceGoingPageRowAsync), OlderActivityReadCannotReplaceGoingPageRowAsync),
        (nameof(CaptureActivitiesRollbackRequestsAsync), async () => { _ = await CaptureActivitiesRollbackRequestsAsync(); }),
        (nameof(NativeActivityRoutesAsync), NativeActivityRoutesAsync),
        (nameof(NativeCommunityPermissionsUnsupportedAsync), NativeCommunityPermissionsUnsupportedAsync),
        (nameof(NativeActivityEventPagesAsync), NativeActivityEventPagesAsync),
        (nameof(NativeActivityInboxFactsAsync), NativeActivityInboxFactsAsync),
        (nameof(NativePermissionReadBackFailuresAsync), NativePermissionReadBackFailuresAsync),
        (nameof(AnnouncementDaysReadAsync), AnnouncementDaysReadAsync),
        (nameof(AnnouncementDaysUnknownOrganizationFieldsAsync), AnnouncementDaysUnknownOrganizationFieldsAsync),
        (nameof(AnnouncementDaysCapabilitiesAsync), AnnouncementDaysCapabilitiesAsync),
        (nameof(OfficialFleetAnnouncementManagementClientTests.AnnouncementDaysWritesAsync),
            OfficialFleetAnnouncementManagementClientTests.AnnouncementDaysWritesAsync),
        .. NativeNoticeReadCases(),
        .. ReadCoalesceCases()
    ];

    internal static async Task<int> RunAsync()
    {
        var failures = 0;
        foreach (var (name, test) in Cases)
        {
            try { await test(); Console.WriteLine("PASS " + name); }
            catch (Exception error) { failures++; Console.WriteLine($"FAIL {name}: {error}"); }
        }
        Console.WriteLine($"SUMMARY Host activities groups: passed={Cases.Length - failures}, failed={failures}, total={Cases.Length}");
        return failures == 0 ? 0 : 1;
    }

    private static async Task ReadActivityEnvelopeAndErrorsAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.OpenAsync();
        var calls = 0;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            Check(request.Content is null, "activity GET has no request body");
            calls++;
            return Response(Activities(complete: calls == 1));
        };
        foreach (var complete in new[] { true, false })
        {
            var result = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            Check(result.GetProperty("complete").GetBoolean() == complete, "pass through the completeness flag");
            var rows = result.GetProperty("organizations");
            Check(rows.GetArrayLength() == 2 && rows[0].GetProperty("scopeType").GetString() == "OFFICIAL_FLEET" &&
                rows[1].GetProperty("scopeType").GetString() == "COMMUNITY" &&
                rows[0].GetProperty("scopeId").GetString() == rows[1].GetProperty("scopeId").GetString(),
                "pass through both scope namespaces even when their ids match");
        }
        var failures = new (HttpStatusCode Status, string? RelayCode, string BridgeCode)[]
        {
            (HttpStatusCode.NotFound, null, "activities.upgradeRequired"),
            (HttpStatusCode.ServiceUnavailable, "ACTIVITIES_UNAVAILABLE", "activities.unavailable"),
            (HttpStatusCode.Unauthorized, "ACTIVITIES_UNAUTHENTICATED", "activities.unauthenticated"),
            (HttpStatusCode.Forbidden, "ACTIVITIES_SCOPE_REQUIRED", "activities.scopeRequired"),
            (HttpStatusCode.BadRequest, "ACTIVITIES_INVALID_REQUEST", "activities.invalidRequest")
        };
        foreach (var (status, relayCode, bridgeCode) in failures)
        {
            using var failed = new Fixture();
            failed.Wire.Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                calls++;
                return Response(relayCode is null ? null : new { code = relayCode, error = "fixture" }, status);
            };
            scopeRef = await failed.OpenAsync();
            Error(await failed.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), bridgeCode);
        }
        Check(calls == 7, "each read calls the relay, and later failures never fall back to a successful payload");
    }

    private static async Task DiscardResponsesAfterOwnerScopeOrHostChangesAsync()
    {
        foreach (var (name, transition, code) in new (string, Func<Fixture, string, Task>, string)[]
        {
            ("account", (f, _) => { f.ChangeAccount(); return Task.CompletedTask; }, BridgeErrorCodes.StaleGeneration),
            ("organization", async (f, oldRef) =>
            {
                var otherRef = await f.OpenAsync("OFFICIAL_FLEET", CommunityCode);
                Error(await f.DispatchAsync(Scope, new { schemaVersion = 1, scopeRef = oldRef }), "activities.staleScope");
                Check(otherRef != oldRef, "the same id in another namespace has a new scope");
            }, "activities.staleScope"),
            ("page", async (f, scopeRef) => Check(Ok(await f.DispatchAsync(Scope, new { schemaVersion = 1, scopeRef }))
                .GetProperty("closed").GetBoolean(), "close completes while network is held"), "activities.staleScope"),
            ("host", (f, _) => { f.Host.Dispose(); return Task.CompletedTask; }, BridgeErrorCodes.StaleGeneration)
        })
        foreach (var requestName in new[] { Read, ReadPermissions, SavePermissions })
        {
            using var fixture = new Fixture();
            var scopeRef = requestName == Read ? await fixture.OpenAsync() : await fixture.AttachAsync();
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            fixture.Wire.Send = (_, _) => { entered.TrySetResult(); return release.Task; };
            var request = requestName == SavePermissions
                ? (object)new { schemaVersion = 1, scopeRef, activityPermissions = Edit("revision", "fingerprint") }
                : new { schemaVersion = 1, scopeRef };
            var pending = fixture.DispatchAsync(requestName, request);
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            try { await transition(fixture, scopeRef).WaitAsync(TimeSpan.FromSeconds(5)); }
            finally
            {
                // The result must be stale regardless of its shape, success, or failure.
                release.SetResult(requestName == Read ? Response(Activities(true)) : requestName == ReadPermissions
                    ? Response(Projection("revision", "fingerprint"))
                    : Response(new { code = "ACTIVITY_PERMISSIONS_CONFLICT" }, HttpStatusCode.Conflict));
            }
            Error(await pending.WaitAsync(TimeSpan.FromSeconds(5)), code, name + "/" + requestName);
        }
    }

    private static async Task CommunityPermissionsRoundTripAndErrorsAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        const string revision = " revision/V1 ";
        const string fingerprint = " fixture:+/opaque== ";
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity");
            Check(request.Content is null, "community editor GET has no request body");
            return Response(Projection(revision, fingerprint));
        };
        var page = Ok(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }));
        Check(page.GetProperty("revision").GetString() == revision && page.GetProperty("fingerprint").GetString() == fingerprint,
            "read passes opaque values without normalization");
        var intent = new { schemaVersion = 1, scopeRef, activityPermissions =
            Edit(page.GetProperty("revision").GetString()!, page.GetProperty("fingerprint").GetString()!) };
        var postCalls = 0;
        async Task VerifyPost(HttpRequestMessage request)
        {
            ExpectRequest(request, HttpMethod.Post, CommunityPermissionsPath);
            using var data = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            var body = data.RootElement;
            Check(body.EnumerateObject().Count() == 2 && body.GetProperty("fleetCode").GetString() == CommunityCode,
                "local scope reference stays off the relay wire");
            var edit = body.GetProperty("activityPermissions");
            Check(edit.EnumerateObject().Count() == 4 && edit.GetProperty("expectedRevision").GetString() == revision &&
                edit.GetProperty("expectedFingerprint").GetString() == fingerprint &&
                edit.GetProperty("roleKeys")[0].GetString() == "custom_example" &&
                edit.GetProperty("memberOverrides")[0].GetProperty("memberId").GetString() == "account:fixture" &&
                !edit.GetProperty("memberOverrides")[0].GetProperty("allowed").GetBoolean(), "write preserves the edited fields");
            postCalls++;
        }
        fixture.Wire.Send = async (request, _) =>
        {
            await VerifyPost(request);
            return Response(Projection("new revision", "new fingerprint"));
        };
        var saved = Ok(await fixture.DispatchAsync(SavePermissions, intent));
        Check(saved.GetProperty("revision").GetString() == "new revision" && saved.GetProperty("fingerprint").GetString() == "new fingerprint",
            "successful save returns fresh concurrency fields");
        foreach (var (status, relayCode, bridgeCode) in new (HttpStatusCode, string?, string)[]
        {
            (HttpStatusCode.Conflict, "ACTIVITY_PERMISSIONS_CONFLICT", "ACTIVITY_PERMISSIONS_CONFLICT"),
            (HttpStatusCode.Conflict, "AMBIGUOUS", "AMBIGUOUS"),
            (HttpStatusCode.BadRequest, "ACTIVITY_ROLE_NOT_EDITABLE", "ACTIVITY_ROLE_NOT_EDITABLE"),
            (HttpStatusCode.Forbidden, null, "communities.notAllowed")
        })
        {
            fixture.Wire.Send = async (request, _) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                    return Response(Projection("after conflict", "current fingerprint"));
                }
                await VerifyPost(request);
                return Response(relayCode is null ? null : new { code = relayCode }, status);
            };
            var failedSave = await fixture.DispatchAsync(SavePermissions, intent);
            if (status == HttpStatusCode.Conflict)
            {
                // A conflicting save keeps its code and carries one read-back of the same scope (W4 R1 P2).
                Check(failedSave.Status == BridgeResponseStatuses.Error && failedSave.Error?.Code == bridgeCode &&
                    failedSave.Payload.GetProperty("activityPermissions").GetProperty("revision").GetString() == "after conflict",
                    $"{bridgeCode}: conflicting save keeps its code and returns the read-back");
            }
            else Error(failedSave, bridgeCode);
            fixture.Wire.Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                return Response(relayCode is null ? null : new { code = relayCode }, status);
            };
            Error(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }), bridgeCode);
        }
        Check(postCalls == 5, "no error retries a write");
    }

    private static async Task InboxPreservesActivityTargetAndReadKeyAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        await fixture.AttachAsync();
        const string id = "activity:opaque-relay-read-id";
        const string entity = "COMMUNITY:some:opaque-id";
        var time = DateTimeOffset.UnixEpoch.AddDays(1);
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications");
            return Response(new NotificationInboxContract(
                [new(id, "activities", "normal", "Synthetic title", "Synthetic body", time, null,
                    "Open", "organization_activities", entity, "organization_activity", PollId)], 1, 0, time));
        };
        async Task<JsonElement> ReadInbox() => Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 }))
            .GetProperty("items")[0];
        var first = await ReadInbox();
        var next = await ReadInbox();
        var reference = next.GetProperty("reference").GetString();
        Check(next.GetProperty("category").GetString() == "activities" &&
            next.GetProperty("actionTarget").GetString() == "organization_activities" &&
            next.GetProperty("actionEntityId").GetString() == entity &&
            next.GetProperty("pollId").GetString() == PollId && reference != id &&
            first.GetProperty("reference").GetString() != reference &&
            first.GetProperty("eventKey").GetString() == next.GetProperty("eventKey").GetString(),
            "activity navigation survives, while references and deduplication keep their existing behavior");
        var calls = 0;
        fixture.Wire.Send = async (request, _) =>
        {
            ExpectRequest(request, HttpMethod.Post, ActivityNotificationReadPath);
            using var data = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            Check(data.RootElement.GetProperty("notificationIds")[0].GetString() == id, "POST uses the original relay id");
            calls++;
            return Response(new NotificationReadResponseContract(1, time));
        };
        Check(Ok(await fixture.DispatchAsync("notificationInbox.markRead", new { schemaVersion = 1, references = new[] { reference } }))
            .GetProperty("confirmed").GetBoolean() && calls == 1, "one confirmed mark-read call");
    }

    private static object Activities(bool complete) => new
    {
        schemaVersion = 1, complete,
        organizations = new[] { "OFFICIAL_FLEET", "COMMUNITY" }.Select(scopeType => new
        {
            scopeType, scopeId = CommunityCode, viewerCapabilities = new { canCreatePoll = true, canCreateEvent = false },
            polls = Array.Empty<object>(), events = Array.Empty<object>()
        })
    };

    private static object Projection(string revision, string fingerprint) => new
    {
        schemaVersion = 1, code = CommunityCode, revision, fingerprint, roleKeys = new[] { "custom_example" },
        memberOverrides = new[] { new { memberId = "account:fixture", allowed = false } },
        editableRoleKeys = new[] { "custom_example" }, editableMemberIds = new[] { "account:fixture" }
    };

    private static object Edit(string revision, string fingerprint) => new
    {
        expectedRevision = revision, expectedFingerprint = fingerprint, roleKeys = new[] { "custom_example" },
        memberOverrides = new[] { new { memberId = "account:fixture", allowed = false } }
    };

    private static HttpResponseMessage Response(object? body, HttpStatusCode status = HttpStatusCode.OK) =>
        new(status) { Content = body is null ? null : JsonContent.Create(body, options: Json) };

    private static void ExpectRequest(HttpRequestMessage request, HttpMethod method, string path, bool activityVersion = true)
    {
        Check(request.Method == method && request.RequestUri!.PathAndQuery == path, $"expected {method} {path}");
        Check(request.Headers.Authorization is { Scheme: "Bearer", Parameter: FixtureBearer }, "uses the current SCM session");
        var versions = request.Headers.TryGetValues(VersionHeader, out var supplied) ? supplied.ToArray() : [];
        Check(activityVersion ? versions is ["1"] : versions.Length == 0, "single negotiated activity version");
    }

    private static JsonElement Ok(BridgeEnvelope response)
    {
        Check(response.Status == BridgeResponseStatuses.Ok, $"{response.Name} failed with {response.Error?.Code}");
        return response.Payload;
    }

    private static void Error(BridgeEnvelope response, string code, string? scenario = null)
    {
        Check(response.Status == BridgeResponseStatuses.Error && response.Error?.Code == code &&
            response.Payload.EnumerateObject().All(property =>
                // A budget refusal also tells the client when to try again; empty slots carry nothing.
                code == "activities.readBudgetExceeded" && property.Value.ValueKind == JsonValueKind.Null ||
                (property.NameEquals("connectionGeneration") || code == "activities.readBudgetExceeded" &&
                    (property.NameEquals("schemaVersion") || property.NameEquals("retryAfterSeconds"))) &&
                property.Value.ValueKind == JsonValueKind.Number), $"{scenario ?? response.Name}: expected {code} without business data, got {response.Error?.Code}");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private static void CheckHostReady(BridgeEnvelope response, long generation)
    {
        var payload = Ok(response);
        Check(response.Name == HostReady && response.SessionGeneration == generation &&
            payload.GetProperty("ready").GetBoolean() && payload.GetProperty("hostInstanceId").ValueEquals(HostInstance),
            "the same pipe returns the ordinary host.ready response for its current generation");
    }

    private sealed class Fixture : IDisposable
    {
        internal WireHandler Wire { get; } = new();
        internal ScmAccountBridgeHost Host { get; }
        internal AccountBridgeRuntime Runtime { get; }
        internal string DataRoot { get; }
        internal ManualReminderTime ActivityClock { get; } = new(PollTime);
        private readonly IDisposable _rootScope;
        private readonly OAuthPkceClient _oauth;
        private readonly bool _profileRead;
        private readonly string[]? _scmScopes;

        internal Fixture(bool profileRead = true, FriendsReader? friends = null,
            WireHandler? scmWire = null, string[]? scmScopes = null, bool nativeActivities = false)
        {
            _profileRead = profileRead;
            _scmScopes = scmScopes;
            DataRoot = Directory.CreateTempSubdirectory("cx-activity-fixture-").FullName;
            _rootScope = HostDataRoot.PushPreparedTestRoot(DataRoot);
            try
            {
                var options = new ScmOAuthOptions("synthetic", Origin, Origin, Origin, "fixture-client",
                    "fixture-api", "profile.read", "/oauth/callback");
                _oauth = new OAuthPkceClient(new ScmHttpClient(scmWire ?? new WireHandler()), new NoVault(), options);
                var profile = new ScmProfileCacheStore(DataRoot);
                Host = new(_oauth, profile, "synthetic", () => null,
                    initialSession: Session("fixture-owner", profileRead, scmScopes), initialGeneration: 1,
                    communities: new CommunityClient(Origin, Wire) { ActivityResourceBaseUri = nativeActivities ? NativeOrigin : null },
                    accountSafety: new AccountSafetyClient(Origin, Wire)
                        { ActivityResourceBaseUri = nativeActivities ? NativeOrigin : null }, friends: friends);
                Host.UseActivityClock(ActivityClock);
                Runtime = new AccountBridgeRuntime(Host);
            }
            catch
            {
                _rootScope.Dispose();
                Directory.Delete(DataRoot, recursive: true);
                throw;
            }
        }

        private static ScmOAuthSession Session(string subject, bool profileRead, string[]? scmScopes = null) =>
            new("synthetic", subject, "Fixture", FixtureBearer, DateTimeOffset.UtcNow.AddHours(1),
                scmScopes ?? (profileRead ? ["profile.read"] : []));

        internal async Task<BridgeEnvelope> DispatchAsync(string name, object body) =>
            (await Runtime.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"),
                Host.Generation, body, Host.CurrentContext))).Response;

        internal async Task<string> OpenAsync(string scopeType = "COMMUNITY", string scopeId = CommunityCode, bool openIntent = false) =>
            Ok(await DispatchAsync(Scope, openIntent
                ? (object)new { schemaVersion = 1, scopeType, scopeId, openIntent }
                : new { schemaVersion = 1, scopeType, scopeId })).GetProperty("scopeRef").GetString()!;

        internal async Task<string> AttachAsync(string scopeType = "COMMUNITY", string scopeId = CommunityCode)
        {
            var scopeRef = await OpenAsync(scopeType, scopeId);
            if (Host.HasAttachedActivities) return scopeRef;
            var send = Wire.Send;
            try
            {
                Wire.Reply = request =>
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    return Response(new
                    {
                        schemaVersion = 1, complete = true, organizations = new[]
                        {
                            new { scopeType, scopeId, viewerCapabilities = new { canCreatePoll = true, canCreateEvent = false },
                                polls = Array.Empty<object>(), events = Array.Empty<object>() }
                        }
                    });
                };
                Ok(await DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
                Check(Host.HasAttachedActivities, "an authorized first page attaches the activity module");
                ActivityClock.Advance(TimeSpan.FromMinutes(1));
                return scopeRef;
            }
            finally { Wire.Send = send; }
        }

        internal void RetireSession() => PublishFixtureSession(null, reauthorizationRequired: true);

        internal void ChangeAccount(string subject = "fixture-replacement") =>
            PublishFixtureSession(Session(subject, _profileRead, _scmScopes), reauthorizationRequired: false);

        private void PublishFixtureSession(ScmOAuthSession? session, bool reauthorizationRequired)
        {
            // Exercise the real publication fence without a login or transport.
            const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
            var deferred = typeof(ScmAccountBridgeHost).GetField("_businessStartupDeferred", flags)!;
            var prior = deferred.GetValue(Host);
            deferred.SetValue(Host, true); // Suppress background I/O during publication only.
            try
            {
                var gate = typeof(ScmAccountBridgeHost).GetField("_realtimeGate", flags)!.GetValue(Host)!;
                lock (gate)
                {
                    // A real owner change installs the OAuth session before publishing it to the host.
                    typeof(OAuthPkceClient).GetField("_currentSession", flags)!.SetValue(_oauth, session);
                    typeof(OAuthPkceClient).GetField("_sessionWasInstalled", flags)!.SetValue(_oauth, true);
                    typeof(ScmAccountBridgeHost).GetMethod("PublishSession", flags)!
                        .Invoke(Host, [session, reauthorizationRequired, null, false, null, null, null, null]);
                }
            }
            finally { deferred.SetValue(Host, prior); }
        }

        public void Dispose()
        {
            try { Runtime.Dispose(); }
            finally
            {
                _rootScope.Dispose();
                Directory.Delete(DataRoot, recursive: true);
            }
        }
    }

    private sealed class WireHandler : HttpMessageHandler
    {
        internal Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> Send { get; set; } =
            (_, _) => throw new InvalidOperationException("Unexpected synthetic request.");
        internal Func<HttpRequestMessage, HttpResponseMessage> Reply
        {
            set => Send = (request, _) => Task.FromResult(value(request));
        }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => Send(request, token);
    }

    private sealed class NoVault : ITokenVault
    {
        public void SaveRefreshToken(string account, string value) => throw new InvalidOperationException("No credential I/O.");
        public string? LoadRefreshToken(string account) => throw new InvalidOperationException("No credential I/O.");
        public string? LoadActiveAccountKey() => throw new InvalidOperationException("No credential I/O.");
        public void DeleteRefreshToken(string account) => throw new InvalidOperationException("No credential I/O.");
    }
}
