using System.Security.Cryptography;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static partial class LocalLogEvidenceOwnerTests
{
    private static readonly DateTimeOffset Start = new(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
    private static string Op() => Guid.NewGuid().ToString("N");

    internal static Task SignInScanFailures()
    {
        void Check(string contents, string expected, Action<Fixture>? prepare = null)
        {
            using var f = new Fixture { SetupComplete = false };
            f.Running(Start.AddMinutes(-1));
            File.WriteAllText(f.Log, contents);
            var source = f.Store.SelectSource(f.Store.Read().Revision, Op(), f.Log, "LIVE", () => true);
            prepare?.Invoke(f);
            Expect(expected, () => FirstUseBridgeDispatcher.ConfirmSignInEvidence(
                f.Owner, source.SelectedSourceKey!, default));
            Require(f.Store.Read().Profiles.Count == 0, "A scan failure never confirms a profile.");
        }
        Check("ordinary\n", "firstUse.log_no_identity");
        Check(Line(Start.AddMinutes(-2)) + Line(Start.AddMinutes(-3), "Other-Pilot", "200"),
            "firstUse.multiple_game_accounts");
        Check("unfinished", "firstUse.log_changing");
        Check("", "firstUse.log_too_large", f => f.Clock.TimestampStep = TimeSpan.TicksPerMinute);
        Check("", "firstUse.log_unreadable_scan", f => File.WriteAllBytes(f.Log, [0xff, 0x0a]));
        Check("ordinary\n", "firstUse.game_not_running", f => f.Process = new("notRunning"));
        Check("ordinary\n", "firstUse.game_process_unreadable", f => f.Process = new("unknown"));
        Check("ordinary\n", "firstUse.game_other_folder", f =>
            f.Process = new("running", f.NewLog("PTU"), Start, "fixture-game-session"));
        return Task.CompletedTask;
    }

    internal static Task SignInBlocked(string state, string expected, bool otherFolder = false)
    {
        using var f = new Fixture { SetupComplete = false };
        var source = f.Select().SourceKey!;
        f.Process = state == "running"
            ? new(state, otherFolder ? f.NewLog("PTU") : f.Log.ToUpperInvariant(), Start, "fixture-game-session")
            : new(state);
        Expect(expected, () => FirstUseBridgeDispatcher.ConfirmSignInEvidence(f.Owner, source, default));
        return Task.CompletedTask;
    }

    private static string Line(DateTimeOffset at, string handle = "Pilot-Example", string id = "100", bool precise = true) =>
        $"<{at.ToString(precise ? "yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'" : "yyyy-MM-dd'T'HH:mm:ss'Z'")}> nickname=\"{handle}\" playerGEID={id}\n";

    internal static void Run()
    {
        var cases = new (string Name, Action Test)[] {
            ("confirmHandle rejects distant equal-length identity rewrite", () => SessionInjectionConfirmHandle(false, rewrite: true).GetAwaiter().GetResult()),
            ("automatic confirmation rejects rewritten first identity line", () => IdentityLineRecheck("first")),
            ("automatic confirmation rejects rewritten candidate line", () => IdentityLineRecheck("candidate")),
            ("automatic confirmation rejects rewritten trusted gateway line", () => IdentityLineRecheck("gateway")),
            ("automatic confirmation rejects rewritten login line", () => IdentityLineRecheck("login")),
            ("automatic commit guard rejects rewritten first identity line", () => IdentityLineRecheck("first", duringCommit: true)),
            ("automatic commit guard rejects rewritten candidate line", () => IdentityLineRecheck("candidate", duringCommit: true)),
            ("automatic commit guard rejects rewritten trusted gateway line", () => IdentityLineRecheck("gateway", duringCommit: true)),
            ("automatic commit guard rejects rewritten login line", () => IdentityLineRecheck("login", duringCommit: true)),
            ("confirmation permits distant unrelated equal-length rewrite", () => IdentityLineRecheck("unrelated")),
            ("fresh submission reads only distinct evidence line bytes", () => IdentityLineRecheckBytes(false)),
            ("current submission reads only distinct evidence line bytes", () => IdentityLineRecheckBytes(true)),
            ("submission receipts preserve BOM and CRLF offsets", () => IdentityLineRecheckBytes(false, crlf: true)),
            ("submission reads shared identity and gateway receipt once", () => IdentityLineRecheckBytes(false, shared: true)),
            ("automatic confirmation requires trusted game identity events", TrustedIdentityCases),
            ("current identity predates folder selection", BeforeSelection),
            ("trusted identity appended after initial scan confirms without rescan", TrustedIdentityIncremental),
            ("automatic commit rechecks appended login identity", TrustedIdentityCommit),
            ("confirmHandle accepts non-whitelisted current evidence", () => ConfirmHandle(5, untrustedCurrent: true).GetAwaiter().GetResult()),
            ("session summary parses only appended bytes across five reads", SessionCacheIncremental),
            ("current session summary parses only appended bytes", () => SessionCacheIncrementalCore(true)),
            ("session summary rejects third-read injection without rescan", SessionCacheInjection),
            ("session summary resets on file rotation", () => SessionCacheReset("rotation")),
            ("session summary resets on process restart", () => SessionCacheReset("restart")),
            ("session summary resets on baseline change", () => SessionCacheReset("baseline")),
            ("session summary rejects prefix rewrite then rescans", () => SessionCacheChanged(false)),
            ("session summary rejects truncation then rescans", () => SessionCacheChanged(true)),
            ("session summary preserves partial UTF-8 and split CRLF boundaries", SessionCachePartial),
            ("session summary retains invalid and quit markers", SessionCacheMarkers),
            ("session summary follows append during final process check", SessionCacheReread),
            ("session first identity rejects later chat injection", () => SessionIdentity("different")),
            ("session first identity includes records before persisted cursor", () => SessionIdentity("incremental")),
            ("session first identity permits identical chat identity", () => SessionIdentity("same")),
            ("session first identity rejects invalid first marker", () => SessionIdentity("invalidFirst")),
            ("session first identity ignores injection before process start", () => SessionIdentity("old")),
            ("sole injected identity is rejected for automatic confirmation", () => SessionIdentity("sole")),
            ("session first identity rejects later duplicate markers", () => SessionIdentity("invalidAfter")),
            ("session first identity rejects later control characters", () => SessionIdentity("control")),
            ("session first identity compares numeric id as well as handle", () => SessionIdentity("idOnly")),
            ("session first identity compares handles without case", () => SessionIdentity("case")),
            ("session first identity includes invalid markers before cursor", () => SessionIdentity("invalidPrefix")),
            ("confirmHandle commit guard rejects appended chat injection", () => SessionInjectionConfirmHandle(false).GetAwaiter().GetResult()),
            ("confirmHandle commit guard includes identity before cursor", () => SessionInjectionConfirmHandle(true).GetAwaiter().GetResult()),
            ("auto confirms first fresh session through the commit guard", AutoFirst),
            ("auto evidence uses the persisted fresh tail cursor", AutoBaselineCursor),
            ("auto accepts a previously confirmed handle without adding a profile", AutoKnown),
            ("auto rejects changed handle without a store write", AutoChanged),
            ("auto rejects historical evidence and incomplete setup", AutoRefusals),
            ("auto revalidates a rewrite between refresh and confirm", AutoRewrite),
            ("auto uses dispatcher command gate and shared finish operation", () => AutoDispatcher(false).GetAwaiter().GetResult()),
            ("auto shared finish applies deferred statistics consent", () => AutoDispatcher(true).GetAwaiter().GetResult()),
            ("sticky source gate, reopen and atomic explicit confirmation", Sticky),
            ("oversized log history permits checked Game.log while the game is closed", OversizedHistory),
            ("source/version separation and no automatic profile merge", Sources),
            ("live identity precedence and confirmed association after game exit", CurrentAndExit),
            ("pending confirmation rechecks source, session, content and context", Confirmation),
            ("history commit rejects identity appended during recheck", HistoryAppendDuringConfirm),
            ("confirmHandle accepts unchanged history after 11 seconds", () => ConfirmHandle(11).GetAwaiter().GetResult()),
            ("confirmHandle rejects changed history after 11 seconds", () => ConfirmHandle(11, changed: true).GetAwaiter().GetResult()),
            ("confirmHandle accepts history within 10 seconds through the bridge", () => ConfirmHandle(5).GetAwaiter().GetResult()),
            ("confirmHandle rejects an arbitrary evidence key", () => ConfirmHandle(11, arbitraryKey: true).GetAwaiter().GetResult()),
            ("fresh byte/session boundary, timestamps and complete records", FreshRecords),
            ("rotation, truncation and process replacement", FileGenerations),
            ("missing file and strict persisted source/baseline document", Persistence),
            ("cancellation, bounds, unsafe nodes and cooperative deadline", Failures)
        };
        foreach (var test in cases) { test.Test(); Console.WriteLine("PASS first-use evidence owner: " + test.Name); }
    }

    private static void HistoryAppendDuringConfirm()
    {
        // The store calls Check repeatedly. Measure the final check on an identical clean commit
        // so an earlier injection cannot be caught by a later scan even on the old implementation.
        using var control = new Fixture();
        File.WriteAllText(control.Log, GatewayLine(Start.AddMinutes(-1)));
        var original = control.Select();
        var remaining = 0;
        control.Owner.Confirm(original.SourceKey!, original.EvidenceKey!, () => { remaining++; return true; });
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1)));
        var confirming = false;
        var appended = false;
        var owner = new LocalLogEvidenceOwner(f.Store, () => f.Process, f.Clock, afterHistoryVerification: () =>
        {
            if (!confirming || appended || --remaining != 0) return;
            File.AppendAllText(f.Log, GatewayLine(Start, "Other-Pilot", "200"));
            appended = true;
        });
        var candidate = owner.Select(f.Store.Read().Revision, f.Log, "LIVE");
        Require(candidate.Origin == "history", "Confirmation must use the historical scan.");
        var revision = f.Store.Read().Revision;
        confirming = true;
        Expect("firstUse.context_changed", () => owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
        var saved = f.Store.Read();
        Require(appended && saved.Revision == revision && saved.Profiles.Count == 0,
            "The commit guard must reject late identity evidence before saving a profile.");
    }

    private static void AutoFirst()
    {
        using var f = new Fixture();
        f.Select(); f.Running(Start); File.AppendAllText(f.Log, GatewayLine(Start));
        var result = f.Owner.TryAutoConfirm(f.Store.Read().SelectedSourceKey!);
        Require(result == (true, null) && f.Store.Read().Profiles.Count == 1 && f.Refresh().IdentityConfirmed,
            "A new session can confirm its first profile through ordinary confirmation.");
    }

    private static void AutoKnown()
    {
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1)));
        var old = f.Select(); f.Owner.Confirm(old.SourceKey!, old.EvidenceKey!);
        var snapshot = f.Store.Read();
        f.Store.InvalidateSourceIdentity(snapshot.Revision, Op(), old.SourceKey!, () => true);
        f.Running(Start); File.WriteAllText(f.Log, GatewayLine(Start, "pilot-example"));
        Require(f.Owner.TryAutoConfirm(old.SourceKey!) == (true, null) && f.Store.Read().Profiles.Count == 1,
            "A case-insensitive known identity reuses its existing profile.");
    }

    private static void AutoBaselineCursor()
    {
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1)) + GatewayLine(Start.AddMinutes(-1), "Other-Pilot", "200"));
        var source = f.Select();
        Require(source.RequiresFreshEvidence && f.Store.Read().Sources.Single().Baseline!.Cursor > 0,
            "Conflicting preselection records establish a nonempty baseline cursor.");
        f.Running(Start); File.AppendAllText(f.Log, GatewayLine(Start));
        Require(f.Owner.TryAutoConfirm(source.SourceKey!) == (true, null),
            "Only the fresh tail participates in identity discovery; old conflicting records cannot be replayed.");
    }

    private static void AutoChanged()
    {
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1)));
        var old = f.Select(); f.Owner.Confirm(old.SourceKey!, old.EvidenceKey!);
        var snapshot = f.Store.Read();
        f.Store.InvalidateSourceIdentity(snapshot.Revision, Op(), old.SourceKey!, () => true);
        f.Running(Start); File.WriteAllText(f.Log, GatewayLine(Start, "Other-Pilot", "200"));
        var bytes = File.ReadAllBytes(f.StatePath);
        Require(f.Owner.TryAutoConfirm(old.SourceKey!) == (false, "handleChanged") &&
            bytes.SequenceEqual(File.ReadAllBytes(f.StatePath)), "An unfamiliar identity requires explicit review without a write.");
    }

    private static void AutoRefusals()
    {
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1)));
        var history = f.Select(); f.Running(Start);
        var bytes = File.ReadAllBytes(f.StatePath);
        Require(f.Owner.TryAutoConfirm(history.SourceKey!) == (false, "notFresh") &&
            bytes.SequenceEqual(File.ReadAllBytes(f.StatePath)), "Old log content cannot auto confirm during a new process.");
        f.SetupComplete = false;
        using var locked = File.Open(f.Log, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
        Require(f.Owner.TryAutoConfirm(history.SourceKey!) == (false, "setupIncomplete"),
            "Guide-in-progress refuses before touching the log.");
        f.SetupComplete = true; f.Process = new("notRunning");
        Require(f.Owner.TryAutoConfirm(history.SourceKey!) == (false, "notRunning"), "No game means no log read.");
        var snapshot = f.Store.Read(); f.Store.SetListening(snapshot.Revision, Op(), history.SourceKey!, false, () => true);
        Require(f.Owner.TryAutoConfirm(history.SourceKey!) == (false, "listeningOff"), "Stopped listening refuses before IO.");
    }

    private static void AutoRewrite()
    {
        using var f = new Fixture();
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1))); var source = f.Select();
        f.Running(Start); File.WriteAllText(f.Log, GatewayLine(Start));
        var bytes = File.ReadAllBytes(f.StatePath);
        var result = f.Owner.TryAutoConfirm(source.SourceKey!, confirm: (key, evidence) =>
        {
            File.WriteAllText(f.Log, GatewayLine(Start, "Other-Pilot", "200"));
            f.Owner.Confirm(key, evidence);
        });
        Require(result == (false, "notFresh") && bytes.SequenceEqual(File.ReadAllBytes(f.StatePath)),
            "The existing Check must reject content replaced after Refresh.");
    }

    private static async Task AutoDispatcher(bool deferredStatistics)
    {
        using var f = new Fixture();
        if (deferredStatistics)
        {
            var deferred = f.Store.DeferLog(0, Op(), () => true);
            f.Store.SetDeferredStatistics(deferred.Revision, Op(), true, () => true);
        }
        File.WriteAllText(f.Log, GatewayLine(Start.AddMinutes(-1))); var selected = f.Select();
        var device = Path.Combine(f.Root, "device");
        var modes = new FirstUseModeStore(device);
        var pending = modes.Save(0, Op(), "localPending", () => true);
        modes.Save(pending.Revision, Op(), "local", () => true);
        using var runtime = await AccountBridgeRuntime.CreateWithFirstUseModeAsync(device,
            _ => throw new InvalidOperationException("Automatic local setup cannot construct an online owner."),
            localGameProbe: () => f.Process);
        using var settings = new LocalDeviceSetupReaderTests.Fixture();
        runtime.ConfigureFirstUseDeviceSetup(settings.Application, settings.Overlay, settings.Notifications, settings.Reminder);
        await using var native = new NativeAccountRuntimeBinding(runtime);
        using var guide = new FirstUseBridgeDispatcher(device, runtime, native,
            new FirstUseStartupReader(device, () => new("fresh", "0.7.4")), new NoPicker(),
            _ => throw new InvalidOperationException("Automatic setup cannot configure an account."), () => "en");
        const BindingFlags hidden = BindingFlags.Instance | BindingFlags.NonPublic;
        typeof(FirstUseBridgeDispatcher).GetField("_evidence", hidden)!.SetValue(guide, f.Owner);
        var method = typeof(FirstUseBridgeDispatcher).GetMethod("TryAutoConfirm", hidden)!;
        (bool Confirmed, string? BlockedReason) Attempt() =>
            ((bool, string?))method.Invoke(guide, [selected.SourceKey!, CancellationToken.None])!;
        f.Running(Start); File.WriteAllText(f.Log, GatewayLine(Start));
        Require(Attempt() == (false, "setupIncomplete"), "The real dispatcher refuses during onboarding.");
        new FirstUseCompletionStore(device).Save(null, Op(), "local", null, selected.SourceKey, () => true, setupOnly: true);
        var gate = (SemaphoreSlim)typeof(FirstUseBridgeDispatcher).GetField("_gate", hidden)!.GetValue(guide)!;
        var before = File.ReadAllBytes(f.StatePath);
        gate.Wait();
        try
        {
            Require(Attempt() == (false, "busy") && before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
                "An automatic attempt never waits behind a user command or changes storage while busy.");
        }
        finally { gate.Release(); }

        // Pause the actual automatic command while it owns the dispatcher gate.
        // A simultaneous ordinary confirmHandle request must lose before any write.
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        f.Context = () =>
        {
            entered.Set();
            if (!release.Wait(FirstUseTestWait.Bound)) throw new InvalidOperationException("Timed out waiting for synthetic command race.");
            return true;
        };
        var automatic = Task.Run(Attempt);
        try
        {
            Require(entered.Wait(FirstUseTestWait.Bound), "Automatic command reached its owned evidence gate.");
            var manual = (await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.execute", Op(),
                runtime.FirstUseMode!.ControlGeneration, new { schemaVersion = 1, action = "confirmHandle",
                    expectedStateKey = Op(), checkpoint = new { step = "identity", mode = "local",
                        sourceKey = selected.SourceKey, evidenceKey = Op() } }))).Response;
            Require(manual.Status == "error" && manual.Error?.Code == "firstUse.operation_in_progress",
                "The overlapping manual command receives the explicit busy response.");
        }
        finally { release.Set(); await automatic.WaitAsync(FirstUseTestWait.Bound); }
        Require(await automatic.WaitAsync(FirstUseTestWait.Bound) == (true, null), "Automatic shared completion succeeds.");
        var saved = f.Store.Read();
        Require(saved.Profiles.Count == 1 && saved.Sources.Single().ListeningEnabled == true && !saved.LogSetupPending &&
            saved.DeferredStatisticsAllowed is null,
            "One confirmation and the shared FinishLogSetup persist the ordinary listening state.");
        if (deferredStatistics)
            Require(new LocalGameplayTimeStore(device).Read(saved.ActiveProfileId!).Consent == GameplayRecordingConsent.Allowed,
                "Shared completion transfers the deferred allow to the ordinary profile consent store.");
    }

    private static void BeforeSelection()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-2));
        File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)));
        var selected = f.Select();
        var refreshed = f.Refresh();
        foreach (var value in new[] { selected, refreshed })
            Require(value is { State: "candidate", Origin: "current", Handle: "Pilot-Example",
                RequiresFreshEvidence: false, ScopeChecked: false },
                "An already running session is read from the start before a fresh-evidence gate exists.");
    }

    private static void OversizedHistory()
    {
        using var f = new Fixture();
        var backups = Directory.CreateDirectory(Path.Combine(Path.GetDirectoryName(f.Log)!, "logbackups"));
        for (var i = 0; i < 513; i++)
            File.WriteAllText(Path.Combine(backups.FullName, $"archive-{i}.log"), Line(Start.AddMinutes(-2), "Archive-Pilot", "200"));

        Require(f.Select() is { State: "limit", Handle: null, RequiresFreshEvidence: false },
            "Archives alone cannot establish an identity when their scope is over limit.");
        File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)) + Line(Start, "Other-Pilot", "300"));
        Require(f.Refresh() is { State: "conflict", Handle: null, RequiresFreshEvidence: false },
            "Two identities in the selected file must not result in a candidate.");
        File.WriteAllBytes(f.Log, [.. Encoding.UTF8.GetBytes(Line(Start.AddMinutes(-1))), .. "nickname="u8, 0xFF, (byte)'\n']);
        Require(f.Refresh() is { State: "conflict", Handle: null, RequiresFreshEvidence: false },
            "A damaged line with an identity marker still blocks confirmation.");
        File.WriteAllBytes(f.Log, [.. Encoding.UTF8.GetBytes(Line(Start.AddMinutes(-1))), 0xFF, (byte)'\n']);
        var candidate = f.Refresh();
        Require(candidate is { State: "candidate", Origin: "history", Handle: "Pilot-Example", RequiresFreshEvidence: false },
            "A complete selected Game.log can advance offline setup with the game closed.");
        File.AppendAllText(f.Log, Line(Start));
        Expect("firstUse.context_changed", () => f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
        candidate = f.Refresh();
        f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
        Require(f.Owner.Current is { IdentityConfirmed: true } && Directory.GetFiles(backups.FullName).Length == 513,
            "Explicit confirmation must preserve the archive files.");
    }

    private static void Sticky()
    {
        using var f = new Fixture();
        var missing = f.Select();
        Require(missing is { State: "missing", RequiresFreshEvidence: true, Handle: null }, "Complete absence establishes a durable gate.");
        var before = f.Store.Read();
        var baseline = before.Sources.Single().Baseline!;
        Require(baseline.FileIdentity?.Length == 48 && baseline.PrefixHash?.Length == 64, "Real 128-bit file identity and prefix receipt are captured.");
        f.Backup(Line(Start.AddMinutes(-1)));
        f.Reopen();
        Require(f.Owner.Current is { State: "checking", RequiresFreshEvidence: true }, "Reopening cannot clear the gate or imply a scan.");
        var bytes = File.ReadAllBytes(f.StatePath);
        _ = f.Owner.Current;
        Require(bytes.SequenceEqual(File.ReadAllBytes(f.StatePath)), "Passive reads do not alter state.");
        f.Owner.Invalidate(); // Mode/login/Host epoch changes revoke only memory authority.
        Require(f.Refresh() is { RequiresFreshEvidence: true, Handle: null }, "A newly found old archive cannot clear the gate.");
        f.Store.SaveProgress(before.Revision, Op(), new("identity", "online", missing.SourceKey, null, null), () => true);
        Require(f.Store.Read().Sources.Single().Baseline == baseline, "UI/mode progress cannot move or clear the baseline.");
        var snapshot = f.Store.Read();
        Expect("firstUse.evidence_required", () => f.Store.ConfirmIdentity(snapshot.Revision, Op(),
            new(missing.SourceKey!, Op(), "Pilot-Example", Start.AddMinutes(-1), "history", true, false), () => true));
        f.Running(Start.AddMinutes(-1));
        f.Clock.Now = Start.AddMilliseconds(600);
        File.AppendAllText(f.Log, Line(Start, precise: false));
        var candidate = f.Refresh();
        Require(candidate is { State: "candidate", Origin: "freshSession", RequiresFreshEvidence: false, IdentityConfirmed: false },
            "A real newly completed record in an already-running game can fulfill the pending evidence requirement.");
        Require(f.Store.Read().Sources.Single().NeedsFreshGameEvidence, "Preview cannot clear the persisted gate.");
        var confirmed = f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
        snapshot = f.Store.Read();
        Require(confirmed.IdentityConfirmed && snapshot.Profiles.Count == 1 && snapshot.ActiveProfileId is not null &&
            snapshot.Sources.Single() is { NeedsFreshGameEvidence: false, Baseline: null, ConfirmedOrigin: "freshSession" },
            "Gate clearance, profile association and activation commit together after confirmation.");
        f.Process = new("notRunning"); f.Reopen();
        Require(f.Refresh() is { State: "candidate", Origin: "confirmedLocal", IdentityConfirmed: true },
            "Game exit does not destroy an already confirmed local association.");
    }

    private static void Sources()
    {
        using var f = new Fixture();
        var live = f.Select();
        var baseline = f.Store.Read().Sources.Single().Baseline;
        var ptu = f.NewLog("PTU");
        File.WriteAllText(ptu, Line(Start.AddMinutes(-1), "Other-Pilot", "200"));
        var candidate = f.Select(ptu, "PTU");
        f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
        var ptuProfile = f.Store.Read().ActiveProfileId;
        var reselected = f.Select();
        Require(reselected.SourceKey == live.SourceKey && reselected.RequiresFreshEvidence &&
            f.Store.Read().ActiveProfileId is null && f.Store.Read().Sources.Single(s => s.SourceKey == live.SourceKey).Baseline == baseline,
            "Switching back restores its exact gate and does not activate the other version's profile.");
        f.Running(Start.AddSeconds(-10)); f.Clock.Now = Start.AddSeconds(1);
        File.AppendAllText(f.Log, Line(f.Clock.Now));
        candidate = f.Refresh(); f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
        var liveProfile = f.Store.Read().ActiveProfileId;
        Require(liveProfile != ptuProfile && f.Store.Read().Profiles.Count == 2, "Different Handles retain independent IDs, never merge.");
        f.Process = new("notRunning");
        candidate = f.Select(ptu, "PTU");
        Require(candidate is { Origin: "confirmedLocal", IdentityConfirmed: false } && f.Store.Read().ActiveProfileId is null,
            "Even a remembered source requires explicit reactivation after a source switch.");
        f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!);
        Require(f.Store.Read().ActiveProfileId == ptuProfile && f.Store.Read().Profiles.Count == 2, "Explicit confirmation reuses only that Handle's profile.");
        var secondInstall = f.NewLog("LIVE", "second-install");
        Require(f.Select(secondInstall).RequiresFreshEvidence && f.Store.Read().Sources.Count == 3,
            "A second installation is its own source even when the version label matches.");
        var s = f.Store.Read();
        Expect("firstUse.source_changed", () => f.Store.ConfirmIdentity(s.Revision, Op(),
            new(live.SourceKey!, Op(), "Pilot-Example", Start, "current", false, false), () => true));
    }

    private static void CurrentAndExit()
    {
        using var f = new Fixture();
        f.Backup(Line(Start.AddMinutes(-2), "Other-Pilot", "200"));
        File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)));
        f.Running(Start.AddMinutes(-1));
        var current = f.Select();
        Require(current is { State: "candidate", Origin: "current", ScopeChecked: false }, "Verified current-game identity precedes conflicting history.");
        f.Owner.Confirm(current.SourceKey!, current.EvidenceKey!);
        var oldProfile = f.Store.Read().ActiveProfileId;
        f.Process = new("notRunning");
        var stored = f.Refresh();
        Require(stored is { Origin: "confirmedLocal", IdentityConfirmed: true } && stored.ObservedAt == Start.AddMinutes(-1),
            "Confirmed receipt preserves its original log time and never claims current live evidence.");
        f.Running(Start); File.WriteAllText(f.Log, Line(Start, "Other-Pilot", "200"));
        Expect("firstUse.context_changed", () => f.Owner.Confirm(stored.SourceKey!, stored.EvidenceKey!));
        Require(f.Store.Read().ActiveProfileId == oldProfile, "A stale receipt cannot activate a different Handle.");
        current = f.Refresh();
        Require(current is { Handle: "Other-Pilot", IdentityConfirmed: false } && f.Store.Read().ActiveProfileId is null &&
            f.Store.Read().Profiles.Count == 1, "Detecting a different Handle pauses the old association without deleting its profile.");
        f.Owner.Confirm(current.SourceKey!, current.EvidenceKey!);
        Require(f.Store.Read().Profiles.Count == 2 && f.Store.Read().ActiveProfileId != oldProfile, "Only explicit confirmation activates the second profile.");
    }

    private static void Confirmation()
    {
        using (var f = new Fixture())
        {
            File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)));
            var candidate = f.Select();
            f.Backup(Line(Start.AddMinutes(-2), "Other-Pilot", "200"));
            var bytes = File.ReadAllBytes(f.StatePath);
            Expect("firstUse.context_changed", () => f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
            Require(bytes.SequenceEqual(File.ReadAllBytes(f.StatePath)), "Changed history is rejected at the actual commit guard.");
        }
        using (var f = new Fixture())
        {
            f.Select(); f.Running(Start); f.Clock.Now = Start.AddSeconds(1);
            File.AppendAllText(f.Log, Line(f.Clock.Now)); var candidate = f.Refresh();
            f.Process = new("notRunning");
            Expect("firstUse.context_changed", () => f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
            Require(f.Store.Read().Sources.Single().NeedsFreshGameEvidence && f.Store.Read().Profiles.Count == 0,
                "Ending an unconfirmed session cannot clear the gate.");
        }
        using (var f = new Fixture())
        {
            File.WriteAllText(f.Log, Line(Start.AddMinutes(-1))); var candidate = f.Select();
            f.Clock.Now = Start.AddSeconds(11);
            Expect("firstUse.evidence_required", () => f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
            f.Clock.Now = Start.AddTicks(-1);
            Require(f.Owner.Current.State == "checking", "Clock rollback expires cached authority too.");
        }
        using (var f = new Fixture())
        {
            File.WriteAllText(f.Log, Line(Start.AddMinutes(-1))); var candidate = f.Select();
            var original = File.ReadAllBytes(f.StatePath);
            var checks = 0;
            f.Context = () => ++checks < 3;
            Expect("firstUse.context_changed", () => f.Owner.Confirm(candidate.SourceKey!, candidate.EvidenceKey!));
            Require(original.SequenceEqual(File.ReadAllBytes(f.StatePath)) && !Directory.EnumerateFiles(Path.GetDirectoryName(f.StatePath)!, "*.tmp").Any(),
                "Losing Host generation during confirmation preserves state and cleans only its own temporary file.");
        }
    }

    private sealed class NoPicker : IFirstUseLogPicker
    {
        public Task<string?> PickAsync(string locale, CancellationToken token) => Task.FromResult<string?>(null);
    }

    private static async Task ConfirmHandle(int seconds, bool changed = false, bool arbitraryKey = false, bool untrustedCurrent = false)
    {
        using var f = new Fixture();
        LocalLogEvidenceObservation candidate;
        if (untrustedCurrent)
        {
            var selected = f.Select();
            f.Running(Start.AddMinutes(-1));
            File.AppendAllText(f.Log, Line(Start).Replace("> nickname", "> [Notice] nickname"));
            Require(f.Owner.TryAutoConfirm(selected.SourceKey!) == (false, "confirmRequired"),
                "A general current identity requests manual confirmation.");
            candidate = f.Refresh();
        }
        else
        {
            File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)));
            candidate = f.Select();
        }
        Require(candidate is { State: "candidate", IdentityConfirmed: false, EvidenceKey: not null } &&
            candidate.Origin == (untrustedCurrent ? "freshSession" : "history"),
            "An unconfirmed candidate issues the evidence key shown to the user.");
        var device = Path.Combine(f.Root, "device");
        var modes = new FirstUseModeStore(device);
        var pending = modes.Save(0, Op(), "localPending", () => true);
        modes.Save(pending.Revision, Op(), "local", () => true);
        using var runtime = await AccountBridgeRuntime.CreateWithFirstUseModeAsync(device,
            _ => throw new InvalidOperationException("Local confirmation must not construct an online owner."),
            localGameProbe: () => f.Process);
        using var settings = new LocalDeviceSetupReaderTests.Fixture();
        runtime.ConfigureFirstUseDeviceSetup(settings.Application, settings.Overlay, settings.Notifications, settings.Reminder);
        await using var native = new NativeAccountRuntimeBinding(runtime);
        using var guide = new FirstUseBridgeDispatcher(device, runtime, native,
            new FirstUseStartupReader(device, () => new("fresh", "0.7.4")), new NoPicker(),
            _ => throw new InvalidOperationException("Local confirmation must not configure an online account."), () => "en");
        const BindingFlags hidden = BindingFlags.Instance | BindingFlags.NonPublic;
        // Inject only the existing owner to control its clock/probe without adding
        // a production seam or weakening Confirm's real file revalidation.
        typeof(FirstUseBridgeDispatcher).GetField("_evidence", hidden)!.SetValue(guide, f.Owner);
        var read = (await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.read", Op(),
            runtime.FirstUseMode!.ControlGeneration, new { schemaVersion = 1 }))).Response;
        Require(read.Status == "ok" && read.Payload.GetProperty("facts").GetProperty("evidenceKey").GetString() == candidate.EvidenceKey,
            "The bridge exposes this unconfirmed candidate without signing in.");
        var capture = (Task)typeof(FirstUseBridgeDispatcher).GetMethod("Capture", hidden)!.Invoke(guide, [CancellationToken.None])!;
        await capture;
        var view = capture.GetType().GetProperty("Result")!.GetValue(capture)!;
        var checkpoint = new Dictionary<string, object?> {
            ["step"] = "identity", ["mode"] = "local", ["sourceKey"] = candidate.SourceKey,
            ["evidenceKey"] = arbitraryKey ? Op() : candidate.EvidenceKey
        };
        var before = File.ReadAllBytes(f.StatePath);
        f.Clock.Now = Start.AddSeconds(seconds);
        if (changed) File.WriteAllText(f.Log, Line(Start.AddMinutes(-1), "Other-Pilot", "200"));
        if (seconds > 10)
            Require(f.Owner.Current is { State: "checking", EvidenceKey: null }, "The action starts with expired cached authority.");
        if (seconds <= 10)
        {
            var result = await guide.DispatchAsync(BridgeEnvelope.Request("onboarding.execute", Op(),
                runtime.FirstUseMode.ControlGeneration, new { schemaVersion = 1, action = "confirmHandle", checkpoint,
                    expectedStateKey = read.Payload.GetProperty("stateKey").GetString() }));
            Require(result.Response.Status == "ok", "The original unexpired full bridge request still succeeds.");
        }
        else
        {
            // Isolate the actual dispatcher action: the full wire entry also has
            // fingerprint/checkpoint guards, which may reject an expired view
            // before this action runs. This is not end-to-end timeout acceptance.
            var action = (Task<bool?>)typeof(FirstUseBridgeDispatcher).GetMethod("Execute", hidden)!
                .Invoke(guide, ["confirmHandle", checkpoint, view, CancellationToken.None, null])!;
            try
            {
                await action;
                Require(!changed && !arbitraryKey, "Changed or unrelated evidence must be rejected.");
            }
            catch (LocalFirstUseException error) when ((changed || arbitraryKey) && error.Code == "firstUse.evidence_required") { }
        }
        var saved = f.Store.Read();
        if (changed || arbitraryKey)
            Require(saved.Profiles.Count == 0 && saved.ActiveProfileId is null && before.SequenceEqual(File.ReadAllBytes(f.StatePath)),
                "Rejected confirmation neither writes a profile nor changes local state.");
        else
            Require(saved.Profiles.Count == 1 && saved.ActiveProfileId is not null && f.Refresh().IdentityConfirmed,
                "Explicit confirmation persists and activates the profile, including after cache expiry.");
    }

    private static void FreshRecords()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1));
        File.WriteAllText(f.Log, "ordinary\n"); var baseline = f.Reader.Capture(f.Log, "LIVE");
        foreach (var process in new[] { new GameProcessSession("notRunning"), new("unknown"),
            new("running", Path.Combine(f.Root, "RSI Launcher.exe"), Start, "launcher"),
            new("running", f.Log, Start.AddSeconds(2), "future-session") })
        {
            f.Process = process;
            Require(f.Reader.Read(f.Log, "LIVE", baseline).State is "notRunning" or "processUnknown", "Launcher/unknown/foreign/future processes are not game evidence.");
        }
        f.Running(Start.AddMinutes(-1)); f.Clock.Now = Start.AddSeconds(1);
        File.AppendAllText(f.Log, Line(Start.AddMinutes(-2)));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "waiting", "Replayed old timestamps do not fulfill fresh evidence.");
        File.AppendAllText(f.Log, Line(f.Clock.Now));
        var evidence = f.Reader.Read(f.Log, "LIVE", baseline);
        Require(evidence.State == "candidate", "New complete identity is accepted.");
        File.AppendAllText(f.Log, "ordinary heartbeat\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).EvidenceStamp == evidence.EvidenceStamp,
            "Ordinary passive log appends do not churn semantic evidence.");
        File.AppendAllText(f.Log, "unfinished");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "incomplete", "An incomplete tail cannot borrow the earlier candidate.");
        File.AppendAllText(f.Log, "\n" + Line(f.Clock.Now, id: "200"));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "conflict", "Different numeric identities cannot be collapsed by Handle.");
        File.WriteAllText(f.Log, Line(f.Clock.Now).TrimEnd()); baseline = f.Reader.Capture(f.Log, "LIVE");
        File.AppendAllText(f.Log, "\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "waiting", "Completing a pre-baseline partial identity is not a new record.");
        File.AppendAllText(f.Log, Line(f.Clock.Now));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "A subsequent genuine full record may fulfill the gate.");
        File.AppendAllText(f.Log, "\uFEFF" + Line(f.Clock.Now));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "conflict", "Mid-file BOM cannot impersonate a canonical line prefix.");
        f.Clock.Now = Start.AddTicks(-1);
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "clockChanged", "Persisted capture time cannot be bypassed by a rolled-back clock.");
    }

    private static void FileGenerations()
    {
        using var f = new Fixture();
        f.Running(Start.AddMinutes(-1)); File.WriteAllText(f.Log, "ordinary baseline\n");
        var baseline = f.Reader.Capture(f.Log, "LIVE"); var write = File.GetLastWriteTimeUtc(f.Log);
        File.WriteAllText(f.Log, "changed! baseline\n"); File.SetLastWriteTimeUtc(f.Log, write);
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "changed", "Same-length prefix rewriting is caught despite restored metadata.");
        File.WriteAllText(f.Log, "");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "changed", "Same-file truncation cannot reuse an old cursor.");
        File.Move(f.Log, f.Log + ".fixture-old"); f.Clock.Now = Start.AddSeconds(1);
        File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "waiting", "A replacement file alone is not fresh game evidence.");
        File.AppendAllText(f.Log, Line(f.Clock.Now));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "New process-matched evidence in the replacement is accepted.");
        File.WriteAllText(f.Log, Line(Start.AddMinutes(-1)) +
            "<2026-01-01T11:59:00Z> nickname=\"Old-Pilot\" playerGEID=broken\n" +
            "<2026-01-01T11:59:00Z> <SystemQuit> CSystem::Quit\n");
        baseline = f.Reader.Capture(f.Log, "LIVE");
        f.Clock.Now = Start.AddSeconds(2); f.Running(f.Clock.Now, "fixture-second-session");
        File.AppendAllText(f.Log, Line(f.Clock.Now));
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "candidate", "New process session ignores old quit/identity records even when the file ID is unchanged.");
        File.AppendAllText(f.Log, "<2026-01-01T12:00:02Z> nickname=\"Pilot-Example\" playerGEID=broken\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "conflict", "Damaged identity in this session cannot be hidden by an earlier valid record.");
        File.WriteAllText(f.Log, Line(f.Clock.Now));
        File.AppendAllText(f.Log, "<2026-01-01T12:00:02Z> <SystemQuit> CSystem::Quit\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "waiting", "A quit in this new session blocks resurrection of its candidate.");

        using var owner = new Fixture(); File.WriteAllText(owner.Log, "baseline row\n"); owner.Select();
        var saved = owner.Store.Read(); var old = saved.Sources.Single().Baseline!;
        Expect("firstUse.evidence_required", () => owner.Store.RequireFreshGameEvidence(saved.Revision, Op(), saved.SelectedSourceKey!,
            old with { Cursor = 0 }, () => true));
        owner.Running(Start.AddMinutes(-1)); File.WriteAllText(owner.Log, "new baseline\n");
        Require(owner.Refresh() is { State: "waiting", RequiresFreshEvidence: true }, "Changed source is rebased conservatively, not marked complete.");
        owner.Clock.Now = Start.AddSeconds(1); File.AppendAllText(owner.Log, Line(owner.Clock.Now));
        Require(owner.Refresh().State == "candidate", "Only the subsequent record fulfills the replacement baseline.");
    }

    private static void Persistence()
    {
        using var f = new Fixture(); File.Delete(f.Log);
        var absent = f.Select();
        Require(absent.RequiresFreshEvidence && f.Store.Read().Sources.Single().Baseline is { FileIdentity: null, Cursor: 0 },
            "A selected existing installation may not yet contain Game.log.");
        f.Running(Start); f.Clock.Now = Start.AddSeconds(1); File.WriteAllText(f.Log, Line(f.Clock.Now));
        Require(f.Refresh().State == "candidate", "First log creation still needs a real matching game process and complete identity record.");
        var saved = f.Store.Read(); var original = File.ReadAllBytes(f.StatePath);
        var document = new JsonObject { ["schemaVersion"] = 3, ["value"] = JsonSerializer.SerializeToNode(saved, new JsonSerializerOptions(JsonSerializerDefaults.Web)) };
        var edits = new Action<JsonObject>[] {
            d => d["schemaVersion"] = 1,
            d => d["schemaVersion"] = 2,
            d => d["value"]!.AsObject().Remove("sources"),
            d => d["value"]!.AsObject().Remove("selectedSourceKey"),
            d => d["value"]!["selectedSourceKey"] = Op(),
            d => d["value"]!["sources"]![0]!["baseline"]!.AsObject().Remove("cursor"),
            d => d["value"]!["sources"]![0]!["baseline"]!["cursor"] = -1,
            d => d["value"]!["sources"]![0]!["baseline"]!["fileIdentity"] = "short",
            d => d["value"]!["sources"]![0]!["needsFreshGameEvidence"] = false,
            d => d["value"]!["sources"]![0]!.AsObject().Remove("listeningEnabled"),
            d => d["value"]!["sources"]![0]!["listeningEnabled"] = "true",
            d => d["value"]!["sources"]![0]!["logPath"] = f.Log + ":alternate"
        };
        foreach (var edit in edits)
        {
            var malformed = document.DeepClone().AsObject(); edit(malformed);
            Protect(f.StatePath, malformed.ToJsonString());
            Expect("firstUse.read_failed", () => f.Store.Read());
            var corrupted = File.ReadAllBytes(f.StatePath);
            Expect("firstUse.read_failed", () => f.Store.SaveProgress(saved.Revision, Op(), new("mode", "local", null, null, null), () => true));
            Require(corrupted.SequenceEqual(File.ReadAllBytes(f.StatePath)), "Malformed/draft documents are not reset or implicitly migrated.");
            File.WriteAllBytes(f.StatePath, original);
        }
        var raw = Encoding.UTF8.GetString(original);
        Require(!raw.Contains(f.Log) && !raw.Contains("fixture-game-session"), "Source paths and process metadata stay encrypted and never use Handle filenames.");
    }

    private static void Failures()
    {
        using var f = new Fixture(); f.Running(Start); var baseline = f.Reader.Capture(f.Log, "LIVE");
        using var cancel = new CancellationTokenSource(); cancel.Cancel();
        Require(f.Reader.Read(f.Log, "LIVE", baseline, cancel.Token).State == "cancelled", "Cancellation never supplies identity.");
        File.WriteAllBytes(f.Log, [0xff, 0xfe, 0x0a]);
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "unavailable", "Invalid UTF-8 cannot be silently skipped.");
        File.WriteAllText(f.Log, new string('x', 65537) + "\n");
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "limit", "Line work is bounded.");
        File.WriteAllText(f.Log, Line(Start));
        f.Clock.TimestampStep = TimeSpan.TicksPerSecond * 16;
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "limit", "The read has a cooperative deadline.");
        f.Clock.TimestampStep = 1;
        using (var locked = new FileStream(f.Log, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "unavailable", "Unreadable source remains unavailable, not missing.");
        Require(f.Reader.Read(f.Log + ":data", "LIVE", baseline).State == "unsafe", "No alternate streams are read.");
        File.Delete(f.Log); Directory.CreateDirectory(f.Log);
        Require(f.Reader.Read(f.Log, "LIVE", baseline).State == "unsafe", "A directory named Game.log is not a source.");
    }

    private static void Protect(string path, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        try { File.WriteAllBytes(path, ProtectedData.Protect(bytes, Encoding.UTF8.GetBytes("StarBridge.local-first-use.v1"), DataProtectionScope.CurrentUser)); }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
    private sealed class Clock : TimeProvider
    {
        private long _timestamp;
        internal DateTimeOffset Now { get; set; } = Start;
        internal long TimestampStep { get; set; } = 1;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => _timestamp += TimestampStep;
        public override DateTimeOffset GetUtcNow() => Now;
    }
    private sealed class Fixture : IDisposable
    {
        internal string Root { get; } = Path.Combine(Path.GetTempPath(), "starbridge-first-use-owner", Op());
        internal string Log { get; }
        internal string StatePath => Path.Combine(Root, "device", "local-first-use-v1", "state.bin");
        internal Clock Clock { get; } = new();
        internal GameProcessSession Process { get; set; } = new("notRunning");
        internal Func<bool> Context { get; set; } = () => true;
        internal bool SetupComplete = true;
        internal LocalFirstUseStore Store { get; private set; } = null!;
        internal LocalLogEvidenceOwner Owner { get; private set; } = null!;
        internal FreshGameEvidenceReader Reader { get; }
        internal Fixture()
        {
            Log = NewLog("LIVE");
            Reader = new(() => Process, Clock); Reopen();
        }
        internal string NewLog(string version, string install = "install")
        {
            var path = Path.Combine(Root, install, version, "Game.log");
            Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path, ""); return path;
        }
        internal void Reopen()
        {
            Store = new(Path.Combine(Root, "device"), Clock);
            Owner = new(Store, () => Process, Clock, () => Context(), () => SetupComplete);
        }
        internal void Running(DateTimeOffset at, string session = "fixture-game-session") => Process = new("running", Log, at, session);
        internal void Backup(string text)
        {
            var dir = Directory.CreateDirectory(Path.Combine(Path.GetDirectoryName(Log)!, "logbackups"));
            File.WriteAllText(Path.Combine(dir.FullName, "history.log"), text);
        }
        internal LocalLogEvidenceObservation Select(string? log = null, string version = "LIVE") => Owner.Select(Store.Read().Revision, log ?? Log, version);
        internal LocalLogEvidenceObservation Refresh() => Owner.Refresh(Store.Read().SelectedSourceKey!);
        public void Dispose()
        {
            var full = Path.GetFullPath(Root);
            var allowed = Path.GetFullPath(Path.Combine(Path.GetTempPath(), "starbridge-first-use-owner"));
            if (Path.GetDirectoryName(full) != allowed || !Guid.TryParseExact(Path.GetFileName(full), "N", out _) ||
                File.GetAttributes(full).HasFlag(FileAttributes.ReparsePoint)) throw new InvalidOperationException("Unsafe fixture cleanup target.");
            Directory.Delete(full, recursive: true);
        }
    }
    private static void Expect(string code, Action operation)
    {
        try { operation(); } catch (LocalFirstUseException error) when (error.Code == code) { return; }
        throw new InvalidOperationException("Expected " + code);
    }
    private static void Require(bool condition, string message)
    { if (!condition) throw new InvalidOperationException(message); }
}
