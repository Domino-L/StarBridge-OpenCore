using StarBridge.HostRuntime.Friends;

/// Hong Kong friend-identity results are kept two minutes per account scope:
/// one call per friend in that time, new friends at once, failures never kept,
/// hidden results kept but replaced whole, and emptied by another account,
/// sign-out or an account change.
internal static class FriendIdentityCacheTests
{
    private static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }

    private sealed class Clock : TimeProvider
    {
        internal long Seconds;
        public override long TimestampFrequency => 1;
        public override long GetTimestamp() => Seconds;
    }

    private static FriendView Identity(string id, string gameId) =>
        new("Callsign " + id, gameId, "friend", null, DateTimeOffset.UnixEpoch) { AccountId = id };

    internal static async Task Run()
    {
        var clock = new Clock();
        var cache = new FriendIdentityCache(clock);
        var calls = new Dictionary<string, int>();
        var gameIds = new Dictionary<string, string> { ["a"] = "Shown_A", ["b"] = "" };
        var fail = false;
        Task<FriendView> Read(string id, CancellationToken token)
        {
            calls[id] = calls.GetValueOrDefault(id) + 1;
            if (fail) throw new HttpRequestException("down");
            return Task.FromResult(Identity(id, gameIds[id]));
        }
        Task<FriendView> Get(string id, string scope = "owner-1:3") => cache.ReadAsync(scope, id, Read, default);

        Check((await Get("a")).GameId == "Shown_A" && calls["a"] == 1, "the first read asks Hong Kong");
        for (var i = 0; i < 11; i++) { clock.Seconds += 10; await Get("a"); }
        Check(calls["a"] == 1, "a 10-second refresh asks once in two minutes");
        Check((await Get("b")).GameId == "" && calls["b"] == 1, "a new friend is read at once; a hidden answer is kept");
        clock.Seconds += 10;
        await Get("b");
        Check(calls["b"] == 1, "the hidden answer is served from the cache too");

        gameIds["a"] = "";
        clock.Seconds += 20;
        var hidden = await Get("a");
        Check(calls["a"] == 2 && hidden.GameId == "", "after two minutes the entry is dropped whole and the hidden field is gone");

        fail = true;
        clock.Seconds += 121;
        try { await Get("a"); throw new Exception("expected the outage"); }
        catch (HttpRequestException) { }
        fail = false;
        await Get("a");
        Check(calls["a"] == 4, "a failed read is never kept; the next read asks again");

        await Get("a", "owner-2:4");
        Check(calls["a"] == 5, "another account never sees this account's answers");
        await Get("a");
        Check(calls["a"] == 6, "switching accounts empties the cache; switching back reads again");

        cache.Clear();
        await Get("a");
        Check(calls["a"] == 7, "sign-out and account changes empty the cache");

        var gate = new TaskCompletionSource<FriendView>();
        clock.Seconds += 121;
        var pending = cache.ReadAsync("owner-1:3", "a", (_, _) => gate.Task, default);
        cache.Clear();
        gate.SetResult(Identity("a", "Old_A"));
        Check((await pending).GameId == "Old_A", "the in-flight caller still gets its answer");
        await Get("a");
        Check(calls["a"] == 8, "an answer that finished after a clear is not kept");

        var other = await cache.ReadAsync("owner-1:3", "c", (_, _) => Task.FromResult(Identity("not-c", "")), default);
        await Get("a");
        Check(calls["a"] == 8 && other.AccountId == "not-c", "a mismatched answer is passed on but never stored");
        gameIds["c"] = "";
        await Get("c");
        Check(calls.GetValueOrDefault("c") == 1, "the mismatched answer left nothing for that friend");
    }
}
