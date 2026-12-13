using System.Diagnostics;
using StarBridge.HostRuntime.Account;

internal static partial class FirstUseUnreadableModeTests
{
    private const string AuthorityLockReady = "AUTHORITY_LOCK_READY";

    internal static async Task<int> HoldAuthorityLockChild(string root)
    {
        try
        {
            var temporaryRoot = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath())) +
                Path.DirectorySeparatorChar;
            if (!Path.GetFullPath(root).StartsWith(temporaryRoot, StringComparison.OrdinalIgnoreCase))
                return 97;
            using var lease = SignInAuthority.AcquireFileLock(root);
            Console.WriteLine(AuthorityLockReady);
            Console.Out.Flush();
            // Only the parent terminates this holder: no cooperative release or timer expiry.
            await Task.Delay(Timeout.InfiniteTimeSpan);
            GC.KeepAlive(lease);
            return 0;
        }
        catch
        {
            Console.Error.WriteLine("FAIL authority lock holder");
            return 1;
        }
    }

    internal static async Task AuthorityLockHolderKilled()
    {
        var root = Path.Combine(Path.GetTempPath(), "StarBridge-authority-lock-kill-" + Guid.NewGuid().ToString("N"));
        var lockPath = Path.Combine(root, "manual-sign-in-authority.v1.lock");
        using var child = new Process();
        var started = false;
        int? childPid = null;
        try
        {
            var executable = Environment.ProcessPath ?? throw new InvalidOperationException("Missing test executable");
            child.StartInfo = new ProcessStartInfo(executable)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            // dotnet <test assembly> and the generated apphost both run this same test program.
            if (string.Equals(Path.GetFileNameWithoutExtension(executable), "dotnet", StringComparison.OrdinalIgnoreCase))
                child.StartInfo.ArgumentList.Add(typeof(FirstUseUnreadableModeTests).Assembly.Location);
            child.StartInfo.ArgumentList.Add("--hold-authority-lock");
            child.StartInfo.ArgumentList.Add(root);
            started = child.Start();
            Check(started, "The authority lock holder must start");
            childPid = child.Id;
            var stderr = child.StandardError.ReadToEndAsync();
            var ready = await child.StandardOutput.ReadLineAsync().WaitAsync(FirstUseTestWait.Bound);
            Check(ready == AuthorityLockReady && !child.HasExited,
                "The child must signal readiness only after acquiring the production authority lock");

            var contended = false;
            try { using var unexpected = SignInAuthority.AcquireFileLock(root); }
            catch (IOException error) when ((error.HResult & 0xFFFF) is 32 or 33) { contended = true; }
            Check(contended && !child.HasExited, "A living child must prevent a second production lock acquisition");
            Check(File.Exists(lockPath), "The holder must create the persistent lock file");

            var elapsed = Stopwatch.StartNew();
            child.Kill(entireProcessTree: true);
            await child.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(2));
            Check(File.Exists(lockPath), "Killing the holder must leave the lock file on disk");
            using (var acquired = SignInAuthority.AcquireFileLock(root))
            {
                Check(elapsed.Elapsed < TimeSpan.FromSeconds(2),
                    "The parent must acquire the production lock within 2 seconds after holder death");
                Check(File.Exists(lockPath), "An existing lock file must not prevent acquisition after holder death");
            }
            await stderr.WaitAsync(FirstUseTestWait.Bound);
        }
        finally
        {
            // Only this Process, started above and identified by its recorded PID, may be killed.
            try
            {
                if (started && childPid == child.Id)
                {
                    if (!child.HasExited)
                    {
                        try { child.Kill(entireProcessTree: true); }
                        catch (InvalidOperationException) when (child.HasExited) { }
                    }
                    await child.WaitForExitAsync().WaitAsync(FirstUseTestWait.Bound);
                }
            }
            finally
            {
                if (Directory.Exists(root)) Directory.Delete(root, recursive: true);
            }
        }
    }
}
