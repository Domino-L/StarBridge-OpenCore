using System.Security.Cryptography;
using System.Text;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Presence;
using static StarBridge.HostRuntime.Presence.CheckedGameLogAccess;

namespace StarBridge.HostRuntime.Onboarding;

// Internal scan receipt only. Paths, hashes and numeric player IDs are never a wire contract.
internal sealed record LocalIdentityDiscoveryResult(string State, bool ScopeChecked = false,
    string? Handle = null, DateTimeOffset? ObservedAt = null, string? ScopeStamp = null,
    LocalGameEvidenceBaseline? Baseline = null);

/// <summary>
/// Identity-only discovery in a selected installation/version. No account, journal,
/// publication, gameplay time import or profile write. A candidate from this scan
/// is historical, including records inside Game.log; it is never a new-session receipt.
/// A later owner must re-scan/revalidate before explicit confirmation.
/// </summary>
internal sealed class LocalIdentityDiscovery(TimeProvider? timeProvider = null, Action? afterVerification = null)
{
    private const int MaximumArchives = 512;
    private const int MaximumAppendBytes = 1024 * 1024;
    private const long MaximumFileBytes = 64L * 1024 * 1024;
    private const long MaximumTotalBytes = 256L * 1024 * 1024;
    private static readonly TimeSpan TimeBudget = TimeSpan.FromSeconds(15);
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private readonly TimeProvider _clock = timeProvider ?? TimeProvider.System;

    internal LocalIdentityDiscoveryResult Scan(string gameLogPath, string version,
        CancellationToken cancellation = default)
    {
        var result = ScanScope(gameLogPath, version, includeArchives: true, cancellation);
        if (result.State != "archiveLimit") return result;

        // A large archive must not lock out the explicitly selected Game.log.
        // Scan that entire file as its own scope. An incomplete archive scan
        // must never supply identity or turn a missing identity into a fresh-session gate.
        var selected = ScanScope(gameLogPath, version, includeArchives: false, cancellation);
        return selected.State switch
        {
            "missing" => new("limit"),
            "conflict" => new("conflict"),
            _ => selected
        };
    }

