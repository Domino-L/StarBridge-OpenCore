using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.HostRuntime.Privacy;
using StarBridge.HostRuntime.Settings;
using StarBridge.NativeBridge;

internal static partial class OfficialFleetConnectedTests
{
    /// <summary>The real runtime and loop, with a file for the presence choice. Only the network is not real.</summary>
    private sealed class IdleRuntime : IDisposable
    {
        private const BindingFlags Hidden = BindingFlags.Instance | BindingFlags.NonPublic;
        private readonly string _root = Directory.CreateTempSubdirectory("sb-r54-idle-").FullName;
        private readonly Wire _wire = new();
        private readonly ScmAccountBridgeHost _host;
        private readonly AccountBridgeRuntime _runtime;
        private readonly PresenceVisibilityBridge _presence;
        internal readonly FakeTransport Transport = new();
        internal int Looks, Snapshots;
        internal volatile bool Open;
        internal OfficialFleetConnectedReporter Reporter => _runtime.OfficialFleetConnectedReporter!;

        /// <param name="most">Where it goes round in circles, this ends it.</param>
        internal IdleRuntime(TimeProvider? clock, int most, bool start = true)
        {
            _host = new(OAuth(_wire), new ScmProfileCacheStore(_root), "integration", () => null, initialSession: Session());
            var saved = new PresenceVisibilityStore(_root);
            saved.Save(StarBridge.Core.Presence.PlayerPresenceVisibilityMode.Online, saved.Read().Revision, () => { });
            // Nothing else runs by itself.
            _runtime = new(_host, privacy: new LocalPrivacyStore(_root), visibility: saved, backgroundTime: new CelebrationTestClock());
            _presence = (PresenceVisibilityBridge)typeof(AccountBridgeRuntime).GetField("_presenceVisibility", Hidden)!.GetValue(_runtime)!;
            _presence.SnapshotCaptured = () => Interlocked.Increment(ref Snapshots);
            var want = new OfficialFleetConnectedIntent(_host.CurrentContext!, _host.Generation, Report());
            Observe(1);
            Confirm();
            Check(_runtime.ConfigureOfficialFleetConnected(clock, start, desired: () =>
            {
                if (Interlocked.Increment(ref Looks) > most) return null;
                // The real conditions are looked at each time. Only their answer is replaced.
                _runtime!.DesiredOfficialFleetConnected();
                return Open ? want : null;
            }, transport: Transport), "configured");
        }

        internal void Observe(int? status) => _host.GetType().GetMethod("ObserveRealtime", Hidden,
            [typeof(BridgeAccountContext), typeof(long), typeof(Func<bool>), typeof(int?)])!.Invoke(_host,
            [_host.CurrentContext, _host.Generation, new Func<bool>(() => true), status]);
        internal void Confirm() => _presence.ConfirmObservedModeForExplicitSharing(_host.CurrentContext!, _host.Generation);
        internal string? Unavailable => _presence.ReadPublicationSnapshot(false, false).SuspensionError;

        internal void Hide(string why)
        {
            Open = false;
            if (why == "invisible") Observe(3);
            else if (why == "no connection") Observe(null);
            else
            {
                typeof(PresenceVisibilityBridge).GetField("_confirmed", Hidden)!.SetValue(_presence, null);
                Reporter.Wake();
            }
        }

        internal void Show(string why)
        {
            Open = true;
            Observe(1);
            if (why != "identity not confirmed") return;
            Confirm();
            _ = Reporter.RevalidateAsync();
        }

        public void Dispose()
        {
            _runtime.Dispose();
            _host.Dispose();
            _wire.Dispose();
            try { Directory.Delete(_root, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    // Looking at the conditions tells everybody that he is not visible, and that withdraws the reporter. With nothing to
    // withdraw this must not make it look again: it did so without an end, as fast as it could.
    internal static async Task HiddenLooksOnlyFromTimeToTime()
    {
        foreach (var why in new[] { "invisible", "no connection", "identity not confirmed" })
        {
            var clock = new CelebrationTestClock();
            using var it = new IdleRuntime(clock, 20_000);
            it.Open = true;
            _ = it.Reporter.RevalidateAsync();
            await Until(() => it.Transport.CallsNow() is ["PUT"], why + ": reported first");

            // No time passes: it is withdrawn at once, and once.
            it.Hide(why);
            await Until(() => it.Transport.CallsNow() is ["PUT", "DELETE"], why + ": withdrawn at once");
            if (why != "invisible") Check(it.Unavailable is not null, why + ": and not because he chose it");

            // What follows a change by itself ends.
            await Task.Delay(300);
            int looks = Volatile.Read(ref it.Looks), snapshots = Volatile.Read(ref it.Snapshots);
            await Task.Delay(300);
            Check(Volatile.Read(ref it.Looks) == looks, $"{why}: looked {Volatile.Read(ref it.Looks)} times although no time passed");
            for (int second = 0; second < 600; second += 5)
            {
                int before = Volatile.Read(ref it.Looks);
                clock.Advance(TimeSpan.FromSeconds(5));
                await Until(() => Volatile.Read(ref it.Looks) > before, why + ": every five seconds");
                // Until it waits again.
                await Until(() => clock.Waiting(TimeSpan.FromSeconds(5)), why + ": waits");
                await Task.Delay(5);
            }
            looks = Volatile.Read(ref it.Looks) - looks;
            snapshots = Volatile.Read(ref it.Snapshots) - snapshots;
            Check(looks is >= 115 and <= 130, $"{why}: {looks} looks in ten minutes");
            Check(snapshots <= looks * 3, $"{why}: read whether he is visible {snapshots} times in ten minutes");
            Check(it.Transport.CallsNow() is ["PUT", "DELETE"], why + ": nothing was sent meanwhile");

            // No time passes here either.
            it.Show(why);
            await Until(() => it.Transport.CallsNow() is ["PUT", "DELETE", "PUT"], why + ": reported at once when he is back");
        }
    }
}
