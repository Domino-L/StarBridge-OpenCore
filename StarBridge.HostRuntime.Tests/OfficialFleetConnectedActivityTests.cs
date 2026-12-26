using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

internal static partial class OfficialFleetConnectedActivityTests
{
    private const string Fleet = "officialFleet:7";
    private static readonly BridgeAccountContext Owner = new("integration", "fixture-scm", "viewer");
    private static readonly BridgeAccountContext OtherOwner = new("integration", "fixture-scm", "other-viewer");

    internal static async Task SubscriptionAndFallback()
    {
        using var fixture = new Fixture { FleetPreference = false };
        await fixture.Poll();
        Check(!fixture.Watcher.HasConsumers && fixture.Transport.ListCalls == 0 && fixture.Transport.WaitCalls == 0,
            "disabled preference leaves the watcher idle");
        fixture.FleetPreference = true;
        fixture.Observing = false;
        await fixture.Poll();
        fixture.Observing = true;
        fixture.Source = null;
        await fixture.Poll();
        Check(!fixture.Watcher.HasConsumers && fixture.Transport.ListCalls == 0, "general admission and fleet membership are required");

        fixture.Source = Fleet;
        fixture.Transport.Unsupported = true;
        await fixture.Poll();
        Check(fixture.Watcher.ClientSnapshot is null, "404 exposes no current client snapshot");
        Check(fixture.Watcher.HasConsumers && fixture.Watcher.Unsupported &&
            !fixture.Activity.Owns(fixture.Viewer, Fleet), "404 leaves the existing page source eligible");
        await fixture.Poll();
        Check(fixture.Transport.ListCalls == 1 && fixture.Transport.WaitCalls == 0, "unsupported stays quiet");

        fixture.FleetPreference = false;
        fixture.Activity.RecheckPreferences();
        fixture.FleetPreference = true;
        fixture.Transport.Unsupported = false;
        await fixture.Snapshot();
        Check(fixture.Activity.Owns(fixture.Viewer, Fleet), "an accepted snapshot takes over from the page");
        Check(fixture.Watcher.ClientSnapshot is not null, "accepted snapshot is available to client projection");
        fixture.Transport.Unsupported = true;
        await fixture.Poll();
        Check(!fixture.Activity.Owns(fixture.Viewer, Fleet), "404 after a snapshot restores page eligibility");

        fixture.FleetPreference = false;
        fixture.Activity.RecheckPreferences();
        fixture.FleetPreference = true;
        fixture.Transport.Unsupported = false;
        await fixture.Snapshot();
        var waiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fixture.Transport.Wait = async token =>
        {
            waiting.TrySetResult();
            await Task.Delay(Timeout.InfiniteTimeSpan, token);
            throw new InvalidOperationException();
        };
        var poll = fixture.Watcher.PollOnceAsync();
        await waiting.Task.WaitAsync(TimeSpan.FromSeconds(5));
        fixture.FleetPreference = false;
        fixture.Activity.RecheckPreferences();
        await poll.WaitAsync(TimeSpan.FromSeconds(5));
        var waits = fixture.Transport.WaitCalls;
        await fixture.Poll();
        Check(!fixture.Watcher.HasConsumers && fixture.Transport.WaitCalls == waits &&
            !fixture.Activity.Owns(fixture.Viewer, Fleet), "unsubscribe cancels the in-flight wait and restores page eligibility");
    }

    internal static async Task CompleteSnapshotsAndCards()
    {
        using var fixture = new Fixture();
        fixture.Known[1] = Visible(1);
        fixture.Known[2] = Visible(2);
        using var cards = new Cards(fixture);
        await fixture.Snapshot(Member(1));
        Check(cards.Seen.IsEmpty && fixture.Publications.Last().EstablishFleetBaseline, "first snapshot is silent");
        fixture.Clock.Advance(TimeSpan.FromHours(1));
        await fixture.Snapshot(Member(1), Member(2));
        await cards.Expect("Online", 2, "officialFleet");
        await fixture.Snapshot(Member(1), Member(2, "inGame"));
        await cards.Expect("StartedGame", 2, "officialFleet");
        await fixture.Snapshot(Member(1), Member(2));
        await cards.Expect("StoppedGame", 2, "officialFleet");
        await fixture.Snapshot(Member(1));
        Check(fixture.Publications.Last().Members.Single(row => row.AccountId == Subject(2)).Presence == "offline",
            "a previously visible member omitted from the complete snapshot becomes offline");
        await cards.Expect("Offline", 2, "officialFleet");
        Check(fixture.Batches.Count == 0, "already mapped members need no lookups");
        fixture.FleetPreference = false;
        fixture.Activity.RecheckPreferences();
        fixture.FleetPreference = true;
        await fixture.Snapshot(Member(2));
        Check(cards.Seen.IsEmpty && fixture.Publications.Last().EstablishFleetBaseline, "reopened subscription is silent");
    }

