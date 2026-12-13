using System.Text.Json;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static class GameLogRuntimeTests
{
    private static readonly BridgeAccountContext Owner = new("test", "scm", "synthetic-log-reader");
    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.Parse("2026-09-04T12:00:30Z");
        public override DateTimeOffset GetUtcNow() => Now;
    }
    private sealed class Harness : IDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "starbridge-log-test-" + Guid.NewGuid().ToString("N"));
        internal string Log => Path.Combine(Root, "StarCitizen", "LIVE", "Game.log");
        internal readonly Clock Time = new();
        internal (BridgeAccountContext? Context, long Generation) Current = (Owner, 1);
        internal GameProcessSession Process;
        internal string Expected = "Pilot_A";
        internal GameLogRuntime Runtime;
        internal Harness()
        {
            Directory.CreateDirectory(Root);
            Directory.CreateDirectory(Path.GetDirectoryName(Log)!);
            File.WriteAllText(Log, Identity("Pilot_A"));
            Process = new("running", Log, Time.Now.AddSeconds(-30), "synthetic-process-1");
            Runtime = Create();
        }
        internal GameLogRuntime Create() => new(new GameLogSettingsStore(Root), () => Current,
            () => Expected, () => Process, Time, false, new GameLogLocator(() => [Path.Combine(Root, "StarCitizen")]));
        internal BridgeEnvelope Request(string command = "read", string? path = null) =>
            BridgeEnvelope.Request("gameLog." + command, Guid.NewGuid().ToString("N"), Current.Generation,
                path is null ? new { schemaVersion = 1 } : (object)new { schemaVersion = 1, path }, Current.Context);
        internal BridgeEnvelope Call(string command = "read", string? path = null) => Runtime.Dispatch(Request(command, path)).Response;
        public void Dispose() { Runtime.Dispose(); Directory.Delete(Root, true); }
    }
    private static string Identity(string handle, string id = "12345", string stamp = "2026-09-04T12:00:10Z") =>
        $"<{stamp}> [Notice] nickname=\"{handle}\" playerGEID={id}\n";
    private static string Line(string body, string stamp = "2026-09-04T12:00:20Z") =>
        $"<{stamp}> {body}\n";
    private static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }

    private sealed class OwnerGraceHarness : IDisposable
    {
        internal readonly string Root = Path.Combine(StarBridge.HostRuntime.HostDataRoot.CurrentRoot,
            "cx074-" + Guid.NewGuid().ToString("N"));
        internal string Log => Path.Combine(Root, "StarCitizen", "LIVE", "Game.log");
        internal readonly Clock Time = new();
        internal readonly GameLogRuntime Runtime;
        internal readonly StarBridge.HostRuntime.Support.LocalGameEventJournal Journal;
        internal GameProcessSession Process;
        internal BridgeAccountContext? Authentication = Owner;
        internal BridgeAccountContext? CurrentOwner = Owner;
        internal long Generation = 1;
        internal bool Available = true;
        internal int OwnerAccessDuringOutage;
        internal int CityArrivals;
        private readonly DateTimeOffset _ownerConfirmedAt;

        internal OwnerGraceHarness()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Log)!);
            File.WriteAllText(Log, Identity("Pilot_A"));
            Process = new("running", Log, Time.Now.AddSeconds(-30), "synthetic-grace-process");
            _ownerConfirmedAt = Time.Now.AddMinutes(-5);
            var store = new GameLogSettingsStore(Root) {
                ResolveOwner = context => {
                    if (!Available) OwnerAccessDuringOutage++;
                    return context; // Simulate a store that can still resolve a transport grace binding.
                }
            };
            Journal = new(Path.Combine(Root, "local-event-log.json"), () => Time.Now);
            Journal.Load();
            Runtime = new(store, () => (CurrentOwner, Generation), () => "Pilot_A", () => Process,
                Time, startTimer: false, journal: Journal,
                continuity: () => new(Authentication, Generation, Available, "match", _ownerConfirmedAt),
                authentication: () => (Authentication, Generation));
            Runtime.CityArrival += _ => CityArrivals++;
        }

        internal void Start()
        {
            var selected = Call("select");
            Require(selected.Status == "ok", "Synthetic log selection must succeed.");
            Require(InGame && Runtime.RecentDetectedHandle == "Pilot_A",
                "Fixture must start in-game. Observed state: " + selected.Payload.GetProperty("state").GetString());
        }

        internal BridgeEnvelope Call(string command) => Runtime.Dispatch(BridgeEnvelope.Request("gameLog." + command,
            Guid.NewGuid().ToString("N"), Generation, command == "select"
                ? (object)new { schemaVersion = 1, path = Log } : new { schemaVersion = 1 }, CurrentOwner)).Response;

        internal bool InGame => Runtime.DetectedHandle == "Pilot_A" && Runtime.ConfirmedVersion == "LIVE";
        internal bool Cleared => Runtime.DetectedHandle is null && Runtime.ConfirmedVersion is null;
        internal void SampleAfter(int seconds) { Time.Now = Time.Now.AddSeconds(seconds); Runtime.Sample(); }
        internal void ConfirmAfter(int seconds)
        {
            File.AppendAllText(Log, Identity("Pilot_A", stamp: Time.Now.AddSeconds(seconds).ToString("O")));
            SampleAfter(seconds);
        }

        public void Dispose()
        {
            Runtime.Dispose();
            Journal.Dispose();
            Directory.Delete(Root, true);
        }
    }

    internal static readonly (string Name, Func<Task> Run)[] OwnerGraceCases =
    [
        ("CX074 owner outage retains verified game presence and recovers", OwnerGraceRecovers),
        ("CX074 another player immediately clears presence and records mismatch", OwnerGraceMismatch),
        ("CX074 owner outage reaches the two-minute deadline", OwnerGraceDeadline),
        ("CX074 login, generation and suspension immediately fence presence", OwnerGraceAccountBoundary),
        ("CX074 presence expires without live identity evidence", OwnerGraceRequiresEvidence),
        ("CX074 owner outage withholds sessions and events", OwnerGraceWithholdsEvents),
        ("CX074 GameLog conflict clears presence before the read finishes", OwnerGraceMismatchDuringRead),
        ("CX074 GameLog outage evidence must be new and complete", OwnerGraceRequiresNewCompleteEvidence),
        ("CX074 GameLog owner flaps share one grace deadline", OwnerGraceFlappingDeadline),
        ("CX074 GameLog commands require an available owner even without prior presence", OwnerGraceCommandsWithoutPresence)
    ];

    private static Task OwnerGraceRecovers()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        var states = new List<string?>();
        h.Runtime.PublicationChanged += () => states.Add(h.Runtime.ConfirmedVersion);
        h.Available = false; h.CurrentOwner = null;
        h.ConfirmAfter(15);
        h.ConfirmAfter(20);
        Require(h.InGame, "The running process and its expected log identity renew presence beyond the normal hold.");
        h.Available = true; h.CurrentOwner = Owner;
        h.SampleAfter(20);
        Require(h.InGame && h.Runtime.RecentDetectedHandle == "Pilot_A",
            "Recovery restores the regular live and recent identity observations.");
        Require(states.All(state => state == "LIVE"), "The outage must not wake publication with an online edge.");
        h.SampleAfter(20);
        h.Available = false;
        h.ConfirmAfter(20);
        h.ConfirmAfter(20);
        h.ConfirmAfter(20);
        Require(h.InGame, "A second outage receives its own grace period.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceMismatch()
    {
        using var h = new OwnerGraceHarness();
        var diagnostics = new List<string>();
        using var capture = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((stage, facts) =>
        {
            if (stage == "gamelog-live-presence") diagnostics.Add(facts);
        });
        h.Start();
        h.Available = false;
        h.SampleAfter(1);
        var rejection = h.Runtime.IdentityRejectionVersion;
        File.AppendAllText(h.Log, Identity("Pilot_B", "67890"));
        h.SampleAfter(1);
        Require(h.Cleared && h.Runtime.IdentityRejectionVersion == rejection + 1 &&
            h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch &&
            diagnostics.Contains("state=unconfirmed reason=handle"), "A conflict clears presence and records rejection.");
        h.SampleAfter(1);
        Require(h.Runtime.IdentityRejectionVersion == rejection + 1, "Repeated samples do not add rejections.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceDeadline()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        h.Available = false;
        h.ConfirmAfter(25);
        for (var i = 0; i < 5; i++) h.ConfirmAfter(20);
        h.ConfirmAfter(19);
        Require(h.InGame, "At 119 seconds since the outage started the same running identity still holds.");
        h.Time.Now = h.Time.Now.AddSeconds(1);
        Require(h.Cleared, "Getters enforce the exact deadline even before the next sample.");
        h.Runtime.Sample();
        h.ConfirmAfter(1);
        Require(h.Cleared, "Ongoing matching evidence cannot recreate a publication after the grace deadline.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceAccountBoundary()
    {
        foreach (var boundary in new[] { "logout", "account", "generation", "authentication", "owner", "suspend" })
        {
            using var h = new OwnerGraceHarness();
            h.Start();
            h.Available = false;
            h.SampleAfter(1);
            Require(h.InGame, "Fixture enters grace before " + boundary);
            switch (boundary)
            {
                case "logout": h.Authentication = null; h.CurrentOwner = null; break;
                case "account": h.Authentication = h.CurrentOwner = Owner with { Subject = "synthetic-other-account" }; break;
                case "generation": h.Generation++; break;
                case "authentication": h.Authentication = Owner with { Subject = "synthetic-other-authentication" }; break;
                case "owner": h.CurrentOwner = Owner with { Subject = "synthetic-other-owner" }; break;
                case "suspend": h.Runtime.Suspend(); break;
            }
            Require(h.Cleared, boundary + " immediately fences both getters.");
            h.SampleAfter(1);
            Require(h.Cleared, boundary + " cannot inherit the old publication.");
        }
        return Task.CompletedTask;
    }

    private static Task OwnerGraceRequiresEvidence()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        h.Available = false;
        var running = h.Process;
        h.Process = running with { State = "unknown" };
        h.SampleAfter(5);
        h.SampleAfter(24);
        Require(h.InGame, "Evidence from the last complete read holds for its ordinary lifetime.");
        h.SampleAfter(1);
        Require(h.Cleared, "Repeated unknown process probes do not extend the evidence lifetime.");
        h.Process = running;
        h.SampleAfter(1);
        Require(h.Cleared, "Read-only outage evidence cannot create a new game publication.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceWithholdsEvents()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        File.AppendAllText(h.Log, Line("<Join PU> connected to shard[pub_sc_alpha_apse1_123]") +
            Line("SetDriver: Local client node accepted 'ANVL_Arrow_333'"));
        h.SampleAfter(1);
        Require(h.Runtime.CurrentSession.Server.State == "connected" &&
            h.Journal.Entries.Any(entry => entry.EventType == "PlayerControllingShip"),
            "The fixture publishes server and journal evidence while the owner is available.");
        var before = h.Journal.Entries;
        var settings = Directory.GetFiles(Path.Combine(h.Root, "game-log-local-v1"), "*.json").Single();
        var saved = File.ReadAllBytes(settings);
        h.Available = false;
        File.AppendAllText(h.Log, Line("<Join PU> connected to shard[pub_sc_alpha_apse1_456]") +
            Line("SetDriver: Local client node accepted 'ANVL_Arrow_444'") +
            Line("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Stanton1_Lorville]"));
        h.SampleAfter(1);
        Require(h.Call("find").Error is not null, "A command cannot bypass the active outage gate.");
        Require(h.InGame && h.Runtime.CurrentSession == GameLogSessionSnapshot.Empty &&
            h.Runtime.RecentDetectedHandle is null && h.Runtime.CaptureFirstEntry() is null &&
            h.Journal.Entries.SequenceEqual(before) && h.CityArrivals == 0 &&
            h.OwnerAccessDuringOutage == 0 && File.ReadAllBytes(settings).SequenceEqual(saved),
            "No session, event, or owner file access is granted by retained presence.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceMismatchDuringRead()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        h.Available = false;
        h.SampleAfter(1);
        Require(h.InGame, "Fixture must already be retaining presence.");
        var rejection = h.Runtime.IdentityRejectionVersion;
        var clearedDuringRead = false;
        h.Runtime.BeforeTransientCatchUpCheck = () => clearedDuringRead = h.Cleared;
        File.AppendAllText(h.Log, Line("Before conflict") + Identity("Pilot_B", "67890") + Line("After conflict"));
        h.SampleAfter(1);
        Require(clearedDuringRead, "Both getters must clear before ReadCurrent returns.");
        Require(h.Cleared && h.Runtime.IdentityRejectionVersion == rejection + 1 &&
            h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch,
            "The completed sample must still record the mismatch.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceRequiresNewCompleteEvidence()
    {
        foreach (var (name, appended) in new[]
        {
            ("static log", ""),
            ("unrelated complete line", Line("Unrelated")),
            ("partial identity line", Identity("Pilot_A").TrimEnd('\n')),
            ("complete identity followed by a partial line", Identity("Pilot_A") + "Partial")
        })
        {
            using var h = new OwnerGraceHarness();
            h.Start();
            h.Available = false;
            h.SampleAfter(5);
            if (appended.Length > 0) File.AppendAllText(h.Log, appended);
            h.SampleAfter(20);
            h.SampleAfter(4);
            Require(h.InGame, "Presence still holds after 29 seconds with " + name);
            h.SampleAfter(1);
            Require(h.Cleared, "Presence expires after 30 seconds with " + name);
        }
        return Task.CompletedTask;
    }

    private static Task OwnerGraceFlappingDeadline()
    {
        using var h = new OwnerGraceHarness();
        h.Start();
        h.Available = false;
        h.ConfirmAfter(1);
        for (var cycle = 0; cycle < 5; cycle++)
        {
            h.ConfirmAfter(10);
            h.Available = true;
            h.SampleAfter(5);
            h.Available = false;
            h.ConfirmAfter(5);
            Require(h.InGame, "A short recovery preserves the original grace window.");
        }
        h.Available = true;
        h.SampleAfter(15);
        h.Available = false;
        var retainedBeforeDeadline = false;
        var clearedAtDeadline = false;
        h.Runtime.BeforeTransientCatchUpCheck = () =>
        {
            retainedBeforeDeadline = h.InGame;
            h.Time.Now = h.Time.Now.AddSeconds(1);
            clearedAtDeadline = h.Cleared;
        };
        h.ConfirmAfter(4);
        h.Runtime.BeforeTransientCatchUpCheck = null;
        Require(retainedBeforeDeadline, "Presence remains visible at 119 seconds.");
        Require(clearedAtDeadline, "Repeated short recoveries cannot move the original deadline, even during a read.");
        h.ConfirmAfter(1);
        Require(h.Cleared, "Fresh evidence after the original deadline cannot republish presence.");
        return Task.CompletedTask;
    }

    private static Task OwnerGraceCommandsWithoutPresence()
    {
        foreach (var sampleOutage in new[] { false, true })
        {
            using var h = new OwnerGraceHarness();
            var running = h.Process;
            h.Process = new("notRunning");
            Require(h.Call("select").Status == "ok" && h.Cleared, "Fixture starts without live presence.");
            var settings = Directory.GetFiles(Path.Combine(h.Root, "game-log-local-v1"), "*.json").Single();
            var saved = File.ReadAllBytes(settings);
            var before = h.Journal.Entries;
            h.Available = false;
            if (sampleOutage) h.SampleAfter(1);
            h.Process = running;
            File.AppendAllText(h.Log, Line("<Join PU> connected to shard[pub_sc_alpha_apse1_123]"));
            Require(h.Call("find").Error is not null && h.Call("read").Error is not null,
                "Read and settings commands must be rejected even without prior live presence.");
            Require(h.Cleared && h.Runtime.CurrentSession == GameLogSessionSnapshot.Empty &&
                h.Runtime.RecentDetectedHandle is null && h.OwnerAccessDuringOutage == 0 &&
                h.Journal.Entries.SequenceEqual(before) && h.CityArrivals == 0 &&
                File.ReadAllBytes(settings).SequenceEqual(saved), "Commands must not write or publish during the outage.");
        }
        return Task.CompletedTask;
    }

    internal static Task PublicationWake()
    {
        using var h = new Harness();
        var changes = 0;
        h.Runtime.PublicationChanged += () => changes++;
        h.Call("select", h.Log);
        Require(changes == 1, "Recognized game start must signal publication without waiting for a separate heartbeat.");
        h.Runtime.PublicationChanged += () => throw new IOException("synthetic wake failure");
        h.Time.Now = h.Time.Now.AddSeconds(3);
        h.Runtime.Sample();
        Require(changes == 1, "Timestamp-only sampling must not emit another publication change.");
        File.AppendAllText(h.Log, Line("<Join PU> connected to shard[pub_sc_alpha_apse1_123]"));
        h.Runtime.Sample();
        Require(changes == 2 && h.Runtime.CurrentSession.Server.State == "connected", "New server evidence wakes publication.");
        h.Process = new("notRunning");
        h.Runtime.Sample();
        Require(changes == 3 && h.Runtime.ConfirmedVersion is null, "Game exit wakes clearing of live fields.");
        h.Runtime.Sample();
        Require(changes == 3, "Repeated stopped state does not replay a change.");
        h.Runtime.Suspend();
        Require(changes == 4, "Identity suspension invalidates the publication source immediately.");
        h.Runtime.Suspend();
        Require(changes == 4, "Repeated suspension is not another source change.");
        return Task.CompletedTask;
    }
    internal static Task PresenceCatchUp()
    {
        using var h = new Harness();
        var states = new List<string?>();
        var diagnostics = new List<string>();
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((stage, facts) =>
        {
            if (stage == "gamelog-live-presence") diagnostics.Add(facts);
        });
        h.Runtime.PublicationChanged += () => states.Add(h.Runtime.ConfirmedVersion);
        Require(h.Call("find").Status == "ok", "Initialize automatic live recognition.");
        h.Time.Now = h.Time.Now.AddSeconds(5);
        h.Runtime.Sample();
        h.Time.Now = h.Time.Now.AddSeconds(25); // Discovery is due, last confirmation is only 25 seconds old.
        h.Runtime.BeforeCatchUpCheck = () =>
        {
            Require(h.Runtime.ConfirmedVersion == "LIVE", "Rediscovery must keep the previous confirmation during the read.");
            File.AppendAllText(h.Log, Line("Synthetic diagnostic line"));
        };
        h.Runtime.Sample();
        Require(h.Runtime.ConfirmedVersion == "LIVE", "Append during read must not publish an online edge.");
        h.Runtime.Sample();
        h.Runtime.BeforeCatchUpCheck = null;
        h.Runtime.Sample();
        Require(states.SequenceEqual(["LIVE"]), "The outgoing live version stays in-game across both catch-up samples.");
        Require(diagnostics.SequenceEqual(["state=confirmed reason=identified", "state=holding reason=reading",
            "state=confirmed reason=identified"]), "Repeated catch-up is silent in the diagnostics.");
        h.Process = h.Process with { State = "unknown" };
        h.Time.Now = h.Time.Now.AddSeconds(12);
        h.Runtime.Sample();
        Require(h.Runtime.ConfirmedVersion == "LIVE", "A watched process and unchanged log survive a short unknown observation.");
        h.Time.Now = h.Time.Now.AddSeconds(18);
        h.Runtime.Sample();
        Require(h.Runtime.ConfirmedVersion is null, "Unknown never renews the confirmation.");
        return Task.CompletedTask;
    }

    internal static Task PresenceHardBoundaries()
    {
        foreach (var boundary in new[] { "handle", "verified handle", "process", "truncated", "file", "quit", "slot", "timeout", "unknown process" })
        {
            using var h = new Harness();
            h.Call("select", h.Log);
            Require(h.Runtime.ConfirmedVersion == "LIVE", "Fixture starts in-game.");
            switch (boundary)
            {
                case "handle": File.AppendAllText(h.Log, Identity("Pilot_B")); break;
                case "verified handle": h.Expected = "Pilot_B"; break;
                case "process": h.Process = h.Process with { SessionId = "synthetic-process-2" }; break;
                case "truncated": File.WriteAllText(h.Log, "short\n"); break;
                case "file":
                    File.Move(h.Log, h.Log + ".fixture");
                    File.WriteAllText(h.Log, Line("New log source"));
                    break;
                case "quit": File.AppendAllText(h.Log, Line("SystemQuit CSystem::Quit")); break;
                case "slot": h.Current = (Owner with { Subject = "new-owner" }, 2); h.Expected = "Pilot_B"; break;
                case "timeout": h.Time.Now += GameLogRuntime.PresenceHold; break;
                case "unknown process": h.Process = new("unknown"); break;
            }
            var checkedDuringRead = false;
            h.Runtime.BeforeCatchUpCheck = () =>
            {
                checkedDuringRead = true;
                Require(h.Runtime.ConfirmedVersion is null, boundary + " must clear the old identity before returning reading.");
                File.AppendAllText(h.Log, Line("Keep the reader catching up"));
            };
            if (boundary is "slot" or "verified handle" or "timeout")
                Require(h.Runtime.ConfirmedVersion is null, boundary + " is fenced even before a sample.");
            h.Runtime.Sample();
            Require(h.Runtime.ConfirmedVersion is null && h.Runtime.CurrentSession == GameLogSessionSnapshot.Empty,
                boundary + " cannot inherit live presence.");
            if (boundary != "unknown process") Require(checkedDuringRead, "Read checkpoint must be covered: " + boundary);
        }
        return Task.CompletedTask;
    }

    internal static Task PresenceRechecksConsumedTail()
    {
        foreach (var holding in new[] { false, true })
        {
            using var h = new Harness();
            h.Call("select", h.Log);
            if (holding)
            {
                h.Runtime.BeforeCatchUpCheck = () => File.AppendAllText(h.Log, Line("Catch-up fixture"));
                h.Runtime.Sample();
            }
            Require(h.Runtime.ConfirmedVersion == "LIVE", "Fixture has live presence before the rewrite.");
            var invalidated = false;
            using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((stage, facts) =>
            {
                if (stage == "gamelog-live-presence" && facts == "state=unconfirmed reason=truncated")
                    invalidated = h.Runtime.ConfirmedVersion is null;
            });
            h.Runtime.BeforeCatchUpCheck = () =>
            {
                using var stream = new FileStream(h.Log, FileMode.Open, FileAccess.Write, FileShare.ReadWrite);
                var replacement = System.Text.Encoding.UTF8.GetBytes(Identity("Pilot_B"));
                var length = stream.Length;
                stream.Write(replacement);
                Require(stream.Length == length, "Overwrite must preserve file length.");
            };
            h.Runtime.Sample();
            Require(invalidated && h.Runtime.ConfirmedVersion is null && h.Runtime.DetectedHandle is null,
                "Same-length rewrite after the initial check must invalidate both confirmation and any held identity.");
        }
        return Task.CompletedTask;
    }

    internal static Task PresenceRejectsOldVerifiedHandleAfterCompleteRead()
    {
        using var h = new Harness();
        h.Call("select", h.Log);
        Require(h.Runtime.DetectedHandle == "Pilot_A", "Fixture publishes its original handle.");
        var diagnostics = new List<string>();
        using var journal = StarBridge.HostRuntime.Support.IdentityGateJournal.Capture((stage, facts) =>
        {
            if (stage == "gamelog-live-presence") diagnostics.Add(facts);
        });
        h.Expected = "Pilot_B";
        var detectedBeforeSample = h.Runtime.DetectedHandle;
        var completed = h.Call();
        Require(completed.Payload.GetProperty("state").GetString() == "identified", "Fixture completes reading the old identity.");
        var published = typeof(GameLogRuntime).GetField("_published",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
        Require(published is not null && published.GetValue(h.Runtime) is null &&
            h.Runtime.ConfirmedVersion is null && h.Runtime.DetectedHandle is null &&
            diagnostics.Contains("state=unconfirmed reason=handle"),
            "A complete old observation must not rebuild publication or refresh its timestamp.");
        Require(detectedBeforeSample is null, "Handle reads are fenced before sampling.");
        return Task.CompletedTask;
    }

    internal static Task HeldPresenceLifecycle()
    {
        foreach (var boundary in new[] { "process exit", "generation", "local slot", "logout" })
        {
            using var h = new Harness();
            var localActive = false;
            var local = new StarBridge.HostRuntime.Onboarding.LocalGameLogRuntime(
                new(Path.Combine(h.Root, "local"), h.Time), () => (localActive, localActive ? 2 : 1),
                () => h.Process, h.Time);
            h.Runtime.AttachLocalSlot(local);
            h.Call("select", h.Log);
            h.Runtime.BeforeCatchUpCheck = () => File.AppendAllText(h.Log, Line("Catch-up fixture"));
            h.Runtime.Sample();
            h.Runtime.BeforeCatchUpCheck = null;
            Require(h.Runtime.ConfirmedVersion == "LIVE", "Fixture begins with a held identity.");
            switch (boundary)
            {
                case "process exit": h.Process = new("notRunning"); h.Runtime.Sample(); break;
                case "generation": h.Current = (Owner, h.Current.Generation + 1); break;
                case "local slot": localActive = true; break;
                case "logout": h.Runtime.Suspend(); break;
            }
            Require(h.Runtime.ConfirmedVersion is null && h.Runtime.DetectedHandle is null &&
                h.Runtime.CurrentSession == GameLogSessionSnapshot.Empty, boundary + " immediately drops held presence.");
        }
        return Task.CompletedTask;
    }

    internal static Task DiagnosticsSelection()
    {
        using var h = new Harness();
        Require(h.Call("select", h.Log).Status == BridgeResponseStatuses.Ok, "select existing game log owner");
        Require(h.Call().Payload.GetProperty("observedAtUtc").GetDateTimeOffset() == h.Time.Now,
            "check timestamp comes from the existing Host observation clock");
        Require(h.Runtime.SelectedPathForDiagnostics == h.Log, "diagnostics borrows active selection");
        Require(h.Runtime.BoundLivePathForHistory == h.Log, "history borrows the bound LIVE path without a picker");
        h.Runtime.Dispose(); h.Runtime = h.Create();
        Require(h.Runtime.BoundLivePathForHistory == h.Log, "saved manual LIVE binding works before sampling after restart");
        Require(h.Call().Status == BridgeResponseStatuses.Ok, "diagnostics did not acquire a competing store lease");
        h.Call("find");
        Require(h.Runtime.BoundLivePathForHistory == h.Log, "automatic LIVE resolution is reused without another discovery");
        var ptu = Path.Combine(h.Root, "StarCitizen", "PTU", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(ptu)!);
        File.WriteAllText(ptu, Identity("Pilot_A"));
        h.Call("select", ptu);
        Require(h.Runtime.BoundLivePathForHistory is null, "selected PTU cannot masquerade as a LIVE binding");
        h.Call("select", h.Log);
        h.Current = (Owner with { Subject = "another-owner" }, 2);
        try { _ = h.Runtime.SelectedPathForDiagnostics; throw new Exception("old account selection leaked"); }
        catch (InvalidOperationException) { }
        Require(h.Runtime.BoundLivePathForHistory is null, "history never borrows another account's binding");
        h.Current = (null, 3);
        Require(h.Runtime.SelectedPathForDiagnostics is null, "signed-out diagnostics has no old selection");
        Require(h.Runtime.BoundLivePathForHistory is null, "signed-out history has no old selection");
        return Task.CompletedTask;
    }

    internal static Task OfflineRecentIdentity()
    {
        using var h = new Harness();
        h.Process = new("notRunning");
        File.AppendAllText(h.Log, Line("SystemQuit CSystem::Quit"));
        var result = h.Call("select", h.Log);
        Require(result.Status == "ok", "Existing log selection is readable without the game.");
        Require(h.Runtime.RecentDetectedHandle == "Pilot_A",
            "Existing completed game log must provide the recent Handle without starting the game.");
        Require(h.Runtime.DetectedHandle is null && h.Runtime.ConfirmedVersion is null &&
            h.Runtime.CurrentSession == GameLogSessionSnapshot.Empty,
            "Historical identity must not manufacture live game, version, server or location evidence.");
        h.Runtime.Dispose(); h.Runtime = h.Create(); h.Call();
        Require(h.Runtime.RecentDetectedHandle == "Pilot_A", "Existing log reopens after client restart without a game process.");
        File.WriteAllText(h.Log, Identity("Pilot_A", stamp: "2026-09-03T12:00:00Z") +
            Identity("Pilot-B") + Line("SystemQuit CSystem::Quit"));
        h.Call();
        Require(h.Runtime.RecentDetectedHandle == "Pilot-B", "Most recent valid identity, not first identity, wins.");
        File.AppendAllText(h.Log, Identity("Pilot-C")); h.Call();
        Require(h.Runtime.RecentDetectedHandle is null, "Conflicting identities at the same time remain ambiguous.");
        File.WriteAllText(h.Log, Identity("Pilot_A")); h.Call();
        Require(h.Runtime.RecentDetectedHandle == "Pilot_A", "Rotation establishes new evidence.");
        File.AppendAllText(h.Log, Identity("Pilot-B", stamp: "2026-09-04T12:00:15Z").TrimEnd('\n')); h.Call();
        Require(h.Runtime.RecentDetectedHandle is null, "Incomplete tail cannot expose stale identity for confirmation.");
        File.AppendAllText(h.Log, "\n"); h.Call();
        Require(h.Runtime.RecentDetectedHandle == "Pilot-B", "Completed latest record becomes available.");
        h.Process = new("unknown"); h.Call();
        Require(h.Runtime.RecentDetectedHandle is null, "Unknown process state does not fall back around a live identity failure.");
        h.Process = new("notRunning"); h.Call();
        h.Time.Now = h.Time.Now.AddSeconds(11);
        Require(h.Runtime.RecentDetectedHandle is null, "Unrefreshed file observation expires even for old log content.");
        h.Call(); h.Call("stop");
        Require(h.Runtime.RecentDetectedHandle is null, "Explicit stop still stops reading.");
        h.Call("resume");
        Require(h.Runtime.RecentDetectedHandle == "Pilot-B", "Resume reads without launching game.");
        h.Current = (Owner with { Subject = "another-owner" }, 2);
        Require(h.Runtime.RecentDetectedHandle is null, "Account change immediately invalidates cached recent identity.");
        h.Current = (Owner, 3); h.Call();
        File.WriteAllText(h.Log, "log replaced without identity\n"); h.Call();
        Require(h.Runtime.RecentDetectedHandle is null, "Do not keep a previous file's Handle after replacement.");
        foreach (var invalid in new[] {
            Identity("Pilot_A") + Identity("Pilot-B", id: "0"),
            Identity("Pilot_A") + Identity("Pilot-B", stamp: "2099-09-04T12:00:15Z"),
            Identity("Pilot_A") + "nickname=\"Pilot-B\" playerGEID=12345\n",
            Identity("Pilot_A") + new string('x', 65537) + "\n" }) {
            File.WriteAllText(h.Log, invalid); h.Call();
            Require(h.Runtime.RecentDetectedHandle is null, "Untrusted or skipped possible identity cannot authorize correction.");
        }
        File.WriteAllBytes(h.Log, System.Text.Encoding.UTF8.GetBytes(Identity("Pilot_A") + "nickname=")
            .Concat(new byte[] { 0xFF, 0x0A }).ToArray()); h.Call();
        Require(h.Runtime.RecentDetectedHandle is null, "Damaged identity bytes cannot preserve old authority.");
        // An unchanged suffix must not hide an in-place, same-length identity rewrite.
        var suffix = new string('x', 256) + "\n";
        File.WriteAllText(h.Log, Identity("Pilot_A") + suffix); h.Call();
        var priorWrite = File.GetLastWriteTimeUtc(h.Log);
        File.WriteAllText(h.Log, Identity("Pilot-B") + suffix);
        File.SetLastWriteTimeUtc(h.Log, priorWrite.AddSeconds(1)); h.Call();
        Require(h.Runtime.RecentDetectedHandle == "Pilot-B", "Write stamp invalidates same-length identity cache.");
        return Task.CompletedTask;
    }
    internal static Task Recognition()
    {
        using var h = new Harness();
        GameLogIdentityObservation Read() => GameLogIdentityReader.Read(h.Log, h.Process, h.Time.Now);
        Require(Read() == new GameLogIdentityObservation("identified", "Pilot_A"), "Canonical nickname plus GEID identifies current game.");
        File.WriteAllText(h.Log, Identity("Old_Pilot", stamp: "2026-09-03T12:00:10Z") + Identity("Pilot_A") + Identity("pilot_a"));
        Require(Read().Handle == "Pilot_A", "Old sessions excluded, repeated same identity case-insensitive.");
        File.AppendAllText(h.Log, Identity("Pilot_B"));
        Require(Read().State == "ambiguous", "Two current identities never guessed.");
        File.WriteAllText(h.Log, "<2026-09-04T12:00:10Z> displayName=\"Pilot_A\"\n" + Identity("Pilot_A", "0"));
        Require(Read().State == "waiting", "Display names and zero GEID cannot establish identity.");
        File.WriteAllText(h.Log, Identity("Pilot_A").TrimEnd('\n'));
        Require(Read().State == "waiting", "Incomplete line not consumed.");
        File.AppendAllText(h.Log, "\n");
        Require(Read().State == "identified", "Completed line becomes available.");
        File.AppendAllText(h.Log, "<2026-09-04T12:00:20Z> SystemQuit CSystem::Quit\n");
        Require(Read().State == "waiting", "Quit does not retain current identity.");
        Require(GameLogIdentityReader.Read(h.Log, h.Process with { State = "notRunning" }, h.Time.Now).Handle is null,
            "Offline processes never retain identity.");
        Require(GameLogIdentityReader.Read(h.Log, h.Process with { LogPath = Path.Combine(h.Root, "Other", "Game.log") },
            h.Time.Now).State == "differentInstallation", "Selection must match the running game install.");
        return Task.CompletedTask;
    }
    internal static Task Lifecycle()
    {
        using var h = new Harness();
        Require(h.Call().Payload.GetProperty("channel").GetString() == "LIVE", "Automatic selection defaults to LIVE.");
        var selected = h.Call("select", h.Log);
        Require(selected.Status == "ok" && selected.Payload.GetProperty("match").GetString() == "match",
            "Selection persists then identifies. " +
            (selected.Error?.Code ?? selected.Payload.GetRawText()));
        Require(h.Runtime.DetectedHandle == "Pilot_A", "Existing account policy receives current identity.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "A matching check becomes the retained account policy input.");
        h.Time.Now += GameLogRuntime.PresenceHold;
        Require(h.Runtime.DetectedHandle is null, "Unrefreshed identity expires.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "Current observation expiry cannot clear a completed identity check.");
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle == "Pilot_A", "Host sampling works independently of page.");
        h.Runtime.Dispose(); h.Runtime = h.Create();
        Require(h.Call().Payload.GetProperty("match").GetString() == "match", "Path and listening choice reopen.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "A completed identity check reopens without storing the detected Handle.");
        h.Call("stop");
        Require(h.Runtime.DetectedHandle is null, "Stop clears identity.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "Stopping continuous recognition preserves the completed identity check.");
        h.Runtime.Dispose(); h.Runtime = h.Create();
        Require(h.Call().Payload.GetProperty("state").GetString() == "stopped", "Stop choice survives restart.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "Stopped recognition keeps the completed check after restart.");
        h.Call("select", h.Log);
        File.WriteAllText(h.Log, Identity("Pilot_B"));
        Require(h.Call().Payload.GetProperty("match").GetString() == "mismatch", "Account mismatch is explicit.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch,
            "A different current Handle replaces the retained match.");
        h.Process = new("notRunning");
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle is null, "Exit clears policy input.");
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch,
            "Exiting the game cannot erase a mismatch before a later matching check.");
        h.Runtime.Dispose(); h.Runtime = h.Create();
        h.Call();
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Mismatch,
            "A mismatch stays blocked after restart.");
        h.Process = new("running", h.Log, h.Time.Now.AddSeconds(-30), "synthetic-process-2");
        // 0.7.4 #67/#68: the longer hold advances this fixture's clock.
        // The replacement process needs its own timestamped identity evidence.
        File.WriteAllText(h.Log, Identity("Pilot_A", stamp: h.Time.Now.AddSeconds(-20).ToString("O")));
        h.Call();
        Require(h.Runtime.IdentityPolicyState == StarBridge.Core.Identity.LocalIdentityCheckState.Match,
            "The next matching game session restores the completed check.");
        return Task.CompletedTask;
    }

    internal static Task MalformedUtf8Lines()
    {
        using var h = new Harness();
        // Game logs may contain non-UTF8 bytes in unrelated diagnostic lines.
        // Never copy a real player's log into the regression fixture.
        using (var append = new FileStream(h.Log, FileMode.Append, FileAccess.Write))
            append.Write([0xFF, 0xFE, (byte)'\n']);
        File.AppendAllText(h.Log, Line("<Join PU> connected to shard[pub_sc_alpha_apse1_123]"));
        var recovered = h.Call("select", h.Log);
        Require(recovered.Status == "ok" && recovered.Payload.GetProperty("state").GetString() == "identified",
            "Malformed unrelated line must not make a readable file unreadable.");
        Require(h.Runtime.DetectedHandle == "Pilot_A" &&
            recovered.Payload.GetProperty("session").GetProperty("server").GetProperty("state").GetString() == "connected",
            "Valid identity and later server evidence survive unrelated malformed bytes.");
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle == "Pilot_A", "Background reads continue without manual refresh.");

        using (var append = new FileStream(h.Log, FileMode.Append, FileAccess.Write))
        {
            append.Write(System.Text.Encoding.UTF8.GetBytes(Identity("Pilot_B").TrimEnd('\n')));
            append.Write([0xFF, (byte)'\n']);
        }
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle is null,
            "Malformed possible identity cannot be silently ignored to keep trusting an earlier identity.");
        Require(h.Call().Payload.GetProperty("state").GetString() != "unreadable",
            "Malformed evidence is not a filesystem access failure.");

        File.WriteAllText(h.Log, Identity("Pilot_A"));
        h.Process = h.Process with { SessionId = "synthetic-process-restarted" };
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle == "Pilot_A", "A fresh valid session recovers without manual refresh.");
        using (var append = new FileStream(h.Log, FileMode.Append, FileAccess.Write))
        {
            append.Write(System.Text.Encoding.UTF8.GetBytes(Line("SystemQuit CSystem::Quit").TrimEnd('\n')));
            append.Write([0xFF, (byte)'\n']);
        }
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle is null, "Malformed quit evidence cannot preserve current identity.");
        return Task.CompletedTask;
    }

    internal static Task SessionContext()
    {
        using var h = new Harness();
        File.WriteAllText(h.Log,
            Identity("Pilot_A") +
            Line("[Notice] server selected pub_sc_alpha_apse1_123") +
            Line("<SHUDEvent_OnNotification> Added notification \"You joined channel 'Anvil Arrow : Other_Pilot'\""));
        var guarded = h.Call("find").Payload.GetProperty("session");
        Require(guarded.GetProperty("state").GetString() == "ready" &&
            guarded.GetProperty("server").GetProperty("state").GetString() == "unknown" &&
            guarded.GetProperty("location").GetProperty("state").GetString() == "unknown" &&
            guarded.GetProperty("ship").GetProperty("state").GetString() == "unknown",
            "Generic server text and another player's ship channel are not treated as local session facts.");

        File.AppendAllText(h.Log,
            Line("<Join PU> connected to shard[pub_sc_alpha_apse1_123]") +
            Line("<RequestLocationInventory> Player[Other_Pilot] requested inventory for Location[Area04]") +
            Line("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Stanton1_Lorville]") +
            Line("<SHUDEvent_OnNotification> Added notification \"You joined channel 'Anvil Arrow : Pilot_A'\""));
        var active = h.Call().Payload.GetProperty("session");
        Require(active.GetProperty("server").GetProperty("state").GetString() == "connected" &&
            active.GetProperty("server").GetProperty("region").GetString() == "ASIA" &&
            active.GetProperty("server").GetProperty("shard").GetString() == "pub_sc_alpha_apse1_123",
            "An authoritative shard join exposes the broad server and its canonical shard.");
        var ship = active.GetProperty("ship");
        Require(ship.GetProperty("state").GetString() == "confirmed" &&
            ship.GetProperty("key").GetString() == "ANVL_Arrow" &&
            ship.GetProperty("names").GetProperty("zhHans").GetString() == "箭矢",
            "The local ship channel confirms and localizes the current ship.");
        var location = active.GetProperty("location");
        var hasLocationPack = GameLogLocationCatalogTests.HasPack;
        Require(hasLocationPack
            ? location.GetProperty("state").GetString() == "confirmed" &&
              location.GetProperty("englishName").GetString() == "Lorville" &&
              location.GetProperty("names").GetProperty("zhHans").GetString() == "罗威尔"
            : location.GetProperty("state").GetString() == "unknown" &&
              !location.TryGetProperty("englishName", out _) &&
              !location.GetProperty("names").TryGetProperty("zhHans", out _),
            "The optional catalog localizes known locations; a missing catalog leaves public location unknown.");
        Require(!active.GetRawText().Contains("Stanton1_Lorville", StringComparison.Ordinal),
            "Raw location identifiers do not cross the host boundary.");

        File.AppendAllText(h.Log,
            Line("<Player Selected Quantum Target - Local> | AUTH | ANVL_Arrow_101[1]| Player has selected point Area04 as their destination"));
        var afterNavigation = h.Call().Payload.GetProperty("session").GetProperty("location");
        Require(hasLocationPack
            ? afterNavigation.GetProperty("englishName").GetString() == "Lorville"
            : afterNavigation.GetProperty("state").GetString() == "unknown" &&
              !afterNavigation.TryGetProperty("englishName", out _),
            "A navigation target cannot replace the current confirmed location.");

        File.AppendAllText(h.Log,
            Line("<SHUDEvent_OnNotification> Added notification \"You left channel 'Anvil Arrow : Other_Pilot'\""));
        Require(h.Call().Payload.GetProperty("session").GetProperty("ship").GetProperty("state").GetString() == "confirmed",
            "Another player's exit cannot clear the local ship.");
        File.AppendAllText(h.Log,
            Line("<SHUDEvent_OnNotification> Added notification \"You left channel 'Anvil Arrow : Pilot_A'\""));
        Require(h.Call().Payload.GetProperty("session").GetProperty("ship").GetProperty("state").GetString() == "unknown",
            "The local ship channel exit clears the ship.");

        File.AppendAllText(h.Log,
            Line("<RequestLocationInventory> Player[Pilot_A] requested inventory for Location[Future_Unmapped_Secret]"));
        var unmapped = h.Call().Payload.GetProperty("session").GetProperty("location");
        Require(unmapped.GetProperty("state").GetString() == "unknown" &&
            !unmapped.GetRawText().Contains("Future_Unmapped_Secret", StringComparison.Ordinal),
            "An unmapped location stays hidden instead of exposing the raw code.");

        File.AppendAllText(h.Log,
            Line("SetDriver: Local client node accepted 'ANVL_Arrow_101'") +
            Line("<Channel Disconnection> gamerules=\"SC_Default\" reason=\"Player requested disconnect\""));
        var disconnected = h.Call().Payload.GetProperty("session");
        var disconnectedServer = disconnected.GetProperty("server");
        Require(disconnectedServer.GetProperty("state").GetString() == "notConnected" &&
            !disconnectedServer.TryGetProperty("shard", out _) &&
            disconnected.GetProperty("location").GetProperty("state").GetString() == "unknown" &&
            disconnected.GetProperty("ship").GetProperty("state").GetString() == "unknown",
            "Leaving the server clears server, location and ship activity together.");

        File.AppendAllText(h.Log,
            Line("<Join PU> connected to shard[private shard value]"));
        var invalidServer = h.Call().Payload.GetProperty("session").GetProperty("server");
        Require(invalidServer.GetProperty("state").GetString() == "connected" &&
            !invalidServer.TryGetProperty("shard", out _),
            "Noncanonical shard text is never projected to Flutter.");

        File.AppendAllText(h.Log,
            Line("<Update Shard Id> New Shard Id: pub_use1b_12326004_040"));
        var usServer = h.Call().Payload.GetProperty("session").GetProperty("server");
        Require(usServer.GetProperty("state").GetString() == "connected" &&
            usServer.GetProperty("region").GetString() == "US" &&
            usServer.GetProperty("shard").GetString() == "pub_use1b_12326004_040",
            "The host publishes the complete canonical shard identifier.");

        File.WriteAllText(h.Log, Identity("Pilot_B"));
        h.Process = h.Process with { SessionId = "mismatched-process" };
        var mismatch = h.Call().Payload;
        Require(mismatch.GetProperty("match").GetString() == "mismatch" &&
            mismatch.GetProperty("session").GetProperty("state").GetString() == "unavailable" &&
            mismatch.GetProperty("session").GetProperty("location").GetProperty("state").GetString() == "unknown",
            "Session details remain hidden until the current Handle matches.");
        return Task.CompletedTask;
    }
    internal static Task OwnershipAndFailures()
    {
        using var h = new Harness();
        h.Call("find");
        var old = h.Request("stop");
        h.Current = (Owner with { Subject = "other" }, 2);
        Require(h.Runtime.DetectedHandle is null, "Account changes immediately invalidate identity.");
        Require(h.Call().Payload.GetProperty("selection").GetString() == "automatic", "New account has its own default choice.");
        Require(h.Runtime.Dispatch(old).Response.Error?.Code == "gameLog.accountChanged", "Stale commands rejected.");
        h.Current = (Owner, 3);
        Require(h.Call().Payload.GetProperty("match").GetString() == "match", "Original owner's settings preserved.");
        using (var second = h.Create())
            Require(second.Dispatch(h.Request()).Response.Error?.Code == "gameLog.storage", "Exclusive settings writer.");
        var bad = h.Request() with { Payload = JsonDocument.Parse("{\"schemaVersion\":1,\"schemaVersion\":1}").RootElement.Clone() };
        Require(h.Runtime.Dispatch(bad).Response.Status == "error", "Duplicate schema rejected.");
        using var cancel = new CancellationTokenSource(); cancel.Cancel();
        Require(h.Runtime.Dispatch(h.Request("stop"), cancel.Token).Response.Error?.Code == "gameLog.cancelled", "Cancelled mutation not saved.");
        Require(h.Call("select", Path.Combine(h.Root, "other.log")).Error?.Code == "gameLog.path", "Other files rejected.");
        Require(h.Call().Payload.GetProperty("path").GetString() == h.Log, "Failed selection preserves path.");
        var ownerHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new[] { Owner.Environment, Owner.Authority, Owner.Subject })));
        var settings = Path.Combine(h.Root, "game-log-local-v1", ownerHash + ".json");
        var original = File.ReadAllText(settings);
        Require(!original.Contains("playerGEID") && !original.Contains("Pilot_A"), "Store contains no log content or player identity.");
        File.WriteAllText(settings, "{}");
        Require(h.Call("retry").Status == "error", "Corrupt settings fail closed.");
        Require(File.ReadAllText(settings) == "{}", "Corruption is not silently replaced.");
        return Task.CompletedTask;
    }
    internal static Task LargeAndRotatedLogs()
    {
        using var h = new Harness();
        File.WriteAllText(h.Log, Identity("Pilot_A") + new string('x', 5 * 1024 * 1024) + "\n");
        Require(h.Call("find").Payload.GetProperty("handle").GetString() == "Pilot_A", "Bounded prefix finds startup identity in large log.");
        File.WriteAllText(h.Log, "new session without identity\n");
        h.Runtime.Sample();
        Require(h.Runtime.DetectedHandle is null, "Truncate/replace cannot retain stale identity.");
        File.WriteAllText(h.Log, Identity("Pilot_A", stamp: "2026-09-04T13:00:00Z"));
        Require(!h.Call().Payload.TryGetProperty("handle", out var future) || future.ValueKind == JsonValueKind.Null,
            "Future identity rejected.");
        File.WriteAllText(h.Log, Identity("Pilot_A") + new string('x', 18 * 1024 * 1024) + "\n" + Identity("Pilot_B"));
        var first = h.Call().Payload;
        Require(first.GetProperty("state").GetString() == "reading", "Large initial backlog is explicit, not skipped.");
        Require(h.Runtime.DetectedHandle is null, "No policy identity before complete initial scan.");
        var second = h.Call().Payload;
        Require(second.GetProperty("state").GetString() == "ambiguous", "Conflicting identity past the read budget is not lost.");
        return Task.CompletedTask;
    }

    internal static Task AutomaticVersions()
    {
        using var h = new Harness();
        var ptu = Path.Combine(h.Root, "StarCitizen", "PTU", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(ptu)!);
        File.WriteAllText(ptu, Identity("Pilot_B"));
        var liveProcess = h.Process;
        h.Process = new("notRunning");
        var first = h.Call().Payload;
        Require(first.GetProperty("channel").GetString() == "LIVE" && first.GetProperty("path").GetString() == h.Log &&
            first.GetProperty("state").GetString() == "notRunning", "First run auto-selects installed LIVE even before game starts.");
        BridgeEnvelope Configure(string channel) => h.Runtime.Dispatch(h.Request() with {
            Name = "gameLog.configure", Payload = JsonSerializer.SerializeToElement(new { schemaVersion = 1, channel })
        }).Response;
        BridgeEnvelope AddVersion(string path) => h.Runtime.Dispatch(h.Request() with {
            Name = "gameLog.addVersion", Payload = JsonSerializer.SerializeToElement(new { schemaVersion = 1, path })
        }).Response;
        BridgeEnvelope RemoveVersion(string channel) => h.Runtime.Dispatch(h.Request() with {
            Name = "gameLog.removeVersion", Payload = JsonSerializer.SerializeToElement(new { schemaVersion = 1, channel })
        }).Response;
        Require(Configure("PTU").Payload.GetProperty("path").GetString() == ptu, "Version switch finds PTU sibling.");
        var hotfix = Path.Combine(h.Root, "StarCitizen", "HOTFIX", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(hotfix)!);
        File.WriteAllText(hotfix, Identity("Pilot_C"));
        var custom = AddVersion(hotfix).Payload;
        Require(custom.GetProperty("channel").GetString() == "HOTFIX" &&
            custom.GetProperty("channels").EnumerateArray().Select(item => item.GetString()).Contains("HOTFIX") &&
            custom.GetProperty("path").GetString() == hotfix &&
            !custom.GetProperty("verifiedChannels").EnumerateArray().Any(),
            "A selected Game.log derives, remembers and locates an unconfirmed custom version.");
        Require(Configure("EPTU").Error?.Code == "gameLog.notFound",
            "A typed folder name cannot register an unselected version.");
        Configure("PTU");
        h.Runtime.Dispose(); h.Runtime = h.Create();
        Require(h.Call().Payload.GetProperty("channel").GetString() == "PTU", "Version choice survives restart.");
        Require(h.Call().Payload.GetProperty("channels").EnumerateArray()
            .Select(item => item.GetString()).Contains("HOTFIX"),
            "Custom version choices survive restart.");
        h.Process = liveProcess;
        Require(h.Call().Payload.GetProperty("state").GetString() == "otherVersion" && h.Runtime.DetectedHandle is null,
            "Running LIVE cannot supply PTU identity.");
        h.Process = liveProcess with { LogPath = ptu, SessionId = "ptu-process" };
        // 0.7.4 #67/#68: a selected process can establish a mismatch locally,
        // but its unverified Handle cannot be exposed as a confirmed live identity.
        var mismatchedPtu = h.Call().Payload;
        Require(mismatchedPtu.GetProperty("path").GetString() == ptu &&
            mismatchedPtu.GetProperty("state").GetString() == "identified" &&
            mismatchedPtu.GetProperty("match").GetString() == "mismatch" &&
            !mismatchedPtu.TryGetProperty("handle", out _) && h.Runtime.DetectedHandle is null,
            "PTU observes the selected process log and reports its mismatch without publishing a Handle.");
        Require(!h.Call().Payload.GetProperty("verifiedChannels").EnumerateArray()
            .Select(item => item.GetString()).Contains("PTU"), "A mismatched Handle never confirms a version.");
        File.WriteAllText(ptu, Identity("Pilot_A"));
        h.Process = h.Process with { SessionId = "ptu-process-matching" };
        var confirmed = h.Call().Payload;
        Require(confirmed.GetProperty("verifiedChannels").EnumerateArray()
            .Select(item => item.GetString()).Contains("PTU") && h.Runtime.ConfirmedVersion == "PTU",
            "A refreshed running log with the verified Handle confirms the version for display.");
        h.Call("stop"); Configure("LIVE");
        Require(h.Call().Payload.GetProperty("state").GetString() == "stopped", "Changing version does not override stop.");
        h.Runtime.Dispose(); h.Runtime = h.Create(); h.Process = liveProcess;
        Require(h.Call().Payload.GetProperty("state").GetString() == "stopped", "Stopped automatic mode stays stopped after restart.");
        Require(h.Call("resume").Payload.GetProperty("match").GetString() == "match", "Resume keeps automatic selection.");
        Require(Configure("../PTU").Error?.Code == "gameLog.invalid", "Invalid channel rejected.");
        using (var cancel = new CancellationTokenSource())
        {
            cancel.Cancel();
            var request = h.Request() with { Name = "gameLog.configure",
                Payload = JsonSerializer.SerializeToElement(new { schemaVersion = 1, channel = "PTU" }) };
            Require(h.Runtime.Dispatch(request, cancel.Token).Response.Error?.Code == "gameLog.cancelled", "Cancelled version switch cannot save.");
        }
        h.Call("select", ptu);
        h.Runtime.Sample();
        Require(h.Call().Payload.GetProperty("selection").GetString() == "manual" &&
            h.Call().Payload.GetProperty("path").GetString() == ptu, "Automatic sampling never replaces an explicit manual path.");
        Configure("LIVE"); File.Delete(h.Log); h.Process = new("notRunning");
        var missing = h.Call("find").Payload;
        Require(missing.GetProperty("state").GetString() == "notFound" &&
            (!missing.TryGetProperty("path", out var missingPath) || missingPath.ValueKind == JsonValueKind.Null),
            "Missing LIVE never falls back to installed PTU.");
        File.WriteAllText(h.Log, Identity("Pilot_A"));
        h.Time.Now = h.Time.Now.AddSeconds(31); h.Runtime.Sample();
        Require(h.Call().Payload.GetProperty("path").GetString() == h.Log, "A log appearing later is found without another click.");
        var secondRoot = Path.Combine(h.Root, "SecondInstall", "StarCitizen");
        var secondLive = Path.Combine(secondRoot, "LIVE", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(secondLive)!); File.WriteAllText(secondLive, "");
        var locator = new GameLogLocator(() => [Path.Combine(h.Root, "StarCitizen"), secondRoot]);
        Require(locator.Find("LIVE", new("notRunning"), null).State == "multipleLogs", "Multiple installs require disambiguation.");
        Require(locator.Find("LIVE", liveProcess, null).Path == h.Log, "Current process disambiguates selected version.");
        Require(locator.Find("PTU", new("notRunning"), h.Log).Path == ptu, "Candidates and sibling hints are deduplicated.");
        Configure("HOTFIX");
        var removed = RemoveVersion("HOTFIX").Payload;
        Require(removed.GetProperty("channel").GetString() == "LIVE" &&
            !removed.GetProperty("channels").EnumerateArray().Select(item => item.GetString()).Contains("HOTFIX"),
            "Removing the active custom version hides it and returns to LIVE.");
        Require(RemoveVersion("LIVE").Error?.Code == "gameLog.requiredVersion",
            "The default LIVE version cannot be removed.");
        var removedPtu = RemoveVersion("PTU").Payload;
        Require(!removedPtu.GetProperty("channels").EnumerateArray().Select(item => item.GetString()).Contains("PTU"),
            "PTU can be hidden until its Game.log is selected again.");
        var fullVersionList = "LIVE|PTU";
        for (var index = 0; index < 16; index++)
            fullVersionList = GameLogLocator.AddChannel(fullVersionList, "CUSTOM" + index);
        var newestVersions = GameLogLocator.Channels(GameLogLocator.AddChannel(fullVersionList, "EPTU"));
        Require(newestVersions.Count == 16 && newestVersions.Contains("EPTU") &&
            newestVersions.Contains("LIVE") && newestVersions.Contains("PTU"),
            "A newly added version and both built-ins survive the bounded list.");

        // Read the previous schema without changing explicit paths or stopped choices.
        h.Call("select", ptu); h.Runtime.Dispose();
        var settingsFile = Directory.GetFiles(Path.Combine(h.Root, "game-log-local-v1"), "*.json").Single();
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var owner = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new[] { Owner.Environment, Owner.Authority, Owner.Subject }, options)));
        var settings = new { revision = 4L, path = ptu, enabled = false };
        var integrity = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new { owner, settings }, options)));
        var legacyBytes = JsonSerializer.Serialize(new { schemaVersion = 1, owner, settings, integrity }, options);
        File.WriteAllText(settingsFile, legacyBytes);
        h.Runtime = h.Create();
        var legacy = h.Call().Payload;
        Require(legacy.GetProperty("selection").GetString() == "manual" && legacy.GetProperty("channel").GetString() == "PTU" &&
            legacy.GetProperty("state").GetString() == "stopped", "Legacy manual PTU and stop choice preserved.");
        Require(File.ReadAllText(settingsFile) == legacyBytes, "Reading old settings does not rewrite them.");
        h.Call("resume");
        using var upgraded = JsonDocument.Parse(File.ReadAllText(settingsFile));
        Require(upgraded.RootElement.GetProperty("schemaVersion").GetInt32() == 5, "Explicit action safely upgrades settings schema.");

        h.Runtime.Dispose();
        var version4Settings = new {
            revision = 6L, path = ptu, enabled = false, channel = "PTU", selection = "automatic",
            channels = "LIVE|PTU", verifiedChannels = "PTU"
        };
        var version4Integrity = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new { owner, settings = version4Settings }, options)));
        var version4Bytes = JsonSerializer.Serialize(
            new { schemaVersion = 4, owner, settings = version4Settings, integrity = version4Integrity }, options);
        File.WriteAllText(settingsFile, version4Bytes);
        h.Runtime = h.Create();
        var version4 = h.Call().Payload;
        Require(version4.GetProperty("channel").GetString() == "PTU" &&
            version4.GetProperty("verifiedChannels").EnumerateArray()
                .Select(item => item.GetString()).Contains("PTU"),
            "Version-four paths, versions and confirmation state remain readable.");
        Require(File.ReadAllText(settingsFile) == version4Bytes, "Reading version-four settings does not rewrite them.");
        h.Call("resume");
        using var upgradedVersion4 = JsonDocument.Parse(File.ReadAllText(settingsFile));
        Require(upgradedVersion4.RootElement.GetProperty("schemaVersion").GetInt32() == 5,
            "The next explicit action safely upgrades version-four settings.");

        h.Runtime.Dispose();
        var version2Settings = new { revision = 8L, path = ptu, enabled = true, channel = "PTU", selection = "automatic" };
        var version2Integrity = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(new { owner, settings = version2Settings }, options)));
        File.WriteAllText(settingsFile, JsonSerializer.Serialize(
            new { schemaVersion = 2, owner, settings = version2Settings, integrity = version2Integrity }, options));
        h.Runtime = h.Create();
        var version2 = h.Call().Payload;
        Require(version2.GetProperty("channel").GetString() == "PTU" &&
            version2.GetProperty("channels").EnumerateArray().Select(item => item.GetString()).SequenceEqual(["LIVE", "PTU"]),
            "Version-two settings remain readable with the built-in version list.");
        var eptu = Path.Combine(h.Root, "StarCitizen", "EPTU", "Game.log");
        Directory.CreateDirectory(Path.GetDirectoryName(eptu)!);
        File.WriteAllText(eptu, Identity("Pilot_A"));
        AddVersion(eptu);
        using var version5 = JsonDocument.Parse(File.ReadAllText(settingsFile));
        Require(version5.RootElement.GetProperty("schemaVersion").GetInt32() == 5 &&
            version5.RootElement.GetProperty("settings").GetProperty("channels").GetString()!.Contains("EPTU"),
            "Selecting a version log safely upgrades version-two settings.");
        return Task.CompletedTask;
    }
}
