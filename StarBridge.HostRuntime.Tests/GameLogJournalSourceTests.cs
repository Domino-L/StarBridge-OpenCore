using StarBridge.Core.Events;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

// Crash merge contract: add FleetEventType.DriverCrash and present it through
// LocalGameEventPresentation. The journal tests observe title/detail, not the enum.
// Reuse GameLogRuntime's TimeProvider for the pending deadline. A read with no
// new bytes must drain expired candidates. The log timestamps define the
// separate, inclusive +/-10 second evidence window around Vehicle Destroyed.
// On journal clear, drain accepted candidates on the next read, after the clear.
// On identity/source change, drain accepted candidates in original order with
// their original presentation before accepting events from the new session.
internal static class GameLogJournalSourceTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-09-10T12:05:00Z");
    private static readonly DateTimeOffset CrashLogTime = Now.AddSeconds(-30);
    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset UtcNow = Now;
        public override DateTimeOffset GetUtcNow() => UtcNow;
    }
    private sealed class Fixture : IDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "starbridge-journal-source-" + Guid.NewGuid().ToString("N"));
        internal string Log => Path.Combine(Root, "StarCitizen", "LIVE", "Game.log");
        internal (BridgeAccountContext? Context, long Generation) Owner =
            (new BridgeAccountContext("test", "legacy", "synthetic-source-owner"), 1);
        internal string Expected = "Pilot_A";
        internal GameProcessSession Process;
        internal readonly LocalGameEventJournal Journal;
        internal readonly GameLogRuntime Runtime;
        internal readonly Clock Time = new();
        internal readonly List<LocalEventEntry> Published = [];
        private readonly IDisposable _subscription;
        internal Fixture(string geid = "12345")
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Log)!);
            File.WriteAllText(Log, Line($"nickname=\"Pilot_A\" playerGEID={geid}"));
            Journal = new(Path.Combine(Root, "local-event-log.json"), Time.GetUtcNow);
            Journal.Load();
            _subscription = Journal.SubscribeNewEntries(Published.Add);
            Process = new("running", Log, Now.AddMinutes(-5), "synthetic-source-session");
            Runtime = new(new GameLogSettingsStore(Root), () => Owner, () => Expected,
                () => Process, Time, false, new GameLogLocator(() => [Path.Combine(Root, "StarCitizen")]), Journal);
        }
        internal BridgeEnvelope Call(string operation = "read") => Runtime.Dispatch(BridgeEnvelope.Request(
            "gameLog." + operation, Guid.NewGuid().ToString("N"), Owner.Generation,
            new { schemaVersion = 1 }, Owner.Context)).Response;
        internal void Add(string body) => File.AppendAllText(Log, Line(body));
        internal void Add(string body, int seconds) =>
            File.AppendAllText(Log, $"<{CrashLogTime.AddSeconds(seconds):O}> {body}\n");
        public void Dispose()
        {
            _subscription.Dispose();
            Runtime.Dispose(); Journal.FlushAsync().GetAwaiter().GetResult(); Journal.Dispose();
            // Only this fixture's freshly created temp directory is removed.
            if (!Root.StartsWith(Path.Combine(Path.GetTempPath(), "starbridge-journal-source-"), StringComparison.Ordinal))
                throw new InvalidOperationException("Unexpected test root.");
            Directory.Delete(Root, true);
        }
    }
    private static string Line(string body) => $"<2026-09-10T12:04:00Z> {body}\n";
    private static void Check(bool yes, string message) { if (!yes) throw new Exception(message); }

    private const string CrashGeid = "100200";
    private const string OtherGeid = "100300";
    private const string CrashModel = "ANVL_Lightning_F8C";
    private const string CrashInstance = CrashModel + "_10101";
    private const string CrashShipChannel = "Anvil F8C Lightning : Pilot_A";
    private const string CrashLocation =
        "<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Stanton1_Lorville]";
    private const string CrashDowned = "<SHUDEvent_OnNotification> Added notification \"incapacitated\"";
    private const string CrashDeath = "<UpdateNotificationItem> Notification \"incapacitated\", Action: RemoveIgnore";
    private const string CrashHudExit =
        "<SHUDEvent_OnNotification> Added notification \"You left channel '" + CrashShipChannel + "'\"";

    private static string CrashCollision(string instance = CrashInstance, int playerPilot = 1) =>
        $"[Notice] <FatalCollision> Fatal Collision occured for vehicle {instance} " +
        $"[Part: body, Pos: x: 0, y: 0, z: 0, Zone: Fixture, PlayerPilot: {playerPilot}] " +
        "after hitting entity: Fixture [Zone: Fixture]";

    private static string CrashRelease(string instance = CrashInstance) =>
        $"<Vehicle Control Flow> ClearDriver: Local client node releasing control token for '{instance}'";

    private static string CrashDestroyed(string instance = CrashInstance, string owner = CrashGeid) =>
        $"[Notice] <Vehicle Destroyed> Vehicle '{instance}' [10101] class '{CrashModel}' " +
        $"(owner player [{owner}], driver [0]) destroyed: reason [Collision] level [0] -> [2] flags [4066] " +
        $"killer 'Pilot_A' [{CrashGeid}] authority [0] [Team_CGP4][Vehicle]";

    private static void ReadCrashLog(Fixture f)
    {
        var read = f.Call();
        Check(read.Status == "ok", "Crash fixture read failed: " + read.Error?.Code);
    }

    private static void AddCrashTrip(Fixture f, bool driving = true)
    {
        f.Add("<Join PU> connected shard[pub_sc_alpha_apse1_123]", -5);
        f.Add(CrashLocation, -4);
        f.Add($"<SHUDEvent_OnNotification> Added notification \"You joined channel '{CrashShipChannel}'\"", -3);
        if (driving)
            f.Add($"<Vehicle Control Flow> SetDriver: Local client node accepted '{CrashInstance}'", -2);
        f.Add(CrashDowned, -1);
    }

    private static void StartCrashTrip(Fixture f, bool driving = true)
    {
        ReadCrashLog(f);
        AddCrashTrip(f, driving);
        ReadCrashLog(f);
        Check(f.Published.Any(e => e.EventType == "PlayerEnteredShip") &&
            (!driving || f.Published.Any(e => e.EventType == "PlayerControllingShip")),
            "Fixture must establish ship occupancy and driver context (generic incapacitation stays internal evidence, not a published row)");
        f.Published.Clear();
    }

    private static void AddCrashEnd(Fixture f)
    {
        f.Add(CrashRelease(), 1);
        f.Add(CrashHudExit, 2);
        f.Add(CrashDeath, 3);
    }

    private static void CheckMergedCrash(Fixture f)
    {
        Check(f.Published.Count == 1,
            "Crash and its bound HUD exit must publish one row, got: " +
            string.Join(", ", f.Published.Select(e => e.EventType)));
        var entry = f.Published.Single();
        Check(entry.Title == "本地玩家 驾驶撞毁", "Crash title must come from local event presentation");
        Check(entry.Detail.Contains("F8C 闪电", StringComparison.Ordinal), "Crash detail must include the ship name");
    }

    internal static Task CrashMergeSameRead()
    {
        using var f = new Fixture(CrashGeid);
        StartCrashTrip(f);
        f.Add(CrashCollision(), 0);
        f.Add(CrashDestroyed(), 0);
        AddCrashEnd(f);
        ReadCrashLog(f);
        CheckMergedCrash(f);
        f.Time.UtcNow = Now.AddSeconds(10);
        ReadCrashLog(f);
        CheckMergedCrash(f);
        return Task.CompletedTask;
    }

    internal static Task CrashMergeAcrossReads()
    {
        using var f = new Fixture(CrashGeid);
        StartCrashTrip(f);
        f.Add(CrashCollision(), 0);
        f.Add(CrashRelease(), 1);
        f.Add(CrashHudExit, 2);
        ReadCrashLog(f);
        Check(f.Published.Count == 0, "First read must hold the release and bound HUD exit");
        f.Time.UtcNow = Now.AddSeconds(2);
        f.Add(CrashDestroyed(), 2);
        f.Add(CrashDeath, 3);
        ReadCrashLog(f);
        CheckMergedCrash(f);
        return Task.CompletedTask;
    }

    internal static Task CrashMergeInclusiveWindow()
    {
        using var f = new Fixture(CrashGeid);
        StartCrashTrip(f);
        f.Add(CrashCollision(), 0);
        f.Add(CrashRelease(), 1);
        f.Add(CrashHudExit, 2);
        f.Add(CrashDestroyed(), 10);
        f.Add(CrashDeath, 20);
        ReadCrashLog(f);
        CheckMergedCrash(f);
        return Task.CompletedTask;
    }

    private static (string EventType, string Title, string Detail) CrashRow(LocalEventEntry entry) =>
        (entry.EventType, entry.Title, entry.Detail);

    private static void CheckUnmergedCrash(Fixture f, Fixture baseline, params string[] expectedTypes)
    {
        Check(baseline.Published.Select(e => e.EventType).SequenceEqual(expectedTypes),
            "Non-collision control must produce the intended original rows in log order, got: " +
            string.Join(", ", baseline.Published.Select(e => e.EventType)));
        Check(f.Published.Select(CrashRow).SequenceEqual(baseline.Published.Select(CrashRow)),
            "Fallback must preserve event type, title, detail and publication order, got: " +
            string.Join(", ", f.Published.Select(CrashRow)));
    }

    internal static Task CrashMergeFallback(string scenario)
    {
        using var f = new Fixture(CrashGeid);
        using var baseline = new Fixture(CrashGeid);
        var passenger = scenario == "passenger";
        StartCrashTrip(f, driving: !passenger);
        StartCrashTrip(baseline, driving: !passenger);
        if (scenario is not ("missing collision" or "passenger"))
            f.Add(CrashCollision(playerPilot: scenario == "non-pilot collision" ? 0 : 1), 0);

        var hasRelease = scenario != "missing release" && !passenger;
        var hasLocalDeath = scenario is not ("missing death" or "other player death");
        foreach (var fixture in new[] { f, baseline })
        {
            if (scenario != "missing destroyed")
                fixture.Add(CrashDestroyed(
                    instance: scenario == "other instance" ? CrashModel + "_20202" : CrashInstance,
                    owner: scenario == "other owner" ? OtherGeid : CrashGeid), 0);
            var outsideWindow = scenario == "outside window";
            if (outsideWindow) fixture.Add(CrashDeath, 3);
            var releaseAt = outsideWindow ? 11 : 1;
            if (hasRelease) fixture.Add(CrashRelease(), releaseAt);
            fixture.Add(CrashHudExit, releaseAt + 1);
            if (hasLocalDeath && !outsideWindow) fixture.Add(CrashDeath, 3);
            if (scenario == "other player death")
                fixture.Add($"[Notice] <Recv Unbind Batch Add Player> Unbind Batch Add sent for player in batch 12 " +
                    $"playerGEID={OtherGeid} sessionId=\"fixture\" entityId={OtherGeid}, className=\"Player\", " +
                    "classCrc=2961494058, parentEntityId=30101", 3);
            ReadCrashLog(fixture);
        }

        var expected = new List<string>();
        if (scenario == "outside window") expected.Add("PlayerDied");
        if (hasRelease) expected.Add("PlayerStoppedDrivingShip");
        expected.Add("PlayerExitedShip");
        if (hasLocalDeath && scenario != "outside window") expected.Add("PlayerDied");

        if (scenario is not ("missing collision" or "passenger" or "non-pilot collision"))
        {
            f.Time.UtcNow = Now.AddSeconds(10);
            ReadCrashLog(f);
        }
        CheckUnmergedCrash(f, baseline, expected.ToArray());
        return Task.CompletedTask;
    }

    internal static Task CrashMergeUnrelatedEntryIsImmediate()
    {
        using var f = new Fixture(CrashGeid);
        StartCrashTrip(f);
        f.Add(CrashCollision(), 0);
        f.Add(CrashRelease(), 1);
        f.Add(CrashHudExit, 2);
        f.Add("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[FixturePlaza]", 2);
        ReadCrashLog(f);
        Check(f.Published.Select(e => e.EventType).SequenceEqual(new[] { "PlayerLocationChanged" }),
            "Unrelated location entry must publish immediately while the release is held");
        f.Published.Clear();
        f.Add(CrashDestroyed(), 2);
        f.Add(CrashDeath, 3);
        ReadCrashLog(f);
        CheckMergedCrash(f);
        return Task.CompletedTask;
    }

    internal static Task CrashMergeLegacyTimeout()
    {
        using var f = new Fixture(CrashGeid);
        using var baseline = new Fixture(CrashGeid);
        StartCrashTrip(f);
        StartCrashTrip(baseline);
        baseline.Add(CrashRelease(), 1);
        baseline.Add(CrashDeath, 3);
        ReadCrashLog(baseline);

        f.Add(CrashCollision(), 0);
        f.Add(CrashRelease(), 1);
        f.Add(CrashDeath, 3);
        ReadCrashLog(f);
        var initiallyHeld = f.Published.Count == 0;
        f.Time.UtcNow = Now.AddSeconds(10).AddTicks(-1);
        ReadCrashLog(f);
        var heldBeforeDeadline = f.Published.Count == 0;
        f.Time.UtcNow = Now.AddSeconds(10);
        ReadCrashLog(f); // No new bytes are needed for timeout.
        CheckUnmergedCrash(f, baseline, "PlayerStoppedDrivingShip", "PlayerDied");
        Check(initiallyHeld && heldBeforeDeadline, "Unresolved legacy collision waits only until the 10-second deadline");
        f.Time.UtcNow = Now.AddSeconds(11);
        ReadCrashLog(f);
        CheckUnmergedCrash(f, baseline, "PlayerStoppedDrivingShip", "PlayerDied");
        return Task.CompletedTask;
    }

    internal static async Task CrashMergeFlushOnBoundary(string boundary)
    {
        using var f = new Fixture(CrashGeid);
        using var baseline = new Fixture(CrashGeid);
        StartCrashTrip(f);
        StartCrashTrip(baseline);
        AddCrashEnd(baseline);
        ReadCrashLog(baseline);
        f.Add(CrashCollision(), 0);
        AddCrashEnd(f);
        ReadCrashLog(f);
        var heldBeforeBoundary = f.Published.Count == 0;
        f.Published.Clear();

        switch (boundary)
        {
            case "clear":
                Check(await f.Journal.ClearAsync() == LocalJournalClearResult.Cleared, "Journal clear failed");
                break;
            case "identity":
                f.Owner = (new BridgeAccountContext("test", "legacy", "synthetic-crash-next-owner"), 2);
                f.Expected = "Pilot_B";
                File.WriteAllText(f.Log, Line($"nickname=\"Pilot_B\" playerGEID={OtherGeid}"));
                break;
            case "source":
                File.WriteAllText(f.Log, Line($"nickname=\"Pilot_A\" playerGEID={CrashGeid}"));
                f.Process = new("running", f.Log, Now.AddMinutes(-2), "synthetic-crash-next-session");
                break;
            default:
                throw new ArgumentOutOfRangeException(nameof(boundary));
        }

        ReadCrashLog(f);
        CheckUnmergedCrash(f, baseline, "PlayerStoppedDrivingShip", "PlayerExitedShip", "PlayerDied");
        Check(heldBeforeBoundary, "Candidates must be pending until the read observes the boundary");
        f.Time.UtcNow = Now.AddSeconds(10);
        ReadCrashLog(f);
        CheckUnmergedCrash(f, baseline, "PlayerStoppedDrivingShip", "PlayerExitedShip", "PlayerDied");
    }

    internal static Task CrashMergeWarmupIsSilent()
    {
        using var f = new Fixture(CrashGeid);
        AddCrashTrip(f);
        f.Add(CrashCollision(), 0);
        f.Add(CrashDestroyed(), 0);
        AddCrashEnd(f);
        ReadCrashLog(f);
        Check(f.Published.Count == 0 && f.Journal.Entries.Length == 0, "Startup replay must stay silent");
        f.Time.UtcNow = Now.AddSeconds(10);
        ReadCrashLog(f);
        Check(f.Published.Count == 0 && f.Journal.Entries.Length == 0, "Replay cannot leak rows after the deadline");
        return Task.CompletedTask;
    }

    internal static Task WarmupThenRealEvents()
    {
        using var f = new Fixture();
        using var events = new StarBridge.HostRuntime.Privacy.SharedActivityEventSource(f.Journal, new Clock());
        var lease = new StarBridge.HostRuntime.Privacy.EventSourceLease(f.Owner.Context!, f.Owner.Generation, 1,
            SharedActivityEventTypes.All);
        events.Activate(lease);
        f.Add("PLAYER_ENTER_SHIP player=Pilot_A ship=ANVL_Arrow");
        Check(f.Call().Status == "ok" && f.Journal.Entries.Length == 0, "Initial read cannot replay journal");
        Check(events.Take(lease).Length == 0, "Initial parser baseline cannot become shared events");
        f.Add("SetDriver: Local client node accepted 'ANVL_Arrow_45678'");
        var freshRead = f.Call();
        Check(freshRead.Status == "ok", "Fresh journal read failed: " + freshRead.Error?.Code);
        var e = f.Journal.Entries.Single();
        Check(e.EventType == "PlayerControllingShip" && e.Title.Contains("箭矢"), "Existing parser and catalog used");
        Check(!e.Detail.Contains("45678") && !e.Title.Contains("12345"), "No instance or GEID leakage");
        Check(events.Take(lease) is [{ Type: "PlayerControllingShip" }], "Confirmed live parser event reaches independent source");
        f.Call(); f.Runtime.Sample();
        Check(f.Journal.Entries.Length == 1, "Repeated refresh/timer does not replay consumed bytes");
        f.Add("SetDriver: Local client node accepted 'ANVL_Arrow_45678'");
        f.Call();
        Check(f.Journal.Entries.Length == 1, "Original journal dedup reused");
        Check(events.Take(lease).Length == 0, "Repeated reads and duplicate log evidence cannot resend shared events");
        return Task.CompletedTask;
    }

    internal static Task LifeEvidenceUsesSameParser()
    {
        using var f = new Fixture(); f.Call();
        var sink = new LocalGameOverlayEventTests.Sink();
        using var localEvents = new StarBridge.HostRuntime.Overlay.LocalGameOverlayEventSource(f.Journal, sink, () => f.Owner.Generation, new Clock());
        f.Add("<SHUDEvent_OnNotification> Added notification \"local medical responders are on the way\"");
        f.Add("<UpdateNotificationItem> Notification \"local medical responders are on the way\", Action: Remove");
        f.Add("<AttachmentReceived> Player[Pilot_A] Attachment[synthetic] Port[weapon_attach_hand_right]");
        f.Call();
        Check(f.Journal.Entries.Any(e => e.EventType == "PlayerRevived"), "Attachment evidence was not discarded by snapshot-only filter");
        Check(f.Journal.Entries.Any(e => e.EventType == "PlayerDowned" && e.Title.Contains("安全区")), "Safe zone meaning preserved");
        f.Add("<SHUDEvent_OnNotification> Added notification \"incapacitated\"");
        f.Add("<UpdateNotificationItem> Notification \"incapacitated\", Action: RemoveIgnore");
        f.Call();
        Check(f.Journal.Entries.Any(e => e.EventType == "PlayerDied"), "Death confirmation evidence retained");
        Check(sink.Notices.Any(e => e.Type == "PlayerDowned" && e.Context == LifeEventContext.SafeZoneMedicalResponse) &&
              sink.Notices.Any(e => e.Type == "PlayerDied") && sink.Notices.Any(e => e.Type == "PlayerRevived"),
            "Actual Game.log parser and accepted journal batch independently deliver local life events");
        Check(sink.Notices.All(e => e.DisplayPlayer == "Pilot_A"),
            "the accepted Game.log identity reaches local notices without title parsing or current-profile lookup");
        return Task.CompletedTask;
    }

    internal static Task InvalidIdentityAndAccountDoNotCommit()
    {
        using var f = new Fixture(); f.Call();
        f.Add("PLAYER_ENTER_SHIP player=Pilot_A ship=ANVL_Arrow");
        f.Add("nickname=\"Pilot_B\" playerGEID=78900");
        f.Call();
        Check(f.Journal.Entries.Length == 0, "Later conflicting identity discards entire batch");
        File.WriteAllText(f.Log, Line("nickname=\"Pilot_A\" playerGEID=12345"));
        f.Call();
        f.Add("PLAYER_ENTER_SHIP player=Pilot_A ship=ANVL_Arrow");
        f.Owner = (new BridgeAccountContext("test", "legacy", "synthetic-next-owner"), 2);
        f.Call();
        Check(f.Journal.Entries.Length == 0, "Switching owner never replays the prior owner's pending bytes");
        f.Add("PLAYER_ENTER_SHIP player=Pilot_A ship=AEGS_Sabre");
        f.Expected = "Pilot_B";
        f.Call();
        Check(f.Journal.Entries.Length == 0, "Mismatch cannot commit");
        f.Owner = (null, 3); f.Runtime.Sample();
        Check(f.Journal.Entries.Length == 0, "Logout cannot record");
        return Task.CompletedTask;
    }

    internal static Task PauseResetAndPartialLines()
    {
        using var f = new Fixture(); f.Call();
        f.Call("stop");
        f.Add("PLAYER_ENTER_SHIP player=Pilot_A ship=ANVL_Arrow");
        f.Call("resume");
        Check(f.Journal.Entries.Length == 0, "Resume establishes baseline without replay");
        File.AppendAllText(f.Log, Line("SetDriver: Local client node accepted 'ANVL_Arrow_333'").TrimEnd('\n'));
        f.Call();
        Check(f.Journal.Entries.Length == 0, "Half line never emitted");
        File.AppendAllText(f.Log, "\n"); f.Call();
        Check(f.Journal.Entries.Length == 1, "Completed live line emitted once");
        File.WriteAllText(f.Log, Line("nickname=\"Pilot_A\" playerGEID=12345") +
            Line("PLAYER_ENTER_SHIP player=Pilot_A ship=AEGS_Sabre"));
        f.Call();
        Check(f.Journal.Entries.Length == 1, "Rotation/truncation baseline never replayed");
        f.Add("PLAYER_EXIT_SHIP player=Pilot_A ship=AEGS_Sabre"); f.Call();
        Check(f.Journal.Entries.Length == 2, "New lines after reset still work");
        return Task.CompletedTask;
    }

    internal static Task ServerNavigationAndPrivateProjection()
    {
        using var f = new Fixture(); f.Call();
        var sink = new LocalGameOverlayEventTests.Sink();
        using var localEvents = new StarBridge.HostRuntime.Overlay.LocalGameOverlayEventSource(f.Journal, sink, () => f.Owner.Generation, new Clock());
        f.Add("<Join PU> connected shard[pub_sc_alpha_apse1_123]");
        f.Add("<Join PU> connected shard[pub_sc_alpha_apse1_123]");
        f.Add("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Stanton1_Lorville]");
        f.Add("<Player Selected Quantum Target - Local> | AUTH | ANVL_Arrow_101[1]| Player has selected point Area04 as their destination");
        f.Add("<Quantum Drive Arrived - Arrived at Final Destination> | NOT AUTH | ANVL_Arrow_101[1]|CSCItemNavigation::OnQuantumDriveArrived");
        f.Call();
        Check(sink.Notices.Single(e => e.Type == "ServerJoined").DisplayValue == "ASIA",
            "actual server parser hands the local overlay a region without the shard code");
        Check(f.Journal.Entries.Count(e => e.EventType == "ServerJoined") == 1, "Join transition not repeated state");
        var expectedLocation = GameLogLocationCatalogTests.HasPack ? "罗威尔" : "Stanton1_Lorville";
        Check(f.Journal.Entries.Any(e => e.Title == "Pilot_A 位置更新：" + expectedLocation),
            "Local journal uses the optional catalog, or preserves the local identifier when absent");
        Check(f.Journal.Entries.Any(e => e.Title.Contains("已抵达导航目标")), "Arrival uses preceding navigation evidence");
        Check(f.Runtime.CurrentSession.Location.ArrivalPendingConfirmation &&
            f.Runtime.CurrentSession.Location.ArrivalTargetCode == "Area04",
            "Current local snapshot must retain arrival awaiting confirmation, even without an optional location catalog.");
        var serialized = System.Text.Json.JsonSerializer.Serialize(f.Runtime.CurrentSession);
        Check(!serialized.Contains("ArrivalTargetCode") && !serialized.Contains("Area04"),
            "Local arrival target is not added to the serialized sharing contract.");
        f.Add("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Stanton1_Lorville]");
        f.Call();
        Check(!f.Runtime.CurrentSession.Location.ArrivalPendingConfirmation,
            "Authoritative local location evidence clears the arrival phase.");
        var count = f.Journal.Entries.Length;
        f.Add("<RequestLocationInventory> Player[Other_Pilot] requested inventory for Location[Stanton1_Lorville]");
        f.Add("NETWORK_STATE player=Pilot_A state=Online");
        f.Call();
        Check(count == f.Journal.Entries.Length, "Other-player and suppressed network events not logged");
        f.Add("<Channel Disconnection> gamerules=\"SC_Default\" reason=\"Player requested disconnect\"");
        f.Add("<Channel Disconnection> gamerules=\"SC_Default\" reason=\"Player requested disconnect\"");
        f.Call();
        Check(f.Journal.Entries.Count(e => e.EventType == "ServerLeft") == 1, "Only real server transition recorded");
        return Task.CompletedTask;
    }

    internal static Task CurrentF8CMatchesJournal()
    {
        using var f = new Fixture(); f.Call();
        f.Add("<SHUDEvent_OnNotification> Added notification \"You joined channel 'Anvil F8C Lightning : Pilot_A'\"");
        f.Call();
        Check(f.Journal.Entries.Any(e => e.EventType == "PlayerEnteredShip"), "F8C channel creates a live entered-ship event.");
        var ship = f.Runtime.CurrentSession.Ship;
        Check(ship.State == "confirmed" && ship.EnglishName!.Contains("F8C"),
            "The same log read must supply the current F8C snapshot as well as the journal event.");
        return Task.CompletedTask;
    }

    internal static Task ShipNamesAndRelease()
    {
        using var f = new Fixture(); f.Call();
        f.Add("<SHUDEvent_OnNotification> Added notification \"You joined channel 'Anvil F8C Lightning : Pilot_A'\"");
        f.Call();
        Check(f.Runtime.CurrentSession.Ship.ChineseName == "F8C 闪电",
            "The official channel name must translate just like the release runtime ID.");
        Check(f.Journal.Entries.Last().Title.Contains("F8C 闪电"), "The journal uses the same translation as the snapshot.");
        f.Add("ClearDriver: Local client node accepted 'ANVL_Lightning_F8C_123'"); f.Call();
        Check(f.Runtime.CurrentSession.Ship.State == "unknown", "Official-name acquisition and runtime-ID release clear the same ship.");
        f.Runtime.Sample();
        Check(f.Runtime.CurrentSession.Ship.State == "unknown", "A refresh cannot restore a released ship.");
        AllCatalogChannelNames();
        return Task.CompletedTask;
    }

    private static void AllCatalogChannelNames()
    {
        using var pack = typeof(StarBridge.Core.Ships.ShipNameIndex).Assembly.GetManifestResourceStream("StarBridge.ShipNamePack.json")!;
        using var document = System.Text.Json.JsonDocument.Parse(pack);
        var count = 0;
        foreach (var row in document.RootElement.GetProperty("entries").EnumerateArray())
        {
            var raw = row.GetProperty("englishName").GetString()!;
            var runtime = row.GetProperty("runtimeId").GetString()!;
            var tracker = new GameLogSessionTracker();
            tracker.Observe("nickname=\"Fixture\" playerGEID=12345");
            tracker.Observe($"<SHUDEvent_OnNotification> Added notification \"You joined channel '{raw} : Fixture'\"");
            var ship = tracker.Snapshot(DateTimeOffset.UtcNow).Ship;
            Check(ship.State == "confirmed", "Every catalog channel model is detected: " + raw);
            var expected = GameShipNames.Find(raw);
            Check(ship.ChineseName == expected?.ChineseName, "All log snapshot translations use the shared vocabulary: " + raw);
            var release = StarBridge.Core.Ships.ShipNameIndex.Bundled.Find(raw)?.RuntimeId is not null ? runtime : raw;
            tracker.Observe($"<SHUDEvent_OnNotification> Added notification \"You left channel '{release} : Fixture'\"");
            Check(tracker.Snapshot(DateTimeOffset.UtcNow).Ship.State == "unknown", "Every channel exit clears its exact model: " + raw);
            count++;
        }
        // Explicit punctuation evidence, independent of whether the public pack
        // currently spells a model with a runtime-style ASCII alias.
        var punctuated = new GameLogSessionTracker();
        punctuated.Observe("nickname=\"Fixture\" playerGEID=12345");
        punctuated.Observe("<SHUDEvent_OnNotification> Added notification \"You joined channel 'Fixture's Mk II : Fixture'\"");
        Check(punctuated.Snapshot(DateTimeOffset.UtcNow).Ship.State == "confirmed", "Apostrophes inside model names must not break channel recognition.");
        punctuated.Observe("<SHUDEvent_OnNotification> Added notification \"You left channel 'Fixture's Mk II : Fixture'\"");
        Check(punctuated.Snapshot(DateTimeOffset.UtcNow).Ship.State == "unknown", "Apostrophes also preserve authoritative channel exit.");
        Console.WriteLine($"PASS all {count} catalog models through actual channel parsing, snapshot translation and exit");
    }

    internal static async Task ClearAndAccountRace()
    {
        using var f = new Fixture();
        var batch = new GameLogJournalBatch(f.Journal);
        batch.BeginRead(); batch.Complete(() => true);
        batch.BeginRead(); batch.Add(new("ship", "old-pending", "old pending", ""));
        Check(await f.Journal.ClearAsync() == LocalJournalClearResult.Cleared, "Clear completed");
        batch.Complete(() => true);
        Check(f.Journal.Entries.Length == 0, "Preclear pending batch cannot resurrect cleared events");
        batch.BeginRead(); batch.Add(new("ship", "new", "new event", ""));
        batch.Complete(() => true);
        Check(f.Journal.Entries.Length == 1, "Events read after clear still record");
        batch.BeginRead(); batch.Add(new("ship", "stale", "stale owner", ""));
        int checks = 0;
        batch.Complete(() => ++checks < 3);
        Check(f.Journal.Entries.Length == 1, "Account guard is rechecked inside append lock");
        await f.Journal.FlushAsync();
        Check(new LocalEventJournalReader(f.Root, () => Now).Read().Entries.Count == 1, "Actual persisted journal matches");
    }

    internal static Task RecoveryAndBoundedQueue()
    {
        using var f = new Fixture();
        var batch = new GameLogJournalBatch(f.Journal);
        batch.BeginRead(); batch.Complete(() => true);
        batch.BeginRead(); batch.Add(new("life", "stale", "partial", ""));
        batch.Complete(() => false);
        batch.BeginRead(); batch.Add(new("life", "warmup", "baseline", "")); batch.Complete(() => true);
        Check(f.Journal.Entries.Length == 0, "Invalid read requires a fresh baseline");
        batch.BeginRead();
        for (int i = 0; i < 4000; i++) batch.Add(new("other", "sample", "row " + i, ""));
        // Rejecting an oversized observation must still retain nothing.
        batch.Complete(() => false);
        Check(f.Journal.Entries.Length == 0, "Unaccepted bounded batch has no side effects");
        return Task.CompletedTask;
    }

