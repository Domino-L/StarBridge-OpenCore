using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

/// <summary>Opaque references for the visited accounts a page may salute. The internal account id stays
/// in the Host. A reference works only for the account that opened the page.</summary>
internal sealed class ProfileSaluteTargets
{
    private const string Prefix = "salute-";
    private const int Maximum = 256;
    private readonly object _lock = new();
    private readonly Dictionary<string, (BridgeAccountContext Viewer, string Subject)> _targets = new(StringComparer.Ordinal);
    private readonly Queue<string> _order = new();

    internal static bool IsReference(string value) => value.StartsWith(Prefix, StringComparison.Ordinal);

    internal string Issue(BridgeAccountContext viewer, string subject)
    {
        lock (_lock)
        {
            foreach (var (known, target) in _targets)
                if (target.Subject == subject && target.Viewer == viewer) return known;
            var reference = Prefix + Guid.NewGuid().ToString("N");
            _targets.Add(reference, (viewer, subject));
            _order.Enqueue(reference);
            while (_order.Count > Maximum) _targets.Remove(_order.Dequeue());
            return reference;
        }
    }

    internal string? Resolve(BridgeAccountContext viewer, string reference)
    {
        lock (_lock)
            return _targets.TryGetValue(reference, out var target) && target.Viewer == viewer ? target.Subject : null;
    }
}
