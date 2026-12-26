namespace StarBridge.HostRuntime.Support;

using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using StarBridge.HostRuntime.Auth;

/// <summary>Read-only, bounded projection of the most recent sign-in, never a log export.</summary>
internal static class LoginDiagnosticsReport
{
    internal const int TailBytes = 256 * 1024;
    internal const int ReportBytes = 16 * 1024;
    internal const string IdentityStep = "game-identity";
    private static readonly HashSet<string> Allowed = new(StringComparer.Ordinal)
    {
        "step", "outcome", "status", "elapsedMs", "exceptionType", "reason", "source",
        "apiHost", "resourceHost", "wsHost", "isCN", "token", "me", "clientId",
        "codePresent", "stateValidated", "failure", "correlationId", "method", "stage",
        "kind", "result", "manifest", "oauthError", "missingCount", "capabilityCount",
        "trusted", "credentialDeleted", "memorySessionCleared"
    };
    private static readonly Regex Fields = new(@"(?:^|\s)([A-Za-z][A-Za-z0-9]*)=([^\s]+)", RegexOptions.CultureInvariant);
    private static readonly Regex Timestamp = new(@"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} [+-]\d{2}:\d{2})\]", RegexOptions.CultureInvariant);
    private static readonly Regex Sensitive = new(@"(?:token|code|state)=([^\s]+)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    internal static string Read(string? executable = null)
    {
        var root = HostDataRoot.CurrentRoot;
        var version = new ApplicationRuntimeFactsReader(root, executable).Read().ApplicationVersion ?? "unknown";
        var mode = "unknown";
        try
        {
            var path = Path.Combine(root, "scm-route-state.json");
            if (File.Exists(path)) mode = new ScmRouteState(path).Inspect().Mode;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        var report = new StringBuilder($"客户端版本: {version}\n当前时间: {DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss zzz}\n线路档位: {mode}\n");
        var lines = ReadTail(Path.Combine(root, "scm-auth-diagnostics.log"));
        var start = FindStart(lines);
        if (start < 0 && Directory.Exists(root))
        {
            var old = Directory.EnumerateFiles(root, "scm-auth-diagnostics*.log")
                .Where(path => !Path.GetFileName(path).Equals("scm-auth-diagnostics.log", StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
            if (old is not null)
            {
                lines = ReadTail(old).Concat(lines).ToArray();
                start = FindStart(lines);
            }
        }
        if (start < 0) return report.Append("没有记录：未找到最近一次登录。\n").ToString();
        // The last identity result decides; a later success clears an earlier stop.
        var identity = lines.Skip(start).Select(Parse).LastOrDefault(fields => fields.GetValueOrDefault("step") == IdentityStep);
        if (identity?.GetValueOrDefault("outcome") == "blocked")
            report.Append("登录结果: SCM 已授权，").Append(identity.GetValueOrDefault("reason") switch
            {
                "verificationRequired" => "被游戏身份验证拦下（账号还没有绑定游戏身份）",
                "reverifyRequired" or "revoked" => "被游戏身份验证拦下（需要重新验证）",
                "verificationPending" => "被游戏身份验证拦下（验证等待 SCM 确认）",
                "mismatch" => "游戏身份与所选日志不一致",
                _ => "游戏身份没有核对通过"
            }).Append('\n');
        var selected = new List<string>();
        for (var i = start - 1; i >= 0; i--)
            if (Parse(lines[i]).GetValueOrDefault("step") == "region-routing")
            { selected.Add(lines[i]); break; }
        // Handoff stages use their own correlation IDs. Keep the chronological
        // window, with the preceding route outside the 80-line sign-in limit.
        selected.AddRange(lines.Skip(start).Take(80));
        foreach (var line in selected)
        {
            var safe = Project(line);
            if (safe.Length == 0) continue;
            if (Encoding.UTF8.GetByteCount(report.ToString()) + Encoding.UTF8.GetByteCount(safe) + 1 > ReportBytes) break;
            report.Append(safe).Append('\n');
        }
        return report.ToString();
    }

    private static int FindStart(string[] lines) => Array.FindLastIndex(lines, line =>
    {
        var fields = Parse(line);
        return fields.GetValueOrDefault("step") == "sign-in" && fields.GetValueOrDefault("outcome") == "started";
    });

    private static Dictionary<string, string> Parse(string line)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (Match match in Fields.Matches(line)) result.TryAdd(match.Groups[1].Value, match.Groups[2].Value);
        return result;
    }

    private static string Project(string line)
    {
        var stamp = Timestamp.Match(line);
        if (!stamp.Success || !DateTimeOffset.TryParseExact(stamp.Groups[1].Value, "yyyy-MM-dd HH:mm:ss.fff zzz",
                CultureInfo.InvariantCulture, DateTimeStyles.None, out _)) return "";
        var result = new StringBuilder(stamp.Value);
        foreach (var (key, raw) in Parse(line))
        {
            if (!Allowed.Contains(key)) continue;
            // Endpoint() in OAuthPkceClient emits scheme + authority + absolute path.
            // Accept only that shape for token/me, even if a future writer changes.
            if (key is "token" or "me" && !IsEndpoint(raw)) continue;
            var value = Sensitive.Replace(raw, match => match.Groups[1].Length > 16 && !IsEndpoint(match.Groups[1].Value)
                && !(match.Groups[1].Value.Contains('.') && Uri.CheckHostName(match.Groups[1].Value) == UriHostNameType.Dns)
                ? "[omitted]" : match.Value);
            result.Append(' ').Append(key).Append('=').Append(value);
        }
        return result.ToString();
    }

    private static bool IsEndpoint(string value) => Uri.TryCreate(value, UriKind.Absolute, out var uri) &&
        uri.Scheme is "http" or "https" && uri.UserInfo.Length == 0 && uri.Query.Length == 0 && uri.Fragment.Length == 0;

    private static string[] ReadTail(string path)
    {
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var length = (int)Math.Min(file.Length, TailBytes);
            var offset = file.Length - length;
            file.Seek(offset, SeekOrigin.Begin);
            var bytes = new byte[length];
            var read = 0;
            while (read < length)
            {
                var count = file.Read(bytes, read, length - read);
                if (count == 0) break;
                read += count;
            }
            var text = Encoding.UTF8.GetString(bytes, 0, read);
            if (offset > 0)
            {
                var newline = text.IndexOf('\n');
                text = newline < 0 ? "" : text[(newline + 1)..];
            }
            return text.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return []; }
    }
}