    internal static async Task FriendsKeepPriority()
    {
        using var fixture = new Fixture();
        fixture.Known[2] = Visible(2);
        using var cards = new Cards(fixture);
        await cards.Friend(2, "offline");
        await fixture.Snapshot();
        await fixture.Snapshot(Member(2));
        Check(cards.Seen.IsEmpty, "fleet does not override a friend's presence");
        await cards.Friend(2, "online");
        await cards.Expect("Online", 2, "friends", "officialFleet");
        await fixture.Snapshot(Member(2));
        Check(cards.Seen.IsEmpty, "same subject has one card after both sources update");
    }

    // R1 P1-1: a friend who is also in the main fleet goes offline; the friend source
    // reports first and r54 drops the member inside the settle window. The card must
    // survive with the friend label only (it was silently invalidated before).
    internal static async Task FriendOfflineBeforeFleetDrop()
    {
        using var fixture = new Fixture();
        fixture.Known[2] = Visible(2);
        using var cards = new Cards(fixture);
        PlayerActivityRuntime.OfflineSettle = TimeSpan.FromMilliseconds(500);
        await cards.Friend(2, "offline");
        await fixture.Snapshot();
        await fixture.Snapshot(Member(2));
        await cards.Friend(2, "online");
        await cards.Expect("Online", 2, "friends", "officialFleet");
        await cards.Friend(2, "offline");
        await fixture.Snapshot();
        await cards.Expect("Offline", 2, "friends");
    }

    // R1 P2-1: r54 drops the member first and the friend source follows. The offline
    // card keeps the friend's own label and lane; the main fleet label is only for a
    // member no friend, organization or room source speaks for.
    internal static async Task FleetDropBeforeFriendOffline()
    {
        using var fixture = new Fixture();
        fixture.Known[2] = Visible(2);
        using var cards = new Cards(fixture);
        PlayerActivityRuntime.OfflineSettle = TimeSpan.FromMilliseconds(500);
        await cards.Friend(2, "offline");
        await fixture.Snapshot();
        await fixture.Snapshot(Member(2));
        await cards.Friend(2, "online");
        await cards.Expect("Online", 2, "friends", "officialFleet");
        await fixture.Snapshot();
        await cards.Friend(2, "offline");
        await cards.Expect("Offline", 2, "friends");
    }

    // R1 P3-4: a failed identity batch still spends the five-minute budget.
    internal static async Task FailedLookupKeepsBudget()
    {
        using var fixture = new Fixture();
        fixture.Resolve = _ => throw new HttpRequestException("fixture failure");
        await fixture.Snapshot(Member(1));
        Check(fixture.Batches.Count == 1, "the first unmapped member is looked up once");
        await fixture.Snapshot(Member(1), Member(2));
        Check(fixture.Batches.Count == 1, "a failed batch does not allow a second one within five minutes");
        fixture.Resolve = ids => ids.ToDictionary(id => id, Visible);
        fixture.Clock.Advance(TimeSpan.FromMinutes(5));
        await fixture.Snapshot(Member(1), Member(2));
        Check(fixture.Batches.Count == 2 && fixture.Batches[1].SequenceEqual([1L, 2L]), "after five minutes the next batch is sent");
    }