    private LocalIdentityDiscoveryResult ScanScope(string gameLogPath, string version,
        bool includeArchives, CancellationToken cancellation)
    {
        var started = _clock.GetTimestamp();
        void Check()
        {
            cancellation.ThrowIfCancellationRequested();
            if (_clock.GetElapsedTime(started) >= TimeBudget) throw new DiscoveryFailure("limit");
        }
        var files = new List<OpenedLog>();
        try
        {
            Check();
            if (!OperatingSystem.IsWindows()) return new("unavailable");
            var path = ValidateSelection(gameLogPath, version);
            var directory = Path.GetDirectoryName(path)!;
            using var liveGuard = PinnedDirectories.Open(directory, Check);
            var backups = Path.Combine(directory, "logbackups");
            using var backupGuard = includeArchives && BackupExists(backups) ? PinnedDirectories.Open(backups, Check) : null;
            var names = ListScope(path, backups, backupGuard is not null, Check);
            long total = 0;
            foreach (var name in names)
            {
                Check();
                var handle = OpenChecked(name, directory: false, readContent: true);
                try
                {
                    var stamp = Describe(handle, name);
                    if (stamp.Length > MaximumFileBytes)
                        throw new DiscoveryFailure(name.Equals(path, StringComparison.OrdinalIgnoreCase) ? "limit" : "archiveLimit");
                    if (stamp.Length > MaximumTotalBytes - total)
                        throw new DiscoveryFailure("archiveLimit");
                    total += stamp.Length;
                    files.Add(new(name, new FileStream(handle, FileAccess.Read, 16 * 1024), stamp,
                        name.Equals(path, StringComparison.OrdinalIgnoreCase)));
                }
                catch { handle.Dispose(); throw; }
            }

            using var buffers = new ScanBuffers();
            using var generation = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            if (!includeArchives) generation.AppendData("selected-file-only\n"u8);
            var candidates = new Dictionary<(string Handle, string Id), LocalGameIdentityRecord>();
            var invalid = false;
            var now = _clock.GetUtcNow();
            var liveTailBytes = 0;
            foreach (var file in files)
            {
                Check();
                using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                // Confirmation must survive ordinary Game.log appends. Bind the live file identity
                // and complete valid or invalid identity lines in order. An ordinary SystemQuit is unrelated.
                // The baseline and the second pass still cover all L bytes, including a partial tail.
                using var evidence = file.IsLive ? IncrementalHash.CreateHash(HashAlgorithmName.SHA256) : null;
                var used = 0;
                var first = true;
                var afterCr = false;
                var remaining = file.Stamp.Length;
                while (remaining > 0)
                {
                    Check();
                    var read = file.Stream.Read(buffers.Block, 0, (int)Math.Min(remaining, buffers.Block.Length));
                    if (read == 0) throw new DiscoveryFailure("changed");
                    digest.AppendData(buffers.Block.AsSpan(0, read));
                    remaining -= read;
                    for (var i = 0; i < read; i++)
                    {
                        var value = buffers.Block[i];
                        if (afterCr && value == (byte)'\n') { afterCr = false; continue; }
                        afterCr = false;
                        if (value is (byte)'\r' or (byte)'\n')
                        {
                            Check();
                            var bytes = buffers.Line.AsSpan(0, used);
                            if (first && bytes.StartsWith("\uFEFF"u8)) bytes = bytes[3..];
                            var state = ParseLine(bytes, now, includeArchives, out var record);
                            if (evidence is not null && state != LocalGameIdentityLineState.Unrelated)
                            {
                                evidence.AppendData(buffers.Line.AsSpan(0, used));
                                evidence.AppendData("\n"u8);
                            }
                            invalid |= state == LocalGameIdentityLineState.Invalid;
                            if (record is not null)
                            {
                                var key = (record.Handle.ToLowerInvariant(), record.PlayerId);
                                if (candidates.TryGetValue(key, out var previous))
                                {
                                    if (record.ObservedAt > previous.ObservedAt) candidates[key] = record;
                                }
                                else if (candidates.Count < 2) candidates.Add(key, record);
                            }
                            first = false;
                            used = 0;
                            afterCr = value == (byte)'\r';
                        }
                        else
                        {
                            if (used == buffers.Line.Length) throw new DiscoveryFailure("limit");
                            buffers.Line[used++] = value;
                        }
                    }
                }
                if (file.IsLive) liveTailBytes = used;
                else if (used > 0 && HasIdentityTail(buffers.Line.AsSpan(0, used), now))
                    throw new DiscoveryFailure("incomplete");
                file.Verify();
                var stamp = file.Stamp;
                var header = Utf8.GetBytes(file.IsLive
                    ? $"live:{stamp.Volume:X8}{stamp.IndexHigh:X8}{stamp.IndexLow:X8}{stamp.Created:X16}"
                    : file.Path + "\n" + stamp);
                try { generation.AppendData(header); }
                finally { CryptographicOperations.ZeroMemory(header); }
                var hash = digest.GetHashAndReset();
                generation.AppendData(evidence?.GetHashAndReset() ?? hash);
                file.ContentHash = hash;
            }
            Check();
            // Recheck all open files after reading the whole scope, not just after each file.
            foreach (var file in files)
            {
                Check();
                file.Verify();
                // Metadata alone is not a content snapshot (e.g. an open writer or
                // coarse timestamp filesystem). A second bounded pass checks bytes too.
                file.Stream.Position = 0;
                using var repeat = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                var remaining = file.Stamp.Length;
                while (remaining > 0)
                {
                    Check();
                    var read = file.Stream.Read(buffers.Block, 0, (int)Math.Min(remaining, buffers.Block.Length));
                    if (read == 0) throw new DiscoveryFailure("changed");
                    remaining -= read;
                    repeat.AppendData(buffers.Block.AsSpan(0, read));
                }
                var hash = repeat.GetHashAndReset();
                try
                {
                    if (!CryptographicOperations.FixedTimeEquals(hash, file.ContentHash!))
                        throw new DiscoveryFailure("changed");
                }
                finally { CryptographicOperations.ZeroMemory(hash); }
                file.Verify();
            }
            if ((includeArchives && BackupExists(backups) != (backupGuard is not null)) ||
                !names.SequenceEqual(ListScope(path, backups, backupGuard is not null, Check), StringComparer.OrdinalIgnoreCase))
                throw new DiscoveryFailure("changed");
            Check();
            var scopeStamp = Convert.ToHexString(generation.GetHashAndReset());
            var live = files.SingleOrDefault(f => f.IsLive);
            afterVerification?.Invoke();
            if (live is not null) CheckAppend(live, liveTailBytes, buffers, now, Check);
            var baseline = live is null ? new LocalGameEvidenceBaseline(now, null, 0, null, null, null) :
                new(now, PersistentIdentity(live.Stream.SafeFileHandle), live.Stamp.Length,
                    Convert.ToHexString(live.ContentHash!), null, null);
            if (invalid || candidates.Count > 1) return new("conflict", true, ScopeStamp: scopeStamp, Baseline: baseline);
            if (candidates.Count == 0) return new("missing", true, ScopeStamp: scopeStamp, Baseline: baseline);
            var candidate = candidates.Single().Value;
            return new("candidate", true, candidate.Handle, candidate.ObservedAt, scopeStamp, baseline);
        }
        catch (OperationCanceledException) { return new("cancelled"); }
        catch (DiscoveryFailure error) { return new(error.State); }
        catch (GameplayTimeException) { return new("unsafe"); }
        catch (LocalFirstUseException) { return new("unsafe"); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or
            ArgumentException or NotSupportedException or System.Security.SecurityException or DecoderFallbackException)
        { return new("unavailable"); }
        finally { foreach (var file in files) file.Dispose(); }
    }

