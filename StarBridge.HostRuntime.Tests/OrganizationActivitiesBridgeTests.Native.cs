using System.Net;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string NativeRoot = "/app-api/starbridge/v1/activities";
    private const string NativeFleet = "999900001";
    private const string NativeCode = "TESTFLEET";
    private static readonly Uri NativeOrigin = new("https://hong-kong.example.invalid/");

    internal static object NativeActivityReadBody() => new
    {
        schemaVersion = 1, complete = true,
        organizations = new[] { new { scopeType = "OFFICIAL_FLEET", scopeId = NativeFleet,
            viewerCapabilities = new { canCreatePoll = false, canCreateEvent = false },
            polls = Array.Empty<object>(), events = Array.Empty<object>() } }
    };

    internal static void CheckNativeActivityRequest(HttpRequestMessage request)
    {
        Check(request.RequestUri!.Host == NativeOrigin.Host, "activity request goes to the resource host");
        Check(request.Headers.Authorization is { Scheme: "Bearer", Parameter: not null }, "activity request carries a user bearer");
        Check(!request.Headers.Contains("X-StarBridge-Organization-Relay-Key") &&
            !request.Headers.Contains(VersionHeader), "activity request carries no relay authorization or negotiation");
    }

    private static async Task NativeActivityRoutesAsync()
    {
        var calls = new List<string>();
        var pollId = "00000000-0000-0000-0000-000000000001";
        var eventId = "00000000-0000-0001-0000-000000000002";
        var malformedOnce = false;
        var retryPermissions = false;
        var permissionWrites = 0;
        var readBackRole = "3";
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            CheckNativeActivityRequest(request);
            Check(request.Headers.Authorization!.Parameter == FixtureBearer, "user bearer is forwarded unchanged");
            var route = request.RequestUri!.AbsolutePath;
            calls.Add(route);
            if (route == NativeRoot + "/fleet-permissions/read")
            {
                Check(request.Method == HttpMethod.Get && request.RequestUri.Query == "?code=" + NativeCode, "fleet permission query");
                return Response(permissionWrites == 2 ? NativeGrant("1", "2", readBackRole) : NativeGrant("0", "1"));
            }
            Check(request.Method == HttpMethod.Post, "native activity route uses POST");
            using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var payload = document.RootElement;
            if (route == NativeRoot + "/read")
            {
                Check(payload.GetProperty("includePrimaryFleet").GetBoolean(), "primary fleet read");
                const string feature = "X-StarBridge-Activities-Features";
                if (payload.TryGetProperty("pollHistory", out var page))
                    Check(!request.Headers.Contains(feature), "poll history does not negotiate announcement days");
                else Check(request.Headers.GetValues(feature).Single() == "announcement-days", "native main read negotiates announcement days");
                if (payload.TryGetProperty("pollHistory", out page))
                    Check(page.GetProperty("scope").GetProperty("scopeId").ValueEquals(NativeFleet) &&
                        page.GetProperty("pollId").ValueEquals(pollId), "history cursor is in the native read body");
                if (payload.TryGetProperty("communities", out _))
                    return Response(new { code = "ACTIVITIES_SCOPE_UNSUPPORTED" }, HttpStatusCode.Conflict);
                return Response(NativeActivityReadBody());
            }
            if (route == NativeRoot + "/fleet-permissions/save")
            {
                Check(payload.GetProperty("fleetCode").ValueEquals(NativeCode) &&
                    payload.GetProperty("activityPermissions").GetProperty("expectedRevision").ValueEquals("0"),
                    "fleet save keeps the expected revision");
                if (!retryPermissions)
                    return Response(new { code = "ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT" }, HttpStatusCode.Conflict);
                if (++permissionWrites == 1) throw new HttpRequestException("Synthetic lost save response");
                return Response(new { code = "ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT" }, HttpStatusCode.Conflict);
            }
            var scope = payload.GetProperty("scope").Clone();
            var operationId = payload.GetProperty("operationId").GetString();
            Check(scope.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET") &&
                scope.GetProperty("scopeId").ValueEquals(NativeFleet) &&
                payload.GetProperty("command").ValueKind == JsonValueKind.Object, "scope and command are forwarded");
            var action = route.Split('/')[^1];
            if (route.Contains("/polls/", StringComparison.Ordinal))
            {
                if (action == "create" && !malformedOnce)
                {
                    malformedOnce = true;
                    Check(operationId == "poll-create", "first write has the operation ID");
                    return Response(new { });
                }
                Check(operationId == "poll-" + action, "poll replay keeps the operation ID");
                var receipt = new Dictionary<string, object>
                {
                    ["schemaVersion"] = 1, ["scope"] = scope, ["operationId"] = operationId!,
                    ["pollId"] = pollId, ["pollRevision"] = action == "create" ? 1 : 2,
                    ["status"] = action switch { "end" => "ENDED", "delete" => "DELETED", _ => "OPEN" }
                };
                if (action == "ballot") receipt["ballotRevision"] = 1;
                return Response(receipt);
            }
            Check(operationId == "event-" + action, "event operation ID");
            var eventReceipt = new Dictionary<string, object>
            {
                ["schemaVersion"] = 1, ["scope"] = scope, ["operationId"] = operationId!,
                ["eventId"] = eventId, ["eventRevision"] = action == "create" ? 1 : 2,
                ["status"] = action switch { "cancel" => "CANCELLED", "delete" => "DELETED", _ => "SCHEDULED" }
            };
            if (action == "signup") eventReceipt["signupRevision"] = 1;
            return Response(eventReceipt);
        });
        using var client = new CommunityClient(Origin, wire) { ActivityResourceBaseUri = NativeOrigin };
        var fence = new ActivityRequestFence(new object(), _ => { });
        static void Current() { }
        var projection = await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default);
        Check(projection.GetProperty("organizations")[0].GetProperty("scopeId").ValueEquals(NativeFleet), "fleet projection");
        await client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default,
            CommunityClient.ActivityHistoryQuery("OFFICIAL_FLEET", NativeFleet, DateTimeOffset.UnixEpoch, pollId));
        await client.EditCommunityActivityPermissionsAsync(FixtureBearer, NativeCode, null, Current, fence, default);
        var edit = BridgePayload.From(new { expectedRevision = "0", roleKeys = new[] { "2" }, memberOverrides = Array.Empty<object>() });
        await ExpectNativeError(() => client.EditCommunityActivityPermissionsAsync(FixtureBearer, NativeCode, edit,
            Current, fence, default), "ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT");
        retryPermissions = true;
        edit = BridgePayload.From(new { expectedRevision = "0", roleKeys = new[] { "3", "2" }, memberOverrides = Array.Empty<object>() });
        var permissions = await client.EditCommunityActivityPermissionsAsync(FixtureBearer, NativeCode, edit, Current, fence, default);
        Check(permissions.GetProperty("revision").ValueEquals("1") && permissions.GetProperty("roleKeys")[0].ValueEquals("2"),
            "a lost permission save followed by a conflict returns the matching read-back");
        permissionWrites = 0;
        readBackRole = "4";
        try
        {
            await client.EditCommunityActivityPermissionsAsync(FixtureBearer, NativeCode, edit, Current, fence, default);
            throw new InvalidOperationException("An unrelated grant cannot confirm an uncertain save.");
        }
        catch (AccountBridgeHostException error) when (error.Code == ActivityBridgeErrors.ResultUnknown) { }
        await ExpectNativeError(() => client.ReadOrganizationActivitiesAsync(FixtureBearer, Current, fence, default,
            communityId: CommunityCode), "ACTIVITIES_SCOPE_UNSUPPORTED");
        foreach (var action in new[] { "create", "ballot", "end", "delete" })
            await client.WriteActivityPollAsync(FixtureBearer, action, "OFFICIAL_FLEET", NativeFleet, "poll-" + action,
                BridgePayload.From(new { pollId }), Current, fence, default);
        foreach (var action in new[] { "create", "signup", "update", "cancel", "delete" })
            await client.WriteActivityEventAsync(FixtureBearer, action, "OFFICIAL_FLEET", NativeFleet, "event-" + action,
                BridgePayload.From(new { eventId }), Current, fence, default);
        Check(calls.SequenceEqual(new[] { "/read", "/read", "/fleet-permissions/read", "/fleet-permissions/save",
            "/fleet-permissions/save", "/fleet-permissions/save", "/fleet-permissions/read",
            "/fleet-permissions/save", "/fleet-permissions/save", "/fleet-permissions/read", "/read",
            "/polls/create", "/polls/create", "/polls/ballot", "/polls/end", "/polls/delete", "/events/create",
            "/events/signup", "/events/update", "/events/cancel", "/events/delete" }.Select(route => NativeRoot + route)),
            "native routes in dispatch order");
    }

    private static object NativeGrant(string revision, params string[] roles) => new
    {
        schemaVersion = 1, code = NativeCode, revision, fingerprint = "rank-mask-fixture", roleKeys = roles,
        memberOverrides = Array.Empty<object>(), editableRoleKeys = new[] { "1", "2", "3", "4" },
        editableMemberIds = Array.Empty<string>(), editableMembers = Array.Empty<object>(), nextMemberOffset = (int?)null
    };

    private static async Task NativeCommunityPermissionsUnsupportedAsync()
    {
        using var fixture = new Fixture(scmScopes: ["profile.read"], nativeActivities: true);
        var calls = 0;
        async Task RejectPermissions()
        {
            fixture.Wire.Reply = _ =>
            {
                calls++;
                throw new InvalidOperationException("Unexpected native community permission request.");
            };
            var scopeRef = await fixture.OpenAsync();
            // More page reads than one read window allows: none takes a slot.
            for (var read = 0; read < 3; read++)
                Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }),
                    "ACTIVITIES_SCOPE_UNSUPPORTED");
            Error(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }),
                "ACTIVITIES_SCOPE_UNSUPPORTED");
            Error(await fixture.DispatchAsync(SavePermissions, new
            {
                schemaVersion = 1, scopeRef,
                activityPermissions = Edit("revision", "fingerprint")
            }), "ACTIVITIES_SCOPE_UNSUPPORTED");
            Check(calls == 0, "unsupported community permissions make no resource request");
        }

        await RejectPermissions();
        HttpResponseMessage FleetRead(HttpRequestMessage request)
        {
            CheckNativeActivityRequest(request);
            Check(request.RequestUri!.AbsolutePath == NativeRoot + "/read", "native availability read");
            return Response(NativeActivityReadBody());
        }
        fixture.Wire.Reply = FleetRead;
        var fleetScope = await fixture.OpenAsync("OFFICIAL_FLEET", NativeFleet);
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = fleetScope }));
        Check(fixture.Host.HasAttachedActivities, "the authorized read attaches the activity module");
        await RejectPermissions();
        fixture.Wire.Reply = FleetRead;
        var fleetAgain = await fixture.OpenAsync("OFFICIAL_FLEET", NativeFleet);
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = fleetAgain }));
        // Six refused community reads came before this second fleet read; a
        // taken slot would have refused it.
        Check(calls == 0, "refused community reads send nothing to the resource server");
    }

    private static async Task NativePermissionReadBackFailuresAsync()
    {
        foreach (var (status, code) in new[]
        {
            (HttpStatusCode.Unauthorized, "communities.identityUnavailable"),
            (HttpStatusCode.Forbidden, "communities.notAllowed"),
            (HttpStatusCode.ServiceUnavailable, ActivityBridgeErrors.ResultUnknown)
        })
        {
            using var scm = new WireHandler { Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, "/app-api/starbridge/v1/bootstrap", activityVersion: false);
                var fleet = new ScmBootstrapFleet(long.Parse(NativeFleet), NativeCode, "Fixture fleet", null, true, "Officer", 4, []);
                return Response(new ScmBootstrapSnapshot(new("fixture-owner", "Fixture", null, false), new(false, null), [fleet], fleet,
                    0, 1, new() { ["fleets"] = 1 }, DateTimeOffset.UtcNow, ["profile.read", "organizations.read"]));
            }};
            using var fixture = new Fixture(scmWire: scm, scmScopes: ["profile.read", "organizations.read"], nativeActivities: true);
            var calls = new List<string>();
            var saves = 0;
            fixture.Wire.Reply = request =>
            {
                CheckNativeActivityRequest(request);
                var route = request.RequestUri!.AbsolutePath;
                calls.Add(route);
                switch (route)
                {
                    case NativeRoot + "/read":
                        Check(request.Method == HttpMethod.Post, "native activity page uses POST");
                        return Response(NativeActivityReadBody());
                    case NativeRoot + "/fleet-permissions/save":
                        Check(request.Method == HttpMethod.Post, "permission save uses POST");
                        if (++saves == 1) throw new HttpRequestException("Synthetic lost save response");
                        return Response(new { code = "ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT" }, HttpStatusCode.Conflict);
                    case NativeRoot + "/fleet-permissions/read":
                        Check(request.Method == HttpMethod.Get && request.RequestUri.Query == "?code=" + NativeCode,
                            "confirmation reads the same fleet");
                        return Response(null, status);
                    default:
                        throw new InvalidOperationException("Unexpected native permission request.");
                }
            };
            var scopeRef = await fixture.OpenAsync("OFFICIAL_FLEET", NativeFleet);
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            Check(fixture.Host.HasAttachedActivities, "the authorized read attaches the activity module");
            Error(await fixture.DispatchAsync(SavePermissions, new
            {
                schemaVersion = 1, scopeRef,
                activityPermissions = new { expectedRevision = "0", roleKeys = new[] { "2" }, memberOverrides = Array.Empty<object>() }
            }), code, "permission confirmation after a lost save and replay conflict");
            Check(fixture.Host.HasAttachedActivities == (status != HttpStatusCode.Unauthorized),
                "a confirmation 401 detaches the activity module");
            if (status == HttpStatusCode.Unauthorized)
                Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.unauthenticated");
            Check(calls.SequenceEqual([NativeRoot + "/read", NativeRoot + "/fleet-permissions/save",
                NativeRoot + "/fleet-permissions/save", NativeRoot + "/fleet-permissions/read"]),
                "one replay and one confirmation, with no activity request after session invalidation");
        }
    }

    private static async Task ExpectNativeError(Func<Task<JsonElement>> request, string code)
    {
        try { await request(); }
        catch (AccountBridgeHostException error) when (error.Code == code && error.HttpStatus == HttpStatusCode.Conflict) { return; }
        throw new InvalidOperationException("Missing native conflict " + code);
    }

    private static async Task NativeActivityInboxFactsAsync()
    {
        const string eventId = "00000000-0000-0001-0000-000000000002";
        var createdAt = DateTimeOffset.UtcNow;
        var factsReads = 0;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            var route = request.RequestUri!.AbsolutePath;
            if (route == "/api/notifications")
                return Response(new { schemaVersion = 1, items = new[]
                {
                    new NotificationItemContract("ordinary", "system", "normal", "Ordinary", "Fixture",
                        DateTimeOffset.UnixEpoch, null, "", "", null, "", "", true, 1)
                } });
            CheckNativeActivityRequest(request);
            Check(route == NativeRoot + "/notifications/read-facts" && request.Method == HttpMethod.Post, "native facts route");
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var version = body.RootElement.GetProperty("schemaVersion").GetInt32();
            if (version == 3)
            {
                Check(factsReads == 0, "legacy facts are only probed once in the compatibility interval");
                return Response(new { schemaVersion = 1 });
            }
            Check(version == 2, "legacy facts request selects version 2");
            var scope = new { scopeType = "OFFICIAL_FLEET", scopeId = NativeFleet };
            var notices = new[]
            {
                new { scope, activityId = PollId, type = "PollCreated", createdAt, creationVersion = 1, futureFact = new { value = 1 } },
                new { scope, activityId = eventId, type = "EventCreated", createdAt, creationVersion = 1, futureFact = new { value = 2 } }
            };
            return ++factsReads switch
            {
                1 => Response(new { schemaVersion = 1, complete = false, facts = notices, futureEnvelope = true }),
                2 or 5 or 10 => Response(new { }, HttpStatusCode.ServiceUnavailable),
                3 or 8 => Response(new { schemaVersion = 1, complete = true, facts = notices }),
                4 => Response(new { schemaVersion = 1, complete = false, facts = Array.Empty<object>() }),
                6 => throw new TaskCanceledException("Synthetic native facts timeout"),
                7 => Response(new { schemaVersion = 1, complete = true, facts = new object[] {
                    new { scope, activityId = PollId, type = "PollCreated", createdAt, creationVersion = 1 },
                    new { scope } } }),
                9 => Response(new { schemaVersion = 1, complete = true, facts = Array.Empty<object>() }),
                _ => throw new InvalidOperationException("Unexpected native facts read.")
            };
        });
        using var client = new AccountSafetyClient(Origin, wire) { ActivityResourceBaseUri = NativeOrigin };
        var context = new BridgeAccountContext("fixture", "fixture", "fixture");
        var fence = new ActivityRequestFence(new object(), _ => { });
        var kinds = new Dictionary<string, ActivityNoticeKind>();
        var inbox = await client.ReadActivitiesInboxAsync(FixtureBearer, default, fence, kinds, context);
        Check(inbox.Items.Length == 3 && kinds.Count == 2, "a cold partial read uses its own activity facts");
        inbox = await client.ReadActivitiesInboxAsync(FixtureBearer, default, fence, kinds, context);
        Check(inbox.Items.Single().NotificationId == "ordinary" && kinds.Count == 0, "a cold partial read does not seed the snapshot");
        inbox = await client.ReadActivitiesInboxAsync(FixtureBearer, default, fence, kinds, context);
        var item = inbox.Items.Single(row => row.SourceId == PollId);
        var schedule = inbox.Items.Single(row => row.SourceId == eventId);
        Check(kinds[item.NotificationId].Kind == "PollCreated" && item.ReadAt is null &&
            kinds[schedule.NotificationId] == new ActivityNoticeKind("EventCreated", eventId) && schedule.ReadAt is null,
            "project both unread facts from the v1 reply");
        await client.MarkActivityInboxReadAsync(FixtureBearer, [item.NotificationId], () => { }, default, fence, context);
        foreach (var fallback in new[] { "partial empty reply", "503 after partial reply", "timeout", "invalid response",
            "complete nonempty refresh" })
        {
            inbox = await client.ReadActivitiesInboxAsync(FixtureBearer, default, fence, kinds, context);
            Check(inbox.Items.Length == 3 && inbox.Items.Count(row => row.ReadAt is null) == 2 &&
                inbox.Items.Any(row => row.NotificationId == "ordinary") &&
                inbox.Items.Single(row => row.NotificationId == item.NotificationId).ReadAt is not null &&
                kinds[schedule.NotificationId] == new ActivityNoticeKind("EventCreated", eventId),
                "preserve ordinary items, activity kinds and unread state after " + fallback);
        }
        for (var read = 0; read < 2; read++)
        {
            inbox = await client.ReadActivitiesInboxAsync(FixtureBearer, default, fence, kinds, context);
            Check(inbox.Items.Single().NotificationId == "ordinary" && kinds.Count == 0,
                "an authoritative empty result clears the activity snapshot, including on the next failure");
        }
        Check(factsReads == 10, "local mark does not dispatch an activity write");
    }

    internal sealed class NativeActivityWire(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            send(request, token);
    }
}