    internal static async Task BoundedIdentityLookups()
    {
        using var fixture = new Fixture();
        fixture.Known[105] = Visible(105);
        fixture.Resolve = ids => ids.Where(id => id > 2).ToDictionary(id => id,
            id => id == 3 ? new OfficialFleetMemberIdentity(id, "restricted") : Visible(id));
        await fixture.Snapshot(Enumerable.Range(1, 105).Select(id => Member(id)).ToArray());
        Check(fixture.Batches.Count == 1 && fixture.Batches[0].SequenceEqual(Enumerable.Range(1, 100).Select(i => (long)i)),
            "only the first 100 unmapped IDs enter the batch");
        var initial = fixture.Publications.Last().Members.Select(row => row.AccountId).ToArray();
        Check(initial.Length == 98 && initial.Contains(Subject(105)) &&
            !initial.Intersect(new[] { Subject(1), Subject(2), Subject(3), Subject(101) }).Any(),
            "cached identities are preferred and unknown or restricted identities are omitted");
        fixture.Clock.Advance(TimeSpan.FromMinutes(5) - TimeSpan.FromSeconds(1));
        fixture.FleetPreference = false;
        fixture.Activity.RecheckPreferences();
        fixture.FleetPreference = true;
        await fixture.Snapshot(Member(1), Member(3), Member(101), Member(102));
        Check(fixture.Batches.Count == 1, "reopening cannot bypass the five-minute budget");
        fixture.Clock.Advance(TimeSpan.FromSeconds(1));
        await fixture.Snapshot(Member(1), Member(2), Member(3), Member(101), Member(102), Member(105));
        Check(fixture.Batches.Count == 2 && fixture.Batches[1].SequenceEqual([1L, 2L, 3L, 101L, 102L]),
            "after the budget resets, current IDs with missing or expired observations are read again");
        // Expired negative results can be reread once the budget allows it. Restrictions and blocks
        // can be lifted, so a fresh response is needed to check authorization again.
        // IDs 101 and 102 both received five-second observations in the second batch.
        fixture.Clock.Advance(TimeSpan.FromMinutes(5));
        await fixture.Snapshot(Member(1), Member(3), Member(101), Member(102), Member(105));
        Check(fixture.Batches.Count == 3 && fixture.Batches[2].SequenceEqual([1L, 3L, 101L, 102L]),
            "missing and expired observations are reread while the fresh observation for 105 stays mapped");
    }

    internal static async Task IdentityRevocationAndExpiry()
    {
        var visible = Visible(1) with { AvatarImageData = "fixture-avatar" };
        foreach (var revoked in new[]
        {
            visible with { BusinessSubjectId = null, ProfileEntryAllowed = false },
            visible with { Callsign = null, CallsignModerated = true }
        })
        {
            using var fixture = new Fixture { Resolve = _ => new Dictionary<long, OfficialFleetMemberIdentity> { [1] = visible } };
            var first = fixture.Observation(visible);
            await fixture.Snapshot(Member(1));
            var old = fixture.Publications.Last();
            Check(old.Members.Single().AccountId == Subject(1), "cache initially projects the authorized identity");

            fixture.Clock.Advance(TimeSpan.FromSeconds(1));
            fixture.Activity.Remember(fixture.Viewer, Fleet, [fixture.Observation(revoked)]);
            fixture.Activity.Remember(fixture.Viewer, Fleet, [first]);
            await fixture.Activity.ProjectionWork.WaitAsync(TimeSpan.FromSeconds(5));
            Check(old.IsCurrent?.Invoke() == false && fixture.Publications.Last().Members.Length == 0,
                "a blocked or moderated identity leaves the projection without a new presence snapshot");

            fixture.Clock.Advance(TimeSpan.FromMinutes(5));
            await fixture.Snapshot(Member(1));
            var renewed = fixture.Publications.Last();
            Check(renewed.Members.Single().AccountId == Subject(1), "a fresh authorized read restores the projection");

            fixture.Clock.Advance(TimeSpan.FromSeconds(5));
            Check(renewed.IsCurrent?.Invoke() == false, "the original wire deadline invalidates pending activity");
            await fixture.Snapshot(Member(1, "inGame"));
            Check(fixture.Publications.Last().Members.Length == 0,
                "expired identity cannot project a new presence state while awaiting authorization");
            fixture.Clock.UtcOffset = TimeSpan.FromSeconds(-4);
            await fixture.Snapshot(Member(1));
            Check(fixture.Publications.Last().Members.Length == 0,
                "a wall clock correction cannot restore an expired identity");
        }
    }

