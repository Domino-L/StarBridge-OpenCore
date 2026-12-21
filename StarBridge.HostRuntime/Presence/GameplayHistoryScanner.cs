using StarBridge.HostRuntime.Records;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using static StarBridge.HostRuntime.Presence.CheckedGameLogAccess;

namespace StarBridge.HostRuntime.Presence;

public record GameplayHistoryPreview(long Seconds, int Sessions, int IncompleteSessions, int SkippedFiles);
public sealed record GameplayHistoryProgress(string Phase, int ProcessedFiles, int TotalFiles,
    long ReadBytes, long TotalBytes)
{
    internal int DetailedFilesSkipped { get; init; }
}

/// <summary>
/// Read-only preview of top-level logbackups/*.log beside a local Game.log.
/// Like the WPF importer, each file supplies one first/last timestamp interval,
/// clipped at the recording cutoff; distinct intervals count as sessions while
/// their union supplies seconds (rounded away from zero).
/// </summary>
/// <remarks>
/// UTF-8 (optional BOM), CR/LF/CRLF and a final unterminated line are supported.
/// Like WPF, malformed bytes in ordinary text are replaced rather than rejecting
/// the entire archive file. Identity and timestamp evidence must still be valid.
/// Missing/foreign/ambiguous identities and invalid sessions are skipped.
/// Duplicate intervals are complete only if every copy reports a clean exit.
/// Like WPF, archive count/size and elapsed time do not reject valid history.
/// Files stream sequentially; memory holds one line and the interval index, not
/// complete files. Cancellation is checked between read blocks and lines.
/// Windows directory handles pin ancestors against rename/replacement during the
/// scan; files are opened with OPEN_REPARSE_POINT and verified by handle.
/// Only each file's initial length is read; concurrent in-place writes are not an
/// atomic snapshot. Read handles briefly prevent rename/deletion of scanned files.
/// Cancellation throws OperationCanceledException. Cancellation is cooperative:
/// it cannot interrupt an OS filesystem call already in progress.
/// GameplayTimeException codes: gameplay.history_path (unsafe input),
/// gameplay.history_empty (no attributable duration), gameplay.history_unavailable
/// (filesystem unavailable), gameplay.history_limit (regex timeout only).
/// </remarks>
public static partial class GameplayHistoryScanner
{
    private static readonly TimeSpan MaximumSessionLength = TimeSpan.FromHours(24);
    private static readonly UTF8Encoding Utf8 = new(false, false);

    // Canonical PlayerOnline rule from RegexLogEventParser, with token boundaries.
    // A nickname alone (chat, party, ship owner, etc.) is not local identity evidence.
    private static readonly Regex Identity = new(
        """\bnickname="(?<player>[^"]+)"\s+playerGEID\b\s*=?\s*"?(?<playerId>\d+)?""",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.NonBacktracking,
        TimeSpan.FromMilliseconds(100));
    private static readonly string[] TimestampFormats =
    [
        "yyyy-MM-dd'T'HH:mm:ssK", "yyyy-MM-dd'T'HH:mm:ss.FFFFFFFK"
    ];

    public static GameplayHistoryPreview Scan(string gameLogPath, string verifiedHandle,
        DateTimeOffset cutoff, CancellationToken cancellation = default,
        Action<GameplayHistoryProgress>? progress = null) =>
        ScanWithProgress(gameLogPath, verifiedHandle, cutoff, cancellation, TimeProvider.System, progress);

    internal sealed record ArchiveCheckpoints(Func<string, long, bool> Skip,
        Action<string, long, DateTimeOffset?, DateTimeOffset?> Completed, Action CheckBlock);

    // Same verified first/last timestamps and cutoff as the cumulative preview.
    // The archive name and exact times are transient inputs to the local recorder.
    internal static void ScanIntervals(string path, string handle, DateTimeOffset cutoff, CancellationToken token,
        Action<GameplayHistoryProgress> progress, Action<string, DateTimeOffset, DateTimeOffset> interval,
        TimeZoneInfo? zone = null, Action<IReadOnlyList<GameplayRecordChange>>? detailed = null,
        ArchiveCheckpoints? checkpoints = null) =>
        ScanWithProgress(path, handle, cutoff, token, TimeProvider.System, progress, interval, zone, detailed, checkpoints);

    // Instance clock seam keeps progress/cancellation tests deterministic without global state.
    private static GameplayHistoryPreview ScanCore(string gameLogPath, string verifiedHandle,
        DateTimeOffset cutoff, CancellationToken cancellation, TimeProvider clock) =>
        ScanWithProgress(gameLogPath, verifiedHandle, cutoff, cancellation, clock, null);

