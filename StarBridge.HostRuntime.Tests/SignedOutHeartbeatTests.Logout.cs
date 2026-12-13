using System.Net;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Support;

internal static partial class SignedOutHeartbeatTests
{
    internal static async Task LogoutStarts()
    {
        // Both cases use the real SCM host/OAuth logout, with only HTTP replaced.
        await LogoutPending(inFlight: false);
        await LogoutPending(inFlight: true);
    }

    private static async Task LogoutPending(bool inFlight)
    {
        var clock = new Clock();
        using var f = new LocalAccountStopTests.Fixture(publication: true, backgroundTime: clock);
        var owner = f.Host.CurrentContext!;
        var privacy = f.Privacy!;
        var saved = privacy.Save(owner, 0, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults, () => true);
        privacy.SetPublicationConsent(owner, saved.Revision, true, () => true);
        Check(f.Runtime.AppStatsHeartbeatScope is not null, "Control session must admit sharing before logout");
        var revokeStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var releaseRevoke = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        f.Transport.RevokeReply = () =>
        {
            revokeStarted.TrySetResult();
            releaseRevoke.Task.GetAwaiter().GetResult();
        };
        using var transport = new PendingHeartbeatTransport(inFlight);
        using var heartbeat = new AppStatsHeartbeatRuntime(new Uri("https://heartbeat.invalid/"), null,
            new DeviceNetworkAdmission(() => true), "test", clock, f.Root, transport,
            diagnostic: _ => { }, usageScope: () => f.Runtime.AppStatsHeartbeatScope)
        { AccountCancellation = f.Runtime.AppStatsHeartbeatCancellation };
        var timer = clock.Timers.Last();
        Task tick = Task.CompletedTask;
        heartbeat.ScheduleHeartbeat = run => tick = run();
        Task? logout = null;
        try
        {
            if (inFlight)
            {
                clock.Now += AppStatsHeartbeatRuntime.Interval;
                timer.Fire();
                await transport.Started.Task.WaitAsync(FirstUseTestWait.Bound);
                Check(!tick.IsCompleted && !transport.Token.IsCancellationRequested, "Control POST is in flight");
            }
            logout = Task.Run(() => f.Host.LogoutAsync(owner, default));
            await revokeStarted.Task.WaitAsync(FirstUseTestWait.Bound);
            Check(!logout.IsCompleted && f.Vault.Deleted && f.Host.CurrentContext == owner,
                "Remote revoke must still be waiting after local retirement");
            Check(f.Runtime.AppStatsHeartbeatScope is null, "Logout immediately removes the heartbeat scope");
            if (inFlight)
            {
                Check(transport.Token.IsCancellationRequested, "Logout cancels the original POST token");
                await tick.WaitAsync(FirstUseTestWait.Bound);
                Check(transport.Cancelled, "The original transport physically observes cancellation");
            }
            for (var i = 0; i < 3; i++)
            {
                clock.Now += AppStatsHeartbeatRuntime.Interval;
                timer.Fire();
                await tick.WaitAsync(FirstUseTestWait.Bound);
            }
            Check(transport.Requests == (inFlight ? 1 : 0), "No heartbeats may start while revoke waits");
            releaseRevoke.TrySetResult();
            await logout.WaitAsync(FirstUseTestWait.Bound);
            Check(f.Runtime.AppStatsHeartbeatScope is null, "Completed logout remains silent");
            f.RequireLocalStateUnchanged();
        }
        finally
        {
            releaseRevoke.TrySetResult();
            transport.Release.TrySetResult();
            if (logout is not null) await logout.WaitAsync(FirstUseTestWait.Bound);
            await tick.WaitAsync(FirstUseTestWait.Bound);
        }
    }

    private sealed class PendingHeartbeatTransport(bool hold) : HttpMessageHandler
    {
        internal readonly TaskCompletionSource Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal int Requests;
        internal CancellationToken Token;
        internal bool Cancelled;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri?.Host == "heartbeat.invalid" && request.Method == HttpMethod.Post,
                "Only synthetic heartbeat POSTs are allowed");
            Requests++;
            Token = token;
            Started.TrySetResult();
            if (hold)
                try { await Release.Task.WaitAsync(token); }
                catch (OperationCanceledException) { Cancelled = true; throw; }
            return new(HttpStatusCode.OK) { Content = new StringContent("{}") };
        }
    }
}