    private static void CheckAppend(OpenedLog live, int tailBytes, ScanBuffers buffers,
        DateTimeOffset now, Action check)
    {
        // Freeze one end offset so continuous diagnostic writes cannot prolong this scan.
        // Rejoin the original partial line in case a marker or record straddles L.
        var end = live.Verify();
        var growth = end - live.Stamp.Length;
        if (growth == 0) return;
        // The first pass resets used after either CR or LF. Reuse that count instead
        // of searching backwards. A partial line needs a preceding delimiter
        // within the lookback, even when the lookback reaches the file head.
        var start = live.Stamp.Length - tailBytes;
        if (tailBytes > 0 && (start <= 0 || tailBytes == buffers.Line.Length))
            throw new DiscoveryFailure("changed");
        var remaining = end - start;
        if (remaining > MaximumAppendBytes) throw new DiscoveryFailure("changed");
        live.Stream.Position = start;
        var used = 0;
        while (remaining > 0)
        {
            check();
            var read = live.Stream.Read(buffers.Block, 0, (int)Math.Min(remaining, buffers.Block.Length));
            if (read == 0) throw new DiscoveryFailure("changed");
            remaining -= read;
            for (var i = 0; i < read; i++)
            {
                var value = buffers.Block[i];
                if (value is (byte)'\r' or (byte)'\n')
                {
                    if (used > 0 && ParseLine(buffers.Line.AsSpan(0, used), now, includeArchives: false,
                            out _) != LocalGameIdentityLineState.Unrelated)
                        throw new DiscoveryFailure("changed");
                    used = 0;
                    continue;
                }
                if (used == buffers.Line.Length) throw new DiscoveryFailure("changed");
                buffers.Line[used++] = value;
            }
        }
        if (used > 0 && HasIdentityTail(buffers.Line.AsSpan(0, used), now))
            throw new DiscoveryFailure("changed");
        check();
        if (live.Verify() < end) throw new DiscoveryFailure("changed");
    }

