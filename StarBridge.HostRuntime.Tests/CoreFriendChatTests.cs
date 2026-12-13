using System.Net;
using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Friends;

/// Partner chat package C5: a Relay friend row opens the SCM Core conversation
/// with the same friend (matched by StarBridge business subject), and the
/// row's avatar still resolves to the friend's profile.
internal static class CoreFriendChatTests
{
    private const string Social = "/app-api/starbridge/v1/social/";
    private static readonly Uri Resource = new("http://127.0.0.1:18091/");
    private static readonly string Mapped = "scm-v1:" + new string('a', 64);
    private static readonly string Unmapped = "scm-v1:" + new string('b', 64);
    private const long MappedId = 9007199254740997;
    private static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }

    internal static async Task Verify()
    {
        using var gateway = new Gateway();
        var options = new ScmOAuthOptions("scm-local", new Uri("http://127.0.0.1:3010/"), new Uri("http://127.0.0.1:18090/"),
            Resource, "starbridge-desktop", "starbridge-api", "profile.read", "/oauth/callback",
            new Uri("http://127.0.0.1:18092/")) with { CoreDirectChat = true };
        var oauth = new OAuthPkceClient(new ScmHttpClient(gateway), new Vault(), options);
        var session = new ScmOAuthSession("scm-local", "fixture-owner", "Tester", "fixture-token",
            DateTimeOffset.UtcNow.AddHours(1), ["profile.read", "social.chat.read", "social.chat.write", "trade.read"]);
        const string scope = "fixture-scope";
        void Current() { }

        var peers = await oauth.ReadCoreFriendSubjectsAsync(session, scope, [Mapped, Unmapped], Current, default);
        Check(peers.Count == 1 && peers.ContainsKey(Mapped), "Only rows with a business subject are mapped; null is skipped");
        var calls = gateway.Calls;
        var again = await oauth.ReadCoreFriendSubjectsAsync(session, scope, [Mapped, Unmapped], Current, default);
        Check(gateway.Calls == calls && ReferenceEquals(again, peers), "A fresh map is reused, not re-read on every friends read");
        var other = await oauth.ReadCoreFriendSubjectsAsync(session, "other-scope", [Mapped], Current, default);
        Check(gateway.Calls == calls + 1 && other[Mapped].Reference != peers[Mapped].Reference,
            "Another account scope reads again and gets its own reference");

        var (reference, key) = peers[Mapped];
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), new RejectRelay());
        var row = new FriendView("Friend", "FriendHandle", "friend", null, DateTimeOffset.UtcNow) { AccountId = Mapped };
        var opened = reader.WithCoreChat(row, reference, key, "relay-bearer", scope);
        Check(opened.ChatTargetRef == reference && opened.ConversationKey == key && opened.AccountId == Mapped,
            "The friend row carries the Core conversation reference and key");
        Check(reader.ResolveAvatarTarget("conversation", reference, "relay-bearer", scope) == Mapped,
            "The conversation avatar opens the same friend's profile");
        try
        {
            reader.ResolveAvatarTarget("conversation", reference, "relay-bearer", "other-scope");
            throw new Exception("Another scope must not resolve the friend's avatar");
        }
        catch (StarBridge.HostRuntime.Account.AccountBridgeHostException error) when (error.Code == "users.targetChanged") { }

        // Switching back after another account read never reuses the earlier map.
        calls = gateway.Calls;
        var current = await oauth.ReadCoreFriendSubjectsAsync(session, scope, [Mapped], Current, default);
        Check(gateway.Calls == calls + 1 && !ReferenceEquals(current, peers) &&
            current[Mapped].Reference == peers[Mapped].Reference,
            "Returning to an owner re-reads; another owner's map is never served");
        var history = await oauth.ReadCoreHistoryAsync(session, scope, current[Mapped].Reference, 0, 0, Current, default);
        Check(history.Messages.Length == 0 && gateway.HistoryPeer == MappedId,
            "The mapped reference reads the Core history of that friend");

        // Sign-out or an account change forgets the match and every peer.
        oauth.ForgetUnifiedDirect();
        try
        {
            await oauth.ReadCoreHistoryAsync(session, scope, current[Mapped].Reference, 0, 0, Current, default);
            throw new Exception("A forgotten reference must not open a conversation");
        }
        catch (StarBridge.HostRuntime.Account.AccountBridgeHostException error)
            when (error.Code == "directMessages.target_changed") { }
        calls = gateway.Calls;
        await oauth.ReadCoreFriendSubjectsAsync(session, scope, [Mapped], Current, default);
        Check(gateway.Calls == calls + 1, "After forgetting, the same owner reads the friend match again");
    }

    private sealed class Gateway : HttpMessageHandler
    {
        internal int Calls;
        internal long HistoryPeer;
        private static HttpResponseMessage Ok(object data) => new(HttpStatusCode.OK)
        {
            Content = new StringContent(JsonSerializer.Serialize(new { code = 0, data }),
                System.Text.Encoding.UTF8, "application/json")
        };
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls++;
            var endpoint = request.RequestUri!.AbsolutePath;
            if (endpoint == Social + "friends" && request.RequestUri.Query == "?before=0&limit=100")
                return Task.FromResult(Ok(new
                {
                    items = new object[]
                    {
                        new { targetId = MappedId, targetName = "Friend", targetHandle = "FriendHandle",
                            updatedAt = "2026-11-28T00:00:00Z", businessSubjectId = Mapped },
                        new { targetId = MappedId + 2, targetName = "Never on StarBridge", targetHandle = "Other",
                            updatedAt = "2026-11-28T00:00:00Z", businessSubjectId = (string?)null },
                    },
                    nextBefore = 0
                }));
            if (endpoint == Social + "member/get") return Task.FromResult(Ok(new { id = 9007199254740993 }));
            if (endpoint == Social + "friends/dm/" + MappedId + "/messages" && request.Method == HttpMethod.Get)
            {
                HistoryPeer = MappedId;
                return Task.FromResult(Ok(new
                {
                    conversationState = "friend", canSend = true,
                    history = new { messages = Array.Empty<object>(), latestSequence = 0 }
                }));
            }
            throw new Exception("Unexpected gateway route: " + endpoint + request.RequestUri.Query);
        }
    }

    private sealed class RejectRelay : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new Exception("Core friend chat must not call Relay");
    }

    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }
}
