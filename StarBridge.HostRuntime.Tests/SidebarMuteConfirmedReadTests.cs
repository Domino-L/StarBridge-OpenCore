using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// 待办 59 R1 P1: the sidebar mute projection must not publish "not muted" when
// a saved v2 policy is damaged and no v1 file stands in.
internal static class SidebarMuteConfirmedReadTests
{
    private static readonly BridgeAccountContext Owner = new("fixture", "fixture", "sidebar-mute-synthetic");
    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }

    internal static Task Run()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-sidebar-mute-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new NotificationPolicyStore(root);
            var fresh = store.ReadConfirmed(Owner);
            Check(fresh is { Rules.Length: 0 }, "No saved policy is a confirmed empty policy (every source normal).");

            var source = NotificationPolicyStore.Organization("SYNTHETIC", DateTimeOffset.UtcNow.AddDays(-1));
            store.Save(Owner, 0, Guid.NewGuid().ToString("N"),
                [new NotificationPolicyRule(source, NotificationSourceMode.DoNotDisturb)], () => true, extended: true);
            var saved = store.ReadConfirmed(Owner);
            Check(saved?.For(source) == NotificationSourceMode.DoNotDisturb, "A readable saved policy is confirmed as saved.");

            foreach (var file in Directory.GetFiles(Path.Combine(root, "notification-policies-v2"), "*.json"))
                File.WriteAllText(file, "{ damaged");
            foreach (var legacy in Directory.Exists(Path.Combine(root, "notification-policies-v1"))
                         ? Directory.GetFiles(Path.Combine(root, "notification-policies-v1"), "*.json") : [])
                File.Delete(legacy);
            Check(store.ReadConfirmed(Owner) is null, "A damaged v2 policy without v1 confirms no mode.");
            Check(store.Read(Owner).Rules.Length == 0, "The ordinary read keeps its existing empty fallback.");
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
        return Task.CompletedTask;
    }
}
