namespace StarBridge.Desktop;

using System.Runtime.InteropServices;
using System.Windows.Threading;
using StarBridge.HostRuntime.Overlay;

public sealed partial class NativeInformationOverlayRuntime : IMenuHotkeyRuntime
{
    private const int MenuHotkeyCommand = 1;
    private readonly OverlayHotkeyTriggerGate _menuHotkeyGate = new(TimeSpan.FromMilliseconds(180));
    private MenuHotkeyRegistration? _menuHotkey;
    private string _menuHotkeyState = "disabled";
    private long _menuRequest;
    private string _menuPhase = "closed";
    private IntPtr _menuWindow;
    // The menu's default-browser small window (D346 A), a window of the
    // browser's process. Alt+M over it closes the menu; it never opens one.
    private IntPtr _menuCompanion;
    private long _menuOpeningTicks;
    private bool MenuActive => _menuPhase is "opening" or "visible";

    // The renderer's window acknowledgements are best effort. A lost "closed"
    // must not leave the shortcut ignoring Alt+M or the information layer in
    // menu mode; the native menu HWND and the renderer's own opening timeouts
    // (at most ~12s) are the ground truth.
    internal static bool MenuStateStale(string phase, bool windowShown, long openingAgeMs) =>
        phase switch
        {
            "visible" => !windowShown,
            "opening" => openingAgeMs > 15000,
            _ => false
        };

    // A companion handle counts only for the current request while the menu
    // is visible, and only while that window still exists.
    internal static bool MenuCompanionAccepted(long request, long currentRequest, string phase,
        long window, bool windowExists) =>
        request > 0 && request == currentRequest && phase == "visible" && window > 0 && windowExists;

    // Close only from the menu itself (client process, the reported menu
    // window) or from the registered companion window or one of its own
    // popups. Opening is decided elsewhere and only over the game.
    internal static bool MenuHotkeyMayClose(IntPtr foregroundRoot, uint foregroundPid, int clientProcessId,
        IntPtr menuWindow, IntPtr foregroundRootOwner, IntPtr companion, bool companionExists) =>
        (menuWindow != IntPtr.Zero && foregroundPid == clientProcessId && foregroundRoot == menuWindow) ||
        (companion != IntPtr.Zero && companionExists && foregroundRootOwner == companion);

    private void ExpireStaleMenuState()
    {
        if (!MenuStateStale(_menuPhase,
                _menuWindow != IntPtr.Zero && MenuIsWindow(_menuWindow) && MenuIsWindowVisible(_menuWindow),
                Environment.TickCount64 - _menuOpeningTicks)) return;
        DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=state result=expired-" + _menuPhase);
        _menuPhase = "closed";
        _menuWindow = IntPtr.Zero;
        _menuCompanion = IntPtr.Zero;
        _window?.SetMenuAbove(IntPtr.Zero);
    }

