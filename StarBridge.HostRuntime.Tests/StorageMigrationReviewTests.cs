using System.Text.Json;
using StarBridge.HostRuntime.Storage;

internal static class StorageMigrationReviewTests
{
    internal static void LiteralPaths()
    {
        var fixture = Path.Combine(Path.GetTempPath(), "starbridge-literal-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fixture);
        try
        {
            // USERNAME is defined on Windows; never substitute its value in the selected folder.
            var bootstrap = Directory.CreateDirectory(Path.Combine(fixture, "bootstrap")).FullName;
            var target = Directory.CreateDirectory(Path.Combine(fixture, "%USERNAME%")).FullName;
            File.WriteAllText(Path.Combine(bootstrap, "data.json"), "retained");
            var check = StorageMigrationDestination.Check(bootstrap, target);
            if (check.RefusalCode is not null || check.Destination != target)
                throw new Exception("Check changed the literal selected folder.");
            var plan = new StorageMigrationPlan(1, Guid.NewGuid().ToString("N"), bootstrap,
                StorageRootLocator.Normalize(bootstrap), StorageRootLocator.Normalize(check.Destination),
                1, 1, Path.Combine(fixture, "client.exe"), 2, 1, Path.Combine(fixture, "host.exe"));
            var path = StorageMigrationPlanFile.Write(bootstrap, plan);
            var read = StorageMigrationPlanFile.Read(path, bootstrap);
            if (read.Destination != target) throw new Exception("Plan expanded a literal path.");
            new StorageMigrationTransaction(bootstrap).Apply(read.Destination);
            if (StorageRootLocator.Read(bootstrap) != target || !File.Exists(Path.Combine(target, "data.json")))
                throw new Exception("Migration locator expanded a literal path.");
            if (StorageMigrationDestination.Check(target, "  " + target + Path.DirectorySeparatorChar + "  ").Destination != target)
                throw new Exception("Check and plan normalization disagree on whitespace or a trailing separator.");

            var pendingBootstrap = Directory.CreateDirectory(Path.Combine(fixture, "pending-bootstrap")).FullName;
            var pendingTarget = Directory.CreateDirectory(Path.Combine(fixture, "pending", "%USERNAME%")).FullName;
            var pendingCheck = StorageMigrationDestination.Check(pendingBootstrap, pendingTarget);
            File.WriteAllText(Path.Combine(pendingBootstrap, HostDataRootPending.FileName), pendingTarget);
            HostDataRootPending.Apply(pendingBootstrap, default, _ => DriveType.Fixed, null);
            var result = new StorageMigrationResultStore(pendingBootstrap).Read();
            if (pendingCheck.Destination != pendingTarget || StorageRootLocator.Read(pendingBootstrap) != pendingTarget ||
                result?.Destination != pendingTarget || result.State != "migrated")
                throw new Exception("Pending and Check disagree on a literal path.");
        }
        finally { Directory.Delete(fixture, recursive: true); }
    }

    internal static void CopyRuleRecovery()
    {
        foreach (var version in new int?[] { null, 1, 2 })
        foreach (var phase in new[] { "copying", "copied" })
        {
            var fixture = Path.Combine(Path.GetTempPath(), "starbridge-copy-rules-" + Guid.NewGuid().ToString("N"));
            var source = Directory.CreateDirectory(Path.Combine(fixture, "bootstrap")).FullName;
            var destination = Directory.CreateDirectory(Path.Combine(fixture, "target")).FullName;
            try
            {
                File.WriteAllText(Path.Combine(source, "data.json"), "data");
                File.Copy(Path.Combine(source, "data.json"), Path.Combine(destination, "data.json"));
                // These names were included by the exact pre-d73012279 rules.
                foreach (var folder in new[] { "MenuBrowser", "HangarReader", "Startup", "Notices" })
                {
                    Directory.CreateDirectory(Path.Combine(source, folder));
                    File.WriteAllText(Path.Combine(source, folder, "cache.bin"), "cache");
                    if (version != 2)
                    {
                        Directory.CreateDirectory(Path.Combine(destination, folder));
                        File.Copy(Path.Combine(source, folder, "cache.bin"), Path.Combine(destination, folder, "cache.bin"));
                    }
                }
                File.WriteAllText(Path.Combine(source, HostDataRootPending.FailedFileName), "marker");
                if (version != 2) File.Copy(Path.Combine(source, HostDataRootPending.FailedFileName),
                    Path.Combine(destination, HostDataRootPending.FailedFileName));
                var journal = new Dictionary<string, object> {
                    ["schemaVersion"] = 1, ["source"] = source, ["destination"] = destination, ["phase"] = phase };
                if (version is { } rules) journal["copyRules"] = rules;
                var journalPath = Path.Combine(source, StorageMigrationTransaction.JournalName);
                File.WriteAllText(journalPath, JsonSerializer.Serialize(journal));
                if (new StorageMigrationTransaction(source).Recover() != "committed" ||
                    StorageRootLocator.Read(source) != destination)
                    throw new Exception("Copy-rule recovery did not commit.");
                using var committed = JsonDocument.Parse(File.ReadAllText(journalPath));
                if (committed.RootElement.GetProperty("phase").GetString() != "committed")
                    throw new Exception("Recovery did not persist committed phase.");
                if (Directory.Exists(Path.Combine(destination, "MenuBrowser")) != (version != 2))
                    throw new Exception("Recovery used the wrong copy rules.");
            }
            finally { Directory.Delete(fixture, recursive: true); }
        }
    }
}
