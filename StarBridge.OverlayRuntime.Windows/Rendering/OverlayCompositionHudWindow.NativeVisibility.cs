using System.Threading;
using System.Windows.Threading;

namespace StarBridge.Desktop;

internal sealed partial class OverlayCompositionHudWindow
{
    private volatile Dispatcher? _nativeWindowDispatcher;
    private IntPtr _nativeHandle;
    // Requests change under _disposeLock. Only the HWND dispatcher owns the deadline timer.
    private int _visibilityVersion;
    private DispatcherTimer? _visorHideDeadlineTimer;
    private volatile NativeHideCompletion? _nativeHideCompletion;
    internal NativeHideObservation? LastNativeHide => _nativeHideCompletion?.Observation;

    internal enum NativeHideReason { Immediate, FoldCompleted, Deadline }
    internal sealed record NativeHideObservation(NativeHideReason Reason, double ElapsedMilliseconds);
    private sealed record NativeHideCompletion(int Version, double RequestedAt, NativeHideObservation? Observation);

    // An appearance that can keep the HWND shown during a fold needs a message
    // pump that can still hide it while DirectComposition is submitting a frame.
    private void NativeWindowThreadMain()
    {
        _nativeWindowDispatcher = Dispatcher.CurrentDispatcher;
        try
        {
            if (IsDisposeRequested())
            {
                _started.Set();
                return;
            }
            CreateNativeWindow();
            _thread!.Start();
            Dispatcher.Run();
        }
        catch (Exception exception)
        {
            _startupException = exception;
            _started.Set();
            ReleaseNativeWindow();
        }
    }

    private void RunOnNativeWindowThread(Action action)
    {
        var dispatcher = _nativeWindowDispatcher;
        if (dispatcher is null || dispatcher.CheckAccess()) action();
        else dispatcher.BeginInvoke(action, DispatcherPriority.Send);
    }

    private void PauseNativeWindowTimers()
    {
        _hitTraceTimer?.Stop();
        _topmostGuardTimer?.Stop();
    }

    private void StopNativeWindowTimers()
    {
        PauseNativeWindowTimers();
        _hitTraceTimer = _topmostGuardTimer = null;
    }

    private void ReleaseNativeWindow()
    {
        CancelVisorHideDeadline();
        StopNativeWindowTimers();
        _source?.Dispose();
        Volatile.Write(ref _nativeHandle, IntPtr.Zero);
        _source = null;
        _nativeWindowDispatcher?.BeginInvokeShutdown(DispatcherPriority.Send);
    }

    private void UpdateNativeVisibilityDeadline(int version, bool visible, double requestedAt)
    {
        RunOnNativeWindowThread(() =>
        {
            if (_disposed || Volatile.Read(ref _visibilityVersion) != version) return;
            CancelVisorHideDeadline();
            if (visible || _nativeHideCompletion?.Version == version) return;

            // Leave 60 ms for timer/message latency. If the remaining interval is less
            // than a typical Windows timer tick, hide in this dispatcher turn.
            var secondsUntilTimer = requestedAt + MaximumVisibilityHideDelay - VisorNow - 0.060;
            if (secondsUntilTimer <= 0.016)
            {
                HideOnNativeWindowThread(version, requestedAt, NativeHideReason.Deadline);
                return;
            }

            var timer = new DispatcherTimer(DispatcherPriority.Send, _nativeWindowDispatcher!)
            {
                Interval = TimeSpan.FromSeconds(secondsUntilTimer)
            };
            _visorHideDeadlineTimer = timer;
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                HideOnNativeWindowThread(version, requestedAt, NativeHideReason.Deadline);
            };
            timer.Start();
        });
    }

    private void CancelVisorHideDeadline()
    {
        _visorHideDeadlineTimer?.Stop();
        _visorHideDeadlineTimer = null;
    }

    private void RequestNativeHide(int version, double requestedAt, NativeHideReason reason) =>
        RunOnNativeWindowThread(() => HideOnNativeWindowThread(version, requestedAt, reason));

    private void HideOnNativeWindowThread(int version, double requestedAt, NativeHideReason reason)
    {
        lock (_disposeLock)
        {
            if (_disposed || _isVisible || _visibilityVersion != version || _nativeHideCompletion?.Version == version) return;
            CancelVisorHideDeadline();
            var handle = NativeHandle;
            NativeHideObservation? observation = null;
            if (handle != IntPtr.Zero && IsWindowVisible(handle))
            {
                HideNativeWindow(handle);
                observation = new(reason, (VisorNow - requestedAt) * 1000);
            }
            PauseNativeWindowTimers();
            _nativeHideCompletion = new(version, requestedAt, observation);
        }
        _renderDispatcher?.BeginInvoke(() => CompleteVisorHide(version, requestedAt), DispatcherPriority.Send);
    }
}
