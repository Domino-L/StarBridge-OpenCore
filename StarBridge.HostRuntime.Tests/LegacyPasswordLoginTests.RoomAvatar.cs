using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.PartyRooms;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.PartyRooms;
using StarBridge.NativeBridge;

internal static partial class LegacyPasswordLoginTests
{
    internal static async Task RoomAvatarPipeline()
    {
        const string png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
        var media = new byte[128 * 1024];
        Convert.FromBase64String(png).CopyTo(media, 0);
        var avatar = "data:image/png;base64," + Convert.ToBase64String(media);
        using var profileTransport = new Transport();
        using var login = new LegacyPasswordLoginClient(new Uri("https://example.invalid/"), new Store(), profileTransport);
        using var transport = new RoomMediaTransport { PeerAvatar = avatar };
        using var rooms = new PartyRoomReader(new Uri("https://example.invalid/"), transport);
        using var host = CreateHost(login, partyRooms: rooms);
        await host.LoginLegacyAsync(BridgePayload.From(new {
            schemaVersion = 1, email = "old@example.invalid", password = "synthetic"
        }), 0, default);
        var context = host.CurrentContext!;
        var directory = await host.GetPartyRoomsAsync(context, default);
        var peer = directory.Rooms.Single().Members.Single(member => !member.IsHost);
        Check(peer.AvatarImageData == avatar && !peer.IsSelf && peer.UserRef is not null,
            "Actual Host room read must retain the peer's permitted account-size avatar and scoped target.");
        var json = BridgePayload.From(directory).GetRawText();
        Check(!json.Contains("peer-fixture") && !json.Contains("legacy-synthetic"),
            "Internal identities cannot cross the avatar bridge.");
        transport.PeerAvatar = null;
        directory = await host.GetPartyRoomsAsync(context, default);
        Check(directory.Rooms.Single().Members.Single(member => !member.IsHost).AvatarImageData is null,
            "A fresh privacy-redacted avatar cannot fall back to an older peer or the viewer's image.");

        transport.Application = true;
        transport.PeerAvatar = avatar;
        directory = await host.GetPartyRoomsAsync(context, default);
        var applicant = directory.Rooms.Single().PendingApplications.Single();
        Check(applicant.AvatarImageData == avatar && applicant.UserRef is not null,
            "Actual Host application directory carries the permitted image and a host-scoped avatar menu.");
        Check((await host.GetPartyRoomsAsync(context, default)).Rooms.Single().PendingApplications.Single().UserRef == applicant.UserRef,
            "Background refresh preserves the same applicant profile target.");
        await Open(applicant.UserRef!, "applicant-fixture");
        transport.Application = false;
        await Reject(applicant.UserRef!);

        transport.Preview = true;
        directory = await host.GetPartyRoomsAsync(context, default);
        var preview = directory.Rooms.Single().Members.Single(member => !member.IsHost);
        Check(directory.Rooms.Single().CanPreviewMemberProfiles && preview.UserRef is not null && preview.GameId == "",
            "Authorized room discovery uses a scoped target, never game identity.");
        Check((await host.GetPartyRoomsAsync(context, default)).Rooms.Single().Members.Last().UserRef == preview.UserRef,
            "Background refresh preserves the same preview target.");
        await Open(preview.UserRef!, "peer-fixture");
        transport.Password = true;
        await Reject(preview.UserRef!);
        directory = await host.GetPartyRoomsAsync(context, default);
        Check(!directory.Rooms.Single().CanPreviewMemberProfiles && directory.Rooms.Single().Members.All(member =>
            member.UserRef is null && member.AvatarImageData is null), "Locked discovery clears images and targets.");
        transport.Password = false;
        directory = await host.GetPartyRoomsAsync(context, default);
        preview = directory.Rooms.Single().Members.Last();
        transport.ProfileAllowed = false;
        await Reject(preview.UserRef!);

        transport.ProfileAllowed = true;
        directory = await host.GetPartyRoomsAsync(context, default);
        preview = directory.Rooms.Single().Members.Last();
        transport.Eligibility = "invite";
        await Reject(preview.UserRef!);

        await InviterProfileReferences();

        async Task InviterProfileReferences()
        {
            const string inviterId = "room-inviter-fixture";
            var now = DateTimeOffset.UtcNow;
            var invitation = JsonSerializer.SerializeToNode(new {
                invitationId = "invitation-fixture", roomId = "unlisted-room", roomTitle = "Fixture",
                inviterCallsign = "Inviter", inviterGameId = "", recipientCallsign = "Viewer", recipientGameId = "",
                expiresAt = now.AddMinutes(10)
            })!.AsObject();

            Check(!(await ReadInvitation()).TryGetProperty("inviterRef", out _),
                "An invitation without an inviter account ID omits the profile reference.");
            invitation["inviterAccountId"] = "";
            Check(!(await ReadInvitation()).TryGetProperty("inviterRef", out _),
                "An empty inviter account ID omits the profile reference.");

            invitation["inviterAccountId"] = inviterId;
            var projected = await ReadInvitation();
            var reference = projected.GetProperty("inviterRef").GetString()!;
            Check(Guid.TryParseExact(reference, "N", out _) && !projected.TryGetProperty("inviterAccountId", out _) &&
                !projected.GetRawText().Contains(inviterId, StringComparison.Ordinal),
                "A received invitation projects a 32-character opaque reference without the raw account ID.");
            await Open(reference, inviterId);
            await Reject(Guid.NewGuid().ToString("N"));

            invitation["expiresAt"] = JsonValue.Create(now.AddMinutes(-1));
            SetDirectory();
            await Reject(reference);

            async Task<JsonElement> ReadInvitation()
            {
                SetDirectory();
                return BridgePayload.From(await host.GetPartyRoomsAsync(context, default))
                    .GetProperty("receivedInvitations")[0];
            }

            void SetDirectory()
            {
                transport.DirectoryOverride = JsonSerializer.SerializeToUtf8Bytes(new {
                    currentRoomId = (string?)null, serverTime = now, rooms = Array.Empty<object>(),
                    receivedInvitations = new[] { invitation }
                });
            }
        }

        async Task Open(string reference, string id)
        {
            profileTransport.Body = JsonSerializer.Serialize(new PersonalProfileDocumentContract(3, id, true, 1,
                DateTimeOffset.UtcNow, new("Fixture", ""), PersonalProfileContentContract.Empty, null, new([]), null),
                new JsonSerializerOptions(JsonSerializerDefaults.Web));
            await host.ReadUserProfileAsync(context, BridgePayload.From(new {
                schemaVersion = 1, source = "room", reference, query = ""
            }), default);
            Check(profileTransport.Path == "/api/profiles/" + id && profileTransport.Authorized,
                "Actual Host room menu opens the exact authorized profile via the existing authenticated endpoint.");
        }

        async Task Reject(string reference)
        {
            var previous = profileTransport.Calls;
            try
            {
                await host.ReadUserProfileAsync(context, BridgePayload.From(new {
                    schemaVersion = 1, source = "room", reference, query = ""
                }), default);
                throw new Exception("Revoked room origin opened a profile.");
            }
            catch (AccountBridgeHostException error)
            { Check(error.Code == "users.targetChanged" && profileTransport.Calls == previous,
                "Authority loss must stop before a profile HTTP read."); }
        }
    }

