using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Reminders;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

// D1726: a sign-in stopped by the SCM game identity names why, keeps the browser
// authorization for the retry after verification, and leaves no statistics
// setting pending behind it. The identity gate itself is unchanged.
internal static partial class FirstUseBusinessOwnerTests
{
    private static async Task SignInNamesIdentityStop(string status, string code)
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.IdentityStatus = status;
        f.Original.Transport.IdentityVerified = false;
        f.Original.Transport.Capabilities = ["profile.read", "game_identity.verify"];
        await f.Original.Prepare();
        var mode = f.Original.Mode;
        var store = PendingLogSetup(f.Original.Local.Root);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        using var device = new SignInDevice(f);
        using var guide = SignInGuide(f, native);

        var blocked = await SignIn(guide, mode);
        Check(blocked.Response.Error?.Code == code,
            $"{status} must be named. expected={code} actual={blocked.Response.Error?.Code}");
        Check(mode.Current.State == "signInRequired" && mode.HasAuthenticatedOnlineCandidate &&
            !mode.HasInstalledOnlineAccount && f.Original.BrowserOpens == 1,
            "The authorized sign-in is kept and nothing is installed.");
        Check(store.Read() is { LogSetupPending: false } saved &&
            saved.Sources.Single(value => value.SourceKey == saved.SelectedSourceKey).ListeningEnabled == true,
            "A blocked sign-in must not leave the statistics setting pending.");

