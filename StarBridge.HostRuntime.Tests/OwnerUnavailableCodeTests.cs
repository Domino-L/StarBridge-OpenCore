using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Profiles;
using StarBridge.NativeBridge;

internal static class OwnerUnavailableCodeTests
{
    private static readonly BridgeAccountContext Owner = new("test", "owner-codes.invalid", "fixture");
    private const string Pending = "privacy_local.owner_unavailable";
    internal static readonly (string, Func<Task>)[] Cases = [
        (nameof(SettingsStorePreservesOwnerFailure), SettingsStorePreservesOwnerFailure),
        (nameof(GameLogCommandCodes), GameLogCommandCodes),
        (nameof(GameLogSampleCodes), GameLogSampleCodes),
        (nameof(GameLogTransientCodesAndRecovery), GameLogTransientCodesAndRecovery),
        (nameof(GameplayTimeCodes), GameplayTimeCodes),
        (nameof(LocalPrivacyReadAndSaveCodes), LocalPrivacyReadAndSaveCodes),
        (nameof(PublicationBridgeCodes), PublicationBridgeCodes),
        (nameof(StopConsentReadCodes), StopConsentReadCodes),
        (nameof(StopRetryConsentReadCodes), StopRetryConsentReadCodes),
        (nameof(OfficialFleetReadCodes), OfficialFleetReadCodes),
        (nameof(ProfileOwnerChangeDuringRead), ProfileOwnerChangeDuringRead)
    ];

