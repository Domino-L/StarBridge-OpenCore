using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string PollId = "aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa";
    private const string CreatePoll = "organizationActivities.createPoll";
    private const string SubmitBallot = "organizationActivities.submitBallot";
    private const string EndPoll = "organizationActivities.endPoll";
    private const string DeletePoll = "organizationActivities.deletePoll";
    private const string PollPath = ActivityPath + "/polls/";
    private static readonly DateTimeOffset PollTime = new(2030, 1, 1, 12, 0, 0, TimeSpan.Zero);

    // Commands are pre-serialized: the bridge envelope drops null properties, but Flutter's raw JSON keeps
    // the explicit null first-ballot revision that the relay contract requires.
    private static (string Name, string Method, string Action, JsonElement Command)[] PollIntents() =>
        RawPollIntents().Select(intent => (intent.Name, intent.Method, intent.Action,
            JsonSerializer.SerializeToElement(intent.Command, Json))).ToArray();

    private static (string Name, string Method, string Action, object Command)[] RawPollIntents() =>
    [
        ("poll-create", CreatePoll, "create", new { kind = "STANDARD", title = "Synthetic poll",
            closesAt = DateTime.UtcNow.AddHours(2).ToString("O", System.Globalization.CultureInfo.InvariantCulture),
            options = new[] { new { label = "A" }, new { label = "B" } } }),
        ("poll-first-ballot", SubmitBallot, "ballot", new { pollId = PollId, expectedBallotRevision = (int?)null,
            optionIds = new[] { "bbbbbbbb-1111-4111-8111-bbbbbbbbbbbb" } }),
        ("poll-replace-ballot", SubmitBallot, "ballot", new { pollId = PollId, expectedBallotRevision = 1,
            optionIds = new[] { "cccccccc-1111-4111-8111-cccccccccccc" } }),
        ("poll-end", EndPoll, "end", new { pollId = PollId, expectedPollRevision = 2 }),
        ("poll-delete", DeletePoll, "delete", new { pollId = PollId, expectedPollRevision = 3 })
    ];

    private static async Task CaptureNewPollRollbackRequestsAsync(List<RollbackRequest> samples)
    {
        foreach (var (name, method, action, command) in PollIntents())
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            fixture.Wire.Send = async (request, token) =>
            {
                ExpectRequest(request, HttpMethod.Post, PollPath + action);
                samples.Add(await CaptureRequestAsync(request, name, token));
                return Response(null, HttpStatusCode.NotFound);
            };
            var before = samples.Count;
            Error(await fixture.DispatchAsync(method, new { schemaVersion = 1, scopeRef, command }), "activities.upgradeRequired");
            Check(samples.Count == before + 1, name + " is sent once");
        }
    }

    private static async Task PollWritesUseDedicatedRoutesAndRefreshOnceAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var changes = 0;
        fixture.Host.InboxChanged += (_, _) => changes++;
        foreach (var (name, method, action, command) in PollIntents())
        {
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            var writes = 0;
            var reads = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    reads++;
                    return Response(PollActivityRead(hasVoted: action == "ballot"));
                }
                ExpectRequest(request, HttpMethod.Post, PollPath + action);
                writes++;
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var wire = doc.RootElement;
                Check(wire.EnumerateObject().Count() == 4 && wire.GetProperty("schemaVersion").GetInt32() == 1 &&
                    wire.GetProperty("scope").GetProperty("scopeId").ValueEquals(CommunityCode) &&
                    wire.GetProperty("scope").GetProperty("scopeType").ValueEquals("COMMUNITY"), "scope is owned by Host");
                var operationId = wire.GetProperty("operationId").GetString()!;
                Check(Guid.TryParseExact(operationId, "N", out _) && ids.Add(operationId), name + " operation ID");
                Check(wire.GetProperty("command").GetRawText() == command.GetRawText(),
                    name + " passes the original command, including an explicit null first-ballot revision");
                return Response(PollReceipt(operationId, action, name == "poll-replace-ballot" ? 2 : 1));
            };
            var result = Ok(await fixture.DispatchAsync(method, new { schemaVersion = 1, scopeRef, command }));
            Check(writes == 1 && reads == 1 && result.GetProperty("receipt").GetProperty("pollId").ValueEquals(PollId) &&
                result.GetProperty("activities").GetProperty("organizations").GetArrayLength() == 1 &&
                result.GetProperty("activities").GetProperty("organizations")[0].GetProperty("scopeId").ValueEquals(CommunityCode),
                "one confirmed refresh returns only the requested organization");
        }
        Check(changes == 5, "one inbox refresh per confirmed poll write");
    }

    private static object PollReceipt(string operationId, string action, int revision = 1) => new
    {
        schemaVersion = 1, operationId, scope = new { scopeType = "COMMUNITY", scopeId = CommunityCode },
        pollId = PollId, pollRevision = revision, ballotRevision = action == "ballot" ? revision : (int?)null,
        status = action switch { "end" => "ENDED", "delete" => "DELETED", _ => "OPEN" }
    };

    private static async Task PollWriteFailuresPreserveOperationAndNeverReplayAsync()
    {
        const string operationId = "same-user-intent";
        var command = PollIntents()[0].Command;
        foreach (var (status, relayCode, bridgeCode) in new (int, string?, string)[]
        {
            (401, "ACTIVITIES_UNAUTHENTICATED", "ACTIVITIES_UNAUTHENTICATED"),
            (404, "ACTIVITY_POLL_NOT_FOUND", "ACTIVITY_POLL_NOT_FOUND"),
            (429, "ACTIVITY_CREATE_RATE_LIMITED", "ACTIVITY_CREATE_RATE_LIMITED"),
            (503, "ACTIVITY_WRITE_NOT_STARTED", "ACTIVITY_WRITE_NOT_STARTED"),
            (503, "ACTIVITY_WRITE_ROLLED_BACK", "ACTIVITY_WRITE_ROLLED_BACK"),
            (503, "ACTIVITY_WRITE_RESULT_UNKNOWN", "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (503, "ACTIVITY_AUTHORITY_UNAVAILABLE", "ACTIVITY_AUTHORITY_UNAVAILABLE"),
            (503, "ACTIVITIES_UNAVAILABLE", "ACTIVITIES_UNAVAILABLE"),
            (502, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (504, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (500, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (200, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (0, null, "ACTIVITY_WRITE_RESULT_UNKNOWN")
        })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var calls = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                calls++;
                ExpectRequest(request, HttpMethod.Post, PollPath + "create");
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Check(doc.RootElement.GetProperty("operationId").ValueEquals(operationId), "manual retry preserves operation ID");
                if (status == 0) throw new HttpRequestException("Synthetic connection loss.");
                var response = Response(relayCode is null ? null : new { code = relayCode }, (HttpStatusCode)status);
                if (status == 429) response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(81));
                return response;
            };
            var reply = await fixture.DispatchAsync(CreatePoll, new { schemaVersion = 1, scopeRef, operationId, command });
            Check(reply.Error?.Code == bridgeCode && calls == 1, "one write only, even on uncertain failure");
            if (bridgeCode.StartsWith("ACTIVITY_WRITE_", StringComparison.Ordinal) || status == 429)
                Check(reply.Payload.GetProperty("operationId").ValueEquals(operationId), "reply retains the intent");
            if (status == 429) Check(reply.Payload.GetProperty("retryAfterSeconds").GetInt32() == 81, "forwards Retry-After");
        }
    }

    private static async Task PollWritesDiscardRetiredScopeAccountAndConnectionAsync()
    {
        foreach (var mode in new[] { "scope", "account", "connection" })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            const string operationId = "retired-intent";
            var calls = 0;
            fixture.Wire.Send = (_, _) => { calls++; entered.SetResult(); return release.Task; };
            var pending = fixture.DispatchAsync(CreatePoll, new { schemaVersion = 1, scopeRef, operationId, command = PollIntents()[0].Command });
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            if (mode == "scope") await fixture.OpenAsync("OFFICIAL_FLEET", "99");
            if (mode == "account") fixture.ChangeAccount();
            if (mode == "connection") fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
            release.SetResult(Response(PollReceipt(operationId, "create")));
            Error(await pending.WaitAsync(TimeSpan.FromSeconds(5)),
                mode == "account" ? BridgeErrorCodes.StaleGeneration : "activities.staleScope", mode);
            Check(calls == 1, "stale writer cannot start the refresh");
        }
    }

    private static async Task PollHistoryUsesCurrentOrganizationAsync()
    {
        using var fixture = new Fixture();
        foreach (var scopeType in new[] { "COMMUNITY", "OFFICIAL_FLEET" })
        {
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            var scopeRef = await fixture.AttachAsync(scopeType, CommunityCode);
            var read = new { schemaVersion = 1, scopeRef,
                pollHistory = new { createdAt = "2030-01-01T13:00:00+01:00", pollId = PollId } };
            var otherType = scopeType == "COMMUNITY" ? "OFFICIAL_FLEET" : "COMMUNITY";
            var responseType = scopeType;
            var member = true;
            fixture.Wire.Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath + "?scopeType=" + scopeType +
                    "&scopeId=Fixture%2BCommunity&createdAt=2030-01-01T12%3A00%3A00.0000000Z&pollId=" + PollId);
                return Response(PollActivityRead(false, history: true, member: member, scopeType: responseType));
            };
            var result = Ok(await fixture.DispatchAsync(Read, read));
            var row = result.GetProperty("organizations")[0];
            Check(row.GetProperty("scopeType").ValueEquals(scopeType) &&
                row.GetProperty("nextPollHistory").GetProperty("pollId").ValueEquals(PollId), "preserves only the requested namespace");
            responseType = otherType;
            Error(await fixture.DispatchAsync(Read, read), "activities.unavailable");
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            member = false;
            Check(Ok(await fixture.DispatchAsync(Read, read)).GetProperty("organizations").GetArrayLength() == 0,
                "a continuation can return an empty result");
        }
    }

    private static object PollActivityRead(bool hasVoted, bool history = false, bool visible = true,
        bool member = true, DateTimeOffset? serverTime = null, DateTimeOffset? closesAt = null,
        string scopeType = "COMMUNITY", bool complete = true) => new
    {
        schemaVersion = 1, complete,
        organizations = member ? new[] { new
        {
            scopeType, scopeId = CommunityCode, serverTime = serverTime ?? PollTime,
            viewerCapabilities = new { canCreatePoll = true, canCreateEvent = false },
            nextPollHistory = history ? new { createdAt = PollTime, pollId = PollId } : null,
            polls = visible ? new[] { new { pollId = PollId, pollRevision = 1, status = "OPEN",
                viewerHasVoted = hasVoted, canVote = true, closesAt = closesAt ?? PollTime.AddMinutes(45) } } : [],
            events = Array.Empty<object>()
        } } : []
    };
}