    internal static async Task InFlightAuthorizationCannotUndoRevocation()
    {
        foreach (var legacy in new[] { false, true })
        {
            using var fixture = new Fixture();
            var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var response = new TaskCompletionSource<IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation>>(
                TaskCreationOptions.RunContinuationsAsynchronously);
            var serverTime = fixture.Clock.GetUtcNow().AddSeconds(2);
            fixture.ReadObservations = _ =>
            {
                started.SetResult();
                return response.Task;
            };

            var snapshot = fixture.Snapshot(Member(1), Member(2));
            await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
            fixture.Clock.Advance(TimeSpan.FromSeconds(1));
            var blocked = new OfficialFleetMemberIdentity(1, "restricted");
            if (legacy)
                fixture.Activity.RememberRestrictions(fixture.Viewer, Fleet, [blocked]);
            else
                fixture.Activity.Remember(fixture.Viewer, Fleet, [fixture.Observation(blocked)]);
            response.SetResult(new Dictionary<long, OfficialFleetMemberIdentityObservation>
            {
                [1] = new(Visible(1), serverTime, serverTime.AddSeconds(5)),
                [2] = new(Visible(2), serverTime, serverTime.AddSeconds(5))
            });
            await snapshot.WaitAsync(TimeSpan.FromSeconds(5));
            Check(fixture.Publications.All(p => p.Members.All(row => row.AccountId != Subject(1))) &&
                fixture.Publications.Last().Members.Single().AccountId == Subject(2),
                "the earlier authorization cannot restore the revoked member or discard the unaffected member");

            fixture.Activity.Remember(fixture.Viewer, Fleet,
                [new(Visible(1), serverTime, serverTime.AddSeconds(5))]);
            await fixture.Snapshot(Member(1), Member(2));
            Check(fixture.Publications.Last().Members.All(row => row.AccountId != Subject(1)),
                "page results without a request generation cannot restore a revoked member");

            fixture.ReadObservations = null;
            fixture.Clock.Advance(TimeSpan.FromMinutes(5) - TimeSpan.FromSeconds(2));
            await fixture.Snapshot(Member(1));
            Check(fixture.Batches.Count == 1 && fixture.Publications.Last().Members.Length == 0,
                "revocation does not bypass the identity read budget");
            fixture.Clock.Advance(TimeSpan.FromSeconds(1));
            await fixture.Snapshot(Member(1));
            Check(fixture.Batches.Count == 2 && fixture.Publications.Last().Members.Single().AccountId == Subject(1),
                "an authorized read started after revocation can restore the member when the budget allows");
        }
    }

    internal static async Task ForwardUtcExpirySurvivesRollback()
    {
        using var fixture = new Fixture();
        var visible = Visible(1);
        var original = fixture.Observation(visible);
        await fixture.Snapshot(Member(1));
        var old = fixture.Publications.Last();
        Check(old.Members.Single().AccountId == Subject(1), "identity is initially projected");

        fixture.Clock.UtcOffset = TimeSpan.FromSeconds(6);
        await fixture.Snapshot(Member(1));
        Check(fixture.Publications.Last().Members.Length == 0 && old.IsCurrent?.Invoke() == false,
            "a forward UTC jump expires the observation and removes the identity");

        fixture.Clock.UtcOffset = TimeSpan.Zero;
        await fixture.Snapshot(Member(1));
        Check(fixture.Batches.Count == 1 && fixture.Publications.Last().Members.Length == 0,
            "rolling UTC back without advancing monotonic time cannot restore the cached identity");
        fixture.Activity.Remember(fixture.Viewer, Fleet, [original with { Identity = visible with { Callsign = "Replay" } }]);
        await fixture.Snapshot(Member(1));
        Check(fixture.Publications.Last().Members.Length == 0,
            "a changed payload at the expired observation watermark cannot restore the identity");

        fixture.Clock.Advance(TimeSpan.FromSeconds(1));
        fixture.Activity.Remember(fixture.Viewer, Fleet, [fixture.Observation(visible)]);
        await fixture.Activity.ProjectionWork.WaitAsync(TimeSpan.FromSeconds(5));
        Check(fixture.Publications.Last().Members.Single().AccountId == Subject(1),
            "a strictly newer authorized observation can restore the identity");
        Check(old.IsCurrent?.Invoke() == false, "renewal does not reactivate the expired publication");
    }

