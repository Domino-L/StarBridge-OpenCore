using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime.Storage;

internal static class StorageStartupPreflightTests
{
    internal static Task AncestorsAreTopDown()
    {
        var root = Path.GetPathRoot(Path.GetTempPath())!;
        var link = Path.Combine(root, "preflight-link");
        var destination = Path.Combine(link, "dead-server", "target");
        foreach (var stop in new[] { "reparse-point", "not-directory", "missing-file", "missing-directory" })
        {
            var probed = new List<string>();
            var result = StorageMigrationDestination.CheckAncestors(destination, path =>
            {
                probed.Add(path);
                if (path == root) return FileAttributes.Directory;
                if (path != link) throw new Exception("Probed below an unsafe/missing ancestor.");
                return stop switch
                {
                    "reparse-point" => FileAttributes.Directory | FileAttributes.ReparsePoint,
                    "not-directory" => FileAttributes.Normal,
                    "missing-file" => throw new FileNotFoundException(),
                    _ => throw new DirectoryNotFoundException()
                };
            });
            if (!probed.SequenceEqual(new[] { root, link }) ||
                result != (stop.StartsWith("missing") ? null : stop))
                throw new Exception("Ancestor walk did not stop at the first boundary.");
        }
        return Task.CompletedTask;
    }

    internal static async Task AbandonDuringBlockedPublish()
    {
        using var fixture = new Fixture();
        using var guard = new StoragePreflightGuard(CancellationToken.None);
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        var lease = new CountingLease();
        guard.Hold(lease);
        guard.Hold(StorageActivityLease.AcquireMigration(fixture.Bootstrap));
        var publishing = Task.Run(() => guard.Publish(() => { entered.Set(); release.Wait(); }));
        if (!entered.Wait(TimeSpan.FromSeconds(3))) throw new Exception("Publish did not start.");
        var watch = Stopwatch.StartNew();
        var abandon = Task.Run(guard.Abandon);
        var returned = await Task.WhenAny(abandon, Task.Delay(TimeSpan.FromSeconds(2))) == abandon;
        watch.Stop();
        try
        {
            if (!returned || watch.Elapsed > TimeSpan.FromSeconds(1))
                throw new Exception("Abandon waited for a blocked publish.");
            if (!guard.Abandoned || !guard.Token.IsCancellationRequested)
                throw new Exception("Abandon did not revoke the worker at once.");
            if (lease.Disposed != 1) throw new Exception("Abandon returned before releasing leases.");
            // The Host takes its writer lease right after a timed-out preflight.
            using (StorageActivityLease.AcquireWriter(fixture.Bootstrap)) { }
        }
        finally { release.Set(); }
        await publishing.WaitAsync(TimeSpan.FromSeconds(3));
        if (lease.Disposed != 1) throw new Exception("Lease was released more than once.");
        var late = false;
        try { guard.Publish(() => late = true); }
        catch (OperationCanceledException) { }
        if (late) throw new Exception("A publish after Abandon committed.");
    }

    private sealed class CountingLease : IDisposable
    {
        internal int Disposed;
        public void Dispose() => Interlocked.Increment(ref Disposed);
    }

    internal static Task AttributeTimeout() => PendingTimeout(blockAttributes: true);
    internal static Task WriteProbeTimeout() => PendingTimeout(blockAttributes: false);

