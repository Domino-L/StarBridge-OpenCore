using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.LegacyRelay;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

internal static class ReloginOwnerTests
{
    internal static Task Run() => FirstUseBusinessOwnerTests.RunReloginOwner();
}

// Reuse the actual OAuth, S2 reader, Native installation and first-use fixtures.
// No partner transport, real account or captured log is used by these cases.
internal static partial class FirstUseBusinessOwnerTests
{
    internal static async Task RunReloginOwner()
    {
        await Case("CX0742 CompletedDeviceLogoutThenLoginReleasesBusiness", CompletedDeviceLogoutThenLoginReleasesBusiness);
        await Case("CX0742 TransientOwnerReadRecoversHandoff", TransientOwnerReadRecoversHandoff);
        await Case("CX0742 ExhaustedOwnerRetriesStopUntilNextGameplayRequest", ExhaustedOwnerRetriesStopUntilNextGameplayRequest);
        await Case("CX0742 ExplicitOwnerDenialDoesNotRetry", ExplicitOwnerDenialDoesNotRetry);
        await Case("CX0742 NewDeviceKeepsCandidateDormant", NewDeviceKeepsCandidateDormant);
        await Case("CX0742 InstalledOwnerDemandRecoversNativeSlot", InstalledOwnerDemandRecoversNativeSlot);
        await Case("CX0742 CancelledOwnerBackoffStops", CancelledOwnerBackoffStops);
        await Case("CX0742 DiagnosticLogRotatesAtLimit", DiagnosticLogRotatesAtLimit);
        await Case("CX0742 JoinedOwnerReadSurvivesStarterCancellation", JoinedOwnerReadSurvivesStarterCancellation);
        await Case("CX0742 NonretryableOwnerFailureCoolsDown", NonretryableOwnerFailureCoolsDown);
        await Case("CX0742 FailedHandoffNamesReasonAndStage", FailedHandoffNamesReasonAndStage);
        await Case("CX0742 RequestAfterAbandonedReadStartsAgain", RequestAfterAbandonedReadStartsAgain);
        await Case("CX0742 StaleOwnerReadAfterSessionSwapRecoversOnDemand", StaleOwnerReadAfterSessionSwapRecoversOnDemand);
        await Case("CX0742 ReloginWithoutGuideBindingRecordsByAccountIdentity", () => ReloginWithoutGuideBindingRecordsByAccountIdentity(false));
        await Case("CX0742 CancelledThenReloginWithoutGuideBindingRecordsByAccountIdentity", () => ReloginWithoutGuideBindingRecordsByAccountIdentity(true));
        await Case("CX0742 BackgroundOwnerRetryNeverStops", BackgroundOwnerRetryNeverStops);
        await Case("CX0742 UnreachableOwnerKeepsSignInForRetry", UnreachableOwnerKeepsSignInForRetry);
        await Case("CX0742 ChangedAccountIdentityAsksForRestart", ChangedAccountIdentityAsksForRestart);
        await Case("CX0742 ColdOrphanedExitSignsInAgain", ColdOrphanedExitSignsInAgain);
        await Case("CX0742 ColdFinishRepeatsAfterCrash", ColdFinishRepeatsAfterCrash);
        await Case("CX0742 OrdinarySignInIgnoresColdFinish", OrdinarySignInIgnoresColdFinish);
        await Case("CX0742 FirstUseIgnoresColdFinish", FirstUseIgnoresColdFinish);
    }

