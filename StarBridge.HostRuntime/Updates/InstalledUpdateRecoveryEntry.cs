using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace StarBridge.HostRuntime.Updates;

internal interface IInstalledUpdateRecoveryEntry
{
    void Arm(string root);
    void Remove(string root);
}

internal sealed class InstalledUpdateRecoveryEntry : IInstalledUpdateRecoveryEntry
{
    private const string Key = @"Software\Microsoft\Windows\CurrentVersion\RunOnce";
    private readonly Action<string, string, Action<SafeRegistryHandle>> _write;
    private readonly Action<string> _remove;
    private readonly Action<string, string> _verify;
    private readonly Func<SafeRegistryHandle, int> _flush;
    internal InstalledUpdateRecoveryEntry(Action<string, string, Action<SafeRegistryHandle>>? write = null, Action<string>? remove = null,
        Action<string, string>? verify = null, Func<SafeRegistryHandle, int>? flush = null) {
        _write = write ?? WriteRegistry;
        _remove = remove ?? RemoveRegistry;
        _flush = flush ?? RegFlushKey;
        _verify = verify ?? ((path, version) => FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(
            path, version, CancellationToken.None).GetAwaiter().GetResult());
    }
    private static string Name(string root) => "!StarBridge.Update." + Path.GetFileName(root)[InstalledUpdateFiles.Prefix.Length..];
    public void Arm(string root) {
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName));
        plan.Validate(root);
        var state = new InstalledUpdateTransaction(plan.Installation, root).Read();
        var (helper, version) = Runner(root, plan, state);
        var command = Command(helper);
        InstalledUpdateFiles.Tree(Path.GetDirectoryName(helper)!);
        _verify(helper, version);
        // ! keeps the entry until the command has run. The helper derives the
        // plan from its own location, outside the installation being renamed.
        _write(Name(root), command, handle => {
            var error = _flush(handle);
            if (error != 0) throw new Win32Exception(error, "Recovery RunOnce flush failed.");
        });
    }
    internal static void RequireForwardCommands(string root)
    {
        _ = Command(Path.Combine(root, "helper", "StarBridge.UpdateHelper.exe"));
        _ = Command(Path.Combine(root, InstalledUpdatePlan.RecoveryHelperDirectoryTemplate, "StarBridge.UpdateHelper.exe"));
    }
    internal static string Command(string helper)
    {
        var command = "\"" + helper + "\" --installed-recover";
        if (command.Length > 260) throw new InvalidDataException("Recovery command exceeds the RunOnce limit.");
        return command;
    }
    internal static Task<int> RecoverAutomaticallyAsync(string helper, Func<string, Task<int>> recover)
    {
        helper = InstalledUpdateFiles.Normalize(helper);
        var root = Path.GetDirectoryName(Path.GetDirectoryName(helper)!) ?? throw new InvalidDataException();
        var path = Path.Combine(root, InstalledUpdatePlan.FileName);
        var plan = InstalledUpdatePlan.Read(path, helper, recovery: true);
        var state = new InstalledUpdateTransaction(plan.Installation, root).Read();
        // Registration is durable before rollback authority. A power loss in
        // that gap must leave the committed client and its retry budget alone.
        if (plan.HealthRollback && !InstalledUpdateTransaction.HasRollbackAuthorization(root, state))
            return Task.FromResult(0);
        return recover(path);
    }
    internal static (string Path, string Version) Runner(string root, InstalledUpdatePlan plan, InstalledUpdateTransaction.State state)
    {
        plan.Validate(root);
        if (state.Installation != plan.Installation || plan.TargetVersion is not null && plan.TargetVersion != state.Version)
            throw new InvalidDataException();
        if (plan.RecoveryHelper is not { } runner) {
            if (plan.HealthRollback) throw new InvalidDataException("Health rollback runner is not bound.");
            return (Path.Combine(root, "helper", "StarBridge.UpdateHelper.exe"), plan.CurrentVersion);
        }
        if (runner.Nonce != state.Nonce || (plan.HealthRollback ? runner.Version != state.Version :
            runner.Version != state.Version && runner.Version != plan.CurrentVersion)) throw new InvalidDataException("Unbound recovery runner.");
        var helper = InstalledUpdateFiles.Normalize(Path.Combine(root, runner.Path));
        var expected = InstalledUpdatePreservation.Unpack(plan.HelperFiles).SingleOrDefault(f => f.Path == runner.Path)
            ?? throw new InvalidDataException("Recovery runner has no content proof.");
        if (InstalledUpdatePreservation.Describe(root, helper) != expected) throw new InvalidDataException("Recovery runner changed.");
        return (helper, runner.Version);
    }
    public void Remove(string root) => _remove(Name(root));
    private static void WriteRegistry(string name, string command, Action<SafeRegistryHandle> flush) {
        using var key = Registry.CurrentUser.CreateSubKey(Key, true);
        key.SetValue(name, command, RegistryValueKind.String);
        // RegistryKey.Flush discards the native status. Arm must fail before
        // any rename if the RunOnce entry could not be made durable.
        flush(key.Handle);
    }
    [DllImport("advapi32.dll", ExactSpelling = true)]
    private static extern int RegFlushKey(SafeRegistryHandle key);
    private static void RemoveRegistry(string name) {
        using var key = Registry.CurrentUser.OpenSubKey(Key, true);
        key?.DeleteValue(name, false);
    }
}
