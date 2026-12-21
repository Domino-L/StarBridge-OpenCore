using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateD3Tests
{
    private static int _passed;
    private static void Check(bool value, string name)
    {
        if (!value) throw new Exception(name);
        _passed++;
        Console.WriteLine("PASS D3 " + name);
    }
    private static void Refused(Action action, string name)
    {
        try { action(); }
        catch (IOException) { Check(true, name); return; }
        catch (UnauthorizedAccessException) { Check(true, name); return; }
        throw new Exception(name + " accepted");
    }
    private sealed class Fixture : IDisposable
    {
        internal readonly string Parent = Path.Combine(Directory.GetCurrentDirectory(), "_d3test-" + Guid.NewGuid().ToString("N"));
        internal string Install => Path.Combine(Parent, "client");
        internal string Root { get; }
        internal string Previous => Path.Combine(Root, "previous");
        internal string Journal => Path.Combine(Root, "installed-state.json");
        internal InstalledUpdatePlan Plan => new(1, Install, "0.7.4.2", Path.Combine(Parent, "data"), 1, 1, 2, 2,
            "installer-" + new string('a', 32) + ".exe");
        internal Fixture()
        {
            Root = Path.Combine(Parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Root);
            Directory.CreateDirectory(Install);
            File.WriteAllText(Path.Combine(Install, "starbridge_flutter.exe"), "old");
        }
        internal void State(Guid? boot, string phase = "installing") => InstalledUpdateFiles.Write(Journal,
            new InstalledUpdateTransaction.State(1, Install, "0.7.4.3", new string('a', 64), phase) { BootId = boot }, true);
        public void Dispose() => Directory.Delete(Parent, true);
    }
    private sealed class Operations(Fixture f, Func<Guid> boot) : IInstalledUpdateOperations
    {
        internal bool FailStart, LockInstallingJournal;
        internal FileStream? JournalLease;
        public bool IsPatch => LockInstallingJournal;
        public Task CopyPreviousAsync(string previous, CancellationToken token)
        {
            JournalLease = new FileStream(f.Journal, FileMode.Open, FileAccess.Read, FileShare.Read);
            return Task.CompletedTask;
        }
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fake");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token)
        {
            Check(new InstalledUpdateTransaction(f.Install, f.Root).Read().BootId == InstalledUpdateBoot.Read(),
                "boot identity durable before installer starts");
            if (FailStart) throw new IOException("injected launch failure before process record");
            return Task.CompletedTask;
        }
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => Task.FromResult(false);
        public Task StopCandidateAsync(CancellationToken token)
        {
            InstalledUpdateWindowsOperations.RequireNoInstaller(f.Plan, f.Root, boot);
            return Task.CompletedTask;
        }
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
    }
    private static async Task InterruptedInstall()
    {
        var current = InstalledUpdateBoot.Read();
        Check(current != Guid.Empty && current == InstalledUpdateBoot.Read(), "kernel boot identity stable");
        foreach (var record in new[] { "missing", "malformed", "write-failed" })
        {
            using var f = new Fixture();
            Directory.Move(f.Install, f.Previous);
            f.State(current);
            var path = Path.Combine(f.Root, "installer-process.json");
            if (record == "malformed") File.WriteAllText(path, "interrupted record");
            if (record == "write-failed") Directory.CreateDirectory(path);
            var tx = new InstalledUpdateTransaction(f.Install, f.Root, silent: true);
            var op = new Operations(f, () => current);
            try { await tx.RecoverAsync(op); throw new Exception("same boot recovery accepted"); }
            catch (Exception error) when (error.Message != "same boot recovery accepted") { Check(Directory.Exists(f.Previous) && !Directory.Exists(f.Install), record + " same boot never moves"); }
            // The injected boot reader models a reboot; no OS setting is changed.
            Check(await tx.RecoverAsync(new Operations(f, Guid.NewGuid)) == "rolled-back", record + " later boot restores");
            Check(File.ReadAllText(Path.Combine(f.Install, "starbridge_flutter.exe")) == "old", record + " old bytes restored");
        }
        using (var f = new Fixture())
        {
            // A recorded installer that has exited still allows recovery without a reboot.
            Directory.Move(f.Install, f.Previous);
            f.State(current);
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "installer-process.json"),
                new { pid = int.MaxValue, startTicks = 1L, path = Path.Combine(f.Root, f.Plan.InstallerName) });
            Check(await new InstalledUpdateTransaction(f.Install, f.Root, silent: true).RecoverAsync(new Operations(f, () => current)) == "rolled-back",
                "exited installer record recovers on the same boot");
        }
        using (var f = new Fixture())
        {
            Func<Guid> unreadable = () => throw new IOException("injected boot query failure");
            Check(InstalledUpdateBoot.TryRead(unreadable) is null, "unreadable boot identity is not an error");
            f.State(current);
            Refused(() => InstalledUpdateWindowsOperations.RequireNoInstaller(f.Plan, f.Root, unreadable), "unreadable boot without a record stays refused");
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "installer-process.json"),
                new { pid = int.MaxValue, startTicks = 1L, path = Path.Combine(f.Root, f.Plan.InstallerName) });
            InstalledUpdateWindowsOperations.RequireNoInstaller(f.Plan, f.Root, unreadable);
            Check(true, "unreadable boot falls back to the exited installer record");
        }
        using (var f = new Fixture())
        {
            f.State(null);
            Refused(() => InstalledUpdateWindowsOperations.RequireNoInstaller(f.Plan, f.Root, Guid.NewGuid), "legacy missing boot proof stays refused");
            f.State(Guid.Empty);
            Refused(() => InstalledUpdateWindowsOperations.RequireNoInstaller(f.Plan, f.Root, Guid.NewGuid), "empty journal boot stays refused");
        }
        using (var f = new Fixture())
        {
            var tx = new InstalledUpdateTransaction(f.Install, f.Root, silent: true);
            try { await tx.ApplyAsync("0.7.4.3", new Operations(f, () => current) { FailStart = true }, _ => Task.CompletedTask); }
            catch (IOException) { }
            Check(tx.Read().Phase == "installing" && Directory.Exists(f.Previous), "launch failure retains durable reboot proof and previous");
            Check(await tx.RecoverAsync(new Operations(f, Guid.NewGuid)) == "rolled-back", "launch failure recovers after reboot");
        }
        using (var f = new Fixture())
        {
            var tx = new InstalledUpdateTransaction(f.Install, f.Root, silent: true);
            var op = new Operations(f, () => current) { LockInstallingJournal = true };
            try {
                try { await tx.ApplyAsync("0.7.4.3", op, _ => Task.CompletedTask); throw new Exception("installing journal lock ignored"); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                Check(tx.Read().Phase == "copying" && Directory.Exists(f.Previous), "installing write failure retains earlier safe journal");
            }
            finally { op.JournalLease?.Dispose(); }
            Check(await tx.RecoverAsync(new Operations(f, () => current)) == "rolled-back", "installing write failure recovers without reboot");
        }
        using (var f = new Fixture())
        {
            // A journal write failure precedes both the move and installer launch.
            Directory.CreateDirectory(f.Journal);
            try { await new InstalledUpdateTransaction(f.Install, f.Root).ApplyAsync("0.7.4.3",
                new Operations(f, () => current), _ => Task.CompletedTask); throw new Exception("journal failure accepted"); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            Check(File.Exists(Path.Combine(f.Install, "starbridge_flutter.exe")) && !Directory.Exists(f.Previous),
                "initial journal write failure leaves original in place");
        }
    }
    private static async Task Junction(string link, string target)
    {
        var start = new ProcessStartInfo("cmd.exe") { UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardOutput = true, RedirectStandardError = true };
        foreach (var arg in new[] { "/d", "/c", "mklink", "/J", link, target }) start.ArgumentList.Add(arg);
        using var process = Process.Start(start)!;
        Console.WriteLine("STARTED_D3_JUNCTION_PID=" + process.Id);
        await process.WaitForExitAsync();
        if (process.ExitCode != 0) throw new IOException("temporary junction creation failed");
    }
    private static async Task Paths()
    {
        using var f = new Fixture();
        var outside = Path.Combine(f.Parent, "outside");
        Directory.CreateDirectory(outside);
        File.WriteAllText(Path.Combine(outside, "sentinel.txt"), "untouched");
        var nested = Path.Combine(f.Install, "nested");
        Directory.CreateDirectory(nested);
        File.WriteAllText(Path.Combine(nested, "payload.txt"), "payload");
        Directory.Move(f.Install, f.Previous);
        var attempts = 0;
        await InstalledDeltaPatch.CopyAsync(f.Previous, f.Install, default, (source, target, _) => {
            // This seam runs immediately before the file open: attempt to replace
            // source, destination and a shared ancestor with a junction.
            foreach (var directory in new[] { Path.GetDirectoryName(source)!, Path.GetDirectoryName(target)!, f.Parent })
            {
                Refused(() => Directory.Move(directory, directory + "-renamed"), "copy ancestor cannot be renamed");
                attempts++;
            }
            File.Copy(source, target);
            return Task.CompletedTask;
        });
        Check(attempts >= 6 && File.ReadAllText(Path.Combine(f.Install, "nested", "payload.txt")) == "payload", "copy under held chains completes");
        Directory.Delete(f.Install, true);
        await InstalledDeltaPatch.CopyAsync(f.Previous, f.Install, default);
        Check(File.ReadAllText(Path.Combine(f.Install, "nested", "payload.txt")) == "payload", "production copy uses checked file handles");
        Directory.CreateDirectory(Path.Combine(f.Install, "_starbridge"));
        FlutterPayloadFile Entry(string name, string value) => new(name, Encoding.UTF8.GetByteCount(value),
            Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value))).ToLowerInvariant());
        InstalledUpdateFiles.Write(Path.Combine(f.Install, "_starbridge", "payload-files-v1.json"), new {
            schemaVersion = 1, files = new[] { Entry("nested/payload.txt", "payload"), Entry("starbridge_flutter.exe", "old") } });
        var reads = 0;
        await InstalledDeltaPatch.VerifyPayloadAsync(f.Install, default, path => {
            Refused(() => Directory.Move(Path.GetDirectoryName(path)!, Path.GetDirectoryName(path)! + "-renamed"),
                "verify ancestor cannot be renamed before read");
            reads++;
        });
        Check(reads == 2, "all payload reads covered by held chains");
        // Replace with a real junction between earlier inspection and the lease.
        // Pin must reject it before any read/write; delete the link itself first.
        var original = nested + "-original";
        Directory.Move(nested, original);
        await Junction(nested, outside);
        try {
            try { await InstalledDeltaPatch.VerifyPayloadAsync(f.Install, default); throw new Exception("verify accepted junction"); }
            catch (IOException) { Check(true, "verify rejects junction inserted before pin"); }
            using var paths = new InstalledUpdatePathLease();
            Refused(() => paths.Directory(nested), "directory handle checks reparse attributes");
        }
        finally { Directory.Delete(nested); Directory.Move(original, nested); }
        // A link at the new destination must never redirect CreateNew outside.
        Directory.Delete(f.Install, true);
        await Junction(f.Install, outside);
        try {
            try { await InstalledDeltaPatch.CopyAsync(f.Previous, f.Install, default); throw new Exception("copy accepted junction"); }
            catch (IOException) { Check(true, "copy rejects destination junction"); }
        }
        finally { Directory.Delete(f.Install); }
        Check(Directory.GetFiles(outside).Length == 1 && File.ReadAllText(Path.Combine(outside, "sentinel.txt")) == "untouched",
            "junction target untouched");
        Check(File.ReadAllText(Path.Combine(f.Previous, "nested", "payload.txt")) == "payload", "previous remains unchanged");
    }
    internal static async Task Verify()
    {
        _passed = 0;
        try {
            await InterruptedInstall();
            await Paths();
            Console.WriteLine($"SUMMARY D3 passed={_passed} failed=0");
        }
        catch { Console.WriteLine($"SUMMARY D3 passed={_passed} failed=1"); throw; }
    }
}