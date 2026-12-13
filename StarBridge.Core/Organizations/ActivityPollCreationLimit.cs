namespace StarBridge.Core.Organizations;

/// <summary>Tracks admitted create intents across organizations for one relay process.</summary>
public sealed class ActivityPollCreationLimit(TimeProvider? clock = null)
{
    private static readonly TimeSpan Window = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan Retention = TimeSpan.FromHours(24);
    private readonly TimeProvider time = clock ?? TimeProvider.System;
    private readonly object gate = new();
    private readonly Dictionary<string, Dictionary<(string Type, string Id, string Operation), DateTimeOffset>> accounts =
        new(StringComparer.Ordinal);
    private DateTimeOffset nextSweep;

    public int? Admit(string subject, string scopeType, string scopeId, string operationId)
    {
        lock (gate)
        {
            var now = time.GetUtcNow();
            if (now >= nextSweep)
            {
                foreach (var account in accounts.ToArray())
                {
                    foreach (var attempt in account.Value.Where(row => row.Value + Retention <= now).ToArray())
                        account.Value.Remove(attempt.Key);
                    if (account.Value.Count == 0) accounts.Remove(account.Key);
                }
                nextSweep = now.AddMinutes(1);
            }
            if (!accounts.TryGetValue(subject, out var attempts))
                accounts[subject] = attempts = [];
            var key = (scopeType, scopeId, operationId);
            if (attempts.TryGetValue(key, out var admitted) && admitted + Retention > now) return null;
            var inWindow = attempts.Values.Where(date => date + Window > now).ToArray();
            if (inWindow.Length >= 3)
                return Math.Max(1, (int)Math.Ceiling((inWindow.Min() + Window - now).TotalSeconds));
            attempts[key] = now;
            return null;
        }
    }
}