    internal static Task ScmInviterProfileExpiredDuringDecoration() => RejectChangedInviterProfile(useScm: true);

    internal static Task LegacyInviterProfileRemovedDuringRead() => RejectChangedInviterProfile(useScm: false);

    private static async Task RejectChangedInviterProfile(bool useScm)
    {
        var uri = new Uri("https://example.invalid/");
        var now = DateTimeOffset.UtcNow;
        var inviterId = useScm ? "scm-v1:" + new string('a', 64) : "room-inviter-fixture";
        byte[] Directory(bool present, DateTimeOffset expiry) => JsonSerializer.SerializeToUtf8Bytes(new
        {
            currentRoomId = (string?)null, serverTime = now, rooms = Array.Empty<object>(),
            receivedInvitations = present ? new[] { new {
                invitationId = "invitation-fixture", roomId = "unlisted-room", roomTitle = "Fixture",
                inviterAccountId = inviterId, inviterCallsign = "Inviter", inviterGameId = "",
                recipientCallsign = "Viewer", recipientGameId = "", expiresAt = expiry
            } } : []
        });

        using var roomTransport = new RoomMediaTransport { DirectoryOverride = Directory(true, now.AddMinutes(10)) };
        using var rooms = new PartyRoomReader(uri, roomTransport);
        using var legacyTransport = new Transport();
        using var wire = new VisitorDecorationTransport(useScm ? new ScmVisitorTransport() : legacyTransport, false);
        using var legacy = useScm ? null : new LegacyPasswordLoginClient(uri, new Store(), wire);
        var oauth = new OAuthPkceClient(new ScmHttpClient(wire), new ScmBackgroundVault(),
            new ScmOAuthOptions("synthetic", uri, uri, uri, "synthetic", "synthetic", "openid profile.read", "/callback"));
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
            initialSession: useScm ? new ScmOAuthSession("synthetic", "viewer", "Pilot", "synthetic-read-token",
                now.AddHours(1), ["profile.read"]) : null,
            legacyPasswordLogin: legacy, partyRooms: rooms, publicOrganizationLogos: wire.Logos);
        if (!useScm)
        {
            await host.LoginLegacyAsync(BridgePayload.From(new { schemaVersion = 1, email = "old@example.invalid", password = "synthetic" }), 0, default);
            legacyTransport.Body = JsonSerializer.Serialize(new PersonalProfileDocumentContract(3, inviterId, false, 1,
                now, new("Visitor", ""), PersonalProfileContentContract.Empty, null, new([]), null),
                new JsonSerializerOptions(JsonSerializerDefaults.Web));
        }

