using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using StarBridge.Core.Parsing;

namespace StarBridge.HostRuntime.Presence;

public sealed record GameProcessSession(string State, string? LogPath = null,
    DateTimeOffset? StartedAt = null, string? SessionId = null);
public sealed record GameLogIdentityObservation(string State, string? Handle = null);

/// <summary>Bounded, read-only identity snapshot. Never treats a display name or old session as current identity.</summary>
public sealed partial class GameLogIdentityReader
{
    private const int WindowBytes = 16 * 1024 * 1024;
    private string? _source;
    private long _position;
    private long? _liveFrom;
    private long? _contractAttachFrom;
    internal bool AppendedDuringAttach => _lineStart >= _contractAttachFrom;
    private bool _following;
    private long _lineStart;
    private long? _identityLineStartThisRead;
    private readonly Dictionary<(string Handle, string Id), string> _identities = [];
    // Separate rejection evidence from the bounded two-identity snapshot.
    private string? _firstObservedHandle;
    private bool _observedDifferentHandles;
    internal bool HasObservedOtherHandle(string expected) => _observedDifferentHandles ||
        _firstObservedHandle is { } handle && !handle.Equals(expected, StringComparison.OrdinalIgnoreCase);
    private void ObserveHandle(string handle)
    {
        _identityLineStartThisRead = _lineStart;
        _firstObservedHandle ??= handle;
        _observedDifferentHandles |= !handle.Equals(_firstObservedHandle, StringComparison.OrdinalIgnoreCase);
        HandleObserved?.Invoke(handle);
    }
    // Ignore lines already seen by either reader, even if the outage scan restarts.
    internal bool TakeNewIdentitySince(GameLogIdentityReader baseline, ref long lastIdentityLine)
    {
        if (_source != baseline._source || _identityLineStartThisRead is not { } line ||
            line < baseline._lineStart || line <= lastIdentityLine) return false;
        lastIdentityLine = line;
        return true;
    }
    private bool _quit;
    private bool _invalidIdentityEvidence;
    private byte[] _anchor = [];
    private readonly List<byte> _line = [];
    private bool _longLine;
    private DateTimeOffset? _recentIdentityAt;
    private long? _recentWriteStamp;
    private Support.LocalFileChangeStamp? _idleStamp;
    private string? _idlePath;
    private GameLogIdentityObservation? _idleObservation;
    private readonly GameLogSessionTracker? _session;
    private readonly Support.GameLogJournalBatch? _journal;
    private readonly bool _strictLocalEvidence;

    public GameLogIdentityReader()
    {
    }

    internal GameLogIdentityReader(GameLogSessionTracker session, Support.GameLogJournalBatch? journal = null,
        bool strictLocalEvidence = false)
    {
        _session = session ?? throw new ArgumentNullException(nameof(session));
        _journal = journal;
        _strictLocalEvidence = strictLocalEvidence;
    }

    internal GameLogSessionSnapshot SessionSnapshot(DateTimeOffset now) =>
        _session?.Snapshot(now) ?? GameLogSessionSnapshot.Empty;

    // Runtime candidates belong to this reader source and must not survive its reset.
    internal event Action? SourceReset;
    internal event Action<string>? PresenceInvalidated;
    internal event Action<string>? HandleObserved;
    internal Action? BeforeCatchUpCheck { get; set; }
    internal event Action? ContractReadInterrupted;
    private string? _contractNotification;
    private bool _contractNotificationLive;
    internal bool IdentityInvalidated => _quit || _invalidIdentityEvidence || _identities.Count > 1;

    public void Reset()
    {
        _idleStamp = null; _idlePath = null; _idleObservation = null;
        _contractPath = null; _contractFileIdentity = null;
        _contractFirstTimestamp = null; _contractCoverageFromStart = false;
        LastContractTimestamp = ReplayThrough = null;
        _contractProcessStart = null;
        ReplacingGameSession = false;
        _source = null; _position = 0; _identities.Clear(); _quit = false;
        _contractAttachFrom = null;
        _liveFrom = null; _lineStart = 0; _following = false;
        _identityLineStartThisRead = null;
        ResetDetailedSource();
        _invalidIdentityEvidence = false;
        _firstObservedHandle = null; _observedDifferentHandles = false;
        _anchor = []; _line.Clear(); _longLine = false;
        _recentIdentityAt = null;
        _recentWriteStamp = null;
        _contractNotification = null;
        _session?.Reset();
        _journal?.Reset();
        SourceReset?.Invoke();
    }
    private static readonly Regex Identity = new(
        "nickname=\"(?<handle>[^\"]{2,64})\"\\s+playerGEID\\s*=?\\s*\"?(?<id>[0-9]{1,24})(?:\"|\\s|,|$)",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    public static GameProcessSession Probe() => SharedGameProcesses.Session();

    public static string ValidatePath(string path)
    {
        if (!OperatingSystem.IsWindows() || string.IsNullOrWhiteSpace(path) || path.Length > 1024 ||
            !Path.IsPathFullyQualified(path) || path.StartsWith(@"\\") || path.IndexOf(':', 2) >= 0 ||
            path.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar).Any(p => p is "." or "..") ||
            !Path.GetFileName(path).Equals("Game.log", StringComparison.OrdinalIgnoreCase))
            throw new IOException("Invalid game log path.");
        var full = Path.GetFullPath(path);
        var root = Path.GetPathRoot(full)!;
        if (new DriveInfo(root).DriveType != DriveType.Fixed) throw new IOException("Local disk required.");
        for (var current = full; current.Length > root.Length; current = Path.GetDirectoryName(current)!)
            if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Linked paths are not supported.");
        return full;
    }

