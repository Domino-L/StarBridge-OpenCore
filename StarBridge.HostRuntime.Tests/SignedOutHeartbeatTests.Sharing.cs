using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Support;

internal static partial class SignedOutHeartbeatTests
{
    // Every way of switching sharing off, through the real store and account owner.
    private static async Task SharingOffBetweenTicks()
    {
        foreach (var save in new[] { true, false })
            foreach (var tickWhileOff in new[] { false, true })
            {
                using var f = new SharingFixture();
                await f.TickAsync();
                // Refused by the server, so these seconds wait for the next heartbeat.
                f.Transport.Status = HttpStatusCode.ServiceUnavailable;
                f.Meter.Seconds = 11;
                await f.TickAsync();
                f.Transport.Status = HttpStatusCode.OK;
                f.Meter.Seconds = 3;
                f.Off(save);
                f.Meter.Seconds += 13;
                if (tickWhileOff) { await f.TickAsync(); f.Meter.Seconds += 5; }
                f.On();
                f.Meter.Seconds += 2;
                await f.TickAsync();
                f.Meter.Seconds = 7;
                await f.TickAsync();
                f.Deltas(0, 11, 0, 7);
            }
    }

    // Off and on again after the heartbeat took the seconds, before it took the token.
    private static async Task SharingOffDuringCheck()
    {
        using var f = new SharingFixture();
        await f.TickAsync();
        f.Meter.Seconds = 10;
        f.BeforeCancellation = () =>
        {
            f.Meter.Seconds += 4;
            f.Off(save: true);
            f.Meter.Seconds += 8;
            f.On();
        };
        await f.TickAsync();
        Check(f.BeforeCancellation is null, "sharing was switched off during the check");
        f.Meter.Seconds += 7;
        await f.TickAsync();
        f.Deltas(0, 0, 7);
    }

    // The check has already read "on" when sharing is switched off. A live token
    // here would look unchanged at the next heartbeat, after sharing is on again.
    private static Task SharingOffWhileTokenIsRead()
    {
        using var f = new SharingFixture();
        Check(f.TokenAcrossOff().IsCancellationRequested, "a token from across the switch must be cancelled");
        return Task.CompletedTask;
    }

    private static async Task SharingOffInFlight()
    {
        using var f = new SharingFixture();
        await f.TickAsync();
        f.Transport.Hold = true;
        f.Meter.Seconds = 21;
        var tick = f.StartTick();
        await f.Transport.Entered.Task.WaitAsync(FirstUseTestWait.Bound);
        f.Off(save: true);
        f.On();
        Check(f.Transport.Token.IsCancellationRequested, "switching sharing off cancels the POST in flight");
        await tick.WaitAsync(FirstUseTestWait.Bound);
        f.Transport.Hold = false;
        await f.TickAsync();
        f.Meter.Seconds = 5;
        await f.TickAsync();
        f.Deltas(0, 21, 0, 5);
    }

    private static async Task SharingOffBeforeFallback()
    {
        using var f = new SharingFixture();
        f.Transport.Status = HttpStatusCode.NotFound;
        f.Transport.BeforeResponse = () => { f.Off(save: true); f.On(); };
        await f.TickAsync();
        Check(f.Transport.Deltas.Count == 1, "sharing switched off during v2 prevents the legacy POST, even when it is on again");
    }

    private static async Task SharingKeptOn()
    {
        using var f = new SharingFixture();
        await f.TickAsync();
        f.Meter.Seconds = 30;
        await f.TickAsync();
        f.Transport.Status = HttpStatusCode.ServiceUnavailable;
        f.Meter.Seconds = 12;
        await f.TickAsync();
        f.Transport.Status = HttpStatusCode.OK;
        // An ordinary save while sharing stays on is not a withdrawal.
        f.Save(enabled: true);
        f.Meter.Seconds = 9;
        await f.TickAsync();
        f.Deltas(0, 30, 12, 21);
    }

    // Going invisible is stored as a pause and leaves the sharing choice alone.
    private static async Task InvisiblePauseUnchanged()
    {
        using var f = new SharingFixture();
        await f.TickAsync();
        f.Meter.Seconds = 14;
        f.Pause(true);
        f.Pause(false);
        await f.TickAsync();
        f.Transport.Hold = true;
        f.Meter.Seconds = 6;
        var tick = f.StartTick();
        await f.Transport.Entered.Task.WaitAsync(FirstUseTestWait.Bound);
        f.Pause(true);
        f.Pause(false);
        Check(!f.Transport.Token.IsCancellationRequested, "an invisible pause does not cancel the POST in flight");
        f.Transport.Release.TrySetResult();
        await tick.WaitAsync(FirstUseTestWait.Bound);
        f.Deltas(0, 14, 6);
    }

    private sealed class SharingFixture : IDisposable
    {
        private readonly Clock _clock = new();
        private readonly LocalAccountStopTests.Fixture _account;
        private readonly AppStatsHeartbeatRuntime _heartbeat;
        private readonly Clock.Timer _timer;
        private Task _tick = Task.CompletedTask;
        internal Action? BeforeCancellation;
        internal readonly SharingMeter Meter = new();
        internal readonly SharingTransport Transport = new();
        private LocalPrivacyStore Privacy => _account.Privacy!;
        private StarBridge.NativeBridge.BridgeAccountContext Owner => _account.Host.CurrentContext!;