    private static GameplayHistoryPreview ScanWithProgress(string gameLogPath, string verifiedHandle,
        DateTimeOffset cutoff, CancellationToken cancellation, TimeProvider clock,
        Action<GameplayHistoryProgress>? progress, Action<string, DateTimeOffset, DateTimeOffset>? observe = null,
        TimeZoneInfo? zone = null, Action<IReadOnlyList<GameplayRecordChange>>? detailed = null,
        ArchiveCheckpoints? checkpoints = null)
    {
        var budget = new ScanBudget(clock, cancellation, progress, checkpoints?.CheckBlock);
        budget.Check();
        if (!OperatingSystem.IsWindows()) throw Error("unavailable");
        var path = ValidatePath(gameLogPath);
        if (string.IsNullOrWhiteSpace(verifiedHandle) || verifiedHandle.Length > 256 ||
            verifiedHandle.Any(char.IsControl))
            throw Error("empty");
        var handle = verifiedHandle.Trim();
        var now = clock.GetUtcNow();
        var intervals = new Dictionary<(DateTimeOffset Start, DateTimeOffset End), Interval>();
        var skipped = 0;
        var unreadable = 0;

        try
        {
            using var archives = DiscoverArchives(path, budget);
            var files = archives.Files;
            var totalBytes = archives.TotalBytes;

            var block = new byte[16 * 1024];
            var line = new byte[64 * 1024];
            budget.Report(new("scanning", 0, files.Count, 0, totalBytes), force: true);
            foreach (var file in files)
            {
                budget.Check();
                if (checkpoints?.Skip(file.Path, file.Length) == true) { budget.FileFinished(); continue; }
                Interval? interval;
                try
                {
                    interval = ReadInterval(file.Path, file.Length, handle, cutoff, now, budget, block, ref line);
                }
                catch (Exception e) when (ReadError(e))
                {
                    unreadable++;
                    skipped++;
                    budget.FileFinished(detailedSkipped: checkpoints is not null);
                    continue;
                }
                var detailSkipped = false;
                if (interval is not null && zone is not null && detailed is not null)
                {
                    try { ReadDetailedArchive(file.Path, file.Length, handle, cutoff, now, zone, budget, block, ref line, detailed); }
                    catch (WriteSharingConflict) { detailSkipped = true; }
                    catch (Exception e) when (ReadError(e) || e is GameplayTimeException or RegexMatchTimeoutException or
                        InvalidOperationException or ArgumentException) { detailSkipped = checkpoints is not null; }
                }
                // A successfully read file without an attributable session is also finished.
                // A failed read or detail write must remain eligible for a later retry.
                if (!detailSkipped) checkpoints?.Completed(file.Path, file.Length, interval?.Start, interval?.End);
                budget.FileFinished(detailSkipped);
                if (detailSkipped) skipped++;
                if (interval is null) { skipped++; continue; }
                observe?.Invoke(file.Path, interval.Start, interval.End);
                var key = (interval.Start, interval.End);
                if (intervals.TryGetValue(key, out var previous))
                    interval = interval with { CleanExit = previous.CleanExit && interval.CleanExit };
                intervals[key] = interval;
            }

            budget.Check();
            if (intervals.Count == 0)
                throw Error(files.Count > 0 && unreadable == files.Count ? "unavailable" : "empty");

            var ordered = intervals.Values.OrderBy(v => v.Start).ThenBy(v => v.End).ToArray();
            var start = ordered[0].Start;
            var end = ordered[0].End;
            long seconds = 0;
            foreach (var interval in ordered.Skip(1))
            {
                budget.Check();
                if (interval.Start > end)
                {
                    seconds += Seconds(start, end);
                    start = interval.Start;
                    end = interval.End;
                }
                else if (interval.End > end) end = interval.End;
            }
            seconds += Seconds(start, end);
            budget.Check();
            if (seconds <= 0) throw Error("empty");
            budget.Complete();
            return new(seconds, ordered.Length, ordered.Count(v => !v.CleanExit), skipped);
        }
        catch (RegexMatchTimeoutException) { throw Error("limit"); }
        catch (Exception e) when (ReadError(e)) { throw Error("unavailable"); }
    }

