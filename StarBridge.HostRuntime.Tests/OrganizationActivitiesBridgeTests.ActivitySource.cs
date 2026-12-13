using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    internal static Task NativeActivityReadSourceAsync() => CheckActivityReadSourceAsync(native: true, "native");

    internal static async Task RelayActivityReadSourceAsync()
    {
        await CheckActivityReadSourceAsync(native: false, "relay");
        await CheckActivityReadSourceAsync(native: false, "relay", mainFleet: true);
    }

    internal static async Task OversizedActivityReadKeepsPipeOpenAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        await using var pipe = await ActivityPipe.StartAsync(fixture);
        var scope = Ok(await pipe.RoundTripAsync(Scope,
            new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode }));
        var page = new { schemaVersion = 1, scopeRef = scope.GetProperty("scopeRef").GetString() };
        const string titlePrefix = "\u6D4B\u8BD5";
        var upstream = JsonSerializer.SerializeToNode(PollActivityRead(false, history: true), Json)!.AsObject();
        var poll = upstream["organizations"]![0]!["polls"]![0]!.AsObject();
        poll["title"] = titlePrefix;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            return Response(upstream);
        };

        var normal = await pipe.RoundTripAsync(Read, page);
        Check(Ok(normal).GetProperty("activitySource").ValueEquals("relay"), "normal read carries its source");
        var payload = JsonObject.Create(normal.Payload)!;
        payload.Remove("activitySource");
        static int FrameSize(BridgeEnvelope frame) =>
            JsonSerializer.SerializeToUtf8Bytes(frame, BridgeProtocol.JsonOptions).Length;
        var oldSize = FrameSize(normal with { Payload = BridgePayload.From(payload) });
        var sourceSize = FrameSize(normal) - oldSize;
        var padding = BridgeProtocol.MaximumFrameBytes - oldSize;
        Check(sourceSize > 0 && padding > sourceSize, "the fixture can put the old envelope exactly at the wire limit");
        poll["title"] = titlePrefix + new string('x', padding);

        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        var oversized = await pipe.RoundTripAsync(Read, page);
        Error(oversized, "activities.unavailable");
        Check(oversized.Error!.Retryable &&
            oversized.Payload.GetProperty("connectionGeneration").GetInt64() ==
                normal.Payload.GetProperty("connectionGeneration").GetInt64(),
            "the oversized read returns a retryable error for the current pipe generation");
        await pipe.AssertReadyAsync();

        fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
        var fittingTitle = titlePrefix + new string('x', padding - sourceSize);
        poll["title"] = fittingTitle;
        var fitting = await pipe.RoundTripAsync(Read, page);
        var organization = Ok(fitting).GetProperty("organizations")[0];
        Check(FrameSize(fitting) == BridgeProtocol.MaximumFrameBytes &&
            fitting.Payload.GetProperty("activitySource").ValueEquals("relay") &&
            organization.GetProperty("polls")[0].GetProperty("title").ValueEquals(fittingTitle) &&
            organization.GetProperty("nextPollHistory").GetProperty("pollId").ValueEquals(PollId),
            "a frame at the limit preserves its source, page content and cursor");
    }

    private static async Task CheckActivityReadSourceAsync(bool native, string expectedSource, bool mainFleet = false)
    {
        using var fixture = new Fixture(nativeActivities: native);
        var scopeType = native || mainFleet ? "OFFICIAL_FLEET" : "COMMUNITY";
        var scopeId = native || mainFleet ? NativeFleet : CommunityCode;
        var scopeRef = await fixture.OpenAsync(scopeType, scopeId);
        var upstreamSource = native ? "relay" : "native";
        var capabilities = new { canCreatePoll = true, canCreateEvent = true };
        var poll = new { pollId = PollId, pollRevision = 1, status = "OPEN", closesAt = PollTime.AddHours(1),
            viewerHasVoted = false, canVote = true };

        fixture.Wire.Send = async (request, token) =>
        {
            var path = request.RequestUri!.AbsolutePath;
            bool history, going, pollHistory;
            if (native)
            {
                CheckNativeActivityRequest(request);
                Check(request.Method == HttpMethod.Post && path == NativeRoot + "/read", "native activity read route");
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                history = body.RootElement.TryGetProperty("eventHistory", out _);
                going = body.RootElement.TryGetProperty("eventGoingPage", out _);
                pollHistory = body.RootElement.TryGetProperty("pollHistory", out _);
            }
            else
            {
                Check(request.Method == HttpMethod.Get && request.RequestUri.Host == Origin.Host, "relay activity read route");
                history = path == EventPath + "history";
                going = path == EventPath + "going";
                pollHistory = path == ActivityPath && request.RequestUri.Query.Contains("&pollId=", StringComparison.Ordinal);
                Check(history || going || path == ActivityPath, "expected relay activity path");
                if (going)
                    return Response(new { schemaVersion = 1, activitySource = upstreamSource, scopeType, scopeId,
                        eventId = EventId, goingDisplayNames = Array.Empty<string>(), goingAccountsComplete = true,
                        goingNamesComplete = true, nextGoingAfter = (string?)null });
            }

            var item = EventRow(PollTime.AddHours(history ? -1 : 1), response: "GOING");
            item["timeZone"] = "+08:00";
            if (native) item["kind"] = "EVENT";
            var events = pollHistory ? Array.Empty<Dictionary<string, object?>>() : new[] { item };
            object organization = history && !native
                ? new { scopeType, scopeId, serverTime = PollTime, events, nextEventHistory = (object?)null }
                : new { scopeType, scopeId, serverTime = PollTime, viewerCapabilities = capabilities,
                    polls = new[] { poll }, events };
            var organizations = new[] { organization };
            return history || pollHistory || going
                ? Response(new { schemaVersion = 1, complete = true, activitySource = upstreamSource, organizations })
                : Response(new { schemaVersion = 1, complete = true, organizations });
        };

        async Task<JsonElement> ReadPage(object payload)
        {
            var data = Ok(await fixture.DispatchAsync(Read, payload));
            Check(data.GetProperty("activitySource").ValueEquals(expectedSource), "top-level source follows the host route");
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            return data.GetProperty("organizations")[0];
        }

        var main = await ReadPage(new { schemaVersion = 1, scopeRef });
        Check(main.GetProperty("events")[0].GetProperty("viewerResponse").ValueEquals("GOING"), "joined schedules come from the main read");
        var polls = await ReadPage(new { schemaVersion = 1, scopeRef, pollHistory = new { createdAt = PollTime, pollId = PollId } });
        Check(polls.GetProperty("events").GetArrayLength() == 0, "poll history fixture was requested");
        var history = await ReadPage(new { schemaVersion = 1, scopeRef, eventHistory = new { } });
        Check(!history.TryGetProperty("polls", out _), "event history fixture was requested");
        var going = await ReadPage(new { schemaVersion = 1, scopeRef, eventGoingPage = new { eventId = EventId } });
        Check(!going.TryGetProperty("polls", out _), "going page was wrapped for the client");
    }
}
