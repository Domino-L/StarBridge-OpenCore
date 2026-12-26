using System.Net;
using StarBridge.Core.Presence;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Settings;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static partial class SignedOutHeartbeatTests
{
    internal static (string Name, Func<Task> Test)[] Cases =>
    [
        ("Signed-out heartbeat stays silent past the first real interval", SignedOut),
        ("Signed-out heartbeat resumes after sign-in with sharing allowed", SignedIn),
        ("Signed-out heartbeat stays silent when sharing disallows", SharingDisallows),
        ("Signed-out heartbeat stops again after sign-out", SignOut),
        ("Signed-out heartbeat rechecks logout before legacy fallback", Fallback),
        ("Signed-out heartbeat NativeHost uses the sharing authority", Wiring),
        ("Heartbeat drops usage from before and while sharing was off between ticks", SharingOffBetweenTicks),
        ("Heartbeat drops usage from sharing switched off during its own check", SharingOffDuringCheck),
        ("Heartbeat token is cancelled when sharing is switched off while it is checked", SharingOffWhileTokenIsRead),
        ("Heartbeat in flight is cancelled when sharing is switched off", SharingOffInFlight),
        ("Heartbeat does not fall back after sharing was switched off", SharingOffBeforeFallback),
        ("Heartbeat keeps every second while sharing stays on", SharingKeptOn),
        ("Heartbeat keeps its usage across an invisible pause", InvisiblePauseUnchanged)
    ];

    private static async Task SignedOut()
    {
        // Public HTTP deliberately remains admitted: the sender must enforce
        // account ownership, regardless of which signed-out mode admitted it.
        using var f = new Fixture();
        using var runtime = f.Create(usageScope: () => null);
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval + TimeSpan.FromSeconds(1));
        Check(f.Requests == 0, "signed-out start must not POST a persistent device ID");
        Check(!File.Exists(Path.Combine(f.Root, "app-client-id.txt")), "no signed-out client ID creation");
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval * 3);
        Check(f.Requests == 0, "all subsequent signed-out intervals remain silent");
    }

    private static async Task SignedIn()
    {
        using var f = new Fixture();
        using var runtime = f.Create();
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval + TimeSpan.FromSeconds(1));
        Check(f.Requests == 0, "production account scope denies signed-out start");
        f.Host.SetSession(true);
        Check(f.Account.AppStatsHeartbeatScope == f.Host.Generation, "existing sharing authority permits this session");
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval - TimeSpan.FromSeconds(2));
        Check(f.Requests == 0, "no early heartbeat after sign-in");
        await f.AdvanceAsync(TimeSpan.FromSeconds(3));
        Check(f.Requests == 1, "signed-in permitted account sends after the real interval");
    }

    private static async Task SharingDisallows()
    {
        foreach (var refusal in new[] { "disabled", "unasked", "revoked", "paused", "invisible" })
        {
            using var f = new Fixture(consent: refusal != "unasked");
            f.Host.SetSession(true);
            var revision = f.Privacy.Read(f.Owner).Revision;
            switch (refusal)
            {
                case "disabled":
                    f.Privacy.Save(f.Owner, revision, Guid.NewGuid().ToString("N"),
                        LocalPrivacySettings.EditorDefaults with { PublicationEnabled = false }, () => true);
                    break;
                case "revoked": f.Privacy.SetPublicationConsent(f.Owner, revision, false, () => true); break;
                case "paused": f.Privacy.SetPublicationPaused(f.Owner, revision, true, () => true); break;
                case "invisible": f.SetVisibility(PlayerPresenceVisibilityMode.Invisible); break;
            }
            Check(f.Account.AppStatsHeartbeatScope is null, refusal + " denies sharing authority");
            using var runtime = f.Create();
            await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval + TimeSpan.FromSeconds(1));
            Check(f.Requests == 0, refusal + " must send zero heartbeat requests");
        }
    }

    private static async Task SignOut()
    {
        using var f = new Fixture();
        f.Host.SetSession(true);
        using var runtime = f.Create();
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval + TimeSpan.FromSeconds(1));
        Check(f.Requests == 1, "control heartbeat sent before logout");
        f.Host.SetSession(false);
        Check(f.Account.AppStatsHeartbeatScope is null, "logout removes sharing scope");
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval * 4);
        Check(f.Requests == 1, "logout stops every later heartbeat while public HTTP stays admitted");
    }

    private static async Task Fallback()
    {
        using var f = new Fixture();
        f.Host.SetSession(true);
        f.Transport.BeforeResponse = () => f.Host.SetSession(false);
        f.Transport.Status = HttpStatusCode.NotFound;
        using var runtime = f.Create();
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval + TimeSpan.FromSeconds(1));
        Check(f.Requests == 1, "logout during v2 prevents a second POST to legacy heartbeat");
        await f.AdvanceAsync(AppStatsHeartbeatRuntime.Interval);
        Check(f.Requests == 1, "fallback must not restart signed-out heartbeats");
    }

    private static Task Wiring()
    {
        using var source = typeof(SignedOutHeartbeatTests).Assembly.GetManifestResourceStream("NativeHost.Program.cs");
        using var reader = new StreamReader(source ?? throw new Exception("Missing NativeHost composition source"));
        var program = reader.ReadToEnd();
        Check(program.Contains(
            "usageScope: () => accountBinding.Read(owner => owner.AppStatsHeartbeatScope, (long?)null)",
            StringComparison.Ordinal), "NativeHost must pass the current account sharing authority");
        Check(program.Contains("AccountCancellation = generation => accountBinding.Read(", StringComparison.Ordinal) &&
            program.Contains("owner => owner.AppStatsHeartbeatCancellation(generation), new CancellationToken(true))", StringComparison.Ordinal),
            "NativeHost must bind POST cancellation to the current account generation");
        return Task.CompletedTask;
    }

    private static void Check(bool condition, string message)
    { if (!condition) throw new InvalidOperationException(message); }

    private sealed class Fixture : IDisposable
    {
        internal readonly string Root = Directory.CreateTempSubdirectory("signed-out-heartbeat-").FullName;
        internal readonly BridgeAccountContext Owner = new("test", "heartbeat.invalid", "synthetic");
        internal readonly Host Host;
        internal readonly LocalPrivacyStore Privacy;
        internal readonly PresenceVisibilityStore Visibility;
        internal readonly AccountBridgeRuntime Account;
        internal readonly Clock Time = new();
        internal readonly Transport Transport = new();
        internal int Requests => Transport.Requests;
        private Clock.Timer? _timer;
        private Task _tick = Task.CompletedTask;

        internal Fixture(bool consent = true)
        {
            Host = new(Owner);
            Privacy = new(Root);
            Visibility = new(Root);
            Privacy.Save(Owner, 0, Guid.NewGuid().ToString("N"), LocalPrivacySettings.EditorDefaults, () => true);
            if (consent) Privacy.SetPublicationConsent(Owner, Privacy.Read(Owner).Revision, true, () => true);
            Account = new(Host, privacy: Privacy, visibility: Visibility, backgroundTime: Time);
        }

        internal void SetVisibility(PlayerPresenceVisibilityMode mode) =>
            Visibility.Save(mode, Visibility.Read().Revision, () => { });

        internal AppStatsHeartbeatRuntime Create(Func<long?>? usageScope = null)
        {
            var runtime = new AppStatsHeartbeatRuntime(new Uri("https://heartbeat.invalid/"), null,
                new DeviceNetworkAdmission(() => true), "test", Time, Root, Transport,
                diagnostic: _ => { }, visibility: () => Account.AppStatsPresenceVisibilityMode,
                usageScope: usageScope ?? (() => Account.AppStatsHeartbeatScope));
            _timer = Time.Timers.Last();
            Check(_timer.Period == AppStatsHeartbeatRuntime.Interval, "real production timer period");
            runtime.ScheduleHeartbeat = run => _tick = run();
            return runtime;
        }

        internal async Task AdvanceAsync(TimeSpan duration)
        {
            // Only the selected heartbeat scheduler is driven. Other account
            // background timers stay dormant; no account/SCM transport exists.
            var target = Time.Now + duration;
            var timer = _timer ?? throw new Exception("Heartbeat not created");
            while (!timer.Disposed && timer.Next <= target)
            {
                Time.Now = timer.Next;
                timer.Fire();
                await _tick;
            }
            Time.Now = target;
        }

        public void Dispose()
        {
            Account.Dispose();
            Directory.Delete(Root, true);
        }
    }

    private sealed class Transport : HttpMessageHandler
    {
        internal int Requests;
        internal Action? BeforeResponse;
        internal HttpStatusCode Status = HttpStatusCode.OK;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.Method == HttpMethod.Post && request.RequestUri?.AbsolutePath is
                "/api/app-stats/v2/heartbeat" or "/api/app-stats/heartbeat", "only heartbeat POSTs reach the fake transport");
            Requests++;
            BeforeResponse?.Invoke();
            return Task.FromResult(new HttpResponseMessage(Status) { Content = new StringContent("{}") });
        }
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.UnixEpoch;
        internal readonly List<Timer> Timers = [];
        public override DateTimeOffset GetUtcNow() => Now;
        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            var timer = new Timer(this, callback, state, dueTime, period);
            Timers.Add(timer);
            return timer;
        }
        internal sealed class Timer(Clock clock, TimerCallback callback, object? state, TimeSpan due, TimeSpan period) : ITimer
        {
            internal DateTimeOffset Next = clock.Now + due;
            internal TimeSpan Period = period;
            internal bool Disposed;
            internal void Fire() { Next += Period; callback(state); }
            public bool Change(TimeSpan nextDue, TimeSpan nextPeriod)
            { Next = clock.Now + nextDue; Period = nextPeriod; return !Disposed; }
            public void Dispose() => Disposed = true;
            public ValueTask DisposeAsync() { Dispose(); return ValueTask.CompletedTask; }
        }
    }

    private sealed class Host(BridgeAccountContext owner) : IAccountBridgeHost
    {
        private bool _signedIn;
        public long Generation { get; private set; }
        public BridgeAccountContext? CurrentContext => _signedIn ? owner : null;
        public bool PresenceRequiresSessionConfirmation => false;
        public event Action<long>? AccountChanged { add { } remove { } }
        internal void SetSession(bool signedIn) { _signedIn = signedIn; Generation++; }
        private static Task<T> Unexpected<T>() => throw new Exception("Unexpected account operation");
        public Task<AccountBridgeSessionProjection> GetCurrentAsync(CancellationToken t) => Unexpected<AccountBridgeSessionProjection>();
        public Task<AccountBridgeSessionProjection> LoginAsync(CancellationToken t) => Unexpected<AccountBridgeSessionProjection>();
        public Task CancelLoginAsync() => Task.CompletedTask;
        public Task LogoutAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<bool>();
        public Task<AccountBridgeProfileProjection> GetProfileAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<AccountBridgeProfileProjection>();
        public Task<PersonalProfileDocumentContract> GetPersonalProfileAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<PersonalProfileDocumentContract>();
        public Task<PersonalProfileDocumentContract> UpdatePersonalProfileAsync(BridgeAccountContext c, PersonalProfilePresentationUpdateContract p, CancellationToken t) => Unexpected<PersonalProfileDocumentContract>();
        public Task<AccountBridgeOfficialFleetProjection> GetOfficialFleetAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<AccountBridgeOfficialFleetProjection>();
        public Task<AccountBridgeCompatibilityProjection> GetCompatibilityStateAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeCompatibilityProjection> LinkLegacyAccountAsync(BridgeAccountContext c, AccountBridgeLegacyCredential? p, CancellationToken t) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeCompatibilityProjection> CreateCompatibilityIdentityAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<AccountBridgeCompatibilityProjection>();
        public Task<AccountBridgeProfileProjection> PatchPreferencesAsync(BridgeAccountContext c, AccountBridgePreferencePatch p, CancellationToken t) => Unexpected<AccountBridgeProfileProjection>();
        public Task<bool> ClearProfileCacheAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<bool>();
        public Task<AccountBridgeIdentityProjection> GetGameIdentityPolicyAsync(BridgeAccountContext c, CancellationToken t) => Unexpected<AccountBridgeIdentityProjection>();
    }
}
