namespace StarBridge.HostRuntime.Updates;

// Outside the renamed tree. Windows releases sharing locks when a helper dies;
// the presence of an old lock file never constitutes an active transaction.
internal static class InstalledUpdateClientEntry
{
    internal static FileStream Acquire(string installation) {
        var path = InstalledUpdateFiles.Normalize(installation) + ".starbridge-update.lock";
        InstalledUpdateFiles.Plain(path);
        return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }
}
