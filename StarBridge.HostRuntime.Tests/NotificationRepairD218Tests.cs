using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// D218 (user chose 甲, 11-25): the one-time repair of the exact triple the 0.7.3
// organization notification page wrote on any save (chat=inherit,
// announcement=disabled, activity=disabled).
internal static class NotificationRepairD218Tests
{
    private static readonly BridgeAccountContext Owner = new("fixture", "fixture", "repair-d218-synthetic");
    private static readonly DateTimeOffset Day = new(2026, 11, 8, 12, 0, 0, TimeSpan.Zero);
    private static int _checks;
    private static void Check(bool value, string message) { _checks++; if (!value) throw new Exception(message); }

    private static readonly NotificationTypeRule[] Written =
        [new("chat", "inherit"), new("announcement", "disabled"), new("activity", "disabled")];

    private static string[] Sources() =>
        [NotificationPolicyStore.Organization("SYNTHETIC", Day.AddDays(-1)), NotificationPolicyStore.OfficialFleet("officialFleet:7")];

    private static (string root, NotificationPolicyStore store) Fresh(NotificationTypeRule[]? types)
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-repair-d218-" + Guid.NewGuid().ToString("N"));
        var store = new NotificationPolicyStore(root);
        // A file the 0.7.3 page left: written once, then without the marker 0.7.3 never wrote.
        store.Save(Owner, 0, Guid.NewGuid().ToString("N"), Sources().Select(source =>
            new NotificationPolicyRule(source, NotificationSourceMode.Normal) { TypeRules = types }).ToArray(), () => true, extended: true);
        Check(Marker(root).Length > 0, "A v2 file first written by this version is marked.");
        File.Delete(Marker(root));
        return (root, new NotificationPolicyStore(root));
    }

    private static string Mode(NotificationPolicyRule rule, string type) =>
        rule.TypeRules?.SingleOrDefault(t => t.Type == type)?.Mode ?? "(none)";

    private static string Marker(string root) =>
        Directory.GetFiles(root, "*.d218", SearchOption.AllDirectories).SingleOrDefault() ?? "";

    internal static Task Run()
    {
        _checks = 0;
        // 1. The exact triple goes back to the defaults, for organization and main fleet.
        var (root, store) = Fresh(Written);
        try {
            var read = new NotificationPolicyStore(root).Read(Owner);
            foreach (var source in Sources()) {
                var rule = read.Rule(source);
                Check(Mode(rule, "announcement") == "inherit" && Mode(rule, "chat") == "enabled" &&
                    Mode(rule, "activity") == "disabled", "The written triple is repaired: " + source);
                Check(NotificationOrganizationPolicy.AllowsCard(rule, NotificationEventKind.OrganizationAnnouncement, Day, Day, TimeZoneInfo.Utc),
                    "Announcements follow the source again.");
                Check(NotificationOrganizationPolicy.AllowsCard(rule, NotificationEventKind.OrganizationChat, Day, Day, TimeZoneInfo.Utc),
                    "Repaired chat uses the enabled card default.");
            }
            Check(Marker(root).Length > 0, "The repair leaves a marker.");
            // 2. Only once: the same triple chosen afterwards stays.
            var again = store.Save(Owner, read.Revision, Guid.NewGuid().ToString("N"), Sources().Select(source =>
                new NotificationPolicyRule(source, NotificationSourceMode.Normal) { TypeRules = Written }).ToArray(), () => true, extended: true);
            var later = new NotificationPolicyStore(root).Read(Owner);
            Check(later.Revision == again.Revision && Sources().All(source => Mode(later.Rule(source), "announcement") == "disabled" &&
                Mode(later.Rule(source), "chat") == "inherit"), "After the marker, the player's own choice of the same triple stays.");
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        // 3. Any other combination is left alone (and the marker is still written).
        foreach (var other in new NotificationTypeRule[][] {
            [new("chat", "disabled"), new("announcement", "disabled"), new("activity", "disabled")],
            [new("chat", "inherit"), new("announcement", "enabled"), new("activity", "disabled")],
            [new("chat", "inherit"), new("announcement", "disabled")],
            [new("announcement", "disabled")],
        }) {
            (root, store) = Fresh(other);
            try {
                store.ReadConfirmed(Owner);
                var bytes = File.ReadAllBytes(Directory.GetFiles(root, "*.json", SearchOption.AllDirectories).Single());
                var read = new NotificationPolicyStore(root).Read(Owner);
                Check(Sources().All(source => other.All(t => Mode(read.Rule(source), t.Type) == t.Mode)),
                    "Other combinations keep every saved choice.");
                Check(bytes.SequenceEqual(File.ReadAllBytes(Directory.GetFiles(root, "*.json", SearchOption.AllDirectories).Single())),
                    "Other combinations keep the policy file byte for byte.");
                Check(Marker(root).Length > 0, "Checking once is recorded even when nothing changed.");
            } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
        }

        // 4. A marker that cannot be read still means done: no repair.
        (root, store) = Fresh(Written);
        try {
            var directory = Path.GetDirectoryName(Directory.GetFiles(root, "*.json", SearchOption.AllDirectories).Single())!;
            var hashFile = Path.GetFileNameWithoutExtension(Directory.GetFiles(root, "*.json", SearchOption.AllDirectories).Single());
            File.WriteAllBytes(Path.Combine(directory, hashFile + ".d218"), [0xFF, 0x00, 0xFE]);
            var read = new NotificationPolicyStore(root).Read(Owner);
            Check(Sources().All(source => Mode(read.Rule(source), "announcement") == "disabled"),
                "A damaged marker never repairs again.");
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        // 5. A fresh account with no saved file creates nothing.
        root = Path.Combine(Path.GetTempPath(), "sb-repair-d218-" + Guid.NewGuid().ToString("N"));
        try {
            new NotificationPolicyStore(root).Read(Owner);
            Check(!Directory.Exists(root) || Directory.GetFiles(root, "*", SearchOption.AllDirectories).Length == 0,
                "No saved policies: no marker, no file.");
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        // 6. An account with no v2 file yet that picks the same triple in this version keeps it.
        root = Path.Combine(Path.GetTempPath(), "sb-repair-d218-" + Guid.NewGuid().ToString("N"));
        try {
            var store6 = new NotificationPolicyStore(root);
            store6.Read(Owner);
            store6.Save(Owner, 0, Guid.NewGuid().ToString("N"), Sources().Select(source =>
                new NotificationPolicyRule(source, NotificationSourceMode.Normal) { TypeRules = Written }).ToArray(), () => true, extended: true);
            var read = new NotificationPolicyStore(root).Read(Owner);
            Check(Sources().All(source => Mode(read.Rule(source), "announcement") == "disabled" && Mode(read.Rule(source), "chat") == "inherit"),
                "A choice saved in this version before any v2 file existed is never repaired.");
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        // 7. A busy lock defers repair until the next read on the same store.
        (root, store) = Fresh(Written);
        try {
            var policyPath = Directory.GetFiles(root, "*.json", SearchOption.AllDirectories).Single();
            var before = File.ReadAllBytes(policyPath);
            var hash = Path.GetFileNameWithoutExtension(policyPath);
            var directory = Path.GetDirectoryName(policyPath)!;
            var lockPath = Path.Combine(directory, hash + ".json.lock");
            var markerPath = Path.Combine(directory, hash + ".d218");
            using (new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)) {
                var contended = false;
                try { store.Read(Owner); }
                catch (IOException error) when ((error.HResult & 0xffff) is 32 or 33) { contended = true; }
                Check(contended, "Reading the locked store encounters a sharing or lock violation.");
                Check(File.ReadAllBytes(policyPath).SequenceEqual(before) && !File.Exists(markerPath),
                    "Repair does not change the policies or write a marker while the lock is held.");
            }
            var after = store.Read(Owner);
            Check(Sources().All(source => Mode(after.Rule(source), "announcement") == "inherit") && File.Exists(markerPath),
                "The same store repairs the policies and writes a marker after the lock is released.");
            var restart = new NotificationPolicyStore(root).Read(Owner);
            Check(Sources().All(source => Mode(restart.Rule(source), "announcement") == "inherit") && Marker(root).Length > 0,
                "The next start repairs and marks.");
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }

        Console.WriteLine($"PASS NOTIFICATION-REPAIR-D218: {_checks} assertions, 0 failed");
        return Task.CompletedTask;
    }
}