    public static GameLogIdentityObservation Read(string path, GameProcessSession process, DateTimeOffset now) =>
        new GameLogIdentityReader().ReadCurrent(path, process, now);

    public GameLogIdentityObservation ReadCurrent(string path, GameProcessSession process, DateTimeOffset now) =>
        ReadCurrent(path, process, now, requireCompleteLines: false);

    internal GameLogIdentityObservation ReadCurrent(string path, GameProcessSession process, DateTimeOffset now,
        bool requireCompleteLines, AttachPoint? attach = null)
    {
        _identityLineStartThisRead = null;
        _journal?.BeginRead();
        if (process.State != "running") { EndContractSource(process.State == "notRunning"); Reset(); return new(process.State == "notRunning" ? "notRunning" : "unknown"); }
        if (process.StartedAt is null || process.LogPath is null || process.SessionId is null)
        { EndContractSource(false); InterruptContracts(); Reset(); return new("unknown"); }
        if (_strictLocalEvidence && (process.StartedAt.Value.Offset != TimeSpan.Zero ||
            process.StartedAt < DateTimeOffset.UnixEpoch || process.StartedAt > now ||
            process.SessionId.Length is 0 or > 256 || process.SessionId.Any(char.IsControl)))
        { Reset(); return new("unknown"); }
        return ReadFile(path, process, now, requireCompleteLines, attach);
    }

    /// <summary>Latest valid identity in the selected log, never live presence or gameplay events.</summary>
    public GameLogIdentityObservation ReadRecent(string path, DateTimeOffset now)
    {
        if (_session is not null || _journal is not null)
            throw new InvalidOperationException("Historical identity must use an identity-only reader.");
        return ReadFile(path, null, now);
    }