    internal static async Task AccountAndGenerationFences()
    {
        foreach (var replacement in new OfficialFleetConnectedTarget[] { new(OtherOwner, 1), new(Owner, 2) })
        {
            using var fixture = new Fixture();
            await fixture.Snapshot(Member(1));
            var oldConsumer = fixture.LastConsumer!;
            var oldViewer = fixture.Viewer;
            fixture.Viewer = replacement;
            fixture.Activity.AccountChanged();
            oldConsumer(new(oldViewer.Owner, oldViewer.Generation, Fleet, 50, [Member(2)]));
            await fixture.Snapshot(Member(1));
            fixture.LastConsumer!(new(oldViewer.Owner, oldViewer.Generation, Fleet, 51, [Member(2)]));
            await fixture.Activity.ProjectionWork;
            Check(fixture.Publications.Count == 2 && fixture.Publications.All(p => p.EstablishFleetBaseline) &&
                fixture.Publications.All(p => p.Members.All(m => m.AccountId != Subject(2))),
                "old account and generation snapshots are discarded");
            if (replacement.Owner == Owner)
            {
                Check(fixture.Batches.Count == 1 && fixture.Publications.Last().Members.Length == 0,
                    "a new generation clears the mapping while the same account retains its request budget");
                fixture.Clock.Advance(TimeSpan.FromMinutes(5));
                await fixture.Snapshot(Member(1));
            }
            Check(fixture.Batches.Count == 2 && fixture.Batches.All(batch => batch.SequenceEqual([1L])),
                "after the login changes the ID must be resolved anew");
        }
    }

    private static OfficialFleetConnectedMember Member(long id, string presence = "online") => new(id, presence, null, null, null);
    private static string Subject(long id) => "fixture-subject-" + id;
    private static string Callsign(long id) => "Pilot" + id;
    private static OfficialFleetMemberIdentity Visible(long id) => new(id, "visible", Subject(id), Callsign(id));
    private static void Check(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }

    private sealed class FakeClock : TimeProvider
    {
        private long _time;
        internal TimeSpan UtcOffset;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => _time;
        public override DateTimeOffset GetUtcNow() => DateTimeOffset.UnixEpoch.AddTicks(_time) + UtcOffset;
        internal void Advance(TimeSpan amount) => _time += amount.Ticks;
    }

