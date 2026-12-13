using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

// STUCK-PATHS-0742 D813 (laptop VM 12-11): a logout that stopped half way left
// the mode receipt at offlinePending. After a restart the app showed "not
// signed in" and every sign-in answered account.local_mode without reaching
// the host. A cold start now finishes that exit as a sign-out.
internal static partial class FirstUseBusinessOwnerTests
{
    private sealed record ColdSignInRun(BridgeDispatchBatch Login, string Before, string After, bool ColdPendingBefore,
        bool Routed, string[] Events, string? RootActiveKey, BridgeDispatchBatch? Current);

    private static async Task<ColdSignInRun> SignInAfterColdStart(bool orphanedExit, bool crashedAfterCredential = false)
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        var root = f.Original.Local.Root;
        var store = new LocalFirstUseStore(root);
        var local = store.DeferLog(store.Read().Revision, Id(), () => true);
        new FirstUseCompletionStore(root).Save(null, Id(), "local", local.ActiveProfileId,
            local.SelectedSourceKey, () => true, logDeferred: true);
        var rootVaultPath = Path.Combine(root, "scm-token-vault.json");
        var rootVault = new WindowsTokenVault(rootVaultPath);
        AccountBridgeRuntime? cold = null;
        if (orphanedExit)
        {
            // The previous process saved a sign-in and wrote offlinePending, then stopped.
            rootVault.SaveRefreshToken("synthetic-scm:previous-subject", "synthetic-previous-refresh");
            typeof(FirstUseModeStore).GetMethod("SaveCore", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .Invoke(new FirstUseModeStore(root), [0L, Id(), "offlinePending", (Func<bool>)(() => true), null, false,
                    (Action<FirstUseModeChoice, Action>)((_, write) => write()), true, false, false, false, false]);
            // Review: a previous cold finish removed the credential, then the process ended before writing local.
            if (crashedAfterCredential) new FirstUseModeStore(root).RetireColdSignOutCredential();
            cold = await f.Original.PrepareCold();
        }
        else await f.Original.Prepare();
        using var coldRoot = cold;
        var account = cold ?? f.Original.Local.Runtime;
        var mode = account.FirstUseMode!;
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

        var events = new System.Collections.Concurrent.ConcurrentQueue<string>();
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((name, value) =>
        { if (name == "signout-cold") events.Enqueue(value); });
        var before = mode.Current.State;
        var coldPending = mode.HasColdSignOutPending;
        var routed = guide.HandlesLocalAccount(AccountBridgeRequestNames.Login);
        BridgeDispatchBatch? current = null;
        if (orphanedExit)
        {
            Check(guide.HandlesLocalAccount(AccountBridgeRequestNames.GetCurrent), "getCurrent reaches the first-use route on a cold orphaned exit.");
            current = await Finish(guide.DispatchLocalAccountAsync(BridgeEnvelope.Request(AccountBridgeRequestNames.GetCurrent, Id(),
                mode.ControlGeneration, new { schemaVersion = 1 }, null), default).AsTask());
        }
        var login = await Finish(guide.DispatchLocalAccountAsync(BridgeEnvelope.Request(AccountBridgeRequestNames.Login, Id(),
            mode.ControlGeneration, new { schemaVersion = 1 }, null), default).AsTask());
        return new(login, before, mode.Current.State, coldPending, routed, events.ToArray(),
            File.Exists(rootVaultPath) ? rootVault.LoadActiveAccountKey() : null, current);
    }

    private static async Task ColdOrphanedExitSignsInAgain()
    {
        var run = await SignInAfterColdStart(orphanedExit: true);
        Check(run.Before == "recoveryRequired" && run.ColdPendingBefore && run.Routed,
            $"A cold orphaned exit is recognised and sign-in reaches the first-use route. before={run.Before} pending={run.ColdPendingBefore} routed={run.Routed}");
        Check(run.Login.Response.Status == BridgeResponseStatuses.Ok && run.After == "online",
            $"Sign-in after a cold orphaned exit must complete. error={run.Login.Response.Error?.Code} mode={run.After} events={string.Join(" | ", run.Events)}");
        Check(run.Events.SequenceEqual(new[] { "step=begin", "step=done" }), "The cold finish is journaled: " + string.Join(" | ", run.Events));
        Check(run.RootActiveKey is null, "The previous saved sign-in on this device is removed, as a completed logout would.");
        Check(run.Current is { Response.Status: BridgeResponseStatuses.Ok } current &&
            current.Response.Payload.GetProperty("state").GetString() == "signedOut",
            $"getCurrent answers signed out, not an error. error={run.Current?.Response.Error?.Code}");
    }

    private static async Task ColdFinishRepeatsAfterCrash()
    {
        var run = await SignInAfterColdStart(orphanedExit: true, crashedAfterCredential: true);
        Check(run.Before == "recoveryRequired" && run.ColdPendingBefore && run.Routed,
            $"A credential-only partial finish is still an orphaned exit. before={run.Before} pending={run.ColdPendingBefore}");
        Check(run.Login.Response.Status == BridgeResponseStatuses.Ok && run.After == "online" &&
            run.Events.SequenceEqual(new[] { "step=begin", "step=done" }),
            $"Repeating the cold finish after a crash completes sign-in. error={run.Login.Response.Error?.Code} mode={run.After} events={string.Join(" | ", run.Events)}");
    }

    private static async Task OrdinarySignInIgnoresColdFinish()
    {
        var run = await SignInAfterColdStart(orphanedExit: false);
        Check(run.Before == "local" && !run.ColdPendingBefore && run.Events.Length == 0,
            $"Local mode is not an orphaned exit. before={run.Before} events={string.Join(" | ", run.Events)}");
        Check(run.Login.Response.Status == BridgeResponseStatuses.Ok && run.After == "online",
            $"Ordinary sign-in is unchanged. error={run.Login.Response.Error?.Code} mode={run.After}");
    }

    // First use (unchosen) and settled modes are never finished as a sign-out,
    // and the store refuses the cold write from anything but offlinePending.
    private static async Task FirstUseIgnoresColdFinish()
    {
        using var f = new Fixture();
        using var root = await f.Original.PrepareCold();
        var mode = root.FirstUseMode!;
        Check(mode.Current.State != "recoveryRequired" && !mode.HasColdSignOutPending,
            $"First use has no orphaned exit. state={mode.Current.State}");
        var modeStore = new FirstUseModeStore(f.Original.Local.Root);
        var unchosen = modeStore.Read();
        try
        {
            modeStore.CompleteColdSignOut(unchosen, Id(), () => true);
            throw new InvalidOperationException("The cold sign-out write accepted a non-offlinePending receipt.");
        }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.mode_receipt_required") { }
        Check(modeStore.Read() == unchosen, "A refused cold write leaves the receipt unchanged.");
        try
        {
            await mode.RecoverColdSignOutAsync(unchosen.Revision, Id());
            throw new InvalidOperationException("Cold finish ran without an orphaned exit.");
        }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.context_changed") { }
    }
}