    // Runtime-only historical shortcut. Explicit identity checks still call ReadRecent.
    internal GameLogIdentityObservation ReadRecentWhenIdle(string path, DateTimeOffset now)
    {
        try { path = ValidatePath(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        { Reset(); return ReadRecent(path, now); }
        var stamp = Support.LocalFileChangeStamp.Read(path);
        if (stamp is not null && stamp == _idleStamp && path == _idlePath && _idleObservation is { } cached) return cached;
        // Same-size rewrites may be outside the EOF anchor with preserved last-write time.
        // Appends MUST retain the incremental cursor, including logs larger than WindowBytes.
        var previous = _idleStamp; _idleStamp = null; _idlePath = null; _idleObservation = null;
        if (previous is not null && stamp is not null &&
            previous.SizeHigh == stamp.SizeHigh && previous.SizeLow == stamp.SizeLow) Reset();
        var observation = ReadRecent(path, now);
        if (stamp is not null && stamp == Support.LocalFileChangeStamp.Read(path) &&
            observation.State is not ("reading" or "unreadable"))
        { _idleStamp = stamp; _idlePath = path; _idleObservation = observation; }
        return observation;
    }

    private GameLogIdentityObservation ReadFile(string path, GameProcessSession? process, DateTimeOffset now,
        bool requireCompleteLines = false, AttachPoint? attach = null)
    {
        var recent = process is null;
        try
        {
            path = ValidatePath(path);
            // The independent local profile opts into the strict source contract.
            // Existing account readers retain their accepted compatibility policy.
            using var pinned = _strictLocalEvidence
                ? CheckedGameLogAccess.PinnedDirectories.Open(Path.GetDirectoryName(path)!, () => { }) : null;
            if (!recent && !path.Equals(Path.GetFullPath(process!.LogPath!), StringComparison.OrdinalIgnoreCase))
            {
                EndContractSource(false);
                InterruptContracts();
                Reset();
                return new("differentInstallation");
            }
            // No delete sharing: the selected file cannot be swapped while it is inspected.
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var finalPath = new StringBuilder(2048);
            var finalLength = GetFinalPathNameByHandle(stream.SafeFileHandle, finalPath, (uint)finalPath.Capacity, 0);
            if (finalLength == 0 || finalLength >= finalPath.Capacity ||
                !finalPath.ToString().Equals(@"\\?\" + path, StringComparison.OrdinalIgnoreCase) ||
                !GetFileInformationByHandle(stream.SafeFileHandle, out var fileInfo) ||
                (fileInfo.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0)
                throw new IOException();
            if (_strictLocalEvidence && fileInfo.Links != 1) throw new IOException();
            var length = stream.Length;
            if (_strictLocalEvidence && length > 64L * 1024 * 1024) { Reset(); return new("limit"); }
            var writeStamp = ((long)fileInfo.Write.dwHighDateTime << 32) | (uint)fileInfo.Write.dwLowDateTime;
            var fileIdentity = _strictLocalEvidence ? CheckedGameLogAccess.PersistentIdentity(stream.SafeFileHandle) :
                fileInfo.Volume + ":" + fileInfo.IndexHigh + ":" + fileInfo.IndexLow;
            var source = path + "|" + (process?.SessionId ?? "recent-identity-only") + "|" + process?.StartedAt?.UtcTicks + "|" + fileIdentity;
            if (_source != source || length < _position || !AnchorMatches(_position, _anchor) ||
                ((recent || _strictLocalEvidence) && length == _position && _recentWriteStamp is { } lastWrite && lastWrite != writeStamp))
            {
                var samePath = string.Equals(_contractPath, path, StringComparison.OrdinalIgnoreCase);
                var sameFile = samePath && _contractFileIdentity == fileIdentity;
                // Reuse paired metadata only for the same physical file. A distinct
                // old path must still prove its old identity as well as its length.
                if (_source is not null) PresenceInvalidated?.Invoke(_source == source ? "truncated" : "file");
                // A crash can replace Game.log between two polls without a notRunning
                // sample. Only carry a boundary from a fully consumed old session.
                ReplacingGameSession = samePath && _source != source && _following && !_invalidIdentityEvidence &&
                    _identities.Count == 1 && _line.Count == 0 && !_longLine && _contractNotification is null &&
                    process?.StartedAt > _contractProcessStart && process.StartedAt > LastContractTimestamp;
                var previousEnd = ReplacingGameSession ? LastContractTimestamp : null;
                EndContractSource(_source != source && (sameFile || !samePath),
                    sameFile ? (fileIdentity, length) : null);
                if (_source == source) InterruptContracts(); // Truncation/changed consumed bytes, not normal rotation.
                Reset(); _source = source;
                if (!recent && _session?.TracksContracts == true)
                {
                    _contractPath = path; _contractFileIdentity = fileIdentity;
                    _contractProcessStart = process!.StartedAt;
                    if (attach is not null && attach.Process == process && attach.Identity == fileIdentity &&
                        attach.Length <= length)
                        _contractAttachFrom = attach.Length;
                    if (previousEnd is { } end) ContractSessionEnded?.Invoke(end, true);
                }
            }
            // Stay historical until catch-up reaches EOF; an old partial line remains historical.
            if (!_following) _liveFrom = length;
            var startPosition = _position;
            var startAnchor = _anchor;
            stream.Position = startPosition;
            var remaining = (int)Math.Min(length - _position, WindowBytes);
            var nextAnchor = new byte[(int)Math.Min(64, startPosition + remaining)];
            startAnchor.CopyTo(nextAnchor.AsSpan(nextAnchor.Length - startAnchor.Length));
            var buffer = new byte[65536];
            while (remaining > 0)
            {
                var count = stream.Read(buffer, 0, Math.Min(buffer.Length, remaining));
                if (count == 0) return RejectTruncatedRead();
                var tailCount = Math.Min(count, nextAnchor.Length);
                nextAnchor.AsSpan(tailCount).CopyTo(nextAnchor);
                buffer.AsSpan(count - tailCount, tailCount).CopyTo(nextAnchor.AsSpan(nextAnchor.Length - tailCount));
                for (var i = 0; i < count; i++)
                {
                    var value = buffer[i];
                    if (!recent && DetailedRecords is not null)
                        ReadDetailedByte(value, _position + i, process!, now);
                    if (value == (byte)'\n')
                    {
                        if (_longLine && _session?.AwaitingBlueprint == true) _session.FinishBlueprint("", null);
                        if (!_longLine)
                        {
                            var lineBytes = _line.ToArray();
                            try
                            {
                                var line = new UTF8Encoding(false, true).GetString(lineBytes).TrimEnd('\r').TrimStart('\uFEFF');
                                // Resolve the physical successor before contract joining or evidence filters can hide it.
                                if (_session?.AwaitingBlueprint == true)
                                    _session.FinishBlueprint(line, !recent && _following && _lineStart >= _liveFrom &&
                                        TryObservationTimestamp(line, process, now, out var at) ? at : null);
                                Observe(line, process, now);
                            }
                            catch (DecoderFallbackException)
                            {
                                if (_session?.TracksContracts == true)
                                { _contractNotification = null; NoteDamagedContractLine(lineBytes, complete: true); InterruptContracts(); }
                                if (_session?.AwaitingBlueprint == true) _session.FinishBlueprint("", null);
                                // One damaged diagnostic line must not restart the whole file on
                                // every sample. Do not replace bytes and fabricate trusted evidence.
                                // A possible identity/quit in a damaged line invalidates this session
                                // until a new file/process establishes an unambiguous identity.
                                if (lineBytes.AsSpan().IndexOf("nickname="u8) >= 0 ||
                                    lineBytes.AsSpan().IndexOf("SystemQuit"u8) >= 0)
                                    _invalidIdentityEvidence = true;
                                if (_strictLocalEvidence) _invalidIdentityEvidence = true;
                            }
                        }
                        _line.Clear(); _longLine = false;
                        _lineStart = _position + i + 1;
                    }
                    else if (!_longLine)
                    {
                        if (_line.Count >= GameplayLogLine.MaximumDetailedBytes) {
                            if (_session?.TracksContracts == true)
                            { _contractNotification = null; NoteDamagedContractLine(_line.ToArray(), complete: false); InterruptContracts(); }
                            _longLine = true; _line.Clear();
                            if (recent || _strictLocalEvidence) _invalidIdentityEvidence = true;
                        }
                        else _line.Add(value);
                    }
                }
                remaining -= count; _position += count;
            }
            BeforeCatchUpCheck?.Invoke();
            if (stream.Length < length || !AnchorMatches(startPosition, startAnchor) ||
                !AnchorMatches(_position, nextAnchor))
                return RejectTruncatedRead();
            _anchor = nextAnchor;
            if (recent || _strictLocalEvidence) {
                if (!GetFileInformationByHandle(stream.SafeFileHandle, out var after) ||
                    after.Write.dwHighDateTime != fileInfo.Write.dwHighDateTime ||
                    after.Write.dwLowDateTime != fileInfo.Write.dwLowDateTime ||
                    _strictLocalEvidence && (after.Links != 1 ||
                        (after.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0)) {
                    Reset(); return new("reading");
                }
                _recentWriteStamp = writeStamp;
            }
            // Do not skip the middle of a large file: it may contain a conflicting identity or quit.
            if (_position < stream.Length) return new("reading");
            _following = true;
            if ((!recent && _quit) || _invalidIdentityEvidence) return new("waiting");
            // An incomplete possible identity must not let a previous value authorize a rename.
            if ((recent || _strictLocalEvidence || requireCompleteLines) && (_longLine || _line.Count != 0))
                return new("reading");
            return _identities.Count switch
            {
                0 => new("waiting"), 1 => new("identified", _identities.Single().Value), _ => new("ambiguous")
            };

            int ReadAnchor(long position, Span<byte> bytes)
            {
                // Use a positional read to bypass FileStream's read-ahead buffer.
                var offset = position - bytes.Length;
                var read = 0;
                while (read < bytes.Length)
                {
                    var count = RandomAccess.Read(stream.SafeFileHandle, bytes[read..], offset + read);
                    if (count == 0) break;
                    read += count;
                }
                return read;
            }

            bool AnchorMatches(long position, byte[] anchor)
            {
                Span<byte> bytes = stackalloc byte[anchor.Length];
                return ReadAnchor(position, bytes) == bytes.Length && bytes.SequenceEqual(anchor);
            }

            GameLogIdentityObservation RejectTruncatedRead()
            {
                PresenceInvalidated?.Invoke("truncated");
                InterruptContracts();
                Reset();
                return new("waiting");
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or
            NotSupportedException or DecoderFallbackException or RegexMatchTimeoutException or GameplayTimeException)
        {
            Support.IdentityGateJournal.Changed("gamelog-observe", $"code=observe exception={Support.IdentityGateJournal.Type(e)}");
            EndContractSource(false); InterruptContracts(); Reset(); return new("unreadable");
        }
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation information);
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        internal FileAttributes Attributes;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
        internal uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
}
