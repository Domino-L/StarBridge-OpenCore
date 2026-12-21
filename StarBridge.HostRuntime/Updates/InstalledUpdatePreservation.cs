using System.Security.Cryptography;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

internal static class InstalledUpdatePreservation
{
    private const string Inventory = "_starbridge/payload-files-v1.json";
    private const string Ownership = "_starbridge/installed-ownership-v1.json";
    private sealed record Files(int SchemaVersion, FlutterPayloadFile[] Entries);
    internal const string PackageOwnership = "_starbridge/payload-ownership-v1.json";
    internal sealed record PackageReceipt(int SchemaVersion, string Version, string InventorySha256);
    private sealed record Payload(int SchemaVersion, FlutterPayloadFile[] Files);
    // Value strings preserve record equality when a journal/plan is read twice.
    internal static string Pack(IEnumerable<FlutterPayloadFile> files) => JsonSerializer.Serialize(files, InstalledUpdateFiles.Json);
    internal static FlutterPayloadFile[] Unpack(string? files) {
        if (files is null) return [];
        var result = JsonSerializer.Deserialize<FlutterPayloadFile[]>(files, InstalledUpdateFiles.Json) ?? throw new InvalidDataException();
        if (result.Length > 100000 || result.Any(f => !Valid(f)) ||
            result.Select(f => f.Path).Distinct(StringComparer.OrdinalIgnoreCase).Count() != result.Length) throw new InvalidDataException();
        return result;
    }

    internal static FlutterPayloadFile Describe(string root, string path)
    {
        using var lease = new InstalledUpdatePathLease();
        using var input = lease.Read(path);
        return new(Path.GetRelativePath(root, path).Replace('\\', '/'), input.Length,
            Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant());
    }

    internal static FlutterPayloadFile[] DescribeHelper(string root, string helper) =>
        Directory.EnumerateFiles(helper, "*", SearchOption.AllDirectories).Select(p => Describe(root, p)).ToArray();

    // After trusted installer exit and verification, while owners remain stopped.
    // This local receipt adds no fields to either signed manifest format.
    internal static void RecordInstalledMetadata(string installation, string version)
    {
        if (!File.Exists(Path.Combine(installation, Inventory))) return;
        _ = ReadInventory(installation, out var inventoryProof);
        // A leftover inventory/receipt from a newer manual install proves nothing
        // about the current version. Only the package creates this version binding.
        FlutterPayloadFile binding;
        try { binding = RequirePackageReceipt(installation, version, inventoryProof); }
        catch (Exception e) when (Storage(e)) { return; }
        var files = new List<FlutterPayloadFile> { inventoryProof, binding };
        // RequireShape fixes this product's Inno registration to unins000.exe.
        // Other similarly named files are not evidence of installer ownership.
        foreach (var name in new[] { "unins000.exe", "unins000.dat" })
            if (File.Exists(Path.Combine(installation, name))) files.Add(Describe(installation, Path.Combine(installation, name)));
        InstalledUpdateFiles.Write(Path.Combine(installation, Ownership), new Files(1, files.ToArray()), replace: true);
    }

    internal static FlutterPayloadFile[] PreviousMetadata(string installation, string version)
    {
        try {
            // Bind the inventory bytes observed for THIS tree to the next plan.
            _ = ReadInventory(installation, out var inventory);
            var binding = RequirePackageReceipt(installation, version, inventory);
            var result = new List<FlutterPayloadFile> { inventory, binding };
            var receipt = Path.Combine(installation, Ownership);
            if (File.Exists(receipt)) {
                var record = InstalledUpdateFiles.Read<Files>(receipt);
                if (record.SchemaVersion != 1 || record.Entries is null || record.Entries.Any(f =>
                    !Valid(f) || f.Path != Inventory && f.Path != PackageOwnership && f.Path is not ("unins000.exe" or "unins000.dat")) ||
                    !record.Entries.Contains(inventory) || !record.Entries.Contains(binding)) return [];
                result.AddRange(record.Entries.Where(f => f.Path != Inventory && f.Path != PackageOwnership));
                result.Add(Describe(installation, receipt));
            }
            return result.ToArray();
        } catch (Exception e) when (Storage(e)) { return []; }
    }

    private static FlutterPayloadFile RequirePackageReceipt(string tree, string version, FlutterPayloadFile inventory)
    {
        var path = Path.Combine(tree, PackageOwnership);
        using var paths = new InstalledUpdatePathLease();
        using var input = paths.Read(path);
        if (input.Length > 2048) throw new InvalidDataException();
        var proof = new FlutterPayloadFile(PackageOwnership, input.Length, Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant());
        input.Position = 0;
        using var document = JsonDocument.Parse(input);
        InstalledUpdateFiles.RejectDuplicates(document.RootElement);
        var record = document.RootElement.Deserialize<PackageReceipt>(InstalledUpdateFiles.Json) ?? throw new InvalidDataException();
        if (record.SchemaVersion != 1 || ApplicationUpdateVersion.Parse(record.Version) != ApplicationUpdateVersion.Parse(version) ||
            record.InventorySha256 != inventory.Sha256) throw new InvalidDataException("Package ownership version changed.");
        return proof;
    }

