using System.Text;
using StarBridge.HostRuntime.Storage;

internal static class HostDataRootPendingTests
{
    internal static async Task Verify()
    {
        var passed = 0;
        foreach (var mode in new[] { "fresh", "custom-fresh", "data", "custom-source", "same", "nonempty", "data-root",
            "network", "removable", "cd", "ram", "unknown", "unc", "root", "unwritable",
            "reparse", "corrupt", "multiline", "relative", "windows", "program-files", "install",
            "occupied-child", "writer", "copy-failure", "controls", "empty", "oversized", "missing", "pending-journal",
            "missing-source", "denied-source", "io-source", "denied-recheck", "custom-bootstrap-only" })
        {
            var fixture = Path.Combine(Path.GetTempPath(), "starbridge-pending-" + Guid.NewGuid().ToString("N"));
            var bootstrap = Path.Combine(fixture, "bootstrap");
            var source = mode is "custom-source" or "custom-fresh" or "controls" or "missing-source" or "custom-bootstrap-only"
                ? Path.Combine(fixture, "source") : bootstrap;
            var target = Path.Combine(fixture, "中文目标");
            Directory.CreateDirectory(bootstrap);
            Directory.CreateDirectory(source);
            if (source != bootstrap) StorageRootLocator.Write(bootstrap, source);
            var pending = Path.Combine(bootstrap, HostDataRootPending.FileName);
            IDisposable? writer = null;
            string? link = null;
            try
            {
                if (mode is "data" or "custom-source" or "copy-failure")
                {
                    Directory.CreateDirectory(Path.Combine(source, "nested"));
                    File.WriteAllText(Path.Combine(source, "nested", "中文.json"), "保留并校验", new UTF8Encoding(false));
                }
                if (mode == "same") target = source;
                if (mode == "missing-source") Directory.Delete(source);
                if (mode == "custom-bootstrap-only") Directory.CreateDirectory(Path.Combine(source, "Installer"));
                if (mode == "unc") target = @"\\invalid-host\share\data";
                if (mode == "root") target = Path.GetPathRoot(fixture)!;
                if (mode == "relative") target = "relative";
                if (mode == "windows") target = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                if (mode == "program-files") target = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
                if (mode == "install") target = AppContext.BaseDirectory;
                if (mode == "controls") target = Path.Combine(bootstrap, "child");
                if (mode is "nonempty" or "occupied-child" or "data-root")
                {
                    Directory.CreateDirectory(target);
                    File.WriteAllText(Path.Combine(target, mode == "data-root" ? "local-event-log.json" : "unrelated.txt"), "keep");
                    if (mode == "occupied-child")
                    {
                        Directory.CreateDirectory(Path.Combine(target, "StarBridge"));
                        File.WriteAllText(Path.Combine(target, "StarBridge", "keep"), "keep");
                    }
                }
                if (mode == "reparse")
                {
                    link = Path.Combine(fixture, "link");
                    // Junction creation does not require the symbolic-link privilege.
                    Directory.CreateDirectory(target);
                    var info = new System.Diagnostics.ProcessStartInfo("cmd.exe") { UseShellExecute = false,
                        CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
                    info.ArgumentList.Add("/c"); info.ArgumentList.Add("mklink"); info.ArgumentList.Add("/J");
                    info.ArgumentList.Add(link); info.ArgumentList.Add(target);
                    using var process = System.Diagnostics.Process.Start(info)!;
                    var junctionPid = process.Id;
                    await process.WaitForExitAsync();
                    if (process.ExitCode != 0) throw new Exception($"Junction fixture failed (PID {junctionPid}).");
                    target = Path.Combine(link, "child", "data");
                }
                File.WriteAllText(pending, mode == "multiline" ? target + "\nextra" : target, new UTF8Encoding(true));
                if (mode == "corrupt") File.WriteAllBytes(pending, [0xFF, 0xFE, 0xFF]);
                if (mode == "empty") File.WriteAllBytes(pending, []);
                if (mode == "oversized")
                {
                    using var oversized = File.Create(pending);
                    oversized.SetLength(64L * 1024 * 1024);
                }
                if (mode == "missing") File.Delete(pending);
                if (mode == "pending-journal") File.WriteAllText(Path.Combine(bootstrap, StorageMigrationTransaction.JournalName),
                    System.Text.Json.JsonSerializer.Serialize(new { schemaVersion = 1, source,
                        destination = Path.Combine(fixture, "previous-target"), phase = "copying" }));
                if (mode == "writer") writer = StorageActivityLease.AcquireWriter(bootstrap);
                if (mode == "copy-failure") writer = new FileStream(Path.Combine(source, "nested", "中文.json"),
                    FileMode.Open, FileAccess.ReadWrite, FileShare.None);
                var drive = mode switch { "network" => DriveType.Network, "removable" => DriveType.Removable,
                    "cd" => DriveType.CDRom, "ram" => DriveType.Ram, "unknown" => DriveType.Unknown, _ => DriveType.Fixed };
                var enumerations = 0;
                IEnumerable<string> Enumerate(string path)
                {
                    enumerations++;
                    // Throw during iteration as well as at invocation; both must fail closed.
                    if (mode == "denied-source" || (mode == "denied-recheck" && enumerations == 2))
                        throw new UnauthorizedAccessException("Injected source enumeration denial.");
                    yield return Path.Combine(path, "Installer");
                    if (mode == "io-source") throw new IOException("Injected source enumeration failure.");
                }
                HostDataRootPending.Apply(bootstrap, default, _ => drive,
                    mode == "unwritable" ? _ => throw new UnauthorizedAccessException() : null,
                    enumerateSource: mode is "denied-source" or "io-source" or "denied-recheck" ? Enumerate : null);
                var result = new StorageMigrationResultStore(bootstrap).Read();
                var success = mode is "fresh" or "custom-fresh" or "nonempty" or "custom-bootstrap-only";
                var expectedTarget = mode == "nonempty" ? Path.Combine(target, "StarBridge") : target;
                if (File.Exists(pending)) throw new Exception("Pending file was not consumed: " + mode);
                if (success)
                {
                    if (StorageRootLocator.Read(bootstrap) != expectedTarget || result?.State != "migrated")
                        throw new Exception("Pending switch failed: " + mode);
                    if (mode == "nonempty" && File.ReadAllText(Path.Combine(target, "unrelated.txt")) != "keep")
                        throw new Exception("Unrelated data changed.");
                }
                else
                {
                    if (StorageRootLocator.Read(bootstrap) != source) throw new Exception("Refusal changed root: " + mode);
                    if (mode is "same" or "missing") { if (result is not null) throw new Exception("No-op created result."); }
                    else if (result?.State != "migration-failed" || string.IsNullOrWhiteSpace(result.RefusalCode))
                        throw new Exception("Refusal missing: " + mode);
                    var expectedCode = mode switch {
                        "data" or "custom-source" or "copy-failure" => "use-settings-migration",
                        "missing-source" or "denied-source" or "io-source" or "denied-recheck" => "source-unavailable",
                        "network" or "removable" or "cd" or "ram" or "unknown" or "unc" => "drive-not-fixed",
                        "root" => "drive-root", "unwritable" => "not-writable", "reparse" => "reparse-point",
                        "corrupt" or "multiline" or "empty" or "oversized" => "invalid-pending", "relative" => "invalid-path",
                        "windows" or "program-files" or "install" => "protected-directory",
                        "data-root" or "occupied-child" => "destination-not-empty", "controls" => "overlapping-controls",
                        _ => "migration-failed" };
                    if (mode is not ("same" or "missing") && result!.RefusalCode != expectedCode)
                        throw new Exception($"Wrong refusal for {mode}: {result!.RefusalCode}");
                    if (expectedCode == "source-unavailable" && Directory.Exists(target))
                        throw new Exception("Unavailable source created an empty destination: " + mode);
                    if (mode is "data" or "custom-source" or "copy-failure")
                    {
                        if (Directory.Exists(target) || File.Exists(Path.Combine(bootstrap, StorageMigrationTransaction.JournalName)) ||
                            Directory.EnumerateDirectories(fixture, "*.starbridge-migration-*").Any())
                            throw new Exception("Startup attempted to copy existing product data.");
                        if (mode != "copy-failure" && File.ReadAllText(Path.Combine(source, "nested", "中文.json")) != "保留并校验")
                            throw new Exception("Source was not retained.");
                    }
                }
                passed++;
            }
            finally
            {
                writer?.Dispose();
                if (link is not null && Directory.Exists(link)) Directory.Delete(link);
                DeleteFixture(fixture); // Junction removed first.
            }
        }
        HostDataRootPendingResilienceTests.Verify();
        await SelectionUsesSamePolicy();
        VerifyStartupOrder();
        Console.WriteLine($"PASS HostDataRoot pending: {passed + 2} passed, 0 failed");
    }

    private static async Task SelectionUsesSamePolicy()
    {
        var fixture = Path.Combine(Path.GetTempPath(), "starbridge-pending-choice-" + Guid.NewGuid().ToString("N"));
        var bootstrap = Path.Combine(fixture, "bootstrap");
        var folder = Path.Combine(fixture, "folder");
        Directory.CreateDirectory(bootstrap); Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, "keep"), "keep");
        try
        {
            var selection = new StorageMigrationSelection(bootstrap, () => bootstrap,
                _ => Task.FromResult<string?>(folder), (_, _, _) => Task.CompletedTask);
            var choice = await selection.ChooseAsync(() => true, default);
            if (choice?.Destination != Path.Combine(folder, "StarBridge")) throw new Exception("Selection policy differs.");
            var store = new StorageMigrationResultStore(bootstrap);
            store.Write("migration-failed", bootstrap, bootstrap, "drive-not-fixed");
            using var bridge = new StorageMigrationBridgeDispatcher(selection, () => 1, store);
            var request = StarBridge.NativeBridge.BridgeEnvelope.Request(StorageMigrationBridgeDispatcher.ResultRequest,
                Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 });
            var response = (await bridge.DispatchAsync(request)).Response;
            if (response.Status != "ok" || response.Payload.GetProperty("state").GetString() != "migration-failed" ||
                response.Payload.GetProperty("refusalCode").GetString() != "drive-not-fixed")
                throw new Exception("Pending refusal was not available through the existing result route.");
        }
        finally { DeleteFixture(fixture); }
    }

    private static void DeleteFixture(string fixture)
    {
        var absolute = Path.GetFullPath(fixture);
        var prefix = Path.Combine(Path.GetFullPath(Path.GetTempPath()), "starbridge-pending-");
        if (!absolute.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
            !Guid.TryParseExact(Path.GetFileName(absolute)[^32..], "N", out _))
            throw new InvalidOperationException("Unexpected fixture cleanup path.");
        Directory.Delete(absolute, recursive: true);
    }

    private static void VerifyStartupOrder()
    {
        using var stream = typeof(HostDataRootPendingTests).Assembly.GetManifestResourceStream("NativeHost.Program.cs")!;
        using var reader = new StreamReader(stream);
        var code = reader.ReadToEnd();
        var preflight = code.IndexOf("await StarBridge.HostRuntime.Storage.StorageStartupPreflight.RunAsync(", StringComparison.Ordinal);
        var writer = code.IndexOf("StorageActivityLease.AcquireWriter(", StringComparison.Ordinal);
        var current = code.IndexOf("HostDataRoot.CurrentRoot", StringComparison.Ordinal);
        if (preflight < 0) throw new Exception("Startup must await the bounded storage preflight.");
        var guard = code.LastIndexOf("if (!isolatedHangar)", preflight, StringComparison.Ordinal);
        var closingBrace = code.IndexOf('}', preflight);
        if (writer <= preflight || current <= writer || guard < 0 || closingBrace <= preflight)
            throw new Exception("Bounded startup must skip isolated hangar and precede root/writer use.");
    }
}
