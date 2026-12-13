using System.Security.Cryptography;
using System.Text;
using StarBridge.HostRuntime.Storage;

internal static class HostDataRootPendingResilienceTests
{
    internal static void Verify()
    {
        var passed = 0;
        foreach (var mode in new[] { "bootstrap-only", "read-only", "locked", "locked-success", "locked-invalid",
            "marker-failure", "result-failure", "invalid-result-failure", "caller-cancel", "changed-pending", "locked-oversized" })
        {
            var fixture = Path.Combine(Path.GetTempPath(), "starbridge-pending-resilience-" + Guid.NewGuid().ToString("N"));
            var bootstrap = Path.Combine(fixture, "bootstrap");
            var destination = Path.Combine(fixture, "destination");
            Directory.CreateDirectory(bootstrap);
            var pending = Path.Combine(bootstrap, HostDataRootPending.FileName);
            var marker = Path.Combine(bootstrap, HostDataRootPending.FailedFileName);
            FileStream? locked = null;
            try
            {
                if (mode == "bootstrap-only")
                {
                    foreach (var name in new[] { "MenuBrowser", "HangarReader", "Startup", "Notices", "Installer", "Updates" })
                    {
                        Directory.CreateDirectory(Path.Combine(bootstrap, name));
                        File.WriteAllText(Path.Combine(bootstrap, name, "keep"), "bootstrap");
                    }
                    StorageRootLocator.Write(bootstrap, bootstrap);
                    File.WriteAllText(marker, "old marker");
                }
                var fresh = mode is "bootstrap-only" or "locked-success" or "changed-pending";
                if (!fresh) File.WriteAllText(Path.Combine(bootstrap, "product.json"), "retained");
                File.WriteAllText(pending, destination, new UTF8Encoding(false));
                if (mode is "locked-invalid" or "invalid-result-failure") File.WriteAllBytes(pending, [0xff, 0xfe, 0xff]);
                if (mode == "locked-oversized")
                {
                    using var oversized = File.Create(pending);
                    oversized.SetLength(64L * 1024 * 1024);
                }
                if (mode == "changed-pending") File.WriteAllText(marker, "different hash");
                if (mode == "read-only") File.SetAttributes(pending, FileAttributes.ReadOnly);
                if (mode is "result-failure" or "invalid-result-failure")
                    Directory.CreateDirectory(Path.Combine(bootstrap, StorageMigrationPlanFile.ResultName));
                if (mode == "marker-failure") Directory.CreateDirectory(marker);
                if (mode is "locked" or "locked-success" or "locked-invalid" or "marker-failure" or "locked-oversized")
                    locked = new FileStream(pending, FileMode.Open, FileAccess.Read, FileShare.Read);
                using var caller = new CancellationTokenSource();
                if (mode == "caller-cancel") caller.Cancel();
                var canceled = false;
                try { HostDataRootPending.Apply(bootstrap, caller.Token, _ => DriveType.Fixed, null); }
                catch (OperationCanceledException) when (mode == "caller-cancel") { canceled = true; }
                if (canceled != (mode == "caller-cancel")) throw new Exception("Caller cancellation changed.");
                if (StorageRootLocator.Read(bootstrap) != (fresh ? destination : bootstrap))
                    throw new Exception("Wrong active root: " + mode);
                if (!fresh && (Directory.Exists(destination) || File.ReadAllText(Path.Combine(bootstrap, "product.json")) != "retained"))
                    throw new Exception("Product data changed: " + mode);
                if (mode == "bootstrap-only")
                    foreach (var name in new[] { "MenuBrowser", "HangarReader", "Startup", "Notices", "Installer", "Updates" })
                        if (!File.Exists(Path.Combine(bootstrap, name, "keep")) || Directory.Exists(Path.Combine(destination, name)))
                            throw new Exception("Bootstrap data moved.");
                if (mode is not ("result-failure" or "invalid-result-failure" or "caller-cancel"))
                {
                    var result = new StorageMigrationResultStore(bootstrap).Read();
                    var code = mode is "locked-invalid" or "locked-oversized" ? "invalid-pending" : fresh ? null : "use-settings-migration";
                    if (result?.State != (fresh ? "migrated" : "migration-failed") || result.RefusalCode != code)
                        throw new Exception("Wrong result: " + mode);
                    if (locked is not null && mode != "marker-failure")
                    {
                        var expected = mode == "locked-oversized"
                            ? "invalid:" + File.GetLastWriteTimeUtc(pending).Ticks + ":" + new FileInfo(pending).Length
                            : Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(pending)));
                        if (File.ReadAllText(marker) != expected) throw new Exception("Pending hash marker missing.");
                        new StorageMigrationResultStore(bootstrap).Acknowledge(result.Nonce);
                        HostDataRootPending.Apply(bootstrap, default, _ => throw new Exception("Retried validation."), null);
                        if (new StorageMigrationResultStore(bootstrap).Read() is not null ||
                            StorageRootLocator.Read(bootstrap) != (fresh ? destination : bootstrap))
                            throw new Exception("Consumed locked pending was retried.");
                    }
                }
                if (locked is null && File.Exists(pending)) throw new Exception("Pending was not deleted.");
                passed++;
            }
            finally
            {
                locked?.Dispose();
                if (File.Exists(pending)) File.SetAttributes(pending, FileAttributes.Normal);
                var absolute = Path.GetFullPath(fixture);
                var prefix = Path.Combine(Path.GetFullPath(Path.GetTempPath()), "starbridge-pending-resilience-");
                if (!absolute.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
                    !Guid.TryParseExact(Path.GetFileName(absolute)[^32..], "N", out _))
                    throw new InvalidOperationException("Unexpected resilience fixture cleanup path.");
                Directory.Delete(absolute, recursive: true);
            }
        }
        Console.WriteLine($"PASS HostDataRoot pending resilience: {passed} passed, 0 failed");
    }
}
