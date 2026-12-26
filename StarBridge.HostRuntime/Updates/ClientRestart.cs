using System.Diagnostics;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Storage;

namespace StarBridge.HostRuntime.Updates;

// D809 C1: "Restart" for the account-changed notice. The Host names its own
// verified parent, the helper confirms both processes, waits until both ended by
// themselves, and starts the same client once. Nothing here ends a process, and
// no path or process id comes from the UI.
internal sealed record ClientRestartPlan(int SchemaVersion, string Nonce,
    int ClientPid, long ClientStartTicks, string ClientPath,
    int HostPid, long HostStartTicks, string HostPath)
{
    internal const string Mode = "--restart-plan";
    private const int MaximumLength = 16384;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
        { UnmappedMemberHandling = System.Text.Json.Serialization.JsonUnmappedMemberHandling.Disallow };

    // Handed over as an argument, so no plan file is left behind.
    internal string ToArgument() => Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(this, Json));

    internal static ClientRestartPlan Read(string argument, string helperPath)
    {
        if (argument.Length is 0 or > MaximumLength) throw new InvalidDataException();
        var plan = JsonSerializer.Deserialize<ClientRestartPlan>(
            Encoding.UTF8.GetString(Convert.FromBase64String(argument)), Json) ?? throw new InvalidDataException();
        if (plan.SchemaVersion != 1 || !Guid.TryParseExact(plan.Nonce, "N", out _) ||
            plan.ClientPid <= 0 || plan.HostPid <= 0 || plan.ClientPid == plan.HostPid ||
            string.IsNullOrEmpty(plan.ClientPath) || string.IsNullOrEmpty(plan.HostPath) ||
            !Path.IsPathFullyQualified(plan.ClientPath) || !Path.IsPathFullyQualified(plan.HostPath))
            throw new InvalidDataException();
        var client = Path.GetDirectoryName(plan.ClientPath)!;
        if (!Same(Path.GetFileName(plan.ClientPath), "starbridge_flutter.exe") ||
            !Same(plan.HostPath, Path.Combine(client, "native_host", "StarBridge.NativeHost.exe")) ||
            !Same(Path.GetFullPath(helperPath), Path.Combine(client, "native_host", "maintenance", "StarBridge.UpdateHelper.exe")))
            throw new InvalidDataException();
        return plan;
    }
    private static bool Same(string left, string right) => string.Equals(left, right, StringComparison.OrdinalIgnoreCase);
}

internal static class ClientRestart
{
    internal static readonly TimeSpan ExitLimit = TimeSpan.FromMinutes(2);

    internal static Process Pin(int pid, long startTicks, string path)
    {
        var process = Process.GetProcessById(pid);
        try
        {
            if (process.HasExited || process.StartTime.ToUniversalTime().Ticks != startTicks ||
                !string.Equals(process.MainModule?.FileName, path, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException();
            return process;
        }
        catch { process.Dispose(); throw; }
    }

    // False when either process is still there at the limit: then nothing starts.
    internal static async Task<bool> StartAfterExitAsync(Func<CancellationToken, Task> clientExit,
        Func<CancellationToken, Task> hostExit, Action start, TimeSpan limit)
    {
        using var stop = new CancellationTokenSource(limit);
        try { await Task.WhenAll(clientExit(stop.Token), hostExit(stop.Token)).ConfigureAwait(false); }
        catch (OperationCanceledException) { return false; }
        start();
        return true;
    }
}

/// <summary>Host side: starts the installed helper for the verified parent client.</summary>
public sealed class ClientRestartInstallation(string helper, Process client)
{
    // Returns how long the confirmed helper still waits for the exit; zero once it ended.
    internal async Task<Func<TimeSpan>> StartAsync(CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (!File.Exists(helper)) throw new FileNotFoundException("Restart helper unavailable.");
        client.Refresh();
        using var host = Process.GetCurrentProcess();
        if (client.HasExited || string.IsNullOrWhiteSpace(client.MainModule?.FileName) ||
            string.IsNullOrWhiteSpace(host.MainModule?.FileName)) throw new IOException("Client process unavailable.");
        var plan = new ClientRestartPlan(1, Guid.NewGuid().ToString("N"),
            client.Id, client.StartTime.ToUniversalTime().Ticks, Path.GetFullPath(client.MainModule.FileName),
            host.Id, host.StartTime.ToUniversalTime().Ticks, Path.GetFullPath(host.MainModule.FileName));
        var process = await StorageMigrationHandoff.StartHelperAsync(Path.GetFullPath(helper),
            [ClientRestartPlan.Mode, plan.ToArgument()], plan.Nonce, cancellation).ConfigureAwait(false);
        var started = Stopwatch.StartNew();
        return () =>
        {
            try
            {
                if (process.HasExited) return TimeSpan.Zero;
                var left = ClientRestart.ExitLimit - started.Elapsed;
                return left > TimeSpan.Zero ? left : TimeSpan.FromTicks(1);
            }
            catch (InvalidOperationException) { return TimeSpan.Zero; }
        };
    }
}
