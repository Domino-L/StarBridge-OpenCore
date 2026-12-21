namespace StarBridge.HostRuntime.Updates;

internal sealed record SilentUpdateGuards(bool GameRunning = false, bool OverlayOpen = false,
    bool UnsavedDraft = false, bool TradeSubmitting = false, bool LowBattery = false,
    bool UnfinishedTransaction = false, bool SessionEnding = false)
{
    internal bool AllowsInstall => !(GameRunning || OverlayOpen || UnsavedDraft || TradeSubmitting ||
        LowBattery || UnfinishedTransaction || SessionEnding);
}

internal static class SilentUpdatePolicy
{
    // Ten seconds for preparation + receipt; existing handoff cleanup may spend
    // up to another five seconds proving its own helper stopped.
    private static readonly AsyncLocal<long?> ExitDeadline = new();
    internal static long? CurrentDeadline => ExitDeadline.Value;
    internal static readonly TimeSpan HandoffBudget = TimeSpan.FromSeconds(10);
    internal static readonly TimeSpan ReadyLifetime = TimeSpan.FromDays(7);

    internal static async Task RunBoundedAsync(Func<CancellationToken, Task> attempt, CancellationToken cancellation,
        TimeSpan? preparationBudget = null, TimeSpan? exitBudget = null)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(preparationBudget ?? HandoffBudget);
        // Put even synchronous filesystem/process observations off the exit
        // caller. A timed-out attempt retains its cancelled token and cannot
        // launch a helper later (StartInstalledAsync checks that token).
        var token = deadline.Token;
        var expires = System.Diagnostics.Stopwatch.GetTimestamp() + (long)((preparationBudget ?? HandoffBudget).TotalSeconds * System.Diagnostics.Stopwatch.Frequency);
        var work = Task.Run(async () => {
            ExitDeadline.Value = expires;
            try { await attempt(token); } finally { ExitDeadline.Value = null; }
        }, CancellationToken.None);
        try { await work.WaitAsync(exitBudget ?? TimeSpan.FromSeconds(15), cancellation); }
        catch (Exception error)
        {
            deadline.Cancel();
            AutoUpdateDiagnostics.Write("step=silent-exit failure=" + error.GetType().Name);
            _ = work.ContinueWith(task => { _ = task.Exception; }, CancellationToken.None,
                TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        }
    }

    internal static async Task HandoffIfAllowedAsync(Func<CancellationToken, Task<bool>> allows,
        Func<CancellationToken, Task> handoff, CancellationToken token)
    {
        if (!await allows(token)) return;
        token.ThrowIfCancellationRequested();
        await handoff(token);
    }

    internal static async Task VerifyPackageAsync(Stream package, AutoUpdateReady ready,
        Func<CancellationToken, Task> publisher, CancellationToken token)
    {
        if (package.Length != ready.Bytes || !System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(
            await System.Security.Cryptography.SHA256.HashDataAsync(package, token), Convert.FromHexString(ready.Sha256)))
            throw new InvalidDataException("silent-package-integrity");
        await publisher(token);
        token.ThrowIfCancellationRequested();
    }

    // No network on exit: a ready record is usable only against the latest accepted
    // signed payload. A newer pause/block/release invalidates the cached decision.
    internal static FlutterUpdateChannelRelease RequireReady(AutoUpdateReady ready, AutoUpdatePreferences state,
        string currentVersion, IReadOnlyDictionary<string, string> keys, DateTimeOffset now)
    {
        FlutterDeltaUpdates.RequireHelperCapability(ready.Patch, currentVersion);
        if (!state.Enabled || ready.ReadyGeneration != state.ReadyGeneration ||
            ready.PreparedAt > now || now - ready.PreparedAt > ReadyLifetime)
            throw new InvalidDataException("silent-ready-expired");
        var manifest = FlutterInstallerManifestV3.Read(Convert.FromBase64String(ready.ManifestBase64));
        manifest.Verify("windows-x64", keys);
        if (manifest.ReadIssuedAt() != state.LastSeenIssuedAt || manifest.PayloadSha256() != state.LastSeenPayloadSha256)
            throw new InvalidDataException("silent-ready-stale-manifest");
        var release = FlutterAutoUpdateDecision.SelectRelease(manifest, state.TestChannel);
        if (release is null || release.Paused || release.RolloutPercent == 0 ||
            release.Version != ready.Version ||
            ApplicationUpdateVersion.Parse(release.Version) <= ApplicationUpdateVersion.ParseInstalled(currentVersion) ||
            ApplicationUpdateVersion.ParseInstalled(currentVersion) < ApplicationUpdateVersion.Parse(release.AutoInstallFrom) ||
            manifest.BlockedVersions.Concat(state.BlockedVersions).Any(v =>
                ApplicationUpdateVersion.Parse(v) == ApplicationUpdateVersion.Parse(ready.Version)))
            throw new InvalidDataException("silent-ready-ineligible");
        if (ready.Patch is not null) {
            if (state.PatchFailedVersions.Any(v => ApplicationUpdateVersion.Parse(v) == ApplicationUpdateVersion.Parse(ready.Version)))
                throw new InvalidDataException("silent-patch-previously-failed");
            var patch = InstalledDeltaPatch.Verify(ready.Patch, release, currentVersion, keys, now);
            release = release with { DownloadUrls = patch.DownloadUrls, DownloadSha256 = patch.DownloadSha256, DownloadBytes = patch.DownloadBytes };
        }
        if (release.DownloadSha256 != ready.Sha256 || release.DownloadBytes != ready.Bytes) throw new InvalidDataException("silent-package-changed");
        if (state.SilentInstallFailures.Contains(AutoUpdateStore.PackageKey(ready.Version, ready.Sha256)))
            throw new InvalidDataException("silent-package-previously-failed");
        return release;
    }
}
