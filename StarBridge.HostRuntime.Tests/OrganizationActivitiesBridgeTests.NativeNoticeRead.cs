using System.Net;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string NativePollNoticeKey = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    private const string NativeEventNoticeKey = "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789";

    private static IEnumerable<(string Name, Func<Task> Test)> NativeNoticeReadCases()
    {
        yield return (nameof(NativeNoticeReadSynchronizesHostsAsync), NativeNoticeReadSynchronizesHostsAsync);
        yield return (nameof(NativeNoticeLateReadKeepsAcknowledgedMarkAsync), NativeNoticeLateReadKeepsAcknowledgedMarkAsync);
        yield return (nameof(NativeNoticeMarkFailuresLeaveUnreadAsync), NativeNoticeMarkFailuresLeaveUnreadAsync);
        yield return (nameof(NativeNoticeMark401DetachesActivityBridgeAsync), NativeNoticeMark401DetachesActivityBridgeAsync);
        yield return (nameof(NativeNoticeMark403KeepsActivityBridgeAsync), NativeNoticeMark403KeepsActivityBridgeAsync);
        yield return (nameof(NativeNoticeMarkSurvivesInboxRefreshAsync), NativeNoticeMarkSurvivesInboxRefreshAsync);
        yield return (nameof(NativeNoticeCompatibilityReprobesAsync), NativeNoticeCompatibilityReprobesAsync);
    }

    internal static async Task PausedInboxKeepsJavaActivities()
    {
        var created = DateTimeOffset.UtcNow.AddMinutes(-5);
        var reads = 0;
        var writes = 0;
        var relay = 0;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications")
            {
                relay++;
                return EmptyNativeNoticeInbox();
            }
            using var json = await ReadNativeNoticeRequestAsync(request, token);
            if (request.RequestUri.AbsolutePath == NativeRoot + "/notifications/read-facts")
            {
                reads++;
                return Response(NativeNoticeFacts(created, null, created.AddMinutes(1), factCount: 2));
            }
            CheckNativeNoticeMark(request, json.RootElement);
            writes++;
            return Response(new { schemaVersion = 1, marked = 1 });
        });
        using var host = new NativeNoticeHost(wire);
        var policy = StarBridge.HostRuntime.RelayServicePolicy.Current;
        try
        {
            policy.Apply(FlutterServiceStatusTests.Modes("paused"));
            var rows = await host.ReadAsync();
            await host.MarkPollAsync(rows);
            Check(rows.Length == 2 && reads == 1 && writes == 1 && relay == 0,
                "Java activity facts and receipt work without the relay inbox");
        }
        finally { policy.Apply(FlutterServiceStatusTests.Modes("normal")); }
    }

    private static async Task NativeNoticeReadSynchronizesHostsAsync()
    {
        var createdAt = DateTimeOffset.UtcNow.AddMinutes(-5);
        var readAt = createdAt.AddMinutes(1);
        DateTimeOffset? pollReadAt = null;
        var failFactsRead = false;
        var factCount = 2;
        var writes = 0;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications") return EmptyNativeNoticeInbox();
            using var json = await ReadNativeNoticeRequestAsync(request, token);
            var body = json.RootElement;
            if (request.RequestUri.AbsolutePath == NativeRoot + "/notifications/read-facts")
            {
                Check(body.GetProperty("schemaVersion").GetInt32() == 3, "facts select v3");
                return failFactsRead ? Response(null, HttpStatusCode.ServiceUnavailable) :
                    Response(NativeNoticeFacts(createdAt, pollReadAt, readAt, factCount: factCount));
            }
            CheckNativeNoticeMark(request, body);
            writes++;
            pollReadAt = readAt;
            return Response(new { schemaVersion = 1, marked = 1 });
        });
        using var firstHost = new NativeNoticeHost(wire);
        using var secondHost = new NativeNoticeHost(wire);
        var first = await firstHost.ReadAsync();
        Check(first.Single(row => row.SourceId == PollId).ReadAt is null &&
            first.Single(row => row.SourceId != PollId).ReadAt == readAt, "nullable server readAt is projected");
        Check((await secondHost.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt is null,
            "the second host starts with the poll unread");

        factCount = 101;
        await firstHost.MarkPollAsync(await firstHost.ReadAsync());
        failFactsRead = true;
        Check((await firstHost.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt is not null,
            "a successful receipt keeps the last complete snapshot read during a fetch failure");
        failFactsRead = false;
        foreach (var host in new[] { firstHost, secondHost })
        {
            var refreshed = await host.ReadAsync();
            Check(refreshed.Length == 2 && refreshed.All(row => row.ReadAt == readAt),
                "the 100-row partial response updates read state and retains the two snapshot rows");
        }
        Check(writes == 1, "one host submitted one mark");
    }

    private static async Task NativeNoticeLateReadKeepsAcknowledgedMarkAsync()
    {
        var now = DateTimeOffset.UtcNow;
        var delayed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var reads = 0;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications") return EmptyNativeNoticeInbox();
            using var json = await ReadNativeNoticeRequestAsync(request, token);
            if (request.RequestUri.AbsolutePath == NativeRoot + "/notifications/read-facts")
            {
                var facts = NativeNoticeFacts(now);
                if (++reads == 2)
                {
                    delayed.SetResult();
                    await release.Task.WaitAsync(token);
                }
                return Response(facts);
            }
            CheckNativeNoticeMark(request, json.RootElement);
            return Response(new { schemaVersion = 1, marked = 1 });
        });
        using var host = new NativeNoticeHost(wire);
        var initial = await host.ReadAsync();
        var late = host.ReadAsync();
        await delayed.Task.WaitAsync(TimeSpan.FromSeconds(5));
        try { await host.MarkPollAsync(initial); }
        finally { release.TrySetResult(); }
        var rows = await late;
        Check(rows.Single(row => row.SourceId == PollId).ReadAt is not null &&
            rows.Single(row => row.SourceId != PollId).ReadAt is null, "a late response preserves only the acknowledged key");
    }

    private static async Task NativeNoticeMarkFailuresLeaveUnreadAsync()
    {
        var now = DateTimeOffset.UtcNow;
        var failure = "network";
        var writes = 0;
        using var wire = new NativeActivityWire(async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications") return EmptyNativeNoticeInbox();
            using var json = await ReadNativeNoticeRequestAsync(request, token);
            if (request.RequestUri.AbsolutePath == NativeRoot + "/notifications/read-facts")
            {
                Check(json.RootElement.GetProperty("schemaVersion").GetInt32() == 3, "failure must not trigger downgrade");
                return Response(NativeNoticeFacts(now));
            }
            if (failure == "short")
                Check(json.RootElement.GetProperty("noticeKeys").EnumerateArray().Select(key => key.GetString())
                    .ToHashSet().SetEquals([NativePollNoticeKey, NativeEventNoticeKey]), "short receipt covers a two-key batch");
            else CheckNativeNoticeMark(request, json.RootElement);
            writes++;
            return failure switch
            {
                "network" => throw new HttpRequestException("Synthetic notice connection failure"),
                "timeout" => throw new TaskCanceledException("Synthetic notice timeout"),
                "server" => Response(null, HttpStatusCode.BadGateway),
                "unauthorized" => Response(null, HttpStatusCode.Unauthorized),
                "zero" => Response(new { schemaVersion = 1, marked = 0 }),
                "short" => Response(new { schemaVersion = 1, marked = 1 }),
                _ => Response(new { schemaVersion = 1, marked = 2 })
            };
        });
        using var host = new NativeNoticeHost(wire);
        var cases = new[] { "network", "timeout", "server", "receipt", "zero", "short", "unauthorized" };
        foreach (var kind in cases)
        {
            failure = kind;
            try
            {
                var inbox = await host.ReadAsync();
                if (kind == "short") await host.MarkAsync(inbox);
                else await host.MarkPollAsync(inbox);
                throw new InvalidOperationException("The write must fail for " + kind);
            }
            catch (AccountBridgeHostException error)
            {
                if (kind == "unauthorized")
                    Check(error.Code == "activities.unauthenticated" && error.HttpStatus == HttpStatusCode.Unauthorized,
                        "401 retains its auth status");
                else
                    Check(error.Code == "notificationInbox.write_unavailable" && error.Retryable,
                        "write failure is retryable");
            }
            Check((await host.ReadAsync()).All(row => row.ReadAt is null), "failed mark leaves rows unread");
        }
        Check(writes == cases.Length, "each failure sends just one mark attempt");
    }

    private static Task NativeNoticeMark401DetachesActivityBridgeAsync() =>
        NativeNoticeMarkBridgeAsync(HttpStatusCode.Unauthorized);

    private static Task NativeNoticeMark403KeepsActivityBridgeAsync() =>
        NativeNoticeMarkBridgeAsync(HttpStatusCode.Forbidden);

    private static Task NativeNoticeMarkSurvivesInboxRefreshAsync() =>
        NativeNoticeMarkBridgeAsync(HttpStatusCode.OK);

    private static async Task NativeNoticeMarkBridgeAsync(HttpStatusCode status)
    {
        var now = DateTimeOffset.UtcNow;
        string[] scopes = ["profile.read", "organizations.read"];
        using var scm = new WireHandler { Reply = request =>
        {
            if (request.RequestUri!.AbsolutePath == "/app-api/member/message/page")
                return Response(new { code = 0, data = new { list = Array.Empty<object>(), total = 0 } });
            ExpectRequest(request, HttpMethod.Get, "/app-api/starbridge/v1/bootstrap", activityVersion: false);
            var fleet = new ScmBootstrapFleet(long.Parse(NativeFleet), NativeCode, "Fixture fleet", null, true, "Officer", 4, []);
            return Response(new ScmBootstrapSnapshot(new("fixture-owner", "Fixture", null, false), new(false, null), [fleet], fleet,
                0, 1, new() { ["fleets"] = 1 }, now, scopes));
        } };
        using var fixture = new Fixture(scmWire: scm, scmScopes: scopes, nativeActivities: true);
        var writes = 0;
        var factsVersions = new List<int>();
        DateTimeOffset? pollReadAt = null;
        var markSent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var releaseMark = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Wire.Send = async (request, token) =>
        {
            if (request.RequestUri!.AbsolutePath == "/api/notifications") return EmptyNativeNoticeInbox();
            CheckNativeActivityRequest(request);
            switch (request.RequestUri.AbsolutePath)
            {
                case NativeRoot + "/read":
                    return Response(NativeActivityReadBody());
                case NativeRoot + "/notifications/read-facts":
                    using (var body = await ReadNativeNoticeRequestAsync(request, token))
                        factsVersions.Add(body.RootElement.GetProperty("schemaVersion").GetInt32());
                    return Response(NativeNoticeFacts(now, pollReadAt, now));
                case NativeRoot + "/notifications/mark-read":
                    using (var body = await ReadNativeNoticeRequestAsync(request, token))
                        CheckNativeNoticeMark(request, body.RootElement);
                    writes++;
                    if (status != HttpStatusCode.OK) return Response(null, status);
                    markSent.SetResult();
                    await releaseMark.Task.WaitAsync(token);
                    pollReadAt = now;
                    return Response(new { schemaVersion = 1, marked = 1 });
                default:
                    throw new InvalidOperationException("Unexpected inbox request.");
            }
        };

        var scope = await fixture.OpenAsync("OFFICIAL_FLEET", NativeFleet);
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = scope }));
        var inbox = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
        var rows = inbox.GetProperty("items").EnumerateArray().ToArray();
        var unread = rows.Single(row => !row.GetProperty("read").GetBoolean());
        Check(rows.Length == 2 && inbox.GetProperty("unreadCount").GetInt32() == 1 &&
            unread.GetProperty("pollId").ValueEquals(PollId) && !unread.TryGetProperty("noticeKey", out _),
            "the bridge projects server read state and keeps the server key internal");
        var reference = unread.GetProperty("reference").GetString();
        var inboxReadChanges = 0;
        fixture.Host.InboxChanged += (_, _) => inboxReadChanges++;
        var mark = fixture.DispatchAsync(MarkInbox, new { schemaVersion = 1, references = new[] { reference } });
        if (status == HttpStatusCode.Unauthorized)
        {
            Error(await mark, "activities.unauthenticated");
            Check(writes == 1 && !fixture.Host.HasAttachedActivities, "mark 401 invalidates the active module");
            return;
        }
        if (status == HttpStatusCode.Forbidden)
        {
            Error(await mark, "activities.scopeRequired");
            var refreshed = Ok(await fixture.DispatchAsync(ReadInbox, new { schemaVersion = 1 }));
            var poll = refreshed.GetProperty("items").EnumerateArray().Single(row =>
                row.TryGetProperty("pollId", out var id) && id.ValueEquals(PollId));
            Check(writes == 1 && inboxReadChanges == 0 && refreshed.GetProperty("unreadCount").GetInt32() == 1 &&
                !poll.GetProperty("read").GetBoolean(),
                "mark 403 keeps the poll unread");
            Check(fixture.Host.HasAttachedActivities && factsVersions.SequenceEqual([3, 3]),
                "mark 403 keeps the activity module attached and the next facts read on v3");
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef = scope }));
            return;
        }
        try
        {
            await markSent.Task.WaitAsync(TimeSpan.FromSeconds(5));
            // The outer dispatcher serializes inbox writes. Exercise the two overlapping calls at the mounted endpoint.
            var owner = fixture.Host.CurrentContext!;
            var request = BridgeEnvelope.Request(ReadInbox, Guid.NewGuid().ToString("N"),
                fixture.Host.Generation, new { schemaVersion = 1 }, owner);
            var refreshed = Ok(await fixture.Host.DispatchActivityInboxAsync(request, owner, default)
                .WaitAsync(TimeSpan.FromSeconds(5)));
            var replacement = refreshed.GetProperty("items").EnumerateArray().Single(row => !row.GetProperty("read").GetBoolean());
            Check(!mark.IsCompleted && replacement.GetProperty("reference").GetString() != reference && inboxReadChanges == 0,
                "the pending mark overlaps publication of a different inbox lease");
        }
        finally { releaseMark.TrySetResult(); }
        Check(Ok(await mark).GetProperty("confirmed").GetBoolean() && writes == 1 && inboxReadChanges == 1,
            "the receipt succeeds and raises one inbox read change after refresh");
    }

    private static async Task NativeNoticeCompatibilityReprobesAsync()
    {
        foreach (var fallback in new[] { "facts-400", "mark-404", "reconnect", "probe-error", "reconnect-error", "partial-upgrade" })
        {
            var clock = new NativeNoticeTestClock(DateTimeOffset.UtcNow);
            var createdAt = clock.GetUtcNow();
            var oldServer = true;
            var failProbe = false;
            var factCount = 2;
            var versions = new List<int>();
            var probeSent = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var releaseProbe = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var writes = 0;
            DateTimeOffset? serverReadAt = null;
            using var wire = new NativeActivityWire(async (request, token) =>
            {
                if (request.RequestUri!.AbsolutePath == "/api/notifications") return EmptyNativeNoticeInbox();
                using var json = await ReadNativeNoticeRequestAsync(request, token);
                if (request.RequestUri.AbsolutePath == NativeRoot + "/notifications/read-facts")
                {
                    var version = json.RootElement.GetProperty("schemaVersion").GetInt32();
                    lock (versions) versions.Add(version);
                    if (version == 2) return Response(NativeNoticeFacts(createdAt, legacy: true));
                    Check(version == 3, "only v3 and v2 are used");
                    if (failProbe)
                    {
                        if (fallback == "reconnect-error")
                        {
                            probeSent.TrySetResult();
                            await releaseProbe.Task.WaitAsync(token);
                        }
                        return Response(null, HttpStatusCode.ServiceUnavailable);
                    }
                    return oldServer && fallback != "mark-404" ? Response(null, HttpStatusCode.BadRequest) :
                        Response(NativeNoticeFacts(createdAt, serverReadAt, factCount: factCount));
                }
                CheckNativeNoticeMark(request, json.RootElement);
                writes++;
                if (oldServer) return Response(null, HttpStatusCode.NotFound);
                serverReadAt = clock.GetUtcNow();
                return Response(new { schemaVersion = 1, marked = 1 });
            });
            using var host = new NativeNoticeHost(wire, clock);
            await host.MarkPollAsync(await host.ReadAsync());
            Check((await host.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt == createdAt,
                "older server keeps the in-memory mark");
            var expected = fallback == "mark-404" ? new[] { 3, 2 } : new[] { 3, 2, 2 };
            Check(versions.SequenceEqual(expected), "compatibility avoids probing again immediately");

            oldServer = false;
            clock.Now = createdAt.AddMinutes(9).AddSeconds(59);
            Check((await host.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt == createdAt && versions[^1] == 2,
                "compatibility lasts until the probe deadline");
            if (fallback is "reconnect" or "reconnect-error") host.Connection++;
            else clock.Now = createdAt.AddMinutes(10);

            if (fallback is "probe-error" or "reconnect-error")
            {
                failProbe = true;
                var probeStart = versions.Count;
                var probing = host.ReadAsync();
                if (fallback == "reconnect-error")
                {
                    Task<NotificationItemContract[]> concurrent;
                    try
                    {
                        await probeSent.Task.WaitAsync(TimeSpan.FromSeconds(5));
                        concurrent = host.ReadAsync();
                    }
                    finally { releaseProbe.TrySetResult(); }
                    var responses = await Task.WhenAll(probing, concurrent);
                    Check(responses.All(rows => rows.Single(row => row.SourceId == PollId).ReadAt == createdAt) &&
                        versions.Skip(probeStart).SequenceEqual([3, 2, 2]), "concurrent reconnect reads share one failing v3 probe");
                }
                else
                {
                    Check((await probing).Single(row => row.SourceId == PollId).ReadAt == createdAt &&
                        versions.Skip(probeStart).SequenceEqual([3, 2]), "a failed probe preserves legacy reads");
                }
                failProbe = false;
                var retryAt = clock.Now.AddMinutes(10);
                clock.Now = retryAt.AddSeconds(-1);
                var previousRequests = versions.Count;
                for (var i = 0; i < 3; i++)
                    Check((await host.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt == createdAt,
                        "the local mark survives while the failed probe is in backoff");
                Check(versions.Skip(previousRequests).SequenceEqual([2, 2, 2]), "no v3 request before the renewed deadline");
                clock.Now = retryAt;
            }
            if (fallback == "partial-upgrade") factCount = 101;
            var modern = await host.ReadAsync();
            Check(versions[^1] == 3 && modern.Length == 2 && modern.All(row => row.ReadAt is null),
                "a successful probe takes its read state from the upgraded server");
            await host.MarkPollAsync(modern);
            Check((await host.ReadAsync()).Single(row => row.SourceId == PollId).ReadAt == clock.Now &&
                writes == (fallback == "mark-404" ? 2 : 1), "writes switch automatically to the server");
        }
    }

    private static object NativeNoticeFacts(DateTimeOffset createdAt, DateTimeOffset? pollReadAt = null,
        DateTimeOffset? eventReadAt = null, bool legacy = false, int factCount = 2)
    {
        var scope = new { scopeType = "OFFICIAL_FLEET", scopeId = NativeFleet };
        const string eventId = "00000000-0000-0001-0000-000000000002";
        object Fact(string activityId, string type, string noticeKey, DateTimeOffset? readAt, int creationVersion = 1) => legacy
            ? new { scope, activityId, type, createdAt, creationVersion }
            : new { scope, activityId, type, createdAt, creationVersion, noticeKey, readAt };
        var facts = new List<object> { Fact(PollId, "PollCreated", NativePollNoticeKey, pollReadAt) };
        for (var version = 2; version < factCount; version++)
            facts.Add(Fact(eventId, "EventCreated", version.ToString("x64"), null, version));
        facts.Add(Fact(eventId, "EventCreated", NativeEventNoticeKey, eventReadAt));
        return new
        {
            schemaVersion = legacy ? 1 : 2,
            complete = facts.Count <= 100,
            facts = facts.Take(100).ToArray()
        };
    }

    private static HttpResponseMessage EmptyNativeNoticeInbox() =>
        Response(new { schemaVersion = 1, items = Array.Empty<object>() });

    private static async Task<JsonDocument> ReadNativeNoticeRequestAsync(HttpRequestMessage request, CancellationToken token)
    {
        CheckNativeActivityRequest(request);
        Check(request.Method == HttpMethod.Post, "native notice request is POST");
        return JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
    }

    private static void CheckNativeNoticeMark(HttpRequestMessage request, JsonElement body) =>
        Check(request.RequestUri!.AbsolutePath == NativeRoot + "/notifications/mark-read" &&
            body.GetProperty("schemaVersion").GetInt32() == 1 && body.GetProperty("noticeKeys").GetArrayLength() == 1 &&
            body.GetProperty("noticeKeys")[0].ValueEquals(NativePollNoticeKey), "write sends the server's key and v1 schema");

    private sealed class NativeNoticeTestClock(DateTimeOffset now) : TimeProvider
    {
        internal DateTimeOffset Now { get; set; } = now;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class NativeNoticeHost(HttpMessageHandler wire, TimeProvider? clock = null) : IDisposable
    {
        private readonly AccountSafetyClient _client = new(Origin, wire)
        {
            ActivityResourceBaseUri = NativeOrigin, NativeNoticeClock = clock ?? TimeProvider.System
        };
        private readonly BridgeAccountContext _context = new("fixture", "fixture", "fixture");
        private readonly ActivityRequestFence _fence = new(new object(), _ => { });
        private Dictionary<string, ActivityNoticeKind> _kinds = new();
        internal long Connection { get; set; }
        private (object Attachment, long Revision, long Connection) Authority() => (this, 0L, Connection);

        internal async Task<NotificationItemContract[]> ReadAsync()
        {
            var kinds = new Dictionary<string, ActivityNoticeKind>();
            var inbox = await _client.ReadActivitiesInboxAsync(FixtureBearer, default, _fence, kinds, _context, Authority);
            _kinds = kinds;
            return inbox.Items;
        }

        internal Task MarkPollAsync(NotificationItemContract[] inbox) =>
            MarkAsync([inbox.Single(row => row.SourceId == PollId)]);

        internal Task MarkAsync(NotificationItemContract[] rows) =>
            _client.MarkActivityInboxReadAsync(FixtureBearer, rows.Select(row => row.NotificationId).ToArray(),
                () => { }, default, _fence, _context, _kinds.Where(row => row.Value.NoticeKey is not null)
                    .ToDictionary(row => row.Key, row => row.Value.NoticeKey!), Authority());

        public void Dispose() => _client.Dispose();
    }
}
