using System.Diagnostics;

namespace StarBridge.HostRuntime.Storage;

/// <summary>Storage preflight gets a separate budget within Flutter's 45 second
/// connection window. An abandoned worker may finish reads, but cannot publish.</summary>
public static class StorageStartupPreflight
{
    public static Task<string> RunAsync(string bootstrap, CancellationToken cancellation = default,
        string? installDirectory = null) => RunAsync(bootstrap, TimeSpan.FromSeconds(15), cancellation, installDirectory);

    internal static async Task<string> RunAsync(string bootstrap, TimeSpan limit,
        CancellationToken cancellation = default, string? installDirectory = null,
        Action<string>? writeProbe = null, Func<string, FileAttributes>? attributeProbe = null,
        Action? beforeRecoveryCommit = null, Action? workerFinished = null, Action? timeoutRecorded = null)
    {
        var guard = new StoragePreflightGuard(cancellation);
        var worker = Task.Run(() =>
        {
            try
            {
                StorageMigrationRecovery.RecoverPending(bootstrap, guard.Token, guard, beforeRecoveryCommit);
                guard.Check();
                HostDataRootPending.Apply(bootstrap, guard.Token, null, writeProbe, installDirectory,
                    preflight: guard, attributeProbe: attributeProbe);
            }
            catch (OperationCanceledException) when (guard.Abandoned) { }
            finally { workerFinished?.Invoke(); }
        }, CancellationToken.None);
        if (await Task.WhenAny(worker, Task.Delay(limit, cancellation)).ConfigureAwait(false) == worker)
        {
            using (guard) await worker.ConfigureAwait(false);
            return "completed";
        }

        guard.Abandon();
        // Observe late faults and dispose only after the worker has stopped using
        // its token. Do not await potentially uninterruptible filesystem calls.
        _ = worker.ContinueWith(completed => { _ = completed.Exception; guard.Dispose(); },
            CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        cancellation.ThrowIfCancellationRequested();
        Trace.TraceWarning("Storage startup preflight-timeout; recovery journal retained for next startup.");
        // Even bookkeeping can encounter a stalled disk. It must not consume
        // the remaining pipe connection budget after the preflight deadline.
        _ = Task.Run(() =>
        {
            try { HostDataRootPending.RecordPreflightTimeout(bootstrap); }
            finally { timeoutRecorded?.Invoke(); }
        });
        return "preflight-timeout";
    }
}