    private static bool HasIdentityTail(ReadOnlySpan<byte> bytes, DateTimeOffset now)
    {
        // An unfinished line can also end inside a UTF-8 character.
        return HasIdentityMarker(Encoding.Latin1.GetString(bytes)) ||
            ParseLine(bytes, now, includeArchives: false, out _) != LocalGameIdentityLineState.Unrelated;
    }

    private static bool HasIdentityMarker(string markers) =>
        markers.Contains("nickname", StringComparison.OrdinalIgnoreCase) ||
        markers.Contains("playerGEID", StringComparison.OrdinalIgnoreCase);

    private static LocalGameIdentityLineState ParseLine(ReadOnlySpan<byte> bytes, DateTimeOffset now,
        bool includeArchives, out LocalGameIdentityRecord? record)
    {
        try { return LocalGameIdentityLine.Parse(Utf8.GetString(bytes), now, out record); }
        catch (DecoderFallbackException) when (!includeArchives)
        {
            // Some game diagnostics contain non-UTF-8 bytes. Inspect ASCII markers
            // conservatively but never parse a decoded replacement as identity.
            record = null;
            var markers = Encoding.Latin1.GetString(bytes);
            return HasIdentityMarker(markers) ||
                   markers.Contains("SystemQuit", StringComparison.OrdinalIgnoreCase)
                ? LocalGameIdentityLineState.Invalid : LocalGameIdentityLineState.Unrelated;
        }
    }

    private static string ValidateSelection(string path, string version)
        => LocalGameEvidenceValidation.SelectionPath(path, version);

    private static bool CurrentExists(string path)
    {
        try
        {
            if ((File.GetAttributes(path) & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != 0)
                throw new DiscoveryFailure("unsafe");
            return true;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return false; }
    }

    private static bool BackupExists(string path)
    {
        try
        {
            var attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReparsePoint) != 0 || (attributes & FileAttributes.Directory) == 0)
                throw new DiscoveryFailure("unsafe");
            return true;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return false; }
    }

    private static string[] ListScope(string path, string backups, bool exists, Action check)
    {
        var files = new List<string>();
        if (CurrentExists(path)) files.Add(path);
        var archives = 0;
        if (exists)
        {
            var options = new EnumerationOptions { RecurseSubdirectories = false, IgnoreInaccessible = false,
                AttributesToSkip = 0, MatchType = MatchType.Simple, MatchCasing = MatchCasing.CaseInsensitive };
            foreach (var file in Directory.EnumerateFiles(backups, "*.log", options))
            {
                check();
                if (archives++ == MaximumArchives) throw new DiscoveryFailure("archiveLimit");
                files.Add(file);
            }
        }
        return files.Order(StringComparer.OrdinalIgnoreCase).ToArray();
    }

    private sealed class OpenedLog(string path, FileStream stream, FileStamp stamp, bool isLive) : IDisposable
    {
        internal string Path { get; } = path;
        internal FileStream Stream { get; } = stream;
        internal FileStamp Stamp { get; } = stamp;
        internal bool IsLive { get; } = isLive;
        internal byte[]? ContentHash { get; set; }
        internal long Verify()
        {
            var current = Describe(Stream.SafeFileHandle, Path);
            if (IsLive ? current.Length < Stamp.Length || current.Volume != Stamp.Volume ||
                current.IndexHigh != Stamp.IndexHigh || current.IndexLow != Stamp.IndexLow ||
                current.Created != Stamp.Created : current != Stamp)
                throw new DiscoveryFailure("changed");
            return current.Length;
        }
        public void Dispose()
        {
            Stream.Dispose();
            if (ContentHash is { } hash) CryptographicOperations.ZeroMemory(hash);
        }
    }
    private sealed class ScanBuffers : IDisposable
    {
        internal byte[] Block { get; } = new byte[16 * 1024];
        internal byte[] Line { get; } = new byte[64 * 1024];
        public void Dispose()
        {
            CryptographicOperations.ZeroMemory(Block);
            CryptographicOperations.ZeroMemory(Line);
        }
    }
    private sealed class DiscoveryFailure(string state) : Exception
    {
        internal string State { get; } = state;
    }
}
