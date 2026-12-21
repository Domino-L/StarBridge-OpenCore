using System.Runtime.InteropServices;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    private const int ThreadModeBackgroundBegin = 0x00010000;
    private const int ThreadModeBackgroundEnd = 0x00020000;

    [DllImport("kernel32.dll")]
    private static extern nint GetCurrentThread();

    [DllImport("kernel32.dll")]
    private static extern bool SetThreadPriority(nint thread, int priority);

    private void StartCatchUpThread(ImportJob job, Action run)
    {
        void Failed()
        {
            lock (_gate)
            {
                job.Refused = "unavailable";
                job.Running = false;
                job.Stop.Dispose();
            }
        }

        void Worker()
        {
            try
            {
                var background = OperatingSystem.IsWindows() &&
                    SetThreadPriority(GetCurrentThread(), ThreadModeBackgroundBegin);
                try
                {
                    Thread.CurrentThread.Priority = ThreadPriority.Lowest;
                    run();
                }
                finally
                {
                    if (background) SetThreadPriority(GetCurrentThread(), ThreadModeBackgroundEnd);
                }
            }
            // An uncaught exception on a dedicated thread would terminate the host.
            catch (Exception) { Failed(); }
        }

        try { new Thread(Worker) { IsBackground = true, Name = "Journal catch-up" }.Start(); }
        catch (Exception) { Failed(); }
    }

    private sealed class GameStartedException : Exception;

    private void ScanCatchUp(Entry entry, ImportJob job, Func<bool> gameRunning, Action check,
        CatchUpLogs seen, Action<GameplayHistoryScanner.ArchiveCheckpoints> scan,
        Action<string, long, DateTimeOffset?, DateTimeOffset?> completed)
    {
        var nextProbe = 0L;
        void Probe()
        {
            if (gameRunning()) throw new GameStartedException();
            nextProbe = Environment.TickCount64 + 250;
        }
        bool Skip(string path, long length)
        {
            if (!seen.Pending.Contains(CatchUpLogs.Key(path, length))) return true;
            Probe();
            return false;
        }
        void CheckBlock()
        {
            if (Environment.TickCount64 >= nextProbe) Probe();
        }

        var checkpoints = new GameplayHistoryScanner.ArchiveCheckpoints(Skip, completed, CheckBlock);
        while (true)
        {
            check();
            if (gameRunning())
            {
                lock (_gate) job.WaitingForGame = true;
                job.Stop.Token.WaitHandle.WaitOne(TimeSpan.FromSeconds(1));
                continue;
            }
            lock (_gate)
            {
                job.Stop.Token.ThrowIfCancellationRequested();
                job.WaitingForGame = false;
                if (!CanUse(entry.Owner) || !entry.Writable && !Begin(entry)) throw new OperationCanceledException();
            }
            try
            {
                scan(checkpoints);
                return;
            }
            // Release the file and pinned directories. Waiting never consumes a scan budget.
            // Only an unfinished file may replay, using the existing event receipts.
            catch (GameStartedException) { }
        }
    }
}
