namespace StarBridge.HostRuntime.Storage;

/// <summary>S2 bootstrap-owned files stay with the locator, not inside migrated data.</summary>
public static class StorageMigrationFiles
{
    internal const int CurrentCopyRules = 2;

    public static bool IsBootstrapOwned(string relative) => IsBootstrapOwned(relative, CurrentCopyRules);

    internal static bool IsBootstrapOwned(string relative, int copyRules)
    {
        if (copyRules is not (1 or 2)) throw new InvalidDataException("Unsupported migration copy rules.");
        var first = relative.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)[0];
        // Rules 1 match d73012279^ exactly, including the old failed-marker behavior.
        // New migrations keep runner caches and the pending failure marker with bootstrap.
        return (copyRules == 2 && (first.Equals("MenuBrowser", StringComparison.OrdinalIgnoreCase) || first.Equals("HangarReader", StringComparison.OrdinalIgnoreCase) ||
            first.Equals("Startup", StringComparison.OrdinalIgnoreCase) || first.Equals("Notices", StringComparison.OrdinalIgnoreCase) ||
            relative.Equals(HostDataRootPending.FailedFileName, StringComparison.OrdinalIgnoreCase))) ||
            first.Equals("Updates", StringComparison.OrdinalIgnoreCase) || first.Equals("Installer", StringComparison.OrdinalIgnoreCase) ||
            new[] { StorageRootLocator.FileName, "pending-data-root.path", "failed-data-root.path", "desktop-crash.log",
                "desktop-overlay-diagnostics.log", StorageMigrationTransaction.JournalName, StorageMigrationTransaction.LeaseName,
                StorageActivityLease.FileName, StorageMigrationPlanFile.Name, StorageMigrationPlanFile.ResultName }
                .Contains(relative, StringComparer.OrdinalIgnoreCase) ||
            relative.StartsWith(StorageMigrationTransaction.JournalName + ".", StringComparison.OrdinalIgnoreCase) ||
            relative.StartsWith(StorageRootLocator.FileName + ".", StringComparison.OrdinalIgnoreCase);
    }
}