    private static BridgeEnvelope Request(string name, object? body = null, BridgeAccountContext? owner = null) =>
        BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 1, body ?? new { schemaVersion = 1 }, owner ?? Owner);

    private static Task SettingsStorePreservesOwnerFailure()
    {
        using var f = new Fixture();
        var store = new GameLogSettingsStore(f.Root);
        store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
        Throws<LocalPrivacyOwnerUnavailableException>(() => store.Open(Owner));
        store.ResolveOwner = o => o;
        using (var lease = store.Open(Owner))
        {
            var before = lease.Read();
            store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
            Throws<LocalPrivacyOwnerUnavailableException>(() => lease.Read());
            Throws<LocalPrivacyOwnerUnavailableException>(() => lease.Save(before, before, () => true));
            store.ResolveOwner = o => o with { Subject = "changed-fixture" };
            Throws<LocalPrivacyOwnerUnavailableException>(() => lease.Read());
            store.ResolveOwner = o => o;
            // Real exclusive file lock failure must remain IO, never ownerPending.
            Throws<IOException>(() => store.Open(Owner));
        }
        return Task.CompletedTask;
    }

    private static GameLogRuntime GameLog(GameLogSettingsStore store, Func<GameplayContinuity>? continuity = null) =>
        new(store, () => (Owner, 1), () => null, () => new("notRunning"), startTimer: false,
            locator: new GameLogLocator(() => []), continuity: continuity);

    private static Task GameLogCommandCodes()
    {
        using var f = new Fixture();
        var journal = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((_, value) => journal.Add(value));
        var store = new GameLogSettingsStore(f.Root) {
            ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException()
        };
        using var runtime = GameLog(store);
        Code(runtime.Dispatch(Request("gameLog.read")).Response, "gameLog.ownerPending");
        Check(Field<string>(runtime, "_error") == "ownerPending", "Command keeps pending reason");
        Check(journal.Contains("code=owner-pending") && !journal.Any(v => v.Contains("storage")), "Owner command journal is pending, not storage");
        store.ResolveOwner = o => o;
        using (var competing = store.Open(Owner))
            Code(runtime.Dispatch(Request("gameLog.read")).Response, "gameLog.storage");
        Check(runtime.Dispatch(Request("gameLog.read")).Response.Error is null, "Command recovers after owner/IO return");
        return Task.CompletedTask;
    }

    private static Task GameLogSampleCodes()
    {
        using var f = new Fixture();
        var journal = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((_, value) => journal.Add(value));
        var store = new GameLogSettingsStore(f.Root) {
            ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException()
        };
        using var runtime = GameLog(store);
        runtime.Sample();
        Check(Field<string>(runtime, "_error") == "ownerPending", "Sample reports pending owner");
        Check(journal.Contains("code=owner-pending") && !journal.Any(v => v.Contains("storage")), "Owner sample journal is pending, not storage");
        store.ResolveOwner = o => o;
        using (var competing = store.Open(Owner))
        {
            runtime.Sample();
            Check(Field<string>(runtime, "_error") == "storage", "Sample retains disk failure");
        }
        runtime.Sample();
        Check(Field<string?>(runtime, "_error") is null, "Sample recovers automatically");
        return Task.CompletedTask;
    }

    private static Task GameLogTransientCodesAndRecovery()
    {
        using var f = new Fixture();
        var available = false;
        var store = new GameLogSettingsStore(f.Root);
        using var runtime = GameLog(store, () => new(Owner, 1, available, "not-observed"));
        Code(runtime.Dispatch(Request("gameLog.read")).Response, "gameLog.ownerPending");
        Check(Field<string>(runtime, "_error") == "ownerPending", "Continuity reports pending owner");
        runtime.Sample();
        Check(Field<string>(runtime, "_error") == "ownerPending", "Continuity sample reports pending owner");
        available = true;
        using (var competing = store.Open(Owner))
            Code(runtime.Dispatch(Request("gameLog.read")).Response, "gameLog.storage");
        Check(runtime.Dispatch(Request("gameLog.read")).Response.Error is null, "Continuity recovers without retry command");
        return Task.CompletedTask;
    }

    private static Task GameplayTimeCodes()
    {
        foreach (var pending in new[] { true, false })
        {
            using var f = new Fixture();
            var store = new GameplayTimeStore(f.Root);
            using var competing = pending ? null : store.Open(Owner);
            if (pending) store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
            using var runtime = new GameplayTimeRuntime(store, () => (Owner, 1), startTimer: false);
            var response = runtime.Dispatch(Request("gameplayTime.read")).Response;
            Check(response.Error is null, "Gameplay keeps the existing response shape");
            Check(response.Payload.GetProperty("error").GetString() ==
                (pending ? "gameplay.ownerPending" : "gameplay.storage_unavailable"), "Gameplay failure code");
        }
        return Task.CompletedTask;
    }

    private static Task LocalPrivacyReadAndSaveCodes()
    {
        using var f = new Fixture();
        var store = f.PrivacyStore();
        var dispatcher = new LocalPrivacyDispatcher(store, () => (Owner, 1));
        var read = Request("privacy.localRead");
        var save = Request("privacy.localSave", new { schemaVersion = 1, expectedRevision = 1,
            operationId = Guid.NewGuid().ToString("N"), settings = LocalPrivacySettings.EditorDefaults });
        store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
        Code(dispatcher.Dispatch(read).Response, Pending);
        Code(dispatcher.Dispatch(save).Response, Pending);
        store.ResolveOwner = o => o;
        using (var blocked = new FileStream(f.PrivacyFile + ".lock", FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Code(dispatcher.Dispatch(save).Response, "privacy_local.write_failed");
        File.WriteAllBytes(f.PrivacyFile, []); // A real invalid-length disk read throws IOException.
        Code(dispatcher.Dispatch(read).Response, "privacy_local.read_failed");
        Code(dispatcher.Dispatch(save).Response, "privacy_local.read_failed");
        return Task.CompletedTask;
    }

    private static async Task PublicationBridgeCodes()
    {
        foreach (var name in new[] { "privacy.applyPublication", "privacy.stopPublication", "privacy.publicationStatus" })
        foreach (var pending in new[] { true, false })
        {
            using var f = new Fixture();
            var host = new LocalAccountTestHost();
            var owner = host.CurrentContext!;
            var store = f.PrivacyStore(owner);
            using var runtime = new AccountBridgeRuntime(host, privacy: store, backgroundTime: new FrozenTime());
            if (pending) store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
            else File.WriteAllBytes(f.PrivacyFile, []);
            var response = (await runtime.DispatchAsync(Request(name,
                name == "privacy.applyPublication" ? new { schemaVersion = 1, expectedRevision = 1 } : null, owner))).Response;
            Code(response, pending ? Pending : "privacy_local.read_failed");
            Check(host.NetworkCalls == 0, "Publication failure does not use a remote host");
        }
    }

    // Each StopAsync catch must keep its own mapping: initial consent read and
    // consent persistence after a speculative clear failed on a fresh lane.
    private static Task StopConsentReadCodes() => StopConsentCodes(afterClear: false);
    private static Task StopRetryConsentReadCodes() => StopConsentCodes(afterClear: true);
    private static async Task StopConsentCodes(bool afterClear)
    {
        foreach (var pending in new[] { true, false })
        {
            using var f = new Fixture();
            var store = f.PrivacyStore();
            var input = new PrivacyPublicationInput(Owner, 1, "Fixture", true, null, GameLogSessionSnapshot.Empty);
            var clears = 0;
            void FailRead()
            {
                if (pending) store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
                else File.WriteAllBytes(f.PrivacyFile, []);
            }
            using var publication = new PrivacyPublication(store, () => input, (_, _, _) => {
                clears++;
                FailRead();
                throw new IOException("Synthetic clear failure");
            }, startTimer: false);
            if (!afterClear) FailRead();
            Check(!await publication.StopAsync(default, explicitRequest: true), "Stop remains unsuccessful");
            Check(publication.Status.ErrorCode == (pending ? Pending : "privacy_local.read_failed"), "Stop preserves reason");
            Check(clears == (afterClear ? 1 : 0), "Correct StopAsync catch exercised");
        }
    }

    private static async Task OfficialFleetReadCodes()
    {
        using var f = new Fixture();
        var store = f.PrivacyStore();
        var bridge = new OfficialFleetRealtimePrivacyBridge(store, () => (Owner, 1),
            (_, _, _) => throw new InvalidOperationException("Unexpected remote read"), () => true);
        store.ResolveOwner = _ => throw new LocalPrivacyOwnerUnavailableException();
        Code((await bridge.DispatchAsync(Request("privacy.officialFleetRead"), default)).Response, Pending);
        store.ResolveOwner = o => o;
        File.WriteAllBytes(f.PrivacyFile, []);
        Code((await bridge.DispatchAsync(Request("privacy.officialFleetRead"), default)).Response, "privacy_local.read_failed");
    }

    private static Task ProfileOwnerChangeDuringRead()
    {
        foreach (var saved in new[] { true, false })
        foreach (var changedOwner in new[] { true, false })
        {
            using var f = new Fixture();
            var store = new LocalPersonalProfileStore(f.Root);
            if (saved) store.Save(Owner, 0, Guid.NewGuid().ToString("N"),
                new("Fixture", "", 0, "none", [], null), () => true);
            var calls = 0;
            store.ResolveOwner = o => ++calls == 1 ? o : changedOwner
                ? o with { Subject = "changed-fixture" } : throw new LocalPrivacyOwnerUnavailableException();
            ProfileCode(() => store.Read(Owner), "profile_local.account_changed");
            store.ResolveOwner = o => o;
            if (saved)
            {
                File.WriteAllBytes(Directory.GetFiles(Path.Combine(f.Root, "personal-profile-local-v1"), "*.json").Single(), []);
                ProfileCode(() => store.Read(Owner), "profile_local.read_failed");
            }
            else
            {
                File.WriteAllText(Path.Combine(f.Root, "personal-profile-local-v1"), "disk blocker");
                ProfileCode(() => store.Read(Owner), "profile_local.read_failed");
            }
        }
        return Task.CompletedTask;
    }

    private static T Field<T>(object target, string name) =>
        (T)target.GetType().GetField(name, BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(target)!;
    private static void Code(BridgeEnvelope response, string expected) =>
        Check(response.Error?.Code == expected, "Expected " + expected + "; got " + response.Error?.Code);
    private static void ProfileCode(Action action, string expected)
    {
        try { action(); }
        catch (LocalProfileException e) when (e.Code == expected) { return; }
        throw new InvalidOperationException("Expected " + expected);
    }
    private static void Throws<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidOperationException("Expected " + typeof(T).Name);
    }
    private static void Check(bool condition, string message)
    { if (!condition) throw new InvalidOperationException(message); }

    private sealed class Fixture : IDisposable
    {
        internal string Root { get; } = Directory.CreateTempSubdirectory("sb-owner-codes-").FullName;
        internal string PrivacyFile => Directory.GetFiles(Path.Combine(Root, "privacy-local-v1"), "*.json").Single();
        internal LocalPrivacyStore PrivacyStore(BridgeAccountContext? owner = null)
        {
            var store = new LocalPrivacyStore(Root);
            store.Save(owner ?? Owner, 0, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults, () => true);
            return store;
        }
        public void Dispose() => Directory.Delete(Root, true);
    }

    private sealed class FrozenTime : TimeProvider
    {
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period) => new Timer();
        private sealed class Timer : ITimer
        {
            public bool Change(TimeSpan dueTime, TimeSpan period) => true;
            public void Dispose() { }
            public ValueTask DisposeAsync() => ValueTask.CompletedTask;
        }
    }
}