    internal static string RuntimeMetadata(string installation)
    {
        try {
            var initial = InstalledLaunchHealth.Read(installation);
            using var gate = InstalledLaunchHealth.Lock(initial.Workspace);
            var current = InstalledLaunchHealth.Read(installation);
            if (current.Workspace != initial.Workspace) return Pack([]);
            if (!current.Retired) _ = InstalledLaunchHealth.Candidate(installation, current);
            return Pack([Serialized(InstalledLaunchHealth.FileName, current)]);
        } catch (Exception e) when (Storage(e)) { return Pack([]); }
    }

    private static bool Storage(Exception e) => e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException or ArgumentException;
    private static bool Valid(FlutterPayloadFile f) => f is not null && f.Path is { Length: > 0 and <= 1024 } &&
        !f.Path.Contains('\\') && f.Path.Split('/').All(p => p is not ("" or "." or "..") &&
            !p.EndsWith('.') && !p.EndsWith(' ') && p.IndexOfAny(Path.GetInvalidFileNameChars()) < 0) &&
        f.Length >= 0 && FlutterUpdateChannelRelease.IsLowerHex(f.Sha256, 64);

    private static FlutterPayloadFile[] ReadInventory(string tree, out FlutterPayloadFile proof, FlutterPayloadFile? expected = null)
    {
        using var paths = new InstalledUpdatePathLease();
        using var inventoryLease = paths.Read(Path.Combine(tree, Inventory));
        return ReadInventory(inventoryLease, out proof, expected);
    }

    internal static FlutterPayloadFile[] ReadInventory(Stream inventoryLease, out FlutterPayloadFile proof, FlutterPayloadFile? expected = null)
    {
        if (inventoryLease.Length > 16 * 1024 * 1024) throw new InvalidDataException();
        proof = new(Inventory, inventoryLease.Length, Convert.ToHexString(SHA256.HashData(inventoryLease)).ToLowerInvariant());
        if (expected is not null && proof != expected) throw new InvalidDataException("Inventory changed.");
        inventoryLease.Position = 0;
        using var document = JsonDocument.Parse(inventoryLease);
        InstalledUpdateFiles.RejectDuplicates(document.RootElement);
        var payload = document.RootElement.Deserialize<Payload>(InstalledUpdateFiles.Json) ?? throw new InvalidDataException();
        if (payload.SchemaVersion != 1 || payload.Files is not { Length: > 0 and <= 100000 } ||
            payload.Files.Any(f => !Valid(f)) || payload.Files.Select(f => f.Path).Distinct(StringComparer.OrdinalIgnoreCase).Count() != payload.Files.Length)
            throw new InvalidDataException("Invalid preservation inventory.");
        return payload.Files;
    }

