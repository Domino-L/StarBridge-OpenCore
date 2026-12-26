using System.Net;
using System.Net.Http.Json;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.PartyRooms;
using StarBridge.NativeBridge;

internal static partial class CoreSpacesTests
{
    private const string SpacesPath = "/app-api/member/social/spaces/";
    private const string BubblesPath = "/app-api/starbridge/v1/appearance/chat-bubbles:batch";
    private const long Owner = 9007199254740993;
    private const long Peer = 9007199254740995;
    private static readonly Uri FixtureOrigin = new("http://127.0.0.1:18080/");
    private static readonly Uri ProfileResourceOrigin = new("http://127.0.0.1:18081/");
    private static readonly string[] Scopes = ["profile.read", "social.space.read", "social.space.write", "social.chat.read"];
    private static ScmOAuthOptions Options(Uri core, bool unifyDirect = false) => new(
        "scm-local", new Uri("http://127.0.0.1:3000"), core, ProfileResourceOrigin,
        "starbridge-desktop", "starbridge-api", "profile.read", "/oauth/callback")
        { CoreSpacesChat = true, CoreDirectChat = unifyDirect };

    private static async Task VerifySpaceResponseErrors()
    {
        const string occupied = """{"code":"already_in_room","message":"ignored"}""";
        await Expect(HttpStatusCode.Conflict, occupied, "already_in_room");
        await Expect(HttpStatusCode.Conflict, """{"code":"already_member","message":"ignored"}""", "already_member");
        await Expect(HttpStatusCode.Conflict, """{"code":"invitation_not_pending","message":"ignored"}""", "invitation_not_pending");
        await Expect(HttpStatusCode.Conflict, """{"code":"other","message":"already_in_room"}""", "conflict");
        await Expect(HttpStatusCode.Conflict, "{", "conflict");
        await Expect(HttpStatusCode.Conflict, occupied + new string(' ', 768 * 1024), "conflict");
        await Expect(HttpStatusCode.NotFound, occupied, "target_unavailable");
        await Expect(HttpStatusCode.OK, """{"code":409}""", "conflict");
        await Expect(HttpStatusCode.OK, """{"code":1000000001}""", "rejected");

        static async Task Expect(HttpStatusCode status, string body, string expected)
        {
            using var response = new HttpResponseMessage(status) { Content = new StringContent(body) };
            try
            {
                await OAuthPkceClient.ReadCoreSpaceResponseAsync(response, false, false, CancellationToken.None);
            }
            catch (AccountBridgeHostException error)
            {
                Check(error.Code == "socialSpaces." + expected && !error.Retryable,
                    $"Core spaces HTTP {status} should report {expected}");
                return;
            }
            throw new InvalidOperationException($"Expected Core spaces error {expected}");
        }
    }

