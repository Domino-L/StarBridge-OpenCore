using System.Diagnostics;
using StarBridge.HostRuntime.Storage;
using StarBridge.HostRuntime.Updates;

internal static class RestartClient
{
    internal static async Task<int> Run(string argument)
    {
        try
        {
            var plan = ClientRestartPlan.Read(argument, Environment.ProcessPath ?? throw new InvalidDataException());
            using var client = ClientRestart.Pin(plan.ClientPid, plan.ClientStartTicks, plan.ClientPath);
            using var host = ClientRestart.Pin(plan.HostPid, plan.HostStartTicks, plan.HostPath);
            await StorageMigrationHandoff.ReportPreparedAsync(plan.Nonce, CancellationToken.None);
            return await ClientRestart.StartAfterExitAsync(client.WaitForExitAsync, host.WaitForExitAsync,
                () => StorageMigration.Restart(plan.ClientPath), ClientRestart.ExitLimit) ? 0 : 5;
        }
        catch { return 6; }
    }
}
