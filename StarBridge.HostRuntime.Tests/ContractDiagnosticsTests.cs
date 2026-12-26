using System.Reflection;
using StarBridge.Core.Achievements;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class ContractAchievementTests
{
    internal static async Task Diagnostics()
    {
        ChannelDiagnostics();
        SkipDiagnostics();
        await FailedReadDiagnostics();
    }

    private const BindingFlags DiagnosticFlags = BindingFlags.Instance | BindingFlags.NonPublic;

    private static void ChannelDiagnostics()
    {
        using var h = new ReaderHarness();
        var type = typeof(GameLogRuntime);
        var events = (List<(FleetEvent, bool)>)type.GetField("_contractEvents", DiagnosticFlags)!.GetValue(h.Game)!;
        var evidence = new FleetEvent(FleetEventType.ContractAccepted, "LocalPlayer", Contract: new(Mission));
        foreach (var channel in new[] { "PTU", "LIVE" })
        {
            var drops = new List<string>();
            using var capture = IdentityGateJournal.Capture((stage, value) =>
            {
                if (stage == "gamelog-contract-drop") drops.Add(value);
            });
            type.GetField("_settings", DiagnosticFlags)!.SetValue(h.Game, new GameLogSettings(Channel: channel));
            type.GetMethod("AddContractEvidence", DiagnosticFlags)!.Invoke(h.Game, [evidence, true]);
            if (channel == "PTU") Require(events.Count == 0 && drops is ["code=channel"], "channel dropped");
            else Require(events.Count == 1 && drops.Count == 0, "live evidence retained");
        }
    }

    private static void SkipDiagnostics()
    {
        var session = new GameLogSessionTracker();
        var skips = new List<string>();
        using var capture = IdentityGateJournal.Capture((stage, value) =>
        {
            if (stage == "gamelog-contract-skip") skips.Add(value);
        });
        var forwarded = 0;
        session.ContractEvidence += (_, live) => { if (live) forwarded++; };
        var emit = typeof(GameLogSessionTracker).GetMethod("EmitContractEvidence", DiagnosticFlags)!;
        void Send(FleetEventType type, bool live) =>
            emit.Invoke(session, [new FleetEvent(type, "Pilot_A", Contract: new(Mission)), live]);

        FleetEventType[] types = [FleetEventType.ContractAccepted, FleetEventType.ContractObjective,
            FleetEventType.ContractShared, FleetEventType.ContractPlayerJoined, FleetEventType.ContractEnded];
        foreach (var type in types) Send(type, false);
        Require(skips.Count == 0, "history is silent");
        foreach (var type in types)
        {
            Send(type, true);
            Send(type, true);
        }
        Require(forwarded == 0 && skips.SequenceEqual(types.Select(type =>
            $"server=unknown handle=missing event={type}")), "missing identity diagnostics deduplicate");
        typeof(GameLogSessionTracker).GetField("_localHandle", DiagnosticFlags)!.SetValue(session, "Pilot_A");
        Send(FleetEventType.ContractAccepted, true);
        Require(forwarded == 1 && skips.Count == types.Length, "matched evidence forwarded");
    }

    private sealed class FailedRead : IAchievementRemote
    {
        internal int Reads;
        internal readonly Cloud Uploads = new();
        public Task<ContractAchievementReceipt> ObserveContractAsync(BridgeAccountContext owner, long generation,
            ContractObservation observation, CancellationToken token) =>
            Uploads.ObserveContractAsync(owner, generation, observation, token);
        public Task<AchievementSnapshot> ReadAchievementsAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        {
            Reads++;
            throw new HttpRequestException("synthetic");
        }

        public Task<SquadLeaderboard> ReadSquadLeaderboardAsync(BridgeAccountContext owner, long generation, CancellationToken token,
            SwiftTrack track = SwiftTrack.Tsg) => throw new NotSupportedException();
        public Task<AchievementReceipt> ObserveFirstEntryAsync(BridgeAccountContext owner, long generation,
            FirstEntryObservation observation, CancellationToken token) => throw new NotSupportedException();
    }

    private static async Task FailedReadDiagnostics()
    {
        var root = Root();
        var store = new ContractAchievementStore(root);
        var cloud = new FailedRead();
        var clock = new Clock();
        var journal = new List<string>();
        using var capture = IdentityGateJournal.Capture((stage, value) =>
        {
            if (stage is "achievement-read" or "contract-upload") journal.Add($"{stage} {value}");
        });
        using var runtime = new AchievementRuntime(new(root), cloud, () => (Owner, 1), () => null, _ => { },
            time: clock, startTimer: false, contractStore: store);
        await runtime.TickAsync();
        const string failure = "achievement-read code=HttpRequestException";
        Require(cloud.Reads == 1 && journal is [failure], "failed overview logged without a spurious upload");
        Enqueue(store, Stage(0));
        clock.Now = clock.Now.AddSeconds(2);
        await runtime.TickAsync();
        var run = Read(store).Runs.Single();
        Require(cloud.Reads == 2 && cloud.Uploads.Reports == 1 && run.Confirmed && run.Pending is null &&
            journal is [failure, "contract-upload code=ok"], "failed overview still allows a logged contract acknowledgement");
        clock.Now = clock.Now.AddSeconds(3);
        await runtime.TickAsync();
        Require(cloud.Reads == 2 && journal.Count == 2, "no retry or duplicate diagnostics during backoff");
        clock.Now = clock.Now.AddSeconds(1);
        await runtime.TickAsync();
        Require(cloud.Reads == 3 && cloud.Uploads.Reports == 1 && journal is [failure, "contract-upload code=ok"],
            "same failure deduplicated on retry without resending the confirmed contract");
    }
}
