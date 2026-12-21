using System.Diagnostics;

namespace StarBridge.HostRuntime.Updates;

// Canonical, ASCII-only wire record shared with windows/runner/launch_health.h.
// It is a hint, never authority to move/delete an installation. Recovery always
// revalidates the plan, signed manifest, snapshot, binaries and S1 attempt file.
internal sealed record LaunchHealth(int SchemaVersion, string Version, string Workspace, string Nonce,
    int Failures, int HealthyStarts, long InstalledAt, int Launch, bool Pending, bool Blocked, int Attempts, bool Retired = false);

internal static class InstalledLaunchHealth
{
    internal const string FileName = "launch-health.json";
    internal static LaunchHealth Read(string installation)
    {
        var record = InstalledUpdateFiles.Read<LaunchHealth>(Path.Combine(installation, FileName), 2048);
        Validate(record);
        return record;
    }

    internal static void Validate(LaunchHealth value)
    {
        _ = ApplicationUpdateVersion.Parse(value.Version);
        if (value.SchemaVersion != 1 || !Guid.TryParseExact(value.Workspace, "N", out _) ||
            value.Nonce is not { Length: 64 } || value.Nonce.Any(c => !Uri.IsHexDigit(c)) ||
            value.Failures is < 0 or > 3 || value.HealthyStarts is < 0 or > 3 || value.InstalledAt <= 0 ||
            value.InstalledAt > DateTimeOffset.UtcNow.AddMinutes(5).ToUnixTimeSeconds() ||
            value.Launch < 0 || value.Attempts is < 0 or > InstalledLaunchHealthBootstrap.MaximumHealthHandoffs) throw new InvalidDataException();
    }

    internal static string Root(string installation, LaunchHealth value) => Path.Combine(
        Path.GetDirectoryName(installation)!, InstalledUpdateFiles.Prefix + value.Workspace);

    internal static void Write(string installation, LaunchHealth value)
    {
        Validate(value);
        InstalledUpdateFiles.Write(Path.Combine(installation, FileName), value, replace: true);
    }

    internal static IDisposable Lock(string workspace)
    {
        var mutex = new Mutex(false, "Local\\StarBridge.LaunchHealth." + workspace);
        try { if (!mutex.WaitOne(0)) throw new IOException("Health record busy."); }
        catch (AbandonedMutexException) { return new HealthLock(mutex); }
        catch { mutex.Dispose(); throw; }
        return new HealthLock(mutex);
    }
    private sealed class HealthLock(Mutex mutex) : IDisposable
    {
        public void Dispose() { mutex.ReleaseMutex(); mutex.Dispose(); }
    }

    internal static LaunchHealth Begin(LaunchHealth value) => value with {
        Failures = Math.Min(3, value.Failures + 1), Pending = true, Launch = checked(value.Launch + 1) };
    internal static LaunchHealth CleanExit(LaunchHealth value) => value.Pending
        ? value with { Failures = Math.Max(0, value.Failures - 1), Pending = false } : value;
    internal static LaunchHealth Confirm(LaunchHealth value) => value.Pending
        ? value with { Failures = 0, HealthyStarts = Math.Min(3, value.HealthyStarts + 1), Pending = false } : value;
    internal static bool ShouldRollback(LaunchHealth value) => !value.Retired &&
        value.Attempts < InstalledLaunchHealthBootstrap.MaximumHealthHandoffs && (value.Failures >= 2 || value.Blocked);
    internal static bool CanPrune(LaunchHealth value, DateTimeOffset now) =>
        value.HealthyStarts >= 3 && now.ToUnixTimeSeconds() - value.InstalledAt >= 3 * 86400;
    internal static void RequireRollback(InstalledUpdateRecovery.Candidate candidate)
    {
        if (!candidate.Plan.HealthRollback || !candidate.Plan.Silent ||
            ApplicationUpdateVersion.Parse(candidate.Plan.CurrentVersion) < new Version(0, 7, 2, 1) ||
            InstalledUpdateRecovery.Attempts(candidate) is < 1 or > InstalledLaunchHealthBootstrap.MaximumHealthHandoffs) throw new InvalidDataException();
        if (candidate.State.Phase == "committed") {
            var health = Read(candidate.Plan.Installation);
            _ = Candidate(candidate.Plan.Installation, health);
            if (Root(candidate.Plan.Installation, health) != candidate.Root || health.Version != candidate.State.Version ||
                health.Attempts is < 1 or > InstalledLaunchHealthBootstrap.MaximumHealthHandoffs || health.Failures < 2 && !health.Blocked ||
                health.Nonce != candidate.State.Nonce) throw new InvalidDataException();
        } else if (!InstalledUpdateTransaction.HasRollbackAuthorization(candidate.Root, candidate.State))
            throw new InvalidDataException("Unbound health rollback authorization.");
    }

