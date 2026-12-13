using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    // Java schedule IDs are canonical UUIDs.
    private const string EventId = "5e1f0c2a-7d3b-4c8e-9a10-2b3c4d5e6f70";
    // The relay's encrypted going-list cursor: 12-byte nonce + 16-byte tag + 71-byte subject = 99 bytes,
    // exactly 132 Base64URL characters. Synthetic bytes, no account inside.
    private static readonly string GoingCursorNext = SyntheticGoingCursor(1);
    private static readonly string GoingCursorOne = SyntheticGoingCursor(2);

    private static string SyntheticGoingCursor(byte seed) =>
        Convert.ToBase64String(Enumerable.Range(0, 99).Select(index => (byte)(index * 7 + seed)).ToArray())
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
    private const string EventsHeader = "X-StarBridge-Activities-Events";
    private const string EventPath = ActivityPath + "/events/";
    private const string EventScopeQuery = "?scopeType=COMMUNITY&scopeId=Fixture%2BCommunity";
    private const string ResolveNotice = "notificationInbox.resolveActivity";

    private static string Utc(DateTimeOffset time) =>
        time.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    private static void ExpectEventsHeader(HttpRequestMessage request) =>
        Check(request.Headers.TryGetValues(EventsHeader, out var values) && values.SequenceEqual(["1"]),
            "every activity request asks for schedules");

    private static Dictionary<string, object?> EventRow(DateTimeOffset startsAt, string? response = null,
        string status = "SCHEDULED", string eventId = EventId, string? nextGoing = null) => new()
    {
        ["eventId"] = eventId, ["eventRevision"] = 1, ["title"] = "联合训练", ["startsAt"] = Utc(startsAt),
        ["signupClosesAt"] = Utc(startsAt), ["durationMinutes"] = 90, ["location"] = "机库", ["notes"] = null,
        ["capacity"] = 12, ["status"] = status, ["timeZone"] = "Asia/Shanghai", ["timeZoneSource"] = "ORGANIZATION",
        ["timeZoneOffsetMinutes"] = 480, ["authorDisplayName"] = "曙光", ["goingCount"] = 2, ["declinedCount"] = 1,
        ["goingDisplayNames"] = new[] { "曙光", "流星" }, ["goingAccountsComplete"] = nextGoing is null,
        ["goingNamesComplete"] = true, ["nextGoingAfter"] = nextGoing, ["viewerResponse"] = response,
        ["signupRevision"] = response is null ? null : 3, ["canSignup"] = true, ["canEdit"] = true, ["canCancel"] = true,
        ["canDelete"] = true, ["fromPollId"] = null
    };

    private static object EventRead(DateTimeOffset serverTime, IEnumerable<object> events, bool features = true,
        object? cursor = null) => features
        ? new { schemaVersion = 1, complete = true, features = new[] { "events" }, organizations = new[] { EventOrganization(serverTime, events, cursor) } }
        : new { schemaVersion = 1, complete = true, organizations = new[] { EventOrganization(serverTime, events, cursor) } };

    private static object EventOrganization(DateTimeOffset serverTime, IEnumerable<object> events, object? cursor) => new
    {
        scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = Utc(serverTime), timeZone = "Asia/Shanghai",
        timeZoneOffsetMinutes = 480, viewerCapabilities = new { canCreatePoll = true, canCreateEvent = true },
        polls = Array.Empty<object>(), events, nextEventHistory = cursor
    };

    private static async Task EventMainReadValidatesRowsAndForwardsFeaturesAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.OpenAsync();
        var start = PollTime.AddHours(3);
        object body = EventRead(PollTime, [EventRow(start, "GOING", nextGoing: GoingCursorNext)]);
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            ExpectEventsHeader(request);
            return Response(body);
        };
        var read = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventId = EventId }));
        var row = read.GetProperty("organizations")[0];
        Check(read.GetProperty("features")[0].ValueEquals("events") && row.GetProperty("timeZone").ValueEquals("Asia/Shanghai") &&
            row.GetProperty("events")[0].GetProperty("nextGoingAfter").ValueEquals(GoingCursorNext),
            "features and schedule rows pass through unchanged; a focused eventId is accepted and not forwarded");

        var invalid = new (string Name, Action<Dictionary<string, object?>> Change)[]
        {
            ("unknown field", value => value["goingAccountIds"] = new[] { "account:1" }),
            ("account-shaped going cursor", value => value["nextGoingAfter"] = "scm-v1:" + new string('a', 64)),
            ("short going cursor", value => value["nextGoingAfter"] = "opaque-next"),
            // An account ID that is only Base64URL-encoded (95 characters) is not the relay's cipher shape.
            ("encoded account cursor", value => value["nextGoingAfter"] = Convert.ToBase64String(
                System.Text.Encoding.UTF8.GetBytes("scm-v1:" + new string('a', 64))).TrimEnd('=').Replace('+', '-').Replace('/', '_')),
            ("account-shaped event id", value => value["eventId"] = "scm-v1:" + new string('a', 64)),
            ("local time", value => value["startsAt"] = "2030-01-01T15:00:00+08:00"),
            ("deleted row", value => value["status"] = "DELETED"),
            ("zone source", value => value["timeZoneSource"] = "AUTHOR"),
            ("names", value => value["goingDisplayNames"] = new[] { "a", "b", "c", "d" }),
            ("response", value => value["viewerResponse"] = "MAYBE"),
            ("negative count", value => value["goingCount"] = -1),
            ("revision", value => value["eventRevision"] = 0),
            ("offset", value => value["timeZoneOffsetMinutes"] = 24 * 60)
        };
        foreach (var (name, change) in invalid)
        {
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            var bad = EventRow(start);
            change(bad);
            body = EventRead(PollTime, [bad]);
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.unavailable", name);
        }
        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        body = new { schemaVersion = 1, complete = true, features = new[] { "events" }, organizations = new[] { new
        {
            scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = Utc(PollTime),
            viewerCapabilities = new { canCreatePoll = true, canCreateEvent = true },
            polls = new[] { new { pollId = PollId, pollRevision = 1, status = "ENDED", viewerHasVoted = true, canVote = false,
                closesAt = Utc(PollTime), convertedEventId = EventId } },
            events = Enumerable.Range(0, 31).Select(i => (object)EventRow(start, eventId: "event-" + i))
        } } };
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.unavailable",
            "the main read carries at most 30 schedules");
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventId = "bad id" }), "activities.invalidRequest");
    }

    // Commands are pre-serialized so the explicit nulls Flutter sends reach the relay unchanged.
    private static (string Method, string Action, JsonElement Command)[] EventIntents() =>
    [
        ("organizationActivities.createEvent", "create", JsonSerializer.SerializeToElement(new
        {
            title = "联合训练", startsAt = Utc(PollTime.AddDays(1)), timeZone = "Asia/Shanghai", timeZoneSource = "ORGANIZATION",
            durationMinutes = 90,
            capacity = 12, signupClosesAt = Utc(PollTime.AddDays(1).AddMinutes(-15))
        }, Json)),
        ("organizationActivities.createEvent", "create", JsonSerializer.SerializeToElement(new
        {
            fromPollId = PollId, fromOptionId = "COMMUNITY:synthetic:" + PollId + ":1", timeZone = "America/Regina",
            timeZoneSource = "CREATOR", overrides = new { title = "改过的日程", startsAt = Utc(PollTime.AddDays(2)), signupClosesAt = Utc(PollTime.AddDays(2)),
                durationMinutes = 75 }
        }, Json)),
        ("organizationActivities.signupEvent", "signup", JsonSerializer.SerializeToElement(new
        { eventId = EventId, response = "GOING", expectedSignupRevision = (int?)null }, Json)),
        ("organizationActivities.updateEvent", "update", JsonSerializer.SerializeToElement(new
        { eventId = EventId, expectedEventRevision = 1, title = "新标题", location = (string?)null }, Json)),
        ("organizationActivities.cancelEvent", "cancel", JsonSerializer.SerializeToElement(new
        { eventId = EventId, expectedEventRevision = 2 }, Json)),
        ("organizationActivities.deleteEvent", "delete", JsonSerializer.SerializeToElement(new
        { eventId = EventId, expectedEventRevision = 3 }, Json))
    ];

    private static object EventReceipt(string operationId, string action) => action == "signup"
        ? new { schemaVersion = 1, scope = new { scopeType = "COMMUNITY", scopeId = CommunityCode }, operationId, eventId = EventId,
            eventRevision = 1, status = "SCHEDULED", signupRevision = 4 }
        : new { schemaVersion = 1, scope = new { scopeType = "COMMUNITY", scopeId = CommunityCode }, operationId, eventId = EventId,
            eventRevision = action == "create" ? 1 : 2,
            status = action switch { "cancel" => "CANCELLED", "delete" => "DELETED", _ => "SCHEDULED" } };

    private static async Task EventWritesForwardCommandsAndRefreshOnceAsync()
    {
        Check(new[] { "organizationActivities.createEvent", "organizationActivities.signupEvent", "organizationActivities.updateEvent",
                "organizationActivities.cancelEvent", "organizationActivities.deleteEvent", "organizationActivities.events" }
            .All(AccountBridgeRuntime.AdvertisedCapabilities.Contains),
            "Host advertises schedule methods and the events capability");
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var index = 0;
        foreach (var (method, action, command) in EventIntents())
        {
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            var operationId = "event-intent-" + index++;
            int writes = 0, reads = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                ExpectEventsHeader(request);
                if (request.Method == HttpMethod.Get)
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    reads++;
                    return Response(EventRead(PollTime, [EventRow(PollTime.AddDays(1))]));
                }
                ExpectRequest(request, HttpMethod.Post, EventPath + action);
                writes++;
                using var doc = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var wire = doc.RootElement;
                Check(wire.EnumerateObject().Count() == 4 && wire.GetProperty("operationId").ValueEquals(operationId) &&
                    wire.GetProperty("scope").GetProperty("scopeId").ValueEquals(CommunityCode),
                    "the Host owns the scope and keeps the client operation ID");
                Check(wire.GetProperty("command").GetRawText() == command.GetRawText(),
                    action + " forwards the command, overrides and explicit nulls unchanged");
                return Response(EventReceipt(operationId, action));
            };
            var result = Ok(await fixture.DispatchAsync(method, new { schemaVersion = 1, scopeRef, operationId, command }));
            Check(writes == 1 && reads == 1 && result.GetProperty("eventId").ValueEquals(EventId) &&
                result.GetProperty("operationId").ValueEquals(operationId) && result.GetProperty("eventRevision").GetInt64() >= 1 &&
                result.GetProperty("status").GetString() is { Length: > 0 } &&
                result.GetProperty("activities").GetProperty("features")[0].ValueEquals("events") &&
                result.GetProperty("activities").GetProperty("organizations").GetArrayLength() == 1,
                action + " returns its receipt and one refreshed projection");
            if (action == "signup") Check(result.GetProperty("signupRevision").GetInt64() == 4, "signup revision is returned");
        }
    }

    private static async Task EventWriteFailuresKeepOperationAndRejectLooseCommandsAsync()
    {
        const string operationId = "same-schedule-intent";
        var command = EventIntents()[0].Command;
        foreach (var (status, relayCode, bridgeCode) in new (int, string?, string)[]
        {
            (404, "ACTIVITY_EVENT_NOT_FOUND", "ACTIVITY_EVENT_NOT_FOUND"),
            (409, "ACTIVITY_EVENT_LIMIT", "ACTIVITY_EVENT_LIMIT"),
            (409, "ACTIVITY_EVENT_FULL", "ACTIVITY_EVENT_FULL"),
            (409, "ACTIVITY_SIGNUP_CLOSED", "ACTIVITY_SIGNUP_CLOSED"),
            (409, "ACTIVITY_SIGNUP_REVISION_CONFLICT", "ACTIVITY_SIGNUP_REVISION_CONFLICT"),
            (409, "ACTIVITY_EVENT_CAPACITY_BELOW_SIGNUPS", "ACTIVITY_EVENT_CAPACITY_BELOW_SIGNUPS"),
            (409, "ACTIVITY_EVENT_REVISION_CONFLICT", "ACTIVITY_EVENT_REVISION_CONFLICT"),
            (409, "ACTIVITY_EVENT_CLOSED", "ACTIVITY_EVENT_CLOSED"),
            (409, "ACTIVITY_POLL_ALREADY_CONVERTED", "ACTIVITY_POLL_ALREADY_CONVERTED"),
            (409, "ACTIVITY_POLL_NOT_CONVERTIBLE", "ACTIVITY_POLL_NOT_CONVERTIBLE"),
            (409, "ACTIVITY_POLL_SLOT_NOT_CONVERTIBLE", "ACTIVITY_POLL_SLOT_NOT_CONVERTIBLE"),
            (429, "ACTIVITY_CREATE_RATE_LIMITED", "ACTIVITY_CREATE_RATE_LIMITED"),
            (503, "ACTIVITY_WRITE_RESULT_UNKNOWN", "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (503, "ACTIVITY_WRITE_NOT_STARTED", "ACTIVITY_WRITE_NOT_STARTED"),
            (409, "ACTIVITY_SOMETHING_NEW", "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (502, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (200, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (0, null, "ACTIVITY_WRITE_RESULT_UNKNOWN"),
            (404, null, "activities.eventsUnavailable")
        })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var calls = 0;
            fixture.Wire.Send = (request, _) =>
            {
                calls++;
                ExpectRequest(request, HttpMethod.Post, EventPath + "create");
                if (status == 0) throw new HttpRequestException("Synthetic connection loss.");
                var response = Response(relayCode is null ? null : new { code = relayCode, error = relayCode }, (HttpStatusCode)status);
                if (status == 429) response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(42));
                return Task.FromResult(response);
            };
            var reply = await fixture.DispatchAsync("organizationActivities.createEvent",
                new { schemaVersion = 1, scopeRef, operationId, command });
            Check(reply.Error?.Code == bridgeCode && calls == 1, $"{status}/{relayCode}: one write, mapped to {bridgeCode}");
            if (bridgeCode is "ACTIVITY_WRITE_RESULT_UNKNOWN" or "ACTIVITY_WRITE_NOT_STARTED" or "ACTIVITY_CREATE_RATE_LIMITED")
                Check(reply.Payload.GetProperty("operationId").ValueEquals(operationId), "the uncertain intent keeps its operation ID");
            if (status == 429) Check(reply.Payload.GetProperty("retryAfterSeconds").GetInt32() == 42, "forwards Retry-After");
            if (status == 404 && relayCode is null)
                Check(fixture.Host.HasAttachedActivities, "an unmapped schedule route does not close polls");
        }

        using (var fixture = new Fixture())
        {
            var scopeRef = await fixture.AttachAsync();
            fixture.Wire.Send = (_, _) => throw new InvalidOperationException("A rejected command must not reach the relay.");
            foreach (var (method, bad) in new (string, object)[]
            {
                ("organizationActivities.createEvent", new { fromPollId = PollId, fromOptionId = "o", timeZone = "UTC", overrides = new { } }),
                ("organizationActivities.createEvent", new { fromPollId = PollId, fromOptionId = "o", timeZone = "UTC",
                    overrides = new { capacity = 3 } }),
                ("organizationActivities.createEvent", new { title = "x", startsAt = "2030-01-01T12:00:00+08:00", timeZone = "UTC" }),
                ("organizationActivities.createEvent", new { title = "x", startsAt = Utc(PollTime), timeZone = "UTC", durationMinutes = 5000 }),
                ("organizationActivities.createEvent", new { title = "x", startsAt = Utc(PollTime), timeZone = "UTC", timeZoneSource = "GUESSED" }),
                ("organizationActivities.updateEvent", new { eventId = EventId, expectedEventRevision = 1, title = "x", timeZoneSource = "CREATOR" }),
                ("organizationActivities.signupEvent", new { eventId = EventId, response = "MAYBE", expectedSignupRevision = 1 }),
                ("organizationActivities.updateEvent", new { eventId = EventId, expectedEventRevision = 1 }),
                ("organizationActivities.cancelEvent", new { eventId = EventId, expectedEventRevision = 0 }),
                ("organizationActivities.deleteEvent", new { eventId = "bad id", expectedEventRevision = 1 })
            })
                Error(await fixture.DispatchAsync(method, new { schemaVersion = 1, scopeRef, operationId, command = bad }),
                    "activities.invalidRequest", method);
            Error(await fixture.DispatchAsync("organizationActivities.cancelEvent", new { schemaVersion = 1, scopeRef,
                command = new { eventId = EventId, expectedEventRevision = 1 } }), "activities.invalidRequest",
                "a schedule write needs the client operation ID");
        }
    }

    private static async Task EventPagesShareReadBudgetAndScopeAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var expected = ActivityPath;
        object body = EventRead(PollTime, [EventRow(PollTime.AddHours(2), nextGoing: GoingCursorOne)]);
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, expected);
            ExpectEventsHeader(request);
            return Response(body);
        };
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));

        expected = EventPath + "going" + EventScopeQuery + "&eventId=" + EventId + "&afterAccountId=" + GoingCursorOne;
        body = new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode, eventId = EventId,
            goingDisplayNames = new[] { "星云", "远航" }, goingAccountsComplete = true, goingNamesComplete = false,
            nextGoingAfter = (string?)null };
        var going = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef,
            eventGoingPage = new { eventId = EventId, afterAccountId = GoingCursorOne } }));
        var row = going.GetProperty("organizations")[0].GetProperty("events")[0];
        Check(row.GetProperty("eventId").ValueEquals(EventId) && row.GetProperty("goingDisplayNames")[1].ValueEquals("远航") &&
            !row.GetProperty("goingNamesComplete").GetBoolean() && !row.TryGetProperty("nextGoingAfter", out _) &&
            row.GetProperty("title").ValueEquals("联合训练"), "a name page is returned inside the known schedule row");

        expected = EventPath + "history" + EventScopeQuery;
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventHistory = new { } }),
            "activities.readBudgetExceeded", "the third read in a minute");
        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        body = new { schemaVersion = 1, complete = true, organizations = new[] { new
        {
            scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = Utc(PollTime), timeZone = "Asia/Shanghai",
            timeZoneOffsetMinutes = 480, events = new[] { EventRow(PollTime.AddDays(-1), status: "CANCELLED") },
            nextEventHistory = new { startsAt = Utc(PollTime.AddDays(-1)), eventId = EventId }
        } } };
        var past = Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventHistory = new { } }));
        var cursor = past.GetProperty("organizations")[0].GetProperty("nextEventHistory");
        expected = EventPath + "history" + EventScopeQuery + "&startsAt=2029-12-31T12%3A00%3A00.0000000Z&eventId=" + EventId;
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventHistory = cursor }));

        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        foreach (var bad in new object[]
        {
            new { schemaVersion = 1, scopeRef, eventHistory = new { }, pollHistory = new { createdAt = Utc(PollTime), pollId = PollId } },
            new { schemaVersion = 1, scopeRef, eventHistory = new { startsAt = Utc(PollTime) } },
            new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId, other = 1 } },
            new { schemaVersion = 1, scopeRef, eventHistory = new { }, eventId = EventId }
        })
            Error(await fixture.DispatchAsync(Read, bad), "activities.invalidRequest");

        // A page for another organization, or a 404 from an unmapped route, cannot be projected and does not close polls.
        body = new { schemaVersion = 1, scopeType = "OFFICIAL_FLEET", scopeId = CommunityCode, eventId = EventId,
            goingDisplayNames = Array.Empty<string>(), goingAccountsComplete = true, goingNamesComplete = true, nextGoingAfter = (string?)null };
        expected = EventPath + "going" + EventScopeQuery + "&eventId=" + EventId;
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId } }),
            "activities.unavailable", "foreign going page");
        fixture.Wire.Reply = _ => Response(null, HttpStatusCode.NotFound);
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventHistory = new { } }),
            "activities.eventsUnavailable", "unmapped history route");
        Check(fixture.Host.HasAttachedActivities, "schedule pages never detach activities");
    }

    private static async Task EventPageNotFoundIsNotEventsUnavailableAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.OpenAsync();
        // Pages follow a main read, as in the client.
        fixture.Wire.Reply = _ => Response(EventRead(PollTime, [EventRow(PollTime.AddHours(2), nextGoing: GoingCursorOne)]));
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        fixture.Wire.Reply = _ => Response(new { code = "ACTIVITY_EVENT_NOT_FOUND", error = "ACTIVITY_EVENT_NOT_FOUND" },
            HttpStatusCode.NotFound);
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId } }),
            "ACTIVITY_EVENT_NOT_FOUND", "the relay's own not-found answer only ends that page");
        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(5));
        fixture.Wire.Reply = _ => Response(null, HttpStatusCode.NotFound);
        Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId } }),
            "activities.eventsUnavailable", "an unmapped going route means schedules are off");
        Check(fixture.Host.HasAttachedActivities, "neither 404 detaches activities");
    }

    private static async Task EventWritesAndPagesDiscardRetiredOwnersAsync()
    {
        foreach (var mode in new[] { "scope", "account", "connection" })
        foreach (var page in new[] { false, true })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var calls = 0;
            fixture.Wire.Send = (_, _) => { calls++; entered.TrySetResult(); return release.Task; };
            var pending = page
                ? fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef, eventHistory = new { } })
                : fixture.DispatchAsync("organizationActivities.cancelEvent", new { schemaVersion = 1, scopeRef,
                    operationId = "retired-schedule", command = EventIntents()[4].Command });
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            if (mode == "scope") await fixture.OpenAsync("OFFICIAL_FLEET", "99");
            if (mode == "account") fixture.ChangeAccount();
            if (mode == "connection") fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
            release.SetResult(Response(page
                ? new { schemaVersion = 1, complete = true, organizations = Array.Empty<object>() }
                : EventReceipt("retired-schedule", "cancel")));
            Error(await pending.WaitAsync(TimeSpan.FromSeconds(5)),
                mode == "account" ? BridgeErrorCodes.StaleGeneration : "activities.staleScope", mode + (page ? "/page" : "/write"));
            Check(calls == 1, "a stale schedule reply starts no refresh");
        }
    }

    private static async Task WaitForAsync(Func<bool> condition, string message)
    {
        for (var i = 0; i < 100 && !condition(); i++) await Task.Delay(20);
        Check(condition(), message);
    }

    private static async Task EventRemindersFollowSignupAndGlobalSwitchAsync()
    {
        foreach (var scenario in new[] { "going", "declined", "cancelled", "switchOff" })
        {
            using var fixture = new Fixture();
            var clock = fixture.ActivityClock;
            var delivered = new List<ActivityReminderDelivery>();
            var globalOn = scenario != "switchOff";
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (delivery, _) =>
            {
                delivered.Add(delivery);
                return Task.CompletedTask;
            }, eventRemindersEnabled: () => globalOn);
            var scopeRef = await fixture.OpenAsync();
            var start = PollTime.AddMinutes(45);
            var response = "GOING";
            var status = "SCHEDULED";
            var reads = 0;
            fixture.Wire.Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                reads++;
                return Response(EventRead(clock.GetUtcNow(), [EventRow(start, response, status)]));
            };
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            var reminder = Ok(await fixture.DispatchAsync(ReadReminder,
                new { schemaVersion = 1, scopeRef, kind = "event", eventId = EventId }));
            Check(reminder.GetProperty("available").GetBoolean() && reminder.GetProperty("enabled").GetBoolean() &&
                reminder.GetProperty("globalEnabled").GetBoolean() == globalOn &&
                reminder.GetProperty("delivery").ValueEquals("clientRunningOnly") && !reminder.TryGetProperty("remindedAt", out _),
                scenario + ": a going schedule defaults to a reminder under the settings switch");

            if (scenario is "declined" or "cancelled")
            {
                clock.Advance(TimeSpan.FromMinutes(1));
                response = scenario == "declined" ? "DECLINED" : "GOING";
                status = scenario == "cancelled" ? "CANCELLED" : "SCHEDULED";
                Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            }
            clock.Advance(TimeSpan.FromMinutes(15));
            if (scenario == "going")
            {
                await WaitForAsync(() => delivered.Count == 1, "one reminder 30 minutes before the start");
                Check(delivered[0].Poll.Key.Event && delivered[0].Poll.Title == "联合训练" && delivered[0].IsCurrent(),
                    "the reminder names the schedule and is current");
                clock.Advance(TimeSpan.FromMinutes(1));
                var after = Ok(await fixture.DispatchAsync(ReadReminder,
                    new { schemaVersion = 1, scopeRef, kind = "event", eventId = EventId }));
                Check(after.TryGetProperty("remindedAt", out _), "the client can show when it reminded");
                clock.Advance(TimeSpan.FromMinutes(5));
                Check(delivered.Count == 1, "a schedule is reminded once");
            }
            else
            {
                await Task.Delay(100);
                Check(delivered.Count == 0, scenario + ": no reminder");
            }
        }

        using (var fixture = new Fixture())
        {
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
            var scopeRef = await fixture.OpenAsync();
            fixture.Wire.Reply = _ => Response(EventRead(PollTime, [EventRow(PollTime.AddHours(3), "GOING")]));
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            var saved = Ok(await fixture.DispatchAsync(SetReminder, new { schemaVersion = 1, scopeRef, kind = "event",
                eventId = EventId, operationId = "reminder-intent", enabled = false }));
            Check(!saved.GetProperty("enabled").GetBoolean() && saved.GetProperty("available").GetBoolean() &&
                saved.GetProperty("operationId").ValueEquals("reminder-intent"), "the schedule preference is saved");
            var poll = await fixture.DispatchAsync(ReadReminder, new { schemaVersion = 1, scopeRef, kind = "poll", pollId = PollId });
            // This read carries no polls, so the poll path answers "unavailable"; the point is that an explicit
            // poll kind is accepted and takes the poll path instead of being rejected as an invalid request.
            Check(poll.Status == BridgeResponseStatuses.Error && poll.Error?.Code == "activities.reminderUnavailable",
                "an explicit poll kind takes the poll path: " + poll.Error?.Code);
            Error(await fixture.DispatchAsync(ReadReminder, new { schemaVersion = 1, scopeRef, kind = "event", pollId = PollId }),
                "activities.invalidRequest");
        }
    }

    private static async Task EventReminderSwitchComesFromNotificationSettingsAsync()
    {
        using var fixture = new Fixture();
        var settings = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => fixture.Host.Generation);
        var root = Path.GetFullPath(fixture.DataRoot);
        var main = Path.Combine(root, "notification-settings.v1.json");
        var file = Path.Combine(root, "activity-event-reminders.v1.json");
        async Task<BridgeEnvelope> Settings(string name, object payload) =>
            (await settings.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), fixture.Host.Generation, payload))).Response;
        Check(settings.EventRemindersEnabled(), "a missing switch file defaults to on");
        var read = await Settings("notificationSettings.read", new { schemaVersion = 1 });
        Check(read.Status == BridgeResponseStatuses.Ok && read.Payload.GetProperty("eventRemindersEnabled").GetBoolean(),
            "the settings read reports the switch, on by default");
        var saved = await Settings("notificationSettings.save", new { schemaVersion = 1, expectedRevision = 0, inAppEnabled = true,
            position = "bottomRight", preview = "sourceOnly", eventRemindersEnabled = false });
        Check(saved.Status == BridgeResponseStatuses.Ok && !saved.Payload.GetProperty("eventRemindersEnabled").GetBoolean() &&
            !settings.EventRemindersEnabled(), "saving the switch off turns schedule reminders off");
        Check(!File.ReadAllText(main).Contains("eventRemindersEnabled"), "the strict settings file never holds the switch, so a rolled-back host still reads it");
        Check(File.Exists(file), "the switch is kept in its own file");
        var kept = await Settings("notificationSettings.save", new { schemaVersion = 1, expectedRevision = 1, inAppEnabled = true,
            position = "topLeft", preview = "sourceOnly" });
        Check(kept.Status == BridgeResponseStatuses.Ok && !settings.EventRemindersEnabled(), "a save without the field keeps the switch");
        Check((await Settings("notificationSettings.save", new { schemaVersion = 1, expectedRevision = 2, inAppEnabled = true,
            position = "topLeft", preview = "sourceOnly", eventRemindersEnabled = "no" })).Status == BridgeResponseStatuses.Error,
            "a non-boolean switch is rejected");
        Check(!settings.EventRemindersEnabled(), "a rejected save leaves the switch alone");
        File.WriteAllText(file, "not json");
        Check(!settings.EventRemindersEnabled(), "the running dispatcher uses the saved snapshot");
        using (var restarted = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => fixture.Host.Generation))
            Check(!restarted.EventRemindersEnabled(), "an unreadable switch file suppresses reminders on startup");
        File.WriteAllText(file, """{"schemaVersion":1,"enabled":false,"later":1}""");
        using (var restarted = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => fixture.Host.Generation))
            Check(!restarted.EventRemindersEnabled(), "an explicit false with later fields turns schedule reminders off");
        File.WriteAllText(file, """{"schemaVersion":1,"enabled":true,"later":1}""");
        using (var restarted = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => fixture.Host.Generation))
            Check(restarted.EventRemindersEnabled(), "a new dispatcher loads a valid switch once");
        // The switch records the settings revision it was saved with (main file is at revision 2 here).
        foreach (var (revision, expected, why) in new[]
        {
            (3, false, "a switch newer than the settings file is an unfinished save: reminders stay off"),
            (2, true, "a switch saved with the current settings is trusted"),
            (1, true, "an older Host saving later only raises the main revision; the switch is still trusted")
        })
        {
            File.WriteAllText(file, "{\"schemaVersion\":1,\"enabled\":true,\"revision\":" + revision + "}");
            using var restarted = new NotificationSettingsBridgeDispatcher(fixture.DataRoot, () => fixture.Host.Generation);
            Check(restarted.EventRemindersEnabled() == expected, why);
        }
        File.WriteAllText(file, """{"schemaVersion":1,"enabled":true,"later":1}""");

        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, settings.PresentActivityReminderAsync);
        var scopeRef = await fixture.OpenAsync();
        fixture.Wire.Reply = _ => Response(EventRead(PollTime, [EventRow(PollTime.AddHours(3), "GOING")]));
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        var reminder = Ok(await fixture.DispatchAsync(ReadReminder, new { schemaVersion = 1, scopeRef, kind = "event", eventId = EventId }));
        Check(!reminder.GetProperty("globalEnabled").GetBoolean(), "the production wiring reads the settings switch");
        settings.Dispose();
    }

    private static async Task EventNotificationsProjectAndResolveHistoryAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        await fixture.AttachAsync();
        object Item(string id, string? kind, string sourceId, string? eventId) => new Dictionary<string, object?>
        {
            ["notificationId"] = id, ["category"] = "activities", ["priority"] = "normal", ["title"] = "组织发布了新日程",
            ["body"] = "前往活动查看详情。", ["createdAt"] = PollTime, ["readAt"] = null, ["actionLabel"] = "查看活动",
            ["actionTarget"] = "organization_activities", ["actionEntityId"] = "COMMUNITY:" + CommunityCode,
            ["sourceType"] = "organization_activity", ["sourceId"] = sourceId, ["isAvailable"] = true, ["groupCount"] = 1,
            ["activityKind"] = kind, ["eventId"] = eventId
        };
        var inbox = new
        {
            items = new[]
            {
                Item("activity:event-created", "EventCreated", EventId, EventId),
                Item("activity:event-cancelled", "EventCancelled", EventId, null),
                Item("activity:poll", "PollCreated", PollId, null),
                Item("activity:future", "EventExploded", EventId, EventId)
            },
            unreadCount = 4, actionRequiredCount = 0, updatedAt = PollTime
        };
        var eventVisible = true;
        Dictionary<string, object?>? historyRow = null;
        fixture.Wire.Reply = request =>
        {
            ExpectEventsHeader(request);
            if (request.RequestUri!.AbsolutePath == "/api/notifications")
            {
                ExpectRequest(request, HttpMethod.Get, "/api/notifications");
                return Response(inbox);
            }
            if (request.RequestUri.AbsolutePath == ActivityPath + "/events/history")
            {
                ExpectRequest(request, HttpMethod.Get, EventPath + "history" + EventScopeQuery);
                return Response(new { schemaVersion = 1, complete = true, organizations = new[] { new
                {
                    scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = Utc(PollTime),
                    events = historyRow is null ? Array.Empty<object>() : new object[] { historyRow },
                    nextEventHistory = (object?)null
                } } });
            }
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            return Response(EventRead(PollTime, eventVisible ? [EventRow(PollTime.AddHours(2))] : []));
        };
        var items = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 })).GetProperty("items");
        Check(items.GetArrayLength() == 3, "a kind the Host cannot target is dropped, not guessed as a poll");
        var created = items.EnumerateArray().Single(item => item.TryGetProperty("activityKind", out var kind) && kind.ValueEquals("EventCreated"));
        var cancelled = items.EnumerateArray().Single(item => item.TryGetProperty("activityKind", out var kind) && kind.ValueEquals("EventCancelled"));
        var poll = items.EnumerateArray().Single(item => item.TryGetProperty("pollId", out var id) && id.ValueKind == JsonValueKind.String);
        Check(created.GetProperty("eventId").ValueEquals(EventId) && !created.TryGetProperty("pollId", out _) &&
            cancelled.GetProperty("eventId").ValueEquals(EventId) && !poll.TryGetProperty("activityKind", out _),
            "schedule rows carry their kind and event; poll rows keep their shape");

        var resolved = Ok(await fixture.DispatchAsync(ResolveNotice,
            new { schemaVersion = 1, reference = created.GetProperty("reference").GetString() }));
        Check(resolved.GetProperty("status").ValueEquals("available") && resolved.GetProperty("eventId").ValueEquals(EventId) &&
            resolved.GetProperty("scopeType").ValueEquals("COMMUNITY") && resolved.GetProperty("scopeId").ValueEquals(CommunityCode) &&
            !resolved.TryGetProperty("pollId", out _) && resolved.TryGetProperty("connectionGeneration", out _) &&
            resolved.GetProperty("event").GetProperty("eventId").ValueEquals(EventId),
            "a visible schedule resolves with its organization and connection");
        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        eventVisible = false;
        var historyStart = PollTime.AddDays(-1);
        historyRow = EventRow(historyStart, "GOING", status: "CANCELLED");
        async Task<JsonElement> ResolveCancelledAsync() => Ok(await fixture.DispatchAsync(ResolveNotice,
            new { schemaVersion = 1, reference = cancelled.GetProperty("reference").GetString() }));
        var historical = await ResolveCancelledAsync();
        var expected = JsonSerializer.SerializeToNode(historyRow, Json)!.AsObject();
        // A notice opens the details only: its row never carries a going-list cursor.
        expected.Remove("nextGoingAfter");
        Check(historical.GetProperty("status").ValueEquals("available") &&
            System.Text.Json.Nodes.JsonNode.DeepEquals(expected,
                System.Text.Json.Nodes.JsonNode.Parse(historical.GetProperty("event").GetRawText())),
            "a history-only schedule resolves with the same validated row shape as a main read");

        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        historyRow["nextGoingAfter"] = "account:synthetic";
        var unsafeResult = await ResolveCancelledAsync();
        Check(unsafeResult.GetProperty("status").ValueEquals("eventVisibilityUnavailable") &&
            !unsafeResult.TryGetProperty("event", out _), "an apparent account ID in the cursor is never projected");

        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        historyRow = null;
        var missing = await ResolveCancelledAsync();
        Check(missing.GetProperty("status").ValueEquals("eventUnavailable") && !missing.TryGetProperty("event", out _),
            "a schedule absent from both pages is unavailable and has no event row");
        var pollResolved = Ok(await fixture.DispatchAsync(ResolveNotice,
            new { schemaVersion = 1, reference = poll.GetProperty("reference").GetString() }));
        Check(!pollResolved.TryGetProperty("eventId", out _), "poll targets never carry an event ID");
    }
}
