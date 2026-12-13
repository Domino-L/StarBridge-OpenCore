using System.Text.Json;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static class FirstUseLocalRecordsChoiceTests
{
    internal static Task AccountIsolation() => InRoot(root =>
    {
        var first = Owner("first");
        var second = Owner("second");
        var third = Owner("third");
        var setup = new FirstUseLocalRecordsChoiceStore(root);
        using (var records = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true))
            records.Settings(first, false, enabled: true, shown: true);

        SaveDeviceChoice(root, false);
        using (var candidate = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true, active: false))
        {
            Check(!candidate.Enabled(second), "A candidate cannot enable recording");
            candidate.Settings(second, false);
            using var store = new LocalRecordsStore(root, second);
            Check(store.Read().CanInheritSetupChoice, "Candidate observations leave no account choice");
            candidate.Activate();
            ExpectChoice(candidate, first, "on");
            ExpectChoice(candidate, second, "off");
            candidate.Settings(second, false, enabled: true);
            Check(setup.Read() == FirstUseLocalRecordsChoice.Off, "Account edits leave the device opt-out intact");
            ExpectChoice(candidate, third, "off");
        }
        SaveDeviceChoice(root, true);
        Check(File.Exists(Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName + ".bak")),
            "Replacing a device choice retains a backup");
        using var reopened = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        ExpectChoice(reopened, second, "on");
        ExpectChoice(reopened, third, "off");
    });

    internal static Task UnconfirmedDeviceChoice() => InRoot(root =>
    {
        SaveDeviceChoice(root, false);
        var path = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
        using (var held = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            ExpectPaused(root, Owner("read-io"));
        foreach (var (suffix, content) in new[]
                 {
                     ("corrupt", "{"),
                     ("newer", """{"schemaVersion":99,"enabled":true,"completionId":"00000000000000000000000000000001"}"""),
                     ("legacy-unbound", """{"schemaVersion":1,"enabled":false}""")
                 })
        {
            File.WriteAllText(path, content);
            ExpectPaused(root, Owner(suffix));
        }
        using (var records = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true))
        {
            records.Settings(Owner("explicit-on"), false, enabled: true);
            records.Settings(Owner("explicit-off"), false, enabled: false);
        }
        using var repaired = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        Check(repaired.Enabled(Owner("explicit-on")) && !repaired.Enabled(Owner("explicit-off")),
            "Both explicit choices resolve the pause across runtime restarts");
    });

    internal static Task MissingFirstDeviceChoice() => InRoot(root =>
    {
        SaveDeviceChoice(root, false);
        var path = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
        Check(!File.Exists(path + ".bak"), "The first write does not need a replacement backup");
        File.Delete(path);
        ExpectPaused(root, Owner("missing-first-primary"));
    });

    internal static Task CandidateActivationBoundary() => InRoot(root =>
    {
        var owner = Owner("discarded-candidate");
        using (var candidate = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true, active: false))
            candidate.StageSetupChoice(owner, () => true, false)!(true);
        var directory = Path.Combine(root, "gameplay-records-v1");
        Check(!Directory.Exists(directory), "Accepting and retiring a dormant candidate leaves no records directory");

        using (var candidate = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true, active: false))
        {
            candidate.StageSetupChoice(owner, () => true, false)!(true);
            Check(!Directory.Exists(directory), "The second accepted candidate is also dormant");
            candidate.Activate();
            ExpectChoice(candidate, owner, "off");
        }
        using var restarted = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        ExpectChoice(restarted, owner, "off");
    });

    internal static Task AcceptedChoiceBeforeActivation() => InRoot(root =>
    {
        var owner = Owner("inactive");
        using var store = new LocalRecordsStore(root, owner);
        var directory = Path.Combine(root, "gameplay-records-v1", store.OwnerHash);
        using (var records = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true, active: false))
        {
            var accept = records.StageSetupChoice(owner, () => true, enabled: false, installed: true);
            Check(accept is not null && !Directory.Exists(directory), "Staging alone creates no account files");
            accept!(true);
            Check(File.Exists(Path.Combine(directory, "records.jsonl.choice")), "Acceptance writes before activation");
        }
        using var restarted = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        ExpectChoice(restarted, owner, "off");
        Check(store.Read() is { Choice: "off", ChoiceConfirmed: true, InheritedSetupChoice: false },
            "Restart without prior activation retains the explicit opt-out");
    });

    internal static Task NoticeReceiptRecovery() => InRoot(root =>
    {
        var owner = Owner("upgrade");
        using var store = new LocalRecordsStore(root, owner);
        using (var records = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true))
        {
            Check(JsonSerializer.SerializeToElement(records.Settings(owner, true)).GetProperty("noticePending").GetBoolean(),
                "Upgrade notice starts pending");
            store.Acquire();
            try
            {
                records.Settings(owner, true, shown: true);
                throw new InvalidOperationException("The held writer lease must fail the receipt write");
            }
            catch (IOException) { }
            store.Dispose();
            Check(!JsonSerializer.SerializeToElement(records.Settings(owner, true, shown: true)).GetProperty("noticePending").GetBoolean(),
                "The retry durably acknowledges the upgrade notice");
        }
        using var reopened = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        Check(!JsonSerializer.SerializeToElement(reopened.Settings(owner, true)).GetProperty("noticePending").GetBoolean(),
            "A new session sees the recovered receipt");
    });

    private static void SaveDeviceChoice(string root, bool enabled)
    {
        var id = Guid.NewGuid().ToString("N");
        new FirstUseLocalRecordsChoiceStore(root).Write(enabled, id, () => true);
        var receipts = new FirstUseCompletionStore(root);
        receipts.Save(receipts.Read(), id, "local", null, null, () => true, logDeferred: true);
    }

    private static void ExpectPaused(string root, BridgeAccountContext owner)
    {
        Check(new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Unconfirmed,
            "Missing evidence-backed or unreadable device choices must be unconfirmed");
        using var records = new LocalRecordsRuntime(root, TimeProvider.System, upgrade: true);
        using var store = new LocalRecordsStore(root, owner);
        var path = Path.Combine(root, "gameplay-records-v1", store.OwnerHash);
        var settings = JsonSerializer.SerializeToElement(records.Settings(owner, false));
        var summary = JsonSerializer.SerializeToElement(records.Summary(owner, true, 3, null, null));
        Check(settings.GetProperty("state").GetString() == "confirmationRequired" &&
            summary.GetProperty("state").GetString() == "confirmationRequired" &&
            !settings.GetProperty("enabled").GetBoolean() && !records.Enabled(owner),
            "The bridge declares recording paused even with mission data");
        var now = DateTimeOffset.UtcNow;
        records.Count(owner, "tradesBuy");
        records.Sample(owner, now.AddSeconds(-10), now, 10, ended: true);
        records.Flush();
        Check(!File.Exists(Path.Combine(path, "records.jsonl")), "No daily summary while paused");
        records.Gameplay(owner, [new(now, "fixture:1", "drive", new("Aurora", "fixture-ship", true), Category: "Aurora")],
            null, () => true, ended: true);
        Check(!File.Exists(Path.Combine(path, "ships.json")), "No ship records while paused");
        records.Gameplay(owner, [new(now, "fixture:2", "leg", new("Aurora", "fixture-ship", true),
            Leg: new(new("fixture-origin", "fixture-system"), new("fixture-destination", "fixture-system"), 10, 1))],
            null, () => true, ended: true);
        Check(!File.Exists(Path.Combine(path, "legs.jsonl")), "No legs while paused");
        var live = Directory.CreateDirectory(Path.Combine(root, "LIVE")).FullName;
        var log = Path.Combine(live, "Game.log");
        File.WriteAllText(log, "");
        var import = JsonSerializer.SerializeToElement(records.Import(owner, "start", () => true, () => true,
            log, "Synthetic-Pilot", action => { action(); return true; }));
        Check(!import.GetProperty("running").GetBoolean() && import.GetProperty("refused").GetString() == "unavailable",
            "Import refuses to start while paused");
        Check(!Directory.Exists(path), "Paused recording writes no account files");
    }

    private static void ExpectChoice(LocalRecordsRuntime records, BridgeAccountContext owner, string choice)
    {
        var settings = JsonSerializer.SerializeToElement(records.Settings(owner, false));
        Check(settings.GetProperty("choice").GetString() == choice && !settings.GetProperty("noticePending").GetBoolean(),
            "The installed account must keep its explicit choice without an upgrade notice");
    }

    private static BridgeAccountContext Owner(string subject) => new("synthetic", "synthetic-scm", subject);

    private static Task InRoot(Action<string> run)
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-first-use-local-records-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try { run(root); }
        finally { Directory.Delete(root, recursive: true); }
        return Task.CompletedTask;
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
