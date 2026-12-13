using StarBridge.HostRuntime.Account;

internal static partial class FirstUseUnreadableModeTests
{
    private static string AuthoritySelection(Fixture f) =>
        File.ReadAllText(Path.Combine(f.Root, "manual-sign-in-authority.v1"));

    internal static async Task AuthorityLockRelayWins()
    {
        using var f = new Fixture();
        SeedPendingRelay(f);
        f.Vault.SeedAccount("synthetic-scm:synthetic-subject");
        SignInAuthority.Save(f.Root, "scm");
        using var firstRuntime = await PendingHost(f, manual: true);
        var first = f.Host!;
        using var cancellation = new CancellationTokenSource();
        using var releaseBrowser = new ManualResetEventSlim();
        var browserEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.BeforeBrowser = () =>
        {
            browserEntered.TrySetResult();
            Check(releaseBrowser.Wait(FirstUseTestWait.Bound), "Browser hold must be bounded");
            cancellation.Token.ThrowIfCancellationRequested();
        };
        var upgrade = Task.Run(() => first.LoginAsync(cancellation.Token));
        try
        {
            await browserEntered.Task.WaitAsync(FirstUseTestWait.Bound);
            Check(SignInAuthority.Read(f.Root) == "pending", "The first SCM attempt must be pending at the browser");
            using var secondRuntime = await PendingHost(f, manual: true);
            Check(!ReferenceEquals(first, f.Host), "Two independent hosts must share the same data root");
            await PendingLogin(f, relay: true);
            Check(SignInAuthority.Read(f.Root) == "relay", "Relay login must finish while the SCM browser is held");
        }
        finally
        {
            cancellation.Cancel();
            releaseBrowser.Set();
            try { await upgrade.WaitAsync(FirstUseTestWait.Bound); }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        }
        Check(SignInAuthority.Read(f.Root) == "relay", "SCM cancellation must not overwrite the other host's Relay choice");
        f.BeforeBrowser = null;
        var activity = f.Activity;
        using var cold = await PendingHost(f);
        Check((await f.Host!.GetCurrentAsync(default)).State == "legacySignedIn" &&
            f.Host.CurrentContext?.Authority != "synthetic-scm" && f.Activity == activity,
            "Cold start must restore Relay without reading or restoring the retained SCM session");
    }

