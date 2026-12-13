using System.Diagnostics;
using System.Text.Json;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// 0.7.4 TODO 75 (user 11-22 "主舰队默认开"; 11-23 rule: new audiences default on): main fleet
// members have their own key, group from 2 people, and a grouped main fleet card shows at most
// once per 5 minutes per kind. Friends, room and organization behaviour is unchanged.
internal static class PlayerActivityOfficialFleetTests
{
    private sealed class Sink : IDesktopNotificationSink {
        internal readonly List<DesktopNotification> Seen = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token) {
            lock (Seen) Seen.Add(notification);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    internal static async Task Run()
    {
        Preferences();
        Bridge();
        var hold = PlayerActivityRuntime.GroupHold;
        var settle = PlayerActivityRuntime.OfflineSettle;
        var gap = PlayerActivityRuntime.FleetGroupGap;
        PlayerActivityRuntime.GroupHold = TimeSpan.FromMilliseconds(150);
        PlayerActivityRuntime.OfflineSettle = TimeSpan.FromMilliseconds(50);
        try {
            await AudienceKey();
            await FleetGrouping();
            await FriendsStillOutrankFleet();
            await FleetOfflineIsBaselineOnly();
            await StaleFleetKeepsBaseline();
            await FleetOfflineNeverOutranksRoom();
            await FirstSightingAfterFleetIsBaseline();
            await HeldBaselineExpires();
            await FleetOnlyReadAfterBaselineExpires();
            await UnnamedOrganizationMemberGoesOffline();
            await PrivateFleetMemberJoinsRoom();
            await PrivateFleetMemberAppearsInOtherSources();
            await PrivateFleetMemberLeavesAndRejoinsRoom();
        } finally {
            PlayerActivityRuntime.GroupHold = hold;
            PlayerActivityRuntime.OfflineSettle = settle;
            PlayerActivityRuntime.FleetGroupGap = gap;
        }
        Console.WriteLine("PASS 0.7.4 main fleet activity cards: own key default on, 2-person groups, 5-minute grouped cap");
    }

    private static string NewRoot(string name)
    {
        var root = Path.Combine(Path.GetTempPath(), "player-activity-fleet-" + name + "-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        return root;
    }

    private static void Preferences()
    {
        var root = NewRoot("prefs");
        try {
            var store = new PlayerActivityPreferencesStore(root);
            Check(store.Read().Value.OfficialFleet, "never saved: main fleet cards are on");
            var saved = store.Save(new(Scope: 0), store.Read().Revision);
            Check(saved.Value.OfficialFleet && store.Read().Value.OfficialFleet,
                "an older client's save (no main fleet key) leaves the default on");
            Check(!File.ReadAllText(Path.Combine(root, "notification.settings.json")).Contains(PlayerActivityPreferencesStore.OfficialFleetKey),
                "an older client's save does not write the main fleet key");
            store.Save(new(OfficialFleet: false), store.Read().Revision, writeOfficialFleet: true);
            Check(!store.Read().Value.OfficialFleet, "a saved off stays off");
            store.Save(new(Scope: 7, OfficialFleet: true), store.Read().Revision);
            Check(!store.Read().Value.OfficialFleet, "an older client's later save keeps the user's saved off");
            Check(store.Read().Value.Scope == 7, "the older client's own fields are still saved");
            // R1 P2-5: the WPF fallback page rewrites notification.settings.json as one record.
            File.WriteAllText(Path.Combine(root, "notification.settings.json"),
                "{\"EnablePlayerActivityNotifications\":true,\"PlayerActivityScope\":7,\"NotificationCooldownSeconds\":0}");
            Check(!store.Read().Value.OfficialFleet, "a whole-file rewrite of the shared settings keeps the saved main fleet off");
            File.WriteAllText(Path.Combine(root, "player-activity-official-fleet.json"), "{\"NotifyOfficialFleetActivity\":\"no\"}");
            Reject(() => store.Read(), "a malformed main fleet file is a storage failure, never a guess");
            File.Delete(Path.Combine(root, "player-activity-official-fleet.json"));
            // R2 P2-2: switching only the main fleet key changes the revision, so a stale editor cannot save over it.
            var before = store.Read().Revision;
            store.Save(new(Scope: 7, OfficialFleet: false), before, writeOfficialFleet: true);
            var afterOff = store.Read().Revision;
            Check(afterOff != before, "a main-fleet-only change gives a new revision");
            var staleEditor = false;
            try { store.Save(new(Scope: 3), afterOff == before ? afterOff : before); }
            catch (PlayerActivityPreferencesConflictException) { staleEditor = true; }
            Check(staleEditor && !store.Read().Value.OfficialFleet, "an editor holding the old revision cannot save over the main fleet change");
        } finally { Cleanup(root); }
    }

    private static void Bridge()
    {
        var root = NewRoot("bridge");
        try {
            using var bridge = new PlayerActivityPreferencesBridge(new(root), () => 2, () => true);
            JsonElement Dispatch(string name, object payload)
            {
                var response = bridge.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 2, payload)).Result.Response;
                Check(response.Status == "ok", name + " answered " + (response.Error?.Code ?? response.Status));
                return response.Payload;
            }
            var old = Dispatch("playerActivity.read", new { schemaVersion = 1 });
            Check(old.EnumerateObject().Count() == 12 && !old.TryGetProperty("notifyOfficialFleetActivity", out _),
                "an older client's read gets exactly the original 12 fields");
            var read = Dispatch("playerActivity.read", new { schemaVersion = 1, includeOfficialFleetActivity = true });
            Check(read.EnumerateObject().Count() == 13 && read.GetProperty("notifyOfficialFleetActivity").GetBoolean(),
                "a new client's read includes the main fleet key, on by default");
            var bad = bridge.DispatchAsync(BridgeEnvelope.Request("playerActivity.read", "bad", 2,
                new { schemaVersion = 1, includeOfficialFleetActivity = false })).Result.Response;
            Check(bad.Error?.Code == "playerActivity.invalid_request", "the read opt-in only accepts true");
            var revision = read.GetProperty("revision").GetString()!;
            var saved = Dispatch("playerActivity.save", new { schemaVersion = 1, expectedRevision = revision, enabled = true, scope = 2,
                position = 3, online = true, offline = true, startedGame = true, stoppedGame = false, backgroundOnly = true,
                reduceInGame = true, notifyOfficialFleetActivity = false });
            Check(!saved.GetProperty("notifyOfficialFleetActivity").GetBoolean(), "a new client can turn main fleet cards off");
            var legacy = Dispatch("playerActivity.save", new { schemaVersion = 1, expectedRevision = saved.GetProperty("revision").GetString(),
                enabled = true, scope = 6, position = 3, online = true, offline = true, startedGame = true, stoppedGame = false,
                backgroundOnly = true, reduceInGame = true });
            Check(legacy.EnumerateObject().Count() == 12, "an older client's save gets the original reply shape");
            Check(!Dispatch("playerActivity.read", new { schemaVersion = 1, includeOfficialFleetActivity = true })
                .GetProperty("notifyOfficialFleetActivity").GetBoolean(), "an older client's save keeps main fleet off");
            Check(PlayerActivityRuntime.Capabilities.Contains(PlayerActivityPreferencesBridge.OfficialFleetCapability),
                "the Host advertises the main fleet key so the settings page shows it");
        } finally { Cleanup(root); }
    }

