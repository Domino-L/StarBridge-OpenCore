using System.Collections.Concurrent;
using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class AccountPreferenceActionTests
{
    internal static async Task StalledCurrentPipeCancellationReleasesAccountGate()
    {
        var host = DispatchProxy.Create<IAccountBridgeHost, StalledCurrentHost>();
        var fixture = (StalledCurrentHost)(object)host;
        using var runtime = new AccountBridgeRuntime(host);
        await using var pipe = new ProfilePipe(runtime);
        var timeout = TimeSpan.FromSeconds(3);
        var payload = new { schemaVersion = 1 };

        var stalled = pipe.Send(AccountBridgeRequestNames.GetCurrent, "stalled-current", payload, generation: 1);
        await fixture.CurrentEntered.Task.WaitAsync(timeout);
        var cancel = await pipe.Send("bridge.cancel", "cancel-current",
            new { targetCorrelationId = "stalled-current" }, generation: 1);
        Equal(true, cancel.Payload.GetProperty("cancelled").GetBoolean(), "pipe finds the context-free account read");

        var retry = pipe.Send(AccountBridgeRequestNames.GetCurrent, "retry-current", payload, generation: 1);
        Equal("cancelled", (await stalled).Status, "stalled current returns cancelled");
        Equal("ok", (await retry).Status, "retry completes through the account gate while original IO is still held");

        var login = pipe.Send(AccountBridgeRequestNames.Login, "login-after-current", payload, generation: 1);
        try
        {
            await fixture.LoginEntered.Task.WaitAsync(timeout);
            var cancelLogin = await pipe.Send("bridge.cancel", "cancel-login-as-read",
                new { targetCorrelationId = "login-after-current" }, generation: 1);
            Equal(false, cancelLogin.Payload.GetProperty("cancelled").GetBoolean(), "read cancellation cannot cancel login");
        }
        finally
        {
            fixture.WriteRelease.TrySetResult(new("signedIn", 1, AccountDispatchConcurrencyTests.Probe.Owner, "Fixture", null));
        }
        Equal("ok", (await login).Status, "login completes through the account gate without the stalled IO finishing");
        Equal(false, fixture.StalledIo.Task.IsCompleted, "the original IO never completed");
    }

    public class StalledCurrentHost : AccountDispatchConcurrencyTests.Probe
    {
        internal readonly TaskCompletionSource CurrentEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource LoginEntered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource<AccountBridgeSessionProjection> StalledIo = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int _currentCalls;

        public StalledCurrentHost() => ConcurrentReads = false;

        protected override object? Invoke(MethodInfo? method, object?[]? args)
        {
            if (method!.Name == nameof(IAccountBridgeHost.GetCurrentAsync) && Interlocked.Increment(ref _currentCalls) == 1)
            {
                var wait = StalledIo.Task.WaitAsync((CancellationToken)args![0]!);
                CurrentEntered.TrySetResult();
                return wait;
            }
            if (method.Name == nameof(IAccountBridgeHost.LoginAsync)) LoginEntered.TrySetResult();
            return base.Invoke(method, args);
        }
    }
}