    public async ValueTask<string> ConfigureMenuHotkeyAsync(MenuHotkeyRegistration? registration,
        CancellationToken cancellationToken = default)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return "unavailable";
        return await dispatcher.InvokeAsync(() =>
        {
            if (_disposed || _controlThreadCleanedUp) return "unavailable";
            if (registration is null || !registration.SharesSessionWith(_menuHotkey))
            {
                // Replacement/revocation is not a normal menu close. Never
                // restore content belonging to the outgoing session.
                if (MenuActive) _ = CloseCore();
                _temporaryHotkeys.Clear();
                _hotkeyPlan = null;
                _menuHotkey = registration;
                _menuRequest = 0;
                _menuPhase = "closed";
                _menuWindow = IntPtr.Zero;
                _menuCompanion = IntPtr.Zero;
                _menuHotkeyGate.Reset();
            }
            _menuHotkey = registration;
            ConfigureHotkey(_workspace?.HotkeyBinding ?? "", InformationHotkeyEnabled);
            return _menuHotkeyState;
        }, DispatcherPriority.Send, cancellationToken).Task.ConfigureAwait(false);
    }

    private bool InformationHotkeyEnabled =>
        _workspace is { HotkeyEnabled: true, HasInvalidConfiguration: false };

    public async ValueTask UpdateMenuWindowAsync(MenuHotkeyRegistration registration,
        long request, string phase, long window, CancellationToken cancellationToken = default)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return;
        await dispatcher.InvokeAsync(() =>
        {
            if (_disposed || !ReferenceEquals(_menuHotkey, registration) || !registration.IsCurrent() ||
                request <= 0 || request < _menuRequest || phase is not ("opening" or "visible" or "closed")) return;
            if (request > _menuRequest)
            {
                if (phase != "opening") return;
                _menuRequest = request;
                _menuPhase = phase;
                _menuOpeningTicks = Environment.TickCount64;
                _menuWindow = IntPtr.Zero;
                _menuCompanion = IntPtr.Zero;
                _appearanceFocusTimer?.Stop();
                _appearanceFocusTimer = null;
                _window?.SetMenuAbove(IntPtr.Zero);
                // a band window still playing its disappear goes at once when the menu opens
                DropFadingRallyBanner();
                return;
            }
            // Closed is terminal for this request; late visibility cannot
            // regain shortcut authority after logout/timeout/hide.
            if (_menuPhase == "closed") return;
            if (phase == "visible")
            {
                var handle = new IntPtr(window);
                _ = MenuGetWindowThreadProcessId(handle, out var pid);
                if (window <= 0 || pid != registration.ClientProcessId || !MenuIsWindow(handle)) return;
                _menuWindow = handle;
                _window?.SetMenuAbove(handle);
            }
            if (phase == "closed") _menuWindow = _menuCompanion = IntPtr.Zero;
            _menuPhase = phase;
            if (phase == "closed") _window?.SetMenuAbove(IntPtr.Zero);
        }, DispatcherPriority.Send, cancellationToken).Task.ConfigureAwait(false);
    }

    // The Host forwards the runner's companion handle (menuHotkey.companion);
    // 0 clears it when the runner lets the window go.
    public async ValueTask UpdateMenuCompanionAsync(MenuHotkeyRegistration registration,
        long request, long window, CancellationToken cancellationToken = default)
    {
        var dispatcher = _dispatcher;
        if (_disposed || dispatcher is null || dispatcher.HasShutdownStarted) return;
        await dispatcher.InvokeAsync(() =>
        {
            if (_disposed || !ReferenceEquals(_menuHotkey, registration) || !registration.IsCurrent()) return;
            // Stale or late reports never replace the current request's window.
            if (request != _menuRequest || _menuPhase != "visible") return;
            var handle = new IntPtr(window);
            _menuCompanion = MenuCompanionAccepted(request, _menuRequest, _menuPhase, window,
                window > 0 && MenuIsWindow(handle)) ? handle : IntPtr.Zero;
        }, DispatcherPriority.Send, cancellationToken).Task.ConfigureAwait(false);
    }

    private bool ValidateMenuInformationLayer()
    {
        ExpireStaleMenuState();
        if (!MenuActive) return false;
        if (_menuHotkey?.IsCurrent() != true)
        {
            _ = CloseCore();
            _menuPhase = "closed";
            _menuWindow = _menuCompanion = IntPtr.Zero;
            return false;
        }
        // Menu focus is not the game going into background. Keep current HUD
        // visibility and authority refresh; only the HWND stacking changes.
        OverlayVisorRefreshCounts.Menu();
        RefreshWindow();
        return true;
    }

    private void HandleMenuHotkeyTrigger()
    {
        var registration = _menuHotkey;
        if (registration is null || !registration.Enabled || !registration.IsCurrent() ||
            _hotkeyPlan?.MenuState != OverlayHotkeyBindingState.Ready) {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=trigger result=registration-unavailable"); return;
        }
        var foreground = MenuGetForegroundWindow();
        ExpireStaleMenuState();
        if (_menuPhase == "opening") {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=trigger result=opening-in-progress"); return;
        }
        MenuHotkeyIntent intent;
        if (_menuPhase == "visible")
        {
            _ = MenuGetWindowThreadProcessId(foreground, out var pid);
            var companion = _menuCompanion;
            if (!registration.CloseWithHotkey || !MenuHotkeyMayClose(MenuGetAncestor(foreground, 2), pid,
                    registration.ClientProcessId, _menuWindow, MenuGetAncestor(foreground, 3), companion,
                    companion != IntPtr.Zero && MenuIsWindow(companion))) return;
            intent = new("close", _menuRequest, 0, 0);
        }
        else
        {
            // Runner revalidates this exact handle/PID immediately at Begin.
            if (!StarCitizenProcessProbe.TryCaptureForeground(out foreground, out var pid)) {
                DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=trigger result=game-not-foreground"); return;
            }
            intent = new("open", 0, foreground.ToInt64(), checked((int)pid));
        }
        if (_menuHotkeyGate.TryAccept(unchecked((uint)GetMessageTime()))) {
            DesktopRuntimeDiagnostics.WriteDiagnosticLog("native-menu-shortcut | stage=intent action=" + intent.Action);
            registration.Trigger(intent);
        }
    }

    [DllImport("user32.dll", EntryPoint = "GetForegroundWindow")]
    private static extern IntPtr MenuGetForegroundWindow();
    [DllImport("user32.dll", EntryPoint = "GetWindowThreadProcessId")]
    private static extern uint MenuGetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", EntryPoint = "GetAncestor")]
    private static extern IntPtr MenuGetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll", EntryPoint = "IsWindow")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool MenuIsWindow(IntPtr window);
    [DllImport("user32.dll", EntryPoint = "IsWindowVisible")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool MenuIsWindowVisible(IntPtr window);
}