    private static Interval? ReadInterval(string path, long expectedLength, string handle,
        DateTimeOffset cutoff, DateTimeOffset now, ScanBudget budget, byte[] block, ref byte[] line)
    {
        var state = new Session(handle, cutoff, now);
        ReadArchiveLines(path, expectedLength, budget, block, ref line, state.Observe);
        return state.Finish();
    }

    private static void ReadArchiveLines(string path, long expectedLength, ScanBudget budget,
        byte[] block, ref byte[] line, Action<string> consume)
    {
        CheckTree(path, directory: false, budget);
        using var fileHandle = OpenChecked(path, directory: false, readContent: true);
        using var stream = new FileStream(fileHandle, FileAccess.Read, block.Length);
        CheckTree(path, directory: false, budget);
        ReadLines(stream, expectedLength, budget, block, ref line, consume, reportBytes: true);
        CheckTree(path, directory: false, budget);
    }

    private static void ReadLines(FileStream stream, long expectedLength, ScanBudget budget, byte[] block, ref byte[] line,
        Action<string>? consume, bool reportBytes, PositionedLine? positioned = null, bool finalLine = true)
    {
        var length = stream.Length;
        if (length != expectedLength) throw new IOException();

        var used = 0;
        var afterCr = false;
        var remaining = length;
        long lineStart = 0;
        while (remaining > 0)
        {
            budget.Check();
            budget.CheckBlock();
            var read = stream.Read(block, 0, (int)Math.Min(remaining, block.Length));
            if (read == 0) throw new IOException(); // Truncated during the snapshot.
            remaining -= read;
            if (reportBytes) budget.Read(read);
            for (var i = 0; i < read; i++)
            {
                var value = block[i];
                if (GameplayLogLine.SkipLfAfterCr(value, ref afterCr)) { lineStart++; continue; }
                if (GameplayLogLine.IsEnd(value))
                {
                    budget.Check();
                    ConsumeLine(consume, line.AsSpan(0, used), positioned, lineStart);
                    lineStart = length - remaining - read + i + 1;
                    used = 0;
                }
                else
                {
                    // WPF reads a full line too; a long continuation must not
                    // discard an otherwise valid session or the entire archive.
                    if (used == line.Length) Array.Resize(ref line, checked(line.Length * 2));
                    line[used++] = value;
                }
            }
        }
        if (used > 0 && finalLine)
        {
            budget.Check();
            ConsumeLine(consume, line.AsSpan(0, used), positioned, lineStart);
        }
        budget.Check();
        // Appends after the initial length are intentionally not followed.
        if (stream.Length < length) throw new IOException();
    }

    private delegate void PositionedLine(ReadOnlySpan<byte> bytes, long start);

    private static void ConsumeLine(Action<string>? consume, ReadOnlySpan<byte> bytes, PositionedLine? positioned, long lineStart)
    {
        var content = GameplayLogLine.Content(bytes, lineStart);
        if (consume is not null) consume(Utf8.GetString(content));
        positioned?.Invoke(bytes, lineStart);
    }

    private sealed class Session(string handle, DateTimeOffset cutoff, DateTimeOffset now)
    {
        private DateTimeOffset? _first;
        private DateTimeOffset? _last;
        private readonly ArchiveIdentity _identity = new(handle);
        private bool _invalid;
        private bool _cleanExit;

        internal void Observe(string line)
        {
            // Read the entire file even after invalid evidence: byte/line limits still apply.
            var stamp = ParseTimestamp(line, out var malformed);
            if (malformed) _invalid = true;
            if (stamp is { } timestamp)
            {
                // Worker threads may flush older events after newer events. Like
                // WPF, use the file's first/last timestamps, not strict line order.
                // Future timestamps and invalid final intervals still fail closed.
                if (timestamp > now) _invalid = true;
                _first ??= timestamp;
                _last = timestamp;
            }
            _identity.Observe(line, stamp, cutoff);
            if (stamp is { } quitAt && quitAt <= cutoff &&
                line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
                line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase))
                _cleanExit = true;
        }