internal static partial class AccountSessionRestoreTests
{
    internal static async Task StalledRestoreDisplayPipeCancellationReleasesAccountGate(int row)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new ColdContentHandler(fixture.Options, "token") { IgnoreCancellation = true };
        var timeout = TimeSpan.FromSeconds(3);
        var loginEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var companionEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var retryEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var displays = new ConcurrentQueue<BridgeEnvelope>();
        var restoreWaits = 0;
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options,
            authorizationBrowser: _ => loginEntered.TrySetResult());
        var host = new ScmAccountBridgeHost(oauth,
            new ScmProfileCacheStore(Path.Combine(fixture.Root, "profile")), fixture.Settings.EnvironmentName, () => null)
        {
            RestoreWaitStarted = () =>
            {
                var wait = Interlocked.Increment(ref restoreWaits);
                if (row == 1 && wait == 2) companionEntered.TrySetResult();
                if (wait == (row == 1 ? 3 : 2)) retryEntered.TrySetResult();
            }
        };
        using var runtime = new AccountBridgeRuntime(host);
        runtime.InitializeOfflineAccount(fixture.Root);
        runtime.EventReady += frame =>
        {
            if (frame.Name == "account.restoreDisplay") displays.Enqueue(frame);
        };
        await using var native = new NativeAccountRuntimeBinding(runtime);
        await using var pipe = new AccountPreferenceActionTests.ProfilePipe(native);
        var schema = new { schemaVersion = 1 };
        var display = new { schemaVersion = 1, restoreDisplayProgress = true };
        const string original = "stalled-display-current";
        const string retry = "retry-display-current";
        Task? flight = null;
        try
        {
            var stalled = pipe.Send(AccountBridgeRequestNames.GetCurrent, original, display, generation: 0);
            await transport.Entered.Task.WaitAsync(timeout);
            flight = oauth.PendingRestoreFlight ?? throw new InvalidOperationException("Expected a pending restore.");
            var progress = await pipe.RestoreDisplay.Task.WaitAsync(timeout);
            AssertEqual(original, progress.Payload.GetProperty("rootCorrelationId").GetString(),
                "the stalled request published its own display progress");
            var read = new
            {
                schemaVersion = 1, kind = "profile",
                readId = progress.Payload.GetProperty("retainedDisplay").GetProperty("readId").GetString()
            };
            AssertEqual("ok", (await pipe.Send("account.offlineData.read", "old-display-before-cancel", read, generation: 0)).Status,
                "the original display capability is live while its root is pending");

            Task<BridgeEnvelope>? companion = null;
            if (row == 1)
            {
                companion = pipe.Send(AccountBridgeRequestNames.GetCurrent, "companion-current", display, generation: 0);
                await companionEntered.Task.WaitAsync(timeout);
            }
            var cancel = await pipe.Send("bridge.cancel", "cancel-display-current",
                new { targetCorrelationId = original }, generation: 0);
            AssertEqual(true, cancel.Payload.GetProperty("cancelled").GetBoolean(), "bridge.cancel finds the display root");
            AssertEqual("cancelled", (await stalled.WaitAsync(timeout)).Status, "display root returns before its transport drains");

            Task<BridgeEnvelope>? current = null;
            if (row is 1 or 3)
            {
                current = pipe.Send(AccountBridgeRequestNames.GetCurrent, retry, display, generation: 0);
                await retryEntered.Task.WaitAsync(timeout);
                AssertEqual(false, flight.IsCompleted, "retry joins the original restore");
                AssertEqual(false, current.IsCompleted, "retry waits for the held restore");
                if (companion is not null)
                    AssertEqual(false, companion.IsCompleted, "cancelling the root does not cancel a different host waiter");
                var oldDisplay = await pipe.Send("account.offlineData.read", "old-display-during-retry", read, generation: 0);
                AssertEqual(false, oldDisplay.Status == "ok", "retry cannot revive the cancelled display capability");
            }

            if (row is 2 or 3)
            {
                const string loginId = "login-after-display-current";
                var login = pipe.Send(AccountBridgeRequestNames.Login, loginId, schema, generation: 0);
                try
                {
                    await loginEntered.Task.WaitAsync(timeout);
                    AssertEqual(false, flight.IsCompleted, "the login barrier reaches browser authorization without draining restore");
                    if (current is not null)
                        AssertEqual(false, current.IsCompleted, "the retry is still waiting when login reaches the browser");
                    var cancelLogin = await pipe.Send("bridge.cancel", "cancel-login-as-read",
                        new { targetCorrelationId = loginId }, generation: 0);
                    AssertEqual(false, cancelLogin.Payload.GetProperty("cancelled").GetBoolean(),
                        "bridge.cancel cannot cancel a login admitted ahead of the stalled read");
                }
                finally
                {
                    await host.CancelLoginAsync();
                }
                AssertEqual(AccountBridgeStableErrors.LoginCancelled, (await login.WaitAsync(timeout)).Error?.Code,
                    "explicit login cancellation only ends login");
                AssertEqual(false, flight.IsCompleted, "explicit login cancellation leaves restore running");
                if (current is not null)
                    AssertEqual(false, current.IsCompleted, "explicit login cancellation leaves retry waiting");
            }

            transport.Release.TrySetResult();
            if (current is not null)
            {
                var response = await current.WaitAsync(timeout);
                AssertEqual("signedIn", response.Payload.GetProperty("state").GetString(), "retry uses the completed shared restore");
                AssertEqual(1L, host.Generation, "the shared flight publishes one new account generation");
                AssertEqual(false, response.Payload.TryGetProperty("restoreDisplayReadId", out _), "retry cannot claim continuity for the original display");
            }
            if (companion is not null)
            {
                var response = await companion.WaitAsync(timeout);
                AssertEqual("signedIn", response.Payload.GetProperty("state").GetString(), "the other host waiter shares the restored session");
                AssertEqual(false, response.Payload.TryGetProperty("restoreDisplayReadId", out _), "the other waiter cannot claim the original display");
                AssertEqual(1L, host.Generation, "two waiters apply one host account transition");
            }
            await flight.WaitAsync(timeout);
            AssertEqual(1, displays.Count, "the original progress is the only frame, even after the held reply arrives");
            AssertEqual(1, transport.Kinds.Count(kind => kind == "token"), "the old transport completed without a second refresh");
        }
        finally
        {
            transport.Release.TrySetResult();
            if (flight is not null) await flight.WaitAsync(timeout);
        }
    }

    internal static async Task LoginWaitsForMutationGate(bool timeoutExpected)
    {
        await using var fixture = await RestoreDisplayFixture.Create();
        using var transport = new ColdContentHandler(fixture.Options, "revoke");
        var clock = new CelebrationTestClock();
        var guard = TimeSpan.FromSeconds(3);
        using var testLifetime = new CancellationTokenSource();
        var browserEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), fixture.Vault, fixture.Options,
            authorizationBrowser: _ => browserEntered.TrySetResult());
        using var host = new ScmAccountBridgeHost(oauth,
            new ScmProfileCacheStore(Path.Combine(fixture.Root, "profile")), fixture.Settings.EnvironmentName, () => null)
        {
            LoginMutationGateClock = clock
        };
        using var dispatcher = new AccountBridgeDispatcher(host);
        var restored = await host.GetCurrentAsync(testLifetime.Token).WaitAsync(guard);
        var owner = restored.Context ?? throw new InvalidOperationException("Expected a restored synthetic account.");
        // This host write uses the mutation gate independently of dispatch. A
        // dispatcher write would hold login at the outer barrier instead.
        var write = host.LogoutAsync(owner, testLifetime.Token);
        Task<AccountBridgeDispatchResult>? login = null;
        try
        {
            await transport.Entered.Task.WaitAsync(guard);
            var request = BridgeEnvelope.Request(AccountBridgeRequestNames.Login, "login-mutation-wait",
                host.Generation, new { schemaVersion = 1 });
            login = dispatcher.DispatchAsync(request, testLifetime.Token);
            var limit = TimeSpan.FromSeconds(2);
            AssertEqual(true, clock.Waiting(limit), "login arms a two-second mutation admission deadline");
            clock.Advance(limit - TimeSpan.FromMilliseconds(1));
            AssertEqual(false, login.IsCompleted, "login still waits before the deadline");
            AssertEqual(false, browserEntered.Task.IsCompleted, "login cannot authorize while the write owns the gate");

            if (timeoutExpected)
            {
                clock.Advance(TimeSpan.FromMilliseconds(2));
                var result = await login.WaitAsync(guard);
                AssertEqual(AccountBridgeStableErrors.OperationInProgress, result.Response.Error?.Code,
                    "the fake deadline returns the stable busy error");
                AssertEqual(false, write.IsCompleted, "login times out while the write is still held");
                AssertEqual(false, browserEntered.Task.IsCompleted, "a timed-out login never opens authorization");
            }
            else
            {
                transport.Release.TrySetResult();
                await write.WaitAsync(guard);
                await browserEntered.Task.WaitAsync(guard);
                await host.CancelLoginAsync();
                var result = await login.WaitAsync(guard);
                AssertEqual(AccountBridgeStableErrors.LoginCancelled, result.Response.Error?.Code,
                    "the login admitted after the short write reached authorization");
            }
        }
        finally
        {
            transport.Release.TrySetResult();
            await write.WaitAsync(guard);
            testLifetime.Cancel();
            if (login is not null) await login.WaitAsync(guard);
        }
    }
}