        internal SharingFixture()
        {
            _account = new(publication: true, backgroundTime: _clock);
            On();
            _heartbeat = new(new Uri("https://heartbeat.invalid/"), Meter, new DeviceNetworkAdmission(() => true), "test",
                _clock, _account.Root, Transport, diagnostic: _ => { }, usageScope: () => _account.Runtime.AppStatsHeartbeatScope)
            {
                AccountCancellation = generation =>
                {
                    var before = BeforeCancellation;
                    BeforeCancellation = null;
                    before?.Invoke();
                    return _account.Runtime.AppStatsHeartbeatCancellation(generation);
                }
            };
            _timer = _clock.Timers.Last();
            _heartbeat.ScheduleHeartbeat = run => _tick = run();
        }

        internal void Save(bool enabled) => Privacy.Save(Owner, Privacy.Read(Owner).Revision, Guid.NewGuid().ToString("N"),
            LocalPrivacySettings.EditorDefaults with { PublicationEnabled = enabled }, () => true);

        internal void On()
        {
            Save(enabled: true);
            Privacy.SetPublicationConsent(Owner, Privacy.Read(Owner).Revision, true, () => true);
            Check(_account.Runtime.AppStatsHeartbeatScope is not null, "sharing is on");
        }

        internal void Off(bool save)
        {
            if (save) Save(enabled: false);
            else Privacy.SetPublicationConsent(Owner, Privacy.Read(Owner).Revision, false, () => true);
            Check(_account.Runtime.AppStatsHeartbeatScope is null, "sharing is off");
        }

        internal void Pause(bool paused) => Privacy.SetPublicationPaused(Owner, Privacy.Read(Owner).Revision, paused, () => true);

        // Holds the check at the observation gate, which follows its second (last)
        // policy read, and switches sharing off there.
        internal CancellationToken TokenAcrossOff()
        {
            var generation = _account.Runtime.AppStatsHeartbeatScope!.Value;
            var token = CancellationToken.None;
            var reads = 0;
            var lastRead = false;
            using var reached = new ManualResetEventSlim();
            using var gateHeld = new ManualResetEventSlim();
            Thread? check = null;
            check = new Thread(() => token = _account.Runtime.AppStatsHeartbeatCancellation(generation)) { IsBackground = true };
            Privacy.BeforePublicationFileRead = () =>
            {
                if (Thread.CurrentThread != check || ++reads != 2) return;
                reached.Set();
                gateHeld.Wait(FirstUseTestWait.Bound);
                Volatile.Write(ref lastRead, true);
            };
            check.Start();
            Check(reached.Wait(FirstUseTestWait.Bound), "the check reads the policy for both lanes");
            lock (Privacy.PublicationObservationGate)
            {
                gateHeld.Set();
                Check(SpinWait.SpinUntil(() => Volatile.Read(ref lastRead) &&
                    (check.ThreadState & ThreadState.WaitSleepJoin) != 0, FirstUseTestWait.Bound), "the check waits at the gate");
                Privacy.BeforePublicationFileRead = null;
                Off(save: true);
            }
            Check(check.Join(FirstUseTestWait.Bound), "the check finishes");
            return token;
        }

        internal Task StartTick()
        {
            _clock.Now += AppStatsHeartbeatRuntime.Interval;
            _timer.Fire();
            return _tick;
        }

        internal Task TickAsync() => StartTick().WaitAsync(FirstUseTestWait.Bound);

        internal void Deltas(params long[] expected) => Check(Transport.Deltas.SequenceEqual(expected),
            "unexpected deltas: " + string.Join(",", Transport.Deltas));

        public void Dispose()
        {
            Transport.Release.TrySetResult();
            _heartbeat.Dispose();
            Transport.Dispose();
            _account.Dispose();
        }
    }

    private sealed class SharingMeter : IInformationOverlayUsageMeter
    {
        internal long Seconds;
        public bool IsOverlayOpen => true;
        public long TakeOpenSeconds() => Interlocked.Exchange(ref Seconds, 0);
    }

    private sealed class SharingTransport : HttpMessageHandler
    {
        internal readonly List<long> Deltas = [];
        internal readonly TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal HttpStatusCode Status = HttpStatusCode.OK;
        internal Action? BeforeResponse;
        internal bool Hold;
        internal CancellationToken Token;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri?.Host == "heartbeat.invalid" && request.Method == HttpMethod.Post,
                "Only synthetic heartbeat POSTs are allowed");
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            Deltas.Add(body.RootElement.GetProperty("overlayUsageSecondsDelta").GetInt64());
            Token = token;
            if (Hold) { Entered.TrySetResult(); await Release.Task.WaitAsync(token); }
            BeforeResponse?.Invoke();
            return new(Status) { Content = new StringContent("{\"heartbeatProtocol\":2}") };
        }
    }
}