        internal Interval? Finish()
        {
            if (_invalid || !_identity.Valid || _first is not { } first || _last is not { } last ||
                last <= first || last - first > MaximumSessionLength)
                return null;
            var end = last > cutoff ? cutoff : last;
            return end > first ? new(first, end, _cleanExit) : null;
        }
    }

    private static DateTimeOffset? ParseTimestamp(string line, out bool malformed)
    {
        malformed = false;
        if (line.Length < 2 || line[0] != '<') return null;
        var close = line.IndexOf('>');
        // Non-timestamp tags/continuations are ordinary log text, not timestamps.
        // Any digit-leading timestamp-like prefix must be a full invariant ISO date.
        if (!char.IsAsciiDigit(line[1])) return null;
        if (close is < 0 or > 40 || !DateTimeOffset.TryParseExact(
                line.AsSpan(1, close - 1), TimestampFormats, CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var timestamp))
        { malformed = true; return null; }
        return timestamp;
    }

    private static string ValidatePath(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || path.Length > 4096 || path.Any(char.IsControl) ||
            path.StartsWith(@"\\", StringComparison.Ordinal) || path.StartsWith("//", StringComparison.Ordinal))
            throw Error("path");
        try
        {
            if (!Path.IsPathFullyQualified(path)) throw Error("path");
            var root = Path.GetPathRoot(path)!;
            if (OperatingSystem.IsWindows() &&
                (root.Length != 3 || !char.IsAsciiLetter(root[0]) || root[1] != ':' ||
                 path.AsSpan(2).Contains(':')))
                throw Error("path");
            foreach (var part in path[root.Length..].Split(
                         [Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar], StringSplitOptions.None))
            {
                if (part.Length == 0 || part is "." or ".." ||
                    part.EndsWith(' ') || part.EndsWith('.') ||
                    part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                    throw Error("path");
            }
            var full = Path.GetFullPath(path);
            if (!Path.GetFileName(full).Equals("Game.log", StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(Path.GetFileName(Path.GetDirectoryName(full)), "LIVE", StringComparison.OrdinalIgnoreCase))
                throw Error("path");
            if (OperatingSystem.IsWindows() && new DriveInfo(root).DriveType == DriveType.Network)
                throw Error("path");
            return full;
        }
        catch (Exception e) when (e is ArgumentException or NotSupportedException or PathTooLongException)
        { throw Error("path"); }
        catch (Exception e) when (ReadError(e)) { throw Error("unavailable"); }
    }

    private static void CheckTree(string path, bool directory, ScanBudget budget)
    {
        // Check from the volume root down, before traversing each next component.
        var parents = new Stack<string>();
        for (var parent = Path.GetDirectoryName(path); !string.IsNullOrEmpty(parent);
             parent = Path.GetDirectoryName(parent))
            parents.Push(parent);
        while (parents.TryPop(out var parent)) CheckNode(parent, directory: true, budget);
        CheckNode(path, directory, budget);
    }

    private static void CheckNode(string path, bool directory, ScanBudget budget)
    {
        budget.Check();
        var attributes = File.GetAttributes(path);
        if ((attributes & FileAttributes.ReparsePoint) != 0 ||
            ((attributes & FileAttributes.Directory) != 0) != directory)
            throw Error("path");
    }

    private sealed class ScanBudget(TimeProvider clock, CancellationToken cancellation,
        Action<GameplayHistoryProgress>? progress, Action? checkBlock = null)
    {
        internal void CheckBlock() => checkBlock?.Invoke();
        private long _reported = clock.GetTimestamp();
        private GameplayHistoryProgress _value = new("discovering", 0, 0, 0, 0);
        internal void Check()
        {
            _ = clock.GetTimestamp();
            cancellation.ThrowIfCancellationRequested();
        }
        internal void Report(GameplayHistoryProgress value, bool force = false)
        {
            _value = value;
            if (!force && clock.GetElapsedTime(_reported) < TimeSpan.FromMilliseconds(100)) return;
            _reported = clock.GetTimestamp();
            progress?.Invoke(value);
        }
        internal void Read(int bytes) => Report(_value with { ReadBytes = _value.ReadBytes + bytes });
        internal void FileFinished(bool detailedSkipped = false) => Report(detailedSkipped
            ? _value with { DetailedFilesSkipped = _value.DetailedFilesSkipped + 1 }
            : _value with { ProcessedFiles = _value.ProcessedFiles + 1 }, force: true);
        internal void Complete() => Report(_value with
            { Phase = _value.DetailedFilesSkipped == 0 ? "complete" : "partial" }, force: true);
    }

    private sealed record Interval(DateTimeOffset Start, DateTimeOffset End, bool CleanExit);
    private static long Seconds(DateTimeOffset start, DateTimeOffset end) =>
        (long)Math.Round((end - start).TotalSeconds, MidpointRounding.AwayFromZero);
    private static GameplayTimeException Error(string suffix) => new("gameplay.history_" + suffix);
    private static bool ReadError(Exception error) => error is IOException or UnauthorizedAccessException or
        System.Security.SecurityException or DecoderFallbackException;
}
