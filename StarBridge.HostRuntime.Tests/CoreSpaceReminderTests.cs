using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

/// D381: SCM Core room invitations and join requests reach the same sound and
/// reminder card as Relay room reminders, from first pages the client reads.
internal static class CoreSpaceReminderTests
{
    private const string Read = "socialSpaces.read";
    private static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }

    private sealed class Domain : IBridgeRequestDispatcher
    {
        internal Func<BridgeEnvelope, object> Value = _ => new { };
        internal bool Failed;
        internal int Calls;
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
        {
            Calls++;
            return ValueTask.FromResult(new BridgeDispatchBatch(Failed
                ? BridgeEnvelope.ErrorResponse(request, new("socialSpaces.forbidden", "forbidden"))
                : BridgeEnvelope.Response(request, Value(request)), []));
        }
        public void Dispose() { }
    }

    private sealed class Clock : TimeProvider
    {
        internal long Seconds;
        public override long TimestampFrequency => 1;
        public override long GetTimestamp() => Seconds;
        public override DateTimeOffset GetUtcNow() => DateTimeOffset.Parse("2026-11-28T00:00:00Z").AddSeconds(Seconds);
    }

    private sealed class Output : INotificationAudioOutput
    {
        internal int Plays;
        public bool TryPlay(byte[] bytes) { Plays++; return true; }
        public void Stop() { }
        public void Dispose() { }
    }

    private static object Request(long id, string kind, DateTimeOffset created, string state = "PENDING", double hours = 1) => new
    {
        id, kind, actorId = 7, targetUserId = 8, state, createdAt = created, expiresAt = created.AddHours(hours)
    };

    private static object Invitations(IEnumerable<object> requests, IEnumerable<object>? groups = null) => new
    {
        schemaVersion = 1,
        data = new
        {
            items = requests.Select(request => new { kind = "PARTY", spaceKey = "party-a", spaceName = "Party", request })
                .Concat((groups ?? []).Select(request => new { kind = "GROUP", spaceKey = "group-a", spaceName = "Group", request })).ToArray(),
            nextAfter = (long?)null
        }
    };

    private static object Applications(IEnumerable<object> requests) => new
    {
        schemaVersion = 1,
        data = new { items = requests.ToArray(), nextAfter = (long?)null }
    };

    internal static async Task Run()
    {
        Pages();
        await Reminder();
        await Sound();
    }

    // Only the first page of received invitations, or of one PARTY's join requests.
    private static void Pages()
    {
        var owner = new BridgeAccountContext("test", "scm", "one");
        BridgeEnvelope Ask(object payload) => BridgeEnvelope.Request(Read, "r", 1, payload, owner);
        Check(CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "invitations", limit = 30 })), "Invitations first page");
        Check(CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "invitations", after = 0 })), "after = 0 is the first page");
        Check(!CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "invitations", after = 40 })), "Later pages are history");
        Check(CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "applications", kind = "PARTY", spaceKey = "party-a" })), "PARTY join requests");
        Check(!CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "applications", kind = "GROUP", spaceKey = "group-a" })), "GROUP has no join requests");
        Check(!CoreSpaceReminderObserver.Handles(Ask(new { schemaVersion = 1, operation = "history", kind = "PARTY", spaceKey = "party-a" })), "Chat history is not a reminder");
        Check(!CoreSpaceReminderObserver.Handles(BridgeEnvelope.Request("socialSpaces.write", "w", 1,
            new { schemaVersion = 1, operation = "invite", kind = "PARTY", spaceKey = "party-a" }, owner)), "Writes are never observed");
    }

    private static async Task Reminder()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-core-room-reminder-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            long generation = 3;
            using var settings = new NotificationSettingsBridgeDispatcher(root, () => generation, () => true);
            var domain = new Domain();
            using var composite = new CompositeBridgeDispatcher(domain, domain, domain, notifications: settings);
            var owner = new BridgeAccountContext("test", "scm", "one");
            var invites = new List<object>();
            var joins = new List<object>();
            var groupInvites = new List<object>();
            var now = DateTimeOffset.UtcNow;
            domain.Value = request => request.Payload.GetProperty("operation").GetString() == "invitations"
                ? Invitations(invites, groupInvites) : Applications(joins);
            async Task<BridgeEnvelope> Call(object payload, BridgeAccountContext? actor = null) =>
                (await composite.DispatchAsync(BridgeEnvelope.Request(Read, Guid.NewGuid().ToString("N"), generation, payload, actor ?? owner))).Response;
            Task<BridgeEnvelope> ReadInvites(BridgeAccountContext? actor = null) =>
                Call(new { schemaVersion = 1, operation = "invitations", limit = 30 }, actor);
            Task<BridgeEnvelope> ReadJoins() =>
                Call(new { schemaVersion = 1, operation = "applications", kind = "PARTY", spaceKey = "party-a", limit = 30 });
            static bool Quiet(BridgeEnvelope response) => !response.Payload.TryGetProperty("localReminder", out _);
            static int Count(BridgeEnvelope response, string name) => response.Payload.GetProperty("localReminder").GetProperty(name).GetInt32();

            invites.Add(Request(1, "INVITE", now.AddHours(-1)));
            Check(Quiet(await ReadInvites()), "The first page is the baseline, never a reminder");
            invites.Add(Request(2, "INVITE", now));
            var fresh = await ReadInvites();
            Check(Count(fresh, "invitations") == 1 && Count(fresh, "applications") == 0 && fresh.AccountContext == owner,
                "A new pending invitation is one room reminder for the same owner");
            Check(fresh.Payload.GetProperty("data").GetProperty("items").GetArrayLength() == 2, "The page itself is unchanged");
            Check(Quiet(await ReadInvites()), "Reading again never repeats");
            var newest = invites[^1];
            invites.RemoveAt(invites.Count - 1);
            Check(Quiet(await ReadInvites()), "An older page answered late stays quiet");
            invites.Add(newest);
            Check(Quiet(await ReadInvites()), "Pages answered out of order never repeat an announced invitation");

            invites.Add(Request(3, "INVITE", now.AddMinutes(-30)));
            invites.Add(Request(4, "INVITE", now, state: "ACCEPTED"));
            invites.Add(Request(5, "INVITE", now.AddHours(-2), hours: 1));
            Check(Quiet(await ReadInvites()), "Old, answered or expired invitations stay quiet");

            Check(Quiet(await ReadJoins()), "A room's first join-request page is its own baseline");
            joins.Add(Request(9, "APPLICATION", now));
            var joined = await ReadJoins();
            Check(Count(joined, "applications") == 1 && Count(joined, "invitations") == 0, "A new join request is a room reminder");

            domain.Failed = true;
            Check((await ReadJoins()).Status == "error", "A refused join-request page passes through");
            domain.Failed = false;
            invites.Add(Request(6, "INVITE", now));
            Check(Count(await ReadInvites(), "invitations") == 1, "A refused join-request page keeps the invitation baseline");

            var later = await Call(new { schemaVersion = 1, operation = "invitations", after = 40, limit = 30 });
            Check(Quiet(later) && later.Status == "ok", "Later pages are never observed");

            var other = new BridgeAccountContext("test", "scm", "two");
            invites.Add(Request(10, "INVITE", now));
            Check(Quiet(await ReadInvites(other)), "Another account starts from its own baseline");
            Check(Quiet(await ReadInvites()), "Back on the first account: a new baseline");
            generation++;
            invites.Add(Request(11, "INVITE", now));
            Check(Quiet(await ReadInvites()), "A new session generation starts from its own baseline");
            invites.Add(Request(12, "INVITE", now));
            Check(Count(await ReadInvites(), "invitations") == 1, "and then reminds as before");

            // D389: a group invitation is counted apart and follows its own mode.
            groupInvites.Add(Request(20, "INVITE", now));
            var group = await ReadInvites();
            Check(Count(group, "groupInvitations") == 1 && Count(group, "invitations") == 0 && Count(group, "applications") == 0,
                "A group invitation is a group reminder, not a room one");
            settings.SavePolicies(owner, 0, Guid.NewGuid().ToString("N"), [], () => true, groupMode: NotificationSourceMode.DoNotDisturb);
            groupInvites.Add(Request(21, "INVITE", now));
            Check(Quiet(await ReadInvites()), "Group do-not-disturb silences group invitations");
            groupInvites.Add(Request(22, "INVITE", now));
            invites.Add(Request(23, "INVITE", now));
            var mixed = await ReadInvites();
            Check(Count(mixed, "invitations") == 1 && !mixed.Payload.GetProperty("localReminder").TryGetProperty("groupInvitations", out _),
                "Rooms still remind while groups are on do-not-disturb");
            settings.SavePolicies(owner, 1, Guid.NewGuid().ToString("N"), [new("room", NotificationSourceMode.DoNotDisturb)], () => true,
                groupMode: NotificationSourceMode.Normal);
            groupInvites.Add(Request(24, "INVITE", now));
            invites.Add(Request(25, "INVITE", now));
            var groupsOnly = await ReadInvites();
            Check(Count(groupsOnly, "groupInvitations") == 1 && Count(groupsOnly, "invitations") == 0,
                "Groups still remind while rooms are on do-not-disturb");
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }

    private static async Task Sound()
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-core-room-audio-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var wave = NotificationAudioTests.Wave();
            File.WriteAllBytes(Path.Combine(root, "soft.wav"), wave);
            File.WriteAllText(Path.Combine(root, "cue-catalog.v1.json"), NotificationAudioTests.Manifest(wave));
            File.WriteAllText(Path.Combine(root, "notification-audio.v1.json"), "{\"schemaVersion\":1,\"revision\":4,\"enabled\":true,\"volume\":0.3}");
            var clock = new Clock();
            var output = new Output();
            var domain = new Domain();
            long generation = 1;
            using var audio = new NotificationAudioBridgeDispatcher(root, NotificationAudioCatalog.Load(root), output,
                () => generation, () => true, clock);
            using var composite = new CompositeBridgeDispatcher(domain, domain, domain, audio: audio);
            var owner = new BridgeAccountContext("test", "scm", "one");
            var invites = new List<object>();
            var groups = new List<object>();
            domain.Value = _ => Invitations(invites, groups);
            async Task ReadInvites(int seconds = 30)
            {
                clock.Seconds += seconds;
                var response = (await composite.DispatchAsync(BridgeEnvelope.Request(Read, Guid.NewGuid().ToString("N"), generation,
                    new { schemaVersion = 1, operation = "invitations", limit = 30 }, owner))).Response;
                Check(response.Status == "ok", "Sound never changes the Core page");
            }

            invites.Add(Request(1, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 0, "The first page is silent");
            invites.Add(Request(2, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 1, "A new Core invitation plays the room sound once");
            await ReadInvites(); Check(output.Plays == 1, "No replay");
            invites.Add(Request(3, "INVITE", clock.GetUtcNow()));
            await ReadInvites(200); Check(output.Plays == 1, "After a long gap the page is a new baseline");
            invites.Add(Request(4, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 2, "The next new invitation sounds again");
            audio.ResetAutomaticSession();
            invites.Add(Request(5, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 2, "A session reset starts silent");
            Check(domain.Calls == 6, "The Host never reads Core on its own");

            // D389: group do-not-disturb silences group invitations only.
            new NotificationPolicyStore(root).Save(owner, 0, Guid.NewGuid().ToString("N"), [], () => true,
                groupMode: NotificationSourceMode.DoNotDisturb);
            groups.Add(Request(30, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 2, "A group invitation under group do-not-disturb is silent");
            invites.Add(Request(31, "INVITE", clock.GetUtcNow()));
            await ReadInvites(); Check(output.Plays == 3, "A room invitation still sounds");
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }
}
