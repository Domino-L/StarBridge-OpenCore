using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

// STUCK-PATHS-0742 #1, D807 option 乙: when the handoff cannot read the
// local-data owner, the browser-authorized candidate is kept. The client is told
// "account unreachable"; retry redoes only the handoff, without a second browser
// sign-in. Identity is confirmed again on retry, so the identity gate is unchanged.
internal static partial class FirstUseBusinessOwnerTests
{
    private static async Task UnreachableOwnerKeepsSignInForRetry()
    {
        using var f = new Fixture();
        var clock = new CelebrationTestClock();
        var coordinator = new ReloginCoordinator { PermanentFailure = true };
        ReloginReader(f, coordinator, clock);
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
        Task<BridgeDispatchBatch> Account(string name) =>
            guide.DispatchLocalAccountAsync(BridgeEnvelope.Request(name, Id(), mode.ControlGeneration,
                new { schemaVersion = 1 }, null), default).AsTask();

        var events = new System.Collections.Concurrent.ConcurrentQueue<string>();
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name is "online-install" or "handoff-owner") events.Enqueue(name + ":" + value); });
        var first = Account("account.login");
        // The handoff's own owner retries (2, 5, 15 s) all fail.
        while (!first.IsCompleted)
        {
            await CelebrationTestClock.Until(() => first.IsCompleted || clock.NextDelay() is not null);
            if (clock.NextDelay() is { } delay) clock.Advance(delay);
        }
        var failed = await Finish(first);
        Check(failed.Response.Error?.Code == "firstUse.account_unreachable",
            $"An unreachable owner must be reported as such. error={failed.Response.Error?.Code} events={string.Join(" | ", events)} candidate={mode.HasAuthenticatedOnlineCandidate} state={mode.Current.State}");
        Check(f.Original.BrowserOpens == 1 && mode.Current.State == "signInRequired" && mode.HasAuthenticatedOnlineCandidate,
            $"The browser-authorized sign-in must be kept. mode={mode.Current.State} opens={f.Original.BrowserOpens}");
        var current = await Finish(Account("account.getCurrent"));
        Check(current.Response.Status == BridgeResponseStatuses.Ok, "The account page still reads while the sign-in waits.");

        coordinator.PermanentFailure = false;
        var retry = await Finish(Account("account.login"));
        Check(retry.Response.Status == BridgeResponseStatuses.Ok && mode.Current.State == "online" &&
            !f.Original.Host!.BusinessStartupDeferred,
            $"Retry must finish the handoff. status={retry.Response.Status} error={retry.Response.Error?.Code} mode={mode.Current.State}");
        Check(f.Original.BrowserOpens == 1, "Retry must not open the browser again.");
        GameplayAvailable(await native.DispatchAsync(GameplayRequest(f.Original.Candidate!, f.Original.Host)));
    }
}
