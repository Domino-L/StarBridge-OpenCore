using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Presence;
using static StarBridge.HostRuntime.Presence.CheckedGameLogAccess;

namespace StarBridge.HostRuntime.Onboarding;

internal sealed record FreshGameEvidenceResult(string State, string? Handle = null,
    DateTimeOffset? ObservedAt = null, string? EvidenceStamp = null,
    bool TrustedGateway = false, bool LoginConsistent = true);

// Explicit, bounded reads only. No live watcher, account context or publication.
internal sealed class FreshGameEvidenceReader(Func<GameProcessSession>? processProbe = null, TimeProvider? time = null,
    Func<SafeFileHandle, string>? captureIdentity = null)
{
    private readonly Func<GameProcessSession> _probe = processProbe ?? GameLogIdentityReader.Probe;
    private readonly TimeProvider _clock = time ?? TimeProvider.System;
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private readonly object _summaryGate = new();
    private SessionSummary? _summary;
    // Test-only diagnostics: no identities, file names or raw content.
    internal long FullScanCount;
    internal long ParsedBytes;
    internal long BytesRead;

    // In-memory byte receipts only: never persist raw identity lines or handles.
    private sealed record LineProof(long Start, int Length, string Hash);

    private sealed class SessionSummary(string key)
    {
        internal readonly string Key = key;
        internal readonly HashSet<string> Identities = new(StringComparer.Ordinal);
        internal string? FirstIdentity;
        internal bool Invalid, Quit, AfterCr;
        internal long Position, Length;
        internal byte[] Anchor = [];
        internal string AnchorHash = TextHash("");
        internal string? TrustedGatewayKey, LoginKey;
        internal bool TrustedConflict;
        internal LocalGameIdentityRecord? Candidate;
        internal LineProof? FirstIdentityLine, CandidateLine, GatewayLine, LoginLine;
    }

    private void ClearSummary()
    {
        _summary = null;
    }

    internal string CheckSelection(string logPath, string version)
    {
        var path = LocalGameEvidenceValidation.SelectionPath(logPath, version);
        using var guard = PinnedDirectories.Open(Path.GetDirectoryName(path)!, () => { });
        if (Exists(path))
        {
            using var file = OpenChecked(path, directory: false, readContent: false);
            Describe(file, path);
        }
        return path;
    }

    internal LocalGameEvidenceBaseline Capture(string logPath, string version, CancellationToken cancellation = default)
    {
        var path = LocalGameEvidenceValidation.SelectionPath(logPath, version);
        var before = _probe();
        var at = _clock.GetUtcNow();
        var budget = new Budget(_clock, cancellation);
        using var guard = PinnedDirectories.Open(Path.GetDirectoryName(path)!, budget.Check);
        var process = Matches(before, path, at) ? before : null;
        var processKey = process is null ? null : SessionKey(process);
        if (!Exists(path))
        {
            budget.Check();
            if (Exists(path) || process is not null && !SameSession(process, _probe(), path, _clock.GetUtcNow()))
                throw new LocalFirstUseException("firstUse.evidence_changed");
            return new(at, null, 0, null, processKey, process?.StartedAt);
        }
        using var handle = OpenForCapture(path);
        using var file = new FileStream(handle, FileAccess.Read, bufferSize: 1);
        var stamp = Describe(handle, path);
        if (stamp.Length > LocalGameEvidenceValidation.MaximumFileBytes) throw new LocalFirstUseException("firstUse.evidence_limit");
        var identity = CaptureIdentity(handle);
        var hash = Hash(file, stamp.Length, budget.Check);
        var repeat = Hash(file, stamp.Length, budget.Check);
        // Both passes cover the original byte range. Appends belong to the next read.
        if (Describe(handle, path).Length < stamp.Length || hash != repeat || identity != CaptureIdentity(handle))
            throw new LocalFirstUseException("firstUse.evidence_changed");
        var after = _probe();
        if (process is not null && !SameSession(process, after, path, _clock.GetUtcNow()))
            throw new LocalFirstUseException("firstUse.evidence_changed");
        budget.Check();
        return new(at, identity, stamp.Length, hash, processKey, process?.StartedAt);
    }

    private static SafeFileHandle OpenForCapture(string path)
    {
        var error = 0;
        try { return OpenChecked(path, directory: false, readContent: true, out error); }
        catch (IOException)
        {
            FirstUseIdentityDiagnostics.NoteGameLogRead(error);
            throw new LocalFirstUseException("firstUse.log_unreadable");
        }
    }

    private string CaptureIdentity(SafeFileHandle handle)
    {
        try { return (captureIdentity ?? PersistentIdentity)(handle); }
        catch (IOException)
        {
            FirstUseIdentityDiagnostics.NoteGameLogIdentityUnsupported();
            throw new LocalFirstUseException("firstUse.log_filesystem_unsupported");
        }
    }

    internal FreshGameEvidenceResult ReadCurrent(string logPath, string version, CancellationToken cancellation = default,
        bool verifyEvidence = false)
    {
        var now = _clock.GetUtcNow();
        var process = _probe();
        if (!Matches(process, logPath, now)) return new(process.State == "unknown" ? "processUnknown" : "notRunning");
        return Read(logPath, version, new(process.StartedAt!.Value, null, 0, null,
            SessionKey(process), process.StartedAt), cancellation, verifyEvidence);
    }

    internal FreshGameEvidenceResult Read(string logPath, string version, LocalGameEvidenceBaseline baseline,
        CancellationToken cancellation = default, bool verifyEvidence = false)
    {
        lock (_summaryGate)
        {
            try
            {
                var result = ReadCore(logPath, version, baseline, cancellation, verifyEvidence);
                // Failed or interrupted scans must never publish partially merged state.
                if (result.State is not ("candidate" or "waiting" or "conflict" or "incomplete")) ClearSummary();
                return result;
            }
            catch { ClearSummary(); throw; }
        }
    }

    private FreshGameEvidenceResult ReadCore(string logPath, string version, LocalGameEvidenceBaseline baseline,
        CancellationToken cancellation, bool verifyEvidence)
    {
        try
        {
            var path = LocalGameEvidenceValidation.SelectionPath(logPath, version);
            var now = _clock.GetUtcNow();
            if (!LocalGameEvidenceValidation.Baseline(baseline, now)) return new("clockChanged");
            var process = _probe();
            if (!Matches(process, path, now)) return new(process.State == "unknown" ? "processUnknown" : "notRunning");
            var budget = new Budget(_clock, cancellation);
            using var guard = PinnedDirectories.Open(Path.GetDirectoryName(path)!, budget.Check);
            if (!Exists(path)) return new("waiting");
            using var handle = OpenChecked(path, directory: false, readContent: true);
            using var file = new FileStream(handle, FileAccess.Read, bufferSize: 1);
            var length = Describe(handle, path).Length;
            if (length > LocalGameEvidenceValidation.MaximumFileBytes) return new("limit");
            var identity = PersistentIdentity(handle);
            var newProcess = process.StartedAt >= baseline.CapturedAt &&
                (baseline.ProcessSessionKey is null || SessionKey(process) != baseline.ProcessSessionKey || baseline.FileIdentity is null);
            var cursor = baseline.FileIdentity == identity && !newProcess ? baseline.Cursor : 0;
            var key = identity + SessionKey(process) + LocalGameEvidenceValidation.Key(baseline);
            if (_summary is not null && _summary.Key != key)
            {
                if (verifyEvidence) return new("changed");
                ClearSummary();
            }
            if (cursor > length) return new("changed");
            // A shrunk or rewritten tail invalidates only the cached summary: rescan
            // the whole file once in this call instead of failing until the next one.
            if (_summary is not null && (_summary.Length > length || _summary.Position > length ||
                Hash(file, _summary.Anchor.Length, budget.Check, _summary.Position - _summary.Anchor.Length) != _summary.AnchorHash))
            {
                // A commit must not silently replace the receipts it is validating.
                if (verifyEvidence) return new("changed");
                ClearSummary();
            }
            if (_summary is null)
            {
                if (cursor > 0 && Hash(file, cursor, budget.Check) != baseline.PrefixHash) return new("changed");
                _summary = new(key);
                FullScanCount++;
            }
            var summary = _summary;
            // Keep the cached boundary fixed while the digest covers all bytes
            // consumed in this call, including any unterminated line.
            var start = summary.Position;
            var oldAnchor = summary.Anchor;
            var oldAnchorHash = summary.AnchorHash;
            bool AnchorMatches() => Hash(file, oldAnchor.Length, budget.Check, start - oldAnchor.Length) == oldAnchorHash;
            var anchor = new Queue<byte>(oldAnchor);
            void RememberBytes(ReadOnlySpan<byte> values)
            {
                foreach (var value in values)
                {
                    if (anchor.Count == 4096) anchor.Dequeue();
                    anchor.Enqueue(value);
                }
            }
            using var bytes = new Buffers();
            using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var lineStart = start;
            var position = start;
            var used = 0;
            var first = start == 0;
            var afterCr = summary.AfterCr;
            var sessionChecked = false;
            const int maxGrowthRounds = 128;
            for (var rereads = 0; ; rereads++)
            {
                // Unlike summary.Position, position advances even across a partial line.
                file.Position = position;
                var remaining = length - position;
                while (remaining > 0)
                {
                    budget.Check();
                    var read = file.Read(bytes.Block, 0, (int)Math.Min(remaining, bytes.Block.Length));
                    if (read == 0) return new("changed");
                    ParsedBytes += read;
                    BytesRead += read;
                    remaining -= read;
                    digest.AppendData(bytes.Block.AsSpan(0, read));
                    for (var i = 0; i < read; i++)
                    {
                        var value = bytes.Block[i];
                        position++;
                        if (afterCr && value == '\n')
                        {
                            RememberBytes(bytes.Block.AsSpan(i, 1));
                            summary.Position = position;
                            summary.AfterCr = afterCr = false;
                            lineStart = position;
                            continue;
                        }
                        afterCr = false;
                        if (value is (byte)'\r' or (byte)'\n')
                        {
                            budget.Check();
                            // Retain only complete raw lines in the rolling anchor.
                            // A partial tail is read again next time, including UTF-8 splits.
                            RememberBytes(bytes.Line.AsSpan(0, used));
                            RememberBytes(bytes.Block.AsSpan(i, 1));
                            summary.Position = position;
                            {
                                var lineBytes = bytes.Line.AsSpan(0, used);
                                if (first && lineBytes.StartsWith("\uFEFF"u8)) lineBytes = lineBytes[3..];
                                var line = Utf8.GetString(lineBytes);
                                var state = LocalGameIdentityLine.Parse(line, now, out var record);
                                // A rotated/new-session read may include older records. A
                                // well-timed old damaged identity is not current uncertainty;
                                // damaged/future/unknown record times still fail closed.
                                if (state == LocalGameIdentityLineState.Invalid)
                                    summary.Invalid |= !LocalGameIdentityLine.TryTimestamp(line, now, out var invalidAt, out var invalidResolution) ||
                                        LocalGameIdentityLine.MeetsSessionTime(new("", "", invalidAt) { ResolutionTicks = invalidResolution },
                                            baseline.CapturedAt, process.StartedAt!.Value, now);
                                if (record is not null && LocalGameIdentityLine.MeetsSessionTime(record,
                                    baseline.CapturedAt, process.StartedAt!.Value, now))
                                {
                                    // Keeping every distinct key binds the candidate
                                    // to the first in-window identity, regardless of
                                    // timestamp ordering. Any invalid marker above
                                    // also poisons the entire window, even if first.
                                    var identityKey = IdentityKey(record);
                                    summary.FirstIdentityLine ??= Proof();
                                    summary.FirstIdentity ??= identityKey;
                                    summary.Identities.Add(identityKey);
                                    // Completing a pre-capture partial line cannot
                                    // produce fresh evidence, but it still constrains
                                    // the session identity like every other marker.
                                    if (lineStart >= cursor && (summary.Candidate is null || record.ObservedAt > summary.Candidate.ObservedAt))
                                    {
                                        // Confirmation cannot substitute a newer line for the original receipt.
                                        if (verifyEvidence && summary.CandidateLine is not null) return new("changed");
                                        summary.Candidate = record;
                                        summary.CandidateLine = Proof();
                                    }
                                }
                                LineProof Proof()
                                {
                                    using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                                    hash.AppendData(bytes.Line.AsSpan(0, used));
                                    hash.AppendData(new byte[] { value });
                                    return new(lineStart, used + 1, Convert.ToHexString(hash.GetHashAndReset()));
                                }
                                void TrackTrusted(LocalGameIdentityRecord? trusted, bool gateway)
                                {
                                    if (trusted is null || !LocalGameIdentityLine.MeetsSessionTime(trusted,
                                        baseline.CapturedAt, process.StartedAt!.Value, now)) return;
                                    var trustedKey = IdentityKey(trusted);
                                    var previous = gateway ? summary.TrustedGatewayKey : summary.LoginKey;
                                    summary.TrustedConflict |= previous is not null && previous != trustedKey;
                                    if (gateway)
                                    {
                                        summary.TrustedGatewayKey ??= trustedKey;
                                        summary.GatewayLine ??= Proof();
                                    }
                                    else
                                    {
                                        summary.LoginKey ??= trustedKey;
                                        summary.LoginLine ??= Proof();
                                    }
                                }
                                if (LocalGameTrustedIdentity.TryGateway(line, now, out var gateway)) TrackTrusted(gateway, true);
                                if (LocalGameTrustedIdentity.TryLogin(line, now, out var login)) TrackTrusted(login, false);
                                // A quit is not identity evidence; a current reader must not
                                // resurrect a candidate before it. Conservative even if malformed.
                                if (line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
                                    line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase))
                                {
                                    if (!LocalGameIdentityLine.TryTimestamp(line, now, out var quitAt, out var resolution)) summary.Invalid = true;
                                    else summary.Quit |= LocalGameIdentityLine.MeetsSessionTime(
                                        new("", "", quitAt) { ResolutionTicks = resolution },
                                        baseline.CapturedAt, process.StartedAt!.Value, now);
                                }
                            }
                            first = false; used = 0; afterCr = value == '\r'; lineStart = position;
                            summary.AfterCr = afterCr;
                        }
                        else
                        {
                            if (used == bytes.Line.Length) return new("limit");
                            bytes.Line[used++] = value;
                        }
                    }
                }
                var tailHash = Convert.ToHexString(digest.GetCurrentHash());
                if (Describe(handle, path).Length < length ||
                    Hash(file, length - start, budget.Check, start) != tailHash ||
                    // On an unchanged cached submission the anchor was already
                    // checked above; the line receipts provide the commit proof.
                    (!(verifyEvidence && length == start) && !AnchorMatches()) ||
                    identity != PersistentIdentity(handle)) return new("changed");
                budget.Check();
                var endLength = Describe(handle, path).Length;
                if (endLength == length && !sessionChecked)
                {
                    var after = _probe();
                    if (!SameSession(process, after, path, _clock.GetUtcNow())) return new("processChanged");
                    sessionChecked = true;
                    budget.Check();
                    endLength = Describe(handle, path).Length;
                }
                if (endLength < length) return new("changed");
                if (endLength > length)
                {
                    if (endLength > LocalGameEvidenceValidation.MaximumFileBytes) return new("limit");
                    if (rereads == maxGrowthRounds) return new("changed");
                    // The writer may have changed earlier bytes since verification
                    // (including during the process probe). Recheck before resuming.
                    if (Hash(file, length - start, budget.Check, start) != tailHash || !AnchorMatches())
                        return new("changed");
                    length = endLength;
                    continue;
                }
                summary.Anchor = anchor.ToArray();
                summary.AnchorHash = AnchorHash(summary.Anchor);
                summary.Length = length;
                if (used != 0) return new("incomplete");
                if (summary.Invalid || summary.Identities.Count > 1 || summary.TrustedConflict) return new("conflict");
                var candidate = summary.Candidate;
                if (summary.Quit || candidate is null) return new("waiting");
                if (verifyEvidence)
                {
                    // Raw UTF-8 bytes include any BOM and the first terminator.
                    // An optional LF after CR is consumed separately by the parser.
                    var proofs = new[] { summary.FirstIdentityLine, summary.CandidateLine,
                        summary.GatewayLine, summary.LoginLine };
                    foreach (var proof in proofs.OfType<LineProof>().Distinct())
                        if (Hash(file, proof.Length, budget.Check, proof.Start) != proof.Hash)
                            return new("changed");
                    budget.Check();
                    if (!SameSession(process, _probe(), path, _clock.GetUtcNow()) ||
                        Describe(handle, path).Length < length || identity != PersistentIdentity(handle)) return new("changed");
                }
                // Stable semantic evidence, not a nonce changed by unrelated game log appends.
                var evidence = identity + SessionKey(process) + candidate.Handle.ToLowerInvariant() +
                    candidate.PlayerId + candidate.ObservedAt.UtcTicks;
                var candidateKey = IdentityKey(candidate);
                return new("candidate", candidate.Handle, candidate.ObservedAt, TextHash(evidence),
                    candidateKey == summary.TrustedGatewayKey,
                    summary.LoginKey is null || candidateKey == summary.LoginKey);
            }
        }
        catch (OperationCanceledException) { return new("cancelled"); }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.evidence_limit") { return new("limit"); }
        catch (LocalFirstUseException error) when (error.Code == "firstUse.evidence_changed") { return new("changed"); }
        catch (LocalFirstUseException) { return new("unsafe"); }
        catch (GameplayTimeException) { return new("unsafe"); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or DecoderFallbackException or
            ArgumentException or NotSupportedException or System.Security.SecurityException) { return new("unavailable"); }
    }

    internal static bool Matches(GameProcessSession process, string path, DateTimeOffset now) =>
        process.State == "running" && process.LogPath is not null && process.StartedAt is { } started &&
        started.Offset == TimeSpan.Zero && started >= DateTimeOffset.UnixEpoch && started <= now &&
        process.SessionId is { Length: > 0 and <= 256 } && !process.SessionId.Any(char.IsControl) &&
        process.LogPath.Equals(path, StringComparison.OrdinalIgnoreCase);
    internal static string SessionKey(GameProcessSession process) => TextHash(process.SessionId!);
    private static bool SameSession(GameProcessSession before, GameProcessSession after, string path, DateTimeOffset now) =>
        Matches(after, path, now) && before.StartedAt == after.StartedAt && before.SessionId == after.SessionId;
    private static bool Exists(string path)
    {
        try
        {
            if ((File.GetAttributes(path) & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0)
                throw new LocalFirstUseException("firstUse.source_invalid");
            return true;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return false; }
    }
    private static string TextHash(string text)
    {
        var bytes = Utf8.GetBytes(text);
        try { return Convert.ToHexString(SHA256.HashData(bytes)); }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
    private static string IdentityKey(LocalGameIdentityRecord record) =>
        TextHash(record.Handle.ToLowerInvariant() + "\0" + record.PlayerId);
    private static string AnchorHash(byte[] anchor) => Convert.ToHexString(SHA256.HashData(anchor));
    private string Hash(FileStream stream, long length, Action check, long start = 0)
    {
        stream.Position = start;
        var bytes = new byte[16 * 1024];
        using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        try
        {
            while (length > 0)
            {
                check();
                var read = stream.Read(bytes, 0, (int)Math.Min(length, bytes.Length));
                if (read == 0) throw new LocalFirstUseException("firstUse.evidence_changed");
                BytesRead += read;
                digest.AppendData(bytes.AsSpan(0, read)); length -= read;
            }
            return Convert.ToHexString(digest.GetHashAndReset());
        }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
    private sealed class Buffers : IDisposable
    {
        internal byte[] Block { get; } = new byte[16 * 1024];
        internal byte[] Line { get; } = new byte[64 * 1024];
        public void Dispose() { CryptographicOperations.ZeroMemory(Block); CryptographicOperations.ZeroMemory(Line); }
    }
    private sealed class Budget(TimeProvider clock, CancellationToken cancellation)
    {
        private readonly long _start = clock.GetTimestamp();
        internal void Check()
        {
            cancellation.ThrowIfCancellationRequested();
            if (clock.GetElapsedTime(_start) >= TimeSpan.FromSeconds(15))
                throw new LocalFirstUseException("firstUse.evidence_limit");
        }
    }
}
