using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

internal static class FirstUsePublicDefaultOnTests
{
    internal static async Task Run()
    {
        foreach (var scenario in new[] { "fresh", "returning", "update", "local", "unreadable" })
        {
            // Reuse the isolated account fixture underlying the unreadable-mode tests.
            // No initial session, device history, real transport or user data is used.
            using var f = new LocalAccountStopTests.Fixture(initialSession: false, initializeLocalState: false);
            var modePath = Path.Combine(f.Root, "first-use-mode-v1", "state.bin");
            var store = new FirstUseModeStore(f.Root);
            if (scenario == "returning")
                File.WriteAllText(Path.Combine(f.Root, "application-preferences.v1.json"), "{}");
            if (scenario is "local" or "unreadable")
            {
                var pending = store.Save(0, Id(), "localPending", () => true);
                if (scenario == "local")
                {
                    store.Save(pending.Revision, Id(), "local", () => true);
                    new FirstUseCompletionStore(f.Root).Save(null, Id(), "local", Id(),
                        "synthetic-source-0001", () => true);
                }
                else File.WriteAllBytes(modePath, [1, 2, 3]); // Same corrupt-mode shape as unreadable-mode tests.
            }

            // Match the injected installation markers used by FirstUseStartupTests;
            // an update with no data must remain unchosen, regardless of eligibility.
            var startup = new FirstUseStartupReader(f.Root,
                () => new(scenario == "update" ? "update" : "fresh", "0.7.4"), record: scenario == "update");
            if (scenario == "fresh")
                Check(!Directory.EnumerateFileSystemEntries(f.Root).Any(), "Fresh runtime starts with an empty root");
            if (scenario is "fresh" or "returning" or "update")
            {
                Check(startup.Read().Eligibility == (scenario == "fresh" ? "firstUse" : "returning"), scenario);
                Check(!File.Exists(modePath) && new FirstUseCompletionStore(f.Root).Read() is null,
                    scenario + ": no mode or receipt before startup");
            }

            var constructions = 0;
            var signedOutConstructions = 0;
            using var runtime = await AccountBridgeRuntime.CreateWithFirstUseModeAsync(f.Root,
                _ => { constructions++; return Task.FromResult(f.Runtime); },
                createSignedOut: _ => { signedOutConstructions++; return Task.FromResult(f.Runtime); });
            Check(runtime.FirstUseMode is not null, scenario + ": real mode owner initialized");
            if (scenario == "local")
                Check(runtime.FirstUseMode!.Current.State == "local" && constructions == 0 && signedOutConstructions == 0,
                    "Completed local mode uses the blocked device-local runtime");
            else
            {
                Check(store.Read().Phase == "unchosen", scenario + ": mode stays unchosen");
                Check(constructions == (scenario == "unreadable" ? 0 : 1) &&
                    signedOutConstructions == (scenario == "unreadable" ? 1 : 0), scenario + ": correct startup owner");
                if (scenario == "unreadable")
                {
                    Check(Directory.GetDirectories(f.Root, "first-use-mode-v1.unreadable-*").Length == 1,
                        "Unreadable mode was quarantined during startup");
                    var current = await runtime.DispatchAsync(BridgeEnvelope.Request("account.getCurrent", Id(), runtime.Generation,
                        new { schemaVersion = 1 }));
                    Check(current.Response.Status == BridgeResponseStatuses.Ok &&
                        current.Response.Payload.GetProperty("state").GetString() == "signedOut", "Recovered account is signed out");
                }
            }

            // Startup may quarantine corrupt bytes. Admission itself must not create,
            // repair or rewrite any mode evidence or completion receipt afterward.
            var before = Snapshot(f.Root);
            using (var admission = runtime.PublicNetwork.Enter())
                Check(admission is { IsCurrent: true }, scenario + ": public admission is open");
            var after = Snapshot(f.Root);
            Check(before.Count == after.Count && before.All(entry =>
                after.TryGetValue(entry.Key, out var bytes) && entry.Value.SequenceEqual(bytes)),
                scenario + ": admission writes no mode file or receipt");
            if (scenario is "fresh" or "returning" or "update")
                Check(!File.Exists(modePath) && new FirstUseCompletionStore(f.Root).Read() is null,
                    scenario + ": admission needs no persisted choice or completion");
            Check(f.Transport.AllRequests == 0, scenario + ": admission issues no network request");
            Console.WriteLine("PASS CX-ACCOUNT-PUBLIC-DEFAULT-ON: " + scenario);
        }
    }

    private static Dictionary<string, byte[]> Snapshot(string root) => Directory.GetFiles(root, "*", SearchOption.AllDirectories)
        .Where(path => Path.GetRelativePath(root, path).StartsWith("first-use-mode", StringComparison.Ordinal) ||
            Path.GetRelativePath(root, path).StartsWith("first-use-completion", StringComparison.Ordinal) ||
            Path.GetFileName(path) == "onboarding.complete")
        .ToDictionary(path => Path.GetRelativePath(root, path), File.ReadAllBytes);

    private static string Id() => Guid.NewGuid().ToString("N");
    private static void Check(bool value, string message)
    { if (!value) throw new InvalidOperationException(message); }
}