    internal static void KeepWorkspace(string installation, string root, string dataRoot,
        Action<string, string>? move = null, Func<InstalledUpdatePathLease>? pathsFactory = null)
    {
        InstalledUpdateFiles.RequireSibling(installation, root);
        dataRoot = InstalledUpdateFiles.Normalize(dataRoot);
        if (InstalledUpdateRegistration.Contains(installation, dataRoot) ||
            InstalledUpdateRegistration.Contains(dataRoot, installation) ||
            InstalledUpdateRegistration.Contains(root, dataRoot)) throw new InvalidDataException();
        try { InstalledUpdateFiles.Tree(root); }
        catch (Exception e) when (Storage(e)) { return; }
        // Refuse ALL cleanup in ambiguous NTFS namespaces, including records and
        // empty directories. The caller may leave this workspace for inspection.
        try { using var check = pathsFactory?.Invoke() ?? new InstalledUpdatePathLease(); check.Tree(root, CancellationToken.None); }
        catch (Exception e) when (Storage(e)) { return; }
        var proofs = new List<FlutterPayloadFile>();
        void Add(string prefix, IEnumerable<FlutterPayloadFile> files) => proofs.AddRange(files.Where(Valid)
            .Select(f => f with { Path = prefix + f.Path }));
        InstalledUpdatePlan? plan = null;
        InstalledUpdateTransaction.State? journal = null;
        try {
            plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName));
            plan.Validate(root);
            if (!InstalledUpdateRegistration.Same(plan.Installation, installation)) throw new InvalidDataException();
            Add("", Unpack(plan.HelperFiles).Where(f => f.Path.StartsWith("helper/", StringComparison.Ordinal) ||
                InstalledUpdatePlan.IsRecoveryHelperDirectory(f.Path.Split('/')[0]) || f.Path == "installer-manifest.json"));
            try {
                var state = new InstalledUpdateTransaction(installation, root).Read();
                journal = state;
                Add("", Unpack(state.OwnedFiles).Where(f => f.Path is "registration.json" or "installed-transaction.lock" or "installer-process.json" or "silent-permit.json" or "installer.log"));
                try {
                    var health = InstalledUpdateFiles.Read<LaunchHealth>(Path.Combine(root, "health-retention.json"), 2048);
                    InstalledLaunchHealth.Validate(health);
                    if (health.Nonce == state.Nonce && health.Version == state.Version && InstalledLaunchHealth.Root(installation, health) == root)
                        proofs.Add(Serialized("health-retention.json", health));
                } catch (Exception e) when (Storage(e)) { }
                try {
                    var candidate = new InstalledUpdateRecovery.Candidate(root, plan, state);
                    if (InstalledUpdateRecovery.Attempts(candidate) == 1)
                        proofs.Add(Serialized(InstalledUpdateRecovery.AttemptFile, new InstalledUpdateRecovery.Attempt(1, installation, state.Nonce, 1)));
                } catch (Exception e) when (Storage(e)) { }
            } catch (Exception e) when (Storage(e)) { }
            if (plan.PackageSha256 is not null) {
                var package = Path.Combine(root, plan.InstallerName);
                if (File.Exists(package)) proofs.Add(new(plan.InstallerName, new FileInfo(package).Length, plan.PackageSha256));
            }
        } catch (Exception e) when (Storage(e)) { plan = null; }
        foreach (var name in new[] { "previous", "failed" }) {
            var tree = Path.Combine(root, name);
            if (!Directory.Exists(tree)) continue;
            try {
                var metadata = Unpack(name == "previous" ? plan?.PreviousMetadata : journal?.InstalledMetadata);
                var expected = metadata.SingleOrDefault(f => f.Path == Inventory);
                if (expected is null) continue; // No tree-bound proof: keep it all.
                var version = name == "previous" ? plan?.CurrentVersion : journal?.Version;
                if (version is null || !metadata.Contains(RequirePackageReceipt(tree, version, expected))) continue;
                Add(name + "/", ReadInventory(tree, out _, expected));
                Add(name + "/", metadata);
                if (name == "previous") Add("previous/", Unpack(journal?.PreviousRuntime).Where(f => f.Path == InstalledLaunchHealth.FileName));
            } catch (Exception e) when (Storage(e)) { }
        }
        // No deletion before the atomic same-volume move. A crash always leaves
        // both journals at the old name, or an archive outside update discovery.
        var target = Archive(installation, root, move);
        if (target is null) return;
        root = target;
        using (var paths = new InstalledUpdatePathLease()) {
            paths.Tree(root, CancellationToken.None);
            foreach (var file in proofs) {
                try { paths.DeleteMatching(Path.Combine(root, file.Path), file); }
                catch (Exception e) when (Storage(e)) { /* Modified, busy or unprovable stays. */ }
            }
        }
        var directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { root };
        foreach (var proof in proofs) {
            var parentPath = Path.GetDirectoryName(Path.Combine(root, proof.Path));
            while (parentPath is not null && InstalledUpdateRegistration.Contains(root, parentPath)) {
                directories.Add(parentPath); parentPath = Path.GetDirectoryName(parentPath);
            }
        }
        RemoveEmpty(root, directories);
        if (!Directory.Exists(root)) return;
        var records = new List<FlutterPayloadFile>();
        if (plan is not null) records.Add(Serialized(InstalledUpdatePlan.FileName, plan));
        if (journal is not null) records.Add(Serialized("installed-state.json", journal));
        foreach (var record in records) DeleteRecord(root, record);
        RemoveEmpty(root, directories);
    }

    internal static string? Archive(string installation, string root, Action<string, string>? move = null)
    {
        InstalledUpdateFiles.RequireSibling(installation, root);
        var target = Path.Combine(Path.GetDirectoryName(installation)!, ".starbridge-kept-update-" + Guid.NewGuid().ToString("N"));
        try {
            InstalledUpdateFiles.Plain(target);
            (move ?? Directory.Move)(root, target); // Atomic, same-volume sibling.
            return target;
        } catch (Exception e) when (Storage(e)) { return null; } // Never block the next update.
    }

    private static void DeleteRecord(string root, FlutterPayloadFile proof)
    {
        try {
            using var paths = new InstalledUpdatePathLease();
            paths.DeleteMatching(Path.Combine(root, proof.Path), proof);
        } catch (Exception e) when (Storage(e)) { }
    }
    private static FlutterPayloadFile Serialized<T>(string name, T value) {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(value, InstalledUpdateFiles.Json);
        return new(name, bytes.Length, Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant());
    }
    private static void RemoveEmpty(string root, HashSet<string> ownedDirectories)
    {
        try {
            using (var paths = new InstalledUpdatePathLease()) {
                paths.Directory(root);
                foreach (var child in Directory.EnumerateDirectories(root))
                    if (ownedDirectories.Contains(child)) RemoveEmpty(child, ownedDirectories);
            }
            using var delete = new InstalledUpdatePathLease();
            delete.DeleteEmptyDirectory(root);
        }
        catch (Exception e) when (Storage(e)) { }
    }
}
