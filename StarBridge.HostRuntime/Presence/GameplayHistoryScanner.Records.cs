using StarBridge.HostRuntime.Records;
using static StarBridge.HostRuntime.Presence.CheckedGameLogAccess;

namespace StarBridge.HostRuntime.Presence;

public static partial class GameplayHistoryScanner
{
    private static void ReadDetailedArchive(string path, long length, string handle, DateTimeOffset cutoff, DateTimeOffset now,
        TimeZoneInfo zone, ScanBudget budget, byte[] block, ref byte[] line,
        Action<IReadOnlyList<GameplayRecordChange>> commit)
    {
        // W1 uses its original sharing rules. For W2, verify the entire
        // archive before publishing a batch, then replay the same pinned bytes.
        CheckTree(path, directory: false, budget);
        using var file = OpenChecked(path, directory: false, readContent: true, denyWrites: true);
        using var stream = new FileStream(file, FileAccess.Read, block.Length);
        CheckTree(path, directory: false, budget);
        var session = new Session(handle, cutoff, now);
        var identity = new ArchiveIdentity(handle);
        var damagedIdentity = false;
        var oversizedLine = false;
        ReadLines(stream, length, budget, block, ref line, session.Observe, reportBytes: false,
            positioned: (bytes, offset) =>
            {
                if (bytes.Length > GameplayLogLine.MaximumDetailedBytes)
                {
                    oversizedLine = true;
                    return;
                }
                bytes = GameplayLogLine.Content(bytes, offset);
                if (GameplayLogLine.TryDecode(bytes, out var text))
                    identity.Observe(text, ParseTimestamp(text, out _), now);
                else if (bytes.IndexOf("nickname="u8) >= 0 || bytes.IndexOf("SystemQuit"u8) >= 0)
                    damagedIdentity = true;
            });
        if (session.Finish() is null || !identity.Valid || damagedIdentity || oversizedLine) return;

        stream.Position = 0;
        var changes = new List<GameplayRecordChange>(512);
        var tracker = new GameLogSessionTracker { DetailedRecords = new(changes.Add, zone) };
        ReadLines(stream, length, budget, block, ref line, consume: null, reportBytes: false,
            positioned: (bytes, offset) =>
            {
                bytes = GameplayLogLine.Content(bytes, offset);
                tracker.DetailedSourceLine(bytes);
                if (GameplayLogLine.TryDecode(bytes, out var text) && ParseTimestamp(text, out _) is { } at && at <= now)
                    tracker.Observe(text, offset: offset, stamp: at, record: true);
                if (changes.Count >= 512) Flush();
            }, finalLine: false);
        Flush();

        void Flush()
        {
            if (changes.Count == 0) return;
            commit(changes.ToArray());
            changes.Clear();
        }
    }
}
