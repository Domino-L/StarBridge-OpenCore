using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;

namespace StarBridge.HostRuntime.Updates;

internal sealed class AutoUpdateDownloader(AutoUpdateStore store, HttpClient http,
    Func<string, string, CancellationToken, Task> verifyPublisher, Action<string> diagnostic,
    Action? beforePublishRename = null)
{
    internal const long DiskReserve = 2L * 1024 * 1024 * 1024;
    private const uint CandidateAccess = AutoUpdateFiles.ReadData | AutoUpdateFiles.WriteData | AutoUpdateFiles.DeleteAccess;
    private static readonly TimeSpan ReadTimeout = TimeSpan.FromSeconds(30);
    private readonly HashSet<string> _withoutRange = new(StringComparer.Ordinal);
    private readonly HashSet<string> _unusableFiles = new(StringComparer.Ordinal);
    private readonly HashSet<string> _unsafeCandidates = new(StringComparer.Ordinal);

    internal async Task<AutoUpdateFile> PrepareAsync(FlutterUpdateChannelRelease release, bool? domestic,
        Func<long> freeBytes, Action<long> progress, CancellationToken cancellation)
    {
        var directories = store.OpenDirectories();
        try
        {
            return await PrepareAsync(directories.Downloads, release, domestic, freeBytes, progress, cancellation);
        }
        catch (InvalidDataException error) when (error.Message == "auto-update-file-case-alias")
        {
            _unsafeCandidates.Add(release.DownloadSha256);
            throw;
        }
    }

    private async Task<AutoUpdateFile> PrepareAsync(AutoUpdateDirectory directory, FlutterUpdateChannelRelease release,
        bool? domestic, Func<long> freeBytes, Action<long> progress, CancellationToken cancellation)
    {
        var sha = release.DownloadSha256;
        var partial = AutoUpdateStore.PackageFileName(sha, ".partial");
        var completed = AutoUpdateStore.PackageFileName(sha, ".exe");
        cancellation.ThrowIfCancellationRequested();
        var names = directory.Names();
        var hasCaseAlias = names.Any(name =>
            CaseAlias(name, partial) || CaseAlias(name, completed));
        if (hasCaseAlias) _unsafeCandidates.Add(sha);
        if (_unsafeCandidates.Contains(sha)) throw new InvalidDataException("auto-update-package-case-alias");

        store.CleanOtherPackages(directory, names, sha);
        ThrowIfFinalUnavailable(completed);
        AutoUpdateFile? cached;
        try { cached = directory.Open(completed); }
        catch (Exception error) when (CanDiscard(error))
        {
            MarkUnusable(completed, error);
            throw;
        }
        if (cached is not null)
        {
            try
            {
                await VerifyFinalAsync(cached, release, cancellation);
                await DeleteByNameAsync(directory, partial);
                return cached;
            }
            catch (InvalidDataException error) when (CanDiscard(error) && !cancellation.IsCancellationRequested)
            {
                cached.Dispose();
                await DeleteByNameAsync(directory, completed, cached.Id);
                diagnostic($"step=cached-package {AutoUpdateDiagnostics.Failure(error)}");
            }
            catch { cached.Dispose(); throw; }
        }
        ThrowIfFinalUnavailable(completed);
        if (freeBytes() < release.DownloadBytes + DiskReserve) throw new AutoUpdateLowDiskException();

        var mirrors = FlutterUpdateMirror.Order(release.DownloadUrls, domestic);
        for (var i = 0; i < mirrors.Length; i++)
        {
            cancellation.ThrowIfCancellationRequested();
            AutoUpdateFile? candidate = null;
            AutoUpdateFileId? publishedId = null;
            AutoUpdateFile? lease = null;
            try
            {
                await DownloadAsync(directory, new Uri(mirrors[i].Url), partial, completed, release.DownloadBytes,
                    progress, file => candidate = file, cancellation);
                var written = candidate!;
                written.Stream.Flush(flushToDisk: true);
                await VerifyBytesAsync(written, release, cancellation);
                cancellation.ThrowIfCancellationRequested();
                EnsureFinalAvailable(directory, completed);
                written.Check();
                written.Dispose();
                beforePublishRename?.Invoke();
                try
                {
                    await RetrySharingAsync("publish", () =>
                        directory.Move(written.Name, completed, overwrite: false, expectedId: written.Id), cancellation);
                }
                catch (Exception error) when (CanDiscard(error))
                {
                    MarkUnusable(completed, error);
                    throw;
                }
                publishedId = written.Id;
                candidate = null;
                await RetrySharingAsync("open-published", () => lease = directory.Open(completed), cancellation);
                RequireSame(lease, written.Id);
                await VerifyFinalAsync(lease!, release, cancellation);
                var verified = lease!;
                lease = null;
                return verified;
            }
            catch (Exception error) when (!cancellation.IsCancellationRequested &&
                !_unusableFiles.Contains(completed) &&
                error.Message != "auto-update-file-case-alias" &&
                (AutoUpdateDiagnostics.IsStorageFailure(error) || error is HttpRequestException or
                    OperationCanceledException or CryptographicException or TimeoutException))
            {
                lease?.Dispose();
                lease = null;
                if (publishedId is { } id)
                    await DeleteByNameAsync(directory, completed, id);
                else if (candidate is not null && error is InvalidDataException or CryptographicException)
                {
                    await DeleteCandidateAsync(directory, candidate);
                    candidate = null;
                }
                ThrowIfFinalUnavailable(completed);
                diagnostic($"mirror={i + 1} {AutoUpdateDiagnostics.Failure(error)}");
            }
            finally
            {
                if (candidate is not null && AutoUpdateStore.IsStagingPackageName(candidate.Name))
                    await DeleteCandidateAsync(directory, candidate);
                lease?.Dispose();
                candidate?.Dispose();
            }
        }
        cancellation.ThrowIfCancellationRequested();
        throw new InvalidDataException("auto-download-mirrors-exhausted");
    }

    private async Task DownloadAsync(AutoUpdateDirectory directory, Uri uri, string partial, string completed, long expected,
        Action<long> progress, Action<AutoUpdateFile?> record, CancellationToken cancellation)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(TimeSpan.FromMinutes(10));
        var token = deadline.Token;
        var mirror = uri.GetLeftPart(UriPartial.Path);
        var output = OpenPartial(directory, partial);
        record(output);
        var length = output.Stream.Length;
        if (length == expected) return;
        if (length > expected) { ResetPartial(); length = 0; }
        var offset = _withoutRange.Contains(mirror) ? 0 : length;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            EnsureFinalAvailable(directory, completed);
            using var request = new HttpRequestMessage(HttpMethod.Get, uri);
            if (offset > 0) request.Headers.Range = new RangeHeaderValue(offset, null);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
            if (offset > 0 && (response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable ||
                response.StatusCode == HttpStatusCode.PartialContent &&
                !ValidRange(response.Content.Headers.ContentRange, offset, expected)))
            {
                ResetPartial();
                offset = 0;
                continue;
            }
            if (response.StatusCode == HttpStatusCode.OK)
            {
                if (offset > 0) _withoutRange.Add(mirror);
                offset = 0;
            }
            else if (response.StatusCode != HttpStatusCode.PartialContent || offset == 0)
                throw new HttpRequestException("Installer response was rejected.", null, response.StatusCode);

            if (response.Content.Headers.ContentLength is long lengthHeader && lengthHeader != expected - offset)
                throw new InvalidDataException("auto-download-size-mismatch");
            await CopyAsync(response.Content, output, offset, expected, progress, token);
            return;
        }

        void ResetPartial()
        {
            var name = output.Name;
            if (!DeleteOpenCandidate(output)) throw new IOException("auto-update-partial-unavailable");
            record(null);
            output = directory.Open(name, CandidateAccess, FileShare.None, AutoUpdateFiles.CreateNew)!;
            record(output);
        }
    }

    private AutoUpdateFile OpenPartial(AutoUpdateDirectory directory, string partial)
    {
        if (!_unusableFiles.Contains(partial))
        {
            try { return directory.Open(partial, CandidateAccess, FileShare.None, AutoUpdateFiles.OpenIf)!; }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException &&
                error is not InvalidDataException)
            { MarkUnusable(partial, error); }
        }
        var staging = partial[..64] + "." + Guid.NewGuid().ToString("N")[..8] + ".partial";
        return directory.Open(staging, CandidateAccess, FileShare.None, AutoUpdateFiles.CreateNew)!;
    }

    private void EnsureFinalAvailable(AutoUpdateDirectory directory, string completed)
    {
        ThrowIfFinalUnavailable(completed);
        try
        {
            using var occupied = directory.Open(completed, share: FileShare.None);
            if (occupied is not null) throw new InvalidDataException("auto-update-completed-unavailable");
        }
        catch (Exception error) when (CanDiscard(error))
        {
            MarkUnusable(completed, error);
            throw;
        }
    }

    private void ThrowIfFinalUnavailable(string completed)
    {
        if (_unusableFiles.Contains(completed))
            throw new InvalidDataException("auto-update-completed-unavailable");
    }

    private static bool ValidRange(ContentRangeHeaderValue? range, long offset, long expected) =>
        range is { Unit: "bytes" } && range.From == offset && range.Length == expected && range.To == expected - 1;

    private static async Task CopyAsync(HttpContent content, AutoUpdateFile file, long offset, long expected,
        Action<long> progress, CancellationToken token)
    {
        using var input = await content.ReadAsStreamAsync(token);
        file.Check();
        var output = file.Stream;
        if (offset == 0) output.SetLength(0);
        else if (output.Length != offset) throw new InvalidDataException("auto-partial-changed");
        output.Position = offset;
        progress(offset);
        var buffer = new byte[81920];
        while (true)
        {
            using var readTimeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            readTimeout.CancelAfter(ReadTimeout);
            var read = await input.ReadAsync(buffer, readTimeout.Token);
            if (read == 0) break;
            offset += read;
            if (offset > expected) throw new InvalidDataException("auto-download-size-mismatch");
            file.Check();
            await output.WriteAsync(buffer.AsMemory(0, read), token);
            progress(offset);
        }
        if (offset != expected) throw new InvalidDataException("auto-download-size-mismatch");
    }

    private async Task VerifyFinalAsync(AutoUpdateFile lease,
        FlutterUpdateChannelRelease release, CancellationToken cancellation)
    {
        await VerifyBytesAsync(lease, release, cancellation);
        try { await verifyPublisher(lease.Path, release.Version, cancellation); }
        catch (Exception error) when (!cancellation.IsCancellationRequested &&
            error is IOException or InvalidDataException or CryptographicException or TimeoutException or OperationCanceledException)
        { throw new InvalidDataException("auto-publisher-verification-failed"); }
        lease.Check();
    }

    private static async Task VerifyBytesAsync(AutoUpdateFile file, FlutterUpdateChannelRelease release,
        CancellationToken cancellation)
    {
        file.Check();
        var stream = file.Stream;
        if (stream.Length != release.DownloadBytes) throw new InvalidDataException("auto-download-size-mismatch");
        stream.Position = 0;
        var sha256 = Convert.ToHexString(await SHA256.HashDataAsync(stream, cancellation));
        if (!string.Equals(sha256, release.DownloadSha256, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("auto-download-hash-mismatch");
    }

    private static void RequireSame(AutoUpdateFile? file, AutoUpdateFileId id)
    {
        if (file?.Id != id) throw new InvalidDataException("auto-update-package-object-changed");
    }

    // A reader can acquire a non-delete-sharing handle as soon as the writer or
    // publisher lease closes. Repeat the checked operation, never a raw path move
    // or delete. Five delays total 310 ms. Collisions and access denials are final.
    private async Task RetrySharingAsync(string step, Action operation, CancellationToken cancellation = default)
    {
        for (var retry = 0; ; retry++)
        {
            cancellation.ThrowIfCancellationRequested();
            try { operation(); return; }
            catch (IOException error) when (retry < 5 && error.HResult == unchecked((int)0x80070020) &&
                error.Message is "auto-update-rename" or "auto-update-file-open" or "auto-update-delete")
            {
                if (retry == 0) diagnostic($"step={step} retry=sharing {AutoUpdateDiagnostics.Failure(error)}");
                await Task.Delay(10 << retry, cancellation);
            }
        }
    }

    private async Task DeleteCandidateAsync(AutoUpdateDirectory directory, AutoUpdateFile candidate)
    {
        // Only a failed publish rename has already released the exclusive writer.
        if (candidate.IsClosed) await DeleteByNameAsync(directory, candidate.Name, candidate.Id);
        else DeleteOpenCandidate(candidate);
    }

    private bool DeleteOpenCandidate(AutoUpdateFile candidate)
    {
        // Do not expose invalid bytes to a competing reader between close and delete.
        try { candidate.DeleteOnClose(); return true; }
        catch (Exception error) when (CanDiscard(error))
        { MarkUnusable(candidate.Name, error); return false; }
        finally { candidate.Dispose(); }
    }

    private async Task DeleteByNameAsync(AutoUpdateDirectory directory, string name, AutoUpdateFileId? id = null)
    {
        try
        {
            if (id is null) directory.Delete(name);
            else await RetrySharingAsync("discard-package", () => directory.Delete(name, id));
        }
        catch (Exception error) when (CanDiscard(error))
        { MarkUnusable(name, error); }
    }

    private void MarkUnusable(string name, Exception error)
    {
        if (!AutoUpdateStore.IsStagingPackageName(name)) _unusableFiles.Add(name);
        diagnostic($"step=discard-package {AutoUpdateDiagnostics.Failure(error)}");
    }

    private static bool CanDiscard(Exception error) => AutoUpdateDiagnostics.IsStorageFailure(error) &&
        error.Message != "auto-update-file-case-alias";

    private static bool CaseAlias(string name, string expected) =>
        string.Equals(name, expected, StringComparison.OrdinalIgnoreCase) &&
        !string.Equals(name, expected, StringComparison.Ordinal);
}

internal sealed class AutoUpdateLowDiskException : Exception;

internal static class AutoUpdateDiagnostics
{
    internal static bool IsStorageFailure(Exception error) =>
        error is IOException or InvalidDataException or UnauthorizedAccessException or NotSupportedException;

    internal static string Failure(Exception error)
    {
        var result = $"exceptionType={error.GetType().Name}";
        if (error is IOException) result += $" code={error.HResult:X8}";
        if (error is HttpRequestException { StatusCode: { } status }) result += $" status={(int)status}";
        if (error.Message is "unsafe-auto-update-directory" or "unsafe-auto-update-file" or
            "auto-update-directory-open" or "auto-update-drive-open" or "auto-update-directory-list" or "auto-update-long-path" or
            "auto-update-package-case-alias" or "auto-update-file-case-alias" or "auto-update-package-object-changed" or
            "auto-update-delete" or "auto-update-rename" or "auto-update-file-open" or
            "auto-update-completed-unavailable" or "auto-update-partial-unavailable" or
            "auto-download-size-mismatch" or "auto-download-hash-mismatch" or "auto-publisher-verification-failed")
            result += $" reason={error.Message}";
        return result;
    }

    internal static void Write(string detail) =>
        Auth.ScmAuthDiagnostics.Write("auto-update", "applicationUpdates.automatic", "observation", detail);
}
