using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

// CX-0751-SCM-BLOCK: signing in from first use or a signed-out device.
internal static partial class FirstUseBusinessOwnerTests
{
    private static CelebrationTestClock BlockScm(Fixture f)
    {
        var clock = new CelebrationTestClock();
        f.Original.BlockGate = new() { Clock = clock, Jitter = () => 0.5 };
        return clock;
    }

    internal static async Task FirstUseLoginNamesBlock()
    {
        foreach (var readsOnly in new[] { false, true })
        {
            using var f = new Fixture();
            ReloginReader(f, new ReloginCoordinator(), new CelebrationTestClock());
            var clock = BlockScm(f);
            var root = f.Original.Local.Root;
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
            Task<BridgeDispatchBatch> Login() => Finish(guide.DispatchLocalAccountAsync(BridgeEnvelope.Request("account.login", Id(),
                mode.ControlGeneration, new { schemaVersion = 1 }, null), default).AsTask());

            f.Original.Transport.Intercept = request =>
                !readsOnly || request.Method == HttpMethod.Get ? ScmBlockTests.Blocked() : null;
            var failed = await Login();
            Check(failed.Response.Error is { Code: AccountBridgeStableErrors.ScmUnreachable, Retryable: true },
                $"The sign-in must name the block. readsOnly={readsOnly} error={failed.Response.Error?.Code}");
            Check(f.Original.BrowserOpens == 1 && mode.LocalMode().Active && f.Original.Vault.LoadActiveAccountKey() is null,
                "The device stays in local mode without a saved sign-in.");
            var sent = f.Original.Transport.Requests;
            for (var i = 0; i < 3; i++)
                Check((await Login()).Response.Error?.Code == AccountBridgeStableErrors.ScmUnreachable, "Still named while cooling.");
            Check(f.Original.BrowserOpens == 1 && f.Original.Transport.Requests == sent, "No browser and no request while cooling.");

            f.Original.Transport.Intercept = null;
            clock.Advance(TimeSpan.FromSeconds(15));
            var retry = await Login();
            Check(retry.Response.Status == BridgeResponseStatuses.Ok && mode.Current.State == "online" && f.Original.BrowserOpens == 2,
                $"The same button signs in after the block. error={retry.Response.Error?.Code} mode={mode.Current.State}");
        }
    }

    internal static async Task OnlineReviewLoginNamesBlock()
    {
        using var f = new Fixture();
        BlockScm(f);
        await f.Original.Prepare(); f.Original.Mode.RequestOnline(2, Id()); await f.Original.Stage();
        using var bridge = new FirstUseOnlineReviewBridgeDispatcher(f.Original.Mode, () => 71);
        f.Original.Transport.Intercept = _ => ScmBlockTests.Blocked();
        for (var i = 0; i < 2; i++)
        {
            var result = await Finish(bridge.DispatchAsync(BridgeEnvelope.Request(FirstUseOnlineReviewBridgeDispatcher.LoginRequest,
                Id(), 71, new { schemaVersion = 1, revision = 3 })).AsTask());
            Check(result.Response.Error?.Code == AccountBridgeStableErrors.ScmUnreachable, "Review names the block: " + result.Response.Error?.Code);
        }
        Check(f.Original.BrowserOpens == 1 && f.Original.Mode.LocalMode().Active && f.Original.Store.Read().Phase == "onlinePending",
            "The pending choice is kept.");
        Check((await f.Original.Cancel()).State == "local", "The choice can still be cancelled.");
        f.Original.Local.RequireLocalStateUnchanged();
    }

    // Signed out with the previous account retained: the refresh works, the identity read is blocked.
    internal static async Task RetainedSignInNamesBlock()
    {
        using var f = new Fixture();
        var clock = BlockScm(f);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        f.Original.Clock.AllowTimers = true;
        await f.Start();
        await EnterOffline(f, native);
        await ResumeWire(f.Original, "begin");
        f.Original.Transport.Intercept = request => request.Method == HttpMethod.Get ? ScmBlockTests.Blocked() : null;
        for (var i = 0; i < 2; i++)
        {
            var result = await ResumeWire(f.Original, "resume");
            Check(result.Response.Error?.Code == AccountBridgeStableErrors.ScmUnreachable, "Resume names the block: " + result.Response.Error?.Code);
        }
        Check(f.Original.BrowserOpens == 1 && f.Original.Vault.LoadActiveAccountKey() is not null, "The retained sign-in is kept.");
        f.Original.Transport.Intercept = null;
        clock.Advance(TimeSpan.FromSeconds(15));
        RetainedWire(await ResumeWire(f.Original, "resume"), "signInRequired", "reviewRequired");
        Check(f.Original.BrowserOpens == 1, "It resumes without a new browser sign-in.");
    }

    internal static async Task ReauthorizeNamesBlock()
    {
        using var f = new Fixture();
        var clock = BlockScm(f);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        await ReauthorizationPending(f, native);
        var before = File.ReadAllBytes(f.Original.VaultPath);
        f.Original.Transport.Intercept = _ => ScmBlockTests.Blocked();
        for (var i = 0; i < 2; i++)
        {
            var result = await ResumeWire(f.Original, "reauthorize");
            Check(result.Response.Error?.Code == AccountBridgeStableErrors.ScmUnreachable, "Reauthorization names the block: " + result.Response.Error?.Code);
        }
        Check(f.Original.BrowserOpens == 2 && before.SequenceEqual(File.ReadAllBytes(f.Original.VaultPath)),
            "One browser, then nothing while cooling; the old credential is kept.");
        f.Original.Transport.Intercept = null;
        clock.Advance(TimeSpan.FromSeconds(15));
        RetainedWire(await ResumeWire(f.Original, "reauthorize"), "signInRequired", "reviewRequired");
    }

    internal static async Task InstalledIdentityReadBlocked()
    {
        using var f = new Fixture();
        var clock = BlockScm(f);
        await f.Start();
        using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var admission = prepared.StageBusinessAdmission(callbacks, sources)!;
        Check(admission.TryActivate(), "Actual admission activation required.");
        f.Original.Transport.Intercept = request => request.Method == HttpMethod.Get ? ScmBlockTests.Blocked() : null;
        for (var i = 0; i < 2; i++)
            Check((await f.Original.Host!.ReadFirstUseIdentityAsync(default)).State == "unavailable", "A blocked read is only unavailable.");
        Check(admission.IsActive && f.Original.Vault.LoadActiveAccountKey() is not null, "The installed account is kept.");
        f.Original.Transport.Intercept = null;
        clock.Advance(TimeSpan.FromSeconds(15));
        Check((await f.Original.Host!.ReadFirstUseIdentityAsync(default)).State == "observed", "The read recovers.");
    }
}
