using System.Windows.Threading;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;

namespace StarBridge.Desktop;

internal sealed class PointsOverlayAppearanceOwnershipSource : IOverlayAppearanceOwnershipSource, IDisposable
{
    private readonly NativeAccountRuntimeBinding? _binding;
    private readonly PointsOwnershipState? _state;
    private readonly Dispatcher _dispatcher;
    private readonly Action _refresh;
    private int _disposed;

    public PointsOverlayAppearanceOwnershipSource(NativeAccountRuntimeBinding? binding, PointsOwnershipState? state,
        Dispatcher dispatcher, Action refresh)
    {
        _binding = binding;
        _state = state;
        _dispatcher = dispatcher;
        _refresh = refresh;
        if (_binding is not null) _binding.OverlayPointsOwnershipChanged += OnBindingChanged;
        else if (_state is not null) _state.Changed += OnChanged;
    }

    public IReadOnlySet<string>? OwnedItemIds => _binding is null
        ? _state?.OwnedItemIds
        : _binding.CaptureOverlayScope().ReadPointsOwnership();

    public bool Pending
    {
        get
        {
            // A standalone PointsOwnershipState does not expose sign-in status.
            var scope = _binding?.CaptureOverlayScope();
            return scope is { AllowsOnline: true } && scope.ReadPointsOwnership() is null;
        }
    }

    private void OnChanged(object? sender, EventArgs args) => QueueRefresh();

    private void OnBindingChanged(NativeAccountRuntimeBinding.OverlayScope scope) => QueueRefresh(scope);

    private void QueueRefresh(NativeAccountRuntimeBinding.OverlayScope? scope = null)
    {
        if (Volatile.Read(ref _disposed) != 0) return;
        _dispatcher.InvokeAsync(() =>
        {
            if (Volatile.Read(ref _disposed) == 0 && (scope?.IsCurrent ?? true)) _refresh();
        }, DispatcherPriority.Send);
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        if (_binding is not null) _binding.OverlayPointsOwnershipChanged -= OnBindingChanged;
        else if (_state is not null) _state.Changed -= OnChanged;
    }
}