    internal static async Task AuthorityLockInitialContention()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            using var runtime = await PendingHost(f, manual: true);
            var path = Path.Combine(f.Root, "manual-sign-in-authority.v1");
            var before = File.ReadAllBytes(path);
            var activity = f.Activity;
            var files = Directory.GetFiles(f.Root, "*", SearchOption.AllDirectories);
            f.BeforeBrowser = () => throw new InvalidOperationException("A busy authority lock must precede browser work");
            // Another process/session is represented by an independently opened exclusive handle.
            using (var held = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                if (relay)
                {
                    var result = (LegacyPasswordLoginResult)await f.Host!.LoginLegacyAsync(PendingRelayPayload(), f.Host.Generation, default);
                    Check(result.Outcome == "storageUnavailable", "Busy lock must abort Relay login with the existing storage error");
                }
                else
                {
                    var failed = false;
                    try { await f.Host!.LoginAsync(default).WaitAsync(FirstUseTestWait.Bound); }
                    catch (AccountBridgeHostException error) when (error.Code == AccountBridgeStableErrors.CredentialTemporarilyUnavailable)
                    { failed = true; }
                    Check(failed, "Busy lock must abort SCM login with the existing storage error");
                }
            }
            Check(before.SequenceEqual(File.ReadAllBytes(path)) && f.Activity == activity &&
                f.Callback is null && f.Vault.Saves == 0 && f.Relay!.Saves == 0 &&
                files.Order().SequenceEqual(Directory.GetFiles(f.Root, "*", SearchOption.AllDirectories).Order()),
                "Contention must leave disk and both session stores unchanged before any exchange");
        }
    }

    internal static async Task AuthorityLockNewPendingWins()
    {
        using var f = new Fixture();
        SeedPendingRelay(f);
        SignInAuthority.Save(f.Root, "scm");
        using var firstRuntime = await PendingHost(f, manual: true);
        var first = f.Host!;
        using var cancellation = new CancellationTokenSource();
        using var releaseBrowser = new ManualResetEventSlim();
        using var releaseRelay = new ManualResetEventSlim();
        var browserEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var relayEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.BeforeBrowser = () =>
        {
            browserEntered.TrySetResult();
            Check(releaseBrowser.Wait(FirstUseTestWait.Bound), "Browser hold must be bounded");
            cancellation.Token.ThrowIfCancellationRequested();
        };
        var upgrade = Task.Run(() => first.LoginAsync(cancellation.Token));
        Task<object>? relayLogin = null;
        try
        {
            await browserEntered.Task.WaitAsync(FirstUseTestWait.Bound);
            var firstPending = AuthoritySelection(f);
            f.BeforeRelayRequest = () =>
            {
                relayEntered.TrySetResult();
                Check(releaseRelay.Wait(FirstUseTestWait.Bound), "Relay hold must be bounded");
                throw new IOException("Synthetic exchange failure before persistence");
            };
            using var secondRuntime = await PendingHost(f, manual: true);
            var second = f.Host!;
            relayLogin = Task.Run(() => second.LoginLegacyAsync(PendingRelayPayload(), second.Generation, default));
            await relayEntered.Task.WaitAsync(FirstUseTestWait.Bound);
            var secondPending = AuthoritySelection(f);
            Check(firstPending != secondPending && SignInAuthority.Read(f.Root) == "pending",
                "Independent attempts must have distinct pending versions");
            cancellation.Cancel();
            releaseBrowser.Set();
            try { await upgrade.WaitAsync(FirstUseTestWait.Bound); }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
            Check(AuthoritySelection(f) == secondPending,
                "The older cancellation must not roll back a newer pending attempt");
            releaseRelay.Set();
            var result = (LegacyPasswordLoginResult)await relayLogin.WaitAsync(FirstUseTestWait.Bound);
            Check(result.Outcome == "unavailable" && AuthoritySelection(f) == firstPending,
                "A failed newer attempt restores the exact prior pending version and keeps restore closed");
        }
        finally
        {
            cancellation.Cancel();
            releaseBrowser.Set();
            releaseRelay.Set();
            try { await upgrade.WaitAsync(FirstUseTestWait.Bound); }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
            if (relayLogin is not null) await relayLogin.WaitAsync(FirstUseTestWait.Bound);
        }
    }

    internal static async Task AuthorityLockRollbackContention()
    {
        using var f = new Fixture();
        SeedPendingRelay(f);
        using var cancellation = new CancellationTokenSource();
        FileStream? held = null;
        byte[]? pending = null;
        var path = Path.Combine(f.Root, "manual-sign-in-authority.v1");
        f.BeforeBrowser = () =>
        {
            pending = File.ReadAllBytes(path);
            held = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            cancellation.Cancel();
            cancellation.Token.ThrowIfCancellationRequested();
        };
        using (var runtime = await PendingHost(f, manual: true))
        {
            try { await PendingLogin(f, relay: false, cancellation.Token); }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
            finally { held?.Dispose(); }
        }
        Check(pending is { Length: 40 } && pending.SequenceEqual(File.ReadAllBytes(path)) &&
            SignInAuthority.Read(f.Root) == "pending", "A busy rollback lock must retain the exact pending attempt");
        f.BeforeBrowser = null;
        var activity = f.Activity;
        var reads = f.Relay!.Reads;
        using var cold = await PendingHost(f);
        Check((await f.Host!.GetCurrentAsync(default)).State == "signedOut" && f.Activity == activity && f.Relay.Reads == reads,
            "Cold start must read tokenized pending as pending and skip both session stores");
    }

    internal static async Task AuthorityLockLogout()
    {
        using var f = new Fixture();
        SeedPendingRelay(f);
        using (var runtime = await PendingHost(f, manual: true))
        {
            await PendingLogin(f, relay: true);
            var context = f.Host!.CurrentContext!;
            var deletes = f.Relay!.Deletes;
            using (var held = new FileStream(Path.Combine(f.Root, "manual-sign-in-authority.v1.lock"),
                FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                var failed = false;
                try { await f.Host.LogoutAsync(context, default); }
                catch (AccountBridgeHostException error) when (error.Code == "account.logout_incomplete") { failed = true; }
                Check(failed && f.Relay.Deletes == deletes && SignInAuthority.Read(f.Root) == "relay",
                    "Logout must acquire the same authority lock before deleting the session");
            }
            await f.Host.LogoutAsync(context, default);
            Check((await f.Host.GetCurrentAsync(default)).State == "signedOut" && SignInAuthority.Read(f.Root) == "pending",
                "Normal logout must close restore and publish signed out");
        }
        using var cold = await PendingHost(f);
        Check((await f.Host!.GetCurrentAsync(default)).State == "signedOut", "Logout must not revive the old SCM session at cold start");
    }
}
