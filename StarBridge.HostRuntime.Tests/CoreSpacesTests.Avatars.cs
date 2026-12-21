using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using static StarBridge.HostRuntime.Auth.OAuthPkceClient;

internal static partial class CoreSpacesTests
{
    private const string Rsi = "https://cdn.robertsspaceindustries.com/pilot.png";
    private const string CoreRsi = "https://robertsspaceindustries.com/core.png";
    private const string Custom = "https://avatar.example.test/custom.png";

    private static HttpResponseMessage Avatars(long[] ids, Func<long, string?> url) => new(HttpStatusCode.OK)
    {
        Content = JsonContent.Create(new { schemaVersion = 1, avatars = ids.ToDictionary(id => id, url) })
    };

    private static string? Avatar(JsonElement rows, bool self = false) =>
        Member(rows, self).GetProperty("avatar").GetString();

    internal static async Task AvatarPriority()
    {
        var now = DateTimeOffset.UtcNow;
        using var core = new CoreFixture
        {
            TargetAvatar = id => id == Owner ? CoreRsi : Custom,
            AvatarReply = ids => Avatars(ids, id => id == Owner ? null : Rsi)
        };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay, clock: () => now);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        var rows = await ReadPrivacyRosterAsync(owner, key);
        Check(Avatar(rows) == Rsi && Avatar(rows, true) == CoreRsi &&
            core.AvatarBatches.Single().Order().SequenceEqual([Owner, Peer]), "One lookup includes self and visible peer");
        now = now.AddSeconds(299);
        core.AvatarReply = ids => Avatars(ids, _ => CoreRsi);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == Rsi && core.AvatarBatches.Count == 1,
            "The host caches both null and positive replies for five minutes");
        now = now.AddSeconds(1);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == CoreRsi && core.AvatarBatches[1].Length == 2,
            "Both cache entries expire after five minutes");

        core.AvatarReply = ids => Avatars(ids, _ => Rsi);
        owner.PublishFixtureSession(changeAccount: true);
        Check(owner.Host.CurrentContext!.Subject == "peer", "The host switched accounts");
        owner.PublishFixtureSession(changeAccount: false);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == Rsi && core.AvatarBatches.Count == 3,
            "Returning to the previous account cannot resurrect cached avatars");
        owner.PublishFixtureSession(changeAccount: false, signOut: true);
        Check(owner.Host.CurrentContext is null, "The host signed out");
        owner.PublishFixtureSession(changeAccount: false);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == Rsi && core.AvatarBatches.Count == 4,
            "Signing out clears the viewer's cache");
    }

    internal static async Task AvatarFallback()
    {
        var now = DateTimeOffset.UtcNow;
        using var core = new CoreFixture { TargetAvatar = id => id == Owner ? Custom : CoreRsi };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay, clock: () => now);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        foreach (var status in new[] { 401, 403, 503 })
        {
            core.AvatarReply = _ => new HttpResponseMessage((HttpStatusCode)status);
            var calls = core.AvatarBatches.Count;
            var rows = await ReadPrivacyRosterAsync(owner, key);
            Check(Avatar(rows, true) is null && Avatar(rows) == CoreRsi && core.AvatarBatches.Count == calls + 1,
                $"HTTP {status} leaves only the RSI fallback");
            now = now.AddSeconds(29);
            await ReadPrivacyRosterAsync(owner, key);
            Check(core.AvatarBatches.Count == calls + 1, "A failed batch is suppressed for 30 seconds");
            now = now.AddSeconds(1);
        }
        // Java route not deployed yet: one request, then no lookups for 30 minutes (no per-roster retries).
        core.AvatarReply = _ => new HttpResponseMessage(HttpStatusCode.NotFound);
        var missing = await ReadPrivacyRosterAsync(owner, key);
        Check(Avatar(missing, true) is null && Avatar(missing) == CoreRsi && core.AvatarBatches.Count == 4,
            "HTTP 404 leaves only the RSI fallback");
        foreach (var step in new[] { 30, 600, 1169 })
        {
            now = now.AddSeconds(step);
            var quiet = await ReadPrivacyRosterAsync(owner, key);
            Check(Avatar(quiet) == CoreRsi && core.AvatarBatches.Count == 4,
                "A missing route is not retried for 30 minutes");
        }
        now = now.AddSeconds(1);
        core.TargetAvatar = _ => Rsi + "?peer=%39" + Peer.ToString()[1..];
        core.AvatarReply = ids => Avatars(ids, id => id == Owner ? Rsi + "?id=" + Peer : Rsi);
        var retry = await ReadPrivacyRosterAsync(owner, key);
        Check(Avatar(retry) == Rsi && Avatar(retry, true) is null && core.AvatarBatches.Count == 5,
            "Retry succeeds, and raw and escaped roster IDs are removed from either source");
    }

    internal static async Task AvatarVisibility()
    {
        var now = DateTimeOffset.UtcNow;
        using var core = new CoreFixture
        {
            TargetAvatar = _ => CoreRsi, AvatarReply = ids => Avatars(ids, _ => Rsi), CorePairBlocked = true
        };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay, clock: () => now);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        var hidden = await ReadPrivacyRosterAsync(owner, key);
        Check(Avatar(hidden) is null && Avatar(hidden, true) == Rsi && core.AvatarBatches.Single().SequenceEqual([Owner]),
            "A hidden peer is excluded from lookup and fallback");
        core.CorePairBlocked = false;
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == Rsi && core.AvatarBatches[1].SequenceEqual([Peer]),
            "Only the newly visible member is missing");
        owner.Block(Peer);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) is null, "Blocking also hides a cache hit");
        now = now.AddMinutes(5);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) is null && core.AvatarBatches[2].SequenceEqual([Owner]),
            "A locally blocked peer is excluded even after expiry");
        using var limited = new NativeClient(new ScmHttpClient(core), Options(FixtureOrigin, true),
            "owner", "fixture-a", relay, scopes: ["social.space.read", "social.chat.read"]);
        var unavailable = await ReadPrivacyRosterAsync(limited, key);
        Check(Avatar(unavailable, true) == CoreRsi && Avatar(unavailable) is null && core.AvatarBatches.Count == 3,
            "Missing profile.read never sends an avatar request or reveals an unchecked peer");
    }

    internal static async Task AvatarValidation()
    {
        var now = DateTimeOffset.UtcNow;
        using var core = new CoreFixture { TargetAvatar = _ => Custom };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay, clock: () => now);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        var first = $"\"{Owner}\":\"{Rsi}\"";
        var second = $"\"{Peer}\":null";
        string Body(string entries) => "{\"schemaVersion\":1,\"avatars\":{" + entries + "}}";
        foreach (var bad in new[]
        {
            Body(first), Body(first + ",\"1\":null"), Body($"{first},{second},\"1\":null"),
            Body($"{first},{second},{second}"), Body($"{first},\"0{Peer}\":null"), Body($"{first},\"{Peer}\":42"),
            Body($"{first},{second}").Replace("Version\":1", "Version\":2"),
            "{\"extra\":true," + Body($"{first},{second}")[1..],
            "{\"schemaVersion\":1," + Body($"{first},{second}")[1..],
            Body($"{first},{second}") + new string(' ', 65536), "{"
        })
        {
            var count = core.AvatarBatches.Count;
            core.AvatarReply = _ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(bad) };
            var rows = await ReadPrivacyRosterAsync(owner, key);
            Check(Avatar(rows, true) is null && Avatar(rows) is null && core.AvatarBatches.Count == count + 1,
                "Reject the whole malformed response and retry after 30 seconds");
            now = now.AddSeconds(30);
        }
        core.AvatarReply = ids => Avatars(ids, id => id == Owner ? Rsi : Custom);
        var valid = await ReadPrivacyRosterAsync(owner, key);
        Check(Avatar(valid, true) == Rsi && Avatar(valid) is null, "A non-RSI string only drops that entry");
        var calls = core.AvatarBatches.Count;
        now = now.AddMinutes(4);
        await ReadPrivacyRosterAsync(owner, key);
        Check(core.AvatarBatches.Count == calls, "An invalid URL is cached as a successful null");
    }

    internal static async Task AvatarBatches()
    {
        using var core = new CoreFixture { AvatarReply = ids => Avatars(ids, _ => Rsi) };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay);
        var host = owner.Host;
        // Exercise the batching boundary independently of the current 100-person Core GROUP wire limit.
        var members = Enumerable.Range(1, 1001).Select(id =>
            new CoreSpaceMember(id, id == 1, DateTimeOffset.UnixEpoch, "v", null, null, null)).ToArray();
        var visible = members.ToDictionary(member => member.UserId, _ => true);
        Task<IReadOnlyDictionary<long, string?>> Read(CoreSpaceMember[] rows) =>
            host.ReadCoreSpaceAvatarsAsync(host.CurrentContext!, host.Generation, new CoreSpaceRoster(1, rows),
                visible, CancellationToken.None);
        var result = await Read(members);
        Check(result.Count == 1001 && result.Values.All(url => url == Rsi) && core.AvatarBatches.Count == 11 &&
            core.AvatarBatches.Take(10).All(batch => batch.Length == 100) && core.AvatarBatches.Last().Length == 1,
            "Split large rosters into batches of up to 100 without dropping a result");
        await Read([members[0], members[1], members[^1]]);
        Check(core.AvatarBatches.Count == 12 && core.AvatarBatches.Last().SequenceEqual([1L]),
            "The 1001st insertion evicts only the oldest entry");
    }

    internal static async Task AvatarDeadline()
    {
        var now = DateTimeOffset.UtcNow;
        using var core = new CoreFixture { AvatarReply = ids => Avatars(ids, _ => Rsi), TargetAvatar = _ => CoreRsi };
        using var relay = new RelayTrap();
        using var owner = PrivacyClient(core, relay, clock: () => now);
        using var peer = PrivacyClient(core, relay, peer: true);
        var key = await JoinPrivacySpaceAsync(owner, peer);
        var slow = core.AvatarPause = new();
        try
        {
            var rows = await ReadPrivacyRosterAsync(owner, key).WaitAsync(TimeSpan.FromSeconds(4));
            Check(slow.Entered.Task.IsCompleted && Avatar(rows) == CoreRsi, "A stalled request cannot hold up the roster");
        }
        finally { slow.Released.TrySetResult(); }
        now = now.AddSeconds(29);
        Check(Avatar(await ReadPrivacyRosterAsync(owner, key)) == CoreRsi && core.AvatarBatches.Count == 1,
            "The late result cannot overwrite the timeout");
        now = now.AddSeconds(1);
        var pause = core.AvatarPause = new();
        var pending = ReadPrivacyRosterAsync(owner, key);
        try
        {
            await pause.Entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
            owner.Block(Peer);
        }
        finally { pause.Released.TrySetResult(); }
        var current = await pending;
        Check(Avatar(current) is null && Avatar(current, true) == Rsi, "A block while waiting prevents either avatar source");
    }
}
