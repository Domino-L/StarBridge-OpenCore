using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static class SquadLeaderboardTests
{
    private const string Command = "achievements.leaderboard.squad.read";
    private const string Solo = "achievements.leaderboard.read";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly BridgeAccountContext Owner = new("fixture", "scm", "synthetic-squad");

    private static JsonNode Load(string path)
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent)
        {
            var file = Path.Combine(dir.FullName, path);
            if (File.Exists(file)) return JsonNode.Parse(File.ReadAllText(file))!;
        }
        throw new FileNotFoundException(path);
    }

    private static JsonNode Sample() => Load("shared/test-fixtures/squad-leaderboard-sample.json");
    private static SquadLeaderboard Parse(JsonNode value) => value.Deserialize<SquadLeaderboard>(Json)!;
    private static void Check(bool ok)
    {
        if (!ok) throw new InvalidOperationException("Squad assertion failed.");
    }

    internal static async Task Run()
    {
        // The public source leaves the sample out; the runner then reports a skip.
        RestrictedSamples.ReadFile(Path.Combine(HostTestSource.Root, "shared", "test-fixtures",
            "squad-leaderboard-sample.json"), "squad-leaderboard-sample.json");
        var cases = new List<(string Name, Func<Task> Run)>();
        void Reject(string name, Action<JsonNode> change) => cases.Add((name, () =>
        {
            var json = Sample();
            change(json);
            try { Parse(json).Validate(SwiftTrack.Tsg); }
            catch (Exception e) when (e is InvalidDataException or JsonException) { return Task.CompletedTask; }
            throw new InvalidOperationException("Invalid squad accepted.");
        }));
        cases.Add(("sample and empty contract", () =>
        {
            var sample = Parse(Sample());
            foreach (var track in Enum.GetValues<SwiftTrack>()) sample.Validate(track);
            Check(sample.Entries.Length == 3 && sample.Entries[1].Members[2].Left);
            var contract = Load("contracts/achievements/squad-leaderboard.json");
            Check(contract["command"]!.GetValue<string>() == Command);
            Parse(contract["response"]!["squad"]!).Validate(SwiftTrack.Tsg);
            return Task.CompletedTask;
        }));
        Reject("unsorted time", x => x["entries"]![2]!["bestMs"] = 490000);
        Reject("unsorted tie", x => x["entries"]![0]!["achievedOn"] = "2026-11-03");
        Reject("rank gap", x => x["entries"]![1]!["rank"] = 4);
        Reject("track minimum", x => x["entries"]![0]!["bestMs"] = 299999);
        Reject("leader first", x => x["entries"]![0]!["members"]![0]!["role"] = "member");
        Reject("unclaimed handle", x => x["entries"]![1]!["members"]![1]!["handle"] = "Vega-12");
        Reject("anonymous avatar", x => x["entries"]![0]!["members"]![0]!["avatar"] = "avatar");
        Reject("invalid public handle", x => x["entries"]![0]!["members"]![1]!["handle"] = "bad name");
        Reject("member count", x => x["entries"]![1]!["memberCount"] = 2);
        Reject("hidden count", x => x["entries"]![2]!["memberCount"] = 4);
        Reject("missing unclaimed flag", x => x["entries"]![1]!["hasUnclaimed"] = false);
        Reject("impossible unclaimed flag", x => x["entries"]![0]!["hasUnclaimed"] = true);
        Reject("private member field", x => x["entries"]![0]!["members"]![0]!["geid"] = null);
        Reject("private entry field", x => x["entries"]![0]!["achievedAt"] = null);
        Reject("private root field", x => x["missionId"] = null);
        Reject("private me field", x => x["me"]!["mac"] = null);
        Reject("rank without consent", x => x["me"]!["optedIn"] = false);
        Reject("rank without time", x => x["me"]!["bestMs"] = null);
        cases.Add(("advertised account route", () =>
        {
            Check(StarBridge.HostRuntime.AccountBridgeRuntime.AdvertisedCapabilities.Contains(Command));
            Check(FlutterRequestRoutingTests.Owner(Command) == "_account");
            return Task.CompletedTask;
        }));
        cases.Add(("empty bridge response", async () =>
        {
            var contract = Load("contracts/achievements/squad-leaderboard.json");
            using var f = new Fixture { Board = Parse(contract["response"]!["squad"]!) };
            var result = (await f.Read()).Payload;
            Check(result.GetProperty("supported").GetBoolean());
            var squad = result.GetProperty("squad");
            Check(squad.GetProperty("entries").GetArrayLength() == 0);
            squad.Deserialize<SquadLeaderboard>(Json)!.Validate(SwiftTrack.Tsg);
        }));
        cases.Add(("bridge response", Response));
        cases.Add(("404 shared hour", Unsupported));
        cases.Add(("429 shared window", Limited));
        cases.Add(("late account change", Changed));
        cases.Add(("strict request", Invalid));
        cases.Add(("invalid remote data", Malformed));
        int failed = 0;
        foreach (var test in cases)
        {
            try { await test.Run(); Console.WriteLine("PASS SQUAD " + test.Name); }
            catch (Exception e) { failed++; Console.WriteLine($"FAIL SQUAD {test.Name} {e.GetType().Name}"); }
        }
        Console.WriteLine($"SUMMARY SQUAD passed={cases.Count - failed} failed={failed}");
        Check(failed == 0);
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class Fixture : IAchievementRemote, IDisposable
    {
        internal readonly Clock Clock = new();
        private readonly AchievementRuntime _runtime;
        internal long Generation = 1;
        internal int Reads;
        internal SwiftTrack Track;
        internal Exception? Failure;
        internal TaskCompletionSource<SquadLeaderboard>? Pending;
        internal SquadLeaderboard Board = Parse(Sample());

        internal Fixture() => _runtime = new(new(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"))),
            this, () => (Owner, Generation), () => null, _ => { }, Clock, startTimer: false);
        public void Dispose() => _runtime.Dispose();

        internal async Task<BridgeEnvelope> Read(object? payload = null, string name = Command)
        {
            var request = BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), Generation,
                payload ?? new { schemaVersion = 1 }, Owner);
            return (await _runtime.DispatchAsync(request, default)).Response;
        }

        public Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation,
            CancellationToken token, SwiftTrack track = SwiftTrack.Tsg)
        {
            Reads++;
            Track = track;
            if (Failure != null) throw Failure;
            return Pending?.Task.WaitAsync(token) ?? Task.FromResult(Board);
        }

        public Task<TsgSwiftLeaderboard> ReadLeaderboardAsync(BridgeAccountContext owner, long generation,
            CancellationToken token, SwiftTrack track = SwiftTrack.Tsg)
        {
            Reads++;
            throw Failure ?? new NotSupportedException();
        }

        public Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation,
            CancellationToken token) => throw new NotSupportedException();
        public Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation,
            FirstEntryObservation observation, CancellationToken token) => throw new NotSupportedException();
    }

    private static async Task Response()
    {
        using var f = new Fixture();
        var result = (await f.Read()).Payload;
        Check(f.Track == SwiftTrack.Tsg && result.EnumerateObject().Count() == 3 &&
            result.GetProperty("schemaVersion").GetInt32() == 1 && result.GetProperty("supported").GetBoolean());
        var squad = result.GetProperty("squad");
        squad.Deserialize<SquadLeaderboard>(Json)!.Validate(SwiftTrack.Tsg);
        Check(squad.GetProperty("entries")[1].GetProperty("members")[2].GetProperty("left").GetBoolean());
        Check(!squad.GetProperty("entries")[0].GetProperty("members")[0].TryGetProperty("handle", out _));
        Check((await f.Read(new { schemaVersion = 1, board = "orison-swift" })).Error == null &&
            f.Track == SwiftTrack.Orison);
    }

    private static async Task Unsupported()
    {
        using var f = new Fixture { Failure = new HttpRequestException(null, null, HttpStatusCode.NotFound) };
        Check(!(await f.Read()).Payload.GetProperty("supported").GetBoolean());
        f.Failure = null;
        f.Clock.Now = f.Clock.Now.AddSeconds(3599);
        Check(!(await f.Read()).Payload.GetProperty("supported").GetBoolean());
        Check(!(await f.Read(name: Solo)).Payload.GetProperty("supported").GetBoolean() && f.Reads == 1);
        f.Clock.Now = f.Clock.Now.AddSeconds(1);
        Check((await f.Read()).Payload.GetProperty("supported").GetBoolean() && f.Reads == 2);
    }

    private static async Task Limited()
    {
        using var f = new Fixture { Failure = new ScmApiRateLimitException("rate", TimeSpan.FromSeconds(90)) };
        const string code = "achievements.leaderboard.rate_limited";
        Check((await f.Read(name: Solo)).Error?.Code == code);
        f.Failure = null;
        f.Clock.Now = f.Clock.Now.AddSeconds(89);
        Check((await f.Read()).Error?.Code == code && f.Reads == 1);
        Check((await f.Read(new { schemaVersion = 1, board = "hyperion-swift" })).Error == null && f.Reads == 2);
        f.Clock.Now = f.Clock.Now.AddSeconds(1);
        Check((await f.Read()).Error == null && f.Reads == 3);
    }

    private static async Task Changed()
    {
        using var f = new Fixture { Pending = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        var pending = f.Read();
        Check(f.Reads == 1);
        f.Generation++;
        f.Pending.SetResult(f.Board);
        Check((await pending).Error?.Code == "achievements.account_changed");
    }

    private static async Task Invalid()
    {
        using var f = new Fixture();
        foreach (var payload in new object[] { new { schemaVersion = 1, extra = true },
            new { schemaVersion = 1, board = "unknown" }, new { schemaVersion = 1, claimPrompt = true },
            new { schemaVersion = 1, track = "tsg-swift" }, new { schemaVersion = 2 } })
            Check((await f.Read(payload)).Error?.Code == "achievements.invalid_request");
        Check(f.Reads == 0);
    }

    private static async Task Malformed()
    {
        using var f = new Fixture();
        f.Board = f.Board with { SchemaVersion = 2 };
        Check((await f.Read()).Error?.Code == "achievements.leaderboard.unavailable");
    }
}
