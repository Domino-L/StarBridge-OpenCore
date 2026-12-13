using System.Net;
using System.Net.WebSockets;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task ReconnectedActivityEntrypointsRespectAuthorityAsync()
    {
        foreach (var (signal, code) in new[]
        {
            ("closed", "activities.unavailable"),
            ("old-relay", "activities.upgradeRequired"),
            ("no-version", "activities.upgradeRequired"),
            ("deleted", "activities.unauthenticated"),
            ("missing-first-page", "activities.scopeRequired"),
            ("missing-history", "activities.scopeRequired"),
            ("forbidden", "activities.scopeRequired")
        })
        {
            using var relay = new ActivityHandshakeFixture(profileRead: false);
            var fixture = relay.HostFixture;
            var invalidations = 0;
            var firstInvalidation = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            fixture.Runtime.EventReady += frame =>
            {
                if (frame.Name != Invalidation) return;
                Interlocked.Increment(ref invalidations);
                firstInvalidation.TrySetResult();
            };
            var scopeRef = await fixture.AttachAsync();
            var page = new { schemaVersion = 1, scopeRef };
            var history = new { schemaVersion = 1, scopeRef, pollHistory = new { createdAt = PollTime, pollId = PollId } };
            using var first = await relay.ConnectAsync();
            await relay.HandshakeAsync(first, "ready");
            await relay.ReadConnectedAsync();
            await firstInvalidation.Task.WaitAsync(relay.Token);

            var activityRequests = 0;
            var ordinaryWrites = 0;
            var learn = false;
            fixture.Wire.Reply = request =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (request.Headers.Contains(VersionHeader)) activityRequests++;
                if (path == "/api/notifications")
                {
                    var inbox = FixtureActivityInbox();
                    NotificationItemContract[] activities = request.Headers.Contains(VersionHeader) ? inbox.Items : [];
                    return Response(new NotificationInboxContract([.. activities,
                        new("ordinary", "safety", "normal", "Fixture", "", PollTime, null, "", "", null, "", "")
                    ], 2, 0, PollTime));
                }
                if (path == "/api/notifications/read")
                {
                    ExpectRequest(request, HttpMethod.Post, path, activityVersion: false);
                    ordinaryWrites++;
                    return Response(new NotificationReadResponseContract(1, PollTime));
                }
                if (path != ActivityPath || request.Method != HttpMethod.Get)
                    throw new InvalidOperationException("A blocked activity request left the host.");
                return !learn ? Response(PollActivityRead(false)) : signal switch
                {
                    "closed" => Response(null, HttpStatusCode.ServiceUnavailable),
                    "old-relay" => Response(null, HttpStatusCode.NotFound),
                    "no-version" => Response(new { schemaVersion = 0 }),
                    "deleted" => Response(null, HttpStatusCode.Unauthorized),
                    "forbidden" => Response(new { code = "ACTIVITIES_SCOPE_REQUIRED" }, HttpStatusCode.Forbidden),
                    _ => Response(PollActivityRead(false, member: false))
                };
            };

            Ok(await fixture.DispatchAsync(Read, page));
            var items = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 })).GetProperty("items");
            var references = items.EnumerateArray().ToDictionary(row => row.GetProperty("category").GetString()!,
                row => row.GetProperty("reference").GetString()!);
            learn = true;
            var denial = await fixture.DispatchAsync(Read, signal == "missing-history" ? (object)history : page);
            if (signal.StartsWith("missing-", StringComparison.Ordinal))
                Check(Ok(denial).GetProperty("organizations").GetArrayLength() == 0, signal);
            else Error(denial, code, signal);

            var before = activityRequests;
            await first.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
            using var second = await relay.ConnectAsync();
            await relay.HandshakeAsync(second, "resumed");
            await relay.ReadConnectedAsync();
            Check(invalidations == 1, signal + " suppresses the reconnect invalidation");
            Check(activityRequests == before, signal + " reconnect sends no activity request");

            async Task BlockedAsync(string method, object body)
            {
                Error(await fixture.DispatchAsync(method, body), code, signal + " " + method);
                Check(activityRequests == before, signal + " " + method + " sends zero activity requests");
            }

            await BlockedAsync(Read, page);
            await BlockedAsync(Read, history);
            foreach (var (_, method, _, command) in PollIntents())
                await BlockedAsync(method, new { schemaVersion = 1, scopeRef, command });
            await BlockedAsync(ReadPermissions, page);
            await BlockedAsync(SavePermissions, new { schemaVersion = 1, scopeRef, activityPermissions = Edit("old", "old") });
            await BlockedAsync("notificationInbox.resolveActivity", new { schemaVersion = 1, reference = references["activities"] });
            var mixed = new { schemaVersion = 1, references = references.Values.ToArray() };
            if (fixture.Host.HasAttachedActivities)
                await BlockedAsync("notificationInbox.markRead", mixed);
            else
            {
                Error(await fixture.DispatchAsync("notificationInbox.markRead", mixed), "notificationInbox.invalid_request");
                Ok(await fixture.DispatchAsync("notificationInbox.markRead", new { schemaVersion = 1, references = new[] { references["safety"] } }));
                Check(activityRequests == before, signal + " rejects the retired reference and accepts the ordinary reference");
            }
            Check(ordinaryWrites == 1, signal + " keeps the ordinary confirmation");
            var refreshed = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 }));
            Check(activityRequests == before && refreshed.GetProperty("items").GetArrayLength() == 1,
                signal + " keeps the ordinary inbox without the activity augmentation");

            if (code == "activities.scopeRequired")
            {
                var caseVariant = await fixture.OpenAsync(scopeId: CommunityCode.ToUpperInvariant());
                await BlockedAsync(ReadPermissions, new { schemaVersion = 1, scopeRef = caseVariant });
            }

            fixture.ChangeAccount();
            var next = new { schemaVersion = 1, scopeRef = await fixture.OpenAsync(openIntent: true) };
            if (code == "activities.upgradeRequired")
            {
                // 11-20: unsupported evidence belongs to one account session; the new owner probes exactly once.
                Error(await fixture.DispatchAsync(Read, next), code, signal + " new owner probe");
                Check(activityRequests == before + 1, signal + " new owner probes once instead of inheriting the old 404");
                before = activityRequests;
                await BlockedAsync(Read, next);
            }
            else
            {
                learn = false;
                Ok(await fixture.DispatchAsync(Read, next));
                Check(activityRequests == before + 1, signal + " clears the previous owner's authority state");
            }
        }
    }

    private static async Task RevocationSuppressesPermissionsConflictReadBackAsync()
    {
        foreach (var status in new[] { HttpStatusCode.ServiceUnavailable, HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden, HttpStatusCode.NotFound })
        {
            using var fixture = new Fixture(profileRead: false);
            var scopeRef = await fixture.AttachAsync();
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var readBacks = 0;
            fixture.Wire.Send = (request, token) =>
            {
                if (request.Method == HttpMethod.Post)
                {
                    ExpectRequest(request, HttpMethod.Post, CommunityPermissionsPath);
                    entered.TrySetResult();
                    return release.Task.WaitAsync(token);
                }
                if (request.RequestUri!.AbsolutePath == ActivityPath)
                    return Task.FromResult(Response(status == HttpStatusCode.Forbidden ? new { code = "ACTIVITIES_SCOPE_REQUIRED" } : null, status));
                Interlocked.Increment(ref readBacks);
                return Task.FromResult(Response(Projection("private", "fixture")));
            };
            var pending = fixture.DispatchAsync(SavePermissions, new
            {
                schemaVersion = 1, scopeRef, activityPermissions = Edit("old", "old")
            });
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var denial = await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef });
            try { Check(denial.Status == BridgeResponseStatuses.Error, "the real GET establishes denial before conflict handling"); }
            finally { release.TrySetResult(Response(new { code = "ACTIVITY_PERMISSIONS_CONFLICT" }, HttpStatusCode.Conflict)); }
            Error(await pending.WaitAsync(TimeSpan.FromSeconds(5)), denial.Error!.Code);
            Check(readBacks == 0, "the conflict read-back sends zero requests after revocation");
        }
    }

    private static async Task LateUnauthorizedAfterReconnectBlocksActivityRequestsAsync()
    {
        foreach (var replaceSession in new[] { false, true })
        {
            using var relay = new ActivityHandshakeFixture(profileRead: false);
            var fixture = relay.HostFixture;
            using var first = await relay.ConnectAsync();
            await relay.HandshakeAsync(first, "ready");
            await relay.ReadConnectedAsync();
            var page = new { schemaVersion = 1, scopeRef = await fixture.OpenAsync() };
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var reads = 0;
            fixture.Wire.Send = (request, _) =>
            {
                ExpectRequest(request, HttpMethod.Get, ActivityPath);
                if (Interlocked.Increment(ref reads) > 1) return Task.FromResult(Response(PollActivityRead(false)));
                entered.TrySetResult();
                return release.Task;
            };
            var pending = fixture.DispatchAsync(Read, page);
            try
            {
                await entered.Task.WaitAsync(relay.Token);
                await first.CloseOutputAsync((WebSocketCloseStatus)4000, "fixture reconnect", relay.Token);
                using var second = await relay.ConnectAsync();
                await relay.HandshakeAsync(second, "resumed");
                await relay.ReadConnectedAsync();
                if (replaceSession) fixture.ChangeAccount("fixture-owner");
            }
            finally { release.TrySetResult(Response(null, HttpStatusCode.Unauthorized)); }
            await pending.WaitAsync(relay.Token);
            var next = await fixture.DispatchAsync(Read, replaceSession
                ? new { schemaVersion = 1, scopeRef = await fixture.OpenAsync() } : page);
            if (replaceSession) Ok(next);
            else Error(next, "activities.unauthenticated");
            Check(reads == (replaceSession ? 2 : 1), "only the current session records the late 401");
        }
    }

    private static async Task ManagementAndInboxDenialsKeepActivityAuthorityAsync()
    {
        using var fixture = new Fixture(profileRead: false);
        var clock = fixture.ActivityClock;
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
        var scopeRef = await fixture.OpenAsync();
        var page = new { schemaVersion = 1, scopeRef };
        var calls = 0;
        fixture.Wire.Reply = request => request.RequestUri!.AbsolutePath switch
        {
            ActivityPath when ++calls == 1 => Response(PollActivityRead(false, closesAt: PollTime.AddHours(2))),
            ActivityPath => Response(PollActivityRead(false, closesAt: PollTime.AddHours(2))),
            "/api/notifications" => Response(FixtureActivityInbox()),
            _ => Response(new { code = "ACTIVITIES_SCOPE_REQUIRED" }, HttpStatusCode.Forbidden)
        };
        var reminder = new { schemaVersion = 1, scopeRef, pollId = PollId };
        Ok(await fixture.DispatchAsync(Read, page));
        var before = Ok(await fixture.DispatchAsync(ReadReminder, reminder));
        Check(before.GetProperty("available").GetBoolean() && clock.TimerArmed, "ordinary member has reminder authority");
        Error(await fixture.DispatchAsync(ReadPermissions, page), "communities.notAllowed");
        Error(await fixture.DispatchAsync(SavePermissions, new { schemaVersion = 1, scopeRef, activityPermissions = Edit("r", "f") }),
            "communities.notAllowed");
        var item = Ok(await fixture.DispatchAsync("notificationInbox.read", new { schemaVersion = 1 })).GetProperty("items")[0];
        Error(await fixture.DispatchAsync("notificationInbox.markRead", new
        {
            schemaVersion = 1, references = new[] { item.GetProperty("reference").GetString() }
        }), "activities.scopeRequired");
        Check(clock.TimerArmed && Ok(await fixture.DispatchAsync(ReadReminder, reminder)).GetProperty("available").GetBoolean(),
            "the three denied operations do not retire reminder authority");
        var polls = Ok(await fixture.DispatchAsync(Read, page)).GetProperty("organizations")[0].GetProperty("polls");
        Check(polls[0].GetProperty("pollId").GetString() == PollId && calls == 2,
            "the ordinary member still reads the poll after the management denials");
        Error(await fixture.DispatchAsync(ReadPermissions, page), "communities.notAllowed");
    }

    private static object NamedPollProjection() => new
    {
        schemaVersion = 1, complete = true,
        organizations = new[] { new
        {
            scopeType = "COMMUNITY", scopeId = CommunityCode, serverTime = PollTime,
            viewerCapabilities = new { canCreatePoll = false, canCreateEvent = false },
            polls = new[] { new
            {
                pollId = PollId, pollRevision = 1, status = "ENDED", closesAt = PollTime.AddMinutes(10),
                viewerHasVoted = true, canVote = false, title = "Synthetic private projection",
                options = new[] { new { label = "A", voterNames = new[] { "Fixture display name" } } }
            } },
            events = Array.Empty<object>()
        } }
    };

    private static async Task RejectActivityHttpProjectionAfterRevocationAsync()
    {
        foreach (var deleted in new[] { false, true })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var body = new { schemaVersion = 1, scopeRef };
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sends = 0;
            fixture.Wire.Send = (_, token) =>
            {
                if (Interlocked.Increment(ref sends) != 1)
                    return Task.FromResult(deleted ? Response(null, HttpStatusCode.Unauthorized) :
                        Response(PollActivityRead(false, member: false)));
                entered.TrySetResult();
                return release.Task.WaitAsync(token);
            };
            await using var pipe = await ActivityPipe.StartAsync(fixture);
            var pending = pipe.RoundTripAsync(Read, body);
            await entered.Task.WaitAsync(pipe.Token);
            BridgeEnvelope late;
            try
            {
                var revoked = await fixture.DispatchAsync(Read, body);
                if (deleted) Error(revoked, "activities.unauthenticated");
                else Check(Ok(revoked).GetProperty("organizations").GetArrayLength() == 0, "the newer reply revokes membership");
            }
            finally
            {
                release.TrySetResult(Response(NamedPollProjection()));
                late = await pending;
            }
            Error(late, deleted ? "activities.unauthenticated" : "activities.scopeRequired");
            Check(sends == 2, "neither the old projection nor its named voters left the pipe");
        }
    }

    private static async Task RejectSelectedActivityProjectionAfterRevocationAsync()
    {
        foreach (var deleted in new[] { false, true })
        {
            using var fixture = new Fixture();
            var scopeRef = await fixture.AttachAsync();
            var body = new { schemaVersion = 1, scopeRef };
            var sends = 0;
            fixture.Wire.Reply = _ => Interlocked.Increment(ref sends) == 1 ? Response(NamedPollProjection()) :
                deleted ? Response(null, HttpStatusCode.Unauthorized) : Response(PollActivityRead(false, member: false));
            PauseActivityReply? paused = null;
            await using var pipe = await ActivityPipe.StartAsync(fixture, wrapDispatcher: inner => paused = new(inner, Read));
            var id = await pipe.SendAsync(Read, body);
            using var pause = paused!;
            var frame = (await pause.Dispatched.Task.WaitAsync(pipe.Token)).Response;
            Check(Ok(frame).GetProperty("organizations")[0].GetProperty("polls")[0].GetProperty("options")[0]
                .GetProperty("voterNames").GetArrayLength() == 1, "the selected frame actually contains the private projection");
            var revoked = await fixture.DispatchAsync(Read, body);
            if (deleted) Error(revoked, "activities.unauthenticated");
            else Check(Ok(revoked).GetProperty("organizations").GetArrayLength() == 0, "the newer reply revokes membership");
            pause.Release.TrySetResult();
            Error(await pipe.ReceiveAsync(id), "activities.staleScope");
            Check(sends == 2, "the selected but unwritten frame exposes no named voters");
        }
    }
}
