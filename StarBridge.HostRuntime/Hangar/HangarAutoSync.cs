using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

internal enum HangarPublicationOutcome { Complete, Retryable, Rejected, Unknown }

/// <summary>One latest committed import for the current session; no stored credentials or blind write replay.</summary>
internal sealed class HangarAutoSync : IDisposable
{
    private sealed record Work(BridgeAccountContext Owner, long Generation, long Revision);
    private readonly object _gate = new();
    private readonly Func<BridgeAccountContext, long, long, CancellationToken, Task<HangarPublicationOutcome>> _publish;
    private readonly Action<long> _changed;
    private readonly Func<TimeSpan, CancellationToken, Task> _delay;
    private readonly Func<BridgeAccountContext, long, long, Func<CancellationToken, Task<HangarPublicationOutcome>>?>? _capturePublication;
    private readonly Lifecycle.AsyncWorkRetirement _retirement = new();
    private Lifecycle.AsyncWorkRetirement.Lease? _pending;
    private Work? _last;
    private Task _running = Task.CompletedTask;
    private bool _disposed;

    internal HangarAutoSync(
        Func<BridgeAccountContext, long, long, CancellationToken, Task<HangarPublicationOutcome>> publish,
        Action<long> changed, Func<TimeSpan, CancellationToken, Task>? delay = null,
        Func<BridgeAccountContext, long, long, Func<CancellationToken, Task<HangarPublicationOutcome>>?>? capturePublication = null)
    { _publish = publish; _changed = changed; _delay = delay ?? Task.Delay; _capturePublication = capturePublication; }

    internal Task Queue(BridgeAccountContext owner, long generation, long revision)
    {
        var publish = _capturePublication is null
            ? token => _publish(owner, generation, revision, token)
            : _capturePublication(owner, generation, revision);
        var work = new Work(owner, generation, revision);
        lock (_gate)
        {
            if (_disposed) return Task.CompletedTask;
            // Capturing consent does local IO before the queue lock. A slower
            // older save must not replace a newer save that already got here.
            if (_last is { } last && last.Owner == owner && last.Generation == generation && last.Revision >= revision)
                return _running;
            _pending?.Cancel();
            _last = work;
            if (publish is null)
            {
                _pending = null;
                return _running = Task.CompletedTask;
            }
            var cancellation = _pending = _retirement.Enter(default)!;
            // Never put even the initial synchronous part of a remote operation
            // on the local save response path.
            return _running = Task.Run(() => Run(work, publish, cancellation));
        }
    }

    private async Task Run(Work work, Func<CancellationToken, Task<HangarPublicationOutcome>> publish,
        Lifecycle.AsyncWorkRetirement.Lease cancellation)
    {
        var token = cancellation.Token;
        try
        {
            var attempt = 0;
            while (!token.IsCancellationRequested)
            {
                var result = await publish(token).ConfigureAwait(false);
                lock (_gate)
                {
                    if (_disposed || _pending != cancellation || token.IsCancellationRequested) return;
                }
                // Subscribers have their own generation guard. Do not call them
                // under the queue lock (account changes take the event lock first).
                if (result == HangarPublicationOutcome.Complete) _changed(work.Generation);
                if (result != HangarPublicationOutcome.Retryable) return;
                // Retry only failures certified to have happened before sending.
                // Each attempt must read fresh consent and the same local revision.
                var seconds = Math.Min(60, 2 * (1 << Math.Min(attempt++, 5)));
                await _delay(TimeSpan.FromSeconds(seconds), token).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception error) when (error is Account.AccountBridgeHostException or BridgeStaleGenerationException or IOException or HttpRequestException) { }
        finally
        {
            lock (_gate) { if (_pending == cancellation) _pending = null; }
            cancellation.Dispose();
        }
    }

    internal void Invalidate(long _ = 0)
    {
        lock (_gate)
        {
            _last = null;
            _pending?.Cancel();
            _pending = null;
        }
    }
    internal Task RetireAsync() { Dispose(); return _retirement.Close(); }
    public void Dispose()
    {
        lock (_gate) { _disposed = true; Invalidate(); }
        _ = _retirement.Close();
    }
}
