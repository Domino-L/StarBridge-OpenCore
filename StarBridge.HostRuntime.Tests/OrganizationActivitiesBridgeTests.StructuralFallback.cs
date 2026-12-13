using System.Net;
using System.Net.Http;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;
using LegacyInbox = StarBridge.HostRuntime.Tests.Legacy073.Account.AccountSafetyClient;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task ColdInboxRequestMatches073Async()
    {
        using var fixture = new Fixture(profileRead: false);
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
        var scopeRef = await fixture.OpenAsync();
        Check(!fixture.Host.HasAttachedActivities && fixture.ActivityClock.TimerCreations == 0,
            "registration alone creates neither a module nor a reminder timer");
        string? actual = null, baseline = null;
        var inbox = new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime);
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: false);
            actual = RequestWire(request);
            return Response(inbox);
        };
        using var reference = new LegacyInbox(Origin, new WireHandler
        {
            Reply = request => { baseline = RequestWire(request); return Response(inbox); }
        });
        _ = await reference.ReadInboxAsync(FixtureBearer, default);
        Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
        Check(actual is not null && actual == baseline && !File.Exists(ReminderFile(fixture)),
            "the first inbox GET matches the 0.7.3 method, URL, headers, and empty body");
        Error(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }), "activities.unavailable");
    }

    private static string RequestWire(HttpRequestMessage request) => request.Method.Method + " " +
        request.RequestUri!.AbsoluteUri + "\n" +
        string.Join("\n", request.Headers.OrderBy(header => header.Key, StringComparer.Ordinal)
            .Select(header => header.Key + "=" + string.Join(",", header.Value))) +
        "\n" + (request.Content is null ? "" : "<body>");

    private static Task SessionRetirementDetachesActivitiesAsync() => VerifyStructuralDetachAsync("session", null);
    private static Task AccountReplacementDetachesActivitiesAsync() => VerifyStructuralDetachAsync("replacement", null);
    private static Task UnauthorizedDetachesActivitiesAsync() => VerifyStructuralDetachAsync("401", HttpStatusCode.Unauthorized);
    private static Task UnsupportedDetachesActivitiesAsync() => VerifyStructuralDetachAsync("404", HttpStatusCode.NotFound);
    private static Task ConfirmedClosureDetachesActivitiesAsync() => VerifyStructuralDetachAsync("503", HttpStatusCode.ServiceUnavailable);

    private static async Task VerifyStructuralDetachAsync(string reason, HttpStatusCode? status)
    {
        foreach (var timing in new[] { "selected", "started" })
        {
            var relayWaits = 0;
            using var waitWire = new WireHandler { Reply = request =>
            {
                ExpectRequest(request, HttpMethod.Get, "/api/social/activity?instance=&after=-1&waitSeconds=8", activityVersion: false);
                relayWaits++;
                return Response(new { instanceId = new string('d', 32), version = 7 });
            }};
            var friends = new FriendsReader(Origin, waitWire);
            using var fixture = new Fixture(profileRead: false, friends: friends);
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
            var scopeRef = await fixture.AttachAsync();
            var page = new { schemaVersion = 1, scopeRef };
            byte[]? fileBefore = null;
            if (timing == "started")
            {
                fixture.Wire.Reply = request =>
                {
                    ExpectRequest(request, HttpMethod.Get, ActivityPath);
                    return Response(PollActivityRead(false));
                };
                Ok(await fixture.DispatchAsync(Read, page));
                Ok(await fixture.DispatchAsync(SetReminder, new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = false }));
                fileBefore = File.ReadAllBytes(ReminderFile(fixture));
                fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            }

            var pendingTransport = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            var frameStarted = new TaskCompletionSource<BridgeEnvelope>(TaskCreationOptions.RunContinuationsAsynchronously);
            var resumeFrame = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var ordinary = new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime);
            var retired = false;
            var forbiddenRequests = 0;
            fixture.Wire.Send = async (request, token) =>
            {
                switch (request.RequestUri!.AbsolutePath)
                {
                    case "/api/notifications":
                        ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: !retired);
                        return retired ? Response(ordinary) :
                            Response(ordinary with { Items = [.. ordinary.Items, .. FixtureActivityInbox().Items] });
                    default:
                        if (retired)
                        {
                            Interlocked.Increment(ref forbiddenRequests);
                            throw new InvalidOperationException("An activity request escaped retirement.");
                        }
                        if (request.RequestUri.AbsolutePath == ActivityPath) return Response(null, status!.Value);
                        ExpectRequest(request, HttpMethod.Get, CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                        pendingTransport.TrySetResult(token);
                        await Task.Delay(Timeout.InfiniteTimeSpan, token);
                        throw new InvalidOperationException("A retired HTTP request must be cancelled.");
                }
            };

            PauseActivityReply? selected = null;
            await using var pipe = await ActivityPipe.StartAsync(fixture, async (frame, token) =>
            {
                if (timing != "started" || frame.Name != ReadInbox || frame.MessageType != BridgeMessageTypes.Response)
                    return;
                frameStarted.TrySetResult(frame);
                await resumeFrame.Task.WaitAsync(token);
            }, timing == "selected" ? inner => selected = new PauseActivityReply(inner, ReadInbox) : null);
            try
            {
                var pending = fixture.DispatchAsync(ReadPermissions, page);
                var http = await pendingTransport.Task.WaitAsync(pipe.Token);
                var id = await pipe.SendAsync(ReadInbox, new { schemaVersion = 1 });
                var frame = selected is null
                    ? await frameStarted.Task.WaitAsync(pipe.Token)
                    : (await selected.Dispatched.Task.WaitAsync(pipe.Token)).Response;
                Check(HasActivity(frame), reason + " starts with a merged activity frame");

                var retirement = Task.Run(async () =>
                {
                    if (reason == "session") fixture.RetireSession();
                    else if (reason == "replacement") fixture.ChangeAccount();
                    else
                    {
                        var failure = await fixture.DispatchAsync(Read, page);
                        Check(failure.Status == BridgeResponseStatuses.Error, reason + " confirms a negative availability response");
                    }
                });
                var detached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                using var cancellation = http.Register(() => detached.TrySetResult());
                await detached.Task.WaitAsync(pipe.Token);
                resumeFrame.TrySetResult();
                await retirement.WaitAsync(pipe.Token);
                retired = true;
                Check(!fixture.Host.HasAttachedActivities && http.IsCancellationRequested,
                    reason + " atomically removes the module and cancels an HTTP request");
                Check(!HasActivity(await pending.WaitAsync(pipe.Token)), "retired HTTP data does not reach the bridge");
                if (selected is null)
                {
                    Check(HasActivity(await pipe.ReceiveAsync(id)), "the frame already in the writer finishes");
                }
                else
                {
                    selected.Release.TrySetResult();
                    Check(!HasActivity(await pipe.ReceiveAsync(id)), "a selected but unwritten frame carries no retired activities");
                }
                await pipe.AssertReadyAsync();

                if (reason == "session") fixture.ChangeAccount();
                _ = await fixture.DispatchAsync(Read, page);
                var reread = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
                Check(reread.GetProperty("items").GetArrayLength() == 2 && reread.GetProperty("unreadCount").GetInt32() == 1,
                    "the ordinary inbox resumes with its 0.7.3 projection");
                if (reason == "replacement" || reason == "session") Check(!fixture.Host.HasAttachedActivities, "account publication does not attach");
                var social = Ok(await fixture.DispatchAsync("social.wait", new { schemaVersion = 1, instance = "", version = -1 }));
                Check(social.GetProperty("instance").ValueEquals(new string('d', 32)) &&
                    social.GetProperty("version").GetInt64() == 7 && relayWaits == 1,
                    "social wait resumes with the 0.7.3 request and cursor");
                Check(forbiddenRequests == 0, "retirement admits no new activity request");
                Check(fileBefore is null ? !File.Exists(ReminderFile(fixture)) :
                    File.ReadAllBytes(ReminderFile(fixture)).SequenceEqual(fileBefore), "retirement does not write the reminder file");
            }
            finally
            {
                selected?.Dispose();
                resumeFrame.TrySetResult();
            }
        }

        static bool HasActivity(BridgeEnvelope response) =>
            response.Payload.ValueKind == JsonValueKind.Object &&
            response.Payload.TryGetProperty("items", out var rows) &&
            rows.EnumerateArray().Any(row => row.GetProperty("category").ValueEquals("activities"));
    }

    private static async Task AccountReplacementFencesFirstAttachmentAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        var page = new { schemaVersion = 1, scopeRef = await fixture.OpenAsync() };
        var beforePublish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Host.BeforeActivityAttachmentPublished = () =>
        {
            beforePublish.TrySetResult();
            resume.Task.WaitAsync(deadline.Token).GetAwaiter().GetResult();
        };
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            return Response(PollActivityRead(false));
        };
        var oldPage = Task.Run(() => fixture.DispatchAsync(Read, page));
        var retirementReached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Host.BeforeActivitySessionRetired = () => retirementReached.TrySetResult();
        var originalGeneration = fixture.Host.Generation;
        Task replacement = Task.CompletedTask;
        try
        {
            await beforePublish.Task.WaitAsync(deadline.Token);
            replacement = Task.Run(() => fixture.ChangeAccount());
            await retirementReached.Task.WaitAsync(deadline.Token);
            Check(!replacement.IsCompleted && fixture.Host.Generation == originalGeneration,
                "replacement cannot pass the retirement gate while first attachment is being published");
        }
        finally
        {
            resume.TrySetResult();
            await Task.WhenAll(oldPage, replacement).WaitAsync(deadline.Token);
        }
        Check(!fixture.Host.HasAttachedActivities, "the old first page does not attach for the new owner");
        var reads = 0;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, "/api/notifications", activityVersion: false);
            reads++;
            return Response(new NotificationInboxContract(OrdinaryInboxRows(), 2, 0, PollTime));
        };
        var inbox = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
        Check(reads == 1 && inbox.GetProperty("items").GetArrayLength() == 2,
            "the new account uses the unaugmented inbox before its own first activity page");
    }
}
