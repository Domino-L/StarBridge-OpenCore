using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

internal static class DisconnectReasonTests
{
    private static readonly DateTimeOffset Start = new(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
    private const string Popup = "<Error Popup Opened> errorCode=30028";
    private const string Menu = "<Change Server End> IsPersistedInGameMode[0]";
    private const string Quit = "<SystemQuit> CSystem::Quit";
    private const string Join = "<Join PU> shard[pub_test_a] address[alpha.invalid] port[10]";
    private static string Drop(int code, string reason) =>
        $"<Channel Disconnected> remoteAddr=\"alpha.invalid:10\" cause={code} reason=\"{reason}\" gamerules=\"SC_Default\"";
    private static readonly string Idle = Drop(30028, "Remote Disconnect: player inactive");

    private sealed class Run : TimeProvider, IDisposable
    {
        private readonly string root = Path.Combine(Path.GetTempPath(), "sb-end-" + Guid.NewGuid().ToString("N"));
        private string Log => Path.Combine(root, "StarCitizen", "LIVE", "Game.log");
        private readonly BridgeAccountContext owner = new("test", "legacy", "synthetic-owner");
        private readonly LocalGameEventJournal journal;
        private readonly GameLogRuntime runtime;
        private readonly LocalGamePresenceReader presence;
        private bool running = true;
        private DateTimeOffset now = Start;
        public override DateTimeOffset GetUtcNow() => now;
        internal Run()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Log)!);
            File.WriteAllText(Log, $"<{Start:O}> nickname=\"Pilot_Test\" playerGEID=12345\n");
            journal = new(Path.Combine(root, "local-event-log.json"), GetUtcNow);
            journal.Load();
            runtime = new(new GameLogSettingsStore(root), () => (owner, 1), () => "Pilot_Test",
                () => running ? new("running", Log, Start.AddMinutes(-1), "test-session") : new("notRunning"),
                this, false, new GameLogLocator(() => [Path.Combine(root, "StarCitizen")]), journal);
            presence = new(() => running, this, journal: journal);
            presence.Read();
            Read(0);
            Read(1, Join);
        }
        internal void Read(int second, params string[] rows)
        {
            now = Start.AddSeconds(second);
            foreach (var row in rows) File.AppendAllText(Log, $"<{now:O}> {row}\n");
            var response = runtime.Dispatch(BridgeEnvelope.Request("gameLog.read",
                Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 }, owner)).Response;
            Check(response.Status == "ok");
        }
        internal void Stop()
        {
            running = false;
            Read(5);
            presence.Read();
            Read(15);
            presence.Read();
        }
        internal string State => runtime.CurrentSession.Server.State;
        internal LocalEventEntry[] Ends => new LocalEventJournalReader(root, GetUtcNow).Read().Entries
            .Where(e => e.EventType is "ServerLeft" or "GameStopped").ToArray();
        private bool closed;
        internal void Clear() => Check(journal.ClearAsync().GetAwaiter().GetResult() == LocalJournalClearResult.Cleared);
        internal void Flush() => journal.FlushAsync().GetAwaiter().GetResult();
        internal void Close()
        {
            if (closed) return;
            presence.Dispose();
            runtime.Dispose();
            journal.Dispose();
            closed = true;
        }
        public void Dispose()
        {
            Close();
            Directory.Delete(root, true);
        }
    }

    private static void Check(bool ok, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!ok) throw new Exception($"Disconnect reason check failed at {line}");
    }

    internal static void Verify()
    {
        foreach (var next in new[] {
            "<Join PU> shard[pub_test_b] address[beta.invalid] port[20]",
            "<Join PU> shard[pub_test_a] address[beta.invalid] port[20]" })
        {
            using var f = new Run();
            f.Read(2, Idle);
            f.Read(3, next);
            f.Read(4, Popup);
            Check(f.State == "connected");
            f.Read(35);
            Check(f.State == "connected" && f.Ends.Single() is
                { EventType: "ServerLeft", ReasonCode: 30028, ReasonKind: "inactive" } left &&
                left.OccurredAt == Start.AddSeconds(2));
        }
        using (var f = new Run())
        {
            f.Read(2, Idle);
            f.Close();
            Check(f.Ends.Single() is { EventType: "ServerLeft", ReasonCode: 30028, ReasonKind: "inactive" });
        }
        using (var f = new Run())
        {
            f.Read(2, Idle, Quit);
            f.Flush();
            Check(f.Ends.Single() is { EventType: "ServerLeft", ReasonKind: "inactive" });
            f.Close();
            Check(f.Ends.Length == 1);
        }
        using (var f = new Run())
        {
            f.Read(2, Idle);
            f.Clear();
            f.Close();
            Check(f.Ends.Length == 0);
        }
        using (var f = new Run())
        {
            f.Read(2, Idle, Idle.Replace("Disconnected", "Process Disconnection"), Popup, Menu);
            Check(f.State == "notConnected" && f.Ends.Length == 0);
            f.Read(32);
            Check(f.Ends.Single() is { EventType: "ServerLeft", ReasonCode: 30028, ReasonKind: "inactive" });
        }
        using (var f = new Run())
        {
            f.Read(2, Popup);
            f.Read(8, Idle);
            f.Read(39);
            Check(f.Ends.Single() is { ReasonKind: "inactive" } e && e.OccurredAt == Start.AddSeconds(8));
        }
        foreach (var (code, reason, kind) in new[] {
            (30016, "ExitToMenu", "menu"), (30016, "Player requested disconnect", "requested"),
            (41013, "Remote Disconnect", "unknown"), (30028, "Remote Disconnect", "unknown") })
        {
            using var f = new Run();
            f.Read(2, Drop(code, reason), Menu);
            f.Read(33);
            Check(f.Ends.Single() is { EventType: "ServerLeft" } e && e.ReasonCode == code && e.ReasonKind == kind);
        }
        using (var f = new Run())
        {
            f.Read(2, Idle, Quit);
            f.Stop();
            f.Read(40);
            Check(f.Ends.Single() is { EventType: "GameStopped", Title: "检测到星际公民退出", ReasonKind: "inactive", ReasonCode: 30028 });
        }
        using (var f = new Run())
        {
            f.Read(2, "<Join PU> shard[pub_test_b] address[beta.invalid] port[20]", Idle);
            f.Read(35);
            Check(f.State == "connected" && f.Ends.Length == 0);
        }
        using (var f = new Run())
        {
            f.Read(2, Idle);
            f.Read(3, Quit);
            f.Stop();
            Check(f.Ends.Single() is { EventType: "GameStopped", ReasonKind: "inactive" });
        }
        using (var f = new Run())
        {
            f.Read(2, Idle);
            f.Stop();
            Check(f.Ends.Length == 2 && f.Ends.Single(e => e.EventType == "GameStopped").ReasonCode is null);
        }
        using (var f = new Run())
        {
            // The journal folds equal rows within two seconds, so the two sessions are further apart.
            f.Read(4, Popup);
            f.Read(8, "<Join PU> shard[pub_test_b] address[beta.invalid] port[20]");
            Check(f.Ends.Single() is { ReasonKind: "unknown", ReasonCode: 30028 });
            f.Read(12, Menu);
            f.Read(43);
            Check(f.Ends.Length == 2 && f.Ends.Count(e => e.ReasonCode is null) == 1);
        }
    }
}
