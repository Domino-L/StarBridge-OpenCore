using System.Reflection;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;

internal static class RoomLeaseTests
{
    internal static void Observe(ScmAccountBridgeHost host, int? status) =>
        typeof(ScmAccountBridgeHost).GetMethod("ObserveRealtime", BindingFlags.NonPublic | BindingFlags.Instance)!
            .Invoke(host, [host.CurrentContext, host.Generation, new Func<bool>(() => true), status]);

    internal static async Task Exercise(ScmAccountBridgeHost host, CelebrationTestClock clock,
        Func<int> requests, Func<int> posts, Func<bool> retained)
    {
        var interval = TimeSpan.FromSeconds(4);
        Task Scheduled() => CelebrationTestClock.Until(() => clock.Waiting(interval));
        void Expect(int count)
        {
            if (posts() != count || !retained())
                throw new Exception($"Expected {count} leases and retained membership, got {posts()} leases");
        }

        Observe(host, 1);
        host.EnableRoomMembershipKeepalive(interval);
        try
        {
            await Scheduled();
            Expect(1);
            clock.Advance(TimeSpan.FromSeconds(1));
            Observe(host, 1);
            Observe(host, 2);
            clock.Advance(TimeSpan.FromSeconds(2));
            Expect(1);
            if (!clock.Waiting(TimeSpan.FromSeconds(1))) throw new Exception("Healthy ACK shifted cadence");
            clock.Advance(TimeSpan.FromSeconds(1));
            await Scheduled();
            Expect(2);

            var before = requests();
            Observe(host, null);
            clock.Advance(interval); // Still inside the five-second self display grace.
            await Scheduled();
            Expect(2);
            if (requests() != before) throw new Exception("Disconnected lease made a request during grace");
            clock.Advance(interval);
            await Scheduled();
            Expect(2);
            if (requests() != before) throw new Exception("Disconnected lease made a request after grace");

            clock.Advance(TimeSpan.FromSeconds(1));
            Observe(host, 2);
            Observe(host, 2);
            await Scheduled(); // No clock advance. The previous deadline is still three seconds away.
            Expect(3);
            clock.Advance(interval);
            await Scheduled();
            Expect(4);

            before = requests();
            clock.Advance(TimeSpan.FromSeconds(26)); // Exactly at the 30-second ACK expiry.
            await Scheduled();
            Expect(4);
            if (requests() != before) throw new Exception("Expired ACK allowed a renewal request");
        }
        finally
        {
            host.Dispose();
            await host.RoomKeepaliveCompletion.WaitAsync(TimeSpan.FromSeconds(3));
        }
    }
}

internal static partial class SharingReviewRegressionTests
{
    internal static async Task LegacyRoomLease()
    {
        var root = Directory.CreateTempSubdirectory("roomlease-").FullName;
        try
        {
            var clock = new CelebrationTestClock();
            using var f = new M04jRoom(root, clock: clock);
            await RoomLeaseTests.Exercise(f.Host, clock, () => f.Transport.Reads + f.Transport.Posts,
                () => f.Transport.Posts, () => f.Host.ReadOverlayPresetTrigger() == (true, "one") &&
                    f.Host.HasRoomPublication(f.Owner, f.Host.Generation));
        }
        finally { Directory.Delete(root, true); }
    }

    internal static async Task RoomLeasePrivacy()
    {
        var root = Directory.CreateTempSubdirectory("roomlease-privacy-").FullName;
        try
        {
            using var f = new M04jRoom(root, false);
            await f.Renew();
            Check(f.Transport.Posts == 1, "Room-only member starts with a live observation");
            var reads = f.Transport.Reads;
            await f.Store.SetPublicationPausedAsync(f.Owner, f.Store.Read(f.Owner).Revision, true, () => true);
            RoomLeaseTests.Observe(f.Host, null);
            RoomLeaseTests.Observe(f.Host, 1);
            await f.Renew();
            Check(f.Transport.Reads == reads && f.Transport.Posts == 1, "Recovery cannot undo a pause");
            await f.Store.SetPublicationPausedAsync(f.Owner, f.Store.Read(f.Owner).Revision, false, () => true);
            await f.Renew();
            Check(f.Transport.Posts == 2, "Clearing the pause restores the online control");
            reads = f.Transport.Reads;
            RoomLeaseTests.Observe(f.Host, 3);
            await f.Main.TickAsync();
            await f.Renew();
            Check(f.Transport.Reads == reads && f.Transport.Posts == 2, "Invisible member cannot renew");
            // Leaving invisible with realtime still connected must not wake the loop early.
            RoomLeaseTests.Observe(f.Host, 1);
            var signal = (TaskCompletionSource)typeof(ScmAccountBridgeHost).GetField("_roomLeaseRecovery",
                BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(f.Host)!;
            Check(!signal.Task.IsCompleted, "Invisible to online without a drop keeps the renewal cadence");
        }
        finally { Directory.Delete(root, true); }
    }
}

internal static partial class CoreSpacesTests
{
    internal static async Task CoreRoomLease()
    {
        using var core = new CoreFixture();
        using var relay = new RelayTrap();
        var clock = new CelebrationTestClock();
        using var client = new NativeClient(new ScmHttpClient(core), Options(FixtureOrigin, unifyDirect: true),
            "owner", "fixture-a", relay, realtimeClock: clock);
        var party = await client.Write(Create("PARTY", "Synthetic lease"));
        var key = party.GetProperty("spaceKey").GetString()!;
        await client.Read(new { operation = "history", kind = "PARTY", spaceKey = key });
        var field = typeof(ScmAccountBridgeHost).GetField("_corePartyPresence",
            BindingFlags.Instance | BindingFlags.NonPublic)!;
        var selected = field.GetValue(client.Host);
        Check(selected is not null, "Opening PARTY history establishes a renewal target");
        await RoomLeaseTests.Exercise(client.Host, clock, () => core.Calls, () => core.Keepalives,
            () => ReferenceEquals(field.GetValue(client.Host), selected) && core.KeepaliveBodyValid);
    }
}
