using System.Reflection;
using System.Windows;
using System.Windows.Threading;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.Desktop.Tests;

internal static class OverlayGraphicsUnsupportedTests
{
    internal static void RunAll()
    {
        Run().GetAwaiter().GetResult();
        RunSoftwareAdapter().GetAwaiter().GetResult();
    }

    // D630: software adapters (Basic Render Driver / WARP / Software flag) are treated like no hardware device.
    private static async Task RunSoftwareAdapter()
    {
        Check(OverlayCompositionHudWindow.IsSoftwareAdapter(0x1414, 0x8C, false), "Microsoft Basic Render Driver is software");
        Check(OverlayCompositionHudWindow.IsSoftwareAdapter(0x10DE, 0x2684, true), "an adapter flagged Software is software");
        Check(!OverlayCompositionHudWindow.IsSoftwareAdapter(0x10DE, 0x2684, false), "a hardware GPU is not software");
        Check(!OverlayCompositionHudWindow.IsSoftwareAdapter(0x1414, 0x008D, false), "other Microsoft adapters are not matched by id alone");
        var crashWrites = 0;
        var oldCrashWriter = DesktopRuntimeDiagnostics.TestCrashLogWriter;
        DesktopRuntimeDiagnostics.TestCrashLogWriter = _ => Interlocked.Increment(ref crashWrites);
        try
        {
            foreach (var identity in new[] { (0x1414u, 0x8Cu, false), (0x8086u, 0x46A6u, true) })
            {
                OverlayCompositionHudWindow.TestAdapterIdentity = () => identity;
                using var runtime = Runtime();
                var state = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Open, Workspace());
                Check(Unsupported(state) && runtime.TestWindowHandle == IntPtr.Zero,
                    $"simulated software adapter {identity.Item1:X4}:{identity.Item2:X4} greys the overlay out");
            }
            Check(Volatile.Read(ref crashWrites) == 0, "a software adapter never writes a crash log");

            // 12-05 review P1: only a definite answer locks the overlay.
            Check(OverlayCompositionHudWindow.IsHardwareUnsupported(unchecked((int)0x887A0004)) &&
                !OverlayCompositionHudWindow.IsHardwareUnsupported(unchecked((int)0x8007000E)) &&
                !OverlayCompositionHudWindow.IsHardwareUnsupported(unchecked((int)0x887A0005)),
                "out of memory / device removed are not 'unsupported'");
            // D3D11 may reject hardware creation before any simulated identity is read.
            // Once the fixture runs, an unexpected graphics rejection is a test failure.
            var queried = false;
            OverlayCompositionHudWindow.TestAdapterIdentity = () =>
            {
                queried = true;
                throw new InvalidOperationException("fixture adapter query");
            };
            using (var unreadable = Runtime())
            {
                var state = await unreadable.ExecuteAsync(InformationOverlayRuntimeCommand.Open, Workspace());
                if (queried || !OverlayTestGraphics.SkipIfUnsupported("unreadable adapter description", state))
                    Check(state.WindowState != "failed", "an unreadable adapter description keeps the hardware device");
            }
            queried = false;
            OverlayCompositionHudWindow.TestAdapterIdentity = () => { queried = true; return (0x10DE, 0x2684, false); };
            OverlayCompositionHudWindow.TestFailCompositionDevice = () => true;
            using (var transient = Runtime())
            {
                var failed = await transient.ExecuteAsync(InformationOverlayRuntimeCommand.Open, Workspace());
                OverlayCompositionHudWindow.TestFailCompositionDevice = null;
                if (queried || !OverlayTestGraphics.SkipIfUnsupported("transient composition failure and retry", failed))
                {
                    Check(failed is { WindowState: "failed", FailureCode: "overlay.runtime_open_failed", Retryable: true },
                        "a DirectComposition failure stays retryable, not graphics_unsupported");
                    var retried = await transient.ExecuteAsync(InformationOverlayRuntimeCommand.Retry, Workspace());
                    Check(retried.WindowState != "failed", "Retry opens once the transient failure is gone");
                }
            }

            // 12-05 review P2: a damaged preset must not hide the sticky graphics reason.
            OverlayCompositionHudWindow.TestAdapterIdentity = () => (0x1414, 0x8C, false);
            using (var sticky = Runtime())
            {
                var workspace = Workspace();
                await sticky.ExecuteAsync(InformationOverlayRuntimeCommand.Open, workspace);
                var corrupt = workspace with { Revision = workspace.Revision + 1, IsPresetCorrupt = true };
                Check(Unsupported(await sticky.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, corrupt)),
                    "a damaged preset keeps graphics_unsupported");
                var valid = workspace with { Revision = workspace.Revision + 2 };
                Check(Unsupported(await sticky.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, valid)),
                    "a valid preset afterwards still reports graphics_unsupported");
            }

            queried = false;
            OverlayCompositionHudWindow.TestAdapterIdentity = () => { queried = true; return (0x10DE, 0x2684, false); };
            using var hardware = Runtime();
            var opened = await hardware.ExecuteAsync(InformationOverlayRuntimeCommand.Open, Workspace());
            if (!queried && OverlayTestGraphics.SkipIfUnsupported("simulated hardware adapter opens", opened)) return;
            Check(opened.FailureCode != "overlay.graphics_unsupported" && opened.WindowState != "failed",
                "a simulated hardware adapter opens normally");
        }
        finally
        {
            OverlayCompositionHudWindow.TestAdapterIdentity = null;
            OverlayCompositionHudWindow.TestFailCompositionDevice = null;
            DesktopRuntimeDiagnostics.TestCrashLogWriter = oldCrashWriter;
        }
    }

    private static InformationOverlayRuntimeWorkspace Workspace() => new(1,
        InformationOverlayDefaults.DefaultSettings with
        {
            EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            AutoOpenOverlayOnGameStart = false, AutoOpenOverlayOnGameForeground = true,
            AutoCloseOverlayOnGameBackground = false
        }, [], "Alt+O", false, GameLogSessionSnapshot.Empty, "en");

    private static NativeInformationOverlayRuntime Runtime() => new()
    {
        TestSurfaceBounds = new Rect(-30000, -30000, 800, 600),
        TestRallyGameForeground = false
    };

    private static void Check(bool value, string message)
    {
        if (!value) throw new InvalidOperationException(message);
        Console.WriteLine("PASS graphics unsupported: " + message);
    }

    private static bool Unsupported(InformationOverlayRuntimeSnapshot state) => OverlayTestGraphics.IsSoftwareOnly(state);

    private static async Task Run()
    {
        var deviceAttempts = 0;
        var crashWrites = 0;
        var oldCrashWriter = DesktopRuntimeDiagnostics.TestCrashLogWriter;
        DesktopRuntimeDiagnostics.TestCrashLogWriter = _ => Interlocked.Increment(ref crashWrites);
        OverlayCompositionHudWindow.TestFailDeviceCreation = () =>
        {
            Interlocked.Increment(ref deviceAttempts);
            return true;
        };
        try
        {
            using (var runtime = Runtime())
            {
                var workspace = Workspace();
                InformationOverlayRuntimeSnapshot? published = null;
                runtime.StateChanged += state => published = state;
                var windowAttempts = 0;
                runtime.BeforeWindowCreation = _ => windowAttempts++;
                var opened = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Open, workspace);
                Check(Unsupported(opened) && runtime.TestWindowHandle == IntPtr.Zero,
                    "hardware failure returns nonretryable failure and releases the window");
                Check(deviceAttempts == 1 && windowAttempts == 1, "only one initial device attempt");

                foreach (var command in new[] { InformationOverlayRuntimeCommand.Open, InformationOverlayRuntimeCommand.Retry })
                    Check(Unsupported(await runtime.ExecuteAsync(command, workspace)), command + " preserves sticky failure");
                Check(deviceAttempts == 1 && windowAttempts == 1, "Open and Retry never recreate a window");

                // Exercise real follow-game evaluation through Sync, including foreground regain.
                foreach (var foreground in new[] { true, false, true })
                {
                    runtime.TestRallyGameForeground = foreground;
                    workspace = workspace with { Revision = workspace.Revision + 1 };
                    Check(Unsupported(await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace)) &&
                        published is not null && Unsupported(published) && published.AppliedRevision == workspace.Revision,
                        "follow-game publishes failed state on foreground changes");
                }
                Check(deviceAttempts == 1 && windowAttempts == 1, "follow-game never recreates a window");

                var bannerAttempts = runtime.TestRallyWindowCreationAttempts;
                var notice = new RallyBannerNotice(Guid.NewGuid(), "Fixture", DateTimeOffset.UtcNow.AddMinutes(1),
                    "fullContent", () => true) { Sample = true };
                Check(!await runtime.TryPresentAsync(notice, CancellationToken.None), "sticky rally is unavailable");
                await Task.Delay(1600); // More than two real 750 ms ticks.
                await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
                Check(runtime.TestRallyWindowCreationAttempts == bannerAttempts && deviceAttempts == 1,
                    "rally and timer ticks never attempt a window while sticky");

                // The hotkey handler runs on its real control dispatcher, with no OS key injection.
                var type = typeof(NativeInformationOverlayRuntime);
                const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
                var dispatcher = (Dispatcher)type.GetField("_dispatcher", flags)!.GetValue(runtime)!;
                workspace = workspace with { HotkeyEnabled = true };
                await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
                await dispatcher.InvokeAsync(() => type.GetMethod("HandleHotkeyTrigger", flags)!.Invoke(runtime, null));
                Check(Unsupported(await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace)) &&
                    deviceAttempts == 1 && windowAttempts == 1, "hotkey preserves sticky failure without a window");
            }

            using (var automatic = Runtime())
            {
                automatic.TestRallyGameForeground = true;
                var result = await automatic.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, Workspace());
                Check(Unsupported(result), "first follow-game failure publishes failed instead of closed");
            }

            using (var rally = Runtime())
            {
                var workspace = Workspace();
                await rally.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
                var before = deviceAttempts;
                var notice = new RallyBannerNotice(Guid.NewGuid(), "Fixture", DateTimeOffset.UtcNow.AddMinutes(1),
                    "fullContent", () => true) { Sample = true };
                Check(!await rally.TryPresentAsync(notice, CancellationToken.None), "initial rally graphics failure is unavailable");
                await rally.TryPresentAsync(notice, CancellationToken.None);
                await Task.Delay(1600);
                Check(Unsupported(await rally.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace)) &&
                    rally.TestRallyWindowCreationAttempts == 1 && deviceAttempts == before + 1,
                    "initial rally failure becomes sticky across later notices and ticks");
            }
            Check(Volatile.Read(ref crashWrites) == 0, "unsupported graphics never write a crash log");

            using var normal = Runtime();
            normal.BeforeWindowCreation = _ => throw new InvalidOperationException("fixture-window-boundary");
            var failed = await normal.ExecuteAsync(InformationOverlayRuntimeCommand.Open, Workspace());
            Check(failed is { WindowState: "failed", FailureCode: "overlay.runtime_open_failed", Retryable: true },
                "ordinary InvalidOperationException remains retryable runtime_open_failed");
        }
        finally
        {
            OverlayCompositionHudWindow.TestFailDeviceCreation = null;
            DesktopRuntimeDiagnostics.TestCrashLogWriter = oldCrashWriter;
        }
    }
}