    private sealed class Wire : IOfficialFleetConnectedTransport
    {
        internal long Version;
        internal bool Unsupported;
        internal int WaitCalls, ListCalls;
        internal OfficialFleetConnectedMember[] Members = [];
        internal Func<CancellationToken, Task<OfficialFleetConnectedResult>>? Wait;
        public Task<OfficialFleetConnectedResult> WaitActivityAsync(OfficialFleetConnectedTarget target, string sourceRef,
            long after, int waitSeconds, CancellationToken token, Action<string> reopening)
        {
            WaitCalls++;
            return Wait?.Invoke(token) ?? Task.FromResult(Unsupported ? new(OfficialFleetConnectedStatus.Unsupported, 404) :
                new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, Version: Version));
        }
        public Task<OfficialFleetConnectedResult> ReadListAsync(OfficialFleetConnectedTarget target, string sourceRef, CancellationToken token)
        {
            ListCalls++;
            return Task.FromResult(Unsupported ? new(OfficialFleetConnectedStatus.Unsupported, 404) :
                new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, List: new(sourceRef, Version, Members)));
        }
        public Task<OfficialFleetConnectedResult> ReportAsync(OfficialFleetConnectedTarget target, OfficialFleetConnectedReport report,
            Func<long?> admit, CancellationToken token) => throw new InvalidOperationException("unexpected report");
        public Task WithdrawAsync(BridgeAccountContext owner, long seq, CancellationToken token) =>
            throw new InvalidOperationException("unexpected withdrawal");
    }

    private sealed class Fixture : IDisposable
    {
        internal readonly FakeClock Clock = new();
        internal readonly Wire Transport = new();
        internal readonly OfficialFleetConnectedWatcher Watcher;
        internal readonly OfficialFleetConnectedActivity Activity;
        internal readonly Dictionary<long, OfficialFleetMemberIdentity> Known = [];
        internal readonly List<long[]> Batches = [];
        internal readonly List<PlayerActivitySourceSnapshot> Publications = [];
        internal Action<OfficialFleetConnectedSnapshot?>? LastConsumer;
        internal Action<PlayerActivitySourceSnapshot>? Published;
        internal Func<long[], IReadOnlyDictionary<long, OfficialFleetMemberIdentity>> Resolve =
            ids => ids.ToDictionary(id => id, Visible);
        internal Func<long[], Task<IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation>>>? ReadObservations;
        internal OfficialFleetConnectedTarget Viewer = new(Owner, 1);
        internal string? Source = Fleet;
        internal bool FleetPreference = true, Observing = true;

        internal Fixture()
        {
            Watcher = new(() => true, () => Viewer, _ => Source, Transport, _ => { }, Clock, start: false)
                { BeforePoll = () => Activity!.Refresh() };
            Activity = new(Watcher, consumer => Watcher.Subscribe(LastConsumer = consumer), Desired,
                (_, _, ids, _, current) =>
                {
                    current();
                    Batches.Add(ids);
                    return ReadObservations?.Invoke(ids) ?? Task.FromResult<IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation>>(
                        Resolve(ids).ToDictionary(pair => pair.Key, pair => Observation(pair.Value)));
                }, (_, snapshot) => { Publications.Add(snapshot); Published?.Invoke(snapshot); }, Clock);
        }

        private (OfficialFleetConnectedTarget, string)? Desired() =>
            FleetPreference && Observing && Source is { } source ? (Viewer, source) : null;

        internal async Task Poll()
        {
            await Watcher.PollOnceAsync();
            await Activity.ProjectionWork.WaitAsync(TimeSpan.FromSeconds(5));
        }

        internal Task Snapshot(params OfficialFleetConnectedMember[] members)
        {
            Activity.Remember(Viewer, Source ?? Fleet, Known.Values.Select(Observation));
            Transport.Members = members;
            Transport.Version++;
            return Poll();
        }

        internal OfficialFleetMemberIdentityObservation Observation(OfficialFleetMemberIdentity identity)
        {
            var now = Clock.GetUtcNow();
            return new(identity, now, now.AddSeconds(5));
        }

        public void Dispose() { Activity.Dispose(); Watcher.Dispose(); }
    }

    private sealed class Cards : IDesktopNotificationSink
    {
        private readonly string _root = Path.Combine(Path.GetTempPath(), "sb-074-cards-" + Guid.NewGuid().ToString("N"));
        private readonly PlayerActivityRuntime _runtime;
        private readonly TimeSpan _oldSettle = PlayerActivityRuntime.OfflineSettle;
        private long _sequence;
        internal readonly ConcurrentQueue<DesktopNotification> Seen = new();

        internal Cards(Fixture fixture)
        {
            var store = new PlayerActivityPreferencesStore(_root);
            store.Save(new(Scope: 4, StoppedGame: true, BackgroundOnly: false), store.Read().Revision, writeOfficialFleet: true);
            PlayerActivityRuntime.OfflineSettle = TimeSpan.FromMilliseconds(50);
            long Timestamp() => Stopwatch.GetTimestamp() + (long)(fixture.Clock.GetUtcNow().ToUnixTimeSeconds() * (double)Stopwatch.Frequency);
            _runtime = new(_root, () => fixture.Viewer.Generation, this, () => new(true, true, false, false), Timestamp)
                { GameSettle = TimeSpan.Zero };
            fixture.Published = value => _runtime.Observe(new(fixture.Viewer.Generation, "scope", value.Source, value.Source,
                Interlocked.Increment(ref _sequence), value.IsComplete,
                value.Members.Select(row => new PlayerActivityObservedMember(row.AccountId, row.Callsign, row.GameId,
                    row.Presence, false, row.AllowsPresenceEvents, PolicySources: row.PolicySources)).ToArray(), value.IsCurrent!)
                { ConnectedFleet = value.ConnectedFleet, EstablishFleetBaseline = value.EstablishFleetBaseline });
        }

        internal Task Friend(long id, string presence) => _runtime.ObserveAsync(new(1, "scope", "friends", "friends",
            Interlocked.Increment(ref _sequence), true, [new(Subject(id), Callsign(id), "", presence, false, true)], () => true));

        internal async Task Expect(string kind, long id, params string[] labels)
        {
            await _runtime.OfflineSettleWork.WaitAsync(TimeSpan.FromSeconds(5));
            var seen = Seen.Select(card => card.Activity is { } a ? a.Kind + "[" + string.Join(",", a.Sources ?? []) + "]" : "?").ToArray();
            Check(Seen.TryDequeue(out var card) && card.Activity is { } activity && activity.Kind == kind &&
                activity.Callsign == Callsign(id) && activity.Sources!.SequenceEqual(labels) && Seen.IsEmpty,
                "expected exactly one " + kind + " card with the selected source; seen " + seen.Length + ": " + string.Join(" ", seen));
        }

        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token)
        {
            Seen.Enqueue(notification);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose()
        {
            _runtime.Dispose();
            PlayerActivityRuntime.OfflineSettle = _oldSettle;
            if (Directory.Exists(_root)) Directory.Delete(_root, true);
        }
    }
}

