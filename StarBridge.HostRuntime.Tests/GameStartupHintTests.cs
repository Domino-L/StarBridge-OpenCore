using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class GameStartupHintTests
{
    internal static async Task Run()
    {
        var checks = 0;
        void Check(bool value, string reason) { checks++; if (!value) throw new Exception(reason); }
        await CheckDiagnostics(Check);
        await CheckForegroundWindow(Check);
        var now = DateTimeOffset.UtcNow;
        var session = new GameStartupSession("notRunning");
        var reads = 0;
        var ready = false;
        var binding = "Alt+M";
        var sink = new Sink();
        using var hint = new GameStartupHintRuntime(() => { reads++; return session; },
            () => ready ? new(binding, () => ready) : null, sink, () => ("zh-CN", "dark", true), () => now);
        await hint.TickAsync(); Check(sink.Calls == 0, "No hint outside the game");
        session = new("unknown"); await hint.TickAsync(); Check(sink.Calls == 0, "Unknown process state cannot become a launch");
        session = new("running", 42); await hint.TickAsync(); Check(sink.Calls == 0, "Never advertise an unregistered shortcut");
        ready = true; sink.Allowed = false; await hint.TickAsync(); Check(sink.Calls == 1, "A denied background attempt is not delivered");
        sink.Allowed = true; binding = "Ctrl+Shift+M"; await hint.TickAsync();
        Check(sink.Notice?.GameStartupHint is { Binding: "Ctrl+Shift+M", ProcessId: 42 }, "Use current saved/registered shortcut and actual session PID");
        var shown = sink.Calls;
        await hint.TickAsync(); Check(sink.Calls == shown, "One hint per game launch, not every foreground change");
        var old = sink.Notice!; ready = false; Check(!old.IsCurrent(), "Owner revocation immediately retires visible content"); ready = true;
        session = new("unknown"); await hint.TickAsync(); session = new("running", 42); await hint.TickAsync();
        Check(sink.Calls == shown, "Transient unknown state does not repeat the same launch hint");
        session = new("notRunning"); await hint.TickAsync(); session = new("running", 42); await hint.TickAsync();
        Check(sink.Calls == shown + 1, "Observed game exit permits a new launch including reused PID");
        session = new("running", 43, now); ready = false; await hint.TickAsync(); now = now.AddMinutes(6); ready = true; await hint.TickAsync();
        Check(sink.Calls == shown + 1, "Do not replay an old startup hint after a long unavailable registration");
        var before = reads; ready = false; await hint.TickAsync(); await hint.TickAsync();
        Check(reads == before, "Without a usable shortcut the process list is not read"); ready = true;
        session = new("running", 45, now.AddMinutes(-1)); await hint.TickAsync();
        Check(sink.Notice?.GameStartupHint is { ProcessId: 45 } && sink.Calls == shown + 2, "A launch one minute ago still gets its hint");
        session = new("running", 45); await hint.TickAsync();
        Check(sink.Calls == shown + 2, "An unknown start time does not split one launch into two");
        session = new("running", 45, now); await hint.TickAsync();
        Check(sink.Calls == shown + 3, "A reused PID with a new start time is a new launch even without an observed exit");
        session = new("running", 46, now.AddMinutes(-6)); ready = false; await hint.TickAsync(); ready = true; await hint.TickAsync();
        Check(sink.Calls == shown + 3, "A launch older than five minutes, first seen once the shortcut works, is not advertised");
        session = new("running", 47, now.AddMinutes(1)); await hint.TickAsync();
        Check(sink.Calls == shown + 4, "A start time ahead of this clock is timed from now");
        session = new("running", 60); await hint.TickAsync(); var count = sink.Calls;
        session = new("running", 60, now.AddMinutes(-1)); await hint.TickAsync();
        Check(sink.Calls == count, "A start time read late does not repeat the hint");
        session = new("running", 60, now); await hint.TickAsync();
        Check(sink.Calls == count + 1, "Once learned, the start time tells a reused PID apart");
        sink.Allowed = false; session = new("running", 61); await hint.TickAsync(); count = sink.Calls;
        sink.Allowed = true; session = new("running", 61, now.AddMinutes(-10)); await hint.TickAsync();
        Check(sink.Calls == count, "A launch found to be ten minutes old is no longer advertised");
        session = new("running", 44, now); await hint.TickAsync(); old = sink.Notice!; hint.Dispose(); Check(!old.IsCurrent(), "Disposal revokes pending and visible grants");

        (string? OwnerKey, long Generation) scope = ("fixture", 2);
        var native = new Runtime();
        using var bridge = new MenuHotkeyBridgeDispatcher(native, () => scope,
            (generation, body) => BridgeEnvelope.Event("menuHotkey.intent", generation, 1, body), 99, menuWindowShown: _ => true);
        Check(bridge.ReadGameStartupHint() is null, "No grant before primary attachment");
        BridgeEnvelope Request(long client, string key, bool enabled = true) => BridgeEnvelope.Request("menuHotkey.attach", Guid.NewGuid().ToString("N"), 2,
            new { schemaVersion = 1, client, binding = key, enabled, closeWithHotkey = true });
        native.State = "failed"; await bridge.DispatchAsync(Request(1, "Alt+M")); Check(bridge.ReadGameStartupHint() is null, "Failed raw input registration cannot claim ready");
        native.State = "registered"; await bridge.DispatchAsync(Request(2, "F9"));
        var grant = bridge.ReadGameStartupHint()!; Check(grant.Binding == "F9" && grant.IsCurrent(), "Grant reads actual registered custom chord");
        await bridge.DispatchAsync(BridgeEnvelope.Request("menuHotkey.window", Guid.NewGuid().ToString("N"), 2,
            new { schemaVersion = 1, client = 2, request = 1, phase = "visible", window = 77 }));
        Check(!grant.IsCurrent() && bridge.ReadGameStartupHint() is null, "Opening menu hides or suppresses its usage hint");
        await bridge.DispatchAsync(Request(3, "F10", false)); Check(bridge.ReadGameStartupHint() is null, "Disabled menu shortcut never gets a startup hint");
        await bridge.DispatchAsync(Request(4, "F10")); grant = bridge.ReadGameStartupHint()!; scope = (null, 3);
        Check(!grant.IsCurrent() && bridge.ReadGameStartupHint() is null, "Generation/logout immediately revokes shortcuts advertised on screen");
        Console.WriteLine($"PASS game startup hint: {checks} assertions; real shortcut, launch dedupe, foreground deferral, revocation and expiry");
    }
    private static async Task CheckForegroundWindow(Action<bool, string> check)
    {
        var now = DateTimeOffset.UnixEpoch.AddDays(1);
        var session = new GameStartupSession("running", 42, now);
        var gameReads = 0;
        var foregroundReads = 0;
        var foregroundPid = 0;
        var ready = false;
        MenuShortcutHintGrant? grant = null;
        var lines = new List<string>();
        var sink = new Sink();
        // Admit reads the generation. Use an empty store and sample after construction.
        var generationReads = 0;
        using var quiet = new GlobalQuietRuntime(new GlobalQuietStore(Path.Combine(Path.GetTempPath(),
            Guid.NewGuid().ToString("N"))), null, TimeZoneInfo.Utc, () => { generationReads++; return 1; });
        var baseline = generationReads;
        using var runtime = new GameStartupHintRuntime(() => { gameReads++; return session; },
            () => grant, sink, () => ("zh-CN", "dark", true), () => now, quiet, lines.Add,
            isGameForeground: pid => { foregroundReads++; return pid == foregroundPid; });
        await runtime.TickAsync();
        grant = new("Alt+M", () => ready);
        await runtime.TickAsync();
        check(gameReads == 0 && foregroundReads == 0, "Missing and stale grants skip both observations");

        ready = true;
        await runtime.TickAsync();
        now = now.AddMinutes(6);
        await runtime.TickAsync();
        check(foregroundReads == 2 && sink.Calls == 0 && generationReads == baseline &&
            lines.Count(line => line == "startup-hint | result=waiting-foreground") == 1,
            "Waiting for foreground neither submits nor admits, even after six minutes");
        foregroundPid = 42;
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(sink.Calls == 1 && generationReads > baseline && sink.Notice?.PresentUntil == now.AddSeconds(8) &&
            lines.Count(line => line == "startup-hint | stage=foreground") == 1,
            "First foreground after six minutes still delivers one eight-second hint");

        lines.Clear();
        session = new("running", 43, now.AddMinutes(-5));
        foregroundPid = 43;
        sink.Allowed = false;
        sink.Reason = "queueFull";
        await runtime.TickAsync();
        foregroundPid = 0;
        now = now.AddSeconds(1);
        sink.Reason = "game-not-foreground fg=other";
        await runtime.TickAsync();
        check(sink.Calls == 3 && lines.Last().EndsWith("reason=game-not-foreground fg=other"),
            "After first foreground the sink still checks focus on retries");
        now = now.AddMinutes(4);
        foregroundPid = 43;
        sink.Allowed = true;
        await runtime.TickAsync();
        check(sink.Calls == 4 && lines.Last().EndsWith("result=shown") &&
            lines.Count(line => line.EndsWith("stage=foreground")) == 1,
            "Returning four minutes later delivers within the original foreground window");

        lines.Clear();
        session = new("running", 43, now);
        sink.Allowed = false;
        await runtime.TickAsync();
        now = now.AddMinutes(5);
        await runtime.TickAsync();
        check(sink.Calls == 6, "A reused PID gets a fresh window inclusive of five minutes");
        now = now.AddSeconds(1);
        sink.Allowed = true;
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(sink.Calls == 6 && lines.Count(line => line.EndsWith("result=window-expired")) == 1,
            "Retry stops after five minutes and expiry is logged once");

        lines.Clear();
        session = new("running", 44, now.AddMinutes(-10));
        foregroundPid = 44;
        var before = foregroundReads;
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(sink.Calls == 6 && foregroundReads == before &&
            lines.Count(line => line.EndsWith("result=old-launch")) == 1,
            "A ten-minute-old first sighting is skipped for the entire launch");
        session = new("notRunning");
        await runtime.TickAsync();
        session = new("running", 44);
        foregroundPid = 0;
        await runtime.TickAsync();
        now = now.AddMinutes(6);
        session = new("running", 44, now.AddMinutes(-6));
        foregroundPid = 44;
        await runtime.TickAsync();
        check(sink.Calls == 7 && lines.Last().EndsWith("result=shown"),
            "Exit resets suppression and a late start time does not shorten the foreground window");
    }

    private static async Task CheckDiagnostics(Action<bool, string> check)
    {
        var now = DateTimeOffset.UnixEpoch.AddDays(1);
        var session = new GameStartupSession("running", 42, now);
        var ready = false;
        var reads = 0;
        var lines = new List<string>();
        var sink = new Sink { Allowed = false, Reason = "game-not-foreground fg=WindowsTerminal" };
        using var runtime = new GameStartupHintRuntime(() => { reads++; return session; },
            () => new("Alt+M", () => ready), sink, () => ("zh-CN", "dark", true), () => now, log: lines.Add);
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(reads == 0 && lines.SequenceEqual(new[] { "startup-hint | result=no-shortcut" }),
            "A stale grant must not trigger a process read or repeat diagnostics");
        ready = true;
        lines.Clear();
        await runtime.TickAsync();
        await runtime.TickAsync();
        sink.Allowed = true;
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(sink.Calls == 3 && lines.SequenceEqual(new[] {
            "startup-hint | stage=launch pid=42 startKnown=true",
            "startup-hint | result=sink-refused reason=game-not-foreground fg=WindowsTerminal",
            "startup-hint | result=shown"
        }), "Retry every tick but log the foreground refusal and successful presentation only once");

        lines.Clear();
        session = new("running", 43, now.AddMinutes(-5));
        sink.Allowed = false;
        sink.Reason = "queueFull";
        await runtime.TickAsync();
        now = now.AddSeconds(1);
        await runtime.TickAsync();
        await runtime.TickAsync();
        check(sink.Calls == 4 && lines.Count == 3 && lines[1].EndsWith("reason=queueFull") &&
            lines[2] == "startup-hint | result=window-expired", "Five minutes is inclusive, then log expiry once");

        lines.Clear();
        session = new("running", 44);
        for (var i = 0; i < 30; i++)
        {
            sink.Reason = i % 2 == 0 ? "shell-state-4" : "desktop-input-desktop-unavailable";
            await runtime.TickAsync();
        }
        check(lines.Count == 20 && lines[0].EndsWith("startKnown=false") && sink.Calls == 34,
            "Launch counts towards the cap and throttling must not throttle delivery");
        session = new("notRunning");
        await runtime.TickAsync();
        await runtime.TickAsync();
        session = new("running", 44, now);
        sink.Reason = "game-not-foreground fg=bad/path\nextra";
        await runtime.TickAsync();
        check(lines.Count == 23 && lines[20].EndsWith("game-state-notRunning") &&
            lines[22].EndsWith("game-not-foreground fg=unknown"), "Reset on exit and reject unsafe foreground text");

        session = new("running", 46, now);
        sink.Allowed = true;
        sink.Queue = true;
        lines.Clear();
        await runtime.TickAsync();
        check(lines.Count == 1, "Queuing during a celebration does not confirm presentation");
        sink.Notice!.ReportDiagnostic("windowShown");
        check(lines.Count == 2 && lines[1].EndsWith("result=shown"), "Confirm when the queued window actually shows");
        sink.Queue = false;
        sink.Allowed = false;

        using var silent = new GameStartupHintRuntime(() => session, () => new("Alt+M", () => true),
            sink, () => ("zh-CN", "dark", true), () => now, log: null);
        var detailed = sink.DetailedCalls;
        var calls = sink.Calls;
        await silent.TickAsync();
        sink.Allowed = true;
        await silent.TickAsync();
        await silent.TickAsync();
        session = new("running", 45, now.AddMinutes(-6));
        await silent.TickAsync();
        check(sink.Calls == calls + 2 && sink.DetailedCalls == detailed,
            "Null logger preserves legacy refusal, retry, once-only delivery and expiry");
    }

    private sealed class Sink : IDesktopNotificationSink
    {
        internal int DetailedCalls; internal bool Queue;
        internal string Reason = "unavailable";
        public async ValueTask<DesktopNotificationResult> TryPresentDetailedAsync(DesktopNotification notification, CancellationToken token)
        {
            DetailedCalls++;
            var submitted = await TryPresentAsync(notification, token);
            if (Queue) notification.ReportDiagnostic("queued");
            return new(submitted, Allowed ? "submitted" : Reason) { DiagnosticOutcome = Queue ? "queued" : null };
        }
        internal int Calls; internal bool Allowed = true; internal DesktopNotification? Notice;
        public ValueTask<bool> TryPresentAsync(DesktopNotification notification, CancellationToken token) { Calls++; Notice = notification; return ValueTask.FromResult(Allowed); }
        public void Clear() { }
        public void Dispose() { }
    }
    private sealed class Runtime : IMenuHotkeyRuntime
    {
        internal string State = "registered";
        public ValueTask<string> ConfigureMenuHotkeyAsync(MenuHotkeyRegistration? registration, CancellationToken token = default) => ValueTask.FromResult(State);
        public ValueTask UpdateMenuWindowAsync(MenuHotkeyRegistration registration, long request, string phase, long window, CancellationToken token = default) => ValueTask.CompletedTask;
    }
}