    internal static LaunchHealth Create(string root, InstalledUpdatePlan plan, InstalledUpdateTransaction.State state,
        DateTimeOffset installedAt)
    {
        plan.Validate(root);
        if (!plan.Silent || state.Installation != plan.Installation || state.Phase != "committed") throw new InvalidDataException();
        return new(1, state.Version, Path.GetFileName(root)[InstalledUpdateFiles.Prefix.Length..],
            state.Nonce, 0, 0, installedAt.ToUnixTimeSeconds(), 0, false, false, 0);
    }

    internal static InstalledUpdateRecovery.Candidate Candidate(string installation, LaunchHealth value)
    {
        Validate(value);
        var root = Root(installation, value);
        InstalledUpdateFiles.RequireSibling(installation, root);
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName), 131072);
        plan.Validate(root);
        var state = new InstalledUpdateTransaction(installation, root).Read();
        return CandidateForBootstrap(installation, root, plan, state, value);
    }

    internal static InstalledUpdateRecovery.Candidate CandidateForBootstrap(string installation, string root,
        InstalledUpdatePlan plan, InstalledUpdateTransaction.State state, LaunchHealth value)
    {
        Validate(value);
        plan.Validate(root);
        if (Root(installation, value) != root || !plan.Silent || !InstalledUpdateRegistration.Same(plan.Installation, installation) ||
            state.Phase != "committed" || state.Version != value.Version || state.Nonce != value.Nonce ||
            !Directory.Exists(Path.Combine(root, "previous"))) throw new InvalidDataException();
        return new(root, plan, state);
    }

    // Repair only a proven committed silent journal; never replace a newer receipt.
    internal static void RepairReceipt(InstalledUpdateRecovery.Candidate candidate, LaunchHealth health)
    {
        if (!candidate.Plan.Silent || candidate.State.Phase != "committed" ||
            candidate.State.Version != health.Version || candidate.State.Nonce != health.Nonce) throw new InvalidDataException();
        var receipt = new SilentUpdateReceipt(candidate.Plan.CurrentVersion, health.Version,
            DateTimeOffset.FromUnixTimeSeconds(health.InstalledAt));
        new AutoUpdateStore(candidate.Plan.DataRoot).UpdateState(state =>
            state.LastSilentUpdate is { } existing && existing.InstalledAt >= receipt.InstalledAt
                ? state : state with { LastSilentUpdate = receipt });
    }
}

// The first-frame Bridge request is dispatched only after Host composition is ready.
// This object never treats disposal/pipe loss as a normal user exit; native owns that.
public sealed class InstalledLaunchHealthMonitor : IDisposable
{
    private readonly CancellationTokenSource _stop = new();
    private readonly Func<bool> _parentAlive;
    private readonly Func<TimeSpan, CancellationToken, Task> _delay;
    private readonly string _installation;
    private readonly LaunchHealth _initial;
    private int _started;
    internal Task? Confirmation { get; private set; }
    internal InstalledLaunchHealthMonitor(string installation, LaunchHealth initial, Func<bool> parentAlive,
        Func<TimeSpan, CancellationToken, Task>? delay = null)
    { _parentAlive = parentAlive; _installation = installation; _initial = initial; _delay = delay ?? Task.Delay; }

    public static InstalledLaunchHealthMonitor? TryCreate(Process parent, string? executable, string dataRoot)
    {
        try {
            var installation = Path.GetDirectoryName(executable!)!;
            var health = InstalledLaunchHealth.Read(installation);
            if (ApplicationUpdateVersion.Parse(health.Version) != FlutterInstallerPublisherVerifier.InstalledBinaryVersion(
                FileVersionInfo.GetVersionInfo(executable!).ProductVersion) || !health.Pending || health.Retired) return null;
            var candidate = InstalledLaunchHealth.Candidate(installation, health);
            if (!InstalledUpdateRegistration.Same(candidate.Plan.DataRoot, dataRoot)) return null;
            InstalledLaunchHealth.RepairReceipt(candidate, health);
            return new(installation, health, () => { parent.Refresh(); return !parent.HasExited; });
        } catch { return null; }
    }

    public void FirstFrameReady()
    {
        if (Interlocked.Exchange(ref _started, 1) == 0) Confirmation = ConfirmAsync();
    }

    private async Task ConfirmAsync()
    {
        try {
            await _delay(TimeSpan.FromSeconds(60), _stop.Token);
            if (!_parentAlive()) return;
            using var gate = InstalledLaunchHealth.Lock(_initial.Workspace);
            var current = InstalledLaunchHealth.Read(_installation);
            if (current.Workspace != _initial.Workspace || current.Version != _initial.Version ||
                current.Nonce != _initial.Nonce || current.Launch != _initial.Launch || !current.Pending) return;
            var confirmed = InstalledLaunchHealth.Confirm(current);
            InstalledLaunchHealth.Write(_installation, confirmed);
            // Per-transaction retention survives another update replacing the marker.
            InstalledUpdateFiles.Write(Path.Combine(InstalledLaunchHealth.Root(_installation, confirmed), "health-retention.json"),
                confirmed, replace: true);
        } catch { /* Storage failure must not terminate the client. */ }
    }

    public void Dispose() { _stop.Cancel(); _stop.Dispose(); }
}
