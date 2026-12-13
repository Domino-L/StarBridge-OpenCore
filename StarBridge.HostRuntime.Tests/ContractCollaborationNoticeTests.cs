using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class ContractCollaborationNoticeTests
{
    private const string Mission = "f0000000-0000-0000-0000-000000000001";
    private const string OtherMission = "f0000000-0000-0000-0000-000000000002";
    private const string Self = "41025731";
    private const string First = "81025730";
    private const string Second = "81025731";
    private static readonly BridgeAccountContext Owner = new("test", "legacy", "synthetic-owner");
    private static readonly BridgeAccountContext Other = new("test", "legacy", "synthetic-other");

    internal static async Task VerifyAsync()
    {
        using var fixture = new Fixture();
        fixture.Start();
        fixture.Accept();
        fixture.Push(First);
        await fixture.Flush();
        Check(fixture.Read().Length == 0, "reentry grace records membership only");
        fixture.Clock.Advance(16);
        fixture.Push(First);
        fixture.Push(Self);
        fixture.Push("81025732", live: false);
        fixture.Push("81025732");
        fixture.Session.Observe(fixture.Line($"<MissionShared> Received share push message: missionId[{OtherMission}]"), true);
        fixture.Accept(OtherMission);
        fixture.Push(Second, mission: OtherMission);
        await fixture.Flush();
        Check(fixture.Read().Length == 0, "reentry, self, replay and incoming shares never notify");

        fixture.Push(Second);
        await fixture.Flush();
        Check(fixture.Read() is [{ Count: 1 }] && fixture.Sink.Notices.Count == 0, "save immediately while batching");
        fixture.Clock.Advance(5);
        fixture.Push("81025733");
        fixture.Push(Second, left: true);
        fixture.Push(Second);
        fixture.Push(Second, left: true);
        fixture.Push("81025999", left: true);
        await fixture.Flush(30);
        var rows = fixture.Read();
        Check(rows.Length == 2 && rows.Any(r => r.Kind == ContractCollaborationNotices.Accepted && r.Count == 2) &&
            rows.Any(r => r.Kind == ContractCollaborationNotices.Left && r.Count == 1), "per-person dedup and group window");
        Check(fixture.Sink.Notices.Count == 2, "closed overlay is called once per group and records remain available");

        fixture.Push("81025733", left: true);
        fixture.Clock.Advance(5);
        fixture.Session.Observe(fixture.Line(
            $"<EndMission> Ending mission for player. MissionId[{Mission}] Player[SyntheticPilot] CompletionType[Complete]"), true);
        fixture.Push(First, left: true);
        fixture.Push("81025734");
        await fixture.Flush(40);
        Check(fixture.Sink.Notices.Count == 2, "end-adjacent leaves and joins after ending do not present");
        Check(fixture.Read().Length == 3 && fixture.Read()[0].Count == 2, "end-adjacent leaves grouped and retained");

        fixture.JournalBatch.Complete(() => true);
        var leased = new EventSourceLease(Owner, 1, 1, SharedActivityEventTypes.All);
        using var shared = new SharedActivityEventSource(fixture.Journal, fixture.Clock);
        shared.Activate(leased);
        var exported = JsonSerializer.Serialize(shared.Take(leased));
        Check(!exported.Contains(nameof(FleetEventType.ContractPlayerLeft)) &&
            !exported.Contains(ContractCollaborationNotices.Left) && !exported.Contains(ContractCollaborationNotices.Accepted),
            "shared event projection excludes collaboration data");
        Check(fixture.Journal.Entries.All(e => e.EventType != nameof(FleetEventType.ContractPlayerLeft)),
            "local journal never sees PlayerLeft");
        Check(SharedActivityEvent.Category(nameof(FleetEventType.ContractPlayerLeft)) == 0 &&
            SharedActivityEvent.Category(ContractCollaborationNotices.Left) == 0 &&
            SharedActivityEvent.Category(ContractCollaborationNotices.Accepted) == 0,
            "both shared feeds use the existing allowlist");

        var path = fixture.Store.FileFor(Owner);
        var disk = File.ReadAllText(path);
        Check(!disk.Contains(Mission) && !disk.Contains(Self) && !disk.Contains(First) && !disk.Contains(Second), "no IDs on disk");
        Check(fixture.Sink.Notices.All(n => n.Copy!("zh-CN").Detail.EndsWith("护航合约")), "safe accepted HUD title");
        var account = (Context: (BridgeAccountContext?)Owner, Generation: 4L);
        var reader = new ContractRecordsReader(fixture.Store, () => account);
        var request = BridgeEnvelope.Request("notificationInbox.read", "synthetic-inbox", 4, accountContext: Owner);
        using var dispatcher = new CompositeBridgeDispatcher(new Stub(), new Stub(), new Stub());
        dispatcher.ConfigureContractRecords(reader);
        var result = await dispatcher.DispatchAsync(request);
        var payload = result.Response.Payload;
        Check(payload.GetProperty("items").GetArrayLength() == 1 && payload.GetProperty("unreadCount").GetInt32() == 1,
            "notification inbox preserves server receipts without appending contract records");
        Check(!payload.GetRawText().Contains(Mission) && !payload.GetRawText().Contains(Second), "no IDs in bridge payload");

        var read = BridgeEnvelope.Request(ContractRecordsReader.Read, "synthetic-records", 4,
            new { schemaVersion = 1 }, Owner);
        result = await dispatcher.DispatchAsync(read);
        var records = result.Response.Payload;
        Check(records.GetProperty("state").GetString() == "ready" &&
            records.GetProperty("items").GetArrayLength() == 6, "records bridge returns stored events");
        Check(records.GetProperty("items").Deserialize<ContractCollaborationNotice[]>(
                new JsonSerializerOptions(JsonSerializerDefaults.Web))!.SequenceEqual(fixture.Store.Read(Owner)),
            "records bridge preserves all stored fields and order");

        account = (Other, 5L);
        result = await dispatcher.DispatchAsync(read with { AccountContext = Other, SessionGeneration = 5 });
        Check(result.Response.Payload.GetProperty("items").GetArrayLength() == 0 &&
            result.Response.Payload.GetProperty("state").GetString() == "ready", "switching accounts isolates records");
        result = await dispatcher.DispatchAsync(read);
        Check(result.Response.Payload.GetProperty("state").GetString() == "accountChanged" &&
            result.Response.Payload.GetProperty("items").GetArrayLength() == 0, "stale owner returns no records");
        account = (null, 6L);
        result = await dispatcher.DispatchAsync(read with { AccountContext = null, SessionGeneration = 6 });
        Check(result.Response.Payload.GetProperty("state").GetString() == "signedOut" &&
            result.Response.Payload.GetProperty("items").GetArrayLength() == 0, "signed out returns empty with status");
        account = (new BridgeAccountContext("test", "legacy", ""), 7L);
        result = await dispatcher.DispatchAsync(read with { AccountContext = account.Context, SessionGeneration = 7 });
        Check(result.Response.Payload.GetProperty("state").GetString() == "incompleteAccount" &&
            result.Response.Payload.GetProperty("items").GetArrayLength() == 0, "incomplete owner returns empty with status");
        account = (Owner, 8L);
        File.WriteAllText(path, "{ unreadable");
        try { fixture.Store.Save(Owner, rows[0], () => true); }
        catch (JsonException) { }
        Check(File.ReadAllText(path) == "{ unreadable", "invalid file never replaced");
        result = await dispatcher.DispatchAsync(read with { SessionGeneration = 8 });
        Check(result.Response.Payload.GetProperty("state").GetString() == "unavailable" &&
            result.Response.Payload.GetProperty("items").GetArrayLength() == 0, "unreadable records are not a successful empty read");

        await IdentityAndLateNameAsync();
        ReadRetention();
    }

    private static void ReadRetention()
    {
        using var fixture = new Fixture();
        var owner = (Context: (BridgeAccountContext?)Owner, Generation: 1L);
        var reader = new ContractRecordsReader(fixture.Store, () => owner);
        for (var i = 0; i <= ContractCollaborationNotices.MaximumCount; i++)
        {
            fixture.Store.Save(Owner, new(ContractCollaborationNotices.Accepted,
                fixture.Clock.GetUtcNow(), "护航合约", 1, "Pilot"), () => true);
            fixture.Clock.Advance(1);
        }
        var request = BridgeEnvelope.Request(ContractRecordsReader.Read, "retention", 1,
            new { schemaVersion = 1 }, Owner);
        var result = reader.Dispatch(request, CancellationToken.None).Response.Payload;
        Check(result.GetProperty("items").GetArrayLength() == 200, "read bridge retains at most 200 records");
        fixture.Clock.Advance(31 * 24 * 60 * 60);
        result = reader.Dispatch(request, CancellationToken.None).Response.Payload;
        Check(result.GetProperty("state").GetString() == "ready" &&
            result.GetProperty("items").GetArrayLength() == 0, "read bridge omits records older than 30 days");
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        result = reader.Dispatch(request, cancelled.Token).Response.Payload;
        Check(result.GetProperty("state").GetString() == "accountChanged" &&
            result.GetProperty("items").GetArrayLength() == 0, "cancelled reads expose no records");
    }

    private static async Task IdentityAndLateNameAsync()
    {
        var name = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var fixture = new Fixture((_, _) => new(name.Task));
        fixture.Start(identify: false);
        fixture.Accept();
        fixture.Clock.Advance(16);
        fixture.Push(First);
        fixture.Identify();
        fixture.Push(First);
        await fixture.Flush(31);
        Check(fixture.Read().Length == 0, "unknown self records evidence without notifying");

        fixture.Push(Second);
        await fixture.Flush();
        var settled = Task.WhenAll(fixture.Drain(31));
        await fixture.Sink.Presented.Task.WaitAsync(TimeSpan.FromSeconds(3));
        Check(fixture.Sink.Notices.Single().Copy!("en-US").Title == "A teammate", "unresolved call sign uses teammate");
        name.SetResult("KnownPilot");
        await settled;
        Check(fixture.Read() is [{ DisplayName: "KnownPilot" }] && fixture.Sink.Notices.Count == 1,
            "late name enriches the same record without a second overlay notice");
    }

    private sealed class Fixture : IDisposable
    {
        private readonly string _root = Path.Combine(Path.GetTempPath(), "starbridge-contract-cx-" + Guid.NewGuid().ToString("N"));
        internal Clock Clock { get; } = new();
        internal ContractCollaborationNotices Store { get; }
        internal LocalGameEventJournal Journal { get; }
        internal GameLogJournalBatch JournalBatch { get; }
        internal GameLogSessionTracker Session { get; }
        internal Sink Sink { get; } = new();

        internal Fixture(ContractParticipantName? resolve = null)
        {
            Store = new(_root, Clock);
            Journal = new(Path.Combine(_root, "local-event-log.json"), Clock.GetUtcNow);
            Journal.Load();
            JournalBatch = new(Journal);
            JournalBatch.BeginRead();
            var notifier = new ContractJoinNotifier(Clock);
            notifier.Configure(Store, Sink, resolve);
            Session = new(JournalBatch) { ContractCollaboration = notifier };
        }

        internal string Line(string body) => $"<{Clock.GetUtcNow():yyyy-MM-ddTHH:mm:ss.fffZ}> [Notice] {body}";
        internal void Start(bool identify = true)
        {
            if (identify) Identify();
            Session.Observe(Line("<Join PU> shard[pub_stanton_us_100]"), true);
        }
        internal void Identify() => Session.Observe(Line($"nickname=\"SyntheticPilot\" playerGEID={Self}"), true);
        internal void Accept(string mission = Mission) => Session.Observe(Line(
            $"<SHUDEvent_OnNotification> Added notification \"已接受合约：护航合约 {Mission} {Self}\" MissionId: [{mission}]"), true);
        internal void Push(string player, bool left = false, bool live = true, string mission = Mission)
        {
            var tag = left ? "PlayerLeft" : "PlayerJoined";
            Session.Observe(Line($"<{tag}> Received {tag} push message for: mission_id {mission} - player_id {player}"), live);
        }
        internal ContractCollaborationNotice[] Read() => Store.Read(Owner)
            .Where(row => row.Kind is ContractCollaborationNotices.Accepted or ContractCollaborationNotices.Left).ToArray();
        internal IReadOnlyList<Task> Drain(int seconds)
        {
            Clock.Advance(seconds);
            return Session.ContractCollaboration!.Flush(Owner, () => true);
        }
        internal Task Flush(int seconds = 0) => Task.WhenAll(Drain(seconds));
        public void Dispose()
        {
            Journal.Dispose();
            if (Directory.Exists(_root)) Directory.Delete(_root, true);
        }
    }

    private sealed class Clock : TimeProvider
    {
        private DateTimeOffset _now = new(2026, 11, 23, 10, 0, 0, TimeSpan.Zero);
        public override DateTimeOffset GetUtcNow() => _now;
        internal void Advance(int seconds) => _now = _now.AddSeconds(seconds);
    }

    private sealed class Sink : ILocalGameOverlayEventSink
    {
        internal System.Collections.Concurrent.ConcurrentQueue<LocalGameOverlayNotice> Notices { get; } = new();
        internal TaskCompletionSource Presented { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public ValueTask<bool> TryPresentLocalGameEventAsync(LocalGameOverlayNotice notice, CancellationToken cancellation)
        {
            if (notice.Type is not (ContractCollaborationNotices.Accepted or ContractCollaborationNotices.Left))
                return ValueTask.FromResult(false);
            Notices.Enqueue(notice);
            Presented.TrySetResult();
            return ValueTask.FromResult(false);
        }
    }

    private sealed class Stub : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default) =>
            ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request, new
            {
                schemaVersion = 1, items = new[] { new { reference = new string('a', 32), read = false } }, unreadCount = 1
            }), []));
        public void Dispose() { }
    }

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }
}