    private static async Task PendingTimeout(bool blockAttributes)
    {
        using var fixture = new Fixture();
        var pending = Path.Combine(fixture.Bootstrap, HostDataRootPending.FileName);
        File.WriteAllText(pending, fixture.Target);
        var hash = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(pending)));
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        var finished = Signal();
        var recorded = Signal();
        void Block() { entered.Set(); release.Wait(); }
        var watch = Stopwatch.StartNew();
        var startup = StorageStartupPreflight.RunAsync(fixture.Bootstrap, TimeSpan.FromMilliseconds(200),
            writeProbe: _ => { if (!blockAttributes) Block(); },
            attributeProbe: path =>
            {
                if (blockAttributes && path == Path.GetPathRoot(fixture.Target)) Block();
                return File.GetAttributes(path);
            }, workerFinished: () => finished.TrySetResult(), timeoutRecorded: () => recorded.TrySetResult());
        try
        {
            if (await startup.WaitAsync(TimeSpan.FromSeconds(3)) != "preflight-timeout" ||
                watch.Elapsed > TimeSpan.FromSeconds(2) || !entered.IsSet)
                throw new Exception("Startup did not leave its blocked worker within the deadline tolerance.");
            await recorded.Task.WaitAsync(TimeSpan.FromSeconds(3));
            AssertUnchanged(fixture);
            if (File.ReadAllText(Path.Combine(fixture.Bootstrap, HostDataRootPending.FailedFileName)) != hash)
                throw new Exception("Timeout did not quarantine the exact pending SHA-256.");
            var timeout = new StorageMigrationResultStore(fixture.Bootstrap).Read();
            if (timeout?.RefusalCode != "preflight-timeout") throw new Exception("Missing timeout result.");
            release.Set();
            await finished.Task.WaitAsync(TimeSpan.FromSeconds(3));
            AssertUnchanged(fixture);
            if (new StorageMigrationResultStore(fixture.Bootstrap).Read()?.Nonce != timeout.Nonce)
                throw new Exception("Late worker overwrote timeout result.");
            // The unchanged request is skipped before any destination probe.
            HostDataRootPending.Apply(fixture.Bootstrap, default, _ => throw new Exception("Retried drive probe"),
                _ => throw new Exception("Retried write probe"));
            AssertUnchanged(fixture);
        }
        finally
        {
            release.Set();
            await finished.Task.WaitAsync(TimeSpan.FromSeconds(3));
            await recorded.Task.WaitAsync(TimeSpan.FromSeconds(3));
        }
    }

    internal static Task RecoveryLocatorTimeout() => RecoveryTimeout(locatorAlreadySwitched: false);
    internal static Task RecoveryJournalTimeout() => RecoveryTimeout(locatorAlreadySwitched: true);

    private static async Task RecoveryTimeout(bool locatorAlreadySwitched)
    {
        using var fixture = new Fixture();
        Directory.CreateDirectory(fixture.Target);
        File.WriteAllText(Path.Combine(fixture.Bootstrap, "fixture.json"), "same");
        File.WriteAllText(Path.Combine(fixture.Target, "fixture.json"), "same");
        var journal = Path.Combine(fixture.Bootstrap, StorageMigrationTransaction.JournalName);
        var content = JsonSerializer.Serialize(new { schemaVersion = 1, source = fixture.Bootstrap,
            destination = fixture.Target, phase = "copied", copyRules = 2 });
        File.WriteAllText(journal, content);
        if (locatorAlreadySwitched) StorageRootLocator.Write(fixture.Bootstrap, fixture.Target);
        using var entered = new ManualResetEventSlim();
        using var release = new ManualResetEventSlim();
        var finished = Signal();
        var recorded = Signal();
        var watch = Stopwatch.StartNew();
        var startup = StorageStartupPreflight.RunAsync(fixture.Bootstrap, TimeSpan.FromMilliseconds(200),
            beforeRecoveryCommit: () => { entered.Set(); release.Wait(); },
            workerFinished: () => finished.TrySetResult(), timeoutRecorded: () => recorded.TrySetResult());
        try
        {
            if (await startup.WaitAsync(TimeSpan.FromSeconds(3)) != "preflight-timeout" ||
                watch.Elapsed > TimeSpan.FromSeconds(2) || !entered.IsSet)
                throw new Exception("Recovery consumed the startup connection window.");
            // A blocked recovery used to retain the exclusive activity lease.
            using (StorageActivityLease.AcquireWriter(fixture.Bootstrap)) { }
            await recorded.Task.WaitAsync(TimeSpan.FromSeconds(3));
            release.Set();
            await finished.Task.WaitAsync(TimeSpan.FromSeconds(3));
            if (File.ReadAllText(journal) != content || StorageRootLocator.Read(fixture.Bootstrap) !=
                (locatorAlreadySwitched ? fixture.Target : fixture.Bootstrap))
                throw new Exception("Abandoned recovery published a locator or journal.");
            if (StorageMigrationRecovery.RecoverPending(fixture.Bootstrap) != "committed")
                throw new Exception("Retained recovery journal cannot be retried next startup.");
        }
        finally
        {
            release.Set();
            await finished.Task.WaitAsync(TimeSpan.FromSeconds(3));
            await recorded.Task.WaitAsync(TimeSpan.FromSeconds(3));
        }
    }

    internal static async Task SuccessfulStartup()
    {
        using var fixture = new Fixture();
        File.WriteAllText(Path.Combine(fixture.Bootstrap, HostDataRootPending.FileName), fixture.Target);
        if (await StorageStartupPreflight.RunAsync(fixture.Bootstrap, TimeSpan.FromSeconds(3)) != "completed" ||
            StorageRootLocator.Read(fixture.Bootstrap) != fixture.Target ||
            new StorageMigrationResultStore(fixture.Bootstrap).Read()?.State != "migrated")
            throw new Exception("Successful preflight no longer selects the prepared root.");
    }

    private static TaskCompletionSource Signal() => new(TaskCreationOptions.RunContinuationsAsynchronously);
    private static void AssertUnchanged(Fixture fixture)
    {
        if (StorageRootLocator.Read(fixture.Bootstrap) != fixture.Bootstrap ||
            File.Exists(Path.Combine(fixture.Bootstrap, StorageRootLocator.FileName)) || Directory.Exists(fixture.Target))
            throw new Exception("Timed out pending worker changed the current root or created the target.");
    }

    private sealed class Fixture : IDisposable
    {
        private readonly string _root = Path.Combine(Path.GetTempPath(), "starbridge-preflight-" + Guid.NewGuid().ToString("N"));
        internal string Bootstrap { get; }
        internal string Target { get; }
        internal Fixture()
        {
            Bootstrap = Directory.CreateDirectory(Path.Combine(_root, "bootstrap")).FullName;
            Target = Path.Combine(_root, "target");
        }
        public void Dispose() => Directory.Delete(_root, recursive: true);
    }
}
