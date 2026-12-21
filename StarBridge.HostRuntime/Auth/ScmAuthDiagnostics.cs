using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;

namespace StarBridge.HostRuntime.Auth;

internal static class ScmAuthDiagnostics
{
    internal const string CorrelationHeader = "X-StarBridge-Correlation-Id";

    private static readonly object WriteLock = new();
    private static string? _cachedPath;
    private static long _bytes;
    private static int _writes;

    internal static string NewCorrelationId() => Guid.NewGuid().ToString("N")[..12];

    internal static Stopwatch Start(
        string correlationId,
        string step,
        string detail = "")
    {
        Write(correlationId, step, "started", detail);
        return Stopwatch.StartNew();
    }

    internal static void Completed(
        string correlationId,
        string step,
        Stopwatch stopwatch,
        string detail = "") =>
        Write(correlationId, step, "completed", WithElapsed(stopwatch, detail));

    internal static void Failed(
        string correlationId,
        string step,
        Stopwatch stopwatch,
        Exception exception,
        string detail = "")
    {
        var statusCode = exception is HttpRequestException requestException
            ? requestException.StatusCode
            : null;
        var safeDetail = $"{WithElapsed(stopwatch, detail)} exceptionType={exception.GetType().Name}";
        if (statusCode is not null)
        {
            safeDetail += $" status={(int)statusCode.Value}";
        }
        Write(correlationId, step, "failed", safeDetail);
    }

    internal static void Write(
        string correlationId,
        string step,
        string outcome,
        string detail = "") => Write(correlationId, step, outcome, detail, 8 * 1024 * 1024);

    internal static void Write(string correlationId, string step, string outcome, string detail, int limit)
    {
        try
        {
            var line = $"[{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss.fff zzz}] " +
                       $"correlationId={correlationId} step={step} outcome={outcome}";
            if (!string.IsNullOrWhiteSpace(detail))
            {
                line += " " + detail.Replace('\r', ' ').Replace('\n', ' ');
            }
            lock (WriteLock)
            {
                Append(StarBridge.HostRuntime.HostDataRoot.CurrentRoot, line + Environment.NewLine, limit);
            }
        }
        catch
        {
            // Authentication diagnostics must never alter the login result.
        }
    }

    private static void Append(string directory, string line, int limit)
    {
        var path = Path.Combine(directory, "scm-auth-diagnostics.log");
        var newer = Path.Combine(directory, "scm-auth-diagnostics.1.log");
        var older = Path.Combine(directory, "scm-auth-diagnostics.2.log");
        var count = System.Text.Encoding.UTF8.GetByteCount(line);
        var refresh = _cachedPath != path || _writes >= 64 || _bytes + count > limit;
        _cachedPath = null; // Any skipped or failed write forces a fresh size next time.
        for (var parent = new DirectoryInfo(directory); parent != null; parent = parent.Parent)
            if (IsLink(parent.FullName)) return;
        if (IsLink(path) || IsLink(newer) || IsLink(older)) return;
        Directory.CreateDirectory(directory);
        if (refresh)
        {
            var active = new FileInfo(path);
            _bytes = active.Exists ? active.Length : 0;
            _writes = 0;
        }
        if (_bytes > 0 && _bytes + count > limit)
        {
            if (File.Exists(newer)) File.Move(newer, older, overwrite: true);
            if (_bytes > 2L * limit) SaveTail(path, newer, limit);
            else File.Move(path, newer);
            _bytes = 0;
        }
        File.AppendAllText(path, line);
        _bytes += count;
        _writes++;
        _cachedPath = path;
    }

    private static bool IsLink(string path)
    {
        var attributes = new FileInfo(path).Attributes;
        return attributes != (FileAttributes)(-1) && attributes.HasFlag(FileAttributes.ReparsePoint);
    }

    private static void SaveTail(string path, string backup, int limit)
    {
        var temp = path + "." + Path.GetRandomFileName();
        var created = false;
        try
        {
            using var source = File.OpenRead(path);
            source.Seek(-limit - 1, SeekOrigin.End);
            var tail = new byte[limit + 1]; // Include the preceding LF if the cut is exactly aligned.
            source.ReadExactly(tail);
            var start = Array.IndexOf(tail, (byte)'\n') + 1;
            var end = Array.LastIndexOf(tail, (byte)'\n');
            if (start == 0 || end < start) return;
            using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write))
            {
                created = true;
                output.Write(tail, start, end - start + 1);
            }
            File.Move(temp, backup);
            created = false;
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        finally
        {
            try { if (created && !IsLink(temp)) File.Delete(temp); }
            finally { if (!IsLink(path)) File.Delete(path); }
        }
    }

    internal static string Endpoint(Uri endpoint) =>
        $"{endpoint.Scheme}://{endpoint.Authority}{endpoint.AbsolutePath}";

    private static string WithElapsed(Stopwatch stopwatch, string detail)
    {
        var elapsed = $"elapsedMs={stopwatch.ElapsedMilliseconds}";
        return string.IsNullOrWhiteSpace(detail) ? elapsed : $"{elapsed} {detail}";
    }
}
