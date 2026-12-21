using StarBridge.Core.Events;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class GameLogJournalSourceTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-09-10T12:05:00Z");
    private sealed class Clock : TimeProvider { public override DateTimeOffset GetUtcNow() => Now; }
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
        internal Fixture()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Log)!);
            File.WriteAllText(Log, Line("nickname=\"Pilot_A\" playerGEID=12345"));
            Journal = new(Path.Combine(Root, "local-event-log.json"), () => Now);
            Journal.Load();
            Process = new("running", Log, Now.AddMinutes(-5), "synthetic-source-session");
            Runtime = new(new GameLogSettingsStore(Root), () => Owner, () => Expected,
                () => Process, new Clock(), false, new GameLogLocator(() => [Path.Combine(Root, "StarCitizen")]), Journal);
        }
        internal BridgeEnvelope Call(string operation = "read") => Runtime.Dispatch(BridgeEnvelope.Request(
            "gameLog." + operation, Guid.NewGuid().ToString("N"), Owner.Generation,
            new { schemaVersion = 1 }, Owner.Context)).Response;
        internal void Add(string body) => File.AppendAllText(Log, Line(body));
        public void Dispose()
        {
            Runtime.Dispose(); Journal.FlushAsync().GetAwaiter().GetResult(); Journal.Dispose();
            // Only this fixture's freshly created temp directory is removed.
            if (!Root.StartsWith(Path.Combine(Path.GetTempPath(), "starbridge-journal-source-"), StringComparison.Ordinal))
                throw new InvalidOperationException("Unexpected test root.");
            Directory.Delete(Root, true);
        }
    }
    private static string Line(string body) => $"<2026-09-10T12:04:00Z> {body}\n";
    private static void Check(bool yes, string message) { if (!yes) throw new Exception(message); }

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
