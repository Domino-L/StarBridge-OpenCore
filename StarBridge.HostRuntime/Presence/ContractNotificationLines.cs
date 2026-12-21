namespace StarBridge.HostRuntime.Presence;

// Shared physical-line grammar for live reading and archive import. Joining keeps
// the first timestamp; repeated continuation timestamps belong to the same HUD event.
internal static class ContractNotificationLines
{
    internal const int MaximumLength = 65536;

    internal static bool IsIncompleteContractNotification(string line) =>
        IsContractNotification(line) && line.Count(c => c == '"') == 1;

    // Between the open quote and the timestamped queue trailer, allow exactly
    // one timestamped plain-text title line. Never consume a new diagnostic.
    internal enum Continuation { Interrupted, Middle, Complete }
    internal static Continuation ClassifyContinuation(string pending, bool hasMiddle, string line, out string body)
    {
        body = line;
        if (pending.Count(c => c == '"') != 1) return Continuation.Interrupted;
        if (line.StartsWith('<') && line.Length > 1 && char.IsAsciiDigit(line[1]))
        {
            var end = line.IndexOf('>');
            if (end < 0 || !DateTimeOffset.TryParse(line.AsSpan(1, end - 1),
                System.Globalization.CultureInfo.InvariantCulture,
                System.Globalization.DateTimeStyles.AssumeUniversal, out _)) return Continuation.Interrupted;
            body = line[(end + 1)..].TrimStart();
            if (!hasMiddle && body.Length > 0 && body[0] is not ('[' or '<') && !body.Contains('"'))
                return Continuation.Middle;
            if (!System.Text.RegularExpressions.Regex.IsMatch(body,
                "^[^\"\\r\\n]*\" \\[[0-9]+\\] to queue\\..*MissionId:",
                System.Text.RegularExpressions.RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100))) return Continuation.Interrupted;
        }
        else if (hasMiddle) return Continuation.Interrupted;
        return CompleteContractNotification(pending + " " + body) ? Continuation.Complete : Continuation.Interrupted;
    }

    internal static bool IsContractNotification(string line) =>
        line.Contains("<SHUDEvent_OnNotification> Added notification", StringComparison.Ordinal) &&
        new[] { "已接受合约", "Contract Accepted", "新的任务", "New Objective", "任务完成", "Objective Complete" }
            .Any(text => line.Contains(text, StringComparison.OrdinalIgnoreCase));

    internal static bool CompleteContractNotification(string line)
    {
        var field = line.IndexOf("ObjectiveId:", StringComparison.OrdinalIgnoreCase);
        return field >= 0 && line.IndexOf(']', field) >= 0 && line.Contains("MissionId:", StringComparison.OrdinalIgnoreCase);
    }
}
