using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Support;

internal static partial class FirstUseUnreadableModeTests
{
    private static JsonElement PendingRelayPayload() => JsonSerializer.SerializeToElement(new
        { schemaVersion = 1, email = "synthetic@example.invalid", password = "synthetic" });

    private static void PendingWriteHook(Fixture f, Action<string> hook) =>
        typeof(ScmAccountBridgeHost).GetProperty("BeforeSignInAuthorityWrite",
            BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(f.Host, hook);

    private static async Task<AccountBridgeRuntime> PendingHost(Fixture f, bool manual = false)
    {
        var runtime = await f.Build(false);
        f.Host!.ConfigureManualSignInAuthority(f.Root);
        if (manual) f.Host.SuppressAutomaticRestoreAtStartup();
        return runtime;
    }

    private static void SeedPendingRelay(Fixture f)
    {
        f.Relay = new RelaySessionStore
        {
            Value = new("synthetic-relay", "synthetic@example.invalid", "synthetic-relay-token", DateTimeOffset.UtcNow)
        };
        SignInAuthority.Save(f.Root, "relay");
    }

    private static async Task PendingLogin(Fixture f, bool relay, CancellationToken token = default)
    {
        if (relay)
        {
            var result = (LegacyPasswordLoginResult)await f.Host!.LoginLegacyAsync(PendingRelayPayload(), f.Host.Generation, token);
            Check(result.Outcome == "verified", "Explicit Relay sign-in must succeed");
        }
        else
        {
            Check((await f.Host!.LoginAsync(token).WaitAsync(FirstUseTestWait.Bound)).State == "signedIn",
                "Explicit SCM sign-in must succeed");
            if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
        }
    }

    internal static async Task SwitchPendingFinalWrite()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            var previousRelay = f.Relay!.Value;
            using (var prior = await PendingHost(f))
                Check((await f.Host!.GetCurrentAsync(default)).State == "legacySignedIn",
                    "A's retained Relay session must validate before B starts signing in");
            using (var runtime = await PendingHost(f, manual: true))
            {
                FileStream? baseLock = null;
                // Reflection keeps this regression runnable on the base with no production seam.
                // On the base, lock the selection after SCM persistence to fail the final atomic move.
                var seam = typeof(ScmAccountBridgeHost).GetProperty("BeforeSignInAuthorityWrite",
                    BindingFlags.Instance | BindingFlags.NonPublic);
                if (seam is not null)
                    seam.SetValue(f.Host, (Action<string>)(value =>
                    {
                        if (value == (relay ? "relay" : "scm")) throw new IOException("Synthetic final selection failure");
                    }));
                else if (!relay)
                    f.Vault.AfterSave = () => baseLock = new FileStream(Path.Combine(f.Root, "manual-sign-in-authority.v1"),
                        FileMode.Open, FileAccess.Read, FileShare.Read);
                try
                {
                    if (relay)
                    {
                        var result = (LegacyPasswordLoginResult)await f.Host!.LoginLegacyAsync(PendingRelayPayload(), f.Host.Generation, default);
                        Check(result.Outcome == "storageUnavailable", "Final Relay selection failure must report storage unavailable");
                    }
                    else
                    {
                        try { await f.Host!.LoginAsync(default).WaitAsync(FirstUseTestWait.Bound); }
                        catch (IOException) { }
                        catch (UnauthorizedAccessException) { }
                        catch (AccountBridgeHostException error) when (error.Code == AccountBridgeStableErrors.CredentialTemporarilyUnavailable) { }
                        if (f.Callback is not null) await f.Callback.WaitAsync(FirstUseTestWait.Bound);
                        Check(f.Vault.Saves == 1 && f.Relay.Value == previousRelay,
                            "B's SCM credential must be stored while A's Relay session remains intact");
                    }
                }
                finally { baseLock?.Dispose(); f.Vault.AfterSave = null; }
            }
            var before = f.Activity;
            var relayReads = f.Relay.Reads;
            var lines = new List<(string, string)>();
            using var capture = IdentityGateJournal.Capture((stage, reason) => lines.Add((stage, reason)));
            using var cold = await PendingHost(f);
            var current = await f.Host!.GetCurrentAsync(default).WaitAsync(FirstUseTestWait.Bound);
            // This is the exact base failure: it publishes A's valid Relay session.
            Check(current.State == "signedOut" && f.Host.CurrentContext is null,
                "A failed final selection write must restore neither A's Relay nor B's SCM session");
            Check(f.Activity == before && f.Relay.Reads == relayReads && SignInAuthority.Read(f.Root) == "pending" &&
                lines.Contains(("manual-sign-in-restore-skipped", "pending")),
                "Pending cold restore must skip both stores and journal a fixed reason");
            await PendingLogin(f, relay);
            Check(SignInAuthority.Read(f.Root) == (relay ? "relay" : "scm"), "Manual recovery remains allowed");
        }
    }

    internal static async Task SwitchPendingWriteFailure()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            var old = f.Relay!.Value;
            f.BeforeRelayRequest = () => throw new InvalidOperationException("Pending failure must precede Relay transport");
            using var runtime = await PendingHost(f, manual: true);
            var before = f.Activity;
            PendingWriteHook(f, value =>
            {
                if (value == "pending") throw new UnauthorizedAccessException("Synthetic pending write failure");
            });
            if (relay)
            {
                var result = (LegacyPasswordLoginResult)await f.Host.LoginLegacyAsync(PendingRelayPayload(), f.Host.Generation, default);
                Check(result.Outcome == "storageUnavailable", "Pending write failure must abort Relay login");
            }
            else
            {
                var failed = false;
                try { await f.Host.LoginAsync(default); }
                catch (AccountBridgeHostException error) when (error.Code == AccountBridgeStableErrors.CredentialTemporarilyUnavailable)
                { failed = true; }
                Check(failed, "Pending write failure must return the existing SCM storage error");
            }
            Check(f.Activity == before && f.Vault.Saves == 0 && f.Callback is null && f.Relay.Saves == 0 &&
                f.Relay.Value == old && SignInAuthority.Read(f.Root) == "relay",
                "Pending write failure must preserve previous selection and both stores before any transport/browser work");
        }
    }

    internal static async Task SwitchPendingCancellation()
    {
        foreach (var relay in new[] { false, true })
        foreach (var previous in new string?[] { null, "relay", "scm" })
        foreach (var cancelled in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            if (previous is null) File.Delete(Path.Combine(f.Root, "manual-sign-in-authority.v1"));
            else SignInAuthority.Save(f.Root, previous);
            if (previous == "scm") f.Vault.SeedAccount("synthetic-scm:synthetic-subject");
            using var cancellation = new CancellationTokenSource();
            void Cancel()
            {
                Check(SignInAuthority.Read(f.Root) == "pending", "Pending must precede either login exchange");
                if (!cancelled) throw new IOException("Synthetic login exchange failure before persistence");
                cancellation.Cancel();
                cancellation.Token.ThrowIfCancellationRequested();
            }
            if (relay) f.BeforeRelayRequest = Cancel;
            else f.BeforeBrowser = Cancel;
            using (var runtime = await PendingHost(f, manual: true))
            {
                try
                {
                    if (!cancelled && relay)
                    {
                        var result = (LegacyPasswordLoginResult)await f.Host!.LoginLegacyAsync(PendingRelayPayload(), f.Host.Generation, default);
                        Check(result.Outcome == "unavailable", "Failed Relay exchange must preserve its existing result");
                    }
                    else await PendingLogin(f, relay, cancellation.Token);
                }
                catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
                catch (AccountBridgeHostException error) when (!cancelled && !relay &&
                    error.Code == AccountBridgeStableErrors.CredentialTemporarilyUnavailable) { }
                Check(cancellation.IsCancellationRequested == cancelled && f.Vault.Saves == 0 && f.Relay!.Saves == 0 &&
                    SignInAuthority.Read(f.Root) == previous, "Cancellation before persistence must restore the previous selection, including absence");
            }
            f.BeforeRelayRequest = null;
            f.BeforeBrowser = null;
            using var cold = await PendingHost(f);
            Check((await f.Host!.GetCurrentAsync(default)).State == (previous == "scm" ? "signedIn" : "legacySignedIn"),
                "Cold restore after cancellation must follow the previous choice or missing-file legacy order");
        }
    }

    internal static async Task SwitchPendingNormal()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            using (var runtime = await PendingHost(f, manual: true))
            {
                var values = new List<string>();
                PendingWriteHook(f, values.Add);
                await PendingLogin(f, relay);
                Check(values.SequenceEqual(new[] { "pending", relay ? "relay" : "scm" }) &&
                    SignInAuthority.Read(f.Root) == (relay ? "relay" : "scm"), "Successful login must commit its authority after pending");
            }
            using var cold = await PendingHost(f);
            Check((await f.Host!.GetCurrentAsync(default)).State == (relay ? "legacySignedIn" : "signedIn"),
                "Successful manual sign-in must restore normally");
        }
    }

    internal static async Task SwitchPendingRollbackFailure()
    {
        foreach (var relay in new[] { false, true })
        {
            using var f = new Fixture();
            SeedPendingRelay(f);
            using var cancellation = new CancellationTokenSource();
            void Cancel() { cancellation.Cancel(); cancellation.Token.ThrowIfCancellationRequested(); }
            if (relay) f.BeforeRelayRequest = Cancel;
            else f.BeforeBrowser = Cancel;
            using (var runtime = await PendingHost(f, manual: true))
            {
                PendingWriteHook(f, value =>
                {
                    if (value == "relay") throw new IOException("Synthetic rollback failure");
                });
                try { await PendingLogin(f, relay, cancellation.Token); }
                catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
                Check(SignInAuthority.Read(f.Root) == "pending" && f.Vault.Saves == 0 && f.Relay!.Saves == 0,
                    "Failed best-effort rollback must retain pending without storing either credential");
            }
            f.BeforeBrowser = null;
            f.BeforeRelayRequest = null;
            using var cold = await PendingHost(f);
            Check((await f.Host!.GetCurrentAsync(default)).State == "signedOut", "Rollback failure must keep cold start signed out");
            await PendingLogin(f, relay);
        }
    }
}
