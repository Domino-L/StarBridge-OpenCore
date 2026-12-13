using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

// STUCK-PATHS-0742 #5, D811 丙: after a sign-in from the signed-out mode is
// installed, the account's game identity changes while the app keeps running.
// Business stays closed and the mode needs recovery (identity gate unchanged).
// onboarding.mode.read now says why (recoveryReason=accountChanged), the host
// sends one onboarding.changed so the account page can ask for a restart, and a
// restart (a cold start on the same data) signs the account in again.
internal static partial class FirstUseBusinessOwnerTests
{
    private static async Task ChangedAccountIdentityAsksForRestart()
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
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
        var native = new NativeAccountRuntimeBinding(account);
        using var guide = new FirstUseBridgeDispatcher(root, account, native,
            new FirstUseStartupReader(root, () => new("fresh", "0.7.4.1")), new ProductNoPicker(), owner =>
                Check(owner.TryConfigureAccountBusiness(_ => { }), "Typed handoff must admit Native configuration."), () => "en");
        using var modeDispatcher = new FirstUseModeBridgeDispatcher(mode, native);
        var changedEvents = 0;
        modeDispatcher.EventReady += e => { if (e.Name == "onboarding.changed") Interlocked.Increment(ref changedEvents); };
        async Task<System.Text.Json.JsonElement> ReadMode()
        {
            var read = await modeDispatcher.DispatchAsync(BridgeEnvelope.Request("onboarding.mode.read", Id(),
                mode.ControlGeneration, new { schemaVersion = 1 }));
            Check(read.Response.Status == BridgeResponseStatuses.Ok, $"Mode read failed: {read.Response.Error?.Code}");
            return read.Response.Payload;
        }
        static string? Reason(System.Text.Json.JsonElement payload) =>
            payload.TryGetProperty("recoveryReason", out var value) ? value.GetString() : null;

        var login = await Finish(guide.DispatchLocalAccountAsync(BridgeEnvelope.Request("account.login", Id(),
            mode.ControlGeneration, new { schemaVersion = 1 }, null), default).AsTask());
        Check(login.Response.Status == BridgeResponseStatuses.Ok && mode.Current.State == "online", "First sign-in must install.");
        Check(Reason(await ReadMode()) is null, "An unchanged installation gives no recovery reason.");

        // SCM now returns another game identity for the same signed-in session.
        var host = f.Original.Host!;
        const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        var sessionField = typeof(ScmAccountBridgeHost).GetField("_session", Private)!;
        sessionField.SetValue(host, ((ScmOAuthSession)sessionField.GetValue(host)!) with
        {
            GameIdentityHandle = "Other_Pilot", GameIdentityNormalizedHandle = "other_pilot"
        });
        var changed = await ReadMode();
        Check(changed.GetProperty("state").GetString() == "recoveryRequired" && Reason(changed) == "accountChanged",
            $"A replaced identity must be reported. state={changed.GetProperty("state").GetString()} reason={Reason(changed)}");
        Check(host.BusinessStartupDeferred, "Business stays closed for the replaced identity (gate unchanged).");

        // One participation-loop round reports it; later rounds stay quiet.
        var report = typeof(ScmAccountBridgeHost).GetMethod("ReportInstalledIdentityLoss", Private)!;
        report.Invoke(host, null);
        report.Invoke(host, null);
        Check(Volatile.Read(ref changedEvents) == 1, $"Exactly one onboarding.changed. count={changedEvents}");

        // The event wakes the client's first-use flow (product_first_use_flow.dart:45-52).
        // Setup was finished before this sign-in, so onboarding.read still reports
        // it as completed and the guide cannot open (canOpenFirstUseSetup is false).
        var guideRead = await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.read", Id(),
            mode.ControlGeneration, new { schemaVersion = 1 }));
        Check(guideRead.Response.Status == BridgeResponseStatuses.Ok &&
            guideRead.Response.Payload.GetProperty("completed").ValueKind == System.Text.Json.JsonValueKind.Object,
            $"The first-use guide must stay closed. status={guideRead.Response.Status} error={guideRead.Response.Error?.Code}");

        // "请重启星海舰桥": the user quits and starts the app again on the same data.
        await native.DisposeAsync();
        f.Original.Candidate!.Dispose();
        using var transport = new FirstUseOnlineReturnTests.Transport();
        var uri = new Uri("https://synthetic.example.invalid/");
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), f.Original.Vault,
            new("synthetic-scm", uri, uri, uri, "synthetic-client", "synthetic-resource", "openid profile.read offline_access", "/callback"),
            authorizationBrowser: _ => throw new InvalidOperationException("A restart must not open the browser."));
        using var coldHost = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(root, "cold-profile")), "synthetic", () => "Pilot-Example");
        using var cold = AccountBridgeRuntime.CreateAccountBusinessRuntime(coldHost, root, null, false, null);
        await AccountBridgeRuntime.CreateWithFirstUseModeAsync(root, _ => Task.FromResult(cold));
        await cold.DispatchAsync(BridgeEnvelope.Request("account.getCurrent", Id(), cold.Generation, new { schemaVersion = 1 }));
        Check(cold.FirstUseMode!.HasInstalledOnlineAccount && cold.FirstUseMode.Current.State == "online",
            $"The restart restores the signed-in account. mode={cold.FirstUseMode.Current.State}");
        Check(cold.FirstUseMode.RecoveryReason is null, "The restarted app needs no recovery.");
    }
}
