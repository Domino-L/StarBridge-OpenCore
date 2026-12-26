using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using static StarBridge.HostRuntime.Achievements.ContractBatchStore;

internal static partial class ContractAchievementTests
{
    internal static IEnumerable<(string, Func<Task>)> ContractRecoveryCases()
    {
        foreach (var mode in new[] { "ten failures", "restart", "independent mission", "business rejection",
            "acknowledged", "completion order", "transient status", "earned", "removed evidence" })
            yield return ("gauntlet " + mode, () => Ordering(mode));
        foreach (var mode in new[] { "restart", "long outage", "expiry", "account switch", "generation",
            "unknown owner", "handle mismatch", "corrupt", "privacy", "historical", "split batch" })
            yield return ("contract quarantine " + mode, () => HeldBatch(mode));
        yield return ("contract quarantine event limit", () => Limit(false));
        yield return ("contract quarantine byte limit", () => Limit(true));
        yield return ("gauntlet legacy v1 pending journal", LegacyPending);
    }

    private static async Task LegacyPending()
    {
        var root = Root();
        var store = new ContractAchievementStore(root);
        var first = Stage(1);
        var second = Stage(2, 1);
        var state = new ContractAchievementStore.State([new(second.MissionId, HandleHash, Guid.NewGuid(), Pending: second),
            new(first.MissionId, HandleHash, Guid.NewGuid(), Pending: first)]);
        var owner = ContractAchievementStore.OwnerHash(Owner);
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var integrity = Convert.ToHexString(SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, state }, options)));
        var json = JsonSerializer.Serialize(new { schemaVersion = 1, owner, state, integrity }, options);
        Require(!json.Contains("waitingFor") && !json.Contains("businessRejected"), "v1 omitted defaults");
        var directory = Directory.CreateDirectory(Path.Combine(root, "achievements-contract-v1"));
        File.WriteAllText(Path.Combine(directory.FullName, owner + ".json"), json);
        var cloud = new Cloud { ContractGrants = _ => throw new IOException() };
        using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 1), () => null, _ => { },
            time: new Clock(), startTimer: false, contractStore: store);
        await runtime.TickAsync();
        Require(cloud.Reports == 1 && Read(store).Runs.Single(r => r.Pending == second).WaitingFor == "contract-gauntlet-1",
            "first read reconciles legacy dependency before upload");
    }

    private static async Task Ordering(string mode)
    {
        var root = Root();
        var store = new ContractAchievementStore(root);
        var clock = new Clock();
        var first = Stage(1);
        var second = Stage(2, 1);
        var other = Stage(0, 2);
        Enqueue(store, other, second, first);
        var calls = new List<ContractObservation>();
        var failure = mode == "completion order" ? null : (Exception)new IOException();
        if (mode == "business rejection") failure = new HttpRequestException(null, null, HttpStatusCode.UnprocessableEntity);
        var cloud = new Cloud { ContractGrants = o =>
        {
            calls.Add(o);
            if (o == first && failure != null) throw failure;
            return ["contract-first"];
        }};
        AchievementRuntime Start() => new(new(root), cloud, () => (Owner, 1), () => null, _ => { },
            time: clock, startTimer: false, contractStore: new(root));
        using var runtime = Start();
        await runtime.TickAsync();
        if (mode is "completion order" or "business rejection")
        {
            Require(calls.SequenceEqual([first, second, other]), mode);
            var saved = Read(store).Runs.Single(r => r.MissionId == first.MissionId);
            Require(mode == "completion order" ? saved.Confirmed : saved.BusinessRejected && !saved.Confirmed, mode);
            return;
        }
        Require(calls.SequenceEqual([first, other]), "only related mission deferred");
        Require(Read(store).Runs.Single(r => r.MissionId == second.MissionId).WaitingFor == "contract-gauntlet-1",
            "pending record persists dependency");
        if (mode == "independent mission") return;
        if (mode == "restart")
        {
            runtime.Dispose();
            using var restarted = Start();
            await restarted.TickAsync();
            Require(calls.SequenceEqual([first, other, first]), mode);
            return;
        }
        if (mode == "removed evidence")
        {
            using var lease = store.Open(Owner);
            lease.Save(new(lease.Read().Runs.Where(r => r.MissionId != first.MissionId).ToArray()), () => true);
        }
        if (mode == "earned") cloud.Earned["contract-gauntlet-1"] = first.CompletedAt;
        if (mode == "acknowledged") failure = null;
        if (mode is "ten failures" or "transient status")
        {
            int[] statuses = [401, 408, 429, 500, 503, 401, 408, 429, 502];
            foreach (var status in statuses)
            {
                if (mode == "transient status") failure = new HttpRequestException(null, null, (HttpStatusCode)status);
                clock.Now = clock.Now.AddSeconds(301);
                await runtime.TickAsync(true);
            }
            Require(calls.Count(o => o == first) == 10 && !calls.Contains(second), mode);
            return;
        }
        clock.Now = clock.Now.AddSeconds(4);
        await runtime.TickAsync(true);
        Require(calls.Last() == second && Read(store).Runs.Single(r => r.MissionId == second.MissionId).Confirmed, mode);
    }

    private static async Task HeldBatch(string mode)
    {
        var accept = LocalMissionRecordsTests.Accepted(Mission) + "\n";
        var end = LocalMissionRecordsTests.Ended(Mission, seconds: 120) + "\n";
        using var h = new ReaderHarness(mode == "historical" ? accept + end : "");
        var journal = new List<string>();
        using var capture = IdentityGateJournal.Capture((stage, value) =>
        {
            if (stage == "contract-held") journal.Add(value);
        });
        h.Select();
        h.Expected = null!;
        h.Game.Sample();
        if (mode == "historical")
        {
            h.Expected = "Pilot_A";
            h.Game.Sample();
            Require(h.Queued == 0 && Read(h.Store).Runs.All(r => r.Pending == null), mode);
            return;
        }
        h.Append(mode == "split batch" ? accept : accept + end);
        var path = Directory.GetFiles(h.Store.HeldDirectory, "*.json").Single();
        Require(h.Queued == 0 && Read(h.Store).Runs.All(r => r.Pending == null), "isolated before verification");
        if (mode == "split batch") h.Append(end);
        if (mode == "restart")
        {
            await h.Game.DisposeAsync();
            using var resumed = new GameLogRuntime(new GameLogSettingsStore(h.DirectoryRoot), () => h.Current,
                () => h.Expected, () => new(h.ProcessState, h.Log, h.StartedAt, h.Session), h.Time, false);
            resumed.ConfigureContracts(new(h.DirectoryRoot));
            resumed.ContractQueued += () => h.Queued++;
            resumed.Sample();
            Require(h.Queued == 0 && File.Exists(path), "restart waits for verified handle");
            h.Expected = "Pilot_A";
            resumed.Sample();
            Require(h.Queued == 1 && Pending(h.Store).MissionId == Mission && !File.Exists(path), mode);
            return;
        }
        if (mode == "long outage") h.Time.Now = h.Time.Now.AddMinutes(29);
        if (mode == "expiry") h.Time.Now = h.Time.Now.AddMinutes(30);
        if (mode == "account switch") h.Current = (Owner with { Subject = "synthetic-other" }, 2);
        if (mode == "generation") h.Current = (Owner, 3);
        if (mode == "unknown owner") h.Current = (null, 1);
        if (mode == "corrupt") File.WriteAllText(path, "{");
        if (mode == "privacy")
        {
            var json = File.ReadAllText(path);
            Require(!json.Contains("Pilot_A") && !json.Contains("\"12345\"") && !json.Contains(Owner.Subject), mode);
        }
        h.Expected = mode is "handle mismatch" or "privacy" ? "Other_Pilot" : "Pilot_A";
        h.Game.Sample();
        if (mode == "account switch")
        {
            using var other = h.Store.Open(h.Current.Context!);
            Require(other.Read().Runs.All(r => r.Historical && r.AcceptedAt == null && r.Pending == null && !r.Confirmed), mode);
        }
        h.Expected = "Pilot_A";
        h.Current = (Owner, 1);
        h.Game.Sample();
        Require(!File.Exists(path), "held file cleared " + mode);
        if (mode is "long outage" or "split batch")
            Require(h.Queued == 1 && Pending(h.Store).MissionId == Mission && journal.Count == 0, mode);
        else
        {
            var code = mode switch {
                "expiry" => "expired", "account switch" or "unknown owner" => "owner",
                "generation" or "corrupt" => mode, _ => "handle" };
            Require(h.Queued == 0 && Read(h.Store).Runs.All(r => r.Pending == null) &&
                journal.SequenceEqual(["code=" + code]), mode + " single sanitized reason");
        }
    }

    private static Task Limit(bool bytes)
    {
        var store = new ContractAchievementStore(Root());
        var journal = new List<string>();
        using var capture = IdentityGateJournal.Capture((stage, value) =>
        {
            if (stage == "contract-held") journal.Add(value);
        });
        using var lease = new ContractBatchStore(store).Open(Owner);
        var text = bytes ? new string('x', 8192) : "goal";
        var events = Enumerable.Range(0, bytes ? 300 : 520).Select(i => new Evidence(
            FleetEventType.ContractObjective, Ended.AddSeconds(i), new(Mission, Text: text))).ToArray();
        lease.Save(new(ContractAchievementStore.OwnerHash(Owner), 1, HandleHash, Ended, true, 0, null, events), () => true);
        var saved = lease.Read(1, Ended)!;
        Require(saved.Truncated && !saved.Covered, "missing prefix invalidates ownership coverage");
        var kept = saved.Events;
        Require(kept.Length > 0 && kept.Length < events.Length && (bytes || kept.Length == 512) &&
            kept.SequenceEqual(events[^kept.Length..]) && journal.SequenceEqual(["code=truncated"]) &&
            new FileInfo(Directory.GetFiles(store.HeldDirectory, "*.json").Single()).Length <= MaxBytes,
            "bounded newest suffix with one truncation report");
        return Task.CompletedTask;
    }
}
