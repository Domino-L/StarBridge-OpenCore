using System.Net;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;
using LegacyInbox = StarBridge.HostRuntime.Tests.Legacy073.Account.AccountSafetyClient;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string ReadInbox = "notificationInbox.read";
    private const string MarkInbox = "notificationInbox.markRead";

    internal static async Task<JsonElement> ReadTradeBridgeInboxAsync(object[] scmRows, NotificationItemContract[] relayRows)
    {
        using var scm = new WireHandler
        {
            Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, "/app-api/member/message/page?pageNo=1&pageSize=50", activityVersion: false);
                return Response(new { code = 0, data = new { list = scmRows, total = scmRows.Length } });
            }
        };
        using var fixture = new Fixture(scmWire: scm);
        await fixture.AttachAsync();
        var negotiated = false;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: true);
            negotiated = true;
            return Response(new NotificationInboxContract(relayRows, relayRows.Length, 0, PollTime));
        };
        typeof(ScmAccountBridgeHost).GetMethod("ConfirmHallSubscription", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(fixture.Host, ["inbox"]);
        var payload = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
        Check(payload.EnumerateObject().Select(field => field.Name).Order(StringComparer.Ordinal).SequenceEqual(
            new[] { "items", "schemaVersion", "scmPushHealthy", "unreadCount", "updatedAt" }),
            "BUILD128 FIX3: attached legacy inbox preserves its full field set with Hall ready");
        var modern = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1, includeSources = true }));
        Check(modern.GetProperty("hallInboxReady").GetBoolean() &&
            modern.GetProperty("sources").GetProperty("scm").GetProperty("ok").GetBoolean(),
            "BUILD128 FIX3: attached inbox provides source status when the client requests it");
        Check(negotiated, "Trade references pass through the attached activity inbox projection");
        return payload;
    }

    private static async Task Build128Fix3ShortActivityReceiptAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        await fixture.AttachAsync();
        var activity = FixtureActivityInbox().Items[0];
        var other = activity with { NotificationId = "activity:fixture-second" };
        var reads = 0;
        var writes = 0;
        fixture.Wire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Get)
            {
                ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: true);
                reads++;
                var first = writes > 0 ? activity with { ReadAt = PollTime } : activity;
                return Response(new NotificationInboxContract([first, other], writes > 0 ? 1 : 2, 0, PollTime));
            }
            ExpectRequest(request, HttpMethod.Post, ActivityNotificationReadPath, activityVersion: true);
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var ids = body.RootElement.Deserialize<NotificationReadRequestContract>(Json)!.NotificationIds;
            Check(ids.SequenceEqual([activity.NotificationId, other.NotificationId]),
                "the activity mark submits each eligible ID once");
            writes++;
            return Response(new NotificationReadResponseContract(1, PollTime));
        };
        var inbox = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1, includeSources = true }));
        var references = inbox.GetProperty("items").EnumerateArray().Select(row => row.GetProperty("reference").GetString()).ToArray();
        var result = Ok(await fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references, includeResults = true }));
        var receipts = result.GetProperty("results").EnumerateArray().ToArray();
        Check(!result.GetProperty("confirmed").GetBoolean() && writes == 1 && reads == 2 &&
            receipts[0].GetProperty("confirmed").GetBoolean() && !receipts[1].GetProperty("confirmed").GetBoolean(),
            "the fenced activity readback identifies the confirmed row after a short receipt");
    }

    private static NotificationItemContract[] OrdinaryInboxRows() =>
    [
        new("unread", "safety", "normal", "Fixture unread", "Body", PollTime, null, "Open", "safety", null, "", ""),
        new("read", "safety", "high", "Fixture read", "Body", PollTime.AddMinutes(1), PollTime, "", "", null, "", ""),
        new("chat", "friends", "normal", "Fixture chat", "", PollTime, null, "", "friend_chat", null, "", "")
    ];

    private static async Task ClosedInboxMatches073WithoutActivityLockAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        var page = new { schemaVersion = 1, scopeRef = await fixture.OpenAsync() };
        fixture.Wire.Reply = _ => Response(null, HttpStatusCode.ServiceUnavailable);
        Error(await fixture.DispatchAsync(Read, page), "activities.unavailable");
        var ordinary = new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime);
        var status = HttpStatusCode.OK;
        var actualRequests = new List<string>();
        var legacyRequests = new List<string>();
        HttpResponseMessage Reply(HttpRequestMessage request, List<string> requests)
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: false);
            Check(request.Content is null, "ordinary inbox GET has no body");
            requests.Add(request.RequestUri!.PathAndQuery);
            return Response(status == HttpStatusCode.OK ? ordinary : null, status);
        }
        fixture.Wire.Reply = request => Reply(request, actualRequests);
        using var legacy = new LegacyInbox(Origin, new WireHandler { Reply = request => Reply(request, legacyRequests) });
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        var token = timeout.Token;
        var gate = fixture.Host.ActivityRegistrationGate!;
        var acquired = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var held = Task.Run(() =>
        {
            lock (gate)
            {
                acquired.TrySetResult();
                release.Task.GetAwaiter().GetResult();
            }
        });
        try
        {
            await acquired.Task.WaitAsync(token);
            foreach (var variant in new[] { HttpStatusCode.OK, HttpStatusCode.Unauthorized,
                         HttpStatusCode.Forbidden, HttpStatusCode.ServiceUnavailable })
            {
                status = variant;
                var actual = await Task.Run(() => fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 })).WaitAsync(token);
                try
                {
                    var reference = await legacy.ReadInboxAsync(FixtureBearer, token);
                    var expected = JsonSerializer.SerializeToElement(
                        LegacyInbox.Project(fixture.Host.CurrentContext!, reference, [], false), Json);
                    Check(JsonNode.DeepEquals(Normalize(Ok(actual)), Normalize(expected)),
                        "closed inbox matches the 0.7.3 projection after normalizing random references");
                }
                catch (AccountBridgeHostException error)
                {
                    Error(actual, error.Code);
                    Check(actual.Error!.Retryable == error.Retryable, "ordinary failure preserves retryability");
                }
            }
            Check(actualRequests.SequenceEqual(legacyRequests) && actualRequests.Count == 4,
                "the same requests complete while the activity gate is held");
        }
        finally
        {
            release.TrySetResult();
            await held;
        }

        static JsonNode Normalize(JsonElement payload)
        {
            var normalized = JsonNode.Parse(payload.GetRawText())!;
            foreach (var row in normalized["items"]!.AsArray())
            {
                Check(Guid.TryParseExact(row!["reference"]!.GetValue<string>(), "N", out _), "legacy reference format");
                row["reference"] = "normalized";
            }
            return normalized;
        }
    }

    private static async Task InboxFallsBackToOrdinaryBeforeWritingRevokedProjectionAsync()
    {
        foreach (var deleteAccount in new[] { false, true })
        foreach (var pauseWriter in new[] { false, true })
        {
            using var fixture = new Fixture(profileRead: false);
            var page = new { schemaVersion = 1, scopeRef = await fixture.AttachAsync() };
            var beforeWrite = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var resumeWriter = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            PauseActivityReply? paused = null;
            fixture.Wire.Reply = request => request.RequestUri!.AbsolutePath switch
            {
                "/api/notifications" => Response(new NotificationInboxContract(
                    [.. FixtureActivityInbox().Items, .. OrdinaryInboxRows()], 3, 0, PollTime)),
                "/api/notifications/read" => OrdinaryConfirmation(request),
                ActivityPath when deleteAccount => Response(null, HttpStatusCode.Unauthorized),
                ActivityPath => Response(PollActivityRead(false, member: false)),
                _ => throw new InvalidOperationException("Only the ordinary notification may be marked read.")
            };

            await using var pipe = await ActivityPipe.StartAsync(fixture, async (frame, token) =>
            {
                if (frame.Name != HostReady || frame.MessageType != BridgeMessageTypes.Response) return;
                beforeWrite.TrySetResult();
                await resumeWriter.Task.WaitAsync(token);
            }, inner => paused = new PauseActivityReply(inner, ReadInbox));
            string? readyId = null;
            var generation = fixture.Host.Generation;
            try
            {
                if (pauseWriter)
                {
                    readyId = await pipe.SendAsync(HostReady, new { schemaVersion = 1 });
                    await beforeWrite.Task.WaitAsync(pipe.Token);
                }
                var request = await pipe.SendAsync(ReadInbox, new { schemaVersion = 1 });
                var selected = await paused!.Dispatched.Task.WaitAsync(pipe.Token);
                var projected = Ok(selected.Response).GetProperty("items").EnumerateArray()
                    .Single(x => x.GetProperty("category").ValueEquals("activities"));
                Check(projected.GetProperty("pollId").ValueEquals(PollId) &&
                    StarBridge.HostRuntime.ActivityResponseDelivery.For(selected.Response)?.IsCurrent() == true, "the dispatch assembled an authorized activity projection");
                if (pauseWriter) paused.Release.TrySetResult();
                var revoked = await fixture.DispatchAsync(Read, page);
                if (deleteAccount) Error(revoked, "activities.unauthenticated");
                else Check(Ok(revoked).GetProperty("organizations").GetArrayLength() == 0, "the activity read revoked membership");
                paused.Release.TrySetResult();
                resumeWriter.TrySetResult();
                if (readyId is not null) CheckHostReady(await pipe.ReceiveAsync(readyId), generation);
                var response = Ok(await pipe.ReceiveAsync(request));
                var rows = response.GetProperty("items");
                Check(rows.GetArrayLength() == 2 && response.GetProperty("unreadCount").GetInt32() == 1 &&
                    rows.EnumerateArray().All(x => x.GetProperty("category").ValueEquals("safety") &&
                        !x.TryGetProperty("pollId", out _) && !x.TryGetProperty("actionEntityId", out _)),
                    "the frame keeps only the ordinary projection and its unread count");
                var reference = rows[1].GetProperty("reference").GetString();
                Check(Ok(await pipe.RoundTripAsync(MarkInbox, new { schemaVersion = 1, references = new[] { reference } }))
                    .GetProperty("confirmed").GetBoolean(), "ordinary references remain usable");
            }
            finally
            {
                paused?.Dispose();
                resumeWriter.TrySetResult();
            }
        }

        static HttpResponseMessage OrdinaryConfirmation(HttpRequestMessage request)
        {
            ExpectRequest(request, HttpMethod.Post, "/api/notifications/read", activityVersion: false);
            return Response(new NotificationReadResponseContract(1, PollTime));
        }
    }
}
