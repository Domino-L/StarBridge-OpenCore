using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

// Discovery never prunes. A name, timestamp or PID alone is not ownership proof.
internal static class InstalledUpdateRecovery
{
    internal const int MaximumAttempts = 1;
    internal const string AttemptFile = "recovery-attempt.json";
    internal sealed record Attempt(int SchemaVersion, string Installation, string Nonce, int Count);
    internal sealed record Candidate(string Root, InstalledUpdatePlan Plan, InstalledUpdateTransaction.State State);

    internal static Candidate? Find(string installation, string dataRoot, string currentVersion)
    {
        var current = ApplicationUpdateVersion.Parse(currentVersion);
        Candidate? found = null;
        foreach (var root in Directory.EnumerateDirectories(Path.GetDirectoryName(installation)!, InstalledUpdateFiles.Prefix + "*"))
        {
            InstalledUpdateFiles.RequireSibling(installation, root);
            var planPath = Path.Combine(root, InstalledUpdatePlan.FileName);
            if (!File.Exists(planPath)) continue;
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath, 131072);
            if (!InstalledUpdateRegistration.Same(plan.Installation, installation)) continue;
            plan.Validate(root);
            if (!InstalledUpdateRegistration.Same(plan.DataRoot, dataRoot)) throw new InvalidDataException();
            var statePath = Path.Combine(root, "installed-state.json");
            if (!File.Exists(statePath)) continue;
            var state = new InstalledUpdateTransaction(installation, root).Read();
            // Leave superseded transactions to PruneCompleted's guarded archive path.
            if (current != ApplicationUpdateVersion.Parse(plan.CurrentVersion) &&
                current != ApplicationUpdateVersion.Parse(state.Version)) continue;
            if (state.Phase is not ("moving-old" or "copying" or "installing" or "verifying" or "probing" or "rolling-back" or "restored" or "rolled-back")) continue;
            if (state.Phase == "rolled-back" && !File.Exists(Path.Combine(root, AttemptFile))) continue;
            if (found is not null) throw new InvalidDataException("Ambiguous recovery workspaces.");
            found = new(root, plan, state);
        }
        return found;
    }

    internal static int Attempts(Candidate candidate)
    {
        var path = Path.Combine(candidate.Root, AttemptFile);
        if (!File.Exists(path)) return 0;
        var value = InstalledUpdateFiles.Read<Attempt>(path, 8192);
        if (value.SchemaVersion != 1 || value.Installation != candidate.Plan.Installation ||
            value.Nonce != candidate.State.Nonce || value.Count < 1 || value.Count > InstalledLaunchHealthBootstrap.MaximumHealthHandoffs ||
            value.Count > MaximumAttempts && !candidate.Plan.HealthRollback)
            throw new InvalidDataException();
        return value.Count;
    }

    // Caller holds the installation and preparation gates. Re-read immediately
    // before consuming the one durable attempt, including unsuccessful handoffs.
    internal static void Begin(Candidate candidate)
    {
        if (candidate.Plan != InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(candidate.Root, InstalledUpdatePlan.FileName), 131072) ||
            candidate.State != new InstalledUpdateTransaction(candidate.Plan.Installation, candidate.Root).Read() ||
            Attempts(candidate) >= MaximumAttempts) throw new IOException("Recovery attempt unavailable.");
        InstalledUpdateFiles.Write(Path.Combine(candidate.Root, AttemptFile),
            new Attempt(1, candidate.Plan.Installation, candidate.State.Nonce, 1));
    }

    internal static async Task ValidateAsync(Candidate candidate,
        Func<string, string, CancellationToken, Task> verifyBinary, CancellationToken token,
        IReadOnlyDictionary<string, string>? trustedKeys = null, string? helper = null, string? helperVersion = null)
    {
        var plan = candidate.Plan;
        if (plan.HealthRollback && candidate.State.Phase != "committed" &&
            !InstalledUpdateTransaction.HasRollbackAuthorization(candidate.Root, candidate.State)) throw new InvalidDataException();
        _ = Attempts(candidate);
        plan.Validate(candidate.Root);
        InstalledUpdateFiles.Tree(candidate.Root);
        var record = InstalledUpdateFiles.Read<JsonElement>(Path.Combine(candidate.Root, "installer-manifest.json"), 65536);
        var verified = InstalledUpdateWindowsOperations.VerifySignedManifest(record, trustedKeys ??
            (record.TryGetProperty("schemaVersion", out var schema) && schema.GetInt32() == 3
                ? FlutterReleaseUpdateSource.ReadTrustedKeysV3() : FlutterReleaseUpdateSource.ReadTrustedKeys()), plan.TestChannel);
        if (verified.Manifest.Version != candidate.State.Version ||
            verified.Version <= ApplicationUpdateVersion.Parse(plan.CurrentVersion)) throw new InvalidDataException();
        if (plan.Patch is not null) {
            var v3 = FlutterInstallerManifestV3.Read(JsonSerializer.SerializeToUtf8Bytes(record));
            _ = InstalledDeltaPatch.Verify(plan.Patch, FlutterAutoUpdateDecision.SelectRelease(v3, plan.TestChannel),
                plan.CurrentVersion, trustedKeys ?? FlutterReleaseUpdateSource.ReadTrustedKeysV3(),
                FlutterDeltaManifest.Read(Convert.FromBase64String(plan.Patch.DeltaManifestBase64)).Timestamp());
        }
        InstalledUpdateWindowsOperations.ValidateRegistrationSnapshot(plan, Path.Combine(candidate.Root, "registration.json"));
        InstalledUpdateWindowsOperations.RequireNoInstaller(plan, candidate.Root);
        var original = Directory.Exists(Path.Combine(candidate.Root, "previous")) ? Path.Combine(candidate.Root, "previous") : plan.Installation;
        foreach (var directory in new[] { plan.Installation, original })
            if (Directory.Exists(Path.Combine(directory, ".git")) || File.Exists(Path.Combine(directory, "StarBridge.sln")) ||
                File.Exists(Path.Combine(directory, "Star Bridge.exe"))) throw new InvalidDataException("Not an installed Flutter product.");
        if (original == plan.Installation && candidate.State.Phase is not ("moving-old" or "restored" or "rolled-back"))
            throw new InvalidDataException("Missing recovery backup.");
        InstalledUpdateFiles.Tree(original);
        if (plan.Patch is { } patchMetadata &&
            (await new FlutterDeltaInventory().ReadAsync(original, plan.CurrentVersion, token)).Sha256 != patchMetadata.FromFilesSha256)
            throw new InvalidDataException("delta-previous-changed");
        foreach (var file in new[] { "starbridge_flutter.exe", "native_host/StarBridge.NativeHost.exe", "unins000.exe", "unins000.dat" })
            if (!File.Exists(Path.Combine(original, file))) throw new InvalidDataException("Incomplete recovery backup.");
        await verifyBinary(Path.Combine(original, "starbridge_flutter.exe"), plan.CurrentVersion, token);
        await verifyBinary(Path.Combine(original, "native_host", "StarBridge.NativeHost.exe"), plan.CurrentVersion, token);
        if (plan.HealthRollback && InstalledUpdateTransaction.HasRollbackAuthorization(candidate.Root, candidate.State) &&
            candidate.State.Phase != "rolled-back") {
            var failed = Path.Combine(candidate.Root, "failed");
            var previous = Directory.Exists(Path.Combine(candidate.Root, "previous"));
            var installed = Directory.Exists(plan.Installation);
            var hasFailed = Directory.Exists(failed);
            if (previous ? installed == hasFailed : candidate.State.Phase != "restored" || !installed || !hasFailed)
                throw new InvalidDataException("Ambiguous authorized rollback layout.");
            var target = hasFailed ? failed : plan.Installation;
            InstalledUpdateFiles.Tree(target);
            await verifyBinary(Path.Combine(target, "starbridge_flutter.exe"), candidate.State.Version, token);
            await verifyBinary(Path.Combine(target, "native_host", "StarBridge.NativeHost.exe"), candidate.State.Version, token);
        }
        var runner = InstalledUpdateRecoveryEntry.Runner(candidate.Root, plan, candidate.State);
        await verifyBinary(runner.Path, runner.Version, token);
        if (helper is not null && !InstalledUpdateRegistration.Same(helper, runner.Path))
            await verifyBinary(helper, helperVersion ?? plan.CurrentVersion, token);
    }
}
