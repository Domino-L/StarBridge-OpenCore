using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class PlayerActivityTargetTests
{
    private sealed class Sink : IDesktopNotificationSink
    {
        public List<DesktopNotification> Seen { get; } = [];
        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token)
        {
            Seen.Add(notification);
            return ValueTask.FromResult(true);
        }
        public void Clear() { }
        public void Dispose() { }
    }

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException(name);
        Console.WriteLine("PASS " + name);
    }

    internal static async Task Run()
    {
        var root = Path.Combine(Path.GetTempPath(), "activity-target-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var file = Path.Combine(root, "notification.settings.json");
            File.WriteAllText(file, """{"PlayerActivityScope":5,"NotifyPlayerOnline":false,"FutureSetting":42}""");
            var store = new PlayerActivityPreferencesStore(root);
            var owner = new BridgeAccountContext("fixture", "fixture", "owner");
            var person = ScmAccountBridgeHost.ActivityPersonId(owner, "pilot");
            Check(person == ScmAccountBridgeHost.ActivityPersonId(owner, "PILOT") &&
                person != ScmAccountBridgeHost.ActivityPersonId(new("fixture", "fixture", "other"), "pilot"),
                "stable owner-scoped person reference");
            var a = NotificationPolicyStore.Organization("A", DateTimeOffset.UnixEpoch);
            var b = NotificationPolicyStore.Organization("B", DateTimeOffset.UnixEpoch);
            var c = NotificationPolicyStore.Organization("C", DateTimeOffset.UnixEpoch);
            JsonElement Fleet(string code, string viewer) => JsonSerializer.SerializeToElement(new {
                name = "Group " + code, code, members = new[] {
                    new { accountId = viewer, joinedAt = DateTimeOffset.UnixEpoch },
                    new { accountId = "pilot", joinedAt = DateTimeOffset.UnixEpoch }
                }
            });
            var observed = PlayerActivitySources.Organization([Fleet("A", "viewer"), Fleet("B", "viewer"),
                Fleet("C", "other")], JsonSerializer.SerializeToElement(Array.Empty<object>()), "viewer");
            var pilot = observed.Members.Single(m => m.AccountId == "pilot");
            Check(pilot.Organizations!.Select(o => (o.Id, o.Code, o.MemberCount))
                .SequenceEqual([(a[13..], "A", 2), (b[13..], "B", 2)]) && !pilot.AllowsPresenceEvents,
                "roster supplies both joined groups without granting presence or including other groups");
            var member = new PlayerActivityObservedMember("fixture", "Pilot", "", "unknown", false, false,
                Organizations: pilot.Organizations) { PersonId = person };
            var groups = new PlayerActivityObservation(1, "fixture", "organization", "org", 1, true,
                [member, member with { IsSelf = true }], () => true);
            var friends = groups with { Source = "friends" };
            PlayerActivityDirectory DirectoryFor(long generation) =>
                ScmAccountBridgeHost.ProjectActivityDirectory(generation, friends, groups);
            Check(DirectoryFor(1) is { Organizations.Length: 2, Friends.Length: 1 } &&
                DirectoryFor(2) is { Organizations: null, Friends: null },
                "directory deduplicates organizations, excludes self and rejects stale generations");
            using var bridge = new PlayerActivityPreferencesBridge(store, () => 1, () => true, () => DirectoryFor(1));
            JsonElement Call(string name, object request)
            {
                var reply = bridge.DispatchAsync(BridgeEnvelope.Request("playerActivity." + name,
                    Guid.NewGuid().ToString("N"), 1, request)).Result.Response;
                if (reply.Status != "ok") throw new Exception(reply.Error?.Code);
                return reply.Payload;
            }
            var read = Call("read", new { schemaVersion = 1, includeTargetRules = true, includeOfficialFleetActivity = true });
            var rows = PlayerActivityTargetRule.Parse(read.GetProperty("targetRules"));
            Check(rows.Length == 4 && rows.All(r => !r.Online && r.Offline && r.StartedGame && !r.StoppedGame) &&
                rows.Single(r => !r.Enabled).Kind == "allOrganizations", "legacy scope, fleet, room and events migrate");
            Check(read.GetProperty("directory").GetProperty("organizations")[0].GetProperty("memberCount").GetInt32() == 2,
                "picker counts cross the bridge");
            var many = Enumerable.Range(1, 200).Select(i => new PlayerActivityTargetRule(i <= 100 ? "organization" : "person",
                i.ToString("x64"), true, true, false, true, false)).ToArray();
            var saved = Call("save", new { schemaVersion = 1, expectedRevision = read.GetProperty("revision").GetString(),
                enabled = true, scope = 5, position = 1, online = false, offline = true, startedGame = true, stoppedGame = false,
                backgroundOnly = true, reduceInGame = true, notifyOfficialFleetActivity = true,
                targetRules = rows.Concat(many).Select(r => new { r.Kind, r.Id, r.Enabled, r.Online, r.Offline,
                    r.StartedGame, r.StoppedGame, future = true }).ToArray() });
            Check(saved.GetProperty("targetRules").GetArrayLength() == 204 &&
                store.Read().Value.TargetRules!.SequenceEqual(rows.Concat(many)) &&
                JsonDocument.Parse(File.ReadAllText(file)).RootElement.GetProperty("FutureSetting").GetInt32() == 42,
                "100 + 100 fit the legacy file, unknown fields ignored");
            var old = Call("read", new { schemaVersion = 1 });
            Check(old.EnumerateObject().Count() == 12 && old.GetProperty("scope").GetInt32() == 5 &&
                !old.GetProperty("online").GetBoolean(), "old client shape and fields preserved");
            Call("save", new { schemaVersion = 1, expectedRevision = old.GetProperty("revision").GetString(),
                enabled = true, scope = 6, position = 2, online = false, offline = true, startedGame = true,
                stoppedGame = false, backgroundOnly = true, reduceInGame = true });
            var afterLegacy = store.Read().Value.Rows(fleet: true);
            Check(afterLegacy.Single(r => r.Kind == "allOrganizations").Enabled &&
                !afterLegacy.Single(r => r.Kind == "currentRoom").Enabled &&
                afterLegacy.Single(r => r.Kind == "officialFleet").Enabled &&
                afterLegacy.Skip(4).SequenceEqual(many), "old client can still edit audiences without dropping overrides");

            using var sink = new Sink();
            using var runtime = new PlayerActivityRuntime(root, () => 1, sink, () => new(true, true, false, false))
                { GameSettle = TimeSpan.Zero };
            runtime.ConfigurePolicyOwner(() => owner);
            long sequence = 0;
            async Task Edge(string label, string[] paths, int count, bool defaultOn = true,
                bool? individual = null, bool game = false, bool visible = true, string source = "organization",
                bool room = false, bool personalOnline = true)
            {
                sink.Seen.Clear();
                List<PlayerActivityTargetRule> rules = [
                    new("allFriends", null, false, true, true, true, true),
                    new("allOrganizations", null, defaultOn, true, false, true, false),
                    new("officialFleet", null, false, true, false, true, false),
                    new("organization", a[13..], false, true, false, true, false),
                    new("organization", b[13..], true, true, false, false, false)
                ];
                if (room) rules.Add(new("currentRoom", null, true, true, false, false, false));
                if (individual is bool on) rules.Add(new("person", person, on, personalOnline, false, true, false));
                store.Save(new(Scope: (defaultOn ? 2 : 0) | (room ? 1 : 0), Online: false, StartedGame: false,
                    OfficialFleet: false, TargetRules: rules.ToArray()), store.Read().Revision, writeOfficialFleet: true);
                Task Observe(string state) => runtime.ObserveAsync(new(1, "scope", source, source, ++sequence, true,
                    [new PlayerActivityObservedMember("member", "Fixture", "", state, false, visible, PolicySources: paths,
                        Organizations: paths.Select(key => new PlayerActivityOrganization(key, key == a ? "A" : key == b ? "B" : "C")).ToArray())
                        { PersonId = person }], () => true));
                await Observe(game ? "online" : "offline");
                await Observe(game ? "inGame" : "online");
                Check(sink.Seen.Count == count && (count == 0 || sink.Seen[0].IsCurrent()), label);
            }
            await Edge("disabled explicit organization shadows default", [a], 0);
            await Edge("union despite disabled default", [a, b], 1, false);
            Check(sink.Seen.Single().Activity!.Sources!.SequenceEqual(["organization:B"]), "only matching labels");
            await Edge("event off shadows default", [b], 0, game: true);
            await Edge("unlisted membership uses default", [b, c], 1, game: true);
            await Edge("person off vetoes every membership", [a, b, c], 0, individual: false);
            await Edge("person on overrides disabled audience", [a], 1, false, true);
            await Edge("person overrides friend default", [], 1, false, true, source: "friends");
            await Edge("person event off vetoes an enabled organization event", [b], 0, individual: true, personalOnline: false);
            await Edge("current room enabled independently", [], 1, source: "room", room: true);
            await Edge("room game event disabled", [], 0, game: true, source: "room", room: true);
            await Edge("person overrides room", [], 0, individual: false, source: "room", room: true);
            var main = NotificationPolicyStore.OfficialFleet("officialFleet:42");
            await Edge("main fleet disabled", [main], 0, source: "officialFleet");
            await Edge("person overrides main fleet default", [main], 1, false, true, source: "officialFleet");
            await Edge("person never grants visibility", [b], 0, individual: true, visible: false);
            new NotificationPolicyStore(root).Save(owner, 0, Guid.NewGuid().ToString("N"),
                [new(b, NotificationSourceMode.DoNotDisturb)], () => true);
            await Edge("muted membership cannot borrow a disabled path", [a, b], 0);

            // Simulate a device dispatcher surviving the previous observer. The active
            // account is offline, so its directory must replace any previous projection.
            using var offline = new AccountBridgeRuntime(new EnvironmentLockedAccountBridgeHost("fixture"));
            await using var binding = new NativeAccountRuntimeBinding(offline);
            using var device = new PlayerActivityRuntime(root, () => binding.Generation, sink, () => new(true, true, false, false))
                { ReadDirectory = () => DirectoryFor(1) };
            using var composite = new CompositeBridgeDispatcher(bridge, binding, bridge, playerActivity: device);
            var result = await composite.DispatchAsync(BridgeEnvelope.Request("playerActivity.read",
                Guid.NewGuid().ToString("N"), binding.Generation, new { schemaVersion = 1, includeTargetRules = true }));
            Check(result.Response.Status == "ok" &&
                !result.Response.Payload.GetProperty("directory").EnumerateObject().Any() &&
                result.Response.Payload.GetProperty("targetRules").GetArrayLength() > 0,
                "device settings resolve the bound owner and never reuse the previous roster");
        }
        finally { Directory.Delete(root, true); }
    }
}
