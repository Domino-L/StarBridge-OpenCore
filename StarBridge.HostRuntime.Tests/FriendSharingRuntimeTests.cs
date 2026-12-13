using StarBridge.Core.Friends;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static class FriendSharingRuntimeTests
{
    internal sealed class Remote : IFriendSharingRemote
    {
        internal FriendSharingRemoteSnapshot Saved = new(1, 1, Guid.NewGuid().ToString("N"), DateTimeOffset.UtcNow, FriendSharedFields.All);
        internal List<string> Calls = [];
        internal bool FailPublish, FailStop, FailRead, RejectStaleRevision, BridgeConflict;
        internal Action? OnRead;
        internal Action? OnStop;
        internal int Reads;
        internal List<long> Sequences = [];
        internal List<FriendSharingSource> Sources = [];
        internal string? StartedSession;
        internal List<string?> WithdrawnSessions = [];
        internal TaskCompletionSource? PublishEntered, PublishRelease;
        public Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext owner, long generation, CancellationToken token)
        {
            Reads++;
            OnRead?.Invoke();
            return FailRead ? Task.FromException<FriendSharingRemoteSnapshot>(new HttpRequestException()) : Task.FromResult(Saved);
        }
        public Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext owner, long generation, long revision, string operation,
            FriendSharedFields fields, CancellationToken token) => Task.FromResult(Saved = new(1, revision + 1, operation, DateTimeOffset.UtcNow, fields));
        public Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision, string? session, long sequence, FriendSharingSource? source, CancellationToken token)
        {
            Calls.Add(action);
            if (action is "stop" or "offline")
            {
                WithdrawnSessions.Add(session);
                OnStop?.Invoke();
                token.ThrowIfCancellationRequested();
            }
            if (action == "publish" && RejectStaleRevision && revision != Saved.Revision)
                throw BridgeConflict ? new AccountBridgeHostException("events.conflict") :
                    new HttpRequestException("revision changed", null, System.Net.HttpStatusCode.Conflict);
            if (action == "publish") { Sequences.Add(sequence); Sources.Add(source!); }
            if (action == "publish" && PublishRelease is { } release) {
                PublishRelease = null;
                PublishEntered?.TrySetResult();
                return Delayed();
                async Task<string> Delayed() { await release.Task; return session!; }
            }
            if (action == "publish" && FailPublish || (action is "stop" or "offline") && FailStop) throw new HttpRequestException();
            if (action == "start") return Task.FromResult(StartedSession = Guid.NewGuid().ToString("N"));
            return Task.FromResult(session!);
        }
    }
    internal static async Task Run()
    {
        await VerifyReducedReads();
        await VerifyTransportContinuity();
        await VerifyPendingRefresh();
        var remote = new Remote();
        var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        var allowed = false;
        var visibility = PlayerPresenceVisibilityMode.Online;
        using var runtime = new FriendSharingRuntime(remote, () => input, () => allowed, () => visibility, false);
        var diagnostics = new List<(string Action, string Outcome)>();
        runtime.Diagnostic = (action, outcome) => diagnostics.Add((action, outcome));
        await runtime.TickAsync();
        Check(remote.Calls.Count == 0, "saved all-on fields do not publish without global consent");
        allowed = true;
        await runtime.TickAsync();
        Check(remote.Calls.SequenceEqual(new[] { "start", "publish" }) && runtime.State == "active", "actual publication delegates reached");
        Check(diagnostics.Contains(("read", "succeeded")) && diagnostics.Contains(("start", "succeeded")) &&
            diagnostics.Contains(("publish", "succeeded")), "publication lifecycle exposes stages without identity data");
        runtime.Pause();
        try
        {
            await runtime.StopAsync(default);
            var stoppedCount = remote.Calls.Count;
            await runtime.TickAsync();
            Check(remote.Calls.Count == stoppedCount, "paused stop cannot republish before consent is stored");
            allowed = false;
        }
        finally { runtime.Resume(); }
        await runtime.TickAsync();
        Check(runtime.State == "inactive", "durable global stop remains inactive after resume");
        allowed = true;
        await runtime.TickAsync();
        remote.FailPublish = true; remote.FailStop = true;
        await runtime.TickAsync();
        visibility = PlayerPresenceVisibilityMode.Invisible;
        await runtime.TickAsync();
        var count = remote.Calls.Count;
        await runtime.TickAsync();
        Check(remote.Calls.Skip(count).SequenceEqual(new[] { "offline" }) && runtime.State == "unconfirmed", "uncertain offline withdrawal blocks publishing");
        Check(diagnostics.Contains(("publish", "transportFailed")) && diagnostics.Contains(("offline", "transportFailed")),
            "failed publish and failed retirement remain distinguishable");
        remote.FailPublish = remote.FailStop = false;
        visibility = PlayerPresenceVisibilityMode.Online;
        await runtime.TickAsync();
        Check(runtime.State == "active", "recovers without manual apply");
        visibility = PlayerPresenceVisibilityMode.Invisible;
        await runtime.TickAsync();
        Check(remote.Calls[^1] == "offline" && runtime.State == "inactive", "invisible withdraws immediately");
        visibility = PlayerPresenceVisibilityMode.Online;
        await runtime.TickAsync();
        await runtime.SaveAsync(input.Owner, input.Generation, 1, Guid.NewGuid().ToString("N"), FriendSharedFields.None, default);
        await runtime.TickAsync();
        Check(runtime.State == "inactive", "saved off remains off");
        using var cancelled = new CancellationTokenSource(); cancelled.Cancel();
        try { await runtime.SaveAsync(input.Owner, input.Generation, 2, Guid.NewGuid().ToString("N"), FriendSharedFields.All, cancelled.Token); }
        catch (OperationCanceledException) { }
        await runtime.SaveAsync(input.Owner, input.Generation, 2, Guid.NewGuid().ToString("N"), FriendSharedFields.All, default);
        await runtime.TickAsync();
        Check(runtime.State == "active", "cancelled save does not leave pause stuck");
        runtime.Diagnostic = (_, _) => throw new IOException("synthetic diagnostic failure");
        await runtime.TickAsync();
        Check(runtime.State == "active" && remote.Calls[^1] == "publish", "diagnostic failure cannot interrupt publication");
        await runtime.StopAsync(default, shutdown: true);
        count = remote.Calls.Count;
        await runtime.TickAsync();
        Check(remote.Calls.Count == count, "shutdown cannot restart");
        VerifyJournal();
    }
    internal static async Task VerifyVisibilityStops()
    {
        await VerifyStop(PlayerPresenceVisibilityMode.Invisible, "offline");
        await VerifyStop(PlayerPresenceVisibilityMode.Offline, "offline");
        await VerifyStop(PlayerPresenceVisibilityMode.Online, "stop", paused: true);
        await VerifyStop(PlayerPresenceVisibilityMode.Online, "stop", allowed: false);
        await VerifyStop(PlayerPresenceVisibilityMode.Invisible, "offline", paused: true, allowed: false);
        await VerifyStop((PlayerPresenceVisibilityMode)int.MaxValue, "offline");
        await VerifyStop(PlayerPresenceVisibilityMode.Online, "offline", failVisibility: true);

        static async Task VerifyStop(PlayerPresenceVisibilityMode mode, string action,
            bool paused = false, bool allowed = true, bool failVisibility = false)
        {
            var remote = new Remote();
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1,
                "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var visibility = PlayerPresenceVisibilityMode.Online;
            var canShare = true;
            var throwOnRead = false;
            using var runtime = new FriendSharingRuntime(remote, () => input, () => canShare,
                () => throwOnRead ? throw new InvalidOperationException("Unreadable visibility") : visibility, false);
            await runtime.TickAsync();
            Check(remote.Calls.SequenceEqual(new[] { "start", "publish" }), "fixture must begin publishing");

            visibility = mode;
            canShare = allowed;
            throwOnRead = failVisibility;
            if (paused) runtime.Pause();
            await runtime.TickAsync();
            Check(remote.Calls.Skip(2).SequenceEqual(new[] { action }) && runtime.State == "inactive",
                $"expected {action} for {mode}, paused={paused}, allowed={allowed}, unreadable={failVisibility}");

            if (mode == PlayerPresenceVisibilityMode.Invisible && !paused && allowed)
            {
                visibility = PlayerPresenceVisibilityMode.Online;
                await runtime.TickAsync();
                Check(remote.Calls.Skip(3).SequenceEqual(new[] { "start", "publish" }) &&
                    remote.Sequences.SequenceEqual(new long[] { 1, 1 }) && runtime.State == "active",
                    "returning online starts a fresh session and publishes on the next tick");
            }
        }
    }

    internal static async Task VerifyExceptionalPublishWithdrawal()
    {
        foreach (var superseded in new[] { false, true })
        foreach (var failWithdrawal in new[] { false, true })
        {
            var remote = new Remote();
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1,
                "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var visibility = PlayerPresenceVisibilityMode.Online;
            using var runtime = new FriendSharingRuntime(remote, () => input, () => true, () => visibility, false);
            await runtime.TickAsync();
            var session = remote.StartedSession;

            remote.PublishEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            remote.PublishRelease = release;
            remote.FailStop = failWithdrawal;
            var pending = runtime.TickAsync();
            await remote.PublishEntered.Task.WaitAsync(TimeSpan.FromSeconds(2));
            visibility = PlayerPresenceVisibilityMode.Invisible;
            release.SetException(superseded ? new GamePublicationSupersededException() : new HttpRequestException());
            await pending.WaitAsync(TimeSpan.FromSeconds(2));
            Check(remote.Calls.Skip(2).SequenceEqual(new[] { "publish", "offline" }) &&
                session is not null && remote.WithdrawnSessions.SequenceEqual(new[] { session }),
                $"publish error withdraws in the same tick (superseded={superseded}, failWithdrawal={failWithdrawal})");

            remote.FailStop = false;
            visibility = PlayerPresenceVisibilityMode.Online;
            await runtime.TickAsync();
            var expected = failWithdrawal ? new[] { "offline", "start", "publish" } : new[] { "start", "publish" };
            Check(remote.Calls.Skip(4).SequenceEqual(expected) &&
                remote.WithdrawnSessions.All(id => id == session) && remote.StartedSession != session &&
                remote.Sequences[^1] == 1 && runtime.State == "active",
                "failed withdrawal retries offline even after visibility returns, then publishes with a fresh session");
        }
    }

    internal static async Task VerifyStopGrace()
    {
        await Verify(10, switchAccount: false, switchGeneration: false, expectOffline: true);
        await Verify(25, switchAccount: false, switchGeneration: false, expectOffline: false);
        await Verify(10, switchAccount: true, switchGeneration: false, expectOffline: false);
        await Verify(10, switchAccount: false, switchGeneration: true, expectOffline: false);

        static async Task Verify(int seconds, bool switchAccount, bool switchGeneration, bool expectOffline)
        {
            var remote = new Remote();
            var clock = new ManualTimeProvider();
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1,
                "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var visibility = PlayerPresenceVisibilityMode.Online;
            using var runtime = new FriendSharingRuntime(remote, () => input, () => true, () => visibility, false, clock);
            await runtime.TickAsync();
            var session = remote.StartedSession;
            runtime.Pause();
            await runtime.TickAsync();
            Check(remote.Calls.SequenceEqual(new[] { "start", "publish", "stop" }) &&
                session is not null && remote.WithdrawnSessions.SequenceEqual(new[] { session }),
                "visible pause stops the active session");

            clock.Advance(TimeSpan.FromSeconds(seconds));
            if (switchAccount) input = input with { Owner = new("test", "legacy", "different-fixture") };
            if (switchGeneration) input = input with { Generation = 2 };
            visibility = PlayerPresenceVisibilityMode.Invisible;
            await runtime.TickAsync();
            await runtime.TickAsync();
            Check(remote.Calls.Skip(3).SequenceEqual(expectOffline ? new[] { "offline" } : Array.Empty<string>()) &&
                remote.WithdrawnSessions.All(id => id == session) && runtime.State == "inactive",
                $"retired session withdrawal after {seconds}s, changed account={switchAccount}, changed generation={switchGeneration}");
        }
    }

    internal static async Task VerifyExplicitVisibilityStops()
    {
        foreach (var save in new[] { false, true })
        {
            var remote = new Remote();
            var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1,
                "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var visibility = PlayerPresenceVisibilityMode.Online;
            using var runtime = new FriendSharingRuntime(remote, () => input, () => true, () => visibility, false);
            await runtime.TickAsync();
            var actions = new List<string>();
            runtime.Diagnostic = (action, outcome) => { if (outcome == "started") actions.Add(action); };
            visibility = PlayerPresenceVisibilityMode.Invisible;
            if (save)
                await runtime.SaveAsync(input.Owner, input.Generation, 1, Guid.NewGuid().ToString("N"), FriendSharedFields.None, default);
            else
                Check(await runtime.StopAsync(default), "explicit stop completes");
            Check(actions.SequenceEqual(save ? new[] { "save", "offline" } : new[] { "offline" }) &&
                remote.Calls.Skip(2).SequenceEqual(new[] { "offline" }),
                "explicit stop and closing a saved policy both send offline in invisible mode");
        }
    }

    internal static async Task NarrowSettingsWhenStopIsCancelled()
    {
        var remote = new Remote();
        var input = new PrivacyPublicationInput(new("test", "legacy", "synthetic"), 1,
            "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new FriendSharingRuntime(remote, () => input, () => true,
            () => PlayerPresenceVisibilityMode.Online, false);
        await runtime.TickAsync();
        Check(runtime.State == "active", "The fixture must have a session to stop.");
        using var cancellation = new CancellationTokenSource();
        remote.OnStop = cancellation.Cancel;
        var retained = FriendSharedFields.All & ~FriendSharedFields.Ship;
        try
        {
            await runtime.SaveAsync(input.Owner, input.Generation, 1, Guid.NewGuid().ToString("N"), retained, cancellation.Token);
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }

        Check(cancellation.IsCancellationRequested && remote.Saved.Revision == 2 && remote.Saved.Fields == retained,
            "Cancelling stop must leave the Ship field removed.");
    }

    private static async Task VerifyPendingRefresh()
    {
        var remote = new Remote {
            PublishEntered = new(TaskCreationOptions.RunContinuationsAsynchronously),
            PublishRelease = new(TaskCreationOptions.RunContinuationsAsynchronously)
        };
        var release = remote.PublishRelease;
        var input = new PrivacyPublicationInput(new("test", "legacy", "pending"), 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new FriendSharingRuntime(remote, () => input, () => true,
            () => PlayerPresenceVisibilityMode.Online, false);
        var first = runtime.TickAsync();
        await remote.PublishEntered.Task.WaitAsync(TimeSpan.FromSeconds(2));
        input = input with { GameVersion = "LIVE" };
        await runtime.TickAsync(); await runtime.TickAsync(); await runtime.TickAsync();
        release.SetResult();
        await first.WaitAsync(TimeSpan.FromSeconds(2));
        Check(remote.Sources.Count == 2 && remote.Sources[^1].Presence == "InGame",
            "busy publication must coalesce and immediately drain the latest state instead of waiting another heartbeat");
    }
    private static async Task VerifyTransportContinuity()
    {
        var remote = new Remote();
        var clock = new ManualTimeProvider();
        var input = new PrivacyPublicationInput(new("test", "legacy", "continuity"), 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        var visibility = PlayerPresenceVisibilityMode.Online;
        using var runtime = new FriendSharingRuntime(remote, () => input, () => true, () => visibility, false, clock);
        await runtime.TickAsync();
        remote.FailPublish = true;
        await runtime.TickAsync();
        Check(!remote.Calls.Any(action => action is "stop" or "offline"), "transport failure must not author an explicit offline withdrawal");
        remote.FailPublish = false;
        remote.FailRead = true;
        clock.Advance(TimeSpan.FromMinutes(5));
        await runtime.TickAsync();
        Check(remote.Reads == 2 && remote.Calls.Count(c => c == "publish") == 3 &&
            !remote.Calls.Any(action => action is "stop" or "offline") && runtime.State == "active",
            "transient policy refresh failure keeps publishing under the server-checked revision");
        clock.Advance(TimeSpan.FromSeconds(16));
        await runtime.TickAsync();
        Check(remote.Reads == 3 && remote.Calls.Count(c => c == "publish") == 4,
            "repeated transient policy reads cannot let an authorized source lease expire");
        remote.FailRead = false;
        clock.Advance(TimeSpan.FromSeconds(16));
        input = input with { GameVersion = "LIVE" };
        await runtime.TickAsync();
        Check(remote.Reads == 4 && remote.Calls.Count(c => c == "start") == 1 &&
            remote.Sequences.SequenceEqual(new long[] { 1, 2, 3, 4, 5 }), "recovery rechecks permission and sends a fresh sequence, never replaying");
        Check(remote.Sources[^1].Presence == "InGame" && remote.Sources[0].Presence == "AppOnline",
            "recovery samples current gameplay rather than resending the failed payload");
        remote.Saved = remote.Saved with { Revision = 2 };
        remote.RejectStaleRevision = true;
        remote.FailRead = true;
        clock.Advance(TimeSpan.FromSeconds(16));
        await runtime.TickAsync();
        Check(remote.Calls[^1] == "stop" && runtime.State == "unconfirmed",
            "server revision rejection retires a cached policy instead of bypassing revocation");
        var retiredCalls = remote.Calls.Count;
        visibility = PlayerPresenceVisibilityMode.Invisible;
        await runtime.TickAsync();
        Check(remote.Calls.Skip(retiredCalls).SequenceEqual(new[] { "offline" }) &&
            remote.WithdrawnSessions.TakeLast(2).All(id => id == remote.StartedSession) && runtime.State == "inactive",
            "invisibility during stop grace immediately withdraws the retired session");
        Check(!FriendSharingPublication.IsTransient(new AccountBridgeHostException("events.forbidden"), default) &&
            !FriendSharingPublication.IsTransient(new System.Text.Json.JsonException(), default) &&
            !FriendSharingPublication.IsTransient(new HttpRequestException("fixture", null, System.Net.HttpStatusCode.Unauthorized), default),
            "permission rejection and invalid responses are never softened to transport continuity");
    }
    private static async Task VerifyReducedReads()
    {
        var remote = new Remote();
        var clock = new ManualTimeProvider();
        var input = new PrivacyPublicationInput(new("test", "legacy", "polling"), 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
        using var runtime = new FriendSharingRuntime(remote, () => input, () => true,
            () => PlayerPresenceVisibilityMode.Online, false, clock);
        for (var tick = 0; tick < 720; tick++) {
            if (tick > 0) clock.Advance(TimeSpan.FromSeconds(5));
            await runtime.TickAsync();
        }
        Check(remote.Reads == 12 && remote.Calls.Count(c => c == "publish") == 720,
            "one online hour reads settings twelve times and still checks/publishes every five seconds");
        input = input with { Generation = 2 };
        await runtime.TickAsync();
        Check(remote.Reads == 13, "new generation immediately discards cached settings");
        input = input with { Owner = new("test", "legacy", "other") };
        await runtime.TickAsync();
        Check(remote.Reads == 14, "another account immediately reads its own settings");
        input = input with { IdentityConfirmed = false };
        var publishes = remote.Calls.Count(c => c == "publish");
        await runtime.TickAsync();
        Check(remote.Calls.Count(c => c == "publish") == publishes,
            "a cached revision cannot bypass the current identity gate");

        foreach (var bridgeConflict in new[] { false, true }) {
            var policy = new Remote { RejectStaleRevision = true, BridgeConflict = bridgeConflict };
            var current = input with { IdentityConfirmed = true };
            using var conflictRuntime = new FriendSharingRuntime(policy, () => current, () => true,
                () => PlayerPresenceVisibilityMode.Online, false, clock);
            await conflictRuntime.TickAsync();
            policy.Saved = policy.Saved with { Revision = 2, Fields = FriendSharedFields.None };
            await conflictRuntime.TickAsync();
            Check(policy.Reads == 2 && policy.Calls[^1] == "stop" && conflictRuntime.State == "unconfirmed",
                "revision rejection immediately retires and rereads without retrying a publication");
            await conflictRuntime.TickAsync();
            Check(policy.Reads == 2 && policy.Calls.Count(c => c == "publish") == 2 && conflictRuntime.State == "inactive",
                "fresh remote revocation stays off without waiting five minutes");
        }

        var failing = new Remote { RejectStaleRevision = true };
        input = input with { IdentityConfirmed = true };
        using var recovery = new FriendSharingRuntime(failing, () => input, () => true,
            () => PlayerPresenceVisibilityMode.Online, false, clock);
        await recovery.TickAsync();
        failing.Saved = failing.Saved with { Revision = 2 };
        failing.FailRead = true;
        await recovery.TickAsync();
        Check(failing.Reads == 2, "rejected revision triggers a read even inside its five-minute window");
        await recovery.TickAsync();
        Check(failing.Reads == 3 && failing.Calls.Count(c => c == "publish") == 2,
            "failed conflict read leaves no cached policy available to publish");
        failing.FailRead = false;
        failing.OnRead = () => input = input with { Generation = 3 };
        await recovery.TickAsync();
        Check(failing.Calls.Count(c => c == "publish") == 2,
            "generation change during recovery cannot install the old owner's result");
        failing.OnRead = null;
        await recovery.TickAsync();
        Check(failing.Reads == 5 && recovery.State == "active", "new generation immediately reads before resuming");
    }

    private sealed class ManualTimeProvider : TimeProvider
    {
        private DateTimeOffset _now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => _now;
        internal void Advance(TimeSpan amount) => _now += amount;
    }
    private static void VerifyJournal()
    {
        var root = Directory.CreateTempSubdirectory("friend-sharing-journal-test-").FullName;
        try {
            var journal = new FriendSharingJournal(root);
            var path = Path.Combine(root, "friend-sharing-diagnostics.log");
            journal.Record("private-handle", "succeeded");
            journal.Record("publish", "exception containing a private token");
            Check(!File.Exists(path), "diagnostic whitelist rejects arbitrary text before writing");
            journal.Record("publish", "transportFailed");
            var line = File.ReadAllText(path);
            Check(line.Contains("action=publish outcome=transportFailed") && !line.Contains("private"), "journal stores only fixed lifecycle codes");
            File.WriteAllText(path, new string('x', 128 * 1024));
            journal.Record("stop", "succeeded");
            Check(new FileInfo(path).Length < 512 && File.ReadAllText(path).Contains("action=stop"), "journal remains bounded");
        } finally { Directory.Delete(root, true); }
    }
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
}
