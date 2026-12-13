using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class AccountSessionRestoreTests
{
    private static readonly TimeSpan StalledRestoreGuard = TimeSpan.FromSeconds(5);
    private const string RememberedRestoreSubject = "synthetic-cold-owner";
    private const string LoginRestoreSubject = "synthetic-replacement-owner";

    internal static async Task LoginSupersedesHeldRestore(bool failCommit, bool holdIdentity = false,
        bool sameOwner = false, bool retryWhileHeld = false)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        var original = fixture.Vault.LoadRefreshToken(fixture.Key)!;
        var loginSubject = failCommit ? new string('x', 2049) : sameOwner ? RememberedRestoreSubject : LoginRestoreSubject;
        using var transport = new StalledRestoreTransport(fixture.Options, original, holdIdentity, loginSubject, sameOwner)
        {
            HoldRetry = retryWhileHeld
        };
        var browser = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
        var detached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
        var readersWaiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var nextReadWaiting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var readers = 0;
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options,
            authorizationBrowser: uri => browser.TrySetResult(uri))
        {
            RestoreIoDetached = io => detached.TrySetResult(io)
        };
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(fixture.Root, "profile")),
            fixture.Settings.EnvironmentName, () => null)
        {
            RestoreWaitStarted = () =>
            {
                var entered = Interlocked.Increment(ref readers);
                if (entered == 2) readersWaiting.TrySetResult();
                if (entered == 3) nextReadWaiting.TrySetResult();
            }
        };
        using var dispatcher = new AccountBridgeDispatcher(host);
        AccountRestoreDisplayScope? display = null;
        using var observation = host.BeginRestoreDisplayObservation(scope => display ??= scope);
        var retry = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent, "restore-login-retry", 0);
        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            var companion = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent, "restore-login-companion", 0);
            await readersWaiting.Task.WaitAsync(StalledRestoreGuard);
            var flight = oauth.PendingRestoreFlight!;
            AssertEqual(true, display?.ReadCurrent() is not null, "restore receipt is usable while the flight is waiting");
            var beforeLogin = File.ReadAllBytes(fixture.VaultPath);
            var login = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.Login, "restore-login", 0);
            var authorization = await browser.Task.WaitAsync(StalledRestoreGuard);
            AssertEqual(false, flight.IsCompleted, "opening authorization leaves restore running");
            await CompleteStalledRestoreLogin(authorization).WaitAsync(StalledRestoreGuard);
            var loginReply = await login.WaitAsync(StalledRestoreGuard);
            AssertEqual(false, transport.Release.Task.IsCompleted, "login finishes while restore HTTP is still held");
            AssertEqual(true, flight.IsFaulted, "login ends the restore flight before completing");
            AssertEqual(failCommit ? "error" : "ok", loginReply.Status, "login reports the commit outcome");
            if (failCommit)
                AssertEqual(BridgeErrorCodes.HostError, loginReply.Error?.Code, "a vault write error fails login");
            else
                AssertEqual("signedIn", loginReply.Payload.GetProperty("state").GetString(), "login published a session");

            foreach (var read in new[] { retry, companion })
            {
                var projection = await read.WaitAsync(StalledRestoreGuard);
                AssertEqual("ok", projection.Status, "held getCurrent finishes through the dispatcher");
                AssertEqual(failCommit ? "credentialTemporarilyUnavailable" : "signedIn",
                    projection.Payload.GetProperty("state").GetString(), "held getCurrent projects the commit outcome");
                AssertEqual(failCommit ? null : loginSubject, projection.AccountContext?.Subject, "read projects the active account");
            }
            var afterLogin = File.ReadAllBytes(fixture.VaultPath);
            var selected = fixture.Vault.LoadActiveAccountKey();
            var generation = host.Generation;
            var version = oauth.CurrentCredentialVersion;
            AssertEqual<ScmOfflineDisplayOwner?>(null, display?.ReadCurrent(), "superseded receipt is retired");
            if (failCommit)
                AssertEqual(true, beforeLogin.SequenceEqual(afterLogin), "failed login leaves stored credential bytes intact");

            Task<BridgeEnvelope>? recovery = null;
            if (retryWhileHeld)
            {
                recovery = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent,
                    "restore-before-late-rotation", generation);
                await nextReadWaiting.Task.WaitAsync(StalledRestoreGuard);
                AssertEqual(false, recovery.IsCompleted, "an early retry waits for the pending rotation");
                AssertEqual(1, transport.RefreshRequests, "an early retry does not exchange the potentially spent token");
            }
            var drained = await detached.Task.WaitAsync(StalledRestoreGuard);
            transport.Release.TrySetResult();
            if (holdIdentity) await Task.WhenAny(drained).WaitAsync(StalledRestoreGuard);
            else await drained.WaitAsync(StalledRestoreGuard);
            var savesLateRotation = failCommit && !holdIdentity;
            AssertEqual(!savesLateRotation, afterLogin.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                "only a same-version late rotation after failed login writes vault bytes");
            AssertEqual(selected, fixture.Vault.LoadActiveAccountKey(), "late reply preserves account selection");
            AssertEqual(generation, host.Generation, "late reply does not publish account state");
            AssertEqual(version, oauth.CurrentCredentialVersion, "late reply does not install a session");
            AssertEqual<ScmOfflineDisplayOwner?>(null, display?.ReadCurrent(), "late reply does not renew the receipt");
            if (failCommit)
            {
                AssertEqual(true, fixture.Vault.LoadRefreshToken(fixture.Key) == StalledRestoreTransport.Rotated,
                    "the selected credential has the rotation used for recovery");
                transport.RetryRelease.TrySetResult();
                recovery ??= DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent,
                    "restore-after-failed-login", generation);
                var next = await recovery.WaitAsync(StalledRestoreGuard);
                AssertEqual("signedIn", next.Payload.GetProperty("state").GetString(), "next getCurrent restores after failed login");
                AssertEqual(RememberedRestoreSubject, next.AccountContext?.Subject, "recovery restores the remembered owner");
                AssertEqual(holdIdentity ? 1 : 2, transport.RefreshRequests,
                    "retry reuses a committed rotation or exchanges the late-saved token");
            }
            else
            {
                var current = await oauth.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                AssertEqual(loginSubject, current?.Subject, "installed OAuth session stays with login after late HTTP");
                AssertEqual(version, current?.CredentialVersion, "late HTTP leaves the login session version intact");
            }
        }
        finally
        {
            transport.Release.TrySetResult();
            transport.RetryRelease.TrySetResult();
            display?.Dispose();
        }
    }

    internal static async Task HeldRestoreExpiresAtIo(bool holdIdentity)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity, LoginRestoreSubject, sameOwner: false);
        var clock = new CelebrationTestClock();
        var lifetime = holdIdentity ? TimeSpan.FromMilliseconds(100) : TimeSpan.FromSeconds(20);
        var detached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options)
        {
            RestoreFlightLifetime = lifetime,
            RestoreFlightClock = clock,
            RestoreIoDetached = io => detached.TrySetResult(io)
        };
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(Path.Combine(fixture.Root, "profile")),
            fixture.Settings.EnvironmentName, () => null);
        using var dispatcher = new AccountBridgeDispatcher(host);
        AccountRestoreDisplayScope? display = null;
        using var observation = host.BeginRestoreDisplayObservation(scope => display = scope);
        var read = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent, "restore-deadline-held", 0);
        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            var flight = oauth.PendingRestoreFlight!;
            var before = File.ReadAllBytes(fixture.VaultPath);
            var version = oauth.CurrentCredentialVersion;
            clock.Advance(lifetime - TimeSpan.FromMilliseconds(1));
            AssertEqual(false, read.IsCompleted, "getCurrent waits before the deadline");
            AssertEqual(true, display?.ReadCurrent() is not null, "pending restore exposes its finite receipt");
            clock.Advance(TimeSpan.FromMilliseconds(1));
            var reply = await read.WaitAsync(StalledRestoreGuard);
            AssertEqual("ok", reply.Status, "deadline is a projection, not cancelled");
            AssertEqual("credentialTemporarilyUnavailable", reply.Payload.GetProperty("state").GetString(), "deadline classification");
            AssertEqual(ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable, oauth.LastSessionRestoreOutcome, "OAuth deadline outcome");
            try
            {
                await flight;
                throw new InvalidOperationException("Expected a restore timeout.");
            }
            catch (ScmRefreshTemporarilyUnavailableException error)
            {
                AssertEqual("Session recovery timed out.", error.Message, "OAuth deadline message");
            }

            var inactive = new ScmOAuthSession(fixture.Options.AuthorityId, RememberedRestoreSubject, "Fixture",
                "synthetic-inactive", DateTimeOffset.MinValue, []);
            await oauth.ClearLocalCredentialAsync(inactive, default).WaitAsync(StalledRestoreGuard);
            AssertEqual(false, transport.Release.Task.IsCompleted, "a second gate user completes while HTTP is held");
            AssertEqual(true, before.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)), "expiry itself leaves the vault untouched");
            AssertEqual<ScmOfflineDisplayOwner?>(null, display?.ReadCurrent(), "expiry invalidates the live receipt");

            var drained = await detached.Task.WaitAsync(StalledRestoreGuard);
            if (!holdIdentity)
            {
                var retry = DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent,
                    "restore-before-rotation-deadline", host.Generation);
                // The pending rotation has 10 seconds left; the retry itself has 20.
                var remaining = TimeSpan.FromSeconds(10);
                await CelebrationTestClock.Until(() => clock.NextDelay() == remaining);
                AssertEqual(false, retry.IsCompleted, "retry waits while the rotation is pending");
                clock.Advance(remaining + TimeSpan.FromMilliseconds(1));
                var deferred = await retry.WaitAsync(StalledRestoreGuard);
                AssertEqual(1, transport.RefreshRequests, "wait expiry never resends the original refresh token");
                AssertEqual("ok", deferred.Status, "pending rotation is a restore projection");
                AssertEqual("credentialTemporarilyUnavailable", deferred.Payload.GetProperty("state").GetString(),
                    "pending rotation remains temporarily unavailable after the wait");
                AssertEqual(ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable, oauth.LastSessionRestoreOutcome,
                    "OAuth pending rotation outcome");
                AssertEqual(true, before.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                    "the credential stays intact while the rotation is pending");
            }
            transport.Release.TrySetResult();
            if (holdIdentity) await Task.WhenAny(drained).WaitAsync(StalledRestoreGuard);
            else await drained.WaitAsync(StalledRestoreGuard);
            AssertEqual(holdIdentity, before.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                "only a late token exchange changes the vault after expiry");
            AssertEqual(fixture.Key, fixture.Vault.LoadActiveAccountKey(), "late HTTP leaves selection intact");
            AssertEqual<long>(0L, host.Generation, "late HTTP does not publish a session");
            AssertEqual<BridgeAccountContext?>(null, host.CurrentContext, "late HTTP does not authenticate");
            AssertEqual(version, oauth.CurrentCredentialVersion, "late HTTP leaves the OAuth credential version untouched");
            AssertEqual<ScmOfflineDisplayOwner?>(null, display?.ReadCurrent(), "late HTTP cannot renew the expired receipt");
            if (!holdIdentity)
            {
                AssertEqual(true, fixture.Vault.LoadRefreshToken(fixture.Key) == StalledRestoreTransport.Rotated,
                    "the vault holds the refresh token returned after expiry");
                var next = await DispatchRestoreCase(dispatcher, AccountBridgeRequestNames.GetCurrent,
                    "restore-after-deadline", host.Generation).WaitAsync(StalledRestoreGuard);
                AssertEqual("signedIn", next.Payload.GetProperty("state").GetString(), "retry after expiry restores the session");
                AssertEqual(RememberedRestoreSubject, next.AccountContext?.Subject, "retry restores the remembered owner");
                AssertEqual(2, transport.RefreshRequests, "retry exchanges the late-saved token once");
            }
        }
        finally
        {
            transport.Release.TrySetResult();
            display?.Dispose();
        }
    }

    internal static async Task AbandonedRotationSavesLateSuccess(bool retryFirst, bool rejectTakeover = false)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity: false, LoginRestoreSubject, sameOwner: false)
        {
            RetryUsesOriginal = retryFirst
        };
        var clock = new CelebrationTestClock();
        var detached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options)
        {
            RestoreFlightClock = clock,
            RestoreIoDetached = io => detached.TrySetResult(io)
        };
        var second = new OAuthPkceClient(new ScmHttpClient(transport), new WindowsTokenVault(fixture.VaultPath),
            fixture.Options) { RestoreFlightClock = clock };
        var restore = first.TryRestoreSessionAsync(default);
        Task? rotation = null;
        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            clock.Advance(TimeSpan.FromSeconds(31));
            try
            {
                await restore.WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected a restore timeout.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }

            rotation = await detached.Task.WaitAsync(StalledRestoreGuard);
            AssertEqual(false, transport.Release.Task.IsCompleted, "the first exchange remains held past settlement");
            if (rejectTakeover)
            {
                var beforeTakeover = File.ReadAllBytes(fixture.VaultPath);
                try
                {
                    await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                    throw new InvalidOperationException("Expected a temporary failure after takeover rejection.");
                }
                catch (ScmRefreshTemporarilyUnavailableException) { }
                AssertEqual(2, transport.RefreshRequests, "the deadline allows takeover with the old token");
                AssertEqual(ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable, second.LastSessionRestoreOutcome,
                    "invalid_grant is temporary while the expired exchange is still pending");
                AssertEqual(true, beforeTakeover.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                    "takeover rejection keeps the selected credential version");
            }
            byte[]? beforeLateWrite = null;
            if (retryFirst)
            {
                var retried = await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                AssertEqual(RememberedRestoreSubject, retried?.Subject, "the expired reservation lets another restore rotate first");
                beforeLateWrite = File.ReadAllBytes(fixture.VaultPath);
            }

            transport.Release.TrySetResult();
            await rotation.WaitAsync(StalledRestoreGuard);
            AssertEqual<Guid?>(null, first.CurrentCredentialVersion, "the abandoned exchange installs no session");
            if (beforeLateWrite is not null)
            {
                AssertEqual(true, beforeLateWrite.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                    "the late success leaves the newer vault bytes intact");
            }
            else
            {
                AssertEqual(true, fixture.Vault.LoadRefreshToken(fixture.Key) == StalledRestoreTransport.Rotated,
                    "the late success saves the successor when its input is still current");
                var recovered = await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                AssertEqual(RememberedRestoreSubject, recovered?.Subject, "the next restore exchanges the late-saved credential");
            }
            AssertEqual(rejectTakeover ? 3 : 2, transport.RefreshRequests, "each restore sends one refresh request");
        }
        finally
        {
            transport.Release.TrySetResult();
            if (rotation is not null) await rotation.WaitAsync(StalledRestoreGuard);
        }
    }

    internal static async Task ExpiredRotationStopsDeferringRejectionAtCleanupDeadline()
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity: false, LoginRestoreSubject, sameOwner: false);
        var clock = new CelebrationTestClock();
        var detached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options)
        {
            RestoreFlightClock = clock,
            RestoreIoDetached = io => detached.TrySetResult(io)
        };
        var takeover = new OAuthPkceClient(new ScmHttpClient(transport), new WindowsTokenVault(fixture.VaultPath),
            fixture.Options) { RestoreFlightClock = clock };
        var before = File.ReadAllBytes(fixture.VaultPath);
        var restore = first.TryRestoreSessionAsync(default);
        Task? rotation = null;

        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            clock.Advance(TimeSpan.FromSeconds(31));
            try
            {
                await restore.WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected a restore timeout.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }
            rotation = await detached.Task.WaitAsync(StalledRestoreGuard);

            clock.Advance(TimeSpan.FromSeconds(30));
            try
            {
                await takeover.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected takeover rejection to be deferred until cleanup.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }
            AssertEqual(ScmSessionRestoreOutcome.CredentialTemporarilyUnavailable, takeover.LastSessionRestoreOutcome,
                "invalid_grant is temporary just before the expired record's cleanup deadline");
            AssertEqual(true, before.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                "the deferred rejection leaves the credential in the vault");

            clock.Advance(TimeSpan.FromSeconds(1));
            var result = await takeover.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
            AssertEqual<ScmOAuthSession?>(null, result, "takeover rejection returns no session");
            AssertEqual(ScmSessionRestoreOutcome.ReauthorizationRequired, takeover.LastSessionRestoreOutcome,
                "invalid_grant requires reauthorization once the expired record is cleaned up");
            AssertEqual<string?>(null, fixture.Vault.LoadRefreshToken(fixture.Key), "the rejected credential is retired");
            AssertEqual(3, transport.RefreshRequests, "each takeover recaptures the vault and sends one exchange");
            AssertEqual(false, rotation.IsCompleted, "the original exchange remains pending after retirement");

            transport.Release.TrySetResult();
            await rotation.WaitAsync(StalledRestoreGuard);
            AssertEqual<string?>(null, fixture.Vault.LoadRefreshToken(fixture.Key),
                "late success settles after cleanup without resurrecting the retired credential");
        }
        finally
        {
            transport.Release.TrySetResult();
            if (rotation is not null) await rotation.WaitAsync(StalledRestoreGuard);
        }
    }

    internal static async Task RotationDeadlineDefersReleaseDuringCommit()
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        var original = fixture.Vault.LoadRefreshToken(fixture.Key)!;
        var vault = new HeldCommitVault(fixture.Key, original);
        using var transport = new StalledRestoreTransport(fixture.Options, original,
            holdIdentity: false, LoginRestoreSubject, sameOwner: false);
        var clock = new CelebrationTestClock();
        var first = new OAuthPkceClient(new ScmHttpClient(transport), vault, fixture.Options) { RestoreFlightClock = clock };
        var second = new OAuthPkceClient(new ScmHttpClient(transport), vault, fixture.Options) { RestoreFlightClock = clock };
        var restore = first.TryRestoreSessionAsync(default);
        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            transport.Release.TrySetResult();
            await vault.CommitEntered.Task.WaitAsync(StalledRestoreGuard);
            clock.Advance(TimeSpan.FromSeconds(31));

            try
            {
                await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected a pending rotation during commit.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }
            AssertEqual(1, transport.RefreshRequests, "the existing reservation prevents a resend during commit");

            vault.CommitRelease.TrySetResult();
            var restored = await restore.WaitAsync(StalledRestoreGuard);
            AssertEqual(RememberedRestoreSubject, restored?.Subject, "the committing restore completes normally");
            var recovered = await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
            AssertEqual(RememberedRestoreSubject, recovered?.Subject, "the next restore uses the committed successor");
            AssertEqual(2, transport.RefreshRequests, "the next restore exchanges the successor once");
        }
        finally
        {
            transport.Release.TrySetResult();
            vault.CommitRelease.TrySetResult();
            await Task.WhenAny(restore).WaitAsync(StalledRestoreGuard);
        }
    }

    private sealed class HeldCommitVault(string key, string original) : ITokenVault
    {
        internal readonly TaskCompletionSource CommitEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource CommitRelease = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private string? _refreshToken = original;

        public string? LoadActiveAccountKey() => Volatile.Read(ref _refreshToken) is null ? null : key;
        public string? LoadRefreshToken(string accountKey) => Volatile.Read(ref _refreshToken);
        public void DeleteRefreshToken(string accountKey) => Volatile.Write(ref _refreshToken, null);

        public void SaveRefreshToken(string accountKey, string refreshToken)
        {
            if (CommitEntered.TrySetResult())
                CommitRelease.Task.WaitAsync(StalledRestoreGuard).GetAwaiter().GetResult();
            Volatile.Write(ref _refreshToken, refreshToken);
        }
    }

    internal static async Task CancelledFirstUseResumeSettlesRotation(bool replacementLogin)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity: false, RememberedRestoreSubject, sameOwner: true);
        var clock = new CelebrationTestClock();
        var browser = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options)
        {
            RestoreFlightClock = clock
        };
        var second = new OAuthPkceClient(new ScmHttpClient(transport), new WindowsTokenVault(fixture.VaultPath),
            fixture.Options, authorizationBrowser: uri => browser.TrySetResult(uri)) { RestoreFlightClock = clock };
        using var cancellation = new CancellationTokenSource();
        var resume = first.ResumeFirstUseSessionAsync(() => true, cancellation.Token);
        async Task WaitForCancelledResumeAsync()
        {
            try
            {
                await resume.WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected the first-use caller to be cancelled.");
            }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        }

        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            cancellation.Cancel();

            if (replacementLogin)
            {
                var login = second.SignInAsync(default);
                await CompleteStalledRestoreLogin(await browser.Task.WaitAsync(StalledRestoreGuard)).WaitAsync(StalledRestoreGuard);
                AssertEqual(RememberedRestoreSubject, (await login.WaitAsync(StalledRestoreGuard)).Subject,
                    "a same-owner login writes a new version while the rotation is held");
                var afterLogin = File.ReadAllBytes(fixture.VaultPath);
                AssertEqual(false, resume.IsCompleted, "the cancelled resume awaits the held exchange during login");
                transport.Release.TrySetResult();
                await WaitForCancelledResumeAsync();
                AssertEqual(true, afterLogin.SequenceEqual(File.ReadAllBytes(fixture.VaultPath)),
                    "the late rotation cannot overwrite the replacement version even with the same input token");
            }
            else
            {
                var retry = second.TryRestoreSessionAsync(default);
                await CelebrationTestClock.Until(() => clock.NextDelay() == TimeSpan.FromSeconds(30));
                AssertEqual(1, transport.RefreshRequests, "the reservation prevents an early resend across vault instances");
                clock.Advance(TimeSpan.FromSeconds(30));
                try
                {
                    await retry.WaitAsync(StalledRestoreGuard);
                    throw new InvalidOperationException("Expected the retry to defer while the exchange is held.");
                }
                catch (ScmRefreshTemporarilyUnavailableException) { }
                AssertEqual(false, resume.IsCompleted, "the cancelled resume still awaits the held exchange");
                transport.Release.TrySetResult();
                await WaitForCancelledResumeAsync();
                AssertEqual(true, fixture.Vault.LoadRefreshToken(fixture.Key) == StalledRestoreTransport.Rotated,
                    "only the successor refresh token is saved after cancellation");
                AssertEqual(0, transport.RestoreIdentityRequests, "the late save does not read an identity");
                var recovered = await second.TryRestoreSessionAsync(default).WaitAsync(StalledRestoreGuard);
                AssertEqual(RememberedRestoreSubject, recovered?.Subject,
                    "the next restore recaptures and exchanges the late-saved token");
                AssertEqual(2, transport.RefreshRequests, "the retry exchanges the successor once");
                AssertEqual(1, transport.RestoreIdentityRequests, "only the retry reads an identity");
            }
            AssertEqual<Guid?>(null, first.CurrentCredentialVersion, "the cancelled resume installs no session");
        }
        finally
        {
            transport.Release.TrySetResult();
        }
    }

    internal static async Task FirstUseResumeWaitsForAnotherClientsRotation()
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity: false, LoginRestoreSubject, sameOwner: false);
        var clock = new CelebrationTestClock();
        var lifetime = TimeSpan.FromSeconds(20);
        var detached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options)
        {
            RestoreFlightLifetime = lifetime,
            RestoreFlightClock = clock,
            RestoreIoDetached = io => detached.TrySetResult(io)
        };
        var second = new OAuthPkceClient(new ScmHttpClient(transport), new WindowsTokenVault(fixture.VaultPath),
            fixture.Options) { RestoreFlightClock = clock };
        var restore = first.TryRestoreSessionAsync(default);
        Task? rotation = null;
        try
        {
            await transport.Entered.Task.WaitAsync(StalledRestoreGuard);
            clock.Advance(lifetime);
            try
            {
                await restore.WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected a restore timeout.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }
            rotation = await detached.Task.WaitAsync(StalledRestoreGuard);

            var resume = second.ResumeFirstUseSessionAsync(() => true, default);
            var remaining = TimeSpan.FromSeconds(10);
            await CelebrationTestClock.Until(() => clock.NextDelay() == remaining);
            AssertEqual(1, transport.RefreshRequests, "a separate vault instance waits without exchanging the old token");
            clock.Advance(remaining);
            var deferred = await resume.WaitAsync(StalledRestoreGuard);
            AssertEqual("unavailable", deferred.State, "pending rotation is temporarily unavailable");
            AssertEqual(1, transport.RefreshRequests, "a first-use wait expiry does not send a refresh request");

            transport.Release.TrySetResult();
            await rotation.WaitAsync(StalledRestoreGuard);
            AssertEqual(true, fixture.Vault.LoadRefreshToken(fixture.Key) == StalledRestoreTransport.Rotated,
                "the first client's delayed rotation was stored");
            var recovered = await second.ResumeFirstUseSessionAsync(() => true, default).WaitAsync(StalledRestoreGuard);
            AssertEqual("observed", recovered.State, "first-use retry exchanges the newly saved credential");
            AssertEqual(RememberedRestoreSubject, recovered.Session?.Subject, "first-use retry restores the same owner");
            AssertEqual(2, transport.RefreshRequests, "first-use retry sends exactly one refresh request");
        }
        finally
        {
            transport.Release.TrySetResult();
            if (rotation is not null) await Task.WhenAny(rotation).WaitAsync(StalledRestoreGuard);
        }
    }

    internal static async Task LoginStopsRestoreBeforeTokenSend()
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new StalledRestoreTransport(fixture.Options, fixture.Vault.LoadRefreshToken(fixture.Key)!,
            holdIdentity: false, LoginRestoreSubject, sameOwner: false);
        var browser = new TaskCompletionSource<Uri>(TaskCreationOptions.RunContinuationsAsynchronously);
        var displaying = new TaskCompletionSource<ScmRestoreDisplayRead>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var continueRestore = new ManualResetEventSlim();
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options,
            authorizationBrowser: uri => browser.TrySetResult(uri));
        var restore = oauth.TryRestoreSessionAsync(default, receipt =>
        {
            displaying.TrySetResult(receipt);
            if (!continueRestore.Wait(StalledRestoreGuard))
                throw new TimeoutException("The pre-request test did not release restore.");
        });
        try
        {
            using var receipt = await displaying.Task.WaitAsync(StalledRestoreGuard);
            var login = oauth.SignInAsync(default);
            await CompleteStalledRestoreLogin(await browser.Task.WaitAsync(StalledRestoreGuard)).WaitAsync(StalledRestoreGuard);
            await CelebrationTestClock.Until(() => receipt.ReadCurrent() is null);
            AssertEqual(false, login.IsCompleted, "login signals restore before taking the gate");
            continueRestore.Set();
            var signedIn = await login.WaitAsync(StalledRestoreGuard);
            AssertEqual(LoginRestoreSubject, signedIn.Subject, "login commits after the pre-request stop");
            AssertEqual(0, transport.RefreshRequests, "restore leaves without sending a refresh request");
            try
            {
                await restore.WaitAsync(StalledRestoreGuard);
                throw new InvalidOperationException("Expected restore to be superseded.");
            }
            catch (ScmRefreshTemporarilyUnavailableException) { }
        }
        finally
        {
            continueRestore.Set();
            transport.Release.TrySetResult();
            await Task.WhenAny(restore).WaitAsync(StalledRestoreGuard);
        }
    }

    private static async Task<BridgeEnvelope> DispatchRestoreCase(AccountBridgeDispatcher dispatcher, string name,
        string correlationId, long generation) =>
        (await dispatcher.DispatchAsync(BridgeEnvelope.Request(name, correlationId, generation, new { schemaVersion = 1 }), default)).Response;

    private static Task CompleteStalledRestoreLogin(Uri authorization)
    {
        var query = authorization.Query.TrimStart('?').Split('&').Select(value => value.Split('=', 2))
            .ToDictionary(pair => Uri.UnescapeDataString(pair[0]), pair => Uri.UnescapeDataString(pair[1]));
        var callback = new Uri(query["redirect_uri"] + "?code=synthetic-code&state=" + Uri.EscapeDataString(query["state"]));
        if (!callback.IsLoopback) throw new InvalidOperationException("Only a synthetic loopback callback is allowed.");
        return LocalCallback(callback);
    }

    private sealed class StalledRestoreTransport(ScmOAuthOptions options, string original, bool holdIdentity,
        string loginSubject, bool sameOwner) : HttpMessageHandler
    {
        internal const string Rotated = "synthetic-flight-rotation";
        internal readonly TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource RetryEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource RetryRelease = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal bool HoldRetry { get; init; }
        internal bool RetryUsesOriginal { get; init; }
        private int _refreshRequests;
        private int _restoreIdentityRequests;
        internal int RefreshRequests => Volatile.Read(ref _refreshRequests);
        internal int RestoreIdentityRequests => Volatile.Read(ref _restoreIdentityRequests);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri == options.TokenEndpoint)
            {
                var form = await request.Content!.ReadAsStringAsync(token);
                if (form.Contains("grant_type=authorization_code", StringComparison.Ordinal))
                    return Token("synthetic-login-access", sameOwner ? original : "synthetic-login-refresh");

                var attempt = Interlocked.Increment(ref _refreshRequests);
                var expected = attempt == 1 || RetryUsesOriginal ? original : Rotated;
                var usedExpectedToken = form.Split('&').Contains("refresh_token=" + Uri.EscapeDataString(expected));
                if (!usedExpectedToken) return JsonResponse(HttpStatusCode.BadRequest, "{\"error\":\"invalid_grant\"}");
                if (attempt == 1 && !holdIdentity) await HoldIgnoringCancellation();
                if (attempt == 2 && HoldRetry)
                {
                    RetryEntered.TrySetResult();
                    await RetryRelease.Task;
                }
                return Token("synthetic-restore-access", attempt == 1 ? Rotated : "synthetic-flight-next");
            }
            if (request.RequestUri == options.MeEndpoint)
            {
                if (request.Headers.Authorization?.Parameter == "synthetic-login-access")
                    return Identity(loginSubject);
                if (Interlocked.Increment(ref _restoreIdentityRequests) == 1 && holdIdentity)
                {
                    await HoldIgnoringCancellation();
                    return Identity("synthetic-late-mismatched-owner");
                }
                return Identity(RememberedRestoreSubject);
            }
            return JsonResponse(HttpStatusCode.NotFound, "{}");
        }

        private async Task HoldIgnoringCancellation()
        {
            Entered.TrySetResult();
            await Release.Task;
        }

        private static HttpResponseMessage Token(string access, string refresh) => JsonResponse(HttpStatusCode.OK,
            JsonSerializer.Serialize(new { access_token = access, refresh_token = refresh, token_type = "Bearer", expires_in = 3600 }));

        private static HttpResponseMessage Identity(string subject) => JsonResponse(HttpStatusCode.OK,
            JsonSerializer.Serialize(new { subject, displayName = "Fixture", capabilities = new[] { "profile.read" },
                gameIdentity = new { status = "UNVERIFIED", verified = false } }));
    }
}