    private static (PlayerActivityRuntime Runtime, Sink Sink, string Root) NewRuntime(string name,
        PlayerActivityPreferences prefs, bool writeFleet, Func<long>? timestamp = null)
    {
        var root = NewRoot(name);
        File.WriteAllText(Path.Combine(root, "notification.settings.json"), "{\"NotificationCooldownSeconds\":0}");
        var store = new PlayerActivityPreferencesStore(root);
        store.Save(prefs, store.Read().Revision, writeOfficialFleet: writeFleet);
        var sink = new Sink();
        return (new PlayerActivityRuntime(root, () => 1, sink, () => new(true, true, false, false), timestamp), sink, root);
    }

    private static PlayerActivityObservation Fleet(long sequence, string[] names, params string[] online) =>
        new(1, "scope", "officialFleet", "officialFleet", sequence, true,
            names.Select(name => new PlayerActivityObservedMember(name.ToLowerInvariant(), name, name.ToLowerInvariant(),
                online.Contains(name) ? "online" : "offline", false, true, null, ["officialFleet:fixture"])).ToArray(), () => true);

    private static async Task AudienceKey()
    {
        var names = new[] { "Alpha" };
        // Organization bit off, main fleet key on (the default): main fleet cards still come.
        var (runtime, sink, root) = NewRuntime("key-on", new(Scope: 4), writeFleet: false);
        try {
            await runtime.ObserveAsync(Fleet(1, names));
            await runtime.ObserveAsync(Fleet(2, names, "Alpha"));
            await WaitFor(() => Count(sink) == 1);
            Check(Count(sink) == 1 && Last(sink).Activity!.Sources!.Contains("officialFleet"),
                "main fleet cards follow their own key, not the organization bit");
        } finally { runtime.Dispose(); Cleanup(root); }
        // Organization bit on, main fleet key saved off: no main fleet card.
        (runtime, sink, root) = NewRuntime("key-off", new(Scope: 7, OfficialFleet: false), writeFleet: true);
        try {
            await runtime.ObserveAsync(Fleet(1, names));
            await runtime.ObserveAsync(Fleet(2, names, "Alpha"));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 0, "a saved off main fleet key stops main fleet cards even with the organization bit on");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static async Task FleetGrouping()
    {
        var names = new[] { "Alpha", "Bravo", "Charlie", "Delta" };
        PlayerActivityRuntime.FleetGroupGap = TimeSpan.FromMilliseconds(1200);
        var (runtime, sink, root) = NewRuntime("group", new(Scope: 7, StoppedGame: true), writeFleet: false);
        try {
            await runtime.ObserveAsync(Fleet(1, names));
            await runtime.ObserveAsync(Fleet(2, names, "Alpha", "Bravo"));
            Check(Count(sink) == 0, "two main fleet members coming online together are held");
            await WaitFor(() => Count(sink) >= 1);
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(100));
            Check(Count(sink) == 1 && Last(sink).Activity!.GroupNames?.Length == 2 && Last(sink).Activity!.Kind == "Online",
                "main fleet groups from 2 people");
            var firstGroup = Stopwatch.StartNew();
            await runtime.ObserveAsync(Fleet(3, names, "Alpha", "Bravo", "Charlie", "Delta"));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(150));
            Check(Count(sink) == 1, "a second grouped main fleet card of the same kind waits out the gap");
            await WaitFor(() => Count(sink) >= 2);
            Check(firstGroup.Elapsed >= TimeSpan.FromMilliseconds(900) && Count(sink) == 2 &&
                Last(sink).Activity!.GroupNames?.SequenceEqual(new[] { "Charlie", "Delta" }) == true,
                "later arrivals join the next grouped card after the gap");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static async Task FriendsStillOutrankFleet()
    {
        var names = new[] { "Alpha", "Bravo" };
        var (runtime, sink, root) = NewRuntime("friends", new(Scope: 7), writeFleet: false);
        try {
            await runtime.ObserveAsync(new(1, "scope", "friends", "friends", 1, true,
                names.Select(name => new PlayerActivityObservedMember(name.ToLowerInvariant(), name, name.ToLowerInvariant(),
                    "offline", false, true)).ToArray(), () => true));
            await runtime.ObserveAsync(Fleet(2, names));
            await runtime.ObserveAsync(new(1, "scope", "friends", "friends", 3, true,
                names.Select(name => new PlayerActivityObservedMember(name.ToLowerInvariant(), name, name.ToLowerInvariant(),
                    "online", false, true)).ToArray(), () => true));
            await runtime.ObserveAsync(Fleet(4, names, "Alpha", "Bravo"));
            await WaitFor(() => Count(sink) >= 2);
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(200));
            Check(Count(sink) == 2, "a friend who is also a main fleet member gets one card each, not two");
            lock (sink.Seen) Check(sink.Seen.All(notice => notice.Activity!.GroupNames is null &&
                notice.Activity.Sources!.Contains("friends")), "friend cards keep the friend rules (no 2-person grouping)");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    // R1 P2-1: offline rows set a baseline so an online edge fires; a main-fleet-only offline edge never cards.
    private static async Task FleetOfflineIsBaselineOnly()
    {
        var names = new[] { "Alpha" };
        var (runtime, sink, root) = NewRuntime("offline", new(Scope: 7, Offline: true), writeFleet: false);
        try {
            await runtime.ObserveAsync(Fleet(1, names));
            await runtime.ObserveAsync(Fleet(2, names, "Alpha"));
            await WaitFor(() => Count(sink) == 1);
            Check(Count(sink) == 1 && Last(sink).Activity!.Kind == "Online", "offline to online on the main fleet source gives an online card");
            await runtime.ObserveAsync(Fleet(3, names));
            await Task.Delay(PlayerActivityRuntime.OfflineSettle + PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 1, "a main-fleet-only offline edge (possibly private) never becomes a card");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    // R1 P2-2: a main fleet observation that ages out between change-driven reads keeps its baseline
    // while another source is evaluated, so the next read still turns the change into a card.
    private static async Task StaleFleetKeepsBaseline()
    {
        var names = new[] { "Alpha" };
        var (runtime, sink, root) = NewRuntime("stale", new(Scope: 7), writeFleet: false);
        try {
            var current = true;
            await runtime.ObserveAsync(new(1, "scope", "officialFleet", "officialFleet", 1, true,
                [new PlayerActivityObservedMember("alpha", "Alpha", "alpha", "offline", false, true, null, ["officialFleet:fixture"])],
                () => current));
            current = false;
            await runtime.ObserveAsync(new(1, "scope", "friends", "friends", 2, true,
                [new PlayerActivityObservedMember("bravo", "Bravo", "bravo", "offline", false, true)], () => true));
            await runtime.ObserveAsync(Fleet(3, names, "Alpha"));
            await WaitFor(() => Count(sink) == 1);
            Check(Count(sink) == 1 && Last(sink).Activity!.Kind == "Online" && Last(sink).Activity!.Callsign == "Alpha",
                "the change that triggered the next main fleet read still becomes a card after a stale gap");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static PlayerActivityObservation Room(long sequence, params (string Name, string Presence)[] members) =>
        new(1, "scope", "room", "room", sequence, true, members.Select(m => new PlayerActivityObservedMember(
            m.Name.ToLowerInvariant(), m.Name, m.Name.ToLowerInvariant(), m.Presence, false, true)).ToArray(), () => true);

    // R2 P1-1: a member visible in the room but private to the main fleet gets no false offline/online cards.
    private static async Task FleetOfflineNeverOutranksRoom()
    {
        var (runtime, sink, root) = NewRuntime("outrank", new(Scope: 7, Offline: true), writeFleet: false);
        try {
            await runtime.ObserveAsync(Room(1, ("Alpha", "offline")));
            await runtime.ObserveAsync(Room(2, ("Alpha", "online")));
            await WaitFor(() => Count(sink) == 1);
            Check(Count(sink) == 1 && Last(sink).Activity!.Sources!.SequenceEqual(new[] { "room" }), "the room online card comes as usual");
            await runtime.ObserveAsync(Fleet(1, ["Alpha"]));
            await Task.Delay(PlayerActivityRuntime.OfflineSettle + PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 1, "a main fleet offline row (possibly private) never outranks the room's online row");
            await runtime.ObserveAsync(Room(3, ("Alpha", "inGame")));
            await WaitFor(() => Count(sink) == 2);
            Check(Count(sink) == 2 && Last(sink).Activity!.Kind == "StartedGame" &&
                !Last(sink).Activity!.Sources!.Contains("officialFleet"), "room game cards keep flowing; the offline main fleet row adds no label");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    // R2 P1-2: someone last seen only on the main fleet who first appears in the room is a first sighting there.
    private static async Task FirstSightingAfterFleetIsBaseline()
    {
        var (runtime, sink, root) = NewRuntime("sighting", new(Scope: 7), writeFleet: false);
        try {
            var current = true;
            await runtime.ObserveAsync(new(1, "scope", "officialFleet", "officialFleet", 1, true,
                [new PlayerActivityObservedMember("alpha", "Alpha", "alpha", "offline", false, true, null, ["officialFleet:fixture"])],
                () => current));
            current = false;
            await runtime.ObserveAsync(Room(2, ("Alpha", "inGame")));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 0, "a first room sighting is not compared with the old main fleet state");
            await runtime.ObserveAsync(Room(3, ("Alpha", "offline")));
            // Past the offline settle, so the return is a real online edge, not a brief reconnect.
            await Task.Delay(PlayerActivityRuntime.OfflineSettle + PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            await runtime.ObserveAsync(Room(4, ("Alpha", "online")));
            await WaitFor(() => Count(sink) >= 1);
            Check(sink.Seen.Any(n => n.Activity!.Kind == "Online"), "after that, room changes give cards as usual");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    // R2 P1-2: the held baseline is bounded; long after the main fleet read it is gone.
    private static async Task HeldBaselineExpires()
    {
        var hold = PlayerActivityRuntime.FleetBaselineHold;
        PlayerActivityRuntime.FleetBaselineHold = TimeSpan.FromMilliseconds(100);
        var (runtime, sink, root) = NewRuntime("expire", new(Scope: 7), writeFleet: false);
        try {
            var current = true;
            await runtime.ObserveAsync(new(1, "scope", "officialFleet", "officialFleet", 1, true,
                [new PlayerActivityObservedMember("alpha", "Alpha", "alpha", "offline", false, true, null, ["officialFleet:fixture"])],
                () => current));
            current = false;
            await Task.Delay(250);
            await runtime.ObserveAsync(new(1, "scope", "friends", "friends", 2, true,
                [new PlayerActivityObservedMember("bravo", "Bravo", "bravo", "offline", false, true)], () => true));
            await runtime.ObserveAsync(Fleet(3, ["Alpha"], "Alpha"));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 0, "a main fleet read long after the last one only re-baselines");
        } finally {
            PlayerActivityRuntime.FleetBaselineHold = hold;
            runtime.Dispose(); Cleanup(root);
        }
    }

    // R3 P0-1 (a): someone private to the main fleet (shown offline there) who appears in your room is a
    // first sighting for the room, exactly as without the main fleet: no card.
    private static async Task PrivateFleetMemberJoinsRoom()
    {
        var (runtime, sink, root) = NewRuntime("private-join", new(Scope: 7), writeFleet: false);
        try {
            await runtime.ObserveAsync(Fleet(1, ["Alpha"]));
            await runtime.ObserveAsync(Room(2));
            await runtime.ObserveAsync(Room(3, ("Alpha", "online")));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(400));
            Check(Count(sink) == 0, "a member private to the main fleet who joins the room gives no card");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    // R3 P0-1 (b): the same member leaving the room and coming back gives no card either.
    private static async Task PrivateFleetMemberLeavesAndRejoinsRoom()
    {
        var (runtime, sink, root) = NewRuntime("private-rejoin", new(Scope: 7, Offline: true), writeFleet: false);
        try {
            await runtime.ObserveAsync(Room(1, ("Alpha", "online")));
            await runtime.ObserveAsync(Fleet(1, ["Alpha"]));
            await runtime.ObserveAsync(Room(2));
            await Task.Delay(PlayerActivityRuntime.OfflineSettle + PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            await runtime.ObserveAsync(Room(3, ("Alpha", "online")));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(400));
            Check(Count(sink) == 0, "leaving and rejoining the room while private to the main fleet gives no card");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static async Task FleetOnlyReadAfterBaselineExpires()
    {
        long timestamp = 0;
        var (runtime, sink, root) = NewRuntime("fleet-only-expire", new(Scope: 0), writeFleet: false,
            timestamp: () => timestamp);
        try {
            await runtime.ObserveAsync(Fleet(1, ["Alpha"]));
            timestamp += (long)((PlayerActivityRuntime.FleetBaselineHold + TimeSpan.FromSeconds(1)).TotalSeconds *
                Stopwatch.Frequency);
            await runtime.ObserveAsync(Fleet(2, ["Alpha"], "Alpha"));
            await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(300));
            Check(Count(sink) == 0, "a fleet-only online reread after the hold only re-baselines");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static async Task UnnamedOrganizationMemberGoesOffline()
    {
        var (runtime, sink, root) = NewRuntime("unnamed-organization", new(Scope: 2, Offline: true), writeFleet: false);
        try {
            PlayerActivityObservation Organization(long sequence, string presence) =>
                new(1, "scope", "organization", "organization", sequence, true,
                    [new("alpha", "Alpha", "alpha", presence, false, true,
                        PolicySources: ["organization:fixture"], Organizations: [new("organization:fixture", "")])],
                    () => true);

            await runtime.ObserveAsync(Organization(1, "online"));
            await runtime.ObserveAsync(Organization(2, "offline"));
            await runtime.OfflineSettleWork;
            Check(Count(sink) == 1 && Last(sink).Activity is { Kind: "Offline", Callsign: "Alpha" },
                "an unnamed organization still gives one offline card");
        } finally { runtime.Dispose(); Cleanup(root); }
    }

    private static async Task PrivateFleetMemberAppearsInOtherSources()
    {
        foreach (var source in new[] { "organization", "friends" })
        {
            var (runtime, sink, root) = NewRuntime("private-join-" + source, new(Scope: 7), writeFleet: false);
            try {
                await runtime.ObserveAsync(Fleet(1, ["Alpha"]));
                await runtime.ObserveAsync(new(1, "scope", source, source, 2, true, [], () => true));
                var member = source == "organization"
                    ? new PlayerActivityObservedMember("alpha", "Alpha", "alpha", "online", false, true,
                        PolicySources: ["organization:fixture"], Organizations: [new("organization:fixture", "Organization")])
                    : new PlayerActivityObservedMember("alpha", "Alpha", "alpha", "online", false, true);
                await runtime.ObserveAsync(new(1, "scope", source, source, 3, true, [member], () => true));
                await Task.Delay(PlayerActivityRuntime.GroupHold + TimeSpan.FromMilliseconds(400));
                Check(Count(sink) == 0, "a member private to the main fleet who appears in " + source + " gives no card");
            } finally { runtime.Dispose(); Cleanup(root); }
        }
    }

    private static void Reject(Action action, string message)
    {
        try { action(); } catch (Exception e) when (e is InvalidDataException or IOException) { return; }
        throw new Exception(message);
    }

    // A disposed runtime may still be finishing its delivery log; the folder is temporary.
    private static void Cleanup(string root)
    {
        for (var attempt = 0; attempt < 20; attempt++)
        {
            try { Directory.Delete(root, true); return; }
            catch (IOException) { Thread.Sleep(50); }
            catch (UnauthorizedAccessException) { Thread.Sleep(50); }
        }
    }

    private static int Count(Sink sink) { lock (sink.Seen) return sink.Seen.Count; }
    private static DesktopNotification Last(Sink sink) { lock (sink.Seen) return sink.Seen[^1]; }

    private static async Task WaitFor(Func<bool> arrived)
    {
        var elapsed = Stopwatch.StartNew();
        while (!arrived() && elapsed.Elapsed < TimeSpan.FromSeconds(30)) await Task.Delay(10);
    }

    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
}