// Reuse the account and HTTP fixtures from the existing member-page regressions.
internal static partial class OfficialFleetReadTests
{
    internal static async Task ConnectedActivityTakesOverRealMemberPage()
    {
        const string source = "officialFleet:7";
        var pilot = "scm-v1:" + new string('a', 64);
        var wing = "scm-v1:" + new string('b', 64);
        var self = "scm-v1:" + new string('c', 64);
        var root = Path.Combine(Path.GetTempPath(), "sb-074-host-" + Guid.NewGuid().ToString("N"));
        try
        {
            using var scm = new Handler();
            using var host = Host(scm);
            using var relayWire = new OfficialFleetDiagnosticFixture.Handler();
            using var relay = new PrivacyRelayWriter(new Uri("https://fixture.invalid/"), relayWire);
            host.ConfigurePrivacyWriter(relay);
            host.ConfigureOfficialRealtime(true);
            using var account = new AccountBridgeRuntime(host, privacy: new LocalPrivacyStore(root));
            using var sink = new UnusedConnectedActivitySink();
            using var activity = new PlayerActivityRuntime(root, () => host.Generation, sink, () => new(true, true, false, false));
            Require(account.ConfigureOfficialFleetConnected(start: false) && account.ConfigurePlayerActivity(activity), "normal Host wiring");
            var observed = new ConcurrentQueue<PlayerActivityObservation>();
            host.PlayerActivityObserved = observed.Enqueue;
            var owner = host.CurrentContext!;
            host.ObserveFleetNotificationMembership(owner, host.Generation, source);

            var routeReady = false;
            var listCalls = 0;
            var version = 1;
            var total = 1;
            var readingPage = false;
            var batches = new List<long[]>();
            scm.Failure = (request, token) => request.RequestUri!.AbsolutePath switch
            {
                "/app-api/starbridge/v1/official-fleet/connected" => List(),
                "/app-api/starbridge/v1/official-fleet/connected/activity" => Reply(new { schemaVersion = 1, sourceRef = source, version }),
                "/app-api/member/organization/member/page" => Reply(new { code = 0, data = new { total, list = new[] {
                    new { userId = 101, nickname = "Pilot", organizationRank = "Member", signInStatus = 2, lastTime = 999 } } } }),
                "/app-api/starbridge/v1/business-identity" => Reply(new { schemaVersion = 1, issuer = "fixture",
                    subject = owner.Subject, businessSubjectId = self, scopes = new[] { "profile.read" } }),
                "/app-api/starbridge/v1/official-fleet/member-identities" => Identities(request, token),
                _ => null
            };

            Task<HttpResponseMessage> Reply(object payload) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = System.Net.Http.Json.JsonContent.Create(payload) });
            Task<HttpResponseMessage> List()
            {
                listCalls++;
                if (!routeReady) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
                var ids = version == 1 ? new[] { "101" } : new[] { "101", "102" };
                return Reply(new { schemaVersion = 1, sourceRef = source, version,
                    members = ids.Select(id => new { memberId = id, presence = "online" }).ToArray() });
            }
            async Task<HttpResponseMessage> Identities(HttpRequestMessage request, CancellationToken token)
            {
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Require(body.RootElement.GetProperty("schemaVersion").GetInt32() == 2, "activity uses dated identity observations");
                var ids = body.RootElement.GetProperty("memberIds").EnumerateArray().Select(id => id.GetInt64()).ToArray();
                if (!readingPage) batches.Add(ids);
                var now = DateTimeOffset.UtcNow;
                return await Reply(new { schemaVersion = 2, sourceRef = source, members = ids.Select(id =>
                    new { memberId = id, state = "visible", businessSubjectId = id == 101 ? pilot : wing, callsign = id == 101 ? "Pilot" : "Wing",
                        identityObservedAtUtc = now.ToString("O"), identityValidUntilUtc = now.AddSeconds(5).ToString("O") }
                ).ToArray() });
            }