    // Review P2 on d52c5d3a3: while an abandoned read is still exiting, a new
    // request must not join it (it would inherit cancellation); it starts its own.
    private static async Task RequestAfterAbandonedReadStartsAgain()
    {
        using var f = new ReloginOrdinary();
        var hold = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Coordinator.Hold = hold.Task;
        f.Coordinator.IgnoreCancellation = true;
        using var only = new CancellationTokenSource();
        var abandoned = f.Gameplay(only.Token);
        await CelebrationTestClock.Until(() => Volatile.Read(ref f.Coordinator.Reads) == 1);
        only.Cancel();
        var flightField = typeof(ScmAccountBridgeHost).GetField("_ownerEnsure",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
        await CelebrationTestClock.Until(() => flightField.GetValue(f.Host) is null);
        // A gameplay demand returns on its own cancellation; only gate holders
        // (the handoff, see first-use CancelledRead) wait for the physical exit.
        f.Coordinator.Hold = null;
        f.Coordinator.IgnoreCancellation = false;
        var next = f.Gameplay();
        hold.SetResult();
        try { await Finish(abandoned); } catch (OperationCanceledException) { }
        // The fresh flight may first meet the exiting physical read; it then retries once.
        if (!next.IsCompleted && Volatile.Read(ref f.Coordinator.Reads) < 2) await AdvanceOwnerRetry(f.Clock, 2);
        var result = await Finish(next);
        Check(result.Response.Error?.Code != "bridge.cancelled", "A new request must not inherit the abandoned read's cancellation.");
        GameplayAvailable(result);
        Check(f.Coordinator.Reads == 2, "The new request reads again instead of joining the cancelled read.");
    }

    // A tester's auth log ended at "sign-in completed" with no trace of the
    // handoff that failed after it. The refusal reason and stage are now logged.
    private static async Task FailedHandoffNamesReasonAndStage()
    {
        using var f = new Fixture();
        var clock = new CelebrationTestClock();
        ReloginReader(f, new ReloginCoordinator { DeniedHttp = true }, clock);
        await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var lines = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name is "handoff-owner" or "online-install") lock (lines) lines.Add(name + " " + value); });
        var result = await Finish(native.InstallConfirmedOnlineAsync(f.Original.Store.Read().Revision, _ => { }));
        Check(result.State != "online", "A denied owner read cannot install the online runtime.");
        lock (lines)
            Check(lines.Contains("handoff-owner refused reason=owner-unconfirmed") &&
                lines.Any(line => line.StartsWith("online-install failed stage=prepareAccount kind=rejected ")),
                "The failed handoff must name its reason and stage: " + string.Join(" | ", lines));
    }

    // Review P1: the shared read must not run on the first caller's token.
    private static async Task JoinedOwnerReadSurvivesStarterCancellation()
    {
        using var f = new ReloginOrdinary();
        var hold = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Coordinator.Hold = hold.Task;
        using var starter = new CancellationTokenSource();
        var first = f.Gameplay(starter.Token);
        await CelebrationTestClock.Until(() => Volatile.Read(ref f.Coordinator.Reads) == 1);
        var joined = f.Gameplay();
        var flightField = typeof(ScmAccountBridgeHost).GetField("_ownerEnsure",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
        int Waiters() => flightField.GetValue(f.Host) is { } flight
            ? (int)flight.GetType().GetField("Waiters", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.GetValue(flight)! : 0;
        await CelebrationTestClock.Until(() => Waiters() == 2);
        starter.Cancel();
        try { await Finish(first); } catch (OperationCanceledException) { }
        hold.SetResult();
        GameplayAvailable(await Finish(joined));
        Check(f.Coordinator.Reads == 1, "The joined demand shares the one read and keeps it after the starter leaves.");
    }

    // Review P2-1: a final (non-retryable) failure also cools the 3 s demand poll.
    private static async Task NonretryableOwnerFailureCoolsDown()
    {
        using var f = new ReloginOrdinary();
        f.Coordinator.DeniedHttp = true;
        await Finish(f.Gameplay());
        await Finish(f.Gameplay());
        Check(f.Coordinator.Reads == 1, "A final failure must not be re-read by the next poll within the cooldown.");
        f.Coordinator.DeniedHttp = false;
        f.Clock.Advance(TimeSpan.FromMinutes(2));
        GameplayAvailable(await Finish(f.Gameplay()));
        Check(f.Coordinator.Reads == 2, "After the cooldown the next demand reads again and recovers.");
    }

    // scm-auth-diagnostics.log reached 104 MB on a tester's machine: at the
    // limit the log moves to .1 (one generation only) and starts again.
    private static Task DiagnosticLogRotatesAtLimit()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-log-rotation-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var path = Path.Combine(root, "diagnostics.log");
            StarBridge.HostRuntime.Support.DiagnosticLogRotation.MakeRoom(path, 16);
            if (File.Exists(path + ".1")) throw new InvalidOperationException("Missing log must not rotate.");
            File.WriteAllText(path, "0123456789");
            StarBridge.HostRuntime.Support.DiagnosticLogRotation.MakeRoom(path, 16);
            if (!File.Exists(path) || File.Exists(path + ".1")) throw new InvalidOperationException("Below the limit the log stays.");
            File.WriteAllText(path, "first-generation-lines");
            File.WriteAllText(path + ".1", "older");
            StarBridge.HostRuntime.Support.DiagnosticLogRotation.MakeRoom(path, 16);
            if (File.Exists(path) || File.ReadAllText(path + ".1") != "first-generation-lines")
                throw new InvalidOperationException("At the limit the log replaces the single .1 generation.");
            if (Directory.GetFiles(root).Length != 1) throw new InvalidOperationException("Only one older generation is kept.");
            File.WriteAllText(path, "held-by-another-process");
            using (new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite))
                StarBridge.HostRuntime.Support.DiagnosticLogRotation.MakeRoom(path, 16); // must not throw
            if (File.ReadAllText(path) != "held-by-another-process" || File.ReadAllText(path + ".1") != "first-generation-lines")
                throw new InvalidOperationException("A held log stays in place and keeps the previous .1.");
        }
        finally { Directory.Delete(root, recursive: true); }
        return Task.CompletedTask;
    }

    private sealed class ReloginCoordinator : IAccountCompatibilityCoordinator
    {
        internal int Reads, FailuresRemaining;
        internal bool PermanentFailure, ExplicitDenial, Nonretryable, TransportFailure, DeniedHttp;
        internal Task? Hold;
        internal bool IgnoreCancellation;
        public async Task<AccountBridgeCompatibilityProjection> ReadAsync(ScmOAuthSession session, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            Interlocked.Increment(ref Reads);
            if (Hold is { } hold) await (IgnoreCancellation ? hold : hold.WaitAsync(token)).ConfigureAwait(false);
            if (DeniedHttp) throw new HttpRequestException("Synthetic denial", null, System.Net.HttpStatusCode.Forbidden);
            if (Nonretryable) throw new AccountBridgeHostException("synthetic.denied", false);
            if (PermanentFailure || FailuresRemaining-- > 0)
            {
                if (TransportFailure) throw new HttpRequestException("Synthetic transport failure");
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CompatibilityReadUnavailable, true);
            }
            return ExplicitDenial
                ? new AccountBridgeCompatibilityProjection("unknown", "unavailable", false, false, [], null)
                : new AccountBridgeCompatibilityProjection("unlinked", "notApplicable", false, false, [], null);
        }
        public Task<AccountBridgeCompatibilityProjection> LinkExistingAsync(ScmOAuthSession session,
            LegacyIdentityLinkPasswordCredential? credential, CancellationToken token) => throw new InvalidOperationException("Unexpected link");
        public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(ScmOAuthSession session,
            CancellationToken token) => throw new InvalidOperationException("Unexpected provision");
    }

    private static void ReloginReader(Fixture f, ReloginCoordinator coordinator, CelebrationTestClock clock)
    {
        f.Original.Compatibility = new(coordinator, new Relay());
        f.Original.DataOwnerTime = clock;
        f.Original.Clock.AllowTimers = true;
    }

    private static async Task AdvanceOwnerRetry(CelebrationTestClock clock, int seconds)
    {
        var delay = TimeSpan.FromSeconds(seconds);
        await CelebrationTestClock.Until(() => clock.Waiting(delay));
        clock.Advance(delay);
    }

    private static BridgeEnvelope GameplayRequest(AccountBridgeRuntime owner, ScmAccountBridgeHost host) =>
        BridgeEnvelope.Request("gameplayTime.read", Id(), owner.Generation, new { schemaVersion = 1 }, host.CurrentContext);

    private static void GameplayAvailable(BridgeDispatchBatch result)
    {
        Check(result.Response.Status == BridgeResponseStatuses.Ok && result.Response.Error is null,
            "Gameplay must serve the installed owner instead of refusing no-owner.");
        Check(!result.Response.Payload.TryGetProperty("error", out var error) ||
            error.ValueKind == System.Text.Json.JsonValueKind.Null || error.GetString() == "gameplay.account_changed",
            "Recovered owner must not retain a gameplay storage error.");
    }

    private static async Task CompletedDeviceLogoutThenLoginReleasesBusiness()
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        var root = f.Original.Local.Root;
        var local = new LocalFirstUseStore(root).Read();
        new FirstUseCompletionStore(root).Save(null, Id(), "local", local.ActiveProfileId,
            local.SelectedSourceKey, () => true);
        await f.Original.Prepare(); // The initially signed-in root actually signs out in this process.
        var account = f.Original.Local.Runtime;
        var mode = f.Original.Mode;
        var source = new LocalFirstUseStore(root).Read().Sources.Single();
        Directory.CreateDirectory(Path.GetDirectoryName(source.LogPath)!);
        File.WriteAllText(source.LogPath, "");
        using var application = new StarBridge.HostRuntime.Settings.ApplicationPreferencesBridgeDispatcher(
            new StarBridge.HostRuntime.Settings.ApplicationPreferencesStore(root),
            new LocalDeviceSetupReaderTests.Startup(), () => mode.ControlGeneration);
        using var overlay = new StarBridge.HostRuntime.Overlay.OverlayBridgeDispatcher(
            new StarBridge.HostRuntime.Overlay.OverlaySettingsStore(root),
            new StarBridge.HostRuntime.Overlay.OverlayWorkspaceStore(root), () => mode.ControlGeneration,
            () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.Native());
        using var notices = new StarBridge.HostRuntime.Notifications.NotificationSettingsBridgeDispatcher(root, () => mode.ControlGeneration);
        using var reminder = new StarBridge.HostRuntime.Reminders.ContinuousPlayReminderRuntime(root,
            () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.ReminderSink());
        account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
        await using var native = new NativeAccountRuntimeBinding(account);
        var configurations = 0;
        using var guide = new FirstUseBridgeDispatcher(root, account, native,
            new FirstUseStartupReader(root, () => new("fresh", "0.7.4.1")), new ProductNoPicker(), owner =>
            {
                Check(owner.TryConfigureAccountBusiness(_ => configurations++), "Typed handoff must admit Native configuration.");
            }, () => "en");
        var observed = false;
        var released = 0;
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        {
            if (name == "owner-observe" && value == "code=ok") observed = true;
            if (name == "business-release") released++;
        });
        async Task<BridgeDispatchBatch> Account(string name, BridgeAccountContext? context = null) =>
            await guide.DispatchLocalAccountAsync(BridgeEnvelope.Request(name, Id(), mode.ControlGeneration,
                new { schemaVersion = 1 }, context), default);
        for (var signIn = 0; signIn < 2; signIn++)
        {
            Check((await Account("account.login")).Response.Status == BridgeResponseStatuses.Ok,
                "Sign-in must complete the original business and Native handoff.");
            Check(!f.Original.Host!.BusinessStartupDeferred && observed && mode.Current.State == "online",
                "Completed device relogin must release the effective business startup gate.");
            var owner = f.Original.Candidate!;
            Check(owner.TryConfigureAccountBusiness(_ => throw new InvalidOperationException("Duplicate configuration")),
                "Completed handoff must recognize its already configured business graph.");
            GameplayAvailable(await native.DispatchAsync(GameplayRequest(owner, f.Original.Host)));
            if (signIn == 0)
                Check((await Account("account.logout", f.Original.Host.CurrentContext)).Response.Status == BridgeResponseStatuses.Ok &&
                    mode.Current.State == "local", "Logout must actually retire the original installation.");
        }
        Check(configurations == 2 && released == 2, "Each distinct login configures and releases exactly once.");
    }

    private static async Task TransientOwnerReadRecoversHandoff()
    {
        foreach (var transportFailure in new[] { false, true })
        {
            using var f = new Fixture();
            var clock = new CelebrationTestClock();
            var coordinator = new ReloginCoordinator { FailuresRemaining = 1, TransportFailure = transportFailure };
            ReloginReader(f, coordinator, clock);
            await f.Start();
            await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
            var observed = false;
            var retries = 0;
            using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
            {
                if (name == "owner-observe" && value == "code=ok") observed = true;
                if (name == "owner-ensure" && value == "retry=1") retries++;
            });
            var install = native.InstallConfirmedOnlineAsync(f.Original.Store.Read().Revision,
                owner => Check(owner.TryConfigureAccountBusiness(_ => { }), "Handoff configuration refused."));
            await AdvanceOwnerRetry(clock, 2);
            Check((await Finish(install)).State == "online" && coordinator.Reads == 2 && retries == 1 && observed &&
                !f.Original.Host!.BusinessStartupDeferred, "The second ownership read must complete and release handoff.");
            GameplayAvailable(await native.DispatchAsync(GameplayRequest(f.Original.Candidate!, f.Original.Host!)));
            Check(clock.NextDelay() is null, "A successful retry must dispose its one-shot delay.");
        }
    }

    private sealed class ReloginOrdinary : IDisposable
    {
        internal readonly LocalAccountStopTests.Fixture Local = new();
        internal readonly CelebrationTestClock Clock = new();
        internal readonly ReloginCoordinator Coordinator = new();
        internal readonly ScmAccountBridgeHost Host;
        internal readonly AccountBridgeRuntime Runtime;
        internal ReloginOrdinary()
        {
            Host = new(Local.OAuth, new ScmProfileCacheStore(Local.Root), "synthetic", () => null,
                initialSession: Local.Session, compatibilityReader: new(Coordinator, new Relay())) { LocalDataOwnerClock = Clock };
            Runtime = new(Host, gameplayTime: new StarBridge.HostRuntime.Presence.GameplayTimeStore(Local.Root),
                backgroundTime: new FirstUseOnlineReturnTests.Clock { AllowTimers = true });
        }
        internal Task<BridgeDispatchBatch> Gameplay(CancellationToken token = default) =>
            Runtime.DispatchAsync(GameplayRequest(Runtime, Host), token).AsTask();
        public void Dispose() { Runtime.Dispose(); Host.Dispose(); Local.Dispose(); }
    }

    private static async Task ExhaustedOwnerRetriesStopUntilNextGameplayRequest()
    {
        using var f = new ReloginOrdinary();
        f.Coordinator.PermanentFailure = true;
        var retries = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name == "owner-ensure" && value.StartsWith("retry=")) lock (retries) retries.Add(value); });
        var first = f.Gameplay();
        var joined = f.Gameplay();
        foreach (var delay in new[] { 2, 5, 15 }) await AdvanceOwnerRetry(f.Clock, delay);
        await Finish(Task.WhenAll(first, joined));
        Check(f.Coordinator.Reads == 4 && retries.SequenceEqual(new[] { "retry=1", "retry=2", "retry=3" }) &&
            f.Clock.NextDelay() is null, "Concurrent demands share exactly three retries, then leave no active delay.");
        var background = (Task)typeof(ScmAccountBridgeHost).GetMethod("EnsureLocalDataOwnerAsync",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .Invoke(f.Host, new object[] { CancellationToken.None, false, false, false })!;
        await Finish(background);
        f.Clock.Advance(TimeSpan.FromHours(1));
        Check(f.Coordinator.Reads == 4 && f.Clock.NextDelay() is null, "No permanent polling may follow exhaustion.");
        f.Coordinator.PermanentFailure = false;
        GameplayAvailable(await Finish(f.Gameplay()));
        Check(f.Coordinator.Reads == 5, "The next gameplay demand must trigger a new ensure and recover.");
    }

    private static async Task ExplicitOwnerDenialDoesNotRetry()
    {
        foreach (var kind in new[] { "projection", "host", "http" })
        {
            using var f = new ReloginOrdinary();
            f.Coordinator.ExplicitDenial = true;
            f.Coordinator.Nonretryable = kind == "host";
            f.Coordinator.DeniedHttp = kind == "http";
            await Finish(f.Gameplay());
            Check(f.Coordinator.Reads == 1 && f.Clock.NextDelay() is null, "Explicit denial must not schedule retries.");
            try { f.Host.ResolveLocalDataOwner(f.Host.CurrentContext!); }
            catch (StarBridge.HostRuntime.Privacy.LocalPrivacyOwnerUnavailableException) { continue; }
            throw new InvalidOperationException("Explicit denial must not fabricate a storage owner.");
        }
    }

    private static async Task NewDeviceKeepsCandidateDormant()
    {
        using var f = new Fixture();
        await f.Start();
        Check(new FirstUseCompletionStore(f.Original.Local.Root).Read() is null &&
            f.Original.Candidate!.IsFirstUseOnlineCandidateFor(f.Original.Intent!) &&
            f.Original.Host!.BusinessStartupDeferred && f.Original.Host.GameplayTimeContext is null &&
            !f.Original.Candidate.TryConfigureAccountBusiness(_ => throw new InvalidOperationException()) &&
            f.Original.Clock.Timers == 0, "A genuinely unfinished setup must retain the dormant candidate and identity handoff.");
    }

    private static async Task InstalledOwnerDemandRecoversNativeSlot()
    {
        using var f = new Fixture();
        var clock = new CelebrationTestClock();
        var coordinator = new ReloginCoordinator();
        ReloginReader(f, coordinator, clock);
        await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        Check((await Finish(native.InstallConfirmedOnlineAsync(f.Original.Store.Read().Revision, _ => { }))).State == "online",
            "Actual Native installation required.");
        var host = f.Original.Host!;
        var request = GameplayRequest(f.Original.Candidate!, host);
        coordinator.ExplicitDenial = true;
        await host.GetCompatibilityStateAsync(host.CurrentContext!, default);
        Check(host.BusinessStartupDeferred && native.Generation == -1, "Binding loss must still close ordinary Native business.");
        coordinator.ExplicitDenial = false;
        var reads = coordinator.Reads;
        await native.DispatchAsync(request with { SessionGeneration = request.SessionGeneration + 1 });
        Check(coordinator.Reads == reads, "A stale-generation request cannot borrow the owner renewal lane.");
        GameplayAvailable(await native.DispatchAsync(request));
        Check(!host.BusinessStartupDeferred && native.Generation == request.SessionGeneration,
            "A same-identity demand repairs the original slot without replacing any runtime.");
        // Also exercise the context-free account-current request used at bootstrap.
        coordinator.ExplicitDenial = true;
        await host.GetCompatibilityStateAsync(host.CurrentContext!, default);
        coordinator.ExplicitDenial = false;
        var current = await native.DispatchAsync(BridgeEnvelope.Request("account.getCurrent", Id(), request.SessionGeneration,
            new { schemaVersion = 1 }));
        Check(current.Response.Status == BridgeResponseStatuses.Ok && !host.BusinessStartupDeferred,
            "Account-current must be able to repair the same installed identity before its business gate.");
    }

    // Laptop 12-12 replay: the owner read answers after a relay call adopted an
    // equivalent session object, so the answer is stale and the ensure ends at once.
    // Once the installed binding ages out, the next gameplay demand must read again.
    private static async Task StaleOwnerReadAfterSessionSwapRecoversOnDemand()
    {
        using var f = new Fixture();
        var clock = new CelebrationTestClock();
        var coordinator = new ReloginCoordinator();
        ReloginReader(f, coordinator, clock);
        await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        Check((await Finish(native.InstallConfirmedOnlineAsync(f.Original.Store.Read().Revision, _ => { }))).State == "online",
            "Actual Native installation required.");
        var host = f.Original.Host!;
        var request = GameplayRequest(f.Original.Candidate!, host);
        var stale = false;
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name == "owner-observe" && value == "code=stale cause=session") stale = true; });
        var release = new TaskCompletionSource();
        coordinator.Hold = release.Task;
        var reads = coordinator.Reads;
        const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        var ensure = (Task<bool>)typeof(ScmAccountBridgeHost).GetMethod("EnsureLocalDataOwnerAsync", Private)!
            .Invoke(host, new object[] { CancellationToken.None, true, true, false })!;
        await CelebrationTestClock.Until(() => coordinator.Reads == reads + 1);
        var sessionField = typeof(ScmAccountBridgeHost).GetField("_session", Private)!;
        sessionField.SetValue(host, ((ScmOAuthSession)sessionField.GetValue(host)!) with { });
        coordinator.Hold = null;
        release.SetResult();
        Check(!await Finish(ensure) && stale && coordinator.Reads == reads + 1,
            "A stale answer ends the burst without retrying the replaced session.");
        clock.Advance(TimeSpan.FromMinutes(4));
        GameplayAvailable(await native.DispatchAsync(request));
        Check(coordinator.Reads == reads + 2 && native.Generation == request.SessionGeneration,
            "The next gameplay demand reads again on the current session and repairs the slot.");
    }

    // Laptop 12-12 replay: a finished device without a confirmed game source signs in
    // from the signed-out mode (optionally after one unanswered, cancelled sign-in).
    // The commit writes no guide binding ("no-history"); the installed candidate must
    // keep its playtime owner and record only on the account page's identity match.
    private static async Task ReloginWithoutGuideBindingRecordsByAccountIdentity(bool cancelFirst)
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        var root = f.Original.Local.Root;
        // The laptop finished setup without a game log ("no-local-identity:no-source").
        var store = new LocalFirstUseStore(root);
        var local = store.DeferLog(store.Read().Revision, Id(), () => true);
        new FirstUseCompletionStore(root).Save(null, Id(), "local", local.ActiveProfileId,
            local.SelectedSourceKey, () => true, logDeferred: true);
        await f.Original.Prepare();
        var account = f.Original.Local.Runtime;
        var mode = f.Original.Mode;
        using var application = new StarBridge.HostRuntime.Settings.ApplicationPreferencesBridgeDispatcher(
            new StarBridge.HostRuntime.Settings.ApplicationPreferencesStore(root),
            new LocalDeviceSetupReaderTests.Startup(), () => mode.ControlGeneration);
        using var overlay = new StarBridge.HostRuntime.Overlay.OverlayBridgeDispatcher(
            new StarBridge.HostRuntime.Overlay.OverlaySettingsStore(root),
            new StarBridge.HostRuntime.Overlay.OverlayWorkspaceStore(root), () => mode.ControlGeneration,
            () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.Native());
        using var notices = new StarBridge.HostRuntime.Notifications.NotificationSettingsBridgeDispatcher(root, () => mode.ControlGeneration);
        using var reminder = new StarBridge.HostRuntime.Reminders.ContinuousPlayReminderRuntime(root,
            () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.ReminderSink());
        account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
        await using var native = new NativeAccountRuntimeBinding(account);
        using var guide = new FirstUseBridgeDispatcher(root, account, native,
            new FirstUseStartupReader(root, () => new("fresh", "0.7.4.1")), new ProductNoPicker(), owner =>
                Check(owner.TryConfigureAccountBusiness(_ => { }), "Typed handoff must admit Native configuration."), () => "en");
        var notReady = 0;
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name == "gameplay-owner" && value.Contains("game-identity-not-ready", StringComparison.Ordinal)) Interlocked.Increment(ref notReady); });
        Task<BridgeDispatchBatch> Account(string name) =>
            guide.DispatchLocalAccountAsync(BridgeEnvelope.Request(name, Id(), mode.ControlGeneration,
                new { schemaVersion = 1 }, null), default).AsTask();
        if (cancelFirst)
        {
            f.Original.NoCallback = true;
            var pending = Account("account.login");
            await CelebrationTestClock.Until(() => f.Original.BrowserOpens == 1);
            await Finish(Account("account.cancelLogin"));
            Check((await Finish(pending)).Response.Status != BridgeResponseStatuses.Ok || mode.Current.State != "online",
                "An unanswered sign-in that is cancelled must not install the account.");
            f.Original.NoCallback = false;
        }
        var login = await Finish(Account("account.login"));
        Check(login.Response.Status == BridgeResponseStatuses.Ok &&
            mode.Current.State == "online" && !f.Original.Host!.BusinessStartupDeferred,
            $"Sign-in must complete the handoff. status={login.Response.Status} error={login.Response.Error?.Code} mode={mode.Current.State} deferred={f.Original.Host?.BusinessStartupDeferred} identity={StarBridge.HostRuntime.Onboarding.FirstUseIdentityDiagnostics.Last}");
        var owner = f.Original.Candidate!;
        notReady = 0;
        var gameplay = await native.DispatchAsync(GameplayRequest(owner, f.Original.Host));
        Check(Volatile.Read(ref notReady) == 0 && StarBridge.HostRuntime.Onboarding.FirstUseIdentityDiagnostics.Last != "bound", "The installed candidate keeps its playtime owner without the guide binding.");
        GameplayAvailable(gameplay);
        // The recording gate stays the account page's identity check, never "any account".
        const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        var ready = typeof(AccountBridgeRuntime).GetProperty("GameRecordingIdentityReady", Private)!;
        var state = typeof(AccountBridgeRuntime).GetMethod("GameRecordingIdentityState", Private)!;
        owner.GameLogIdentityCheckForTests = () => StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch;
        Check(!(bool)ready.GetValue(owner)! && (string)state.Invoke(owner, null)! != "match",
            "A game log naming another pilot must not be recorded.");
        owner.GameLogIdentityCheckForTests = () => StarBridge.Core.Identity.LocalIdentityCheckState.Match;
        Check((bool)ready.GetValue(owner)! == ((string)state.Invoke(owner, null)! == "match"),
            "Recording follows exactly the account page's identity state.");
    }

    // STUCK-PATHS-0742 #2: after a demand burst is exhausted and no client request
    // arrives (hidden window), the participation loop keeps reading the owner on
    // 30 s, 1 min, 2 min, then every 5 min until it is answered.
    private static async Task BackgroundOwnerRetryNeverStops()
    {
        using var local = new LocalAccountStopTests.Fixture();
        var clock = new CelebrationTestClock();
        var coordinator = new ReloginCoordinator { PermanentFailure = true };
        using var host = new ScmAccountBridgeHost(local.OAuth, new ScmProfileCacheStore(local.Root), "synthetic", () => null,
            initialSession: local.Session, compatibilityReader: new(coordinator, new Relay()))
        { LocalDataOwnerClock = clock, ParticipantClock = clock };
        var retries = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name == "owner-ensure" && value.StartsWith("code=background-retry", StringComparison.Ordinal)) lock (retries) retries.Add(value); });
        // Exhaust a demand burst first: the loop must not be blocked by it.
        var demand = host.EnsureRequestedLocalDataOwnerAsync(default);
        foreach (var delay in new[] { 2, 5, 15 }) await AdvanceOwnerRetry(clock, delay);
        await Finish(demand);
        Check(coordinator.Reads == 4, "Demand burst reads four times.");
        host.EnableParticipantSynchronization();
        await CelebrationTestClock.Until(() => coordinator.Reads == 5);
        var expected = new List<string>();
        foreach (var seconds in new[] { 30, 60, 120, 300, 300, 300 })
        {
            expected.Add($"code=background-retry after={seconds}s");
            await CelebrationTestClock.Until(() => { lock (retries) return retries.Count == expected.Count; });
            var reads = coordinator.Reads;
            clock.Advance(TimeSpan.FromSeconds(seconds - 1));
            await Task.Delay(50);
            Check(coordinator.Reads == reads, "No owner read before its backoff is due.");
            if (expected.Count == 6) coordinator.PermanentFailure = false;
            clock.Advance(TimeSpan.FromSeconds(1));
            await CelebrationTestClock.Until(() => coordinator.Reads == reads + 1);
        }
        lock (retries) Check(retries.SequenceEqual(expected), "Backoff is 30 s, 1 min, 2 min, then 5 min without a limit: " + string.Join(",", retries));
        await CelebrationTestClock.Until(() =>
        {
            try { return host.ResolveLocalDataOwner(host.CurrentContext!) == host.CurrentContext; }
            catch (StarBridge.HostRuntime.Privacy.LocalPrivacyException) { return false; }
        });
        lock (retries) Check(retries.Count == expected.Count, "An answered read ends the backoff.");
    }

    private static async Task CancelledOwnerBackoffStops()
    {
        using var f = new ReloginOrdinary();
        f.Coordinator.PermanentFailure = true;
        using var cancellation = new CancellationTokenSource();
        var read = f.Gameplay(cancellation.Token);
        await CelebrationTestClock.Until(() => f.Clock.Waiting(TimeSpan.FromSeconds(2)));
        cancellation.Cancel();
        await Finish(read);
        Check(f.Coordinator.Reads == 1 && f.Clock.NextDelay() is null, "Cancellation must dispose the outstanding delay.");
        f.Clock.Advance(TimeSpan.FromHours(1));
        Check(f.Coordinator.Reads == 1, "Cancellation cannot leave a delayed physical read behind.");
    }
}
