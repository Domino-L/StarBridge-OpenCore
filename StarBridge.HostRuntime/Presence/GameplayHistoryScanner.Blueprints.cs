using static StarBridge.HostRuntime.Presence.CheckedGameLogAccess;

namespace StarBridge.HostRuntime.Presence;

internal sealed record BlueprintArchiveResult(BlueprintReceipt[] Records, int FilesScanned, int FilesSkipped);

public static partial class GameplayHistoryScanner
{
    internal static BlueprintArchiveResult ScanBlueprints(string gameLogPath, string verifiedHandle,
        CancellationToken token = default, Action<GameplayHistoryProgress>? progress = null)
    {
        var budget = new ScanBudget(TimeProvider.System, token, progress);
        budget.Check();
        if (!OperatingSystem.IsWindows()) throw Error("unavailable");
        var path = ValidatePath(gameLogPath);
        if (string.IsNullOrWhiteSpace(verifiedHandle) || verifiedHandle.Length > 256 || verifiedHandle.Any(char.IsControl))
            throw Error("empty");
        var now = DateTimeOffset.UtcNow;
        using var scope = DiscoverArchives(path, budget, skipUnreadable: true, includeCurrent: true);
        var all = new List<BlueprintReceipt>();
        var block = new byte[16 * 1024];
        var line = new byte[64 * 1024];
        var skipped = 0;
        budget.Report(new("scanning", 0, scope.Files.Count, 0, scope.TotalBytes), force: true);
        foreach (var file in scope.Files)
        {
            budget.Check();
            var identity = new ArchiveIdentity(verifiedHandle.Trim());
            var pending = new List<BlueprintReceipt>();
            BlueprintReceipt.Pending? header = null;
            try
            {
                if (file.Length < 0) throw new IOException();
                void Observe(string text)
                {
                    var stamp = ParseTimestamp(text, out _);
                    identity.Observe(text, stamp, now);
                    if (BlueprintReceipt.Finish(ref header, text, stamp) is { } previous)
                        pending.Add(previous);
                    if (BlueprintReceipt.Observe(ref header, text, stamp <= now ? stamp : null) is { } receipt)
                        pending.Add(receipt);
                }
                if (file.Path == path)
                {
                    // The live log may have grown since discovery. Pin its length at open.
                    CheckTree(path, directory: false, budget);
                    using var handle = OpenChecked(path, directory: false, readContent: true);
                    using var stream = new FileStream(handle, FileAccess.Read, block.Length);
                    var length = stream.Length;
                    if (length != file.Length)
                        budget.Report(new("scanning", 0, scope.Files.Count, 0,
                            checked(scope.TotalBytes - file.Length + length)), force: true);
                    ReadLines(stream, length, budget, block, ref line, Observe, reportBytes: true, finalLine: false);
                    CheckTree(path, directory: false, budget);
                }
                else ReadArchiveLines(file.Path, file.Length, budget, block, ref line, Observe);
                if (identity.Valid) all.AddRange(pending);
                else skipped++;
            }
            catch (Exception e) when (ReadError(e)) { skipped++; }
            finally { budget.FileFinished(); }
        }
        budget.Check();
        return new(all.OrderBy(r => r.At).ToArray(), scope.Files.Count, skipped);
    }
}