    internal static async Task Verify()
    {
        await VerifySpaceResponseErrors();
        var core = new CoreFixture();
        var options = Options(FixtureOrigin, unifyDirect: true);
        Check(options.SignInScope.EndsWith("social.space.read social.space.write", StringComparison.Ordinal),
            "Core groups and rooms extend the existing PKCE scopes");
        // 0.7.4 (D371 B): there is no TEST gate any more. A production origin
        // uses Core and requests the group and room scopes like a local one.
        var production = options with { AuthorizationServerBaseUri = new Uri("https://core.example.test") };
        Check(production.CoreSpacesEnabled &&
            production.SignInScope.EndsWith("social.space.read social.space.write", StringComparison.Ordinal),
            "A production origin uses Core groups and rooms with their scopes (no loopback gate)");
        using var relay = new RelayTrap();
        using var a = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay, keepalive: true);
        using var b = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
        await Exercise(a, b, offsets: core.Offsets);
        await LatePartyViewCannotRenew(a, core);
        await PassiveHistoryNeverOpensParty(a, core);
        await a.Expect("partyRooms.getDirectory", null, "party_rooms.read_unavailable");
        await a.Expect("partyRooms.execute", new { operation = "chatRead" }, "party_rooms.command_unavailable");
        var calls = core.Calls;
        await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces,
            new { operation = "get", kind = "PARTY", spaceKey = "../../GROUP/chat/history" }, "socialSpaces.invalid_request");
        await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces,
            new { operation = "list", kind = "GROUP" }, "bridge.account_context_required",
            a.Host.CurrentContext! with { Subject = "another-owner" });
        using var lowScope = new NativeClient(new ScmHttpClient(core), options, "low", "fixture-a", relay,
            scopes: ["social.space.read"]);
        await lowScope.Expect(AccountBridgeRequestNames.WriteCoreSpaces, Create("GROUP", "Fixture"), "socialSpaces.scope_required");
        using var productionClient = new NativeClient(new ScmHttpClient(core), production, "production", "fixture-a", relay);
        await productionClient.Expect("partyRooms.getDirectory", null, "party_rooms.read_unavailable");
        Check(core.Calls == calls, "Invalid scope, account and traversal fail before any HTTP; Relay rooms stay retired on any origin");
        // 0.7.4 fix (lobby review R1): a 401 asks to authorize again; it is neither
        // "unavailable" nor "outcome unknown", so the update-authorization path is reached.
        // Its own client: a 401 may retire that session's credential.
        var expiredCore = new CoreFixture { CoreOrigin = production.AuthorizationServerBaseUri, Unauthorized = true };
        using (var expired = new NativeClient(new ScmHttpClient(expiredCore), production, "expired", "fixture-a", relay))
        {
            var write = await expired.Code(AccountBridgeRequestNames.WriteCoreSpaces, Create("GROUP", "Fixture"));
            Check(write == AccountBridgeStableErrors.ReauthorizationRequired,
                $"A 401 write asks to authorize again, never an unknown outcome ({write})");
        }
        calls = core.Calls;
        core.Down = true;
        await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces, new { operation = "list", kind = "GROUP" }, "socialSpaces.unavailable");
        await a.Expect(AccountBridgeRequestNames.WriteCoreSpaces, Create("GROUP", "Fixture"), "socialSpaces.outcome_unknown");
        Check(core.Calls == calls + 2 && relay.Calls == 0, "Unavailable Core fails closed with no replay or Relay traffic");
        Check(core.Keepalives > 0 && core.KeepaliveBodyValid, "PARTY lease uses current Core membership version with no supplied actor");
    }

    internal static async Task VerifyReal(string fixturePath)
    {
        // The separately provisioned file contains short-lived synthetic TEST credentials only.
        // Do not print its path, data, access tokens, or response bodies.
        using var fixture = JsonDocument.Parse(await File.ReadAllBytesAsync(fixturePath));
        var row = fixture.RootElement;
        var origin = new Uri(row.GetProperty("coreBaseUri").GetString()!);
        Check(origin.IsLoopback && origin.Scheme is "http" or "https" && origin.AbsolutePath == "/" &&
            origin.UserInfo == "" && origin.Query == "" && origin.Fragment == "", "Real fixture must target the loopback Core root");
        var ownerToken = row.GetProperty("ownerToken").GetString();
        var peerToken = row.GetProperty("peerToken").GetString();
        var peerValue = row.GetProperty("peerId");
        var peerId = peerValue.ValueKind == JsonValueKind.Number ? peerValue.GetInt64() :
            long.Parse(peerValue.GetString()!, System.Globalization.CultureInfo.InvariantCulture);
        Check(!string.IsNullOrWhiteSpace(ownerToken) && !string.IsNullOrWhiteSpace(peerToken) &&
            ownerToken != peerToken && peerId > 0, "Real fixture requires two separate TEST OAuth credentials");
        var options = Options(origin, unifyDirect: true);
        string? Optional(string key) => row.TryGetProperty(key, out var field) ? field.GetString() : null;
        var relayOrigin = Optional("relayBaseUri") is { } relayAddress ? new Uri(relayAddress) : null;
        if (relayOrigin is not null)
            Check(relayOrigin.IsLoopback && relayOrigin.Scheme is "http" or "https" && relayOrigin.Port != origin.Port &&
                relayOrigin.AbsolutePath == "/" && relayOrigin.UserInfo == "" && relayOrigin.Query == "" && relayOrigin.Fragment == "",
                "Real C# Relay trap must be a separate local root");
        var prefix = Optional("prefix") ?? "Native Host transport TEST";
        Check(prefix.Length is > 0 and <= 48 && prefix.All(c => char.IsAsciiLetterOrDigit(c) || c is ' ' or '-' or '_'),
            "Synthetic test name must use a short plain prefix");
        using var relay = new RelayTrap();
        using var a = new NativeClient(new ScmHttpClient(), options, "owner", ownerToken!, relay, keepalive: true, relayOrigin: relayOrigin);
        using var b = new NativeClient(new ScmHttpClient(), options, "peer", peerToken!, relay, relayOrigin: relayOrigin);
        using var readOnly = Optional("readOnlyOwnerToken") is { } readOnlyToken
            ? new NativeClient(new ScmHttpClient(), options, "read-only-owner", readOnlyToken, relay,
                scopes: ["social.space.read"], relayOrigin: relayOrigin) : null;
        var ownerWeb = Optional("ownerWebToken");
        var peerWeb = Optional("peerWebToken");
        Check((ownerWeb is null) == (peerWeb is null), "Cross-client lane requires both separate Web sessions");
        var web = ownerWeb is null ? null : new WebSessions(origin, ownerWeb, peerWeb!);
        await a.Expect("partyRooms.getDirectory", null, "party_rooms.read_unavailable");
        await a.Expect("partyRooms.execute", new { operation = "chatRead" }, "party_rooms.command_unavailable");
        var core = new WebSessions(origin, ownerToken!, peerToken!);
        await Exercise(a, b, prefix, web, readOnly,
            (kind, key) => FindExactCoreCandidate(a, core, kind, key, peerId));
        Check(relay.Calls == 0, "No C# Relay request was attempted for real GROUP/PARTY workflows");
    }

    internal static async Task ProfileReferences()
    {
        using var core = new CoreFixture { MarketProfiles = true };
        using var relay = new RelayTrap();
        var options = Options(FixtureOrigin, unifyDirect: true);
        using var owner = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay,
            scopes: [.. Scopes, "trade.read"]);
        using var peer = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
        const string kind = "GROUP";
        var space = await owner.Write(Create(kind, "Profile reference fixture"));
        var spaceKey = space.GetProperty("spaceKey").GetString()!;
        var candidateRef = await FixtureCandidateRef(owner, kind, spaceKey);
        var invitation = await owner.Write(new { operation = "invite", kind, spaceKey, candidateRef });
        await peer.Write(new { operation = "decideInvitation", kind, spaceKey,
            requestId = invitation.GetProperty("id").GetInt64(), decision = "ACCEPT" });

        Task<JsonElement> Send(NativeClient client) => client.Write(new
        {
            operation = "send", kind, spaceKey, body = "Synthetic message", clientMessageId = Guid.NewGuid().ToString("N")
        });
        var sent = await Send(owner);
        Check(sent.GetProperty("isSelf").GetBoolean() && !sent.TryGetProperty("senderRef", out _),
            "A send receipt identifies the viewer and has no profile reference");
        Check(!sent.TryGetProperty("profileRef", out _), "The receipt omits the dedicated profile field");
        var peerSent = await Send(peer);

        var historyRequest = new { operation = "history", kind, spaceKey };
        var rosterRequest = new { operation = "members", kind, spaceKey };
        var history = (await owner.Read(historyRequest)).GetProperty("messages");
        var roster = await owner.Read(rosterRequest);
        var selfMessage = Message(history, sent);
        var peerMessage = Message(history, peerSent);
        Check(selfMessage.GetProperty("isSelf").GetBoolean() && !selfMessage.TryGetProperty("senderRef", out _) &&
              !Member(roster, true).TryGetProperty("memberRef", out _),
            "The viewer is distinguishable in history and roster without profile references");
        Check(!peerMessage.GetProperty("isSelf").GetBoolean() &&
              peerMessage.GetProperty("senderRef").GetString() == Member(roster, false).GetProperty("memberRef").GetString(),
            "The same peer has the same reference in the space's history and roster");
        Check(peerMessage.GetProperty("profileRef").GetString() == Member(roster, false).GetProperty("profileRef").GetString() &&
              peerMessage.GetProperty("profileRef").GetString() != peerMessage.GetProperty("senderRef").GetString(),
            "The independent profile ref is shared across history and roster");

        foreach (var reference in new[]
        {
            peerMessage.GetProperty("profileRef").GetString(),
            Member(roster, false).GetProperty("profileRef").GetString()
        })
        {
            Check(Guid.TryParseExact(reference, "N", out _), "An authorized peer row carries an opaque market reference");
            var profile = await owner.Send("users.profile", new { source = "market", reference });
            Check(profile.Status == BridgeResponseStatuses.Ok && !profile.Payload.GetProperty("editable").GetBoolean() &&
                  profile.Payload.GetProperty("publicHeader").GetProperty("callSign").GetString() == "Core friend",
                "The market visitor profile reader accepts the issued reference");
        }

        owner.Block(Peer);
        history = (await owner.Read(historyRequest)).GetProperty("messages");
        roster = await owner.Read(rosterRequest);
        peerMessage = Message(history, peerSent);
        Check(!peerMessage.TryGetProperty("senderRef", out _) && !peerMessage.GetProperty("isSelf").GetBoolean() &&
              peerMessage.GetProperty("senderName").GetString() == "Core friend" &&
              !Member(roster, false).TryGetProperty("memberRef", out _),
            "A cached block suppresses both references without removing the peer rows or display name");
        Check(!peerMessage.TryGetProperty("profileRef", out _) && !Member(roster, false).TryGetProperty("profileRef", out _),
            "A cached block suppresses the dedicated profile references");

        static JsonElement Message(JsonElement rows, JsonElement receipt) =>
            rows.EnumerateArray().Single(row => row.GetProperty("id").GetInt64() == receipt.GetProperty("id").GetInt64());
    }

    internal static async Task BlockAfterRosterRevokesOldMemberRefProfile()
    {
        using var core = new CoreFixture { MarketProfiles = true };
        using var relay = new RelayTrap();
        var options = Options(FixtureOrigin, unifyDirect: true);
        using var owner = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay,
            scopes: [.. Scopes, "trade.read"]);
        using var peer = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
        const string kind = "GROUP";
        var spaceKey = (await owner.Write(Create(kind, "Blocked member reference fixture"))).GetProperty("spaceKey").GetString()!;
        var candidateRef = await FixtureCandidateRef(owner, kind, spaceKey);
        var invitation = await owner.Write(new { operation = "invite", kind, spaceKey, candidateRef });
        await peer.Write(new { operation = "decideInvitation", kind, spaceKey,
            requestId = invitation.GetProperty("id").GetInt64(), decision = "ACCEPT" });

        var roster = await owner.Read(new { operation = "members", kind, spaceKey });
        var memberRef = Member(roster, false).GetProperty("memberRef").GetString();
        Check(Guid.TryParseExact(memberRef, "N", out _), "The roster issued an opaque reference for the peer");

        owner.Block(Peer);
        var profile = await owner.Send("users.profile", new { source = "market", reference = memberRef });
        Check(profile.Status != BridgeResponseStatuses.Ok, "A blocked peer's old roster reference must not open their profile");
    }

    internal static async Task BubbleRefBindings()
    {
        foreach (var marketProfiles in new[] { false, true })
        {
            using var core = new CoreFixture { MarketProfiles = marketProfiles };
            using var relay = new RelayTrap();
            var options = Options(FixtureOrigin, unifyDirect: true);
            var scopes = marketProfiles ? (string[])[.. Scopes, "trade.read"] : Scopes;
            using var owner = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay, scopes: scopes);
            using var peer = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
            const string kind = "GROUP";
            var spaceKey = (await owner.Write(Create(kind, "Bubble reference fixture"))).GetProperty("spaceKey").GetString()!;
            var candidateRef = await FixtureCandidateRef(owner, kind, spaceKey);
            var invitation = await owner.Write(new { operation = "invite", kind, spaceKey, candidateRef });
            await peer.Write(new { operation = "decideInvitation", kind, spaceKey,
                requestId = invitation.GetProperty("id").GetInt64(), decision = "ACCEPT" });
            await peer.Write(new { operation = "send", kind, spaceKey, body = "Synthetic message",
                clientMessageId = Guid.NewGuid().ToString("N") });

            var legacy = $"core-space:{Peer}";
            await ExpectNoBubble(legacy, "The numeric legacy key is ignored on a cold cache");
            var senderRef = (await owner.Read(new { operation = "history", kind, spaceKey }))
                .GetProperty("messages")[0].GetProperty("senderRef").GetString()!;
            await ExpectPeerBubble(senderRef);
            Check(core.BubbleCalls == 1, "The history reference queried the correct Core member");
            var rosterRequest = new { operation = "members", kind, spaceKey };
            var memberRef = Member(await owner.Read(rosterRequest), false).GetProperty("memberRef").GetString()!;
            Check(memberRef == senderRef, "History and roster issued the same reference");
            await ExpectPeerBubble(memberRef);
            Check(core.BubbleCalls == 1, "The member reference reused the cached answer");
            await ExpectNoBubble(legacy, "The numeric legacy key is ignored on a warm cache");

            var generation = owner.Host.Generation;
            owner.PublishFixtureSession(changeAccount: false);
            Check(owner.Host.Generation != generation && owner.Host.CurrentContext!.Subject == "owner",
                "The same account entered a new generation");
            await ExpectNoBubble(senderRef, "The previous generation's ref is ignored");
            var freshRef = Member(await owner.Read(rosterRequest), false).GetProperty("memberRef").GetString()!;
            Check(freshRef != senderRef, "The new generation issued a fresh ref");
            await ExpectPeerBubble(freshRef, senderRef, legacy);
            await ExpectPeerBubble(freshRef);

            owner.PublishFixtureSession(changeAccount: true);
            Check(owner.Host.CurrentContext!.Subject == "peer", "The same host switched accounts");
            await ExpectNoBubble(freshRef, "The previous account's ref is ignored under the current account");
            owner.PublishFixtureSession(changeAccount: false);
            await ExpectNoBubble(freshRef, "Switching back does not revive the old reference");

            var beforeBlock = Member(await owner.Read(rosterRequest), false).GetProperty("memberRef").GetString()!;
            await ExpectPeerBubble(beforeBlock);
            owner.Block(Peer);
            Check(!Member(await owner.Read(rosterRequest), false).TryGetProperty("memberRef", out _) &&
                  !(await owner.Read(new { operation = "history", kind, spaceKey }))
                      .GetProperty("messages")[0].TryGetProperty("senderRef", out _),
                "Blocked members receive no bubble reference in roster or history");
            await ExpectNoBubble(beforeBlock, "A previously issued ref cannot use the cached bubble after a block");

            async Task<JsonElement> ReadBubbles(params string[] refs)
            {
                var response = await owner.Send(AccountBridgeRuntime.AppearanceReadChatBubbles, new { refs });
                Check(response.Status == BridgeResponseStatuses.Ok, $"Bubble read succeeds ({response.Status}, {response.Error?.Code})");
                return response.Payload.GetProperty("items");
            }

            async Task ExpectPeerBubble(string reference, params string[] ignoredRefs)
            {
                var items = await ReadBubbles([.. ignoredRefs, reference]);
                Check(items.GetArrayLength() == 1 && items[0].GetProperty("ref").GetString() == reference &&
                      items[0].GetProperty("itemId").GetString() == "bubble.verdict" &&
                      items[0].GetProperty("version").GetInt64() == 3,
                    "The issued ref receives the peer's equipped bubble");
            }

            async Task ExpectNoBubble(string reference, string message)
            {
                var calls = core.BubbleCalls;
                Check((await ReadBubbles(reference)).GetArrayLength() == 0 && core.BubbleCalls == calls, message);
            }
        }
    }

    internal static async Task BridgeProjection()
    {
        using var core = new CoreFixture();
        using var relay = new RelayTrap();
        var options = Options(FixtureOrigin, unifyDirect: true);
        using var a = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay, keepalive: true);
        using var b = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
        await Exercise(a, b);

        const string kind = "GROUP";
        var key = (await a.Write(Create(kind, "Projection fixture"))).GetProperty("spaceKey").GetString()!;
        var candidateRef = await FixtureCandidateRef(a, kind, key);
        var request = await a.Write(new { operation = "invite", kind, spaceKey = key, candidateRef });
        await b.Write(new { operation = "decideInvitation", kind, spaceKey = key,
            requestId = request.GetProperty("id").GetInt64(), decision = "ACCEPT" });
        var memberCandidate = (await a.Read(new { operation = "inviteCandidates", kind, spaceKey = key })).GetProperty("items")[0];
        Check(memberCandidate.GetProperty("name").GetString() == "Core friend" &&
              memberCandidate.GetProperty("alreadyMember").GetBoolean() &&
              !memberCandidate.TryGetProperty("candidateRef", out _), "Joined Core friends are marked as members and cannot be invited again");
        var calls = core.Calls;
        await a.Expect(AccountBridgeRequestNames.WriteCoreSpaces,
            new { operation = "invite", kind, spaceKey = key, candidateRef }, "spaces.targetChanged");
        Check(core.Calls == calls, "Refreshing candidates revokes the previously issued invitation reference");
        Check((await b.Write(new { operation = "leave", kind, spaceKey = key })).GetBoolean(), "Leave projects the Core boolean");
        a.Block(Peer);
        var blockedCandidate = (await a.Read(new { operation = "inviteCandidates", kind, spaceKey = key })).GetProperty("items")[0];
        Check(!blockedCandidate.GetProperty("alreadyMember").GetBoolean() &&
              !blockedCandidate.TryGetProperty("candidateRef", out _), "Blocked non-members do not receive an invitation reference");
        Check(relay.Calls == 0, "All projections came from Core fixtures");
    }

    internal static async Task WriteRefBindings()
    {
        using var core = new CoreFixture();
        using var relay = new RelayTrap();
        var options = Options(FixtureOrigin, unifyDirect: true);
        using var a = new NativeClient(new ScmHttpClient(core), options, "owner", "fixture-a", relay);
        using var b = new NativeClient(new ScmHttpClient(core), options, "peer", "fixture-b", relay);
        const string group = "GROUP", party = "PARTY";
        var groupKey = (await a.Write(Create(group, "Group bindings"))).GetProperty("spaceKey").GetString()!;
        var partyKey = (await a.Write(Create(party, "Party bindings"))).GetProperty("spaceKey").GetString()!;
        var groupCandidate = await FixtureCandidateRef(a, group, groupKey);
        var partyCandidate = await FixtureCandidateRef(a, party, partyKey);
        await Reject(a, Invite(party, partyKey, groupCandidate));
        await Reject(a, Invite(group, groupKey, partyCandidate));

        var accepted = await a.Write(Invite(group, groupKey, groupCandidate));
        await b.Write(new { operation = "decideInvitation", kind = group, spaceKey = groupKey,
            requestId = accepted.GetProperty("id").GetInt64(), decision = "ACCEPT" });
        var application = await b.Write(new { operation = "apply", kind = party, spaceKey = partyKey });
        await a.Write(new { operation = "decideApplication", kind = party, spaceKey = partyKey,
            requestId = application.GetProperty("id").GetInt64(), decision = "ACCEPT" });
        var groupMember = await PeerTarget(group, groupKey);
        var partyMember = await PeerTarget(party, partyKey);
        Check(groupMember.Ref != partyMember.Ref, "The same peer has distinct write references in different spaces");
        foreach (var operation in new[] { "remove", "transfer" })
        {
            await Reject(a, MemberWrite(operation, party, partyKey, groupMember));
            await Reject(a, MemberWrite(operation, group, groupKey, partyMember));
            await Reject(b, MemberWrite(operation, group, groupKey, groupMember));
            await Reject(a, new { operation, kind = group, spaceKey = groupKey, userId = Peer,
                membershipVersion = groupMember.Version }, "socialSpaces.invalid_request");
            await Reject(a, new { operation, kind = group, spaceKey = groupKey, userId = Peer, manageRef = groupMember.Ref,
                membershipVersion = groupMember.Version }, "socialSpaces.invalid_request");
        }
        await Reject(a, new { operation = "invite", kind = party, spaceKey = partyKey, userId = Peer }, "socialSpaces.invalid_request");
        await Reject(a, new { operation = "invite", kind = party, spaceKey = partyKey, userId = Peer,
            candidateRef = partyCandidate }, "socialSpaces.invalid_request");
        await Reject(a, Invite(group, groupKey, groupMember.Ref));
        await Reject(a, MemberWrite("remove", group, groupKey, (groupCandidate, groupMember.Version)));

        await a.Write(MemberWrite("remove", party, partyKey, partyMember));
        partyCandidate = await FixtureCandidateRef(a, party, partyKey);
        var generation = a.Host.Generation;
        a.PublishFixtureSession(changeAccount: false);
        Check(a.Host.Generation != generation && a.Host.CurrentContext!.Subject == "owner",
            "The same account can enter a new generation");
        await RejectAll(groupMember, partyCandidate);
        await Reject(a, MemberWrite("remove", group, groupKey, groupMember), generation: generation);

        groupMember = await PeerTarget(group, groupKey);
        partyCandidate = await FixtureCandidateRef(a, party, partyKey);
        var originalContext = a.Host.CurrentContext;
        a.PublishFixtureSession(changeAccount: true);
        Check(a.Host.CurrentContext!.Subject == "peer", "The same Host now has a different account");
        await RejectAll(groupMember, partyCandidate);
        await Reject(a, Invite(party, partyKey, partyCandidate), context: originalContext);
        a.PublishFixtureSession(changeAccount: false);
        await RejectAll(groupMember, partyCandidate);

        var groupRow = Member(await a.Read(new { operation = "members", kind = group, spaceKey = groupKey }), false);
        var displayOnly = (groupRow.GetProperty("memberRef").GetString()!, groupRow.GetProperty("membershipVersion").GetString()!);
        partyCandidate = await FixtureCandidateRef(a, party, partyKey);
        a.Block(Peer);
        await RejectAll(displayOnly, partyCandidate);
        Check(relay.Calls == 0, "No rejected reference reaches Relay");

        async Task<(string Ref, string Version)> PeerTarget(string kind, string spaceKey)
        {
            var row = Member(await a.Read(new { operation = "members", kind, spaceKey }), false);
            return (row.GetProperty("manageRef").GetString()!, row.GetProperty("membershipVersion").GetString()!);
        }

        async Task Reject(NativeClient client, object payload, string code = "spaces.targetChanged",
            BridgeAccountContext? context = null, long? generation = null)
        {
            var calls = core.Calls;
            await client.Expect(AccountBridgeRequestNames.WriteCoreSpaces, payload, code, context, generation);
            Check(core.Calls == calls, "A rejected write sends no Core request");
        }

        async Task RejectAll((string Ref, string Version) member, string candidate)
        {
            await Reject(a, MemberWrite("remove", group, groupKey, member));
            await Reject(a, MemberWrite("transfer", group, groupKey, member));
            await Reject(a, Invite(party, partyKey, candidate));
        }

        static object Invite(string kind, string spaceKey, string candidateRef) => new { operation = "invite", kind, spaceKey, candidateRef };
        static object MemberWrite(string operation, string kind, string spaceKey, (string Ref, string Version) member) =>
            new { operation, kind, spaceKey, manageRef = member.Ref, membershipVersion = member.Version };
    }

    private static void CheckNoBridgeAccountIds(JsonElement node)
    {
        if (node.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in node.EnumerateArray()) CheckNoBridgeAccountIds(item);
        }
        if (node.ValueKind != JsonValueKind.Object) return;
        foreach (var property in node.EnumerateObject())
        {
            Check(property.Name is not ("ownerId" or "actorId" or "userId" or "senderId" or "targetUserId" or "targetId"),
                $"A Core account ID escaped projection: {property.Name}");
            if (property.Value.ValueKind == JsonValueKind.Number && property.Name.EndsWith("Id", StringComparison.OrdinalIgnoreCase))
                Check(property.Name is "id" or "conversationId" or "replyToId", $"Unexpected numeric ID: {property.Name}");
            CheckNoBridgeAccountIds(property.Value);
        }
    }

    private static object Create(string kind, string name) =>
        new { operation = "create", kind, name, joinMode = kind == "GROUP" ? "INVITE_ONLY" : "APPROVAL",
            capacity = 4, ttlHours = kind == "PARTY" ? (int?)1 : null };
    private static object Settings(string kind, string spaceKey, string name) =>
        new { operation = "update", kind, spaceKey, name, description = "Synthetic fixture",
            joinMode = kind == "GROUP" ? "INVITE_ONLY" : "APPROVAL", capacity = 4, ttlHours = kind == "PARTY" ? (int?)1 : null };
    private static JsonElement Member(JsonElement roster, bool self) =>
        roster.EnumerateArray().Single(row => row.GetProperty("isSelf").GetBoolean() == self);

    private static async Task<string> FixtureCandidateRef(NativeClient owner, string kind, string spaceKey)
    {
        var candidate = (await owner.Read(new { operation = "inviteCandidates", kind, spaceKey, limit = 1 })).GetProperty("items")[0];
        var reference = candidate.GetProperty("candidateRef").GetString()!;
        Check(candidate.GetProperty("name").GetString() == "Core friend" &&
              !candidate.GetProperty("alreadyMember").GetBoolean() && Guid.TryParseExact(reference, "N", out _),
            "Authorized Core friend data supplies an opaque invite candidate without Relay");
        return reference;
    }

    private static async Task<string> FindExactCoreCandidate(NativeClient owner, WebSessions core, string kind,
        string spaceKey, long peerId)
    {
        long after = 0;
        while (true)
        {
            const int limit = 100;
            var raw = await core.Friends(after, limit);
            var page = await owner.Read(new { operation = "inviteCandidates", kind, spaceKey, after, limit });
            var items = raw.GetProperty("items");
            var views = page.GetProperty("items");
            Check(items.GetArrayLength() == views.GetArrayLength(), "Core and Host friend pages contain the same rows");
            for (var i = 0; i < items.GetArrayLength(); i++)
            {
                if (WireLong(items[i], "targetId") != peerId) continue;
                Check(views[i].GetProperty("name").GetString() == items[i].GetProperty("targetName").GetString() &&
                      !views[i].GetProperty("alreadyMember").GetBoolean(), "The exact Core peer is an eligible invite candidate");
                return views[i].GetProperty("candidateRef").GetString()!;
            }
            if (!page.TryGetProperty("nextAfter", out var next) || next.ValueKind == JsonValueKind.Null)
                throw new InvalidOperationException("Seed the fixture peer as a Core friend.");
            var cursor = next.GetInt64();
            Check(cursor > 0 && cursor != after && cursor == WireLong(raw, "nextBefore"), "Host preserves Core friend pagination");
            after = cursor;
        }
    }

    private static async Task Exercise(NativeClient a, NativeClient b, string prefix = "Native Host transport TEST",
        WebSessions? web = null, NativeClient? readOnly = null, Func<string, string, Task<string>>? inviteTarget = null,
        MessageOffsetFixture? offsets = null)
    {
        foreach (var kind in new[] { "GROUP", "PARTY" })
        {
            var created = await a.Write(Create(kind, prefix + " " + kind));
            var key = created.GetProperty("spaceKey").GetString()!;
            Check(created.GetProperty("isOwner").GetBoolean(), "Core returned its authenticated owner projection");
            try
            {
                var updates = await a.Write(Settings(kind, key, prefix + " " + kind));
                Check(updates.GetProperty("description").GetString() == "Synthetic fixture", "Owner can update existing Core settings");
                var list = (await a.Read(new { operation = "list", kind, limit = 100 })).GetProperty("items");
                Check(list.EnumerateArray().Any(row => row.GetProperty("spaceKey").GetString() == key), "Joined space appears in Core list");
                await b.Expect(AccountBridgeRequestNames.ReadCoreSpaces, new { operation = "history", kind, spaceKey = key }, "socialSpaces.target_unavailable");
                var clientMessageId = Guid.NewGuid().ToString("N");
                var send = new { operation = "send", kind, spaceKey = key, body = "Synthetic from desktop", clientMessageId };
                var message = await a.Write(send);
                var record = await a.Write(new { operation = "send", kind, spaceKey = key, clientMessageId, confirmOnly = true });
                Check(message.GetProperty("isSelf").GetBoolean() && record.GetProperty("isSelf").GetBoolean() &&
                      record.GetProperty("id").GetInt64() == message.GetProperty("id").GetInt64(),
                    "Confirm-only reconciles the same Core receipt for the authenticated sender");
                if (readOnly is not null)
                {
                    await readOnly.Read(new { operation = "get", kind, spaceKey = key });
                    await readOnly.Expect(AccountBridgeRequestNames.WriteCoreSpaces, send, "socialSpaces.scope_required");
                }
                if (web is not null)
                {
                    var webRoom = await web.Request(kind, key, "", HttpMethod.Get);
                    var webPage = await web.Request(kind, key, "/chat/history", HttpMethod.Get);
                    var desktopPage = await a.Read(new { operation = "history", kind, spaceKey = key });
                    Check(webRoom.GetProperty("spaceKey").GetString() == key && WireLong(webPage, "conversationId") ==
                        desktopPage.GetProperty("conversationId").GetInt64() &&
                        WireLong(webPage.GetProperty("messages")[0], "id") == message.GetProperty("id").GetInt64(),
                        "Web and Desktop share the same authorized Core key, conversation and Native-written message");
                }
                if (kind == "GROUP")
                {
                    var candidateRef = await (inviteTarget is null ? FixtureCandidateRef(a, kind, key) : inviteTarget(kind, key));
                    var request = await a.Write(new { operation = "invite", kind, spaceKey = key, candidateRef });
                    var id = request.GetProperty("id").GetInt64();
                    var inbox = (await b.Read(new { operation = "invitations", limit = 100 })).GetProperty("items");
                    Check(inbox.EnumerateArray().Any(x => x.GetProperty("request").GetProperty("id").GetInt64() == id), "Core delivers pending GROUP invitation");
                    await b.Write(new { operation = "decideInvitation", kind, spaceKey = key, requestId = id, decision = "ACCEPT" });
                }
                else
                {
                    var request = await b.Write(new { operation = "apply", kind, spaceKey = key });
                    var id = request.GetProperty("id").GetInt64();
                    var requests = (await a.Read(new { operation = "applications", kind, spaceKey = key })).GetProperty("items");
                    Check(requests.EnumerateArray().Single().GetProperty("id").GetInt64() == id, "Core owner sees PARTY application");
                    await a.Write(new { operation = "decideApplication", kind, spaceKey = key, requestId = id, decision = "ACCEPT" });
                }
                var page = await b.Read(new { operation = "history", kind, spaceKey = key });
                var first = page.GetProperty("messages").EnumerateArray().Single();
                var sequence = first.GetProperty("sequence").GetInt64();
                var ownerPage = await a.Read(new { operation = "history", kind, spaceKey = key });
                var ownerMessage = ownerPage.GetProperty("messages").EnumerateArray().Single();
                Check(ownerMessage.GetProperty("isSelf").GetBoolean() && !first.GetProperty("isSelf").GetBoolean() &&
                    page.GetProperty("lastReadSequence").GetInt64() < sequence &&
                    first.GetProperty("id").GetInt64() == message.GetProperty("id").GetInt64() &&
                    ownerMessage.GetProperty("id").GetInt64() == message.GetProperty("id").GetInt64() && first.GetProperty("body").GetString() == send.body,
                    "Other authorized account sees Core-authored sender and history; polling never marks read");
                if (offsets is not null)
                {
                    await offsets.Verify(() => b.Read(new { operation = "history", kind, spaceKey = key }), "body", send.body);
                    await offsets.VerifyRetracted(() => b.Read(new { operation = "history", kind, spaceKey = key }), "body", send.body,
                        row => row.TryGetProperty("retracted", out var value) && value.GetBoolean());
                }
                Check((await b.Write(new { operation = "markRead", kind, spaceKey = key, through = sequence })).GetInt64() == sequence,
                    "Explicit read receipt advances the Core sequence");
                Check((await b.Write(new { operation = "markRead", kind, spaceKey = key, through = 0 })).GetInt64() == sequence,
                    "Explicit read cursor never regresses");
                var reply = await b.Write(new { operation = "send", kind, spaceKey = key, clientMessageId = Guid.NewGuid().ToString("N"),
                    body = "Synthetic reply", replyToId = first.GetProperty("id").GetInt64() });
                var delta = await a.Read(new { operation = "history", kind, spaceKey = key, after = sequence });
                var receivedReply = delta.GetProperty("messages").EnumerateArray().Single();
                Check(receivedReply.GetProperty("id").GetInt64() == reply.GetProperty("id").GetInt64() &&
                    reply.GetProperty("replyToId").GetInt64() == first.GetProperty("id").GetInt64() &&
                    reply.GetProperty("isSelf").GetBoolean() && !receivedReply.GetProperty("isSelf").GetBoolean(),
                    "Core polling picks up reply once using sequence and identifies its author relative to the viewer");
                if (web is not null)
                {
                    var webSent = await web.Request(kind, key, "/chat/messages", HttpMethod.Post, peer: true,
                        body: new { clientMessageId = Guid.NewGuid().ToString("N"), body = "Synthetic from Web" });
                    var fromWeb = await a.Read(new { operation = "history", kind, spaceKey = key, after = reply.GetProperty("sequence").GetInt64() });
                    Check(fromWeb.GetProperty("messages").EnumerateArray().Single().GetProperty("id").GetInt64() == WireLong(webSent, "id"),
                        "Desktop catches up the Web-written message from the same Core conversation");
                }
                var roster = await a.Read(new { operation = "members", kind, spaceKey = key });
                var peer = Member(roster, false);
                Check(receivedReply.GetProperty("senderRef").GetString() == peer.GetProperty("memberRef").GetString() &&
                      Member(roster, true).GetProperty("isOwner").GetBoolean() && !peer.GetProperty("isOwner").GetBoolean(),
                    "The Core reply resolves to the exact roster peer, with the viewer still the owner");
                if (kind == "GROUP")
                {
                    await a.Write(new { operation = "transfer", kind, spaceKey = key, manageRef = peer.GetProperty("manageRef").GetString(),
                        membershipVersion = peer.GetProperty("membershipVersion").GetString() });
                    var detail = await b.Read(new { operation = "get", kind, spaceKey = key });
                    var oldOwner = await a.Read(new { operation = "get", kind, spaceKey = key });
                    Check(detail.GetProperty("isOwner").GetBoolean() && !oldOwner.GetProperty("isOwner").GetBoolean(),
                        "Core transfers ownership to the matching membership generation");
                    var previousOwner = Member(await b.Read(new { operation = "members", kind, spaceKey = key }), false);
                    await b.Write(new { operation = "transfer", kind, spaceKey = key, manageRef = previousOwner.GetProperty("manageRef").GetString(),
                        membershipVersion = previousOwner.GetProperty("membershipVersion").GetString() });
                }
                else
                {
                    using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                    while (!Member(roster, true).GetProperty("onlineInRoom").GetBoolean())
                    {
                        await Task.Delay(40, deadline.Token);
                        roster = await a.Read(new { operation = "members", kind, spaceKey = key });
                    }
                    Check((await a.Write(new { operation = "deactivate", kind, spaceKey = key })).GetBoolean(), "Local pane close releases renewal without closing the room");
                }
                Check((await a.Write(new { operation = "remove", kind, spaceKey = key, manageRef = peer.GetProperty("manageRef").GetString(),
                    membershipVersion = peer.GetProperty("membershipVersion").GetString() })).GetBoolean(), "Remove uses explicit membership version");
                await b.Expect(AccountBridgeRequestNames.ReadCoreSpaces, new { operation = "history", kind, spaceKey = key }, "socialSpaces.target_unavailable");
                await b.Expect(AccountBridgeRequestNames.WriteCoreSpaces,
                    new { operation = "send", kind, spaceKey = key, clientMessageId = Guid.NewGuid().ToString("N"), body = "Revoked test" },
                    "socialSpaces.target_unavailable");
                if (web is not null)
                {
                    await web.Request(kind, key, "/chat/history", HttpMethod.Get, peer: true, expectedCode: 404);
                    await web.Request(kind, key, "/chat/messages", HttpMethod.Post, peer: true, expectedCode: 404,
                        body: new { clientMessageId = Guid.NewGuid().ToString("N"), body = "Revoked Web test" });
                    if (kind == "PARTY")
                        await web.Request(kind, key, "/keepalive", HttpMethod.Post, peer: true, expectedCode: 404,
                            body: new { membershipVersion = peer.GetProperty("membershipVersion").GetString() });
                }
            }
            finally { await a.Write(new { operation = "close", kind, spaceKey = key }); }
            await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces, new { operation = "get", kind, spaceKey = key }, "socialSpaces.target_unavailable");
        }
    }

    // D413: the background newest-message check is not opening the room, so it never
    // starts PARTY presence; only exactly one newest message may be asked for.
    private static async Task PassiveHistoryNeverOpensParty(NativeClient a, CoreFixture core)
    {
        var party = await a.Write(Create("PARTY", "Synthetic passive check"));
        var key = party.GetProperty("spaceKey").GetString()!;
        try {
            var before = core.Keepalives;
            var latest = await a.Read(new { operation = "history", kind = "PARTY", spaceKey = key, limit = 1, passive = true });
            Check(latest.TryGetProperty("latestSequence", out _), "A passive check returns the newest sequence");
            await Task.Delay(420);
            Check(core.Keepalives == before, "A passive check never starts PARTY presence");
            await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces,
                new { operation = "history", kind = "PARTY", spaceKey = key, limit = 30, passive = true }, "socialSpaces.invalid_request");
            await a.Expect(AccountBridgeRequestNames.ReadCoreSpaces,
                new { operation = "history", kind = "PARTY", spaceKey = key, limit = 1, after = 1, passive = true }, "socialSpaces.invalid_request");
            await a.Read(new { operation = "history", kind = "PARTY", spaceKey = key });
            await Task.Delay(420);
            Check(core.Keepalives > before, "Opening the room still starts PARTY presence");
            await a.Write(new { operation = "deactivate", kind = "PARTY", spaceKey = key });
        } finally { await a.Write(new { operation = "close", kind = "PARTY", spaceKey = key }); }
    }

    private static async Task LatePartyViewCannotRenew(NativeClient a, CoreFixture core)
    {
        var party = await a.Write(Create("PARTY", "Synthetic delayed view"));
        var key = party.GetProperty("spaceKey").GetString()!;
        var halted = new CoreFixture.HistoryPause();
        core.Pause = halted;
        var context = a.Host.CurrentContext!;
        var read = a.Host.ReadCoreSpacesAsync(context,
            JsonSerializer.SerializeToElement(new { operation = "history", kind = "PARTY", spaceKey = key }), default);
        await halted.Entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
        try { await a.Write(new { operation = "deactivate", kind = "PARTY", spaceKey = key }); }
        finally { halted.Released.TrySetResult(); }
        await read;
        var before = core.Keepalives;
        await Task.Delay(420);
        Check(core.Keepalives == before, "History completing after view close cannot reacquire native PARTY presence");
        await a.Write(new { operation = "close", kind = "PARTY", spaceKey = key });
    }

    private static long WireLong(JsonElement row, string key)
    {
        var field = row.GetProperty(key);
        return field.ValueKind == JsonValueKind.Number ? field.GetInt64() :
            long.Parse(field.GetString()!, System.Globalization.CultureInfo.InvariantCulture);
    }

    private sealed class WebSessions(Uri origin, string owner, string peerToken)
    {
        private readonly ScmHttpClient _http = new();
        internal async Task<JsonElement> Request(string kind, string key, string suffix, HttpMethod method,
            bool peer = false, object? body = null, int expectedCode = 0) =>
            await RequestCore(SpacesPath + kind + "/" + key + suffix, method, peer, body, expectedCode);
        internal Task<JsonElement> Friends(long after, int limit) => RequestCore(
            FormattableString.Invariant($"/app-api/member/social/friends?before={after}&limit={limit}"), HttpMethod.Get, false, null, 0);
        private async Task<JsonElement> RequestCore(string path, HttpMethod method, bool peer, object? body, int expectedCode)
        {
            using var request = new HttpRequestMessage(method, new Uri(origin, path));
            if (body is not null) request.Content = JsonContent.Create(body);
            using var response = await _http.SendAsync(request, peer ? peerToken : owner);
            if ((int)response.StatusCode == expectedCode) return default;
            Check(response.IsSuccessStatusCode, "Web API returned unexpected HTTP status");
            using var payload = await response.Content.ReadFromJsonAsync<JsonDocument>();
            Check(payload is not null && WireLong(payload.RootElement, "code") == expectedCode, "Web API returned unexpected Core result code");
            return payload!.RootElement.GetProperty("data").Clone();
        }
    }

    private sealed class CoreFixture : HttpMessageHandler
    {
        internal readonly MessageOffsetFixture Offsets = new();
        private sealed class Space(string kind, long owner)
        {
            internal string Key { get; } = kind == "GROUP" ? new('a', 32) : new('b', 32);
            internal long Owner = owner;
            internal HashSet<long> Members = [owner];
            internal List<object> Messages = [];
            internal Dictionary<long, long> Reads = [];
            internal int State;
            internal bool Online;
        }
        private const string Stamp = "2026-11-25T12:00:00Z";
        private static string Version(long actor) => actor == Owner ? new('c', 32) : new('d', 32);
        private readonly Dictionary<string, Space> _spaces = [];
        internal int Calls, Keepalives, BubbleCalls;
        internal bool Down, Unauthorized, KeepaliveBodyValid;
        internal Uri CoreOrigin { get; init; } = FixtureOrigin;
        internal bool MarketProfiles { get; init; }
        internal bool CorePairBlocked;
        internal readonly List<long[]> AvatarBatches = [];
        internal Func<long[], HttpResponseMessage>? AvatarReply;
        internal Func<long, string?>? TargetAvatar;
        internal HistoryPause? AvatarPause;
        internal int ProfileCalls;
        internal HistoryPause? ProfilePause;
        internal sealed class HistoryPause
        {
            internal TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
            internal TaskCompletionSource Released = new(TaskCreationOptions.RunContinuationsAsynchronously);
        }
        internal HistoryPause? Pause;
        private static HttpResponseMessage Result(object? data = null, int code = 0) => new(HttpStatusCode.OK)
            { Content = JsonContent.Create(new { code, data, msg = "" }) };
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/app-api/starbridge/v1/personal-profile/scm-member-avatars")
            {
                Check(request.Method == HttpMethod.Post && request.RequestUri.GetLeftPart(UriPartial.Authority) ==
                    ProfileResourceOrigin.GetLeftPart(UriPartial.Authority), "Avatar queries use the resource origin");
                using var inputAvatars = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var root = inputAvatars.RootElement;
                var ids = root.GetProperty("scmUserIds").EnumerateArray().Select(id => id.GetInt64()).ToArray();
                Check(root.EnumerateObject().Count() == 2 && root.GetProperty("schemaVersion").GetInt32() == 1 &&
                    ids.Length is > 0 and <= 100 && ids.All(id => id > 0) && ids.Distinct().Count() == ids.Length,
                    "Avatar batches have unique positive IDs and schemaVersion 1");
                AvatarBatches.Add(ids);
                if (Interlocked.Exchange(ref AvatarPause, null) is { } pauseAvatars)
                {
                    pauseAvatars.Entered.TrySetResult();
                    await pauseAvatars.Released.Task; // Deliberately ignore cancellation to exercise the Host deadline.
                }
                return AvatarReply?.Invoke(ids) ?? new HttpResponseMessage(HttpStatusCode.NotFound);
            }
            if (path == BubblesPath)
            {
                Check(request.Method == HttpMethod.Post && request.RequestUri.GetLeftPart(UriPartial.Authority) ==
                    ProfileResourceOrigin.GetLeftPart(UriPartial.Authority), "Bubble queries use the resource origin");
                using var bubbleRequest = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var ids = bubbleRequest.RootElement.GetProperty("coreUserIds");
                var author = request.Headers.Authorization?.Parameter == "fixture-b" ? Owner : Peer;
                Check(ids.GetArrayLength() == 1 && ids[0].GetInt64() == author, "Bubble query names the original Core peer");
                BubbleCalls++;
                return Result(new { items = new[] { new { id = author, itemId = "bubble.verdict", version = 3 } } });
            }
            if (MarketProfiles && request.RequestUri.GetLeftPart(UriPartial.Authority) ==
                ProfileResourceOrigin.GetLeftPart(UriPartial.Authority))
            {
                if (path == "/app-api/member/user/get" && request.Method == HttpMethod.Get)
                    return Result(new { id = Owner });
                Check(path == "/app-api/starbridge/v1/personal-profile/visitor/scm-member" && request.Method == HttpMethod.Post,
                    "Unexpected market profile fixture endpoint");
                using var profileRequest = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                Check(profileRequest.RootElement.GetProperty("scmUserId").GetInt64() == Peer,
                    "The issued reference resolves to the original Core peer ID");
                ProfileCalls++;
                if (Interlocked.Exchange(ref ProfilePause, null) is { } profilePause)
                {
                    profilePause.Entered.TrySetResult();
                    await profilePause.Released.Task.WaitAsync(token);
                }
                var response = new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = JsonContent.Create(new
                    {
                        schemaVersion = 1, restricted = true, visibility = "friendsOnly", publicHeader = new { callsign = "Core friend" }
                    })
                };
                response.Headers.TryAddWithoutValidation("X-StarBridge-Profile-Subject", "scm-v1:" + new string('a', 64));
                return response;
            }
            Check(request.RequestUri.GetLeftPart(UriPartial.Authority) == CoreOrigin.GetLeftPart(UriPartial.Authority), "Core bearer stays on Core origin");
            var actor = request.Headers.Authorization?.Parameter switch
            {
                "fixture-a" => Owner, "fixture-b" => Peer, _ => throw new InvalidOperationException("missing fixture bearer")
            };
            using var input = request.Content is null ? null : JsonDocument.Parse(await request.Content.ReadAsStringAsync(token));
            var body = input?.RootElement ?? default;
            if (path.EndsWith("/chat/history", StringComparison.Ordinal) && Interlocked.Exchange(ref Pause, null) is { } pause)
            {
                pause.Entered.TrySetResult();
                await pause.Released.Task.WaitAsync(token);
            }
            lock (_spaces)
            {
                Calls++;
                if (Down) return new(HttpStatusCode.ServiceUnavailable);
                if (Unauthorized) return new(HttpStatusCode.Unauthorized);
                if (path == "/app-api/member/social/friends")
                    return Result(Page(new[] { new { targetId = Peer, targetName = "Core friend" } }));
                if (path.StartsWith("/app-api/member/social/friends/dm/", StringComparison.Ordinal) &&
                    path.EndsWith("/messages", StringComparison.Ordinal))
                    return CorePairBlocked ? Result(code: 1_004_025_001) : Result(new { });
                Check(path.StartsWith(SpacesPath, StringComparison.Ordinal), "Unexpected fixture endpoint");
                var segments = path[SpacesPath.Length..].Split('/');
                var kind = segments[0];
                if (kind == "invitations")
                {
                    var invited = _spaces["GROUP"];
                    return Result(Page(new[] { new { kind = "GROUP", spaceKey = invited.Key, spaceName = "Group",
                        request = Admission("INVITE", invited.State) } }));
                }
                if (segments.Length == 1 && request.Method == HttpMethod.Post) _spaces[kind] = new(kind, actor);
                var space = _spaces.GetValueOrDefault(kind);
                var member = space?.Members.Contains(actor) == true;
                if (segments.Length == 1 && request.Method == HttpMethod.Get)
                    return Result(Page(member ? new[] { View(space!, kind, actor) } : []));
                if (space is null || segments.Length > 1 && segments[1] != space.Key) return Result(code: 404);
                var suffix = string.Join('/', segments.Skip(2));
                if (suffix == "applications" && request.Method == HttpMethod.Post && actor == Peer)
                    return Result(Admission("APPLICATION", space.State = 1));
                if (suffix.StartsWith("invitations/", StringComparison.Ordinal) && actor == Peer)
                {
                    space.Members.Add(Peer);
                    return Result(Admission("INVITE", space.State = 2));
                }
                if (!member) return Result(code: 404);
                switch (suffix)
                {
                    case "": return Result(View(space, kind, actor));
                    case "invitations":
                        Check(body.GetProperty("userId").GetInt64() == Peer, "The exact Core friend ID reaches Core for the invitation");
                        return Result(Admission("INVITE", space.State = 1));
                    case "applications": return Result(Page(new[] { Admission("APPLICATION", space.State) }));
                    case "applications/77/decision":
                        space.Members.Add(Peer);
                        return Result(Admission("APPLICATION", space.State = 2));
                    case "chat/messages":
                        if (body.GetProperty("confirmOnly").GetBoolean()) return Result(space.Messages[0]);
                        space.Messages.Add(new { id = 110 + space.Messages.Count, sequence = 1 + space.Messages.Count, senderId = actor,
                            clientMessageId = body.GetProperty("clientMessageId").GetString(), body = body.GetProperty("body").GetString(),
                            createdAt = Stamp, replyToId = body.GetProperty("replyToId").Clone() });
                        return Result(space.Messages.Last());
                    case "chat/history":
                        return Result(new { conversationId = 17, actorId = actor,
                            messages = Offsets.Page(space.Messages.Skip(request.RequestUri.Query.Contains("after=1&") ? 1 : 0)),
                            latestSequence = Offsets.Latest(space.Messages.Count), lastReadSequence = space.Reads.GetValueOrDefault(actor) });
                    case "chat/read":
                        return Result(space.Reads[actor] = Math.Max(space.Reads.GetValueOrDefault(actor), body.GetProperty("through").GetInt64()));
                    case "members":
                        return Result(space.Members.Select(user => new { userId = user, owner = user == space.Owner, joinedAt = Stamp,
                            membershipVersion = Version(user), onlineInRoom = kind == "GROUP" ? (bool?)null : space.Online && user == Owner,
                            targetName = user == Peer ? "Core friend" : "Fixture owner",
                            targetAvatar = TargetAvatar is not null ? TargetAvatar(user) :
                                user == Peer ? $"https://avatar.example.test/users/{user}/image.png" :
                                "https://avatar.example.test/pilot.png" }).ToArray());
                    case "transfer":
                    case "members/remove":
                        var target = body.GetProperty("userId").GetInt64();
                        Check(target == (actor == Owner ? Peer : Owner), "The selected Core member ID reaches Core");
                        Check(body.GetProperty("membershipVersion").GetString() == Version(target), "Exact current version reaches Core");
                        if (suffix == "transfer") space.Owner = target; else space.Members.Remove(target);
                        return Result(true);
                    case "keepalive":
                        Keepalives++;
                        KeepaliveBodyValid = body.EnumerateObject().Count() == 1 && body.GetProperty("membershipVersion").GetString() == Version(actor);
                        return Result(space.Online = true);
                    case "close":
                        _spaces.Remove(kind);
                        return Result(true);
                    case "leave": return Result(space.Members.Remove(actor));
                    default: throw new InvalidOperationException("Unexpected fixture operation");
                }
            }
        }
        private static object Page<T>(T[] items) => new { items, nextAfter = (long?)null };
        private static object View(Space space, string kind, long actor) => new { kind, spaceKey = space.Key, ownerId = space.Owner,
            actorId = actor, name = "Space", description = "Synthetic fixture", createdAt = Stamp,
            expiresAt = kind == "GROUP" ? null : "2026-11-25T13:00:00Z", capacity = 4, joinMode = kind == "GROUP" ? "INVITE_ONLY" : "APPROVAL" };
        private static object Admission(string kind, int state) => new { id = 77, kind, actorId = kind == "INVITE" ? Owner : Peer,
            targetUserId = Peer, state = state == 2 ? "ACCEPTED" : "PENDING", createdAt = Stamp, expiresAt = "2026-11-25T13:00:00Z" };
    }

    private sealed class NativeClient : IDisposable
    {
        private readonly CompositeBridgeDispatcher _dispatch;
        private readonly OAuthPkceClient _oauth;
        private readonly ScmOAuthSession _session;
        internal ScmAccountBridgeHost Host { get; }
        internal NativeClient(ScmHttpClient http, ScmOAuthOptions options, string subject, string token, RelayTrap relay,
            bool keepalive = false, string[]? scopes = null, Uri? relayOrigin = null, Func<DateTimeOffset>? clock = null,
            TimeProvider? realtimeClock = null)
        {
            _oauth = new OAuthPkceClient(http, new Vault(), options);
            _session = new ScmOAuthSession("scm-local", subject, "Fixture", token, DateTimeOffset.UtcNow.AddHours(1), scopes ?? Scopes);
            Host = new ScmAccountBridgeHost(_oauth, new ScmProfileCacheStore(), "local", () => null, _session,
                partyRooms: new PartyRoomReader(relayOrigin ?? new Uri("http://127.0.0.1:1/"), relay))
                { MarketTraderClock = clock ?? (() => DateTimeOffset.UtcNow), RealtimeClock = realtimeClock ?? TimeProvider.System };
            _dispatch = new CompositeBridgeDispatcher(new RejectDispatch(), new AccountBridgeRuntime(Host), new RejectDispatch());
            if (keepalive)
            {
                if (relayOrigin is null) RoomLeaseTests.Observe(Host, 1);
                Host.EnableRoomMembershipKeepalive(TimeSpan.FromMilliseconds(160));
            }
        }
        internal Task<JsonElement> Read(object payload) => Data(AccountBridgeRequestNames.ReadCoreSpaces, payload);
        internal Task<JsonElement> Write(object payload) => Data(AccountBridgeRequestNames.WriteCoreSpaces, payload);
        internal void Block(long member) => _oauth.BlockReference(OAuthPkceClient.ChatOwner(_session), member);
        internal void PublishFixtureSession(bool changeAccount, bool signOut = false)
        {
            // The fixture has no realtime device provider. Keep its business reads
            // available while PublishSession replaces the account generation.
            var session = signOut ? null : changeAccount
                ? new ScmOAuthSession("scm-local", "peer", "Fixture", "fixture-b", DateTimeOffset.UtcNow.AddHours(1), Scopes)
                : _session;
            typeof(ScmAccountBridgeHost).GetMethod("PublishSession", BindingFlags.Instance | BindingFlags.NonPublic)!
                .Invoke(Host, [session, false, null, false, null, null, null, null]);
        }
        private async Task<JsonElement> Data(string name, object payload)
        {
            var response = await Send(name, payload);
            Check(response.Status == BridgeResponseStatuses.Ok, $"Expected Core success ({name}, {response.Error?.Code})");
            Check(response.Payload.GetProperty("schemaVersion").GetInt32() == 1, "Flutter accepts a versioned object as envelope payload");
            CheckNoBridgeAccountIds(response.Payload);
            return response.Payload.GetProperty("data");
        }
        internal async Task<string?> Code(string name, object? payload) => (await Send(name, payload)).Error?.Code;
        internal async Task Expect(string name, object? payload, string code, BridgeAccountContext? context = null, long? generation = null)
        {
            var response = await Send(name, payload, context, generation);
            Check(response.Error?.Code == code, $"Expected rejection {code}, received {response.Error?.Code}");
        }
        internal async Task<BridgeEnvelope> Send(string name, object? payload, BridgeAccountContext? context = null, long? generation = null)
        {
            var wire = new Dictionary<string, object> { ["schemaVersion"] = 1 };
            if (payload is not null)
                foreach (var field in JsonSerializer.SerializeToElement(payload).EnumerateObject()) wire[field.Name] = field.Value;
            return (await _dispatch.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), generation ?? Host.Generation,
                wire, context ?? Host.CurrentContext))).Response;
        }
        public void Dispose() => _dispatch.Dispose();
    }
    private sealed class RejectDispatch : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) =>
            throw new InvalidOperationException("Incorrect composite bridge route");
        public void Dispose() { }
    }
    private sealed class RelayTrap : HttpMessageHandler
    {
        internal int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Interlocked.Increment(ref Calls);
            throw new InvalidOperationException("Switched space requested Relay");
        }
    }
    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }
    private static void Check(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
}
