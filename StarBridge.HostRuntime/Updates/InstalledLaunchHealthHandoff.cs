namespace StarBridge.HostRuntime.Updates;

// A helper receipt alone cannot authorize a later directory move. Only a runner
// that receives that receipt inside its native wait signals this event. An event
// opened before the runner exits remains usable by the helper afterwards.
internal static class InstalledLaunchHealthHandoff
{
    internal static string Name(int pid, long ticks) => $"Local\\StarBridge.HealthHandoff.{pid}.{ticks}";
    internal static EventWaitHandle Open(int pid, long ticks) => EventWaitHandle.OpenExisting(Name(pid, ticks));
    internal static void Require(EventWaitHandle? confirmation) {
        if (confirmation is null || !confirmation.WaitOne(0)) throw new IOException("Runner did not authorize health rollback.");
    }
}
