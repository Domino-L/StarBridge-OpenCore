using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class CoreSpacesTests
{
    private const string PrivacySpaceKind = "GROUP";

    internal static Task BlockBeforeProfileRead() => CheckBlockedProfileAsync(blockDuringRead: false);
    internal static Task BlockBeforeProfileReturn() => CheckBlockedProfileAsync(blockDuringRead: true);

    private static async Task CheckBlockedProfileAsync(bool blockDuringRead)
    {
        foreach (var reverse in new[] { false, true })
        {
            using var core = new CoreFixture { MarketProfiles = true };
            using var relay = new RelayTrap();
            using var owner = PrivacyClient(core, relay, profile: true);
            using var peer = PrivacyClient(core, relay, peer: true);
            var key = await JoinPrivacySpaceAsync(owner, peer);
            var row = Member(await ReadPrivacyRosterAsync(owner, key), false);
            var profile = new { source = "market", reference = row.GetProperty("profileRef").GetString() };

            void Block()
            {
                if (reverse) core.CorePairBlocked = true;
                else owner.Block(Peer);
            }

            if (blockDuringRead)
            {
                var pause = new CoreFixture.HistoryPause();
                core.ProfilePause = pause;
                var pending = owner.Send("users.profile", profile);
                try
                {
                    await pause.Entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
                    Block();
                }
                finally { pause.Released.TrySetResult(); }
                var response = await pending;
                Check(response.Error?.Code == "users.targetChanged",
                    "A block while the visitor payload is in flight suppresses its restricted header");
            }
            else
            {
                Block();
                await owner.Expect("users.profile", profile, "users.targetChanged");
            }
            Check(core.ProfileCalls == (blockDuringRead ? 1 : 0), "Only the already in-flight visitor fetch reaches the resource service");
        }
    }

    internal static async Task BubblePrivacyRevocation()
    {
        foreach (var reason in new[] { "expiry", "leave", "close", "removed", "local block", "reverse block" })
        {
            using var core = new CoreFixture();
            using var relay = new RelayTrap();
            var now = DateTimeOffset.UtcNow;
            using var owner = PrivacyClient(core, relay, clock: () => now);
            using var peer = PrivacyClient(core, relay, peer: true, clock: () => now);
            var key = await JoinPrivacySpaceAsync(owner, peer);
            var viewer = reason is "leave" or "removed" ? peer : owner;
            var reference = Member(await ReadPrivacyRosterAsync(viewer, key), false).GetProperty("memberRef").GetString()!;
            Check((await PrivacyBubblesAsync(viewer, reference)).GetArrayLength() == 1, $"Bubble ref works before {reason}");

            switch (reason)
            {
                case "expiry": now += TimeSpan.FromMinutes(30); break;
                case "leave": await peer.Write(new { operation = "leave", kind = PrivacySpaceKind, spaceKey = key }); break;
                case "close": await owner.Write(new { operation = "close", kind = PrivacySpaceKind, spaceKey = key }); break;
                case "removed":
                    var target = Member(await ReadPrivacyRosterAsync(owner, key), false);
                    await owner.Write(PrivacyManagement("remove", key, target));
                    break;
                case "local block": owner.Block(Peer); break;
                case "reverse block": core.CorePairBlocked = true; break;
            }

            var calls = core.BubbleCalls;
            Check((await PrivacyBubblesAsync(viewer, reference)).GetArrayLength() == 0 && core.BubbleCalls == calls,
                $"An old reference can no longer read a warm bubble after {reason}");
            if (reason == "reverse block")
            {
                core.CorePairBlocked = false;
                Check((await PrivacyBubblesAsync(viewer, reference)).GetArrayLength() == 0,
                    "An observed reverse block retires the old reference even after unblocking");
            }
        }
    }

    internal static async Task BlockedMemberManagement()
    {
        foreach (var operation in new[] { "remove", "transfer" })
        foreach (var issuedBeforeBlock in new[] { true, false })
        {
            using var core = new CoreFixture { MarketProfiles = true };
            using var relay = new RelayTrap();
            using var owner = PrivacyClient(core, relay, profile: true);
            using var peer = PrivacyClient(core, relay, peer: true);
            var key = await JoinPrivacySpaceAsync(owner, peer);
            if (!issuedBeforeBlock) owner.Block(Peer);
            var issued = Member(await ReadPrivacyRosterAsync(owner, key), false);
            if (issuedBeforeBlock)
            {
                var profileRef = issued.GetProperty("profileRef").GetString();
                var bubbleRef = issued.GetProperty("memberRef").GetString();
                var invalidProfile = new { operation, kind = PrivacySpaceKind, spaceKey = key, manageRef = profileRef,
                    membershipVersion = issued.GetProperty("membershipVersion").GetString() };
                await owner.Expect(AccountBridgeRequestNames.WriteCoreSpaces, invalidProfile, "spaces.targetChanged");
                await owner.Expect(AccountBridgeRequestNames.WriteCoreSpaces, invalidProfile with { manageRef = bubbleRef }, "spaces.targetChanged");
                owner.Block(Peer);
            }

            var blocked = Member(await ReadPrivacyRosterAsync(owner, key), false);
            var manageRef = issued.GetProperty("manageRef").GetString()!;
            Check(Guid.TryParseExact(manageRef, "N", out _) && blocked.GetProperty("manageRef").GetString() == manageRef &&
                !blocked.TryGetProperty("memberRef", out _) && !blocked.TryGetProperty("profileRef", out _),
                "A block preserves the management ref while suppressing both display refs");
            await owner.Expect("users.profile", new { source = "market", reference = manageRef }, "users.targetChanged");
            Check((await PrivacyBubblesAsync(owner, manageRef)).GetArrayLength() == 0 && core.BubbleCalls == 0,
                "The management ref cannot authorize a bubble lookup");
            Check((await owner.Write(PrivacyManagement(operation, key, issued))).GetBoolean(),
                "A management reference issued before or after a block can perform the requested write");
            if (operation == "transfer")
                Check(Member(await ReadPrivacyRosterAsync(peer, key), true).GetProperty("isOwner").GetBoolean(),
                    "The blocked target actually became the owner");
        }
    }

    internal static async Task MissingSpaceProfileScope()
    {
        using var core = new CoreFixture { MarketProfiles = true };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        var member = Member(await ReadPrivacyRosterAsync(owner, key), false);
        var self = Member(await ReadPrivacyRosterAsync(owner, key), true);
        await peer.Write(new { operation = "send", kind = PrivacySpaceKind, spaceKey = key, body = "Synthetic message",
            clientMessageId = Guid.NewGuid().ToString("N") });
        var message = (await owner.Read(new { operation = "history", kind = PrivacySpaceKind, spaceKey = key }))
            .GetProperty("messages")[0];
        Check(!member.TryGetProperty("profileRef", out _) && !message.TryGetProperty("profileRef", out _) &&
            member.GetProperty("memberRef").GetString() == message.GetProperty("senderRef").GetString(),
            "Without trade.read both surfaces omit profileRef but retain the shared bubble binding");
        Check(member.GetProperty("avatar").ValueKind == JsonValueKind.Null &&
            self.GetProperty("avatar").GetString() == "https://avatar.example.test/pilot.png",
            "Only the avatar URL carrying a Core account ID is suppressed");
    }

    private static NativeClient PrivacyClient(CoreFixture core, RelayTrap relay, bool peer = false, bool profile = false,
        Func<DateTimeOffset>? clock = null) => new(new ScmHttpClient(core), Options(FixtureOrigin, unifyDirect: true),
        peer ? "peer" : "owner", peer ? "fixture-b" : "fixture-a", relay, scopes: profile ? [.. Scopes, "trade.read"] : Scopes,
        clock: clock);

    private static async Task<string> JoinPrivacySpaceAsync(NativeClient owner, NativeClient peer)
    {
        var key = (await owner.Write(Create(PrivacySpaceKind, "Space privacy fixture"))).GetProperty("spaceKey").GetString()!;
        var candidateRef = await FixtureCandidateRef(owner, PrivacySpaceKind, key);
        var invitation = await owner.Write(new { operation = "invite", kind = PrivacySpaceKind, spaceKey = key, candidateRef });
        await peer.Write(new { operation = "decideInvitation", kind = PrivacySpaceKind, spaceKey = key,
            requestId = invitation.GetProperty("id").GetInt64(), decision = "ACCEPT" });
        return key;
    }

    private static Task<JsonElement> ReadPrivacyRosterAsync(NativeClient client, string key) =>
        client.Read(new { operation = "members", kind = PrivacySpaceKind, spaceKey = key });

    private static object PrivacyManagement(string operation, string key, JsonElement row) => new
    {
        operation, kind = PrivacySpaceKind, spaceKey = key,
        manageRef = row.GetProperty("manageRef").GetString(), membershipVersion = row.GetProperty("membershipVersion").GetString()
    };

    private static async Task<JsonElement> PrivacyBubblesAsync(NativeClient client, string reference)
    {
        var response = await client.Send(AccountBridgeRuntime.AppearanceReadChatBubbles, new { refs = new[] { reference } });
        Check(response.Status == BridgeResponseStatuses.Ok, $"Bubble read succeeds ({response.Error?.Code})");
        return response.Payload.GetProperty("items");
    }
}
