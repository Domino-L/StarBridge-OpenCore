using System.Diagnostics;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

// D809 C1: the restart is offered for the account-changed state only, once at a
// time, and starts the client only after both processes ended by themselves.
internal static class ClientRestartTests
{
    internal static async Task Verify()
    {
        await Bridge();
        Plan();
        PinnedProcess();
        await Exit();
        await MissingHelper();
    }

    private static async Task Bridge()
    {
        var applicable = false; var starts = 0; var waiting = ClientRestart.ExitLimit; var fail = false;
        TaskCompletionSource? hold = null;
        using var dispatcher = new ClientRestartBridgeDispatcher(() => applicable, () => 7, async _ =>
        {
            starts++;
            if (hold is not null) await hold.Task;
            if (fail) throw new IOException("fixture helper did not start");
            return () => waiting;
        });
        Task<BridgeDispatchBatch> Send(object payload, long generation = 7) => dispatcher.DispatchAsync(BridgeEnvelope.Request(
            ClientRestartBridgeDispatcher.RequestName, Guid.NewGuid().ToString("N"), generation, payload)).AsTask();
        async Task Refused(string code, Task<BridgeDispatchBatch> work, string message)
        {
            var reply = (await work).Response;
            Check(reply.Status == "error" && reply.Error?.Code == code, $"{message} actual={reply.Status}/{reply.Error?.Code}");
        }
        var valid = new { schemaVersion = 1 };
        await Refused("application.restart_not_applicable", Send(valid), "Any other state refuses the restart.");
        applicable = true;
        await Refused("application.restart_failed", Send(new { schemaVersion = 1, path = "C:\\fixture.exe" }), "An extra field is refused.");
        await Refused("application.restart_failed", Send(new { schemaVersion = 2 }), "Another version is refused.");
        await Refused("application.restart_failed", Send(valid, 6), "A stale session is refused.");
        Check(starts == 0, "Refused requests start no helper.");
        fail = true;
        await Refused("application.restart_failed", Send(valid), "A helper that does not start is reported.");
        fail = false; hold = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var first = Send(valid);
        await Refused("application.restart_failed", Send(valid), "A second request during preparation is refused.");
        hold.SetResult();
        var accepted = (await first).Response;
        Check(accepted.Status == "ok" && accepted.Payload.GetProperty("accepted").GetBoolean() && starts == 2, "The first request is accepted.");
        hold = null;
        Check((await Send(valid)).Response.Status == "ok" && starts == 2, "A called-off exit reuses the waiting helper.");
        waiting = TimeSpan.FromSeconds(5);
        await Refused("application.restart_failed", Send(valid), "A helper about to give up is not relied on.");
        Check(starts == 2, "No second helper runs beside a waiting one.");
        waiting = TimeSpan.Zero;
        Check((await Send(valid)).Response.Status == "ok" && starts == 3, "A helper that gave up allows another try.");
    }

    private static void Plan()
    {
        var root = Path.Combine(Path.GetTempPath(), "fixture-restart", "client");
        var helper = Path.Combine(root, "native_host", "maintenance", "StarBridge.UpdateHelper.exe");
        var plan = new ClientRestartPlan(1, Guid.NewGuid().ToString("N"), 101, 1001, Path.Combine(root, "starbridge_flutter.exe"),
            202, 2002, Path.Combine(root, "native_host", "StarBridge.NativeHost.exe"));
        Check(ClientRestartPlan.Read(plan.ToArgument(), helper) == plan, "The plan round-trips.");
        foreach (var wrong in new[] {
            plan with { SchemaVersion = 2 }, plan with { Nonce = "x" }, plan with { HostPid = 101 }, plan with { ClientPid = 0 },
            plan with { ClientPath = Path.Combine(root, "other.exe") }, plan with { ClientPath = "starbridge_flutter.exe" },
            plan with { HostPath = Path.Combine(root, "StarBridge.NativeHost.exe") } })
            Refuses(() => ClientRestartPlan.Read(wrong.ToArgument(), helper), "An unrelated process layout is refused.");
        Refuses(() => ClientRestartPlan.Read(plan.ToArgument(), Path.Combine(root, "StarBridge.UpdateHelper.exe")), "A helper elsewhere is refused.");
        Refuses(() => ClientRestartPlan.Read("not a plan", helper), "Text that is no plan is refused.");
    }

    private static void PinnedProcess()
    {
        using var self = Process.GetCurrentProcess();
        var path = self.MainModule!.FileName; var ticks = self.StartTime.ToUniversalTime().Ticks;
        ClientRestart.Pin(self.Id, ticks, path).Dispose();
        Refuses(() => ClientRestart.Pin(self.Id, ticks + 1, path), "A reused process id is refused.");
        Refuses(() => ClientRestart.Pin(self.Id, ticks, path + ".other"), "Another executable is refused.");
    }

    private static async Task Exit()
    {
        var starts = 0;
        Func<CancellationToken, Task> gone = _ => Task.CompletedTask;
        Func<CancellationToken, Task> stays = token => Task.Delay(Timeout.Infinite, token);
        var limit = TimeSpan.FromMilliseconds(100);
        foreach (var (client, host) in new[] { (gone, stays), (stays, gone), (stays, stays) })
            Check(!await ClientRestart.StartAfterExitAsync(client, host, () => starts++, limit) && starts == 0,
                "Nothing starts while either process is still there at the limit.");
        var hostExit = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var work = ClientRestart.StartAfterExitAsync(gone, token => hostExit.Task.WaitAsync(token), () => starts++, TimeSpan.FromMinutes(1));
        Check(!work.IsCompleted && starts == 0, "One exit alone starts nothing.");
        hostExit.SetResult();
        Check(await work && starts == 1, "Both exits start the client once.");
    }

    private static async Task MissingHelper()
    {
        using var self = Process.GetCurrentProcess();
        var missing = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"), "StarBridge.UpdateHelper.exe");
        try { await new ClientRestartInstallation(missing, self).StartAsync(default); }
        catch (FileNotFoundException) { return; }
        throw new InvalidOperationException("A missing helper must not be reported as prepared.");
    }

    private static void Refuses(Action action, string message)
    {
        try { action(); }
        catch (Exception error) when (error is InvalidDataException or FormatException or System.Text.Json.JsonException) { return; }
        throw new InvalidOperationException(message);
    }
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
}
