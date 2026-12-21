using System.Diagnostics;
using StarBridge.HostRuntime.Updates;

internal static partial class InstalledUpdateRecoveryTests
{
    internal static async Task VerifyManualRecoveryOwners()
    {
        var passed = 0;
        using var current = Process.GetCurrentProcess();
        var ticks = current.StartTime.ToUniversalTime().Ticks;
        var executable = current.MainModule!.FileName;
        foreach (var mode in new[] { "exited", "reused-client", "reused-host", "foreign-path" }) {
            using var fixture = new Fixture("installing");
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            var plan = candidate.Plan with { ClientPid = int.MaxValue, HostPid = int.MaxValue - 1 };
            if (mode is "reused-client" or "foreign-path")
                plan = plan with { ClientPid = current.Id, ClientStartTicks = mode == "foreign-path" ? ticks : ticks + 1 };
            if (mode == "reused-host") plan = plan with { HostPid = current.Id, HostStartTicks = ticks + 1 };
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdatePlan.FileName), plan, true);
            candidate = candidate with { Plan = plan };
            await fixture.Validate(candidate);
            // The Host consumed its attempt, moved the old installation, then exited.
            InstalledUpdateRecovery.Begin(candidate);
            var before = RecoverySnapshot(fixture);
            var owners = InstalledUpdateWindowsOperations.PinOwners(plan, fixture.Root, true,
                FlutterUpdateHandoff.HasHandoffContext(null, null));
            using var client = owners.Client;
            using var host = owners.Host;
            Require(client is null && host is null, mode + " pinned an unrelated process");
            Require(before.SequenceEqual(RecoverySnapshot(fixture)), mode + " pinning changed evidence");
            var operations = new Operations(fixture) { WaitOwners = token => {
                InstalledUpdateWindowsOperations.RequireNoInstaller(plan, fixture.Root);
                return InstalledUpdateWindowsOperations.WaitForPinnedOwnersAsync(client, host, token);
            } };
            Require(await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations,
                token => FlutterUpdateHandoff.ReportPreparedAsync(token, false, null, null)) == "rolled-back",
                mode + " manual recovery refused exited owners");
            Require(operations.OwnerWaits == 1 && operations.Restores == 1 && operations.Restarts == 1 &&
                File.ReadAllText(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) == "old",
                mode + " manual recovery did not restore the backup");
            passed++;
        }
        // Inspect only this test process; no real client, Host, installer or registry.
        using (var live = InstalledUpdateWindowsOperations.PinOwner(current.Id, ticks, executable, true)) {
            Require(live is not null && live.Id == current.Id, "matching live owner was not pinned");
            foreach (var clientOnly in new[] { true, false }) {
                using var timeout = new CancellationTokenSource(TimeSpan.FromMilliseconds(100));
                var cancelled = false;
                try { await InstalledUpdateWindowsOperations.WaitForPinnedOwnersAsync(clientOnly ? live : null,
                    clientOnly ? null : live, timeout.Token); }
                catch (OperationCanceledException) { cancelled = true; }
                Require(cancelled, "single live owner was not awaited");
                passed++;
            }
        }
        foreach (var context in new (string? Pipe, string? Nonce)[] {
            ("synthetic", "synthetic"), ("synthetic", null), (null, "synthetic"), ("", "") }) {
            using var fixture = new Fixture("installing");
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            InstalledUpdateRecovery.Begin(candidate);
            var plan = candidate.Plan with { ClientPid = int.MaxValue, HostPid = int.MaxValue - 1 };
            var before = RecoverySnapshot(fixture);
            var rejected = false;
            try { var owners = InstalledUpdateWindowsOperations.PinOwners(plan, fixture.Root, true,
                FlutterUpdateHandoff.HasHandoffContext(context.Pipe, context.Nonce));
                owners.Client?.Dispose(); owners.Host?.Dispose(); }
            catch (ArgumentException) { rejected = true; }
            Require(rejected && before.SequenceEqual(RecoverySnapshot(fixture)), "Host context relaxed strict owner pinning");
            passed++;
        }
        using (var fixture = new Fixture("installing")) {
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(fixture.Root, InstalledUpdatePlan.FileName))
                with { ClientPid = int.MaxValue, HostPid = int.MaxValue - 1 };
            var owners = InstalledUpdateWindowsOperations.PinOwners(plan, fixture.Root, true, true);
            Require(owners.Client is null && owners.Host is null, "Host recovery without attempt changed");
            var rejected = false;
            try { _ = InstalledUpdateWindowsOperations.PinOwners(plan, fixture.Root, false, false); }
            catch (ArgumentException) { rejected = true; }
            Require(rejected, "normal update relaxed strict owner pinning");
            passed++;
        }
        Console.WriteLine($"SUMMARY S1MANUALOWNERS passed={passed} failed=0");
    }
}