        using var dispatcher = new AccountBridgeDispatcher(host);
        var context = host.CurrentContext!;
        var directory = await host.GetPartyRoomsAsync(context, default);
        var reference = directory.ReceivedInvitations.Single().InviterRef;
        Check(reference is not null, "A valid incoming invitation must have an inviter reference.");
        var pending = dispatcher.DispatchAsync(BridgeEnvelope.Request("users.profile", Guid.NewGuid().ToString("N"), host.Generation,
            new { schemaVersion = 1, source = "room", reference }, context), default);
        try
        {
            await wire.Started.Task.WaitAsync(TimeSpan.FromSeconds(3));
            Check(roomTransport.DirectoryReads == 2, "The profile wait must follow reference issuance and initial authorization.");
            roomTransport.DirectoryOverride = Directory(useScm, now.AddMinutes(-1));
        }
        finally { wire.Release.TrySetResult(); }

        var response = (await pending).Response;
        Check(response.Error?.Code == "users.targetChanged", "A stale invitation must return users.targetChanged.");
        VisitorDecorationRaceTests.AssertResponse(response, false, "revoke");
        Check(roomTransport.DirectoryReads == 3, "The profile response must check the current room directory again.");
    }

    private sealed class RoomMediaTransport : HttpMessageHandler
    {
        internal byte[]? DirectoryOverride;
        internal int DirectoryReads;
        internal string? PeerAvatar;
        internal bool Application, Preview, Password, ProfileAllowed = true;
        internal string Eligibility = "everyone";
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            DirectoryReads++;
            if (DirectoryOverride is { } directory)
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(directory) });
            var now = DateTimeOffset.UtcNow;
            var room = new PartyRoomSnapshot("fixture-room", "fixture-code", "legacy-synthetic", "Fixture", "", [], [], 4,
                true, Eligibility, "direct", Password, "recommended", "zh", null, now.AddHours(1),
                [new("", "Viewer", "", null, true, "应用在线", "", "", "", now) { PublicProfileId = "legacy-synthetic" },
                 new("", "Peer", "", PeerAvatar, false, "应用在线", "", "", "", now) { PublicProfileId = ProfileAllowed ? "peer-fixture" : null }],
                now, now, 1) { ViewerIsHost = !Preview, CanPreviewMemberProfiles = Preview,
                    PendingApplications = Application ? [new("fixture-application", "Applicant", "", PeerAvatar, now) {
                        AccountId = "applicant-fixture" }] : [] };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(
                JsonSerializer.Serialize(new PartyRoomDirectoryResponse([room], Preview ? null : room.RoomId, now),
                    new JsonSerializerOptions(JsonSerializerDefaults.Web)), Encoding.UTF8, "application/json") });
        }
    }
}
