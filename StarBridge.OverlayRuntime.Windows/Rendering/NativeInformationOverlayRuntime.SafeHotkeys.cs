using StarBridge.HostRuntime.Overlay;
using System.Windows.Threading;

namespace StarBridge.Desktop;

public sealed partial class NativeInformationOverlayRuntime : ISafeHotkeyRuntime
{
    private readonly SafeHotkeyRoutes _hotkeyRoutes = new();
    private SortedDictionary<int, GameCompatibleHotkeyRoute> _temporaryHotkeys => _hotkeyRoutes.Menu;
    public string? MenuHotkeyBinding => Volatile.Read(ref _menuHotkey)?.Binding;
    public event Action<int, long>? HostHotkeyTriggered;

    public async ValueTask ConfigureHostHotkeyAsync(int commandId, string? binding, long lease,
        CancellationToken cancellationToken = default)
    {
        var dispatcher = _dispatcher ?? throw new InvalidOperationException("Hotkey runtime unavailable.");
        await dispatcher.InvokeAsync(() =>
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            var menu = _menuHotkey;
            var plan = OverlayHotkeyBindingPolicy.Build(_workspace?.HotkeyBinding ?? "Alt+O", InformationHotkeyEnabled,
                menu?.Binding, menu is { Enabled: true } && menu.IsCurrent());
            _hotkeyRoutes.ConfigureHost(commandId, binding, lease, plan.CreateGameCompatibleRoutes(0, MenuHotkeyCommand));
            _hotkeyPlan = null;
            ConfigureHotkey(_workspace?.HotkeyBinding ?? "Alt+O", InformationHotkeyEnabled);
        }, DispatcherPriority.Send, cancellationToken).Task.ConfigureAwait(false);
    }

    private void TriggerTemporaryHotkey(int command) => _hotkeyRoutes.Trigger(command,
        (id, lease) => HostHotkeyTriggered?.Invoke(id, lease), id =>
        {
            if (_menuHotkey is { } owner && owner.IsCurrent()) owner.Trigger(new("command", 0, 0, 0, id));
        });

    public async ValueTask ConfigureTemporaryHotkeyAsync(int commandId, string? binding,
        CancellationToken cancellationToken = default)
    {
        if (commandId is < 2 or > 99) throw new ArgumentOutOfRangeException(nameof(commandId));
        var dispatcher = _dispatcher ?? throw new InvalidOperationException("Hotkey runtime unavailable.");
        await dispatcher.InvokeAsync(() =>
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_menuHotkey?.IsCurrent() != true) throw new InvalidOperationException("Hotkey session unavailable.");
            if (binding is null) _temporaryHotkeys.Remove(commandId);
            else
            {
                if (_temporaryHotkeys.Count >= 32 && !_temporaryHotkeys.ContainsKey(commandId))
                    throw new InvalidOperationException("Temporary hotkey limit reached.");
                var plan = OverlayHotkeyBindingPolicy.Build(binding, true, null, false);
                if (plan.InformationState != OverlayHotkeyBindingState.Ready || plan.InformationHotkey is not { } chord)
                    throw new ArgumentException("Invalid temporary hotkey.", nameof(binding));
                if (_hotkeyRoutes.Host.Values.Any(r => r.Binding == chord.ToGameCompatibleBinding()))
                    throw new InvalidOperationException("Temporary hotkey conflicts with Host route.");
                _temporaryHotkeys[commandId] = new(commandId, new(chord.VirtualKey, chord.Modifiers));
            }
            _hotkeyPlan = null;
            ConfigureHotkey(_workspace?.HotkeyBinding ?? "Alt+O", InformationHotkeyEnabled);
        }, DispatcherPriority.Send, cancellationToken).Task.ConfigureAwait(false);
    }
}

internal sealed class SafeHotkeyRoutes
{
    private static int _lastHostCommand = 999;
    private readonly Dictionary<int, HostRoute> _hostCommands = new();
    // Tests replace this so a run never writes to the user's real diagnostics log.
    internal Action<string> Diagnostic { get; init; } = DesktopRuntimeDiagnostics.WriteDiagnosticLog;
    internal SortedDictionary<int, GameCompatibleHotkeyRoute> Menu { get; } = new();
    internal sealed record HostRoute(int Slot, int CommandId, GameCompatibleHotkeyBinding Binding, long Lease);
    internal SortedDictionary<int, HostRoute> Host { get; } = new();

    // Never wrap or recycle: an old command can still be queued in a native window.
    // Static allocation also protects replacement runtime instances in this process.
    internal static int AllocateHostCommand(ref int lastCommand)
    {
        while (true)
        {
            var previous = Volatile.Read(ref lastCommand);
            if (previous == int.MaxValue) throw new InvalidOperationException("Host hotkey command IDs exhausted.");
            var next = previous + 1;
            if (Interlocked.CompareExchange(ref lastCommand, next, previous) == previous) return next;
        }
    }

    internal void ConfigureHost(int slot, string? binding, long lease, IEnumerable<GameCompatibleHotkeyRoute> primary)
    {
        if (slot is not (100 or 101)) throw new ArgumentOutOfRangeException(nameof(slot));
        if (binding is null)
        {
            if (Host.Remove(slot, out var removed)) _hostCommands.Remove(removed.CommandId);
            return;
        }
        var plan = OverlayHotkeyBindingPolicy.Build(null, false, binding, true);
        if (plan.MenuState != OverlayHotkeyBindingState.Ready || plan.MenuHotkey is not { } chord)
            throw new ArgumentException("Invalid Host hotkey.", nameof(binding));
        var parsed = chord.ToGameCompatibleBinding();
        if (primary.Concat(Menu.Values).Concat(Host.Values.Where(r => r.Slot != slot)
                .Select(r => new GameCompatibleHotkeyRoute(r.CommandId, r.Binding)))
            .Any(r => r.Binding == parsed)) throw new InvalidOperationException("Host hotkey conflict.");
        var route = new HostRoute(slot, AllocateHostCommand(ref _lastHostCommand), parsed, lease);
        if (Host.TryGetValue(slot, out var replaced)) _hostCommands.Remove(replaced.CommandId);
        Host[slot] = route;
        _hostCommands.Add(route.CommandId, route);
    }

    internal GameCompatibleHotkeyRoute[] Build(IEnumerable<GameCompatibleHotkeyRoute> primary)
    {
        var routes = primary.Concat(Menu.Values).ToList();
        foreach (var route in Host.Values)
        {
            if (routes.Any(r => r.Binding == route.Binding))
            {
                Diagnostic("host-hotkey-conflict");
                continue;
            }
            routes.Add(new(route.CommandId, route.Binding));
        }
        return routes.ToArray();
    }

    internal void Trigger(int command, Action<int, long> host, Action<int> menu, Action<Action>? enqueue = null)
    {
        if (_hostCommands.TryGetValue(command, out var route))
        {
            // Capture the route on the control thread, before entering the pool.
            // Replacement/removal must not retag an already queued press.
            var lease = route.Lease;
            void Callback()
            {
                try { host(route.Slot, lease); }
                catch { Diagnostic("host-hotkey-callback-failed"); }
            }
            if (enqueue is null) ThreadPool.QueueUserWorkItem(_ => Callback());
            else enqueue(Callback);
        }
        else if (Menu.ContainsKey(command)) menu(command);
        else if (command >= 1000)
            Diagnostic($"host-hotkey-stale-command command={command}");
    }
}
