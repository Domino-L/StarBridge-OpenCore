using System.Net;
using System.Net.WebSockets;
using System.Text.Json;
using StarBridge.Core.Organizations;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Communities;

internal static partial class OrganizationActivitiesBridgeTests
{
    internal static async Task ExportActivitiesRollbackRequestsAsync(string path)
    {
        var samples = await CaptureActivitiesRollbackRequestsAsync();
        await File.WriteAllBytesAsync(path, JsonSerializer.SerializeToUtf8Bytes(samples,
            new JsonSerializerOptions(Json) { WriteIndented = true }));
        Console.WriteLine($"Exported {samples.Count} synthetic HostRuntime HTTP requests.");
    }

    private static async Task<List<RollbackRequest>> CaptureActivitiesRollbackRequestsAsync()
    {
        var samples = await CaptureMixedInboxRollbackAsync();
        var permissions = new
        {
            expectedRevision = "0", expectedFingerprint = "fixture-fingerprint",
            roleKeys = new[] { "custom_example" },
            memberOverrides = new[] { new { memberId = "account:fixture-allow", allowed = true },
                new { memberId = "account:fixture-deny", allowed = false } }
        };
        foreach (var write in new[] { false, true })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            fixture.Wire.Send = async (request, token) =>
            {
                ExpectRequest(request, write ? HttpMethod.Post : HttpMethod.Get,
                    write ? CommunityPermissionsPath : CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                samples.Add(await CaptureRequestAsync(request, write ? "community-permissions-write" : "community-permissions-read", token));
                return Response(null, HttpStatusCode.NotFound);
            };
            var body = write ? (object)new { schemaVersion = 1, scopeRef, memberOffset = 0, activityPermissions = permissions }
                : new { schemaVersion = 1, scopeRef };
            Error(await fixture.DispatchAsync(write ? SavePermissions : ReadPermissions, body), "activities.upgradeRequired");
        }
        await CaptureGovernanceRollbackAsync(samples);
        await CaptureNewPollRollbackRequestsAsync(samples);
        return samples;
    }

    private static async Task MixedInboxReadKeepsOrdinaryConfirmationDuringRollbackAsync() =>
        _ = await CaptureMixedInboxRollbackAsync();

    private static Task MixedInboxReadConfirmsRelayAndScmDuringActivitiesRollbackAsync() =>
        VerifyMixedInboxReadAsync(HttpStatusCode.NotFound, "activities.upgradeRequired");

    private static Task Build128Fix3MixedInboxReturnsPartialConfirmationsAsync() =>
        VerifyMixedInboxReadAsync(HttpStatusCode.NotFound, "activities.upgradeRequired", detailed: true);

    private static Task MixedInboxReadConfirmsRelayAndScmDuringActivitiesClosureAsync() =>
        VerifyMixedInboxReadAsync(HttpStatusCode.ServiceUnavailable, "ACTIVITIES_UNAVAILABLE");