        Check((await SignIn(guide, mode)).Response.Error?.Code == code,
            "Retrying without a verification stays blocked.");
        // Only SCM itself settles a pending verification; the others use the real commands.
        if (status == "PENDING")
            (f.Original.Transport.IdentityStatus, f.Original.Transport.IdentityVerified) = ("VERIFIED", true);
        else await VerifyHeldSignIn(f, store);
        var retry = await SignIn(guide, mode);
        Check(retry.Response.Status == BridgeResponseStatuses.Ok && mode.Current.State == "online",
            $"The verified account signs in. error={retry.Response.Error?.Code} mode={mode.Current.State}");
        Check(f.Original.BrowserOpens == 1, "Continuing must not open the browser again.");
    }

    private static async Task SignInKeepsStoppedListening()
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.IdentityStatus = "UNVERIFIED";
        f.Original.Transport.IdentityVerified = false;
        f.Original.Transport.Capabilities = ["profile.read", "game_identity.verify"];
        await f.Original.Prepare();
        var store = PendingLogSetup(f.Original.Local.Root);
        var before = store.Read();
        store.SetListening(before.Revision, Id(), before.SelectedSourceKey!, false, () => true);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        using var device = new SignInDevice(f);
        using var guide = SignInGuide(f, native);
        await SignIn(guide, f.Original.Mode);
        var after = store.Read();
        Check(after.Sources.Single(value => value.SourceKey == after.SelectedSourceKey).ListeningEnabled == false,
            "Signing in must not restart listening the user stopped.");
        Check(!after.LogSetupPending, "The statistics setting is still finished.");
    }

    // The real verification commands on the held sign-in, with a log selected.
    private static async Task VerifyHeldSignIn(Fixture f, LocalFirstUseStore store)
    {
        Check(store.Read().SelectedSourceKey is not null, "The user has a log selected.");
        var wire = new FirstUseGameIdentityTests.Wire(f.Original.Transport);
        f.Original.Transport.GameIdentityRequest = wire.Send;
        using var review = new FirstUseOnlineReviewBridgeDispatcher(f.Original.Mode, () => 71);
        async Task<string?> Send(string name, object payload)
        {
            var reply = await review.DispatchAsync(BridgeEnvelope.Request(name, Id(), 71, payload), default);
            Check(reply.Response.Error is null, $"{name} must be admitted. error={reply.Response.Error?.Code}");
            return reply.Response.Payload.GetProperty("outcome").GetString();
        }
        var revision = f.Original.Mode.Current.Revision;
        var profiles = new List<Uri>();
        f.Original.ProfileOpened = profiles.Add;
        var opened = await review.DispatchAsync(BridgeEnvelope.Request(
            FirstUseOnlineReviewBridgeDispatcher.GameIdentityOpenProfile, Id(), 71, new { schemaVersion = 1, revision }), default);
        Check(opened.Response.Error is null && opened.Response.Payload.GetProperty("opened").GetBoolean() &&
            profiles.Single().AbsoluteUri == "https://robertsspaceindustries.com/account/profile",
            "A selected log must not block opening the profile page.");
        Check(await Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityRequestCode,
            new { schemaVersion = 1, revision, gameName = "Other-Pilot" }) == "identityChanged" && wire.Codes == 0,
            "No code is requested for a Handle other than the one in the game log.");
        var outcome = await Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityRequestCode,
            new { schemaVersion = 1, revision, gameName = "Pilot-Example" });
        Check(outcome == "issued", $"A selected log must not block the verification code. outcome={outcome}");
        Check(await Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityVerify,
            new { schemaVersion = 1, revision, gameName = "Other-Pilot", contact = "fixture-first-use-private-contact" }) == "identityChanged" &&
            wire.Verifies == 0, "Another Handle is never submitted.");
        outcome = await Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityVerify,
            new { schemaVersion = 1, revision, gameName = "Pilot-Example", contact = "fixture-first-use-private-contact" });
        Check(outcome == "verified" && wire.Codes == 1 && wire.Verifies == 1,
            $"A selected log must not block the verification. outcome={outcome} codes={wire.Codes} verifies={wire.Verifies}");
    }

    // A code requested for one local identity is never submitted for the next one.
    private static async Task SignInCodeStaysWithItsIdentity()
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.IdentityStatus = "UNVERIFIED";
        f.Original.Transport.IdentityVerified = false;
        f.Original.Transport.Capabilities = ["profile.read", "game_identity.verify"];
        await f.Original.Prepare();
        var store = PendingLogSetup(f.Original.Local.Root);
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        using var device = new SignInDevice(f);
        using var guide = SignInGuide(f, native);
        await SignIn(guide, f.Original.Mode);
        var wire = new FirstUseGameIdentityTests.Wire(f.Original.Transport);
        f.Original.Transport.GameIdentityRequest = wire.Send;
        using var review = new FirstUseOnlineReviewBridgeDispatcher(f.Original.Mode, () => 71);
        var revision = f.Original.Mode.Current.Revision;
        async Task<string?> Send(string name, object payload) => (await review.DispatchAsync(
            BridgeEnvelope.Request(name, Id(), 71, payload), default)).Response.Payload.GetProperty("outcome").GetString();
        Task<string?> Code(string gameName) => Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityRequestCode,
            new { schemaVersion = 1, revision, gameName });
        Task<string?> Submit(string gameName) => Send(FirstUseOnlineReviewBridgeDispatcher.GameIdentityVerify,
            new { schemaVersion = 1, revision, gameName, contact = "fixture-first-use-private-contact" });
        Check(await Code("Pilot-Example") == "issued", "The first identity gets a code.");
        var state = store.Read();
        store.ConfirmIdentity(state.Revision, Id(), new(state.SelectedSourceKey!, Id(), "Other-Pilot",
            DateTimeOffset.UtcNow.AddMinutes(-1), "history", true, false), () => true);
        Check(await Submit("Pilot-Example") == "identityChanged" && await Submit("Other-Pilot") == "identityChanged" &&
            wire.Verifies == 0, "Neither identity can use a code requested before the change.");
        // From here on SCM is asked about, and confirms, the new Handle.
        wire.RequestedHandle = wire.VerifiedHandle = "Other-Pilot";
        Check(await Code("Other-Pilot") == "issued" && await Submit("Other-Pilot") == "verified" && wire.Verifies == 1,
            "The new identity verifies with its own code.");
    }

    // The user's screenshot from start to end: a selected log, an unverified SCM
    // account, the blocked sign-in, the verification, and the same sign-in going on
    // to finish. No fixture confirmation and no pending marker beforehand.
    private static async Task SignInFinishesSetupItConfirmed(bool stopped)
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.IdentityStatus = "UNVERIFIED";
        f.Original.Transport.IdentityVerified = false;
        f.Original.Transport.Capabilities = ["profile.read", "game_identity.verify"];
        await f.Original.Prepare();
        var root = f.Original.Local.Root;
        var store = new LocalFirstUseStore(root);
        var log = Path.Combine(root, "second", "LIVE", "Game.log");
        WriteIdentityLog(log);
        var selected = store.SelectSource(store.Read().Revision, Id(), log, "LIVE", () => true);
        if (stopped) selected = store.SetListening(selected.Revision, Id(), selected.SelectedSourceKey!, false, () => true);
        var before = selected.Sources.Single(value => value.SourceKey == selected.SelectedSourceKey);
        Check(before.ConfirmedProfileId is null && before.ListeningEnabled == (stopped ? false : null),
            "The new log starts unconfirmed.");
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        using var device = new SignInDevice(f);
        using var guide = SignInGuide(f, native);
        var blocked = await SignIn(guide, f.Original.Mode);
        Check(blocked.Response.Error?.Code == "firstUse.verification_required",
            $"SCM still blocks it. error={blocked.Response.Error?.Code}");
        var after = store.Read();
        var source = after.Sources.Single(value => value.SourceKey == after.SelectedSourceKey);
        Check(source.ConfirmedProfileId is not null, "The sign-in confirmed the log identity.");
        if (stopped) Check(source.ListeningEnabled == false, "Confirming again must not restart stopped listening.");
        else Check(source.ListeningEnabled == true, "The sign-in keeps the default listening choice.");
        Check(!after.LogSetupPending, "What the sign-in confirmed, it also finishes.");

        var mode = f.Original.Mode;
        Check(mode.HasAuthenticatedOnlineCandidate && !mode.HasInstalledOnlineAccount, "The sign-in is held, not installed.");
        await VerifyHeldSignIn(f, store);
        Check(!mode.HasInstalledOnlineAccount, "Verifying alone installs nothing.");
        var done = await SignIn(guide, mode);
        Check(done.Response.Status == BridgeResponseStatuses.Ok && mode.Current.State == "online" && mode.HasInstalledOnlineAccount,
            $"The verified sign-in finishes. error={done.Response.Error?.Code} mode={mode.Current.State}");
        Check(f.Original.BrowserOpens == 1, "The whole path opens the browser once.");
        var final = store.Read();
        Check(final.Sources.Single(value => value.SourceKey == final.SelectedSourceKey).ListeningEnabled == !stopped,
            "Finishing the sign-in keeps the listening choice.");
    }

    // An unused statistics choice made for one identity never reaches another one.
    private static async Task SignInKeepsOtherIdentityStatistics()
    {
        using var f = new Fixture(new FirstUseOnlineReturnTests.Fixture());
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.IdentityStatus = "UNVERIFIED";
        f.Original.Transport.IdentityVerified = false;
        f.Original.Transport.Capabilities = ["profile.read", "game_identity.verify"];
        await f.Original.Prepare();
        var root = f.Original.Local.Root;
        var store = new LocalFirstUseStore(root);
        var state = store.DeferLog(store.Read().Revision, Id(), () => true);
        state = store.SetDeferredStatistics(state.Revision, Id(), true, () => true);
        foreach (var handle in new[] { "Other-Pilot", "Pilot-Example" })
        {
            var log = Path.Combine(root, handle, "LIVE", "Game.log");
            WriteIdentityLog(log, handle);
            state = store.SelectSource(state.Revision, Id(), log, "LIVE", () => true);
            state = store.ConfirmIdentity(state.Revision, Id(), new(state.SelectedSourceKey!, Id(), handle,
                DateTimeOffset.UtcNow.AddMinutes(-1), "history", true, false), () => true);
        }
        Check(state.DeferredStatisticsAllowed == true && state.Profiles.Count > 1, "The unused choice has no owner.");
        var profile = state.ActiveProfileId!;
        var consent = new LocalGameplayTimeStore(root).Read(profile).Consent;
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        using var device = new SignInDevice(f);
        using var guide = SignInGuide(f, native);
        await SignIn(guide, f.Original.Mode);
        Check(store.Read() is { DeferredStatisticsAllowed: null, LogSetupPending: false } &&
            consent == GameplayRecordingConsent.Unknown &&
            new LocalGameplayTimeStore(root).Read(profile).Consent == consent,
            "The unowned choice is dropped and this identity is asked again.");
    }

    private static void WriteIdentityLog(string log, string handle = "Pilot-Example")
    {
        Directory.CreateDirectory(Path.GetDirectoryName(log)!);
        File.WriteAllText(log, $"<{DateTimeOffset.UtcNow.AddMinutes(-1):yyyy-MM-dd'T'HH:mm:ss.fff'Z'}> nickname=\"{handle}\" playerGEID=100\n");
    }

    // The state an earlier build left: identity confirmed, setup never finished.
    private static LocalFirstUseStore PendingLogSetup(string root)
    {
        var store = new LocalFirstUseStore(root);
        var state = store.Read();
        var log = state.Sources.Single(value => value.SourceKey == state.SelectedSourceKey).LogPath;
        WriteIdentityLog(log);
        store.ConfirmIdentity(state.Revision, Id(), new(state.SelectedSourceKey!, Id(), "Pilot-Example",
            DateTimeOffset.UtcNow.AddMinutes(-1), "history", true, false), () => true);
        Check(store.Read().LogSetupPending, "Fixture starts with an unfinished statistics setting.");
        return store;
    }

    // The product sets the device settings up before it creates the guide; so do these cases.
    private sealed class SignInDevice : IDisposable
    {
        private readonly ApplicationPreferencesBridgeDispatcher _application;
        private readonly OverlayBridgeDispatcher _overlay;
        private readonly NotificationSettingsBridgeDispatcher _notices;
        private readonly ContinuousPlayReminderRuntime _reminder;

        internal SignInDevice(Fixture f)
        {
            var root = f.Original.Local.Root;
            var mode = f.Original.Mode;
            _application = new(new ApplicationPreferencesStore(root), new LocalDeviceSetupReaderTests.Startup(),
                () => mode.ControlGeneration);
            _overlay = new(new OverlaySettingsStore(root), new OverlayWorkspaceStore(root), () => mode.ControlGeneration,
                () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.Native());
            _notices = new(root, () => mode.ControlGeneration);
            _reminder = new(root, () => throw new InvalidOperationException(), new LocalDeviceSetupReaderTests.ReminderSink());
            f.Original.Local.Runtime.ConfigureFirstUseDeviceSetup(_application, _overlay, _notices, _reminder);
        }

        public void Dispose()
        {
            _reminder.Dispose();
            _notices.Dispose();
            _overlay.Dispose();
            _application.Dispose();
        }
    }

    private static FirstUseBridgeDispatcher SignInGuide(Fixture f, NativeAccountRuntimeBinding native) =>
        new(f.Original.Local.Root, f.Original.Local.Runtime, native,
            new FirstUseStartupReader(f.Original.Local.Root, () => new("fresh", "0.7.5.1")),
            new ProductNoPicker(null), _ => { }, () => "en");

    private static Task<BridgeDispatchBatch> SignIn(FirstUseBridgeDispatcher guide, FirstUseModeRuntime mode) =>
        Finish(guide.DispatchLocalAccountAsync(BridgeEnvelope.Request("account.login", Id(),
            mode.ControlGeneration, new { schemaVersion = 1 }, null), default).AsTask());
}
