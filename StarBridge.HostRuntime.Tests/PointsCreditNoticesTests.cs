using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class PointsCreditNoticesTests
{
    private static readonly BridgeAccountContext Alice = new("fixture", "scm", "alice");
    private static readonly BridgeAccountContext Bob = Alice with { Subject = "bob" };
    private static readonly DateTimeOffset Now = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    internal static async Task Ledger()
    {
        using var fixture = new Fixture();
        await fixture.Refresh(Page(Entry(10, "gift")));
        Check(fixture.Events.Count == 0 && fixture.Store.Read(Alice).Length == 0, "first read only records the cursor");
        Check(fixture.Cursor(Alice) == 10, "initial cursor records the maximum ID");

        string[] ordinary = ["achievement", "milestone", "draw", "draw7", "scm", "backfill", "future-kind"];
        for (var index = 0; index < ordinary.Length; index++)
        {
            var id = 11 + index;
            await fixture.Refresh(Page(Entry(id, ordinary[index], balance: 100 + id)));
            Check(fixture.Events[^1] == (100 + id, false) && fixture.Events.Count == index + 1 &&
                fixture.Store.Read(Alice).Length == 0, ordinary[index] + " updates only the balance");
        }

        await fixture.Refresh(Page(Entry(24, "gift", delta: -5), Entry(23, "achievement", balance: 8800),
            Entry(22, "gift"), Entry(22, "gift"), Entry(21, "grant"),
            Entry(20, "compensation"), Entry(19, "welfare"), Entry(18, "manual")));
        Check(fixture.Events[^1] == (8800, true) && fixture.Events.Count == ordinary.Length + 1,
            "one latest positive balance event and one inbox wakeup for a mixed page");
        Check(fixture.Cursor(Alice) == 24, "cursor includes the latest debit");
        Check(fixture.Store.Read(Alice).Select(row => row.EntryId).SequenceEqual(new long[] { 22, 21, 20, 19, 18 }),
            "all special kinds produce distinct rows");

        await fixture.Refresh(Page(Entry(25, "gift", delta: -1), Entry(22, "gift")));
        Check(fixture.Events.Count == ordinary.Length + 1 && fixture.Cursor(Alice) == 25 &&
            fixture.Store.Read(Alice).Length == 5, "debits advance the cursor without events and replay is ignored");
    }

    internal static async Task IsolationAndRecovery()
    {
        using var fixture = new Fixture();
        await fixture.Refresh(Page(Entry(1, "gift")));
        await fixture.Refresh(Page(Entry(2, "gift")));
        await fixture.Refresh(Page(Entry(100, "gift")), Bob);
        Check(fixture.Store.FileFor(Alice) != fixture.Store.FileFor(Bob) &&
            fixture.Store.Read(Bob).Length == 0 && fixture.Cursor(Bob) == 100 &&
            fixture.Store.Read(Alice).Single().EntryId == 2, "account files and cursors are independent");

        await File.WriteAllTextAsync(fixture.Store.FileFor(Alice), "{\"lastSeenEntryId\":99}");
        Check(fixture.Store.Read(Alice).Length == 0, "invalid file is ignored");
        await fixture.Refresh(Page(Entry(3, "gift")));
        Check(fixture.Cursor(Alice) == 3 && fixture.Store.Read(Alice).Length == 0 && fixture.Events.Count == 1,
            "corrupt state is rebaselined without replay");
        await fixture.Store.RefreshAsync(Alice, 1, false,
            _ => throw new TimeoutException(), () => true, (_, _) => throw new InvalidOperationException(), default);
        Check(fixture.Cursor(Alice) == 3, "failed read leaves cursor intact");
        await fixture.Refresh(Page(Entry(4, "gift")));
        Check(fixture.Store.Read(Alice).Single().EntryId == 4, "a future read recovers after failure");
    }

    internal static async Task PollAndRetention()
    {
        using var fixture = new Fixture();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var reads = 0;
        var first = fixture.Store.RefreshAsync(Alice, 1, false, async _ =>
        {
            entered.SetResult();
            await release.Task;
            return Page();
        }, () => true, (_, _) => { }, default);
        await entered.Task;
        var poll = fixture.Store.RefreshAsync(Alice, 1, true, _ =>
        {
            reads++;
            return Task.FromResult(Page());
        }, () => true, (_, _) => { }, default);
        Check(!poll.IsCompleted, "same account waits for its active refresh");
        release.SetResult();
        await Task.WhenAll(first, poll);
        Check(reads == 0, "inbox poll skips a fresh account snapshot");

        await fixture.Refresh(Page(Enumerable.Range(1, 50).Reverse().Select(id => Entry(id, "gift")).ToArray()));
        fixture.Time.Now = Now.AddMinutes(6);
        await fixture.Refresh(Page(Entry(51, "gift")), poll: true);
        var retained = fixture.Store.Read(Alice);
        Check(retained.Length == 50 && retained[0].EntryId == 51 && retained[^1].EntryId == 2, "retains the newest 50");
        fixture.Time.Now = Now.AddDays(31);
        Check(fixture.Store.Read(Alice).Length == 0, "rows older than 30 days are hidden");
        await fixture.Refresh(Page(), poll: true);
        Check(fixture.Cursor(Alice) == 51, "retention does not reset the cursor");
    }

    internal static async Task InboxShape()
    {
        using var fixture = new Fixture();
        await fixture.Refresh(Page());
        await fixture.Refresh(Page(Entry(1, "gift")));
        BridgeAccountContext? current = Alice;
        long generation = 1;
        var observer = new PointsCreditInboxObserver(fixture.Store, () => (current, generation));
        var request = BridgeEnvelope.Request("notificationInbox.read", "points-inbox", generation,
            new { schemaVersion = 1 }, Alice);
        var response = BridgeEnvelope.Response(request, new { schemaVersion = 1, items = new[] { new { reference = "existing" } } });
        var items = observer.Append(request, response, default).Payload.GetProperty("items");
        Check(items.GetArrayLength() == 2 && items[0].GetProperty("reference").GetString() == "existing", "append preserves the inbox");
        var expectedReference = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes("localPoints1")))[..32].ToLowerInvariant();
        var expected = JsonSerializer.SerializeToElement(new
        {
            reference = expectedReference, category = "system", source = "local", priority = "normal",
            title = "点数到账 +250", body = "余额 8,700", createdAt = Now, read = true, actionTarget = "points_shop",
            actionLabel = "", isAvailable = true, pointsEntryId = 1, pointsKind = "gift",
            pointsSourceKey = "fixture", pointsDelta = 250, pointsBalanceAfter = 8700
        });
        var row = items[1];
        Check(row.EnumerateObject().Count() == expected.EnumerateObject().Count(), "exact inbox field count");
        foreach (var property in expected.EnumerateObject())
        {
            Check(row.TryGetProperty(property.Name, out var actual) && actual.ValueKind == property.Value.ValueKind,
                "inbox field type: " + property.Name);
            var matches = actual.ValueKind switch
            {
                JsonValueKind.String when property.Name == "createdAt" => actual.TryGetDateTimeOffset(out var at) && at == Now,
                JsonValueKind.String => actual.GetString() == property.Value.GetString(),
                JsonValueKind.Number => actual.TryGetInt64(out var number) && number == property.Value.GetInt64(),
                _ => actual.GetRawText() == property.Value.GetRawText()
            };
            Check(matches, "inbox field value: " + property.Name);
        }

        current = Bob;
        Check(observer.Append(request, response, default) == response, "old inbox response is not decorated after a switch");
        current = null;
        Check(observer.Append(request, response, default) == response, "signed-out response is not decorated");
        current = Alice;
        generation++;
        Check(observer.Append(request, response, default) == response, "old generation cannot expose notices after signing back in");
    }

    internal static async Task Realtime()
    {
        using var fixture = new Fixture();
        await fixture.Refresh(Page());
        using var lifetime = new CancellationTokenSource();
        await using var transport = new FixtureSocket(lifetime,
            """{"type":"points.Changed","content":"{}"}""",
            """{"type":"social.chat.changed","content":"{}"}""",
            """{"type":"other","content":{"type":"points.changed"}}""",
            """{"type":"points.changed","content":42}""",
            """{"type":"other"}""");
        await using var realtime = new ScmRealtimeClient(null!, null!, "fixture", (_, _) => { }, (_, _) => { },
            (_, _) => { }, (_, _, _, _) => { });
        var generations = new List<long>();
        var refresh = Task.CompletedTask;
        realtime.PointsInvalidated += generation =>
        {
            generations.Add(generation);
            refresh = fixture.Refresh(Page(Entry(1, "gift")));
        };
        try { await realtime.ReceiveLoopAsync(transport, 7, Channel.CreateUnbounded<int>().Writer, lifetime.Token); }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        await refresh;
        Check(generations.SequenceEqual(new long[] { 7 }) &&
            fixture.Store.Read(Alice).Single().EntryId == 1, "only the exact realtime frame type triggers a refresh");
    }

    private sealed class FixtureSocket(CancellationTokenSource lifetime, params string[] frames) : IScmChatTransport
    {
        private int _next;
        public Task ConnectAsync(Uri endpoint, CancellationToken token) => throw new InvalidOperationException();
        public Task SendAsync(string text, CancellationToken token) => throw new InvalidOperationException();
        public Task<string?> ReceiveAsync(CancellationToken token)
        {
            if (_next < frames.Length) return Task.FromResult<string?>(frames[_next++]);
            lifetime.Cancel();
            return Task.FromCanceled<string?>(token);
        }
        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }

    private sealed class FixtureTime : TimeProvider
    {
        internal DateTimeOffset Now { get; set; } = PointsCreditNoticesTests.Now;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Fixture : IDisposable
    {
        private readonly string _root = Directory.CreateTempSubdirectory("starbridge-points-credit-").FullName;
        internal FixtureTime Time { get; } = new();
        internal PointsCreditNotices Store { get; }
        internal List<(long Balance, bool NoticeAdded)> Events { get; } = [];

        internal Fixture() => Store = new(_root, Time);

        internal Task Refresh(JsonElement page, BridgeAccountContext? owner = null, bool poll = false) =>
            Store.RefreshAsync(owner ?? Alice, 1, poll, _ => Task.FromResult(page), () => true,
                (balance, noticeAdded) => Events.Add((balance, noticeAdded)), default);

        internal long Cursor(BridgeAccountContext owner)
        {
            using var file = JsonDocument.Parse(File.ReadAllText(Store.FileFor(owner)));
            return file.RootElement.GetProperty("lastSeenEntryId").GetInt64();
        }

        public void Dispose() => Directory.Delete(_root, recursive: true);
    }

    private static PointsCreditEntry Entry(long id, string kind, long delta = 250, long balance = 8700) =>
        new(id, kind, "fixture", delta, balance, Now);

    private static JsonElement Page(params PointsCreditEntry[] entries) =>
        JsonSerializer.SerializeToElement(new
        {
            entries = entries.Select(row => new
            {
                row.EntryId, row.Kind, row.SourceKey, row.Delta, row.BalanceAfter, createdAtUtc = row.CreatedAt
            })
        }, Json);

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