            var cell = new { state = "notInGame", value = (string?)null, confidence = (string?)null };
            relayWire.Body = JsonSerializer.Serialize(new { schemaVersion = 4, sourceRef = source,
                coverage = "requestedOwners", requestedOwnerCount = 1, members = new[] { new {
                    ownerBusinessSubjectId = pilot, presence = "offline", server = cell, ship = cell, location = cell,
                    arrivalPending = false, arrivalTargetCode = (string?)null, serverRegion = (string?)null,
                    hasServerSession = (bool?)null, locationHiddenReason = (string?)null
                } }, supportedFilters = new[] { "all" }, runtimeCapabilities = new {
                    presence = true, server = true, ship = true, location = true, onlineCount = false, inGameCount = false
                } });

            async Task Page()
            {
                readingPage = true;
                try
                {
                    await host.GetOfficialFleetRuntimeMembersAsync(owner, JsonSerializer.SerializeToElement(new
                        { schemaVersion = 2, sourceRef = source, search = "", filter = "all", pageNumber = 1, pageSize = 25 }), default);
                }
                finally { readingPage = false; }
            }
            var watcher = account.OfficialFleetConnectedWatcher!;
            var store = new PlayerActivityPreferencesStore(root);
            void Preference(bool enabled) =>
                store.Save(new(OfficialFleet: enabled), store.Read().Revision, writeOfficialFleet: true);

            Preference(false);
            await watcher.PollOnceAsync();
            Require(!watcher.HasConsumers && listCalls == 0, "disabled Host settings send no r54 list read");
            Preference(true);
            await watcher.PollOnceAsync();
            Require(watcher.Unsupported && listCalls == 1, "Host sees mocked Hong Kong 404");
            total = 26;
            await Page();
            Require(observed.IsEmpty, "partial legacy page does not publish");
            total = 1;
            await Page();
            for (var attempt = 0; observed.IsEmpty && attempt < 100; attempt++) await Task.Delay(10);
            Require(observed.TryDequeue(out var legacy) && legacy.Members.Single().Presence == "offline",
                "a complete legacy page still publishes with r54 unsupported");

            Preference(false);
            await watcher.PollOnceAsync();
            routeReady = true;
            Preference(true);
            await watcher.PollOnceAsync();
            await host.ConnectedFleetActivity!.ProjectionWork.WaitAsync(TimeSpan.FromSeconds(5));
            Require(observed.TryDequeue(out var connected) && connected.EstablishFleetBaseline &&
                connected.SourceKey == legacy!.SourceKey && connected.Members.Single().MemberKey == legacy.Members.Single().MemberKey &&
                batches.Count == 0, "r54 uses the same opaque keys and reuses the real page's cached mapping");
            await Page();
            Require(observed.IsEmpty, "the real page path is suppressed while the watcher owns activity");
            version++;
            await watcher.PollOnceAsync();
            await host.ConnectedFleetActivity.ProjectionWork.WaitAsync(TimeSpan.FromSeconds(5));
            Require(batches.Count == 1 && batches[0].SequenceEqual([102L]) && observed.Last().Members.Length == 2,
                "only the new ID enters the existing HTTP identity batch");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private sealed class UnusedConnectedActivitySink : IDesktopNotificationSink
    {
        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token) => ValueTask.FromResult(true);
        public void Clear() { }
        public void Dispose() { }
    }
}
