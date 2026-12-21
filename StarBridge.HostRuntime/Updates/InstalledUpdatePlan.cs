using System.Diagnostics;

namespace StarBridge.HostRuntime.Updates;

internal sealed record InstalledUpdatePlan(int SchemaVersion, string Installation, string CurrentVersion,
    string DataRoot, int ClientPid, long ClientStartTicks, int HostPid, long HostStartTicks, string InstallerName)
{
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingDefault)]
    public bool Silent { get; init; }
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingDefault)]
    public bool TestChannel { get; init; }
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingDefault)]
    public bool HealthRollback { get; init; }
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public DeltaReady? Patch { get; init; }
    public string? TargetVersion { get; init; }
    public string? PackageSha256 { get; init; }
    public string? HelperFiles { get; init; }
    public string? PreviousMetadata { get; init; }
    public RecoveryRunner? RecoveryHelper { get; init; }
    internal sealed record RecoveryRunner(string Path, string Version, string Nonce);
    internal const string FileName = "installed-plan.json";
    internal const string RecoveryHelperDirectoryTemplate = "rh-00000000";
    internal static string NewRecoveryHelperDirectory() => "rh-" + Guid.NewGuid().ToString("N")[..8];
    internal static bool IsRecoveryHelperDirectory(string name) =>
        (name.Length == RecoveryHelperDirectoryTemplate.Length && name.StartsWith("rh-", StringComparison.Ordinal) &&
            name[3..].All(Uri.IsHexDigit)) ||
        name.StartsWith("recovery-helper-", StringComparison.Ordinal) && Guid.TryParseExact(name[16..], "N", out _);
    internal static InstalledUpdatePlan Read(string path, string helper, bool recovery = false)
    {
        path = InstalledUpdateFiles.Normalize(path);
        var root = Path.GetDirectoryName(path)!;
        helper = InstalledUpdateFiles.Normalize(helper);
        var helperDirectory = Path.GetDirectoryName(helper);
        var helperName = Path.GetFileName(helperDirectory) ?? "";
        var recoveryHelper = recovery && helperDirectory is not null && IsRecoveryHelperDirectory(helperName) &&
            InstalledUpdateRegistration.Same(Path.GetDirectoryName(helperDirectory), root) &&
            Path.GetFileName(helper) == "StarBridge.UpdateHelper.exe";
        if (Path.GetFileName(path) != FileName || !recoveryHelper &&
            !InstalledUpdateRegistration.Same(helper, Path.Combine(root, "helper", "StarBridge.UpdateHelper.exe"))) throw new InvalidDataException();
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(path, 131072);
        plan.Validate(root);
        if (recovery && plan.RecoveryHelper is not null && !InstalledUpdateRegistration.Same(helper,
            InstalledUpdateFiles.Normalize(Path.Combine(root, plan.RecoveryHelper.Path)))) throw new InvalidDataException("Recovery runner changed.");
        return plan;
    }

    internal void Validate(string root)
    {
        if (HealthRollback && !Silent || SchemaVersion != 1 || ClientPid <= 0 || HostPid <= 0 || ClientPid == HostPid ||
            ClientStartTicks <= 0 || HostStartTicks <= 0 || InstallerName is null ||
            !InstallerName.StartsWith("installer-", StringComparison.Ordinal) || !InstallerName.EndsWith(".exe", StringComparison.Ordinal) ||
            !Guid.TryParseExact(InstallerName[10..^4], "N", out _) ||
            InstalledUpdateFiles.Normalize(DataRoot) != DataRoot ||
            InstalledUpdateRegistration.Contains(Installation, DataRoot) || InstalledUpdateRegistration.Contains(DataRoot, Installation))
            throw new InvalidDataException("Invalid installed update plan.");
        _ = ApplicationUpdateVersion.Parse(CurrentVersion);
        if (TargetVersion is not null) _ = ApplicationUpdateVersion.Parse(TargetVersion);
        if ((TargetVersion is null) != (PackageSha256 is null) ||
            PackageSha256 is not null && !FlutterUpdateChannelRelease.IsLowerHex(PackageSha256, 64)) throw new InvalidDataException("Invalid update package identity.");
        FlutterDeltaUpdates.RequireHelperCapability(Patch, CurrentVersion);
        InstalledUpdateFiles.RequireSibling(Installation, root);
        if (RecoveryHelper is { } runner) {
            if (runner.Path is null) throw new InvalidDataException();
            var parts = runner.Path.Split('/');
            if (parts.Length != 2 || !IsRecoveryHelperDirectory(parts[0]) || parts[1] != "StarBridge.UpdateHelper.exe" ||
                runner.Nonce is not { Length: 64 } || runner.Nonce.Any(c => !Uri.IsHexDigit(c))) throw new InvalidDataException();
            _ = ApplicationUpdateVersion.Parse(runner.Version);
        }
    }

    internal static Process Pin(int pid, long ticks, string path)
    {
        var process = Process.GetProcessById(pid);
        try {
            if (process.HasExited || process.StartTime.ToUniversalTime().Ticks != ticks ||
                !InstalledUpdateRegistration.Same(process.MainModule?.FileName, path)) throw new InvalidDataException("Update process changed.");
            _ = process.SafeHandle;
            return process;
        } catch { process.Dispose(); throw; }
    }
}