internal static Task MultiReadBatchPreservesEvents()
    {
        using var f = new Fixture(); f.Call();
        f.Add("SetDriver: Local client node accepted 'ANVL_Arrow_444'");
        f.Add(new string('x', 17 * 1024 * 1024));
        f.Add("ClearDriver: Local client node accepted 'ANVL_Arrow_444'");
        Check(f.Call().Payload.GetProperty("state").GetString() == "reading", "Read budget enforced");
        Check(f.Journal.Entries.Length == 0, "Partial batch never commits before final identity validation");
        f.Call();
        Check(f.Journal.Entries.Any(e => e.EventType == "PlayerControllingShip") &&
            f.Journal.Entries.Any(e => e.EventType == "PlayerStoppedDrivingShip"),
            "Events on both sides of a bounded read survive catch-up");
        return Task.CompletedTask;
    }

    internal static Task WpfPresentationParity()
    {
        Check(LocalGameEventPresentation.Process(true).Title == "检测到星际公民启动", "Chinese game start wording");
        Check(LocalGameEventPresentation.Process(false).Title == "检测到星际公民退出", "Chinese game exit wording");
        static string Name(string? s) => string.IsNullOrWhiteSpace(s) || s == "None" ? "未知" : s;
        var e = new FleetEvent(FleetEventType.PlayerDied, "Pilot_A", SourceLine: "never export",
            PlayerId: "never-export-geid", ShipInstanceId: "never-export-instance");
        Check(LocalGameEventPresentation.Title(e, Name, Name) == "Pilot_A 已死亡，等待重生", "WPF death copy");
        Check(LocalGameEventPresentation.Detail(e) == "玩家：Pilot_A", "WPF detail excludes raw line and IDs");
        Check(LocalGameEventPresentation.Title(e with { Type = FleetEventType.PlayerShipControlSignal }, Name, Name) == "", "Weak signal not log noise");
        var nav = e with { Type = FleetEventType.PlayerNavigationTargetChanged, Location = "A", NavigationTarget = "B" };
        Check(LocalGameEventPresentation.Title(nav, Name, Name) == "Pilot_A 设置导航：A → B", "WPF route wording");
        static string Catalog(string? raw) => raw == "MISSION_QT_Quantum_Beacon" ? "量子信标" : Name(raw);
        var beacon = nav with { Location = null, NavigationTarget = "MISSION_QT_Quantum_Beacon_926102885050" };
        Check(LocalGameEventPresentation.Title(beacon, Name, Catalog) == "Pilot_A 设置导航目标：量子信标",
            "Mission instance resolves through the existing location catalog");
        Check(LocalGameEventPresentation.Detail(beacon).Contains(beacon.NavigationTarget!),
            "Raw navigation target remains available to the tooltip");
        return Task.CompletedTask;
    }
}