    private static async Task LateActivityMarkReadAvailabilitySurvivesReconnectAsync()
    {
        foreach (var (status, handshake, error, blocked) in new[]
        {
            (HttpStatusCode.NotFound, "resumed", "activities.upgradeRequired", "activities.upgradeRequired"),
            (HttpStatusCode.ServiceUnavailable, "ready", "ACTIVITIES_UNAVAILABLE", "activities.unavailable"),
            (HttpStatusCode.OK, "resumed", "activities.staleScope", "")
        })
        {
            using var relay = new ActivityHandshakeFixture(profileRead: false);
            var fixture = relay.HostFixture;
            using var first = await relay.ConnectAsync();
            await relay.HandshakeAsync(first, "ready");
            await relay.ReadConnectedAsync();
            var scopeRef = await fixture.AttachAsync();
            var inbox = new NotificationInboxContract([.. FixtureActivityInbox().Items, .. OrdinaryInboxRows()], 2, 0, PollTime);
            // Like a 0.7.3 relay, the fake only returns activity rows to a request that negotiates them.
            var ordinaryOnly = new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime);
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var posts = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: posts == 0 || status == HttpStatusCode.OK);
                    return Response(request.Headers.Contains(VersionHeader) ? inbox : ordinaryOnly);
                }
                ExpectRequest(request, HttpMethod.Post, ActivityNotificationReadPath);
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var ids = body.RootElement.Deserialize<NotificationReadRequestContract>(Json)!.NotificationIds;
                Check(ids.SequenceEqual([FixtureActivityInbox().Items[0].NotificationId]), "the outgoing write contains only the selected activity");
                Interlocked.Increment(ref posts);
                entered.TrySetResult();
                await release.Task.WaitAsync(token);
                return status == HttpStatusCode.OK ? Response(new NotificationReadResponseContract(1, PollTime)) : Response(null, status);
            };
            var before = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
            var reference = before.GetProperty("items").EnumerateArray().Single(row => row.GetProperty("category").ValueEquals("activities"))
                .GetProperty("reference").GetString();
            var mark = new { schemaVersion = 1, references = new[] { reference } };
            var pending = fixture.DispatchAsync(MarkInbox, mark);
            try
            {
                await entered.Task.WaitAsync(relay.Token);
                await first.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
                using var second = await relay.ConnectAsync();
                await relay.HandshakeAsync(second, handshake);
                await relay.ReadConnectedAsync();
                release.TrySetResult();
                Error(await pending.WaitAsync(relay.Token), error);
                var stillAttached = status == HttpStatusCode.OK;
                Check(fixture.Host.HasAttachedActivities == stillAttached,
                    $"[{(int)status}] only endpoint failures change availability across the reconnect");
                if (!stillAttached)
                {
                    Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), blocked);
                    Error(await fixture.DispatchAsync(MarkInbox, mark), "notificationInbox.invalid_request");
                    if (status == HttpStatusCode.NotFound)
                    {
                        var reopened = await fixture.OpenAsync(openIntent: true);
                        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = reopened }), blocked);
                    }
                }
                var refreshed = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
                var showsActivities = refreshed.GetProperty("items").EnumerateArray().Any(row => row.GetProperty("category").ValueEquals("activities"));
                Check(posts == 1, $"[{(int)status}] the old activity write is never replayed (posts={posts})");
                Check(showsActivities == stillAttached,
                    $"[{(int)status}] the refreshed inbox follows relay availability (activities shown={showsActivities}, attached={fixture.Host.HasAttachedActivities})");
            }
            finally
            {
                release.TrySetResult();
                await pending.WaitAsync(relay.Token);
            }
        }
    }

    private static async Task MarkInboxReadKeepsOrdinaryReferencesDuringDetachAsync()
    {
        foreach (var mixed in new[] { false, true })
        {
            using var fixture = new Fixture(profileRead: false);
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var page = new { schemaVersion = 1, scopeRef = await fixture.AttachAsync() };
            var ordinary = OrdinaryInboxRows()[0];
            var detached = false;
            var ordinaryPosts = 0;
            var activityPosts = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                if (request.RequestUri!.AbsolutePath == ActivityPath)
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    return Response(null, HttpStatusCode.ServiceUnavailable);
                }
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: !detached);
                    var item = ordinaryPosts == 0 ? ordinary : ordinary with { ReadAt = PollTime };
                    return Response(new NotificationInboxContract(detached ? [item] : [item, .. FixtureActivityInbox().Items],
                        detached ? 0 : 2, 0, PollTime));
                }
                if (request.RequestUri.AbsolutePath == ActivityNotificationReadPath)
                    Interlocked.Increment(ref activityPosts);
                ExpectRequest(request, HttpMethod.Post, "/api/notifications/read", activityVersion: false);
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var ids = body.RootElement.Deserialize<NotificationReadRequestContract>(Json)!.NotificationIds;
                Check(ids.SequenceEqual([ordinary.NotificationId]), "the ordinary 0.7.3 route receives exactly the selected ordinary ID");
                Interlocked.Increment(ref ordinaryPosts);
                return Response(new NotificationReadResponseContract(1, PollTime));
            };
            var inbox = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
            var rows = inbox.GetProperty("items").EnumerateArray().ToArray();
            Check(rows.Length == 2 && rows.Any(row => row.GetProperty("category").ValueEquals("activities")), "the starting lease is merged");
            var references = rows.Where(row => mixed || row.GetProperty("category").ValueEquals("safety"))
                .Select(row => row.GetProperty("reference").GetString()).ToArray();
            var selected = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            fixture.Host.BeforeActivityInboxMarkRead = () =>
            {
                selected.TrySetResult();
                resume.Task.WaitAsync(deadline.Token).GetAwaiter().GetResult();
            };
            var pending = Task.Run(() => fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references }));
            try
            {
                await selected.Task.WaitAsync(deadline.Token);
                await ConfirmActivityClosureAsync(fixture, page).WaitAsync(deadline.Token);
                Check(!fixture.Host.HasAttachedActivities && ordinaryPosts == 0 && activityPosts == 0,
                    "detachment completes between selecting references and sending any write");
                detached = true;
            }
            finally
            {
                resume.TrySetResult();
                await pending.WaitAsync(deadline.Token);
            }
            var marked = await pending;
            if (mixed) Error(marked, "activities.unavailable");
            else Check(Ok(marked).GetProperty("confirmed").GetBoolean(), "the ordinary selection confirms after detachment");
            var refreshed = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 })).GetProperty("items");
            Check(ordinaryPosts == 1 && activityPosts == 0 && refreshed.GetArrayLength() == 1 &&
                refreshed[0].GetProperty("read").GetBoolean(), "the ordinary write persists and the retired activity write stays unsent");
        }
    }

    private static async Task VerifyMixedInboxReadAsync(HttpStatusCode activityStatus, string activityError, bool detailed = false)
    {
        using var scmWire = new WireHandler();
        using var fixture = new Fixture(scmWire: scmWire, scmScopes: ["profile.read", "profile.write"]);
        await fixture.AttachAsync();
        const long scmId = 11;
        var time = DateTimeOffset.UnixEpoch.AddDays(1);
        var ordinaryWrites = 0;
        var activityWrites = 0;
        var scmWrites = 0;
        var changes = 0;
        fixture.Host.InboxChanged += (_, _) => changes++;

        fixture.Wire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Get)
            {
                ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: activityWrites == 0);
                NotificationItemContract[] activityRows = activityWrites == 0 ? [
                    new(RollbackRequest.ActivityId, "activities", "normal", "Activity fixture", "", time, null,
                        "", "organization_activities", "COMMUNITY:fixture", "organization_activity", "fixture")
                ] : [];
                return Response(new NotificationInboxContract([
                    new(RollbackRequest.OrdinaryId, "safety", "normal", "Report fixture", "", time,
                        ordinaryWrites == 0 ? null : time, "", "", null, "", ""), .. activityRows
                ], ordinaryWrites == 0 ? 2 : 0, 0, time));
            }

            var activity = request.RequestUri!.AbsolutePath == ActivityNotificationReadPath;
            ExpectRequest(request, HttpMethod.Post, activity ? ActivityNotificationReadPath : "/api/notifications/read", activity);
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var ids = body.RootElement.Deserialize<NotificationReadRequestContract>(Json)!.NotificationIds;
            if (activity)
            {
                Check(ids.SequenceEqual([RollbackRequest.ActivityId]), "the dedicated route receives only the activity ID");
                Check(ordinaryWrites == 1 && scmWrites == 1, "both ordinary branches finished before the dedicated activity write");
                activityWrites++;
                return Response(null, activityStatus);
            }

            Check(ids.SequenceEqual([RollbackRequest.OrdinaryId]), "the generic route receives only the ordinary relay ID");
            ordinaryWrites++;
            return Response(new NotificationReadResponseContract(1, time));
        };
        scmWire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Get)
            {
                ExpectRequest(request, HttpMethod.Get, "/app-api/member/message/page?pageNo=1&pageSize=50", activityVersion: false);
                return Response(new { code = 0, data = new { list = new[] { new
                {
                    id = scmId, type = 1, subType = 4, title = "Trade fixture", content = "Fixture",
                    isRead = scmWrites > 0, createTime = time.ToUnixTimeMilliseconds()
                } }, total = 1 } });
            }

            ExpectRequest(request, HttpMethod.Put, "/app-api/member/message/mark-read", activityVersion: false);
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            Check(body.RootElement.GetProperty("id").GetInt64() == scmId, "SCM receives the selected market notification ID");
            scmWrites++;
            return Response(new { code = 0, data = true });
        };

        var inbox = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 }));
        var rows = inbox.GetProperty("items").EnumerateArray().ToArray();
        Check(rows.Length == 3 && rows.All(row => !row.GetProperty("read").GetBoolean()),
            "the inbox starts with three unread notifications");
        var references = rows.Select(row => row.GetProperty("reference").GetString()).ToArray();
        if (detailed)
        {
            var outcome = Ok(await fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references, includeResults = true }));
            var results = outcome.GetProperty("results").EnumerateArray().ToArray();
            Check(!outcome.GetProperty("confirmed").GetBoolean() && results.Length == rows.Length &&
                results.Zip(rows).All(pair => pair.First.GetProperty("reference").ValueEquals(pair.Second.GetProperty("reference").GetString()) &&
                    pair.First.GetProperty("confirmed").GetBoolean() == !pair.Second.GetProperty("category").ValueEquals("activities")),
                "BUILD128 FIX3 returns individual ordinary and SCM confirmations when activity writing fails");
        }
        else
            Error(await fixture.DispatchAsync("notificationInbox.markRead", new { schemaVersion = 1, references }), activityError); // BUILD128 FIX3
        Check(ordinaryWrites == 1 && activityWrites == 1, "each relay route received one write");
        Check(scmWrites == 1 && changes == 1 && !fixture.Host.HasAttachedActivities,
            "SCM confirms and the merged write emits one inbox change before activities detach");

        var activityReference = rows.Single(row => row.GetProperty("category").ValueEquals("activities"))
            .GetProperty("reference").GetString();
        for (var attempt = 0; attempt < 2; attempt++)
            Error(await fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references = new[] { activityReference } }),
                "notificationInbox.invalid_request");
        if (activityStatus == HttpStatusCode.NotFound)
        {
            var scopeRef = await fixture.OpenAsync(openIntent: true);
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.upgradeRequired");
        }
        Check(activityWrites == 1, "retired references cannot resend the dedicated POST");

        var refreshed = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 }));
        var readByCategory = refreshed.GetProperty("items").EnumerateArray().ToDictionary(
            row => row.GetProperty("category").GetString()!, row => row.GetProperty("read").GetBoolean());
        Check(readByCategory.Count == 2 && readByCategory["safety"] && readByCategory["trade"],
            "the ordinary 0.7.3 inbox shows both confirmations");
        var ordinaryReferences = refreshed.GetProperty("items").EnumerateArray()
            .Select(row => row.GetProperty("reference").GetString()).ToArray();
        Check(Ok(await fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references = ordinaryReferences }))
            .GetProperty("confirmed").GetBoolean() && ordinaryWrites == 2 && scmWrites == 2 && activityWrites == 1,
            "both ordinary paths remain available after detachment");
    }

    private static async Task<List<RollbackRequest>> CaptureMixedInboxRollbackAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        await fixture.AttachAsync();
        var time = DateTimeOffset.UnixEpoch.AddDays(1);
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications");
            return Response(new NotificationInboxContract([
                new(RollbackRequest.ActivityId, "activities", "normal", "Activity fixture", "", time, null,
                    "", "organization_activities", "COMMUNITY:fixture", "organization_activity", "fixture"),
                new(RollbackRequest.OrdinaryId, "safety", "normal", "Report fixture", "", time.AddMinutes(-1), null,
                    "", "", null, "", "")
            ], 2, 0, time));
        };
        var inbox = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 }));
        var references = inbox.GetProperty("items").EnumerateArray().Select(row => row.GetProperty("reference").GetString()).ToArray();
        var samples = new List<RollbackRequest>();
        var changes = 0;
        fixture.Host.InboxChanged += (_, _) => changes++;
        fixture.Wire.Send = async (request, token) =>
        {
            var activity = samples.Count == 1;
            ExpectRequest(request, HttpMethod.Post, activity ? ActivityNotificationReadPath : "/api/notifications/read", activity);
            var sample = await CaptureRequestAsync(request, activity ? "activity-notification" : "ordinary-notification", token);
            using var body = JsonDocument.Parse(sample.Body!);
            Check(body.RootElement.Deserialize<NotificationReadRequestContract>(Json)!.NotificationIds.SequenceEqual(
                [activity ? RollbackRequest.ActivityId : RollbackRequest.OrdinaryId]), "each inbox request contains only its own IDs");
            samples.Add(sample);
            return activity ? Response(null, HttpStatusCode.NotFound) : Response(new NotificationReadResponseContract(1, time));
        };
        Error(await fixture.DispatchAsync("notificationInbox.markRead", new { schemaVersion = 1, references }), "activities.upgradeRequired");
        Check(samples.Count == 2 && changes == 1, "the confirmed ordinary batch invalidates the inbox even after the activity 404");
        return samples;
    }

    private static async Task CaptureGovernanceRollbackAsync(List<RollbackRequest> samples)
    {
        const string prefix = "/api/official-fleets/governance/";
        const string account = "rollback-fixture";
        const string sourceRef = RollbackRequest.SourceRef;
        const long expectedPolicyRevision = RollbackRequest.Revision;
        var scope = new string('0', 64);
        var journal = new AnnouncementAttemptJournal(Path.Combine(Path.GetTempPath(), "cx-activity-rollback-" + Guid.NewGuid().ToString("N")));
        using var wire = new WireHandler();
        using var client = new CommunityClient(Origin, wire, announcementJournal: journal);
        var decision = new { state = "allowed", reason = "explicitRootDelegation" };
        var template = new
        {
            schemaVersion = 1, state = "available", sourceRef, scopeKey = scope, authorityBinding = scope,
            policyRevision = expectedPolicyRevision, offset = 0, totalCount = 0, nextOffset = (int?)null,
            access = new { read = decision, create = decision, updateMetadata = decision },
            creationCapabilities = OrganizationCapabilityCatalog.Version2.Concat(OrganizationCapabilityCatalog.Activities)
                .Select(capability => new { capability, decision.state, decision.reason }),
            roles = Array.Empty<object>()
        };
        void Capture(string name, string route)
        {
            wire.Send = async (request, token) =>
            {
                if (request.Method == HttpMethod.Get && route == "roles/create")
                {
                    var path = prefix + "roles/templates?sourceRef=officialFleet%3A7&offset=0";
                    if (request.RequestUri!.Query.Contains("&expectedPolicyRevision=", StringComparison.Ordinal))
                        path += "&expectedPolicyRevision=2";
                    ExpectRequest(request, HttpMethod.Get, path);
                    return Response(template);
                }
                ExpectRequest(request, HttpMethod.Post, prefix + route);
                var sample = await CaptureRequestAsync(request, name, token);
                samples.Add(sample);
                using var doc = JsonDocument.Parse(sample.Body!);
                return Response(new
                {
                    schemaVersion = 1, state = "accepted", operationId = doc.RootElement.GetProperty("operationId").GetString(),
                    policyRevision = expectedPolicyRevision + 1, auditSequence = expectedPolicyRevision + 1
                });
            };
        }
        async Task GovernAsync(string name, string route, string action, object body)
        {
            Capture(name, route);
            var count = samples.Count;
            var reply = (JsonElement)await client.OfficialGovernanceManagementAsync(FixtureBearer,
                JsonSerializer.SerializeToElement(body, Json), action, () => { }, default);
            Check(samples.Count == count + 1 && reply.GetProperty("state").GetString() == "accepted", name + " sends one real Host request");
        }

        OrganizationRankPermission[] rows = [new(1, false, false, false, true, false),
            .. OrganizationRankPermissions.Defaults.Select(row => row with { Polls = false, Events = true })];
        await GovernAsync("ranks-five-rows", "ranks/update", "writeRankPolicy",
            new { schemaVersion = 1, sourceRef, operationId = "rollback-ranks", expectedPolicyRevision, rows });
        for (var i = 0; i < OrganizationCapabilityCatalog.Activities.Count; i++)
        {
            var capability = OrganizationCapabilityCatalog.Activities[i];
            var permissions = new[] { new OrganizationCapabilityPermission(capability, true, false) };
            var create = "create-" + capability;
            Capture(create, "roles/create");
            var page = (JsonElement)await client.ReadOfficialRoleTemplatesAsync(FixtureBearer,
                JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef, include = new[] { "activitiesV1" } }, Json),
                account, () => { }, default);
            var count = samples.Count;
            var receipt = (JsonElement)await client.ManageOfficialRoleTemplatesAsync(FixtureBearer,
                JsonSerializer.SerializeToElement(new
                {
                    schemaVersion = 1, sourceRef, editRef = page.GetProperty("editRef").GetString(),
                    requestId = new string((char)('a' + i), 32), action = "create", permissions,
                    metadata = new { displayName = "Fixture role", description = "", color = "#9DAAB3", sortOrder = 0 }
                }, Json), account, account, () => { }, default);
            Check(samples.Count == count + 1 && receipt.GetProperty("status").GetString() == "accepted",
                create + " sends one real Host request");
            await GovernAsync("permissions-" + capability, "roles/permissions", "updateRolePermissions", new
            {
                schemaVersion = 1, sourceRef, operationId = "rollback-permissions-" + capability, expectedPolicyRevision,
                roleKey = RollbackRequest.RoleKey, expectedPermissionVersion = 1, enabled = true, permissions
            });
            await GovernAsync("assign-" + capability, "roles/assign", "assignRole", new
            {
                schemaVersion = 1, sourceRef, operationId = "rollback-assign-" + capability, expectedPolicyRevision,
                targetSubject = RollbackRequest.Target, expectedTargetMembershipEpoch = RollbackRequest.Epoch,
                roleKey = RollbackRequest.RoleKey, expectedRolePermissionVersion = 1,
                parts = new[] { new { grantId = "rollback-grant", rootActivationId = RollbackRequest.Activation,
                    expectedRootVersion = 1, ceiling = permissions } }
            });
        }
    }

    private static async Task<RollbackRequest> CaptureRequestAsync(HttpRequestMessage request, string name, CancellationToken token)
    {
        var version = request.Headers.TryGetValues(VersionHeader, out var values) ? values.Single() : null;
        var body = request.Content is null ? null : await request.Content.ReadAsStringAsync(token);
        return new(name, request.Method.Method, request.RequestUri!.PathAndQuery, version,
            request.Content?.Headers.ContentType?.ToString(), body);
    }
}
