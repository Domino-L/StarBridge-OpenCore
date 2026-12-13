namespace StarBridge.HostRuntime.Onboarding;

// Installed game-identity gate changes and first-use failures.
// Reason codes only: never a handle, profile, source, path or account value.
internal static class FirstUseIdentityDiagnostics
{
    internal const string FileName = "first-use-identity-diagnostics.log";
    private const long MaximumBytes = 64 * 1024;
    private static readonly object Gate = new();
    private static string? _last;

    internal static string? Last { get { lock (Gate) return _last; } }

    internal static void Note(string reason)
    {
        lock (Gate)
        {
            if (reason == _last) return;
            var previous = _last;
            _last = reason;
            Append($"installedIdentity from={previous ?? "start"} to={reason}");
        }
    }

    internal static void NoteOnlineReview(string action, string code)
    {
        lock (Gate) Append($"onlineReview action={action} code={code}");
    }

    internal static void NoteOnboarding(string name, string action, string code)
    {
        lock (Gate) Append($"onboarding name={name} action={action} code={code}");
    }

    internal static void NoteGameLogRead(int error)
    {
        var reason = error switch { 32 => "sharing", 5 => "denied", _ => "other" };
        lock (Gate) Append($"gamelog read={reason}");
    }

    internal static void NoteGameLogIdentityUnsupported()
    {
        lock (Gate) Append("gamelog identity=unsupported");
    }

    internal static void NoteStateWrite(string reason, string? rule = null)
    {
        lock (Gate) Append(rule is null ? $"firststate write={reason}" : $"firststate write={reason} rule={rule}");
    }

    internal static void NoteStateReset(bool succeeded, bool deferredPending)
    {
        var result = succeeded ? "firststate reset=ok" : "firststate reset=failed";
        if (deferredPending) result += " deferred=pending";
        lock (Gate) Append(result);
    }

    private static void Append(string note)
    {
        try
        {
            var directory = HostDataRoot.CurrentRoot;
            Directory.CreateDirectory(directory);
            var path = Path.Combine(directory, FileName);
            if (File.Exists(path) && new FileInfo(path).Length > MaximumBytes) File.Delete(path);
            File.AppendAllText(path, $"[{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss.fff zzz}] {note}" + Environment.NewLine);
        }
        catch
        {
            // Diagnostics never change the gate's answer.
        }
    }
}
