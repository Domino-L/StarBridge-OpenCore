using System.Globalization;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;

internal static class FirstUseLogFailureTests
{
    internal static void Run()
    {
        if (!OperatingSystem.IsWindows()) return;
        var root = Path.Combine(Path.GetTempPath(), "starbridge-first-use-log-" + Id());
        Directory.CreateDirectory(root);
        try
        {
            using var diagnostics = HostDataRoot.PushPreparedTestRoot(root);
            var path = Path.Combine(root, "LIVE", "Game.log");
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, "");
            CaptureFailures(path, root);
            StateFailuresAndReset(path, root);
            ResetClampsFutureProfile(root);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static void CaptureFailures(string path, string root)
    {
        var reader = new FreshGameEvidenceReader(() => new("notRunning"));
        using (var locked = File.Open(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Expect("firstUse.log_unreadable", () => reader.Capture(path, "LIVE"));
        Check(LastNote(root) == "gamelog read=sharing", "Capture diagnostic contains only the sharing reason");
        Console.WriteLine("PASS first-use capture reports read sharing without a path");

        reader = new FreshGameEvidenceReader(() => new("notRunning"), captureIdentity: _ => throw new IOException());
        Expect("firstUse.log_filesystem_unsupported", () => reader.Capture(path, "LIVE"));
        Check(LastNote(root) == "gamelog identity=unsupported", "Capture diagnostic contains only the identity reason");
        Console.WriteLine("PASS first-use capture reports unavailable file identity");
    }

    private static void StateFailuresAndReset(string path, string root)
    {
        var now = DateTimeOffset.UtcNow;
        var clock = new Clock { Now = now };
        var store = new LocalFirstUseStore(root, clock);
        var profile = store.ConfirmIdentity(0, Id(),
            new(Id(), Id(), "Synthetic-Pilot", now, "current", false, false), () => true).Profiles.Single();
        var selected = store.SelectSource(1, Id(), path, "LIVE", () => true);
        var statePath = Path.Combine(root, "local-first-use-v1", "state.bin");
        using (var locked = File.Open(statePath + ".lock", FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Expect("firstUse.state_locked", () => store.SelectSource(selected.Revision, Id(), path, "LIVE", () => true));
        Check(LastNote(root) == "firststate write=lock", "State lock diagnostic contains only the reason");
        Console.WriteLine("PASS first-use write reports an occupied state lock");

        Expect("firstUse.invalid_request", () => store.ResetLogSources(selected.Revision, Id(), () => true));
        Check(LastNote(root) == "firststate reset=failed" &&
            !Directory.EnumerateFiles(Path.GetDirectoryName(statePath)!, "*.bak").Any(),
            "A valid state cannot be reset and is not backed up");
        Console.WriteLine("PASS first-use reset rejects valid state");

        clock.Now = now.AddHours(1);
        var invalid = store.RequireFreshGameEvidence(selected.Revision, Id(), selected.SelectedSourceKey!,
            new(clock.Now, null, 0, null, null, null), () => true);
        var original = File.ReadAllBytes(statePath);
        // Also exercise retention without depending on the time between resets.
        string Backup(DateTimeOffset timestamp) => statePath + "." +
            timestamp.ToString("yyyyMMdd'T'HHmmssfffffff'Z'", CultureInfo.InvariantCulture) + ".bak";
        var oldest = Backup(now.AddDays(-3));
        File.WriteAllBytes(oldest, original);
        File.WriteAllBytes(Backup(now.AddDays(-2)), original);
        File.WriteAllBytes(Backup(now.AddDays(-1)), original);
        clock.Now = now;
        Expect("firstUse.invalid_state", () => store.SelectSource(invalid.Revision, Id(), path, "LIVE", () => true));
        Check(LastNote(root) == "firststate write=invalid_state rule=baseline_time",
            "Validation diagnostic contains the failing rule and no selection details");
        Check(File.ReadAllBytes(statePath).SequenceEqual(original), "Failed validation preserves state bytes");
        using (var locked = File.Open(oldest, FileMode.Open, FileAccess.Read, FileShare.Read))
            Expect("firstUse.write_failed", () => store.ResetLogSources(invalid.Revision, Id(), () => true));
        Check(File.ReadAllBytes(statePath).SequenceEqual(original) && !File.Exists(Backup(now)) &&
            Directory.EnumerateFiles(Path.GetDirectoryName(statePath)!, "*.bak").Count() == 3,
            "Failed pruning aborts reset before publishing another backup");
        Console.WriteLine("PASS first-use reset aborts before backup when retention fails");

        Check(!store.ResetLogSources(invalid.Revision, Id(), () => true), "Reset has no statistics choice to clear");
        Check(LastNote(root) == "firststate reset=ok", "Successful reset is diagnosed");
        var reset = store.Read();
        Check(reset.Profiles.SequenceEqual([profile]) && reset.Sources.Count == 0 &&
            reset.SelectedSourceKey is null && reset.ActiveProfileId is null && reset.Progress is null &&
            !reset.LogDeferred && !reset.LogSetupPending &&
            !File.Exists(Path.Combine(root, "local-first-use-deferred-v1", "pending.bin")),
            "Reset preserves the profile and clears all selection fields and pending extension");
        Check(File.ReadAllBytes(Backup(now)).SequenceEqual(original) && !File.Exists(oldest) &&
            Directory.EnumerateFiles(Path.GetDirectoryName(statePath)!, "*.bak").Count() == 3,
            "Reset keeps an exact backup and prunes the oldest of four");
        Check(store.SelectSource(reset.Revision, Id(), path, "LIVE", () => true).SelectedSourceKey is not null,
            "Source selection works after reset");
        Console.WriteLine("PASS first-use reset repairs future baseline, preserves profiles and rotates backups");
    }

    private static void ResetClampsFutureProfile(string root)
    {
        var now = DateTimeOffset.UtcNow;
        var clock = new Clock { Now = now.AddHours(1) };
        var storeRoot = Path.Combine(root, "future-profile");
        var store = new LocalFirstUseStore(storeRoot, clock);
        var profile = store.ConfirmIdentity(0, Id(), new(Id(), Id(), "Synthetic-Pilot",
            clock.Now, "current", false, false), () => true).Profiles.Single();
        var deferred = store.DeferLog(1, Id(), () => true);
        var choice = store.SetDeferredStatistics(deferred.Revision, Id(), allowed: true, () => true);
        clock.Now = now;
        Expect("firstUse.invalid_state", () => store.ClearDeferredStatistics(choice.Revision, Id(), () => true));
        Check(LastNote(root) == "firststate write=invalid_state rule=confirmed_time", "Profile time has a rule-only diagnostic");
        var deferredDirectory = Path.Combine(storeRoot, "local-first-use-deferred-v1");
        var pending = Path.Combine(deferredDirectory, "pending.bin");
        var operation = Id();
        using (var locked = File.Open(Path.Combine(deferredDirectory, "state.bin"),
            FileMode.Open, FileAccess.Read, FileShare.Read))
            Check(store.ResetLogSources(choice.Revision, operation, () => true),
                "Committed reset reports its cleared statistics choice even when promotion is blocked");
        Check(File.Exists(pending) && LastNote(root) == "firststate reset=ok deferred=pending",
            "Committed reset leaves recoverable pending data and records success");
        var reset = store.Read();
        Check(reset.Revision == choice.Revision + 1 && reset.OperationId == operation &&
            reset.Profiles.SequenceEqual([profile with { ConfirmedAt = now }]) &&
            reset.DeferredStatisticsAllowed is null && !reset.LogDeferred,
            "Read recovers the committed reset with consistent profile and statistics state");
        Check(store.DeferLog(reset.Revision, Id(), () => true).LogDeferred && !File.Exists(pending),
            "The next write stabilizes the pending extension and completes normally");
        Console.WriteLine("PASS first-use reset succeeds and recovers when deferred promotion is blocked");
    }

    private static string LastNote(string root)
    {
        var line = File.ReadLines(Path.Combine(root, FirstUseIdentityDiagnostics.FileName)).Last();
        return line[(line.IndexOf("] ", StringComparison.Ordinal) + 2)..];
    }

    private static string Id() => Guid.NewGuid().ToString("N");

    private static void Expect(string code, Action action)
    {
        try { action(); }
        catch (LocalFirstUseException error) when (error.Code == code) { return; }
        throw new Exception("Expected first-use error " + code);
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now { get; set; }
        public override DateTimeOffset GetUtcNow() => Now;
    }
}
