namespace StarBridge.HostRuntime.Updates;

internal static class UpdateTimeBudget
{
    // A round includes v3 -> v2 -> v1, nine manifest addresses at most. The
    // client waits 150 s for a check and 42 min for a download, so every
    // address gets its turn before the client gives up.
    internal static readonly TimeSpan Check = TimeSpan.FromSeconds(140);
    internal static readonly TimeSpan ManifestAttempt = TimeSpan.FromSeconds(15);
    // Each line keeps ten minutes: splitting them would fail slow connections
    // (about 370 MB) that finished before. A manifest lists four at most.
    internal static readonly TimeSpan DownloadAttempt = TimeSpan.FromMinutes(10);
    internal static readonly TimeSpan Preparation = TimeSpan.FromMinutes(41);
}
