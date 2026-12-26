using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Reminders;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Records;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class FirstUseBusinessOwnerTests
{
    internal static Task LocalDetailedRecordsLocalFinish() => ProductOnlineProtocol(false, completed: true, recordsChoice: false);
    internal static Task LocalDetailedRecordsOfflineFinish() => ProductOnlineProtocol(false, recordsChoice: true, finishOffline: true);
    internal static Task LocalDetailedRecordsOnlineFinish() => ProductOnlineProtocol(false, recordsChoice: false);
    internal static Task LocalDetailedRecordsAfterFailedCompletion() => ProductOnlineProtocol(false, recordsChoice: false, failDeviceFinish: true);
    internal static Task LocalDetailedRecordsReplaceInheritance() => ProductOnlineProtocol(false, completed: true, recordsChoice: false, replaceInheritance: true);
    internal static Task LocalDetailedRecordsReplaceInheritanceAfterRestart() =>
        ProductOnlineProtocol(false, completed: true, recordsChoice: false, replaceInheritance: true, restartBeforeFinish: true);
    internal static Task LocalDetailedRecordsReturningStartupOn() => ProductOnlineProtocol(false, returningSetting: true);
    internal static Task LocalDetailedRecordsReturningStartupOff() => ProductOnlineProtocol(false, returningSetting: false);
    internal static Task LocalDetailedRecordsReturningFinishWithoutChoice() =>
        ProductOnlineProtocol(false, completed: true, recordsChoice: false, replaceInheritance: true, omitOnlineChoice: true);
    internal static Task LocalDetailedRecordsWriteFailure() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.Locked);
    internal static Task LocalDetailedRecordsRepairUnconfirmed() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.Unconfirmed);
    internal static Task LocalDetailedRecordsReadOnly() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.ReadOnly);
    internal static Task LocalDetailedRecordsPreserveExplicitOn() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.ExplicitOn);

    internal static Task LocalDetailedRecordsFinishWithoutModule() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.NoModule);
    internal static Task LocalDetailedRecordsDeviceWriteFailureWithoutModule() =>
        ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.NoModuleDeviceLocked);

    private enum RecordsChoiceFixture { None, DefaultOn, Locked, Unconfirmed, ReadOnly, ExplicitOn, NoModule, NoModuleDeviceLocked, LegacyExplicitOn }

    internal static async Task RunProductOnlineProtocol()
    {
        await Case("local account login commits the original online graph", () => DirectAccountSignIn(false));
        await Case("failed account installation keeps signed-out local game status", () => DirectAccountSignIn(true));
        await Case("account can sign in after completing setup with no log", () => DirectAccountSignIn(false, skipLog: true));
        foreach (var (status, code) in new[] { ("UNVERIFIED", "firstUse.verification_required"),
            ("PENDING", "firstUse.verification_pending"), ("REVERIFY_REQUIRED", "firstUse.reverification_required"),
            ("REVOKED", "firstUse.reverification_required") })
            await Case($"D1726 sign-in names a {status} identity and continues after verification", () => SignInNamesIdentityStop(status, code));
        await Case("D1726 sign-in keeps listening the user stopped", SignInKeepsStoppedListening);
        await Case("D1726 selected log, unverified identity, verified and signed in", () => SignInFinishesSetupItConfirmed(false));
        await Case("D1726 confirming again keeps listening the user stopped", () => SignInFinishesSetupItConfirmed(true));
        await Case("D1726 sign-in never applies an unowned statistics choice", SignInKeepsOtherIdentityStatistics);
        await Case("D1726 a verification code stays with the identity it was requested for", SignInCodeStaysWithItsIdentity);
        await RunReturningUsageMode();
        await Case("product online guide carries explicit identity review through one installation and completion", () => ProductOnlineProtocol(false));
        await Case("completed local setup switches online without replacing its historical receipt", () => ProductOnlineProtocol(false, true));
        await Case("product guide supplements retained online setup without browser login or lost credentials", () => ProductOnlineProtocol(true));
    }

    internal static async Task DirectAccountSignIn(bool failInstallation, bool skipLog = false,
        Func<FirstUseBridgeDispatcher, long, Task>? snapshot = null)
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        await f.Original.Prepare();
        var root = f.Original.Local.Root;
        var account = f.Original.Local.Runtime;
        var mode = f.Original.Mode;
        var log = new LocalFirstUseStore(root).Read().Sources.Single().LogPath;
        Directory.CreateDirectory(Path.GetDirectoryName(log)!);
        File.WriteAllText(log, "");
        using var application = new ApplicationPreferencesBridgeDispatcher(new ApplicationPreferencesStore(root),
            new LocalDeviceSetupReaderTests.Startup(), () => mode.ControlGeneration);
        using var overlay = new OverlayBridgeDispatcher(new OverlaySettingsStore(root), new OverlayWorkspaceStore(root),
            () => mode.ControlGeneration, () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.Native());
        using var notices = new NotificationSettingsBridgeDispatcher(root, () => mode.ControlGeneration);
        using var reminder = new ContinuousPlayReminderRuntime(root,
            () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.ReminderSink());
        account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
        if (skipLog)
        {
            var local = new LocalFirstUseStore(root);
            var before = local.Read();
            local.DeferLog(before.Revision, Id(), () => true);
            await account.FirstUseCompletion!.FinishSetupAsync(mode.ControlGeneration, mode.Current, local.Read(), default);
        }
        await using var native = new NativeAccountRuntimeBinding(account);
        using var guide = new FirstUseBridgeDispatcher(root, account, native,
            new FirstUseStartupReader(root, () => new("fresh", "0.7.3")), new ProductNoPicker(null),
            owner =>
            {
                Check(ReferenceEquals(owner, f.Original.Candidate), "Only the authenticated candidate may be installed");
                if (failInstallation) throw new InvalidOperationException("Synthetic configuration failure");
            }, () => "en");
        async Task<BridgeDispatchBatch> CallBatch(string name, string body) => await guide.DispatchLocalAccountAsync(
            BridgeEnvelope.Request(name, Id(), mode.ControlGeneration, JsonSerializer.Deserialize<JsonElement>(body)), default);
        async Task<BridgeEnvelope> Call(string name, string body = """{"schemaVersion":1}""") =>
            (await CallBatch(name, body)).Response;

        if (snapshot is not null) { await snapshot(guide, mode.ControlGeneration); return; }
        Check(guide.HandlesLocalAccount("account.login"), "The local account accepts ordinary sign-in");
        Check((await Call("account.getCurrent")).Payload.GetProperty("state").GetString() == "signedOut",
            "A previous device-local mode projects as signed out");
        // Flutter: lib/platform/bridge/bridge_client_session.dart:225-229 (restore-display capability enabled).
        var current = await CallBatch("account.getCurrent", """{"schemaVersion":1,"restoreDisplayProgress":true}""");
        Check(current.Response.Status == "ok" && current.Response.AccountContext is null &&
            current.Response.Payload.GetProperty("state").GetString() == "signedOut" && !current.Events.Any(),
            "Flutter's real account read stays signed out without restore-display events");
        var noDisplay = await Call("account.getCurrent", """{"schemaVersion":1,"restoreDisplayProgress":false}""");
        Check(noDisplay.Status == "ok" && noDisplay.Payload.GetProperty("state").GetString() == "signedOut",
            "The optional display flag also accepts false");
        foreach (var body in new[] {
            """{"schemaVersion":1,"restoreDisplayProgress":"true"}""",
            """{"schemaVersion":1,"restoreDisplayProgress":1}""",
            """{"schemaVersion":1,"restoreDisplayProgress":true,"unknown":true}""",
            """{"schemaVersion":1,"unknown":true}""",
            """{"schemaVersion":1,"restoreDisplayProgress":true,"restoreDisplayProgress":false}""",
            """{"schemaVersion":1,"schemaVersion":1}""",
            """{"schemaVersion":1,"schemaVersion":1,"restoreDisplayProgress":true}"""
        })
            Check((await Call("account.getCurrent", body)).Error?.Code == "firstUse.invalid_request",
                "Account reads reject malformed, unknown and duplicate display fields");
        foreach (var name in new[] { "account.login", "account.cancelLogin", "account.logout" })
            Check((await Call(name, """{"schemaVersion":1,"restoreDisplayProgress":true}""")).Error?.Code == "firstUse.invalid_request",
                "The display option is exclusive to getCurrent");
        // Flutter: lib/features/account/bridge_account_adapter.dart:402-403.
        Check((await Call("account.cancelLogin", """{"schemaVersion":1}""")).Status == "ok",
            "Flutter's ordinary cancel body is accepted");
        // Flutter: lib/features/account/bridge_account_adapter.dart:388-389.
        var login = await Call("account.login", """{"schemaVersion":1}""");
        if (!failInstallation)
        {
            Check(login.Status == "ok" && mode.Current.State == "online" &&
                login.Payload.GetProperty("controlGeneration").GetInt64() == mode.ControlGeneration,
                "Ordinary sign-in finishes the original mode commit");
            var context = native.Read(owner => owner.NativeNotificationOwner.Context, null);
            Check(context is not null && guide.HandlesLocalAccount("account.logout"), "The installed account can sign out");
            // Flutter: lib/features/account/bridge_account_logout.dart:12-14 (context is on the envelope).
            var logout = await guide.DispatchLocalAccountAsync(
                BridgeEnvelope.Request("account.logout", Id(), mode.ControlGeneration,
                    JsonSerializer.Deserialize<JsonElement>("""{"schemaVersion":1}"""))
                    with { AccountContext = context }, default);
            Check(logout.Response.Status == "ok" && mode.Current.State == "local" &&
                (await Call("account.getCurrent")).Payload.GetProperty("state").GetString() == "signedOut",
                "Logout retires the installation and reports the device-local state");
            return;
        }
        Check(login.Error?.Code == "firstUse.installation_failed" && mode.LocalMode().Active,
            "The installation reports a retryable reason and restores the local graph");
        var game = await native.DispatchAsync(BridgeEnvelope.Request("gameLog.read", Id(), mode.ControlGeneration,
            new { schemaVersion = 1 }));
        Check(game.Response.Status == "ok" && game.Response.AccountContext is null,
            "Local game status stays available after an installation failure");
    }

    private static async Task ProductOnlineProtocol(bool resume, bool completed = false,
        bool? recordsChoice = null, bool finishOffline = false, bool failDeviceFinish = false, bool replaceInheritance = false,
        bool restartBeforeFinish = false, bool? returningSetting = null, bool omitOnlineChoice = false,
        RecordsChoiceFixture choiceFixture = RecordsChoiceFixture.None,
        RecordsOutcome? matrixOutcome = null, bool confirmColdIdentity = false, bool corruptDevice = false,
#if DEBUG
        bool failWhilePaused = false,
#endif
        bool verifyReturningDevice = false, bool settingsAfterCompletion = false, bool retryColdAccountChoice = false,
        bool corruptAccountSource = false, bool? repairRecoveredDeviceChoice = null, bool corruptSetupBinding = false)
    {
        var omitRecordsModule = choiceFixture is RecordsChoiceFixture.NoModule or RecordsChoiceFixture.NoModuleDeviceLocked;
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture { OmitLocalRecordsModule = omitRecordsModule });
        f.Original.Clock.AllowTimers = true;
        await f.Original.Prepare();
        var root = f.Original.Local.Root;
        var account = f.Original.Local.Runtime;
        var local = new LocalFirstUseStore(root);
        var source = local.Read().Sources.Single();
        var completedPath = Path.Combine(root, "first-use-completion-v1", "state.bin");
        byte[]? completedBytes = null;
        string? replacementLog = null;
        if (completed)
        {
            if (recordsChoice is null)
            {
                new FirstUseCompletionStore(root).Save(null, Id(), "local", local.Read().ActiveProfileId,
                    source.SourceKey, () => true);
                completedBytes = File.ReadAllBytes(completedPath);
            }
            replacementLog = Path.Combine(root, "switch", "LIVE", "Game.log");
            Directory.CreateDirectory(Path.GetDirectoryName(replacementLog)!);
            File.WriteAllText(replacementLog,
                $"<{DateTimeOffset.UtcNow.AddMinutes(-1):yyyy-MM-dd'T'HH:mm:ss.fff'Z'}> nickname=\"Pilot-Example\" playerGEID=100\n");
        }
        Directory.CreateDirectory(Path.GetDirectoryName(source.LogPath)!);
        File.WriteAllText(source.LogPath, "");
        var appStore = new ApplicationPreferencesStore(root);
        using var application = new ApplicationPreferencesBridgeDispatcher(appStore,
            new LocalDeviceSetupReaderTests.Startup(), () => f.Original.Mode.ControlGeneration);
        using var overlay = new OverlayBridgeDispatcher(new OverlaySettingsStore(root), new OverlayWorkspaceStore(root),
            () => f.Original.Mode.ControlGeneration, () => throw new Exception("Device read consulted account"),
            new LocalDeviceSetupReaderTests.Native());
        using var notices = new NotificationSettingsBridgeDispatcher(root, () => f.Original.Mode.ControlGeneration);
        using var reminder = new ContinuousPlayReminderRuntime(root,
            () => throw new Exception("Device read sampled game"), new LocalDeviceSetupReaderTests.ReminderSink());
        account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
        async Task ReviewDevice()
        {
            var review = await account.FirstUseDeviceReview!.ReadAsync();
            Check((await account.FirstUseDeviceReview.ConfirmAsync(review.ReviewKey!, ["application", "overlay", "notifications", "playReminder"])).State == "reviewed",
                "Original device editors explicitly review choices");
        }
        void DeclineStatistics()
        {
            var statistics = new LocalGameplayTimeStore(root);
            var profile = local.Read().ActiveProfileId!;
            using var lease = statistics.Open(profile, () => true);
            var before = statistics.Read(profile);
            lease.Save(before, before with { Consent = GameplayRecordingConsent.Declined }, () => true);
        }
        if ((completed || failDeviceFinish) && recordsChoice is { } localChoice)
        {
            if (source.ListeningEnabled is null)
                local.SetListening(local.Read().Revision, Id(), source.SourceKey, true, () => true);
            appStore.Save(ApplicationPreferencesSnapshot.Default with { Revision = 1, StartupChoiceMade = true, CloseBehaviorChoiceMade = true });
            await ReviewDevice();
            DeclineStatistics();
            var ready = await account.FirstUseCompletion!.ReadAsync();
            Check(ready is { State: "ready", Mode: "local" }, "Local completion is ready before login");
            if (failDeviceFinish)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(completedPath)!);
                using var held = new FileStream(completedPath + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                try
                {
                    await account.FirstUseCompletion.FinishAsync(ready.CompletionKey!, localRecordsEnabled: true);
                    throw new InvalidOperationException("The held completion lease must fail the receipt write");
                }
                catch (LocalFirstUseException error) when (error.Code == "firstUse.completion_write_failed") { }
                var device = new FirstUseLocalRecordsChoiceStore(root);
                Check(File.Exists(Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName)) &&
                    device.Read() == FirstUseLocalRecordsChoice.Missing, "An unfinished device choice never takes effect");
            }
            else
            {
                await account.FirstUseCompletion.FinishAsync(ready.CompletionKey!, localRecordsEnabled: replaceInheritance || localChoice);
                completedBytes = File.ReadAllBytes(completedPath);
            }
        }
        await using var native = new NativeAccountRuntimeBinding(account);
        var installations = 0;
        using var guide = new FirstUseBridgeDispatcher(root, account, native,
            new FirstUseStartupReader(root, () => new("fresh", "0.7.2")), new ProductNoPicker(replacementLog),
            owner => { Check(ReferenceEquals(owner, f.Original.Candidate), "Only the original online graph is installed"); installations++; }, () => "en");
        JsonElement latest = default;
        async Task<JsonElement> Call(string name, string step = "mode", string? action = null, string? expectedError = null,
            bool? matrixChoice = null)
        {
            var facts = latest.ValueKind == JsonValueKind.Undefined ? default : latest.GetProperty("facts");
            var checkpoint = new { step, mode = "online", sourceKey = facts.ValueKind == JsonValueKind.Undefined ? null : facts.GetProperty("sourceKey").GetString(),
                evidenceKey = facts.ValueKind == JsonValueKind.Undefined ? null : facts.GetProperty("evidenceKey").GetString() };
            object body = name == "onboarding.read" ? new { schemaVersion = 1 } : action is null
                ? new { schemaVersion = 1, expectedStateKey = latest.GetProperty("stateKey").GetString(), checkpoint }
                : new { schemaVersion = 1, expectedStateKey = latest.GetProperty("stateKey").GetString(), checkpoint, action };
            if (name == "onboarding.finish" && !omitOnlineChoice && (!completed || replaceInheritance) && (matrixChoice ?? recordsChoice) is { } onlineChoice)
                body = new { schemaVersion = 1, expectedStateKey = latest.GetProperty("stateKey").GetString(), checkpoint,
                    localRecordsEnabled = onlineChoice };
            var request = BridgeEnvelope.Request(name, Id(), f.Original.Mode.ControlGeneration, body);
            var response = await guide.DispatchAsync(request);
            if (expectedError is not null)
            {
                Check(response.Response.Status != "ok" && response.Response.Error?.Code == expectedError,
                    $"Product {name} must fail with {expectedError}: {response.Response.Error?.Code}");
                return default;
            }
            Check(response.Response.Status == "ok", $"Product {action ?? name}: {response.Response.Error?.Code}");
            Check(response.Response.AccountContext is null && response.Events.Count == 0 &&
                response.Response.SessionGeneration == request.SessionGeneration, "Original correlation is not account authority");
            return latest = response.Response.Payload;
        }
        await Call("onboarding.read");
        await Call("onboarding.execute", action: "applyMode");
        Check(f.Original.BrowserOpens == 0 && f.Original.Clock.Timers == 0, "Choosing online neither authenticates nor starts business");
        await Call("onboarding.execute", action: "login");
        Check(latest.GetProperty("facts").GetProperty("signedIn").GetBoolean() && f.Original.Clock.Timers == 0,
            "Explicit product login does not install business");
        if (completed && recordsChoice.HasValue)
            Check(!Directory.Exists(Path.Combine(root, "gameplay-records-v1")), "Candidate login writes no records choice");
        if (completed)
        {
            await Call("onboarding.saveProgress", "log");
            await Call("onboarding.execute", "log", "selectLog");
            Check(local.Read().Progress is null && latest.GetProperty("facts").GetProperty("onlineSetupPending").GetBoolean() &&
                latest.GetProperty("restored").GetProperty("step").GetString() == "log",
                "Clearing stale source UI progress does not lose the pending mode/log step");
        }
        await Call("onboarding.execute", "identity", "refresh");
        await Call("onboarding.execute", "identity", "confirmHandle");
        if (completed)
            Check(latest.GetProperty("restored").GetProperty("step").GetString() == "mode" &&
                latest.GetProperty("completed").ValueKind == JsonValueKind.Object,
                "Confirmed replacement log resumes at name review without replacing historical completion");
        Check(!latest.GetProperty("facts").GetProperty("onlineIdentityMatched").GetBoolean(),
            "Local Handle confirmation alone is not SCM identity confirmation");
        using var onlineReview = new FirstUseOnlineReviewBridgeDispatcher(f.Original.Mode, () => f.Original.Mode.ControlGeneration);
        async Task ConfirmOnline()
        {
            var checkedIdentity = await onlineReview.DispatchAsync(BridgeEnvelope.Request("onboarding.onlineReview.v2.review", Id(),
                f.Original.Mode.ControlGeneration, new { schemaVersion = 2, revision = f.Original.Mode.Current.Revision }));
            Check(checkedIdentity.Response.Status == "ok", "Original online review must succeed");
            var confirmedIdentity = await onlineReview.DispatchAsync(BridgeEnvelope.Request("onboarding.onlineReview.v2.confirm", Id(),
                f.Original.Mode.ControlGeneration, new { schemaVersion = 2, revision = f.Original.Mode.Current.Revision,
                    confirmationKey = checkedIdentity.Response.Payload.GetProperty("identity").GetProperty("confirmationKey").GetString() }));
            Check(confirmedIdentity.Response.Status == "ok" && confirmedIdentity.Response.Payload.GetProperty("identity").GetProperty("state").GetString() == "confirmedForHandoff",
                "Explicit original online review confirms authoritative SCM identity separately");
        }
        await ConfirmOnline();
        await Call("onboarding.read");
        Check(latest.GetProperty("facts").GetProperty("onlineIdentityMatched").GetBoolean(),
            "The product guide observes original SCM confirmation, not a renderer claim");
        if ((!completed && !failDeviceFinish) || recordsChoice is null)
            appStore.Save(ApplicationPreferencesSnapshot.Default with { Revision = 1, StartupChoiceMade = true, CloseBehaviorChoiceMade = true });
        await ReviewDevice();
        DeclineStatistics();
        await Call("onboarding.read");
        await Call("onboarding.execute", "local", "reviewLocalSettings");
        await Call("onboarding.execute", "online", "reviewOnlineChoices");
        Check(installations == 1 && f.Original.Mode.HasInstalledOnlineForCompletion &&
            (omitRecordsModule || f.Original.Clock.Timers == 7),
            "The product route installs exactly one physically live graph");
        if (finishOffline)
        {
            Check((await f.Original.Mode.ApplyOfflineAsync(f.Original.Mode.Current.Revision, Id(), native.Generation)).State == "offline",
                "The account is suspended before completing setup in offline mode");
            await ReviewDevice();
            var ready = await account.FirstUseCompletion!.ReadAsync();
            Check(ready.State == "ready" && f.Original.Mode.Current.State == "offline", "Offline completion is ready");
            await account.FirstUseCompletion.FinishAsync(ready.CompletionKey!, localRecordsEnabled: recordsChoice);
            await Call("onboarding.read");
            await Call("onboarding.execute", action: "applyMode");
            await Call("onboarding.execute", action: "login");
            await ConfirmOnline();
            await Call("onboarding.read");
            await Call("onboarding.execute", "online", "reviewOnlineChoices");
            Check(installations == 2 && f.Original.Mode.HasInstalledOnlineForCompletion,
                "Offline setup is followed by the real retained-account installation");
            var settings = await ReadRecords();
            Check(settings.GetProperty("choice").GetString() == "on" && !settings.GetProperty("noticePending").GetBoolean(),
                "A new installed account inherits the offline opt-in without an upgrade notice");
            using var store = new LocalRecordsStore(root, f.Original.Host!.CurrentContext!);
            Check(store.Read().InheritedSetupChoice, "Offline inheritance is durable on the installed account");
            return;
        }
        byte[]? inheritedBytes = null;
        if (replaceInheritance)
        {
            Check(f.Original.Mode.ReturningAtStartup, "The existing runtime still classifies this user as returning");
            Check((await ReadRecords()).GetProperty("choice").GetString() == "on", "The installed account first inherits on");
            using var store = new LocalRecordsStore(root, f.Original.Host!.CurrentContext!);
            Check(store.Read().InheritedSetupChoice, "Inheritance has its own durable source");
            inheritedBytes = File.ReadAllBytes(RecordsChoicePath(root, store));
            File.Delete(completedPath);
            if (restartBeforeFinish)
            {
                var owner = f.Original.Host.CurrentContext!;
                guide.Dispose();
                await native.DisposeAsync();
                f.Original.Candidate!.Dispose();
                await RestartForRecords(f, owner, inheritedBytes, onlineOptOut: true);
                return;
            }
            await Call("onboarding.read");
        }
        await Call("onboarding.saveProgress", "summary");
        Check(completed || new FirstUseCompletionStore(root).Read() is null, "Summary persistence is not completion");
        if (matrixOutcome is { } outcome)
        {
            var owner = f.Original.Host!.CurrentContext!;
            await CheckOnlineRecordsOutcome(root, owner, omitRecordsModule, outcome,
                async (selected, error) =>
                {
                    await Call("onboarding.read");
                    await Call("onboarding.finish", "summary", expectedError: error, matrixChoice: selected);
                }, ReadRecords);
            guide.Dispose();
            await native.DisposeAsync();
            f.Original.Candidate!.Dispose();
            if (retryColdAccountChoice)
            {
                using var store = new LocalRecordsStore(root, owner);
                var choicePath = RecordsChoicePath(root, store);
                if (corruptAccountSource)
                {
                    var choice = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(choicePath))!.AsObject();
                    choice["source"] = "unknown-source";
                    File.WriteAllText(choicePath, choice.ToJsonString());
                }
                var bytes = File.ReadAllBytes(choicePath);
                await RestartForRecords(f, owner, bytes, onlineOptOut: true, retryPendingAccountChoice: true,
                    corruptAccountSource: corruptAccountSource);
                return;
            }
            var success = outcome is RecordsOutcome.Success or RecordsOutcome.Retry;
            var accountPending = !omitRecordsModule && outcome == RecordsOutcome.ReceiptLocked;
            await RestartForRecords(f, owner, null, onlineOptOut: false,
                expectDeviceOptOut: success && omitRecordsModule,
                verifyColdSettings: success && !omitRecordsModule ? "off" : accountPending ? "unknown" : "defaultOn");
            return;
        }
        if (corruptDevice)
        {
            await CheckDevicePause(root, f.Original.Candidate!, native, f.Original.Host!.CurrentContext!, ReadRecords
#if DEBUG
                , failWhilePaused ? async () => { await Call("onboarding.finish", "summary", expectedError: "firstUse.storage_unavailable"); } : null
#endif
                );
            return;
        }
        if (confirmColdIdentity)
        {
            await Call("onboarding.finish", "summary");
            Check(File.ReadAllBytes(completedPath).SequenceEqual(completedBytes!), "The online switch keeps the completed local receipt");
            var owner = f.Original.Host!.CurrentContext!;
            guide.Dispose();
            await native.DisposeAsync();
            f.Original.Candidate!.Dispose();
            if (repairRecoveredDeviceChoice.HasValue)
            {
                Check(new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Off,
                    "The completed local guide first binds the device opt-out");
                File.WriteAllText(completedPath, "damaged receipt");
            }
            await RestartForRecords(f, owner, null, onlineOptOut: false, expectDeviceOptOut: true, confirmColdIdentity: true,
                repairRecoveredDeviceChoice: repairRecoveredDeviceChoice, corruptSetupBinding: corruptSetupBinding);
            return;
        }
        if (omitRecordsModule)
        {
            Check(f.Original.Candidate is { LocalRecordsModuleAbsent: true }, "The installed runtime has no records module");
            var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
            var device = new FirstUseLocalRecordsChoiceStore(root);
            Check(device.Read() == FirstUseLocalRecordsChoice.Missing &&
                !Directory.Exists(Path.Combine(root, "gameplay-records-v1")), "Installation does not persist a records choice");
            if (choiceFixture == RecordsChoiceFixture.NoModuleDeviceLocked)
            {
                using var held = new FileStream(devicePath + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                await Call("onboarding.finish", "summary", expectedError: "firstUse.storage_unavailable");
                Check(!File.Exists(devicePath) && !File.Exists(completedPath) && new FirstUseCompletionStore(root).Read() is null,
                    "A failed device choice leaves no file or completion receipt");
                return;
            }

            await Call("onboarding.finish", "summary");
            Check(new FirstUseCompletionStore(root).Read() is { Mode: "online", Unconfirmed: false } &&
                latest.GetProperty("completed").GetProperty("mode").GetString() == "online" &&
                device.Read() == FirstUseLocalRecordsChoice.Off, "Online completion binds the device opt-out to its receipt");
            var owner = f.Original.Host!.CurrentContext!;
            guide.Dispose();
            await native.DisposeAsync();
            f.Original.Candidate!.Dispose();
            await RestartForRecords(f, owner, null, onlineOptOut: false, expectDeviceOptOut: true);
            return;
        }
        if (choiceFixture != RecordsChoiceFixture.None)
        {
            var owner = f.Original.Host!.CurrentContext!;
            using var store = new LocalRecordsStore(root, owner);
            var choicePath = RecordsChoicePath(root, store);
            Directory.CreateDirectory(Path.GetDirectoryName(choicePath)!);
            const string unavailable = "firstUse.storage_unavailable";
            switch (choiceFixture)
            {
                case RecordsChoiceFixture.Locked:
                    using (var held = new FileStream(Path.ChangeExtension(choicePath, ".lock"),
                               FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
                    {
                        await Call("onboarding.finish", "summary", expectedError: unavailable);
                        Check(!File.Exists(choicePath), "No account choice can be written while the writer lease is held");
                    }
                    ExpectNoCompletion();
                    guide.Dispose();
                    await native.DisposeAsync();
                    f.Original.Candidate!.Dispose();
                    await RestartForRecords(f, owner, null, onlineOptOut: false);
                    return;
                case RecordsChoiceFixture.ReadOnly:
                    File.WriteAllText(choicePath, """{"schemaVersion":99,"choice":"on","noticeShown":false}""");
                    var readOnlyBytes = File.ReadAllBytes(choicePath);
                    await Call("onboarding.finish", "summary", expectedError: unavailable);
                    ExpectNoCompletion();
                    Check(File.ReadAllBytes(choicePath).SequenceEqual(readOnlyBytes), "Unknown choice schema is preserved byte for byte");
                    return;
                case RecordsChoiceFixture.DefaultOn:
                    await ReadRecords();
                    using (var writer = new LocalRecordsStore(root, owner))
                    {
                        writer.Acquire();
                        writer.EnsureChoice(writer.Read());
                    }
                    Check(store.Read().Choice == "defaultOn", "The prior choice is the upgrade default");
                    break;
                case RecordsChoiceFixture.Unconfirmed:
                    File.WriteAllText(choicePath, "{");
                    Check(store.Read() is { Choice: "unknown", ChoiceConfirmed: false }, "The damaged account choice requires confirmation");
                    break;
                case RecordsChoiceFixture.LegacyExplicitOn:
                    File.WriteAllText(choicePath, """{"schemaVersion":1,"choice":"on","noticeShown":true}""");
                    var legacyBytes = File.ReadAllBytes(choicePath);
                    var legacySettings = await ReadRecords();
                    Check(legacySettings.GetProperty("choice").GetString() == "on" &&
                        legacySettings.GetProperty("enabled").GetBoolean(), "A legacy choice without either field is explicit");
                    await Call("onboarding.finish", "summary");
                    Check(new FirstUseCompletionStore(root).Read()?.Mode == "online" &&
                        store.Read() is { Choice: "on", ChoiceConfirmed: true, Enabled: true } &&
                        File.ReadAllBytes(choicePath).SequenceEqual(legacyBytes), "Onboarding preserves the legacy explicit choice");
                    return;
                case RecordsChoiceFixture.ExplicitOn:
                    if (settingsAfterCompletion)
                    {
                        await Call("onboarding.finish", "summary");
                        Check(store.Read() is { Choice: "off", ChoiceConfirmed: true } &&
                            new FirstUseCompletionStore(root).Read() is not null, "The first guide finished with an opt-out");
                    }
                    var settings = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.setEnabled", Id(),
                        native.Generation, new { enabled = true }, owner));
                    Check(settings.Response.Status == "ok" && store.Read() is { Choice: "on", InheritedSetupChoice: false },
                        "The settings bridge has persisted an explicit opt-in");
                    var explicitBytes = File.ReadAllBytes(choicePath);
                    if (settingsAfterCompletion)
                    {
                        // Reopen the guide after losing only the historical receipt.
                        File.Delete(completedPath);
                        await Call("onboarding.read");
                        await Call("onboarding.saveProgress", "summary");
                    }
                    await Call("onboarding.finish", "summary");
                    Check(new FirstUseCompletionStore(root).Read()?.Mode == "online" &&
                        store.Read().Choice == "on" && File.ReadAllBytes(choicePath).SequenceEqual(explicitBytes),
                        "Online completion preserves the explicit settings opt-in without rewriting it");
                    return;
            }
        }
        await Call("onboarding.finish", "summary");
        var completedMode = completed && !replaceInheritance ? "local" : "online";
        Check(new FirstUseCompletionStore(root).Read()?.Mode == completedMode &&
            latest.GetProperty("completed").GetProperty("mode").GetString() == completedMode, "Actual product receipt survives reopen");
        if (completed && !replaceInheritance)
            Check(File.ReadAllBytes(completedPath).SequenceEqual(completedBytes!), "Switching online never rewrites historical completion bytes");
        async Task<JsonElement> ReadRecords() =>
            (await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
                native.Generation, new { }, f.Original.Host!.CurrentContext!))).Response.Payload;
        if (omitOnlineChoice)
        {
            var settings = await ReadRecords();
            Check(settings.GetProperty("choice").GetString() == "on" && settings.GetProperty("enabled").GetBoolean(),
                "Online finish without a choice leaves inherited recording enabled");
            using var store = new LocalRecordsStore(root, f.Original.Host!.CurrentContext!);
            Check(store.Read().InheritedSetupChoice && File.ReadAllBytes(RecordsChoicePath(root, store)).SequenceEqual(inheritedBytes!),
                "Online finish without a choice leaves the choice file unchanged");
        }
        else if (recordsChoice.HasValue)
        {
            var owner = f.Original.Host!.CurrentContext!;
            var settings = await ReadRecords();
            Check(settings.GetProperty("choice").GetString() == "off" && !settings.GetProperty("enabled").GetBoolean() &&
                !settings.GetProperty("noticePending").GetBoolean(), "The installed account has an explicit opt-out without a notice");
            using var store = new LocalRecordsStore(root, owner);
            var saved = store.Read();
            Check(!saved.Enabled, "The off choice is durable and disables recording");
            if (choiceFixture == RecordsChoiceFixture.Unconfirmed)
                Check(saved is { Choice: "off", ChoiceConfirmed: true, SetupChoiceUnconfirmed: false, NoticeShown: true },
                    "An explicit guide choice durably resolves account confirmation");
            Check(saved.InheritedSetupChoice == (completed && !replaceInheritance),
                "Only a device-derived account choice keeps the setup source");
            if (failDeviceFinish || replaceInheritance)
            {
                var directory = Path.Combine(root, "gameplay-records-v1", store.OwnerHash);
                Check(new[] { "records.jsonl", "ships.json", "legs.jsonl" }.All(name => !File.Exists(Path.Combine(directory, name))),
                    "The explicit online opt-out leaves no detailed records");
            }
            Check(File.Exists(Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName)) == (completed || failDeviceFinish),
                "Only the device-mode finish writes the device choice before the receipt");
        }
        if (returningSetting is { } enabled)
        {
            var owner = f.Original.Host!.CurrentContext!;
            var result = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.setEnabled", Id(),
                native.Generation, new { enabled }, owner));
            Check(result.Response.Payload.GetProperty("choice").GetString() == (enabled ? "on" : "off"),
                "The user explicitly changed detailed records in settings");
            using var store = new LocalRecordsStore(root, owner);
            var bytes = File.ReadAllBytes(RecordsChoicePath(root, store));
            var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
            var deviceBytes = verifyReturningDevice ? File.ReadAllBytes(devicePath) : null;
            guide.Dispose();
            await native.DisposeAsync();
            f.Original.Candidate!.Dispose();
            await RestartForRecords(f, owner, bytes, onlineOptOut: false, expectedEnabled: enabled);
            if (deviceBytes is not null)
                Check(File.ReadAllBytes(devicePath).SequenceEqual(deviceBytes), "Returning startup keeps device choice bytes");
        }
        if (!resume) return;
        var browser = f.Original.BrowserOpens;
        var tokens = f.Original.Transport.TokenRequests;
        await Call("onboarding.execute", action: "applyMode");
        Check(f.Original.Mode.HasInstalledOnlineAccount && f.Original.Transport.TokenRequests == tokens && installations == 1,
            "Re-entering an online guide keeps its installed original account without a second login or installation");
        Check((await f.Original.Mode.ApplyOfflineAsync(f.Original.Mode.Current.Revision, Id(), native.Generation)).State == "offline",
            "Only explicit offline selection suspends the online account");
        await Call("onboarding.read");
        await Call("onboarding.execute", action: "applyMode");
        Check(f.Original.Mode.RetainsOnlineReviewSession && f.Original.Transport.Revokes == 0,
            "Re-entering setup suspends original online business and retains login");
        await Call("onboarding.execute", action: "login");
        Check(f.Original.BrowserOpens == browser && f.Original.Transport.TokenRequests == tokens + 1,
            "Explicit resume refreshes the original retained credential, with no new browser");
        await ConfirmOnline();
        await Call("onboarding.read");
        await Call("onboarding.execute", "online", "reviewOnlineChoices");
        await Call("onboarding.saveProgress", "summary");
        await Call("onboarding.finish", "summary");
        Check(installations == 2 && f.Original.Mode.HasInstalledOnlineForCompletion && f.Original.Transport.Revokes == 0 &&
            f.Original.Vault.LoadActiveAccountKey() is not null, "Retained guide finishes on the second unique Native graph without sign-out");

        void ExpectNoCompletion() =>
            Check(!File.Exists(completedPath) && new FirstUseCompletionStore(root).Read() is null,
                "Failed account choice leaves no onboarding completion receipt");
    }

    private static string RecordsChoicePath(string root, LocalRecordsStore store) =>
        Path.Combine(root, "gameplay-records-v1", store.OwnerHash, "records.jsonl.choice");

    private static async Task RestartForRecords(Fixture f, BridgeAccountContext owner, byte[]? choiceBytes,
        bool onlineOptOut, bool expectedEnabled = false, bool expectDeviceOptOut = false,
        bool confirmColdIdentity = false, string? verifyColdSettings = null, bool retryPendingAccountChoice = false,
        bool corruptAccountSource = false, bool? repairRecoveredDeviceChoice = null, bool corruptSetupBinding = false)
    {
        var root = f.Original.Local.Root;
        var startup = new FirstUseStartupReader(root, () => new("fresh", "0.7.2"));
        var endpoint = new Uri("https://synthetic.example.invalid/");
        var oauth = new OAuthPkceClient(new ScmHttpClient(f.Original.Transport), f.Original.Vault,
            new("synthetic-scm", endpoint, endpoint, endpoint, "synthetic-client", "synthetic-resource",
                "openid profile.read offline_access", "/callback"),
            authorizationBrowser: _ => throw new InvalidOperationException("Restart must not open a browser"));
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(root, "cold-profile")),
            "synthetic", () => "Pilot-Example");
        using var account = AccountBridgeRuntime.CreateAccountBusinessRuntime(host, root, null, false, null);
        await AccountBridgeRuntime.CreateWithFirstUseModeAsync(root, _ => Task.FromResult(account));
        var mode = account.FirstUseMode!;
        await using var native = new NativeAccountRuntimeBinding(account);
        using var store = new LocalRecordsStore(root, owner);
        var choicePath = RecordsChoicePath(root, store);
        var current = await native.DispatchAsync(BridgeEnvelope.Request("account.getCurrent", Id(),
            native.Generation, new { schemaVersion = 1 }));
        Check(current.Response.Status == "ok" && mode.HasInstalledOnlineAccount && host.CurrentContext == owner,
            "A new runtime restores the same installed account");
        if (repairRecoveredDeviceChoice is { } enabled)
        {
            await CheckRecoveredDevicePause(root, mode, native, account, owner, store, choicePath, enabled);
            return;
        }
        if (confirmColdIdentity)
        {
            var receipts = new FirstUseCompletionStore(root);
            var before = receipts.Read();
            var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
            var deviceBytes = File.ReadAllBytes(devicePath);
            var coldReview = await mode.ReadOnlineIdentityAsync(mode.Current.Revision);
            Check(before is { Mode: "local", Unconfirmed: false } &&
                coldReview is { State: "installedReviewRequired", ConfirmationKey: not null },
                "The cold online installation needs explicit review of the previous local receipt");
            var observedIntermediate = false;
            receipts.CommittedProbe = () =>
            {
                Check(receipts.Read() is { Unconfirmed: true } &&
                    new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Off,
                    "An identity receipt in mid-commit still proves the earlier setup choice");
                observedIntermediate = true;
            };
            mode.ColdCompletionHistory = receipts;
            Check((await mode.ConfirmOnlineIdentityAsync(mode.Current.Revision, coldReview.ConfirmationKey!)).State == "boundOnlineIdentity" &&
                observedIntermediate, "Cold online identity was explicitly confirmed");
            var after = receipts.Read();
            Check(after is { Mode: "online", Unconfirmed: false } && after.OperationId != before!.OperationId &&
                after.SetupOperationId == before.OperationId &&
                File.ReadAllBytes(devicePath).SequenceEqual(deviceBytes), "The new receipt keeps the original device binding");
            CheckRollback0721Receipt(root, after!);
            if (corruptSetupBinding)
            {
                var bindingPath = FirstUseSetupBindingStore.PathFor(root, after!.OperationId);
                Check(File.Exists(bindingPath) && !File.Exists(choicePath), "The setup binding exists before corruption and the account has no choice");
                File.WriteAllText(bindingPath, "damaged setup binding");
                Check(new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Unconfirmed,
                    "An unreadable setup binding pauses an existing device choice");
                await ExpectColdRecordsPause(native, account, owner, choicePath);
                Check(!File.Exists(choicePath), "The pause does not persist a default choice");
                return;
            }
        }
        if (expectDeviceOptOut)
        {
            Check(!File.Exists(choicePath), "The reinstalled account starts without a choice of its own");
            var settings = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
                native.Generation, new { }, owner));
            Check(settings.Response.Status == "ok" && settings.Response.Payload.GetProperty("choice").GetString() == "off" &&
                !settings.Response.Payload.GetProperty("enabled").GetBoolean() &&
                !settings.Response.Payload.GetProperty("noticePending").GetBoolean() &&
                store.Read() is { Choice: "off", Enabled: false, InheritedSetupChoice: true },
                "The restored account inherits the device opt-out without recording or an upgrade notice");
            CheckNoDetailedRecords(InstalledRecords(account), owner, Path.GetDirectoryName(choicePath)!);
            return;
        }
        if (verifyColdSettings is { } expectedChoice)
        {
            var settings = (await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
                native.Generation, new { }, owner))).Response.Payload;
            Check(settings.GetProperty("choice").GetString() == expectedChoice &&
                settings.GetProperty("enabled").GetBoolean() == (expectedChoice == "defaultOn"),
                "Cold startup retains the effective choice after completion or failure");
            Check((new FirstUseCompletionStore(root).Read() is not null) == (expectedChoice == "off"),
                "Cold startup has a completion receipt only after a successful finish");
            return;
        }
        if (choiceBytes is null)
        {
            Check(startup.Read() is { Eligibility: "firstUse", Reason: "resume" } &&
                !mode.ReturningAtStartup && new FirstUseCompletionStore(root).Read() is null,
                "Restart resumes onboarding after the failed account choice");
            Check(store.Read().Choice != "on", "Restart did not persist an explicit opt-in");
            return;
        }
        if (!onlineOptOut)
        {
            Check(startup.Read().Eligibility == "returning", "Ordinary startup is returning");
            var settings = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
                native.Generation, new { }, owner));
            var saved = store.Read();
            Check(settings.Response.Payload.GetProperty("enabled").GetBoolean() == expectedEnabled &&
                saved.Choice == (expectedEnabled ? "on" : "off") && !saved.InheritedSetupChoice &&
                File.ReadAllBytes(choicePath).SequenceEqual(choiceBytes),
                "Returning startup without the guide preserves the explicit setting and choice bytes");
            return;
        }

        var beforeFinish = store.Read();
        Check((corruptAccountSource
                ? beforeFinish is { Choice: "unknown", ChoiceConfirmed: false, SetupChoiceUnconfirmed: true, Enabled: false }
                : retryPendingAccountChoice
                ? beforeFinish is { Choice: "on", OnboardingOperationId: not null, ChoiceConfirmed: false, Enabled: false }
                : beforeFinish.InheritedSetupChoice) &&
            File.ReadAllBytes(choicePath).SequenceEqual(choiceBytes),
            "The restarted account retains the previous file and distinguishes its source before finishing");
        if (corruptAccountSource) await ExpectColdRecordsPause(native, account, owner, choicePath);
        using var application = new ApplicationPreferencesBridgeDispatcher(new ApplicationPreferencesStore(root),
            new LocalDeviceSetupReaderTests.Startup(), () => mode.ControlGeneration);
        using var overlay = new OverlayBridgeDispatcher(new OverlaySettingsStore(root), new OverlayWorkspaceStore(root),
            () => mode.ControlGeneration, () => throw new Exception("Device read consulted account"),
            new LocalDeviceSetupReaderTests.Native());
        using var notices = new NotificationSettingsBridgeDispatcher(root, () => mode.ControlGeneration);
        using var reminder = new ContinuousPlayReminderRuntime(root,
            () => throw new Exception("Device read sampled game"), new LocalDeviceSetupReaderTests.ReminderSink());
        account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
        using var guide = new FirstUseBridgeDispatcher(root, account, native, startup, new ProductNoPicker(),
            _ => throw new InvalidOperationException("The restored account does not need installation"), () => "en");
        var receipt = new FirstUseCompletionStore(root);
        Check(receipt.Read() is null && !mode.ReturningAtStartup, "The restart resumes the unfinished guide with no receipt");
        var identity = await mode.ReadOnlineIdentityAsync(mode.Current.Revision);
        Check(identity is { State: "installedReviewRequired", ConfirmationKey: not null }, "The restored account needs explicit review");
        Check((await mode.ConfirmOnlineIdentityAsync(mode.Current.Revision, identity.ConfirmationKey!)).State == "boundOnlineIdentity" &&
            receipt.Read() is null, "Identity review leaves first-use completion to the guide");
        var device = await account.FirstUseDeviceReview!.ReadAsync();
        if (device.State != "reviewed")
            Check((await account.FirstUseDeviceReview.ConfirmAsync(device.ReviewKey!,
                ["application", "overlay", "notifications", "playReminder"])).State == "reviewed", "The device review is ready");
        var read = (await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.read", Id(), mode.ControlGeneration,
            new { schemaVersion = 1 }))).Response;
        Check(read.Status == "ok", "Read the resumed guide");
        var facts = read.Payload.GetProperty("facts");
        var checkpoint = new { step = "summary", mode = "online", sourceKey = facts.GetProperty("sourceKey").GetString(),
            evidenceKey = facts.GetProperty("evidenceKey").GetString() };
        var progress = (await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.saveProgress", Id(), mode.ControlGeneration,
            new { schemaVersion = 1, expectedStateKey = read.Payload.GetProperty("stateKey").GetString(), checkpoint }))).Response;
        Check(progress.Status == "ok", "Save the resumed guide summary");
        var finished = (await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.finish", Id(), mode.ControlGeneration,
            new { schemaVersion = 1, expectedStateKey = progress.Payload.GetProperty("stateKey").GetString(), checkpoint,
                localRecordsEnabled = false }))).Response;
        Check(finished.Status == "ok" && receipt.Read()?.Mode == "online", "The resumed guide completes online");
        var records = (await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
            native.Generation, new { }, owner))).Response.Payload;
        var savedChoice = store.Read();
        Check(records.GetProperty("choice").GetString() == "off" && !records.GetProperty("enabled").GetBoolean() &&
            !records.GetProperty("noticePending").GetBoolean() && savedChoice.Choice == "off" && !savedChoice.InheritedSetupChoice,
            "The restarted account saves the explicit opt-out, disables recording, and shows no notice");
        Check(new[] { "records.jsonl", "gameplay.jsonl", "ships.json", "legs.jsonl" }.All(name =>
            !File.Exists(Path.Combine(Path.GetDirectoryName(choicePath)!, name))), "No detailed records are written");
    }

    internal static async Task RunReturningUsageMode()
    {
        foreach (var kind in new[] { "legacy", "device", "resume", "update", "completed", "fresh", "unknown" })
        {
            var root = Path.Combine(Path.GetTempPath(), "starbridge-first-use-account-stop", Id());
            Directory.CreateDirectory(root);
            if (kind == "legacy") File.WriteAllText(Path.Combine(root, "desktop.config"), "synthetic old use");
            if (kind is "device" or "resume")
            {
                new ApplicationPreferencesStore(root).Save(ApplicationPreferencesSnapshot.Default with { Revision = 1 });
                Directory.CreateDirectory(Path.Combine(root, "gameplay-time-local-v1"));
            }
            var local = new LocalFirstUseStore(root);
            if (kind == "resume") local.SaveProgress(0, Id(), new("log", "local", null, null, null), () => true);
            if (kind == "completed") new FirstUseCompletionStore(root).Save(null, Id(), "local", Id(), "synthetic-source-0001", () => true);
            var receipt = new FirstUseCompletionStore(root).Read();
            var startup = new FirstUseStartupReader(root, () => kind == "unknown" ? null : new(kind == "update" ? "update" : "fresh", "0.7.2"));
            var expected = kind is "resume" or "fresh" ? "firstUse" : kind == "unknown" ? "unknown" : "returning";
            var reason = kind switch { "resume" => "resume", "fresh" => "freshInstallation", "unknown" => "installationUnknown",
                "update" => "updateInstallation", "completed" => "completedSetup", _ => "previousUse" };
            Check(startup.Read() == new FirstUseStartupObservation(expected, reason, kind == "resume"), "Startup fixture " + kind + ": " + startup.Read());
            using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture(0, sharedRoot: root, initializeLocalState: false));
            // Ordinary owners write after the one startup observation.
            await f.Original.Prepare();
            f.Original.Clock.AllowTimers = true;
            var account = f.Original.Local.Runtime;
            var appStore = new ApplicationPreferencesStore(root);
            using var application = new ApplicationPreferencesBridgeDispatcher(appStore, new LocalDeviceSetupReaderTests.Startup(), () => f.Original.Mode.ControlGeneration);
            using var overlay = new OverlayBridgeDispatcher(new OverlaySettingsStore(root), new OverlayWorkspaceStore(root),
                () => f.Original.Mode.ControlGeneration, () => throw new Exception("Unexpected account read"), new LocalDeviceSetupReaderTests.Native());
            using var notices = new NotificationSettingsBridgeDispatcher(root, () => f.Original.Mode.ControlGeneration);
            using var reminder = new ContinuousPlayReminderRuntime(root, () => throw new Exception("Unexpected game sample"), new LocalDeviceSetupReaderTests.ReminderSink());
            account.ConfigureFirstUseDeviceSetup(application, overlay, notices, reminder);
            await using var native = new NativeAccountRuntimeBinding(account);
            var logPath = Path.Combine(root, "install", "LIVE", "Game.log");
            var installations = 0;
            Action<AccountBridgeRuntime> configure = owner => { Check(ReferenceEquals(owner, f.Original.Candidate), "Original graph only"); installations++; };
            using var guide = new FirstUseBridgeDispatcher(root, account, native, startup, new ProductNoPicker(logPath), configure, () => "en");
            using var review = new FirstUseOnlineReviewBridgeDispatcher(f.Original.Mode, () => f.Original.Mode.ControlGeneration);
            using var install = new FirstUseOnlineInstallationBridgeDispatcher(f.Original.Mode, native, configure);
            BridgeEnvelope Request(string name, object body) => BridgeEnvelope.Request(name, Id(), f.Original.Mode.ControlGeneration, body);
            async Task<JsonElement> Read()
            {
                var reply = (await guide.DispatchAsync(Request("onboarding.read", new { schemaVersion = 1 }))).Response;
                Check(reply.Status == "ok" && reply.Payload.GetProperty("facts").GetProperty("eligibility").GetString() == expected, "Stable projected classification " + kind);
                return reply.Payload;
            }
            async Task<BridgeEnvelope> Action(string action, string step = "mode")
            {
                var read = await Read(); var facts = read.GetProperty("facts");
                return (await guide.DispatchAsync(Request("onboarding.execute", new { schemaVersion = 1,
                    expectedStateKey = read.GetProperty("stateKey").GetString(), action,
                    checkpoint = new Dictionary<string, object?> { ["step"] = step, ["mode"] = "online", ["sourceKey"] = facts.GetProperty("sourceKey").GetString(), ["evidenceKey"] = facts.GetProperty("evidenceKey").GetString() } }))).Response;
            }
            Task<BridgeDispatchBatch> Review(string action, string? key = null) => review.DispatchAsync(Request("onboarding.onlineReview.v2." + action,
                key is null ? (object)new { schemaVersion = 2, revision = f.Original.Mode.Current.Revision }
                : new { schemaVersion = 2, revision = f.Original.Mode.Current.Revision, confirmationKey = key })).AsTask();
            Task<BridgeDispatchBatch> Install() => install.DispatchAsync(Request(FirstUseOnlineInstallationBridgeDispatcher.InstallRequest,
                new { schemaVersion = 1, revision = f.Original.Mode.Current.Revision })).AsTask();
            await Read();
            File.WriteAllText(Path.Combine(root, "application-behavior.json"), "synthetic later device write");
            Check(startup.Read().Eligibility == expected && startup.Read().Reason == reason, "Later device writes cannot reclassify startup");
            if (expected != "returning")
            {
                Check((await Action("applyMode")).Error?.Code == "firstUse.evidence_required", "Unfinished and unknown users cannot skip log identity");
                Console.WriteLine("PASS R4 projection: " + kind + " -> " + expected + "/" + reason);
                continue;
            }
            Check((await Review("begin")).Response.Status == "ok", "Returning user can begin through onlineReview without completion");
            Check((await Review("cancel")).Response.Status == "ok", "Returning user can cancel pending mode");
            var applied = await Action("applyMode");
            Check(applied.Status == "ok", "Returning user can begin through product mode action: " + applied.Error?.Code);
            Check((await Install()).Response.Status != "ok" && installations == 0, "No install before authentication and identity");
            Check((await Action("login")).Status == "ok", "Explicit login uses original offline fixture transport");
            var identity = (await Review("review")).Response.Payload.GetProperty("identity");
            Check(identity.GetProperty("state").GetString() == "needsLocalIdentity" && identity.GetProperty("confirmationKey").ValueKind == JsonValueKind.Null,
                "Returning classification cannot grant missing local identity");
            Check((await Install()).Response.Status != "ok" && installations == 0, "Login alone cannot install");
            Directory.CreateDirectory(Path.GetDirectoryName(logPath)!);
            File.WriteAllText(logPath, $"<{DateTimeOffset.UtcNow.AddMinutes(-1):yyyy-MM-dd'T'HH:mm:ss.fff'Z'}> nickname=\"Pilot-Example\" playerGEID=100\n");
            Check((await Action("selectLog", "log")).Status == "ok", "Explicit log selection");
            Check((await Action("refresh", "identity")).Status == "ok", "Actual local evidence refresh");
            Check((await Action("confirmHandle", "identity")).Status == "ok", "Explicit local identity confirmation");
            Check((await Install()).Response.Status != "ok" && installations == 0, "Local identity alone cannot install");
            identity = (await Review("review")).Response.Payload.GetProperty("identity");
            Check((await Review("confirm", identity.GetProperty("confirmationKey").GetString())).Response.Status == "ok", "Explicit authoritative online confirmation");
            Check((await Install()).Response.Status == "ok" && installations == 1 && f.Original.Mode.HasInstalledOnlineForCompletion,
                "Original installation route works without an invented completion");
            var offline = await f.Original.Mode.ApplyOfflineAsync(f.Original.Mode.Current.Revision, Id(), native.Generation);
            Check(offline.State == "offline" && f.Original.Mode.LocalMode().Active,
                "Internal retirement returns the installed runtime to local sources");
            await Read();
            Check(new FirstUseCompletionStore(root).Read() == receipt, "Usage mode does not create or replace completion");
            Console.WriteLine("PASS R4 projection and actual mode/onlineReview/onlineInstallation round trip: " + kind + " -> " + expected + "/" + reason);
        }
    }
    private sealed class ProductNoPicker(string? path = null) : IFirstUseLogPicker
    { public Task<string?> PickAsync(string locale, CancellationToken token) => path is null
        ? throw new Exception("Unexpected picker") : Task.FromResult<string?>(path); }
}

